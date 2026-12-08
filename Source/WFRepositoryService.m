#import "WFRepositoryService.h"
#import "WFProcessDefinition+Repository.h"
#import "WFDecision+Repository.h"
#import "WFCase+Repository.h"
#import "WFStore.h"
#import "WFBpmn.h"
#import "WFFlowElements.h"
#import "WFDuration.h"
#import "WFTimers.h"
#import "WFProcessEngine+Internal.h"
#import "WFCommandContext.h"
#import "WFDeployment+Internal.h"

static NSError *
WFRepositoryError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain
	                           code:code
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}

NSArray *
WFTenantSelection(NSString *tenantId)
{
	return @[ tenantId ?: (id)[NSNull null] ];
}

/*
 * The one of the latest records, one per tenant, a lookup among the
 * tenants picks: a tenant's own before a shared one, when tenants are
 * named. Several tenants' are an error, as none is.
 */
static id
WFPickTenant(NSArray *records, NSArray *tenants, NSString *what, NSError **error)
{
	if (tenants != nil && [records count] > 1) {
		NSMutableArray *own = [NSMutableArray array];
		for (id record in records) {
			if ([(WFDefinitionRecord *)record tenantId] != nil) {
				[own addObject:record];
			}
		}
		records = own;
	}
	if ([records count] == 1) {
		return [records firstObject];
	}
	if (error != NULL) {
		/* "review tagged 1.0" is missing as "no version of review tagged 1.0". */
		NSRange tagged = [what rangeOfString:@" tagged "];
		*error = [records count] == 0
			? WFRepositoryError(WFErrorInvalidDefinition, [NSString stringWithFormat:@"%@ is %@deployed%@",
				tagged.location != NSNotFound ? [@"no version of " stringByAppendingString:what] : what,
				tagged.location != NSNotFound ? @"" : @"not ",
				[tenants count] == 1 && [tenants firstObject] != [NSNull null]
					? [NSString stringWithFormat:@" for tenant %@", [tenants firstObject]] : @""])
			: WFRepositoryError(WFErrorConflict, [NSString stringWithFormat:
				@"%@ is deployed for several tenants: name the tenant", what]);
	}
	return nil;
}

@interface WFDeployment ()
@property (nonatomic, readwrite, copy) NSString *deploymentId;
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite, copy) NSDate *deployedAt;
@property (nonatomic, readwrite, copy) NSString *tenantId;
@property (nonatomic, readwrite, copy) NSArray<WFProcessDefinition *> *definitions;
@property (nonatomic, readwrite, copy) NSArray<WFDecisionDefinition *> *decisions;
@property (nonatomic, readwrite, copy) NSArray<WFCaseDefinition *> *cases;
@end

@implementation WFDeployment
@end

@implementation WFRepositoryService
{
	WFStore *_store;
	/* Definition id to its definition. Definitions are immutable, so a
	 * cached one never goes stale. */
	NSMutableDictionary<NSString *, WFProcessDefinition *> *_cache;
	/* The same for decisions, and cases. */
	NSMutableDictionary<NSString *, WFDecisionDefinition *> *_decisions;
	NSMutableDictionary<NSString *, WFCaseDefinition *> *_cases;
	void (^_didStoreDeployment)(void);
	__weak WFProcessEngine *_engine;
}

- (void)wf_setEngine:(WFProcessEngine *)engine
{
	_engine = engine;
}

- (WFProcessEngine *)wf_engine
{
	return _engine;
}

- (WFStore *)wf_store
{
	return _store;
}

- (BOOL)setSuspended:(BOOL)suspended
          definition:(NSString *)definitionId
    includeInstances:(BOOL)includeInstances
               error:(NSError **)error
{
	WFProcessEngine *engine = _engine;
	BOOL ok = [engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		[command setSuspended:suspended definition:definitionId includeInstances:includeInstances];
		return YES;
	} error:error];
	if (ok && !suspended) {
		[engine wf_reschedule];
	}
	return ok;
}

- (BOOL)suspendDefinition:(NSString *)definitionId
         includeInstances:(BOOL)includeInstances
                    error:(NSError **)error
{
	return [self setSuspended:YES definition:definitionId includeInstances:includeInstances error:error];
}

- (BOOL)activateDefinition:(NSString *)definitionId
          includeInstances:(BOOL)includeInstances
                     error:(NSError **)error
{
	return [self setSuspended:NO definition:definitionId includeInstances:includeInstances error:error];
}

- (BOOL)isDefinitionSuspended:(NSString *)definitionId
{
	return [_store definitionRecordWithId:definitionId].suspended;
}

- (void (^)(void))didStoreDeployment
{
	return _didStoreDeployment;
}

- (void)setDidStoreDeployment:(void (^)(void))block
{
	_didStoreDeployment = [block copy];
}

- (instancetype)initWithStore:(WFStore *)store
{
	self = [super init];
	if (self) {
		_store = store;
		_cache = [NSMutableDictionary dictionary];
		_decisions = [NSMutableDictionary dictionary];
		_cases = [NSMutableDictionary dictionary];
	}
	return self;
}

/* Every executable process in the deployment's BPMN resources, as parsed
 * definitions paired with the resource they came from. */
- (NSArray *)parseResources:(NSDictionary<NSString *, NSData *> *)resources
                      error:(NSError **)error
{
	NSMutableArray *parsed = [NSMutableArray array];
	NSMutableSet *keys = [NSMutableSet set];
	for (NSString *name in [[resources allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		if (!WFIsBpmnResource(name)) {
			continue;
		}
		NSError *parseError = nil;
		NSArray *definitions = [WFBpmnReader definitionsFromData:[resources objectForKey:name]
		                                                   error:&parseError];
		if (definitions == nil) {
			if (error != NULL) {
				*error = WFRepositoryError(WFErrorInvalidBpmn,
					[NSString stringWithFormat:@"%@: %@", name,
						[parseError localizedDescription]]);
			}
			return nil;
		}
		for (WFProcessDefinition *definition in definitions) {
			if ([keys containsObject:definition.processId]) {
				if (error != NULL) {
					*error = WFRepositoryError(WFErrorInvalidDefinition,
						[NSString stringWithFormat:
							@"process %@ is defined twice in one deployment",
							definition.processId]);
				}
				return nil;
			}
			[keys addObject:definition.processId];
			[parsed addObject:@[ definition, name ]];
		}
	}
	return parsed;
}

/* Every decision in the deployment's DMN resources, paired with the
 * resource it came from. */
- (NSArray *)parseDecisions:(NSDictionary<NSString *, NSData *> *)resources
                      error:(NSError **)error
{
	NSMutableArray *parsed = [NSMutableArray array];
	NSMutableSet *keys = [NSMutableSet set];
	for (NSString *name in [[resources allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		if (!WFIsDmnResource(name)) {
			continue;
		}
		NSError *parseError = nil;
		NSArray *decisions = [WFDmnReader decisionsFromData:[resources objectForKey:name] error:&parseError];
		if (decisions == nil) {
			if (error != NULL) {
				*error = WFRepositoryError(WFErrorInvalidDmn,
					[NSString stringWithFormat:@"%@: %@", name, [parseError localizedDescription]]);
			}
			return nil;
		}
		for (WFDecisionDefinition *decision in decisions) {
			if ([keys containsObject:decision.key]) {
				if (error != NULL) {
					*error = WFRepositoryError(WFErrorInvalidDefinition, [NSString stringWithFormat:
						@"decision %@ is defined twice in one deployment", decision.key]);
				}
				return nil;
			}
			[keys addObject:decision.key];
			[parsed addObject:@[ decision, name ]];
		}
	}
	return parsed;
}

/* Every case in the deployment's CMMN resources, paired with the
 * resource it came from. */
- (NSArray *)parseCases:(NSDictionary<NSString *, NSData *> *)resources error:(NSError **)error
{
	NSMutableArray *parsed = [NSMutableArray array];
	NSMutableSet *keys = [NSMutableSet set];
	for (NSString *name in [[resources allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		if (!WFIsCmmnResource(name)) {
			continue;
		}
		NSError *parseError = nil;
		NSArray *cases = [WFCmmnReader casesFromData:[resources objectForKey:name] error:&parseError];
		if (cases == nil) {
			if (error != NULL) {
				*error = WFRepositoryError(WFErrorInvalidCmmn,
					[NSString stringWithFormat:@"%@: %@", name, [parseError localizedDescription]]);
			}
			return nil;
		}
		for (WFCaseDefinition *definition in cases) {
			if ([keys containsObject:definition.key]) {
				if (error != NULL) {
					*error = WFRepositoryError(WFErrorInvalidDefinition, [NSString stringWithFormat:
						@"case %@ is defined twice in one deployment", definition.key]);
				}
				return nil;
			}
			NSError *refusal = [WFCaseDeploymentRefusals(definition, resources) firstObject];
			if (refusal != nil) {
				if (error != NULL) {
					*error = refusal;
				}
				return nil;
			}
			[keys addObject:definition.key];
			[parsed addObject:@[ definition, name ]];
		}
	}
	return parsed;
}

- (WFCaseDefinition *)stampCase:(WFCaseDefinition *)parsed with:(WFCaseRecord *)record
{
	WFCaseDefinition *definition = [parsed wf_deployedCopyWithVersion:record.version
	                                                     definitionId:record.definitionId
	                                                     deploymentId:record.deploymentId
	                                                     resourceName:record.resourceName
	                                                         tenantId:record.tenantId];
	@synchronized (_cases) {
		[_cases setObject:definition forKey:definition.definitionId];
	}
	return definition;
}

- (WFCaseDefinition *)caseForRecord:(WFCaseRecord *)record error:(NSError **)error
{
	@synchronized (_cases) {
		WFCaseDefinition *cached = [_cases objectForKey:record.definitionId];
		if (cached != nil) {
			return cached;
		}
	}
	WFDeploymentRecord *deployment = [_store deploymentWithId:record.deploymentId];
	NSData *bytes = [deployment.resources objectForKey:record.resourceName];
	NSArray *parsed = bytes != nil ? [WFCmmnReader casesFromData:bytes error:error] : nil;
	for (WFCaseDefinition *candidate in parsed) {
		if ([candidate.key isEqualToString:record.key]) {
			return [self stampCase:candidate with:record];
		}
	}
	if ((bytes == nil || parsed != nil) && error != NULL) {
		*error = WFRepositoryError(WFErrorInvalidDefinition, [NSString stringWithFormat:
			@"resource %@ of deployment %@ no longer defines case %@",
			record.resourceName, record.deploymentId, record.key]);
	}
	return nil;
}

- (WFCaseDefinition *)latestCaseDefinitionForKey:(NSString *)key error:(NSError **)error
{
	return [self wf_caseDefinitionForKey:key version:0 tenants:nil error:error];
}

- (WFCaseDefinition *)caseDefinitionForKey:(NSString *)key version:(NSInteger)version error:(NSError **)error
{
	return [self wf_caseDefinitionForKey:key version:version tenants:nil error:error];
}

- (WFCaseDefinition *)latestCaseDefinitionForKey:(NSString *)key
                                        tenantId:(NSString *)tenantId
                                           error:(NSError **)error
{
	return [self wf_caseDefinitionForKey:key version:0 tenants:WFTenantSelection(tenantId) error:error];
}

- (WFCaseDefinition *)caseDefinitionForKey:(NSString *)key
                                   version:(NSInteger)version
                                  tenantId:(NSString *)tenantId
                                     error:(NSError **)error
{
	return [self wf_caseDefinitionForKey:key version:version tenants:WFTenantSelection(tenantId) error:error];
}

- (WFCaseDefinition *)wf_caseDefinitionForKey:(NSString *)key
                                      version:(NSInteger)version
                                      tenants:(NSArray *)tenants
                                        error:(NSError **)error
{
	NSString *what = [NSString stringWithFormat:@"case %@%@", key,
		version > 0 ? [NSString stringWithFormat:@" version %ld", (long)version] : @""];
	WFCaseRecord *record = WFPickTenant([_store caseRecordsForKey:key version:version tenants:tenants],
	                                    tenants, what, error);
	return record != nil ? [self caseForRecord:record error:error] : nil;
}

- (WFCaseDefinition *)wf_caseDefinitionForKey:(NSString *)key
                                 inDeployment:(NSString *)deploymentId
                                        error:(NSError **)error
{
	for (WFCaseRecord *record in [_store caseRecordsInDeployment:deploymentId]) {
		if ([record.key isEqualToString:key]) {
			return [self caseForRecord:record error:error];
		}
	}
	if (error != NULL) {
		*error = WFRepositoryError(WFErrorInvalidDefinition, [NSString stringWithFormat:
			@"case %@ is not in deployment %@", key, deploymentId]);
	}
	return nil;
}

- (WFCaseDefinition *)caseDefinitionWithId:(NSString *)definitionId error:(NSError **)error
{
	@synchronized (_cases) {
		WFCaseDefinition *cached = definitionId != nil ? [_cases objectForKey:definitionId] : nil;
		if (cached != nil) {
			return cached;
		}
	}
	WFCaseRecord *record = [_store caseRecordWithId:definitionId];
	if (record == nil) {
		if (error != NULL) {
			*error = WFRepositoryError(WFErrorInvalidDefinition,
				[NSString stringWithFormat:@"no case definition %@", definitionId]);
		}
		return nil;
	}
	return [self caseForRecord:record error:error];
}

- (WFDecisionDefinition *)stampDecision:(WFDecisionDefinition *)parsed with:(WFDecisionRecord *)record
{
	WFDecisionDefinition *decision = [parsed wf_deployedCopyWithVersion:record.version
	                                                        definitionId:record.definitionId
	                                                        deploymentId:record.deploymentId
	                                                        resourceName:record.resourceName
	                                                            tenantId:record.tenantId];
	@synchronized (_decisions) {
		[_decisions setObject:decision forKey:decision.definitionId];
	}
	return decision;
}

- (WFDecisionDefinition *)decisionForRecord:(WFDecisionRecord *)record error:(NSError **)error
{
	@synchronized (_decisions) {
		WFDecisionDefinition *cached = [_decisions objectForKey:record.definitionId];
		if (cached != nil) {
			return cached;
		}
	}
	WFDeploymentRecord *deployment = [_store deploymentWithId:record.deploymentId];
	NSData *bytes = [deployment.resources objectForKey:record.resourceName];
	NSArray *parsed = bytes != nil ? [WFDmnReader decisionsFromData:bytes error:error] : nil;
	for (WFDecisionDefinition *candidate in parsed) {
		if ([candidate.key isEqualToString:record.key]) {
			return [self stampDecision:candidate with:record];
		}
	}
	if ((bytes == nil || parsed != nil) && error != NULL) {
		*error = WFRepositoryError(WFErrorInvalidDefinition, [NSString stringWithFormat:
			@"resource %@ of deployment %@ no longer defines decision %@",
			record.resourceName, record.deploymentId, record.key]);
	}
	return nil;
}

- (WFDecisionDefinition *)latestDecisionForKey:(NSString *)key error:(NSError **)error
{
	return [self wf_decisionForKey:key version:0 versionTag:nil tenants:nil error:error];
}

- (WFDecisionDefinition *)decisionForKey:(NSString *)key
                                 version:(NSInteger)version
                                   error:(NSError **)error
{
	return [self wf_decisionForKey:key version:version versionTag:nil tenants:nil error:error];
}

- (WFDecisionDefinition *)decisionForKey:(NSString *)key
                              versionTag:(NSString *)versionTag
                                   error:(NSError **)error
{
	return [self wf_decisionForKey:key version:0 versionTag:versionTag ?: @"" tenants:nil error:error];
}

- (WFDecisionDefinition *)latestDecisionForKey:(NSString *)key
                                      tenantId:(NSString *)tenantId
                                         error:(NSError **)error
{
	return [self wf_decisionForKey:key version:0 versionTag:nil tenants:WFTenantSelection(tenantId) error:error];
}

- (WFDecisionDefinition *)decisionForKey:(NSString *)key
                                 version:(NSInteger)version
                                tenantId:(NSString *)tenantId
                                   error:(NSError **)error
{
	return [self wf_decisionForKey:key version:version versionTag:nil tenants:WFTenantSelection(tenantId)
	                         error:error];
}

- (WFDecisionDefinition *)decisionForKey:(NSString *)key
                              versionTag:(NSString *)versionTag
                                tenantId:(NSString *)tenantId
                                   error:(NSError **)error
{
	return [self wf_decisionForKey:key version:0 versionTag:versionTag ?: @"" tenants:WFTenantSelection(tenantId)
	                         error:error];
}

- (WFDecisionDefinition *)wf_decisionForKey:(NSString *)key
                                    version:(NSInteger)version
                                 versionTag:(NSString *)versionTag
                                    tenants:(NSArray *)tenants
                                      error:(NSError **)error
{
	NSString *what = [NSString stringWithFormat:@"decision %@%@", key,
		versionTag != nil ? [NSString stringWithFormat:@" tagged %@", versionTag]
		: version > 0 ? [NSString stringWithFormat:@" version %ld", (long)version] : @""];
	WFDecisionRecord *record = WFPickTenant([_store decisionRecordsForKey:key version:version
	                                                           versionTag:versionTag tenants:tenants],
	                                        tenants, what, error);
	return record != nil ? [self decisionForRecord:record error:error] : nil;
}

- (WFDecisionDefinition *)decisionWithId:(NSString *)definitionId error:(NSError **)error
{
	@synchronized (_decisions) {
		WFDecisionDefinition *cached = [_decisions objectForKey:definitionId];
		if (cached != nil) {
			return cached;
		}
	}
	WFDecisionRecord *record = [_store decisionRecordWithId:definitionId];
	if (record == nil) {
		if (error != NULL) {
			*error = WFRepositoryError(WFErrorInvalidDefinition,
				[NSString stringWithFormat:@"no decision %@", definitionId]);
		}
		return nil;
	}
	return [self decisionForRecord:record error:error];
}

- (WFProcessDefinition *)definitionForKey:(NSString *)key
                             inDeployment:(NSString *)deploymentId
                                    error:(NSError **)error
{
	for (WFDefinitionRecord *record in [_store definitionRecordsInDeployment:deploymentId]) {
		if ([record.key isEqualToString:key]) {
			return [self definitionForRecord:record error:error];
		}
	}
	if (error != NULL) {
		*error = WFRepositoryError(WFErrorInvalidDefinition, [NSString stringWithFormat:
			@"process %@ is not in deployment %@", key, deploymentId]);
	}
	return nil;
}

- (WFDecisionDefinition *)decisionForKey:(NSString *)key
                             inDeployment:(NSString *)deploymentId
                                    error:(NSError **)error
{
	for (WFDecisionRecord *record in [_store decisionRecordsInDeployment:deploymentId]) {
		if ([record.key isEqualToString:key]) {
			return [self decisionForRecord:record error:error];
		}
	}
	if (error != NULL) {
		*error = WFRepositoryError(WFErrorInvalidDefinition, [NSString stringWithFormat:
			@"decision %@ is not in deployment %@", key, deploymentId]);
	}
	return nil;
}

- (WFProcessDefinition *)cached:(NSString *)definitionId
{
	@synchronized (_cache) {
		return [_cache objectForKey:definitionId];
	}
}

- (void)cache:(WFProcessDefinition *)definition
{
	@synchronized (_cache) {
		[_cache setObject:definition forKey:definition.definitionId];
	}
}

- (WFProcessDefinition *)stamp:(WFProcessDefinition *)parsed
                          with:(WFDefinitionRecord *)record
{
	WFProcessDefinition *definition =
		[parsed wf_deployedCopyWithVersion:record.version
		                      definitionId:record.definitionId
		                      deploymentId:record.deploymentId
		                      resourceName:record.resourceName
		                          tenantId:record.tenantId];
	[self cache:definition];
	return definition;
}

- (WFProcessDefinition *)definitionForRecord:(WFDefinitionRecord *)record
                                       error:(NSError **)error
{
	WFProcessDefinition *definition = [self cached:record.definitionId];
	if (definition != nil) {
		return definition;
	}
	WFDeploymentRecord *deployment = [_store deploymentWithId:record.deploymentId];
	NSData *bytes = [deployment.resources objectForKey:record.resourceName];
	if (bytes == nil) {
		if (error != NULL) {
			*error = WFRepositoryError(WFErrorInvalidDefinition,
				[NSString stringWithFormat:@"resource %@ of deployment %@ is missing",
					record.resourceName, record.deploymentId]);
		}
		return nil;
	}
	NSArray *parsed = [WFBpmnReader definitionsFromData:bytes error:error];
	for (WFProcessDefinition *candidate in parsed) {
		if ([candidate.processId isEqualToString:record.key]) {
			return [self stamp:candidate with:record];
		}
	}
	if (parsed != nil && error != NULL) {
		*error = WFRepositoryError(WFErrorInvalidDefinition,
			[NSString stringWithFormat:@"%@ no longer defines process %@",
				record.resourceName, record.key]);
	}
	return nil;
}

- (WFDeployment *)deploymentFromRecord:(WFDeploymentRecord *)record
                                 error:(NSError **)error
{
	NSMutableArray *definitions = [NSMutableArray array];
	for (WFDefinitionRecord *definitionRecord in
	     [_store definitionRecordsInDeployment:record.deploymentId]) {
		WFProcessDefinition *definition = [self definitionForRecord:definitionRecord
		                                                      error:error];
		if (definition == nil) {
			return nil;
		}
		[definitions addObject:definition];
	}
	NSMutableArray *decisions = [NSMutableArray array];
	for (WFDecisionRecord *decisionRecord in [_store decisionRecordsInDeployment:record.deploymentId]) {
		WFDecisionDefinition *decision = [self decisionForRecord:decisionRecord error:error];
		if (decision == nil) {
			return nil;
		}
		[decisions addObject:decision];
	}
	NSMutableArray *cases = [NSMutableArray array];
	for (WFCaseRecord *caseRecord in [_store caseRecordsInDeployment:record.deploymentId]) {
		WFCaseDefinition *definition = [self caseForRecord:caseRecord error:error];
		if (definition == nil) {
			return nil;
		}
		[cases addObject:definition];
	}
	WFDeployment *deployment = [[WFDeployment alloc] init];
	deployment.deploymentId = record.deploymentId;
	deployment.name = record.name;
	deployment.deployedAt = record.deployedAt;
	deployment.tenantId = record.tenantId;
	deployment.definitions = definitions;
	deployment.decisions = decisions;
	deployment.cases = cases;
	return deployment;
}

- (WFDeployment *)deployResources:(NSDictionary<NSString *, NSData *> *)resources
                             name:(NSString *)name
                 filterDuplicates:(BOOL)filterDuplicates
                            error:(NSError **)error
{
	return [self deployResources:resources name:name tenantId:nil filterDuplicates:filterDuplicates error:error];
}

- (WFDeployment *)deployResources:(NSDictionary<NSString *, NSData *> *)resources
                             name:(NSString *)name
                         tenantId:(NSString *)tenantId
                 filterDuplicates:(BOOL)filterDuplicates
                            error:(NSError **)error
{
	return [self wf_deployResources:resources name:name tenantId:tenantId filterDuplicates:filterDuplicates built:NO
	                          error:error];
}

- (WFDeployment *)wf_deployResources:(NSDictionary<NSString *, NSData *> *)resources
                                name:(NSString *)name
                            tenantId:(NSString *)tenantId
                    filterDuplicates:(BOOL)filterDuplicates
                               built:(BOOL)built
                               error:(NSError **)error
{
	if ([resources count] == 0 || [name length] == 0) {
		if (error != NULL) {
			*error = WFRepositoryError(WFErrorInvalidDefinition,
				@"a deployment needs a name and at least one resource");
		}
		return nil;
	}
	if (filterDuplicates) {
		WFDeploymentRecord *previous = [_store latestDeploymentNamed:name tenantId:tenantId];
		if (previous != nil && [previous.resources isEqualToDictionary:resources]) {
			return [self deploymentFromRecord:previous error:error];
		}
	}
	/* Everything is parsed before anything is stored: a deployment with a
	 * broken resource stores nothing. */
	NSArray *parsed = [self parseResources:resources error:error];
	if (parsed == nil) {
		return nil;
	}
	NSArray *parsedDecisions = [self parseDecisions:resources error:error];
	if (parsedDecisions == nil) {
		return nil;
	}
	NSArray *parsedCases = [self parseCases:resources error:error];
	if (parsedCases == nil) {
		return nil;
	}
	for (NSArray *pair in parsed) {
		NSError *refusal = [WFDeploymentRefusals([pair objectAtIndex:0], resources) firstObject];
		if (refusal != nil) {
			if (error != NULL) {
				*error = refusal;
			}
			return nil;
		}
	}
	NSMutableArray *decisionRecords = [NSMutableArray array];
	for (NSArray *pair in parsedDecisions) {
		WFDecisionDefinition *decision = [pair objectAtIndex:0];
		WFDecisionRecord *record = [[WFDecisionRecord alloc] init];
		record.key = decision.key;
		record.name = decision.name;
		record.versionTag = decision.versionTag;
		record.resourceName = [pair objectAtIndex:1];
		[decisionRecords addObject:record];
	}
	NSMutableArray *caseRecords = [NSMutableArray array];
	for (NSArray *pair in parsedCases) {
		WFCaseDefinition *definition = [pair objectAtIndex:0];
		WFCaseRecord *record = [[WFCaseRecord alloc] init];
		record.key = definition.key;
		record.name = definition.name;
		record.resourceName = [pair objectAtIndex:1];
		[caseRecords addObject:record];
	}
	WFDeploymentRecord *deploymentRecord = [[WFDeploymentRecord alloc] init];
	deploymentRecord.deploymentId = [[NSUUID UUID] UUIDString];
	deploymentRecord.name = name;
	deploymentRecord.deployedAt = [NSDate date];
	deploymentRecord.tenantId = tenantId;
	deploymentRecord.resources = resources;
	deploymentRecord.built = built;
	NSMutableArray *records = [NSMutableArray array];
	for (NSArray *pair in parsed) {
		WFProcessDefinition *definition = [pair objectAtIndex:0];
		WFDefinitionRecord *record = [[WFDefinitionRecord alloc] init];
		record.key = definition.processId;
		record.name = definition.name;
		record.resourceName = [pair objectAtIndex:1];
		record.historyTimeToLive = definition.historyTimeToLive;
		record.versionTag = definition.versionTag;
		record.forms = WFFormsOf(definition);
		record.candidateStarterUsers = definition.candidateStarterUsers;
		record.candidateStarterGroups = definition.candidateStarterGroups;
		record.startEventId = [[definition startEvent] elementId];
		/* Each form's XForms document: deployed with it, else generated
		 * from its fields. */
		NSMutableDictionary *documents = [NSMutableDictionary dictionary];
		for (NSString *activityId in record.forms) {
			WFFormDefinition *form = [record.forms objectForKey:activityId];
			/* A model's form's, where ormtool xforms's is beside it. */
			NSString *resource = form.deploymentResourceName
				?: ([resources objectForKey:form.modelFormDocumentName ?: @""] != nil ? form.modelFormDocumentName : nil);
			if (resource != nil) {
				NSData *bytes = [resources objectForKey:resource];
				NSXMLDocument *document = bytes != nil
					? [[NSXMLDocument alloc] initWithData:bytes options:0 error:NULL] : nil;
				if (document == nil) {
					/* Refused above. */
					continue;
				}
				/* XML, not the HTML Apple's takes an <html> root for, whose
				 * element names it writes in lower case: the instance's too. */
				[document setDocumentContentKind:NSXMLDocumentXMLKind];
				[documents setObject:[document XMLString] forKey:activityId];
			} else if ([form.fields count] > 0) {
				[documents setObject:[[form XFormsDocument] XMLString] forKey:activityId];
			}
		}
		record.formDocuments = documents;
		NSMutableSet *stores = [NSMutableSet set];
		NSMutableArray *scopes = [NSMutableArray arrayWithObject:definition];
		while ([scopes count] > 0) {
			WFProcessDefinition *scope = [scopes lastObject];
			[scopes removeLastObject];
			for (WFFlowNode *node in [scope.nodes allValues]) {
				[stores addObjectsFromArray:node.dataStores];
				if ([node isKindOfClass:[WFSubProcess class]]) {
					[scopes addObject:[(WFSubProcess *)node innerDefinition]];
				}
			}
		}
		record.dataStoreNames = [stores allObjects];
		NSMutableArray *messages = [NSMutableArray array];
		NSMutableArray *signals = [NSMutableArray array];
		NSMutableArray *timers = [NSMutableArray array];
		if ([[definition startEvents] count] == 0 && [[definition instantiatingTask] messageName] != nil) {
			[messages addObject:[[definition instantiatingTask] messageName]];
		}
		/* Each start event starts on its trigger, a multiple one on each of
		 * its parts. */
		NSMutableArray *parts = [NSMutableArray array];
		NSMutableArray *partStarts = [NSMutableArray array];
		for (WFEvent *start in [definition startEvents]) {
			for (WFEvent *part in start.trigger == WFEventTriggerMultiple ? start.parts : @[ start ]) {
				[parts addObject:part];
				[partStarts addObject:start];
			}
		}
		for (NSUInteger p = 0; p < [parts count]; p++) {
			WFEvent *part = [parts objectAtIndex:p];
			WFEvent *start = [partStarts objectAtIndex:p];
			if (part.trigger == WFEventTriggerMessage) {
				[messages addObject:part.messageName];
			} else if (part.trigger == WFEventTriggerSignal) {
				[signals addObject:part.signalName];
			} else if (part.trigger == WFEventTriggerConditional) {
				record.conditionalStart = YES;
			} else if (part.trigger == WFEventTriggerTimer) {
				NSInteger attempts = WF_DEFAULT_ATTEMPTS;
				NSArray *delays = nil;
				WFParseRetryCycle(part.retryTimeCycle, &attempts, &delays);
				/* Evaluated at deployment, where there are no variables. */
				NSDate *due = nil;
				NSString *repeat = nil;
				NSError *timerError = nil;
				/* Refused above when it cannot be scheduled. */
				WFTimerSchedule(part.timer, @{}, [NSDate date], &due, &repeat, &timerError);
				NSMutableDictionary *timer = [NSMutableDictionary dictionaryWithObjectsAndKeys:due, @"due",
					start.elementId, @"activityId", [NSNumber numberWithInteger:attempts], @"attempts", nil];
				if (repeat != nil) {
					[timer setObject:repeat forKey:@"repeat"];
				}
				NSNumber *priority = start.jobPriority ?: definition.defaultJobPriority;
				if (priority != nil) {
					[timer setObject:priority forKey:@"priority"];
				}
				[timers addObject:timer];
			}
		}
		record.messageStartNames = messages;
		record.signalStartNames = signals;
		record.timerStarts = timers;
		[records addObject:record];
	}
	NSArray *stored = [_store insertDeployment:deploymentRecord
	                               definitions:records
	                                 decisions:decisionRecords
	                                     cases:caseRecords
	                                     error:error];
	if (stored == nil) {
		return nil;
	}
	/* A launch's batch says so once, when it has saved. */
	if (_didStoreDeployment != nil && !built) {
		_didStoreDeployment();
	}
	NSMutableArray *definitions = [NSMutableArray array];
	for (NSUInteger i = 0; i < [stored count]; i++) {
		[definitions addObject:[self stamp:[[parsed objectAtIndex:i] objectAtIndex:0]
		                              with:[stored objectAtIndex:i]]];
	}
	NSMutableArray *decisions = [NSMutableArray array];
	for (NSUInteger i = 0; i < [decisionRecords count]; i++) {
		[decisions addObject:[self stampDecision:[[parsedDecisions objectAtIndex:i] objectAtIndex:0]
		                                    with:[decisionRecords objectAtIndex:i]]];
	}
	NSMutableArray *cases = [NSMutableArray array];
	for (NSUInteger i = 0; i < [caseRecords count]; i++) {
		[cases addObject:[self stampCase:[[parsedCases objectAtIndex:i] objectAtIndex:0]
		                            with:[caseRecords objectAtIndex:i]]];
	}
	WFDeployment *deployment = [[WFDeployment alloc] init];
	deployment.deploymentId = deploymentRecord.deploymentId;
	deployment.name = name;
	deployment.deployedAt = deploymentRecord.deployedAt;
	deployment.tenantId = tenantId;
	deployment.definitions = definitions;
	deployment.decisions = decisions;
	deployment.cases = cases;
	return deployment;
}

- (WFDeployment *)deployDefinition:(WFProcessDefinition *)definition
                             error:(NSError **)error
{
	NSString *xml = [WFBpmnWriter XMLStringFromDefinition:definition error:error];
	if (xml == nil) {
		return nil;
	}
	NSString *resource = [definition.processId stringByAppendingString:@".bpmn"];
	return [self deployResources:@{ resource: [xml dataUsingEncoding:NSUTF8StringEncoding] }
	                        name:definition.processId
	            filterDuplicates:YES
	                       error:error];
}

- (WFDeployment *)deploymentWithId:(NSString *)deploymentId error:(NSError **)error
{
	WFDeploymentRecord *record = [_store deploymentWithId:deploymentId];
	if (record == nil) {
		if (error != NULL) {
			*error = WFRepositoryError(WFErrorUnknownElement,
				[NSString stringWithFormat:@"no deployment %@", deploymentId]);
		}
		return nil;
	}
	return [self deploymentFromRecord:record error:error];
}

- (WFProcessDefinition *)latestDefinitionForKey:(NSString *)key error:(NSError **)error
{
	return [self wf_definitionForKey:key version:0 versionTag:nil tenants:nil error:error];
}

- (WFProcessDefinition *)definitionForKey:(NSString *)key
                                  version:(NSInteger)version
                                    error:(NSError **)error
{
	return [self wf_definitionForKey:key version:version versionTag:nil tenants:nil error:error];
}

- (WFProcessDefinition *)definitionForKey:(NSString *)key
                               versionTag:(NSString *)versionTag
                                    error:(NSError **)error
{
	return [self wf_definitionForKey:key version:0 versionTag:versionTag ?: @"" tenants:nil error:error];
}

- (WFProcessDefinition *)latestDefinitionForKey:(NSString *)key
                                       tenantId:(NSString *)tenantId
                                          error:(NSError **)error
{
	return [self wf_definitionForKey:key version:0 versionTag:nil tenants:WFTenantSelection(tenantId) error:error];
}

- (WFProcessDefinition *)definitionForKey:(NSString *)key
                                  version:(NSInteger)version
                                 tenantId:(NSString *)tenantId
                                    error:(NSError **)error
{
	return [self wf_definitionForKey:key version:version versionTag:nil tenants:WFTenantSelection(tenantId)
	                           error:error];
}

- (WFProcessDefinition *)definitionForKey:(NSString *)key
                               versionTag:(NSString *)versionTag
                                 tenantId:(NSString *)tenantId
                                    error:(NSError **)error
{
	return [self wf_definitionForKey:key version:0 versionTag:versionTag ?: @"" tenants:WFTenantSelection(tenantId)
	                           error:error];
}

- (WFProcessDefinition *)wf_definitionForKey:(NSString *)key
                                     version:(NSInteger)version
                                  versionTag:(NSString *)versionTag
                                     tenants:(NSArray *)tenants
                                       error:(NSError **)error
{
	NSString *what = versionTag != nil ? [NSString stringWithFormat:@"%@ tagged %@", key, versionTag]
		: version > 0 ? [NSString stringWithFormat:@"%@ version %ld", key, (long)version] : key;
	WFDefinitionRecord *record = WFPickTenant([_store definitionRecordsForKey:key version:version
	                                                               versionTag:versionTag tenants:tenants],
	                                          tenants, what, error);
	return record != nil ? [self definitionForRecord:record error:error] : nil;
}

- (WFProcessDefinition *)definitionWithId:(NSString *)definitionId error:(NSError **)error
{
	WFProcessDefinition *definition = [self cached:definitionId];
	if (definition != nil) {
		return definition;
	}
	WFDefinitionRecord *record = [_store definitionRecordWithId:definitionId];
	if (record == nil) {
		if (error != NULL) {
			*error = WFRepositoryError(WFErrorInvalidDefinition,
				[NSString stringWithFormat:@"no definition %@", definitionId]);
		}
		return nil;
	}
	return [self definitionForRecord:record error:error];
}

@end
