#import "WFBuiltDeployment.h"
#import <CoreData/CoreData.h>
#import "WFDeployment+Internal.h"
#import "WFBpmn.h"
#import "WFDecision.h"
#import "WFCase.h"
#import "WFStore.h"
#import "WFTypes.h"
#import "WFRuntimeService.h"
#import "WFProcessEngine+Internal.h"

NSString * const WFBuiltDeploymentExtension = @"wfdeployment";

/* What Deployment.plist is written as; one that says more is refused. */
static const NSInteger WFBuiltDeploymentFormat = 1;

static NSString * const WFManifestName = @"Deployment.plist";
NSString * const WFMigrationPlanResource = @"migration.plist";
static NSString * const WFResourcesDirectory = @"Resources";

static id
WFBuiltFail(NSError **error, NSString *format, ...)
{
	if (error != NULL) {
		va_list args;
		va_start(args, format);
		NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
		va_end(args);
		*error = [NSError errorWithDomain:WFErrorDomain code:WFErrorInvalidDefinition
		                         userInfo:@{ NSLocalizedDescriptionKey: message }];
	}
	return nil;
}

@interface WFBuiltDeployment ()
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite, copy) NSDictionary<NSString *, NSData *> *resources;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *processKeys;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *decisionKeys;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *caseKeys;
@end

/* The migration plans a deployment ships, by process key: each one's
 * Activities (source id to target id) and MapEqualActivities (YES unless
 * NO). nil, with a message, for a file that is not such plans. */
static NSDictionary<NSString *, NSDictionary *> *
WFMigrationPlansIn(NSDictionary<NSString *, NSData *> *resources, NSString **problem)
{
	NSData *data = [resources objectForKey:WFMigrationPlanResource];
	if (data == nil) {
		return @{};
	}
	id plans = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
	if (![plans isKindOfClass:[NSDictionary class]]) {
		*problem = @"it is not a property list of plans by process key";
		return nil;
	}
	for (NSString *key in plans) {
		NSDictionary *plan = [plans objectForKey:key];
		id activities = [plan isKindOfClass:[NSDictionary class]] ? [plan objectForKey:@"Activities"] : nil;
		if (![plan isKindOfClass:[NSDictionary class]]
		    || (activities != nil && ![activities isKindOfClass:[NSDictionary class]])) {
			*problem = [NSString stringWithFormat:@"%@: a plan has Activities (source to target) and "
				@"MapEqualActivities", key];
			return nil;
		}
		for (id source in activities) {
			if (![source isKindOfClass:[NSString class]]
			    || ![[activities objectForKey:source] isKindOfClass:[NSString class]]) {
				*problem = [NSString stringWithFormat:@"%@: Activities maps activity ids to activity ids", key];
				return nil;
			}
		}
	}
	return plans;
}

/* Whether the node is the scope's, or a subprocess's in it. */
static BOOL
WFHasNode(WFProcessDefinition *scope, NSString *nodeId)
{
	if ([scope.nodes objectForKey:nodeId] != nil) {
		return YES;
	}
	for (WFFlowNode *node in [scope.nodes allValues]) {
		if ([node isKindOfClass:[WFSubProcess class]] && WFHasNode([(WFSubProcess *)node innerDefinition], nodeId)) {
			return YES;
		}
	}
	return NO;
}

@implementation WFBuiltDeployment

+ (NSDictionary<NSString *, NSData *> *)resourcesInDirectory:(NSURL *)directory error:(NSError **)error
{
	NSFileManager *files = [NSFileManager defaultManager];
	NSString *root = [directory path];
	BOOL isDirectory = NO;
	if (![files fileExistsAtPath:root isDirectory:&isDirectory] || !isDirectory) {
		return WFBuiltFail(error, @"%@ is not a directory", root);
	}
	NSMutableDictionary *resources = [NSMutableDictionary dictionary];
	for (NSString *path in [files enumeratorAtPath:root]) {
		NSString *full = [root stringByAppendingPathComponent:path];
		BOOL nested = NO;
		BOOL hidden = NO;
		for (NSString *component in [path pathComponents]) {
			hidden = hidden || [component hasPrefix:@"."];
		}
		if (hidden || ([files fileExistsAtPath:full isDirectory:&nested] && nested)) {
			continue;
		}
		NSData *bytes = [NSData dataWithContentsOfFile:full];
		if (bytes == nil) {
			return WFBuiltFail(error, @"%@ cannot be read", full);
		}
		[resources setObject:bytes forKey:path];
	}
	return resources;
}

+ (instancetype)deploymentNamed:(NSString *)name
                      resources:(NSDictionary<NSString *, NSData *> *)resources
                       problems:(NSArray<WFProblem *> **)problems
{
	NSArray *found = [WFDeploymentChecker problemsInResources:resources];
	if ([name length] == 0 || [resources count] == 0) {
		/* What the repository refuses before it reads anything. */
		found = [found arrayByAddingObjectsFromArray:[self problemsOfName:name resources:resources]];
	}
	found = [found arrayByAddingObjectsFromArray:[self problemsOfMigrationPlansIn:resources]];
	if (problems != NULL) {
		*problems = found;
	}
	if ([found count] > 0) {
		return nil;
	}
	NSMutableArray *processKeys = [NSMutableArray array], *decisionKeys = [NSMutableArray array];
	NSMutableArray *caseKeys = [NSMutableArray array];
	for (NSString *path in [[resources allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		NSData *bytes = [resources objectForKey:path];
		if (WFIsBpmnResource(path)) {
			for (WFProcessDefinition *definition in [WFBpmnReader definitionsFromData:bytes error:NULL]) {
				[processKeys addObject:definition.processId];
			}
		} else if (WFIsDmnResource(path)) {
			for (WFDecisionDefinition *decision in [WFDmnReader decisionsFromData:bytes error:NULL]) {
				[decisionKeys addObject:decision.key];
			}
		} else if (WFIsCmmnResource(path)) {
			for (WFCaseDefinition *definition in [WFCmmnReader casesFromData:bytes error:NULL]) {
				[caseKeys addObject:definition.key];
			}
		}
	}
	WFBuiltDeployment *deployment = [[self alloc] init];
	deployment.name = name;
	deployment.resources = resources;
	deployment.processKeys = processKeys;
	deployment.decisionKeys = decisionKeys;
	deployment.caseKeys = caseKeys;
	return deployment;
}

/* What is wrong with the migration plans: a process the deployment does
 * not have, a target activity its process does not have. */
+ (NSArray<WFProblem *> *)problemsOfMigrationPlansIn:(NSDictionary<NSString *, NSData *> *)resources
{
	NSString *problem = nil;
	NSDictionary *plans = WFMigrationPlansIn(resources, &problem);
	NSMutableArray *found = [NSMutableArray array];
	if (plans == nil) {
		[found addObject:[WFProblem problemWithMessage:[NSString stringWithFormat:@"%@: %@",
			WFMigrationPlanResource, problem]]];
		return found;
	}
	NSMutableDictionary *processes = [NSMutableDictionary dictionary];
	for (NSString *path in resources) {
		if (WFIsBpmnResource(path)) {
			for (WFProcessDefinition *definition in [WFBpmnReader definitionsFromData:[resources objectForKey:path]
			                                                                    error:NULL]) {
				[processes setObject:definition forKey:definition.processId];
			}
		}
	}
	for (NSString *key in [[plans allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		WFProcessDefinition *definition = [processes objectForKey:key];
		if (definition == nil) {
			[found addObject:[WFProblem problemWithMessage:[NSString stringWithFormat:
				@"%@: %@ is not a process of the deployment", WFMigrationPlanResource, key]]];
			continue;
		}
		NSDictionary *activities = [[plans objectForKey:key] objectForKey:@"Activities"];
		for (NSString *source in [[activities allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
			NSString *target = [activities objectForKey:source];
			if (!WFHasNode(definition, target)) {
				[found addObject:[WFProblem problemWithMessage:[NSString stringWithFormat:
					@"%@: %@: %@ is mapped to %@, which the process has not", WFMigrationPlanResource, key, source,
					target]]];
			}
		}
	}
	return found;
}

/* A problem the checker has no resource for: the deployment's own. */
+ (NSArray<WFProblem *> *)problemsOfName:(NSString *)name resources:(NSDictionary *)resources
{
	NSError *error = nil;
	WFBuiltFail(&error, [name length] == 0 ? @"a deployment needs a name" : @"a deployment needs at least one resource");
	return @[ [WFProblem problemWithMessage:[error localizedDescription]] ];
}

+ (instancetype)deploymentWithContentsOfURL:(NSURL *)url error:(NSError **)error
{
	NSData *data = [NSData dataWithContentsOfURL:[url URLByAppendingPathComponent:WFManifestName]];
	id manifest = data != nil ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL]
		: nil;
	if (![manifest isKindOfClass:[NSDictionary class]]) {
		return WFBuiltFail(error, @"%@ is not a built deployment: it has no %@", [url path], WFManifestName);
	}
	if ([[manifest objectForKey:@"Format"] integerValue] > WFBuiltDeploymentFormat) {
		return WFBuiltFail(error, @"%@ was built by a newer WorkflowKit", [url path]);
	}
	NSString *name = [manifest objectForKey:@"Name"];
	NSArray *paths = [manifest objectForKey:@"Resources"];
	if (![name isKindOfClass:[NSString class]] || ![paths isKindOfClass:[NSArray class]]) {
		return WFBuiltFail(error, @"%@: its %@ names no deployment", [url path], WFManifestName);
	}
	NSURL *root = [url URLByAppendingPathComponent:WFResourcesDirectory];
	NSMutableDictionary *resources = [NSMutableDictionary dictionary];
	for (NSString *path in paths) {
		NSData *bytes = [NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:path]];
		if (bytes == nil) {
			return WFBuiltFail(error, @"%@: its resource %@ is missing", [url path], path);
		}
		[resources setObject:bytes forKey:path];
	}
	WFBuiltDeployment *deployment = [[self alloc] init];
	deployment.name = name;
	deployment.resources = resources;
	deployment.processKeys = [manifest objectForKey:@"Processes"] ?: @[];
	deployment.decisionKeys = [manifest objectForKey:@"Decisions"] ?: @[];
	deployment.caseKeys = [manifest objectForKey:@"Cases"] ?: @[];
	return deployment;
}

- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error
{
	NSFileManager *files = [NSFileManager defaultManager];
	/* Written beside, then moved in: a build that fails leaves what was
	 * there. */
	NSURL *partial = [[url URLByDeletingLastPathComponent]
		URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.partial", [url lastPathComponent]]];
	[files removeItemAtURL:partial error:NULL];
	NSURL *root = [partial URLByAppendingPathComponent:WFResourcesDirectory];
	if (![files createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:error]) {
		return NO;
	}
	NSArray *paths = [[self.resources allKeys] sortedArrayUsingSelector:@selector(compare:)];
	for (NSString *path in paths) {
		NSURL *file = [root URLByAppendingPathComponent:path];
		if (![files createDirectoryAtURL:[file URLByDeletingLastPathComponent] withIntermediateDirectories:YES
		                      attributes:nil error:error]
		    || ![[self.resources objectForKey:path] writeToURL:file options:NSDataWritingAtomic error:error]) {
			[files removeItemAtURL:partial error:NULL];
			return NO;
		}
	}
	NSDictionary *manifest = @{ @"Format": @(WFBuiltDeploymentFormat), @"Name": self.name, @"Resources": paths,
	                            @"Processes": self.processKeys ?: @[], @"Decisions": self.decisionKeys ?: @[],
	                            @"Cases": self.caseKeys ?: @[] };
	NSData *data = [NSPropertyListSerialization dataWithPropertyList:manifest format:NSPropertyListXMLFormat_v1_0
	                                                         options:0 error:error];
	if (data == nil || ![data writeToURL:[partial URLByAppendingPathComponent:WFManifestName] options:0 error:error]) {
		[files removeItemAtURL:partial error:NULL];
		return NO;
	}
	[files removeItemAtURL:url error:NULL];
	if (![files moveItemAtURL:partial toURL:url error:error]) {
		[files removeItemAtURL:partial error:NULL];
		return NO;
	}
	return YES;
}

@end

@implementation WFRepositoryService (WFBuiltDeployments)

- (WFDeployment *)deployBuiltDeployment:(WFBuiltDeployment *)deployment error:(NSError **)error
{
	return [[self deployBuiltDeployments:@[ deployment ] withdrawingOthers:NO error:error] firstObject];
}

- (NSArray<WFDeployment *> *)deployBuiltDeployments:(NSArray<WFBuiltDeployment *> *)deployments
                                              error:(NSError **)error
{
	return [self deployBuiltDeployments:deployments withdrawingOthers:YES error:error];
}

- (NSArray<WFDeployment *> *)deployBuiltDeployments:(NSArray<WFBuiltDeployment *> *)deployments
                                  withdrawingOthers:(BOOL)withdrawing
                                              error:(NSError **)error
{
	WFStore *store = [self wf_store];
	NSMutableArray *deployed = nil;
	NSError *failure = nil;
	/* All in one save; run again when another launch saved first, or when
	 * the database gave the batch up to let another finish -- a deadlock
	 * between two launches' saves, reported only as a failed statement. A
	 * failure that lasts is the answer after the last attempt. */
	for (NSUInteger attempt = 0; attempt < 10 && deployed == nil; attempt++) {
		NSMutableArray *stored = [NSMutableArray array];
		BOOL ok = [store inDeploymentBatch:^BOOL(NSError **batchError) {
			for (WFBuiltDeployment *each in deployments) {
				WFDeployment *deployment = [self wf_deployResources:each.resources name:each.name tenantId:nil
				                                   filterDuplicates:YES built:YES error:batchError];
				if (deployment == nil) {
					if (batchError != NULL && *batchError != nil) {
						*batchError = [NSError errorWithDomain:[*batchError domain] code:[*batchError code]
							userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"deployment %@: %@",
								each.name, [*batchError localizedDescription]],
							            NSUnderlyingErrorKey: *batchError }];
					}
					return NO;
				}
				[stored addObject:deployment];
			}
			return YES;
		} error:&failure];
		if (ok) {
			deployed = stored;
		} else if (!([[failure domain] isEqualToString:WFErrorDomain] && [failure code] == WFErrorConflict)
		           && !([[failure domain] isEqualToString:NSCocoaErrorDomain]
		                && [failure code] == NSPersistentStoreOperationError)) {
			break;
		}
	}
	if (deployed == nil) {
		if (error != NULL) {
			*error = failure;
		}
		return nil;
	}
	if (self.didStoreDeployment != nil) {
		self.didStoreDeployment();
	}
	if ((withdrawing && ![self withdrawAllBut:deployments error:error])
	    || ![self migrateInstancesFor:deployments error:error]) {
		return nil;
	}
	return deployed;
}

/* What was built and is not among these any more is suspended, and
 * withdrawn; what is among them again is activated. */
- (BOOL)withdrawAllBut:(NSArray<WFBuiltDeployment *> *)deployments error:(NSError **)error
{
	WFStore *store = [self wf_store];
	NSSet *shipped = [NSSet setWithArray:[deployments valueForKey:@"name"]];
	for (WFDeploymentRecord *record in [store latestBuiltDeployments]) {
		BOOL dropped = ![shipped containsObject:record.name];
		if (dropped == record.withdrawn) {
			continue;
		}
		for (WFDefinitionRecord *definition in [store definitionRecordsInDeployment:record.deploymentId]) {
			BOOL ok = dropped ? [self suspendDefinition:definition.definitionId includeInstances:NO error:error]
				: [self activateDefinition:definition.definitionId includeInstances:NO error:error];
			if (!ok) {
				return NO;
			}
		}
		if (![store setWithdrawn:dropped ofDeployment:record.deploymentId error:error]) {
			return NO;
		}
	}
	return YES;
}

/* The instances of a process's older versions moved to its latest, where
 * its deployment ships a plan for it. */
- (BOOL)migrateInstancesFor:(NSArray<WFBuiltDeployment *> *)deployments error:(NSError **)error
{
	WFStore *store = [self wf_store];
	WFRuntimeService *runtime = [self wf_engine].runtimeService;
	for (WFBuiltDeployment *each in deployments) {
		NSString *problem = nil;
		NSDictionary *plans = WFMigrationPlansIn(each.resources, &problem) ?: @{};
		for (NSString *key in [[plans allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
			WFProcessDefinition *latest = [self wf_definitionForKey:key version:0 versionTag:nil
			                                                tenants:@[ [NSNull null] ] error:error];
			if (latest == nil) {
				return NO;
			}
			NSDictionary *spec = [plans objectForKey:key];
			NSDictionary *running = [store runningInstancesOfOlderVersionsOf:key tenantId:nil];
			for (NSString *definitionId in [[running allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
				WFMigrationPlan *plan = [WFMigrationPlan planFromDefinition:definitionId
				                                               toDefinition:latest.definitionId];
				NSDictionary *activities = [spec objectForKey:@"Activities"];
				for (NSString *source in [[activities allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
					[plan mapActivity:source toActivity:[activities objectForKey:source]];
				}
				if (![[spec objectForKey:@"MapEqualActivities"] isEqual:@NO]) {
					[plan mapEqualActivities];
				}
				NSError *failure = nil;
				if (![runtime migrateProcessInstances:[running objectForKey:definitionId] plan:plan error:&failure]) {
					WFProcessDefinition *old = [self definitionWithId:definitionId error:NULL];
					if (error != NULL) {
						*error = [NSError errorWithDomain:WFErrorDomain code:[failure code] userInfo:@{
							NSLocalizedDescriptionKey: [NSString stringWithFormat:
								@"deployment %@: migrating %@ version %ld to version %ld: %@", each.name, key,
								(long)old.version, (long)latest.version, [failure localizedDescription]],
							NSUnderlyingErrorKey: failure }];
					}
					return NO;
				}
			}
		}
	}
	return YES;
}

- (NSArray<WFDeployment *> *)deployBuiltDeploymentsInBundle:(NSBundle *)bundle error:(NSError **)error
{
	NSMutableArray *built = [NSMutableArray array];
	NSArray *paths = [[bundle pathsForResourcesOfType:WFBuiltDeploymentExtension inDirectory:nil]
		sortedArrayUsingSelector:@selector(compare:)];
	for (NSString *path in paths) {
		WFBuiltDeployment *each = [WFBuiltDeployment deploymentWithContentsOfURL:[NSURL fileURLWithPath:path] error:error];
		if (each == nil) {
			return nil;
		}
		[built addObject:each];
	}
	return [self deployBuiltDeployments:built error:error];
}

@end

@implementation WFProcessEngine (WFTesting)

+ (instancetype)testEngineWithDeploymentsInBundle:(NSBundle *)bundle error:(NSError **)error
{
	WFStore *store = [WFStore inMemoryStore:error];
	if (store == nil) {
		return nil;
	}
	WFProcessEngine *engine = [[self alloc] initWithStore:store];
	engine.historyLevel = WFHistoryLevelFull;
	engine.jobExecutorActive = NO;
	if (![engine openWithError:error]) {
		return nil;
	}
	if ([engine.repositoryService deployBuiltDeploymentsInBundle:bundle error:error] == nil) {
		[engine close];
		return nil;
	}
	return engine;
}

@end
