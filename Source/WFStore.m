#import "WFStore.h"
#import "WFEntities.h"
#import "WFForm.h"
#import "WFIdentity+Internal.h"
#import <CoreData/CoreData.h>

static NSString * const WFDeploymentEntityName = @"WFDeployment";
static NSString * const WFResourceEntityName = @"WFResource";
static NSString * const WFDefinitionEntityName = @"WFDefinitionRecord";
static NSString * const WFDecisionEntityName = @"WFDecisionRecord";
static NSString * const WFCaseEntityName = @"WFCaseRecord";
static NSString * const WFSubscriptionEntityName = @"WFEventSubscription";
static NSString * const WFJobEntityName = @"WFJob";
static NSString * const WFExecutionEntityName = @"WFExecution";

NSPredicate *
WFTenantPredicate(NSString *keyPath, NSArray *tenants)
{
	if (tenants == nil) {
		return nil;
	}
	NSMutableArray *ids = [NSMutableArray array];
	BOOL shared = NO;
	for (id tenant in tenants) {
		if (tenant == [NSNull null]) {
			shared = YES;
		} else {
			[ids addObject:tenant];
		}
	}
	NSMutableArray *either = [NSMutableArray array];
	if (shared) {
		[either addObject:[NSPredicate predicateWithFormat:@"%K == nil", keyPath]];
	}
	if ([ids count] > 0) {
		[either addObject:[NSPredicate predicateWithFormat:@"%K IN %@", keyPath, ids]];
	}
	return [either count] == 1 ? [either firstObject]
		: [either count] == 0 ? [NSPredicate predicateWithValue:NO]
		: [NSCompoundPredicate orPredicateWithSubpredicates:either];
}

@implementation WFDeploymentRecord
@end

@implementation WFDefinitionRecord
@end

@implementation WFDecisionRecord
@end

@implementation WFCaseRecord
@end


/* The WFProperty row a launch's batch writes. */
static NSString * const WFDeploymentLockName = @"deployments";

@implementation WFStore
{
	NSPersistentStoreCoordinator *_coordinator;
	NSManagedObjectContext *_context;
	/* Inside -inDeploymentBatch:: what is inserted waits for its save. */
	NSRecursiveLock *_deploying;
	BOOL _batching;
	NSError *_batchError;
}

/* The compiled WorkflowKit.momd: the file WORKFLOWKIT_MODEL names, else the
 * one in the library's resource bundle, the main bundle or any bundle
 * loaded. */
static NSURL *
WFModelURL(void)
{
	/* For running from a build tree, where nothing is installed yet. */
	NSString *override = [[[NSProcessInfo processInfo] environment]
		objectForKey:@"WORKFLOWKIT_MODEL"];
	if ([override length] > 0) {
		return [NSURL fileURLWithPath:override];
	}
	NSMutableArray *bundles = [NSMutableArray array];
	NSBundle *own = [NSBundle bundleForClass:[WFStore class]];
	if (own != nil) {
		[bundles addObject:own];
	}
	[bundles addObject:[NSBundle mainBundle]];
	[bundles addObjectsFromArray:[NSBundle allBundles]];
	for (NSBundle *bundle in bundles) {
		NSURL *url = [bundle URLForResource:@"WorkflowKit" withExtension:@"momd"];
		if (url != nil) {
			return url;
		}
	}
	return nil;
}

+ (NSManagedObjectModel *)model
{
	static NSManagedObjectModel *model = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSURL *url = WFModelURL();
		if (url != nil) {
			model = [[NSManagedObjectModel alloc] initWithContentsOfURL:url];
		}
	});
	return model;
}

/* Every version of the model the .momd holds, the current one among them:
 * what a store written by an older engine is read with. */
+ (NSArray<NSManagedObjectModel *> *)modelVersions
{
	static NSArray *versions = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSMutableArray *found = [NSMutableArray array];
		NSURL *momd = WFModelURL();
		NSArray *names = momd == nil ? nil
			: [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[momd path] error:NULL];
		for (NSString *name in names) {
			if (![[name pathExtension] isEqualToString:@"mom"]) {
				continue;
			}
			NSManagedObjectModel *version = [[NSManagedObjectModel alloc]
				initWithContentsOfURL:[momd URLByAppendingPathComponent:name]];
			if (version != nil) {
				[found addObject:version];
			}
		}
		/* In the order of their identifiers, which count up from 1. */
		versions = [found sortedArrayUsingComparator:^NSComparisonResult(NSManagedObjectModel *a, NSManagedObjectModel *b) {
			NSInteger x = [[[a versionIdentifiers] anyObject] integerValue];
			NSInteger y = [[[b versionIdentifiers] anyObject] integerValue];
			return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
		}];
	});
	return versions;
}

/* FreeCoreData's stores on a database server (CDPostgreSQLStoreType,
 * CDMySQLStoreType): named here so that the engine need not link them. */
static BOOL
WFIsServerStoreType(NSString *storeType)
{
	return [storeType isEqualToString:@"CDPostgreSQLStore"]
		|| [storeType isEqualToString:@"CDMySQLStore"];
}

/* A server store brings its schema into line with the model in place, in
 * one locked transaction (CDSQLStoreMigrateSchemaOption); the coordinator's
 * own check reads files, so it is told to leave the store to it. What the
 * caller passes wins. */
static NSDictionary *
WFStoreOptions(NSString *storeType, NSDictionary *options)
{
	if (!WFIsServerStoreType(storeType)) {
		return options;
	}
	NSMutableDictionary *merged = [@{
		@"CDSQLStoreMigrateSchema": @YES,
		NSIgnorePersistentStoreVersioningOption: @YES,
	} mutableCopy];
	[merged addEntriesFromDictionary:options ?: @{}];
	return merged;
}

/* A store in a file that an older version of the model wrote is migrated
 * before it is opened: its version is found among the .momd's, the mapping
 * from it is inferred (every change between versions is one Core Data
 * infers), and the migrated copy replaces the file.
 * The coordinator's automatic migration would look for the old version in
 * the main bundle only, and the engine's model is in its own. */
static BOOL
WFMigrateFileStore(NSString *storeType, NSURL *url, NSDictionary *options,
                   NSManagedObjectModel *model, NSError **error)
{
	if (![url isFileURL] || [storeType isEqualToString:NSInMemoryStoreType]
	    || ![[NSFileManager defaultManager] fileExistsAtPath:[url path]]) {
		return YES;
	}
#ifdef __APPLE__
	NSDictionary *metadata = [NSPersistentStoreCoordinator
		metadataForPersistentStoreOfType:storeType URL:url options:options error:NULL];
#else
	NSDictionary *metadata = [NSPersistentStoreCoordinator
		metadataForPersistentStoreOfType:storeType URL:url error:NULL];
#endif
	/* An unreadable store is the coordinator's to report. */
	if (metadata == nil || [model isConfiguration:nil compatibleWithStoreMetadata:metadata]) {
		return YES;
	}
	NSManagedObjectModel *source = nil;
	for (NSManagedObjectModel *version in [WFStore modelVersions]) {
		if ([version isConfiguration:nil compatibleWithStoreMetadata:metadata]) {
			source = version;
			break;
		}
	}
	if (source == nil) {
		if (error != NULL) {
			*error = [NSError errorWithDomain:WFErrorDomain
			                             code:WFErrorInvalidState
			                         userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:
				@"%@ was written by a version of the model this engine does not have", [url path]] }];
		}
		return NO;
	}
	NSMappingModel *mapping = [NSMappingModel inferredMappingModelForSourceModel:source
	                                                            destinationModel:model
	                                                                       error:error];
	if (mapping == nil) {
		return NO;
	}
	NSURL *migrated = [NSURL fileURLWithPath:[[url path] stringByAppendingString:@"~migrated"]];
	NSMigrationManager *manager = [[NSMigrationManager alloc] initWithSourceModel:source
	                                                             destinationModel:model];
	if (![manager migrateStoreFromURL:url
	                             type:storeType
	                          options:options
	                 withMappingModel:mapping
	                 toDestinationURL:migrated
	                  destinationType:storeType
	               destinationOptions:options
	                            error:error]) {
		return NO;
	}
	manager = nil;
#ifdef __APPLE__
	/* SQLite keeps a journal beside the file: the coordinator moves both. */
	NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc]
		initWithManagedObjectModel:model];
	if (![coordinator replacePersistentStoreAtURL:url destinationOptions:options
	                   withPersistentStoreFromURL:migrated sourceOptions:options
	                                    storeType:storeType error:error]) {
		return NO;
	}
	return [coordinator destroyPersistentStoreAtURL:migrated withType:storeType
	                                        options:options error:error];
#else
	NSFileManager *files = [NSFileManager defaultManager];
	return [files removeItemAtURL:url error:error]
		&& [files moveItemAtURL:migrated toURL:url error:error];
#endif
}

+ (instancetype)inMemoryStore:(NSError **)error
{
	return [[self alloc] initWithStoreType:NSInMemoryStoreType
	                                   URL:nil
	                               options:nil
	                                 error:error];
}

+ (instancetype)SQLiteStoreAtURL:(NSURL *)url error:(NSError **)error
{
	return [[self alloc] initWithStoreType:NSSQLiteStoreType
	                                   URL:url
	                               options:nil
	                                 error:error];
}

- (instancetype)initWithStoreType:(NSString *)storeType
                              URL:(NSURL *)url
                          options:(NSDictionary *)options
                            error:(NSError **)error
{
	self = [super init];
	if (self == nil) {
		return nil;
	}
	NSManagedObjectModel *model = [[self class] model];
	if (model == nil) {
		if (error != NULL) {
			*error = [NSError errorWithDomain:WFErrorDomain
			                             code:WFErrorInvalidState
			                         userInfo:@{ NSLocalizedDescriptionKey:
				@"WorkflowKit.momd not found beside the library or in the main bundle; set WORKFLOWKIT_MODEL to run uninstalled" }];
		}
		return nil;
	}
	options = WFStoreOptions(storeType, options);
	if (!WFMigrateFileStore(storeType, url, options, model, error)) {
		return nil;
	}
	_coordinator = [[NSPersistentStoreCoordinator alloc]
		initWithManagedObjectModel:model];
	if ([_coordinator addPersistentStoreWithType:storeType
	                               configuration:nil
	                                         URL:url
	                                     options:options
	                                       error:error] == nil) {
		return nil;
	}
	_context = [[NSManagedObjectContext alloc]
		initWithConcurrencyType:NSPrivateQueueConcurrencyType];
	[_context setPersistentStoreCoordinator:_coordinator];
	[_context setUndoManager:nil];
	_deploying = [[NSRecursiveLock alloc] init];
	if (![self makeDeploymentLock:error]) {
		return nil;
	}
	return self;
}

/* The row every launch's batch writes (-inDeploymentBatch:error:), made as
 * the store opens so that two launches on a new store both find it: the
 * stores do not all enforce the model's uniqueness constraint, and two
 * batches each making it would not meet. Two stores opening a new
 * database at once may each make one; a batch writes them all. */
- (BOOL)makeDeploymentLock:(NSError **)error
{
	__block BOOL ok = YES;
	__block NSError *failure = nil;
	[_context performBlockAndWait:^{
		NSArray *locks = [self fetch:@"WFProperty" predicate:[NSPredicate predicateWithFormat:@"name == %@",
			WFDeploymentLockName] sort:nil limit:1];
		if ([locks count] == 0) {
			WFPropertyEntity *lock = [NSEntityDescription insertNewObjectForEntityForName:@"WFProperty"
			                                                       inManagedObjectContext:self->_context];
			lock.name = WFDeploymentLockName;
			lock.value = @"0";
			ok = [self->_context save:&failure];
		}
		[self->_context reset];
	}];
	if (!ok && error != NULL) {
		*error = failure;
	}
	return ok;
}

- (NSManagedObjectContext *)newCommandContext
{
	NSManagedObjectContext *context = [[NSManagedObjectContext alloc]
		initWithConcurrencyType:NSPrivateQueueConcurrencyType];
	[context setPersistentStoreCoordinator:_coordinator];
	[context setUndoManager:nil];
	return context;
}

/* The rows where both hold; with no condition, where the predicate does. */
- (NSArray *)fetch:(NSString *)entity
         predicate:(NSPredicate *)predicate
               and:(NSPredicate *)condition
              sort:(NSArray *)sort
             limit:(NSUInteger)limit
{
	return [self fetch:entity
	         predicate:condition != nil
	             ? [NSCompoundPredicate andPredicateWithSubpredicates:@[ predicate, condition ]]
	             : predicate
	              sort:sort
	             limit:limit];
}

/* Runs on the context's queue. A fetch that fails answers an empty array:
 * for the lookups here "nothing found" is the only useful reading. */
- (NSArray *)fetch:(NSString *)entity
         predicate:(NSPredicate *)predicate
              sort:(NSArray *)sort
             limit:(NSUInteger)limit
{
	NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:entity];
	[request setPredicate:predicate];
	[request setSortDescriptors:sort];
	if (limit > 0) {
		[request setFetchLimit:limit];
	}
	NSArray *rows = [_context executeFetchRequest:request error:NULL];
	return rows ?: @[];
}

/* The store's own context, for one unit of work: one at a time, and
 * none from another thread during a deployment batch. */
- (void)withContext:(void (^)(void))block
{
	[_deploying lock];
	[_context performBlockAndWait:block];
	[_deploying unlock];
}

/* Forgets every row, so the context holds nothing between units of work;
 * in a batch, what it inserted waits for the batch's save. */
- (void)forget
{
	if (!_batching) {
		[_context reset];
	}
}

/* Saves and then forgets every row, so the context holds nothing between
 * units of work. A failed save is rolled back. In a batch, the batch
 * saves. */
- (BOOL)saveAndReset:(NSError **)error
{
	if (_batching) {
		return YES;
	}
	BOOL ok = YES;
	if ([_context hasChanges]) {
		ok = [_context save:error];
	}
	if (!ok) {
		[_context rollback];
	}
	[_context reset];
	return ok;
}

- (WFDeploymentRecord *)deploymentRecordFromRow:(WFDeploymentEntity *)row
{
	if (row == nil) {
		return nil;
	}
	WFDeploymentRecord *record = [[WFDeploymentRecord alloc] init];
	record.deploymentId = row.deploymentId;
	record.name = row.name;
	record.deployedAt = row.deployedAt;
	record.tenantId = row.tenantId;
	record.built = row.built;
	record.withdrawn = row.withdrawn;
	NSMutableDictionary *resources = [NSMutableDictionary dictionary];
	for (WFResourceEntity *resource in row.resources) {
		[resources setObject:resource.bytes forKey:resource.name];
	}
	record.resources = resources;
	return record;
}

- (WFDefinitionRecord *)definitionRecordFromRow:(WFDefinitionRecordEntity *)row
{
	if (row == nil) {
		return nil;
	}
	WFDefinitionRecord *record = [[WFDefinitionRecord alloc] init];
	record.definitionId = row.definitionId;
	record.key = row.key;
	record.name = row.name;
	record.version = (NSInteger)row.version;
	record.versionTag = row.versionTag;
	record.deploymentId = row.deployment.deploymentId;
	record.resourceName = row.resourceName;
	record.tenantId = row.tenantId;
	record.suspended = row.suspended;
	record.historyTimeToLive = row.historyTimeToLive;
	return record;
}

/* A decision's or a case's record: their rows have the same attributes. */
- (WFDecisionRecord *)decisionRecordFromRow:(WFDecisionRecordEntity *)row
{
	if (row == nil) {
		return nil;
	}
	WFDecisionRecord *record = [[[[row entity] name] isEqualToString:WFCaseEntityName]
		? [WFCaseRecord alloc] : [WFDecisionRecord alloc] init];
	record.definitionId = row.definitionId;
	record.key = row.key;
	record.name = row.name;
	record.version = (NSInteger)row.version;
	record.versionTag = row.versionTag;
	record.deploymentId = row.deployment.deploymentId;
	record.resourceName = row.resourceName;
	record.tenantId = row.tenantId;
	return record;
}

/* A form as a row beside its definition's, with its XForms document. */
- (void)insertForm:(WFFormDefinition *)form
                of:(NSString *)activityId
          document:(NSString *)document
        definition:(WFDefinitionRecordEntity *)definitionRow
             start:(BOOL)start
{
	WFFormRecordEntity *formRow = [NSEntityDescription insertNewObjectForEntityForName:@"WFFormRecord"
	                                                            inManagedObjectContext:_context];
	formRow.formId = [NSString stringWithFormat:@"%@:%@", definitionRow.definitionId, activityId];
	formRow.definitionId = definitionRow.definitionId;
	formRow.activityId = activityId;
	formRow.formKey = form.formKey;
	formRow.document = document;
	formRow.startForm = start;
	formRow.definition = definitionRow;
}

- (NSArray<WFDefinitionRecord *> *)insertDeployment:(WFDeploymentRecord *)deployment
                                        definitions:(NSArray<WFDefinitionRecord *> *)definitions
                                          decisions:(NSArray<WFDecisionRecord *> *)decisions
                                              cases:(NSArray<WFCaseRecord *> *)cases
                                              error:(NSError **)error
{
	__block BOOL ok = NO;
	__block NSError *localError = nil;
	NSMutableArray *stored = [NSMutableArray array];
	[self withContext:^{
		WFDeploymentEntity *row = [NSEntityDescription
			insertNewObjectForEntityForName:WFDeploymentEntityName
			         inManagedObjectContext:self->_context];
		row.deploymentId = deployment.deploymentId;
		row.name = deployment.name;
		row.deployedAt = deployment.deployedAt;
		row.tenantId = deployment.tenantId;
		row.built = deployment.built;
		NSString *tenantId = deployment.tenantId;
		NSPredicate *tenant = WFTenantPredicate(@"tenantId", @[ tenantId ?: (id)[NSNull null] ]);
		for (NSString *name in deployment.resources) {
			WFResourceEntity *resource = [NSEntityDescription
				insertNewObjectForEntityForName:WFResourceEntityName
				         inManagedObjectContext:self->_context];
			resource.name = name;
			resource.resourceId = [NSString stringWithFormat:@"%@:%@", deployment.deploymentId, name];
			resource.bytes = [deployment.resources objectForKey:name];
			resource.deployment = row;
		}
		/* Two definitions of one key in one deployment count on from each
		 * other, not both from the stored latest. */
		NSMutableDictionary *next = [NSMutableDictionary dictionary];
		for (WFDefinitionRecord *definition in definitions) {
			for (NSString *message in definition.messageStartNames) {
				for (WFEventSubscriptionEntity *start in [self fetch:WFSubscriptionEntityName
				         predicate:[NSPredicate predicateWithFormat:
				             @"execution == nil AND eventType == %@ AND eventName == %@",
				             WFEventTypeMessage, message]
				              and:tenant
				              sort:nil
				             limit:0]) {
					if (![start.activityId isEqualToString:definition.key]
					    && localError == nil) {
						localError = [NSError errorWithDomain:WFErrorDomain
						                                 code:WFErrorInvalidDefinition
						                             userInfo:@{ NSLocalizedDescriptionKey:
							[NSString stringWithFormat:
								@"message %@ already starts process %@",
								message, start.activityId] }];
					}
				}
			}
			NSNumber *version = [next objectForKey:definition.key];
			if (version == nil) {
				WFDefinitionRecordEntity *latest = [[self fetch:WFDefinitionEntityName
				                             predicate:[NSPredicate predicateWithFormat:
				                                 @"key == %@", definition.key]
				                                   and:tenant
				                                  sort:@[ [NSSortDescriptor
				                                      sortDescriptorWithKey:@"version"
				                                                  ascending:NO] ]
				                                 limit:1] lastObject];
				version = [NSNumber numberWithLongLong:latest.version + 1];
			}
			[next setObject:[NSNumber numberWithInteger:[version integerValue] + 1]
			         forKey:definition.key];
			WFDefinitionRecord *record = [[WFDefinitionRecord alloc] init];
			record.definitionId = [[NSUUID UUID] UUIDString];
			record.key = definition.key;
			record.name = definition.name;
			record.version = [version integerValue];
			record.versionTag = definition.versionTag;
			record.deploymentId = deployment.deploymentId;
			record.resourceName = definition.resourceName;
			record.tenantId = tenantId;
			WFDefinitionRecordEntity *definitionRow = [NSEntityDescription
				insertNewObjectForEntityForName:WFDefinitionEntityName
				         inManagedObjectContext:self->_context];
			definitionRow.definitionId = record.definitionId;
			definitionRow.key = record.key;
			definitionRow.name = record.name;
			definitionRow.version = [version longLongValue];
			definitionRow.resourceName = record.resourceName;
			definitionRow.historyTimeToLive = definition.historyTimeToLive;
			definitionRow.versionTag = definition.versionTag;
			definitionRow.tenantId = tenantId;
			definitionRow.deployment = row;
			for (NSString *user in definition.candidateStarterUsers) {
				WFIdentityLinkEntity *link = [NSEntityDescription insertNewObjectForEntityForName:@"WFIdentityLink"
				                                                           inManagedObjectContext:self->_context];
				link.type = WFIdentityLinkStarter;
				link.userId = user;
				link.definition = definitionRow;
			}
			for (NSString *entry in definition.candidateStarterGroups) {
				WFIdentityLinkEntity *link = [NSEntityDescription insertNewObjectForEntityForName:@"WFIdentityLink"
				                                                           inManagedObjectContext:self->_context];
				NSString *groupId = nil, *claimName = nil, *claimValue = nil;
				WFSplitCandidate(entry, &groupId, &claimName, &claimValue);
				link.type = WFIdentityLinkStarter;
				link.groupId = groupId;
				link.claimName = claimName;
				link.claimValue = claimValue;
				link.definition = definitionRow;
			}
			for (NSString *activityId in definition.forms) {
				[self insertForm:[definition.forms objectForKey:activityId] of:activityId
				        document:[definition.formDocuments objectForKey:activityId]
				      definition:definitionRow start:[activityId isEqualToString:definition.startEventId]];
			}
			[stored addObject:record];
			/* Its data stores, so that instances find them made. */
			for (NSString *name in definition.dataStoreNames) {
				if ([[self fetch:@"WFDataStore" predicate:[NSPredicate predicateWithFormat:@"name == %@", name]
				             and:tenant sort:nil limit:1] count] == 0) {
					WFDataStoreEntity *store = [NSEntityDescription insertNewObjectForEntityForName:@"WFDataStore"
					                                                         inManagedObjectContext:self->_context];
					store.name = name;
					store.tenantId = tenantId;
					[store wf_setValue:[NSNull null]];
				}
			}
			/* The latest version starts on the message; earlier ones stop. */
			for (WFEventSubscriptionEntity *old in [self fetch:WFSubscriptionEntityName
			         predicate:[NSPredicate predicateWithFormat:
			             @"execution == nil AND activityId == %@", definition.key]
			               and:tenant
			              sort:nil
			             limit:0]) {
				[self->_context deleteObject:old];
			}
			NSArray *versions = [[self fetch:WFDefinitionEntityName
			                      predicate:[NSPredicate predicateWithFormat:@"key == %@",
			                          definition.key]
			                            and:tenant
			                           sort:nil
			                          limit:0] valueForKey:@"definitionId"];
			if ([versions count] > 0) {
				for (WFJobEntity *old in [self fetch:WFJobEntityName
				         predicate:[NSPredicate predicateWithFormat:
				             @"jobType == %@ AND definitionId IN %@",
				             WFJobTypeTimerStart, versions]
				              sort:nil
				             limit:0]) {
					[self->_context deleteObject:old];
				}
			}
			for (NSDictionary *timer in definition.timerStarts) {
				WFJobEntity *job = [NSEntityDescription
					insertNewObjectForEntityForName:WFJobEntityName
					         inManagedObjectContext:self->_context];
				job.jobId = [[NSUUID UUID] UUIDString];
				job.jobType = WFJobTypeTimerStart;
				job.activityId = [timer objectForKey:@"activityId"];
				job.definitionId = record.definitionId;
				job.createdAt = deployment.deployedAt;
				job.dueDate = [timer objectForKey:@"due"];
				job.repeat = [timer objectForKey:@"repeat"];
				job.retries = (int32_t)[[timer objectForKey:@"attempts"] integerValue];
				job.exclusive = YES;
				job.priority = [[timer objectForKey:@"priority"] longLongValue];
				job.tenantId = tenantId;
			}
			for (NSString *signal in definition.signalStartNames) {
				WFEventSubscriptionEntity *start = [NSEntityDescription
					insertNewObjectForEntityForName:WFSubscriptionEntityName
					         inManagedObjectContext:self->_context];
				start.subscriptionId = [[NSUUID UUID] UUIDString];
				start.eventType = WFEventTypeSignal;
				start.tenantId = tenantId;
				start.eventName = signal;
				start.activityId = definition.key;
				start.definitionId = record.definitionId;
				start.createdAt = deployment.deployedAt;
			}
			if (definition.conditionalStart) {
				WFEventSubscriptionEntity *start = [NSEntityDescription
					insertNewObjectForEntityForName:WFSubscriptionEntityName
					         inManagedObjectContext:self->_context];
				start.subscriptionId = [[NSUUID UUID] UUIDString];
				start.eventType = WFEventTypeConditional;
				start.tenantId = tenantId;
				start.eventName = definition.key;
				start.activityId = definition.key;
				start.definitionId = record.definitionId;
				start.createdAt = deployment.deployedAt;
			}
			for (NSString *message in definition.messageStartNames) {
				WFEventSubscriptionEntity *start = [NSEntityDescription
					insertNewObjectForEntityForName:WFSubscriptionEntityName
					         inManagedObjectContext:self->_context];
				start.subscriptionId = [[NSUUID UUID] UUIDString];
				start.eventType = WFEventTypeMessage;
				start.tenantId = tenantId;
				start.eventName = message;
				/* A start subscription names the process key it starts. */
				start.activityId = definition.key;
				start.definitionId = record.definitionId;
				start.createdAt = deployment.deployedAt;
			}
		}
		/* Decisions, then cases: rows of the same attributes. */
		for (NSArray *kind in @[ @[ WFDecisionEntityName, decisions ?: @[] ], @[ WFCaseEntityName, cases ?: @[] ] ]) {
			NSString *entityName = [kind objectAtIndex:0];
			NSMutableDictionary *nextDecision = [NSMutableDictionary dictionary];
			for (WFDecisionRecord *decision in [kind objectAtIndex:1]) {
				NSNumber *version = [nextDecision objectForKey:decision.key];
				if (version == nil) {
					WFDecisionRecordEntity *latest = [[self fetch:entityName
					                             predicate:[NSPredicate predicateWithFormat:@"key == %@", decision.key]
					                                   and:tenant
					                                  sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"version"
					                                                                        ascending:NO] ]
					                                 limit:1] lastObject];
					version = [NSNumber numberWithLongLong:latest.version + 1];
				}
				[nextDecision setObject:[NSNumber numberWithInteger:[version integerValue] + 1] forKey:decision.key];
				decision.definitionId = [[NSUUID UUID] UUIDString];
				decision.version = [version integerValue];
				decision.deploymentId = deployment.deploymentId;
				decision.tenantId = tenantId;
				WFDecisionRecordEntity *decisionRow = [NSEntityDescription
					insertNewObjectForEntityForName:entityName
					         inManagedObjectContext:self->_context];
				decisionRow.definitionId = decision.definitionId;
				decisionRow.key = decision.key;
				decisionRow.name = decision.name;
				decisionRow.version = [version longLongValue];
				decisionRow.versionTag = decision.versionTag;
				decisionRow.resourceName = decision.resourceName;
				decisionRow.tenantId = tenantId;
				decisionRow.deployment = row;
			}
		}
		if (localError != nil) {
			if (self->_batching) {
				return;  /* the batch rolls back */
			}
			[self->_context rollback];
			[self forget];
			return;
		}
		ok = [self saveAndReset:&localError];
	}];
	if (!ok) {
		if (error != NULL) {
			*error = localError;
		}
		return nil;
	}
	return stored;
}

- (BOOL)inDeploymentBatch:(BOOL (^)(NSError **error))body error:(NSError **)error
{
	[_deploying lock];
	__block NSError *failure = nil;
	__block NSArray<WFPropertyEntity *> *locks = nil;
	/* The rows every batch writes, read before anything else: a batch that
	 * saves after another began fails on them. */
	[_context performBlockAndWait:^{
		locks = [self fetch:@"WFProperty" predicate:[NSPredicate predicateWithFormat:@"name == %@",
			WFDeploymentLockName] sort:nil limit:0];
	}];
	_batching = YES;
	__block BOOL ok = body(&failure);
	_batching = NO;
	[_context performBlockAndWait:^{
		BOOL saved = ok;
		if (saved && [self->_context hasChanges]) {
			for (WFPropertyEntity *lock in locks) {
				lock.value = [NSString stringWithFormat:@"%lld", [lock.value longLongValue] + 1];
			}
			NSError *saveError = nil;
			saved = [self->_context save:&saveError];
			if (!saved) {
				NSInteger code = [saveError code];
				BOOL conflict = [[saveError domain] isEqualToString:NSCocoaErrorDomain]
					&& (code == NSManagedObjectMergeError || code == NSPersistentStoreSaveConflictsError
					    || code == NSManagedObjectConstraintMergeError);
				failure = !conflict ? saveError : [NSError errorWithDomain:WFErrorDomain code:WFErrorConflict
					userInfo:@{ NSLocalizedDescriptionKey: @"another launch deployed first; nothing was stored",
					            NSUnderlyingErrorKey: saveError }];
			}
		}
		if (!saved) {
			[self->_context rollback];
		}
		[self->_context reset];
		ok = saved;
	}];
	[_deploying unlock];
	if (!ok && error != NULL) {
		*error = failure;
	}
	return ok;
}

- (NSArray<WFDeploymentRecord *> *)latestBuiltDeployments
{
	__block NSMutableArray *records = [NSMutableArray array];
	[self withContext:^{
		NSMutableSet *seen = [NSMutableSet set];
		for (WFDeploymentEntity *row in [self fetch:WFDeploymentEntityName
		                                  predicate:[NSPredicate predicateWithFormat:@"built == %@", @YES]
		                                       sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"deployedAt"
		                                                                             ascending:NO] ]
		                                      limit:0]) {
			if (![seen containsObject:row.name]) {
				[seen addObject:row.name];
				[records addObject:[self deploymentRecordFromRow:row]];
			}
		}
		[self forget];
	}];
	return records;
}

- (BOOL)setWithdrawn:(BOOL)withdrawn ofDeployment:(NSString *)deploymentId error:(NSError **)error
{
	__block BOOL ok = NO;
	__block NSError *failure = nil;
	[self withContext:^{
		WFDeploymentEntity *row = [[self fetch:WFDeploymentEntityName
		                             predicate:[NSPredicate predicateWithFormat:@"deploymentId == %@", deploymentId]
		                                  sort:nil limit:1] lastObject];
		row.withdrawn = withdrawn;
		ok = [self saveAndReset:&failure];
	}];
	if (!ok && error != NULL) {
		*error = failure;
	}
	return ok;
}

- (NSDictionary<NSString *, NSArray<NSString *> *> *)runningInstancesOfOlderVersionsOf:(NSString *)key
                                                                               tenantId:(NSString *)tenantId
{
	NSMutableDictionary *running = [NSMutableDictionary dictionary];
	[self withContext:^{
		NSPredicate *tenant = WFTenantPredicate(@"tenantId", @[ tenantId ?: (id)[NSNull null] ]);
		NSArray *versions = [self fetch:WFDefinitionEntityName
		                      predicate:[NSPredicate predicateWithFormat:@"key == %@", key]
		                            and:tenant
		                           sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"version" ascending:NO] ]
		                          limit:0];
		if ([versions count] > 1) {
			NSArray *older = [[versions subarrayWithRange:NSMakeRange(1, [versions count] - 1)]
				valueForKey:@"definitionId"];
			for (WFExecutionEntity *root in [self fetch:WFExecutionEntityName
			                                  predicate:[NSPredicate predicateWithFormat:
			                                      @"parent == nil AND definitionId IN %@", older]
			                                       sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"processInstanceId"
			                                                                             ascending:YES] ]
			                                      limit:0]) {
				NSMutableArray *ids = [running objectForKey:root.definitionId];
				if (ids == nil) {
					ids = [NSMutableArray array];
					[running setObject:ids forKey:root.definitionId];
				}
				[ids addObject:root.processInstanceId];
			}
		}
		[self forget];
	}];
	return running;
}

- (WFDeploymentRecord *)latestDeploymentNamed:(NSString *)name tenantId:(NSString *)tenantId
{
	__block WFDeploymentRecord *record = nil;
	[self withContext:^{
		NSArray *rows = [self fetch:WFDeploymentEntityName
		                  predicate:[NSPredicate predicateWithFormat:@"name == %@", name]
		                        and:WFTenantPredicate(@"tenantId", @[ tenantId ?: (id)[NSNull null] ])
		                       sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"deployedAt"
		                                                             ascending:NO] ]
		                      limit:1];
		record = [self deploymentRecordFromRow:[rows lastObject]];
		[self forget];
	}];
	return record;
}

- (WFDeploymentRecord *)deploymentWithId:(NSString *)deploymentId
{
	__block WFDeploymentRecord *record = nil;
	[self withContext:^{
		NSArray *rows = [self fetch:WFDeploymentEntityName
		                  predicate:[NSPredicate predicateWithFormat:
		                      @"deploymentId == %@", deploymentId]
		                       sort:nil
		                      limit:1];
		record = [self deploymentRecordFromRow:[rows lastObject]];
		[self forget];
	}];
	return record;
}

- (NSArray<WFDefinitionRecord *> *)definitionRecordsInDeployment:(NSString *)deploymentId
{
	NSMutableArray *records = [NSMutableArray array];
	[self withContext:^{
		NSArray *rows = [self fetch:WFDefinitionEntityName
		                  predicate:[NSPredicate predicateWithFormat:
		                      @"deployment.deploymentId == %@", deploymentId]
		                       sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"key"
		                                                             ascending:YES] ]
		                      limit:0];
		for (NSManagedObject *row in rows) {
			[records addObject:[self definitionRecordFromRow:row]];
		}
		[self forget];
	}];
	return records;
}

/* The latest row of each tenant among those that match. */
- (NSArray *)latestOfEachTenant:(NSString *)entity
                            key:(NSString *)key
                        version:(NSInteger)version
                     versionTag:(NSString *)versionTag
                        tenants:(NSArray *)tenants
{
	NSMutableArray *conditions = [NSMutableArray arrayWithObject:
		[NSPredicate predicateWithFormat:@"key == %@", key]];
	if (version > 0) {
		[conditions addObject:[NSPredicate predicateWithFormat:@"version == %@",
			[NSNumber numberWithInteger:version]]];
	}
	if (versionTag != nil) {
		[conditions addObject:[NSPredicate predicateWithFormat:@"versionTag == %@", versionTag]];
	}
	NSPredicate *tenant = WFTenantPredicate(@"tenantId", tenants);
	if (tenant != nil) {
		[conditions addObject:tenant];
	}
	NSMutableArray *rows = [NSMutableArray array];
	NSMutableSet *seen = [NSMutableSet set];
	for (id row in [self fetch:entity
	                 predicate:[NSCompoundPredicate andPredicateWithSubpredicates:conditions]
	                      sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"version" ascending:NO] ]
	                     limit:0]) {
		id tenantId = [(WFDefinitionRecordEntity *)row tenantId] ?: (id)[NSNull null];
		if (![seen containsObject:tenantId]) {
			[seen addObject:tenantId];
			[rows addObject:row];
		}
	}
	return rows;
}

- (NSArray<WFDefinitionRecord *> *)definitionRecordsForKey:(NSString *)key
                                                   version:(NSInteger)version
                                                versionTag:(NSString *)versionTag
                                                   tenants:(NSArray *)tenants
{
	NSMutableArray *records = [NSMutableArray array];
	if (key == nil) {
		return records;
	}
	[self withContext:^{
		for (WFDefinitionRecordEntity *row in [self latestOfEachTenant:WFDefinitionEntityName key:key
		                                                       version:version versionTag:versionTag
		                                                       tenants:tenants]) {
			[records addObject:[self definitionRecordFromRow:row]];
		}
		[self forget];
	}];
	return records;
}

- (WFDefinitionRecord *)definitionRecordWithId:(NSString *)definitionId
{
	__block WFDefinitionRecord *record = nil;
	[self withContext:^{
		NSArray *rows = [self fetch:WFDefinitionEntityName
		                  predicate:[NSPredicate predicateWithFormat:
		                      @"definitionId == %@", definitionId]
		                       sort:nil
		                      limit:1];
		record = [self definitionRecordFromRow:[rows lastObject]];
		[self forget];
	}];
	return record;
}

- (NSArray<WFDecisionRecord *> *)decisionRecords:(NSPredicate *)predicate limit:(NSUInteger)limit
{
	return [self records:WFDecisionEntityName matching:predicate limit:limit];
}

- (NSArray<WFDecisionRecord *> *)records:(NSString *)entity matching:(NSPredicate *)predicate limit:(NSUInteger)limit
{
	NSMutableArray *records = [NSMutableArray array];
	[self withContext:^{
		NSArray *rows = [self fetch:entity
		                  predicate:predicate
		                       sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"key" ascending:YES],
		                               [NSSortDescriptor sortDescriptorWithKey:@"version" ascending:NO] ]
		                      limit:limit];
		for (NSManagedObject *row in rows) {
			[records addObject:[self decisionRecordFromRow:row]];
		}
		[self forget];
	}];
	return records;
}

- (NSArray<WFDecisionRecord *> *)decisionRecordsInDeployment:(NSString *)deploymentId
{
	return [self decisionRecords:[NSPredicate predicateWithFormat:@"deployment.deploymentId == %@", deploymentId]
	                       limit:0];
}

- (NSArray<WFDecisionRecord *> *)decisionRecordsForKey:(NSString *)key
                                               version:(NSInteger)version
                                            versionTag:(NSString *)versionTag
                                               tenants:(NSArray *)tenants
{
	NSMutableArray *records = [NSMutableArray array];
	if (key == nil) {
		return records;
	}
	[self withContext:^{
		for (WFDecisionRecordEntity *row in [self latestOfEachTenant:WFDecisionEntityName key:key
		                                                     version:version versionTag:versionTag
		                                                     tenants:tenants]) {
			[records addObject:[self decisionRecordFromRow:row]];
		}
		[self forget];
	}];
	return records;
}

- (WFDecisionRecord *)decisionRecordWithId:(NSString *)definitionId
{
	if (definitionId == nil) {
		return nil;
	}
	return [[self decisionRecords:[NSPredicate predicateWithFormat:@"definitionId == %@", definitionId] limit:1]
		firstObject];
}

- (NSArray<WFCaseRecord *> *)caseRecordsInDeployment:(NSString *)deploymentId
{
	return (NSArray<WFCaseRecord *> *)[self records:WFCaseEntityName
	                                       matching:[NSPredicate predicateWithFormat:@"deployment.deploymentId == %@",
	                                                    deploymentId]
	                                          limit:0];
}

- (NSArray<WFCaseRecord *> *)caseRecordsForKey:(NSString *)key
                                       version:(NSInteger)version
                                       tenants:(NSArray *)tenants
{
	NSMutableArray *records = [NSMutableArray array];
	if (key == nil) {
		return records;
	}
	[self withContext:^{
		for (WFCaseRecordEntity *row in [self latestOfEachTenant:WFCaseEntityName key:key version:version
		                                              versionTag:nil tenants:tenants]) {
			[records addObject:[self decisionRecordFromRow:(WFDecisionRecordEntity *)row]];
		}
		[self forget];
	}];
	return records;
}

- (WFCaseRecord *)caseRecordWithId:(NSString *)definitionId
{
	if (definitionId == nil) {
		return nil;
	}
	return (WFCaseRecord *)[[self records:WFCaseEntityName
	                             matching:[NSPredicate predicateWithFormat:@"definitionId == %@", definitionId]
	                                limit:1] firstObject];
}

@end
