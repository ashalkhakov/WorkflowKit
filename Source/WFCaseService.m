#import "WFCaseService.h"
#import "WFCaseRuntime.h"
#import "WFProcessEngine+Internal.h"
#import "WFCommandContext.h"
#import "WFEntities.h"

@interface WFCaseExecution ()
@property (nonatomic, readwrite, copy) NSString *caseExecutionId;
@property (nonatomic, readwrite, copy) NSString *caseInstanceId;
@property (nonatomic, readwrite, copy) NSString *definitionId;
@property (nonatomic, readwrite, copy) NSString *activityId;
@property (nonatomic, readwrite, copy) NSString *activityName;
@property (nonatomic, readwrite, copy) NSString *activityType;
@property (nonatomic, readwrite, copy) NSString *parentId;
@property (nonatomic, readwrite, copy) NSString *state;
@property (nonatomic, readwrite, getter=isRequired) BOOL required;
@property (nonatomic, readwrite, copy) NSString *tenantId;
@property (nonatomic, readwrite, copy) NSString *businessKey;
@property (nonatomic, readwrite, copy) NSString *superProcessInstanceId;
@property (nonatomic, readwrite, copy) NSString *superCaseInstanceId;
@end

@implementation WFCaseExecution

+ (instancetype)wf_executionWithEntity:(WFCaseExecutionEntity *)row
{
	WFCaseExecution *execution = [[WFCaseExecution alloc] init];
	execution.caseExecutionId = row.caseExecutionId;
	execution.caseInstanceId = row.caseInstanceId;
	execution.definitionId = row.definitionId;
	execution.activityId = row.activityId;
	execution.activityName = row.activityName;
	execution.activityType = row.activityType;
	execution.parentId = row.parentId;
	execution.state = row.state;
	execution.required = row.required;
	execution.tenantId = row.tenantId;
	WFCaseExecutionEntity *root = row;
	while (root.parent != nil) {
		root = root.parent;
	}
	execution.businessKey = root.businessKey;
	execution.superProcessInstanceId = root.superProcessInstanceId;
	execution.superCaseInstanceId = root.superCaseInstanceId;
	return execution;
}

- (BOOL)isCaseInstance
{
	return [self.caseExecutionId isEqualToString:self.caseInstanceId];
}

- (BOOL)isAvailable
{
	return [self.state isEqualToString:WFCaseStateAvailable];
}

- (BOOL)isEnabled
{
	return [self.state isEqualToString:WFCaseStateEnabled];
}

- (BOOL)isDisabled
{
	return [self.state isEqualToString:WFCaseStateDisabled];
}

- (BOOL)isActive
{
	return [self.state isEqualToString:WFCaseStateActive];
}

- (BOOL)isCompleted
{
	return [self.state isEqualToString:WFCaseStateCompleted];
}

- (BOOL)isTerminated
{
	return [self.state isEqualToString:WFCaseStateTerminated];
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<WFCaseExecution %@ %@ %@>", self.activityType, self.activityId, self.state];
}

@end

@implementation WFCaseService
{
	__weak WFProcessEngine *_engine;
}

- (instancetype)initWithProcessEngine:(WFProcessEngine *)engine
{
	self = [super init];
	if (self) {
		_engine = engine;
	}
	return self;
}

- (WFCaseExecution *)create:(WFCaseDefinition *(^)(NSError **error))lookup
                businessKey:(NSString *)businessKey
                  variables:(NSDictionary *)variables
                     method:(SEL)method
                      error:(NSError **)error
{
	if (![WFCommandContext areStorableVariables:variables error:error]) {
		return nil;
	}
	WFCaseDefinition *definition = lookup(error);
	if (definition == nil) {
		return nil;
	}
	__block WFCaseExecution *created = nil;
	BOOL ok = [_engine wf_runCommand:method of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		WFCaseExecutionEntity *root = [command.cases createCaseInstance:definition businessKey:businessKey
		                                                variables:variables superExecution:nil superCaseExecution:nil];
		created = root != nil ? [WFCaseExecution wf_executionWithEntity:root] : nil;
		return root != nil;
	} error:error];
	return ok ? created : nil;
}

- (WFCaseExecution *)createCaseInstanceByKey:(NSString *)key
                                 businessKey:(NSString *)businessKey
                                   variables:(NSDictionary *)variables
                                       error:(NSError **)error
{
	WFRepositoryService *repository = _engine.repositoryService;
	return [self create:^WFCaseDefinition *(NSError **lookupError) {
		return [repository latestCaseDefinitionForKey:key error:lookupError];
	} businessKey:businessKey variables:variables method:_cmd error:error];
}

- (WFCaseExecution *)createCaseInstanceByKey:(NSString *)key
                                    tenantId:(NSString *)tenantId
                                 businessKey:(NSString *)businessKey
                                   variables:(NSDictionary *)variables
                                       error:(NSError **)error
{
	WFRepositoryService *repository = _engine.repositoryService;
	return [self create:^WFCaseDefinition *(NSError **lookupError) {
		return [repository latestCaseDefinitionForKey:key tenantId:tenantId error:lookupError];
	} businessKey:businessKey variables:variables method:_cmd error:error];
}

- (WFCaseExecution *)wf_createCaseInstanceByKey:(NSString *)key
                                        tenants:(NSArray *)tenants
                                    businessKey:(NSString *)businessKey
                                      variables:(NSDictionary *)variables
                                          error:(NSError **)error
{
	WFRepositoryService *repository = _engine.repositoryService;
	return [self create:^WFCaseDefinition *(NSError **lookupError) {
		return [repository wf_caseDefinitionForKey:key version:0 tenants:tenants error:lookupError];
	} businessKey:businessKey variables:variables method:@selector(createCaseInstanceByKey:tenantId:businessKey:variables:error:)
	              error:error];
}

- (WFCaseExecution *)createCaseInstanceById:(NSString *)definitionId
                                businessKey:(NSString *)businessKey
                                  variables:(NSDictionary *)variables
                                      error:(NSError **)error
{
	WFRepositoryService *repository = _engine.repositoryService;
	return [self create:^WFCaseDefinition *(NSError **lookupError) {
		return [repository caseDefinitionWithId:definitionId error:lookupError];
	} businessKey:businessKey variables:variables method:_cmd error:error];
}

- (WFCaseExecution *)caseExecutionWithId:(NSString *)caseExecutionId error:(NSError **)error
{
	__block WFCaseExecution *found = nil;
	BOOL ok = [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		WFCaseExecutionEntity *row = [command.cases caseExecutionWithId:caseExecutionId];
		found = row != nil ? [WFCaseExecution wf_executionWithEntity:row] : nil;
		return row != nil;
	} error:error];
	return ok ? found : nil;
}

- (NSArray<WFCaseExecution *> *)executionsMatching:(NSPredicate *)predicate method:(SEL)method
{
	NSMutableArray *executions = [NSMutableArray array];
	[_engine wf_runCommand:method of:self body:^BOOL(WFCommandContext *command, NSError **error) {
		(void)error;
		for (WFCaseExecutionEntity *row in [command fetch:@"WFCaseExecution" predicate:predicate
		                                            sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"createdAt"
		                                                                                  ascending:YES] ]
		                                           limit:0]) {
			[executions addObject:[WFCaseExecution wf_executionWithEntity:row]];
		}
		return YES;
	} error:NULL];
	return executions;
}

- (NSArray<WFCaseExecution *> *)caseExecutionsOfCaseInstance:(NSString *)caseInstanceId
{
	return [self executionsMatching:[NSPredicate predicateWithFormat:@"caseInstanceId == %@", caseInstanceId ?: @""]
	                         method:_cmd];
}

- (NSArray<WFCaseExecution *> *)caseInstancesForKey:(NSString *)key
{
	NSMutableArray *conditions = [NSMutableArray arrayWithObject:[NSPredicate predicateWithFormat:@"parent == nil"]];
	if (key != nil) {
		NSMutableArray *ids = [NSMutableArray array];
		/* Every version's, of every tenant: the definition ids of the key. */
		[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **error) {
			(void)error;
			for (WFCaseRecordEntity *row in [command fetch:@"WFCaseRecord"
			                                     predicate:[NSPredicate predicateWithFormat:@"key == %@", key]
			                                          sort:nil
			                                         limit:0]) {
				[ids addObject:row.definitionId];
			}
			return YES;
		} error:NULL];
		[conditions addObject:[NSPredicate predicateWithFormat:@"definitionId IN %@", ids]];
	}
	return [self executionsMatching:[NSCompoundPredicate andPredicateWithSubpredicates:conditions] method:_cmd];
}

/* One case worker's step on an execution, in a command of its own. */
- (BOOL)on:(NSString *)caseExecutionId
 variables:(NSDictionary *)variables
    method:(SEL)method
      step:(BOOL (^)(WFCommandContext *command, WFCaseExecutionEntity *execution))step
     error:(NSError **)error
{
	if (![WFCommandContext areStorableVariables:variables error:error]) {
		return NO;
	}
	return [_engine wf_runCommand:method of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		WFCaseExecutionEntity *execution = [command.cases caseExecutionWithId:caseExecutionId];
		if (execution == nil) {
			return NO;
		}
		[command.span setAttribute:execution.caseInstanceId forKey:@"workflow.case_instance.id"];
		if ([variables count] > 0 && ![command.cases setCaseVariables:variables on:execution]) {
			return NO;
		}
		return step(command, execution);
	} error:error];
}

- (BOOL)manuallyStartCaseExecution:(NSString *)caseExecutionId
                         variables:(NSDictionary *)variables
                             error:(NSError **)error
{
	return [self on:caseExecutionId variables:variables method:_cmd
	           step:^BOOL(WFCommandContext *command, WFCaseExecutionEntity *execution) {
		return [command.cases manuallyStartCaseExecution:execution];
	} error:error];
}

- (BOOL)disableCaseExecution:(NSString *)caseExecutionId error:(NSError **)error
{
	return [self on:caseExecutionId variables:nil method:_cmd
	           step:^BOOL(WFCommandContext *command, WFCaseExecutionEntity *execution) {
		return [command.cases disableCaseExecution:execution];
	} error:error];
}

- (BOOL)reenableCaseExecution:(NSString *)caseExecutionId error:(NSError **)error
{
	return [self on:caseExecutionId variables:nil method:_cmd
	           step:^BOOL(WFCommandContext *command, WFCaseExecutionEntity *execution) {
		return [command.cases reenableCaseExecution:execution];
	} error:error];
}

- (BOOL)completeCaseExecution:(NSString *)caseExecutionId
                    variables:(NSDictionary *)variables
                        error:(NSError **)error
{
	return [self on:caseExecutionId variables:variables method:_cmd
	           step:^BOOL(WFCommandContext *command, WFCaseExecutionEntity *execution) {
		return [command.cases completeCaseExecution:execution];
	} error:error];
}

- (BOOL)terminateCaseExecution:(NSString *)caseExecutionId error:(NSError **)error
{
	return [self on:caseExecutionId variables:nil method:_cmd
	           step:^BOOL(WFCommandContext *command, WFCaseExecutionEntity *execution) {
		return [command.cases terminateCaseExecution:execution];
	} error:error];
}

- (BOOL)closeCaseInstance:(NSString *)caseInstanceId error:(NSError **)error
{
	return [self on:caseInstanceId variables:nil method:_cmd
	           step:^BOOL(WFCommandContext *command, WFCaseExecutionEntity *execution) {
		return [command.cases closeCaseInstance:execution];
	} error:error];
}

- (BOOL)occurCaseExecution:(NSString *)caseExecutionId error:(NSError **)error
{
	return [self occurCaseExecution:caseExecutionId identity:nil error:error];
}

- (BOOL)occurCaseExecution:(NSString *)caseExecutionId identity:(WFIdentity *)identity error:(NSError **)error
{
	return [self on:caseExecutionId variables:nil method:_cmd
	           step:^BOOL(WFCommandContext *command, WFCaseExecutionEntity *execution) {
		return [command.cases occurCaseExecution:execution identity:identity];
	} error:error];
}

- (NSArray<WFCasePlanItem *> *)discretionaryItemsOfCaseExecution:(NSString *)caseExecutionId
                                                           error:(NSError **)error
{
	return [self discretionaryItemsOfCaseExecution:caseExecutionId identity:nil error:error];
}

- (NSArray<WFCasePlanItem *> *)discretionaryItemsOfCaseExecution:(NSString *)caseExecutionId
                                                        identity:(WFIdentity *)identity
                                                           error:(NSError **)error
{
	__block NSArray *items = nil;
	BOOL ok = [self on:caseExecutionId variables:nil method:_cmd
	              step:^BOOL(WFCommandContext *command, WFCaseExecutionEntity *execution) {
		items = [command.cases discretionaryItemsOf:execution identity:identity];
		return items != nil;
	} error:error];
	return ok ? items : nil;
}

- (WFCaseExecution *)planDiscretionaryItem:(NSString *)planItemId
                           inCaseExecution:(NSString *)caseExecutionId
                                 variables:(NSDictionary *)variables
                                     error:(NSError **)error
{
	return [self planDiscretionaryItem:planItemId inCaseExecution:caseExecutionId variables:variables identity:nil
	                             error:error];
}

- (WFCaseExecution *)planDiscretionaryItem:(NSString *)planItemId
                           inCaseExecution:(NSString *)caseExecutionId
                                 variables:(NSDictionary *)variables
                                  identity:(WFIdentity *)identity
                                     error:(NSError **)error
{
	__block WFCaseExecution *planned = nil;
	BOOL ok = [self on:caseExecutionId variables:variables method:_cmd
	              step:^BOOL(WFCommandContext *command, WFCaseExecutionEntity *execution) {
		WFCaseExecutionEntity *row = [command.cases planDiscretionaryItem:planItemId in:execution identity:identity];
		planned = row != nil ? [WFCaseExecution wf_executionWithEntity:row] : nil;
		return row != nil;
	} error:error];
	return ok ? planned : nil;
}

- (NSDictionary *)variablesOfCaseExecution:(NSString *)caseExecutionId error:(NSError **)error
{
	__block NSDictionary *variables = nil;
	BOOL ok = [self on:caseExecutionId variables:nil method:_cmd
	              step:^BOOL(WFCommandContext *command, WFCaseExecutionEntity *execution) {
		variables = [command.cases caseVariablesOfInstance:execution.caseInstanceId];
		return YES;
	} error:error];
	return ok ? variables : nil;
}

- (BOOL)setVariables:(NSDictionary *)variables
    ofCaseExecution:(NSString *)caseExecutionId
              error:(NSError **)error
{
	return [self on:caseExecutionId variables:variables method:_cmd
	           step:^BOOL(WFCommandContext *command, WFCaseExecutionEntity *execution) {
		(void)command;
		(void)execution;
		return YES;
	} error:error];
}

- (BOOL)removeVariables:(NSArray<NSString *> *)names
       ofCaseExecution:(NSString *)caseExecutionId
                 error:(NSError **)error
{
	return [self on:caseExecutionId variables:nil method:_cmd
	           step:^BOOL(WFCommandContext *command, WFCaseExecutionEntity *execution) {
		[command.cases removeCaseVariables:names from:execution];
		return ![command failed];
	} error:error];
}

@end

#pragma mark - History

@interface WFHistoricCaseInstance ()
@property (nonatomic, readwrite, copy) NSString *caseInstanceId;
@property (nonatomic, readwrite, copy) NSString *businessKey;
@property (nonatomic, readwrite, copy) NSString *definitionId;
@property (nonatomic, readwrite, copy) NSString *definitionKey;
@property (nonatomic, readwrite, copy) NSString *tenantId;
@property (nonatomic, readwrite, copy) NSString *state;
@property (nonatomic, readwrite, copy) NSDate *startTime;
@property (nonatomic, readwrite, copy) NSDate *endTime;
@property (nonatomic, readwrite, copy) NSDate *closeTime;
@property (nonatomic, readwrite, copy) NSString *superProcessInstanceId;
@property (nonatomic, readwrite, copy) NSString *superCaseInstanceId;
@end

@implementation WFHistoricCaseInstance
@end

@interface WFHistoricCaseActivityInstance ()
@property (nonatomic, readwrite, copy) NSString *caseActivityInstanceId;
@property (nonatomic, readwrite, copy) NSString *caseInstanceId;
@property (nonatomic, readwrite, copy) NSString *activityId;
@property (nonatomic, readwrite, copy) NSString *activityName;
@property (nonatomic, readwrite, copy) NSString *activityType;
@property (nonatomic, readwrite, copy) NSString *state;
@property (nonatomic, readwrite, getter=isRequired) BOOL required;
@property (nonatomic, readwrite, copy) NSDate *startTime;
@property (nonatomic, readwrite, copy) NSDate *endTime;
@property (nonatomic, readwrite, copy) NSString *taskId;
@property (nonatomic, readwrite, copy) NSString *calledProcessInstanceId;
@property (nonatomic, readwrite, copy) NSString *calledCaseInstanceId;
@end

@implementation WFHistoricCaseActivityInstance

- (NSString *)description
{
	return [NSString stringWithFormat:@"<WFHistoricCaseActivityInstance %@ %@>", self.activityId, self.state];
}

@end

@implementation WFHistoryService (WFCases)

- (NSArray *)caseRows:(NSString *)entity
           ofInstance:(NSString *)caseInstanceId
                 sort:(NSArray *)sort
               method:(SEL)method
                value:(id (^)(id row))value
{
	NSMutableArray *values = [NSMutableArray array];
	[[self wf_engine] wf_runCommand:method of:self body:^BOOL(WFCommandContext *command, NSError **error) {
		(void)error;
		for (id row in [command fetch:entity
		                    predicate:[NSPredicate predicateWithFormat:@"caseInstanceId == %@", caseInstanceId ?: @""]
		                         sort:sort
		                        limit:0]) {
			[values addObject:value(row)];
		}
		return YES;
	} error:NULL];
	return values;
}

- (WFHistoricCaseInstance *)historicCaseInstanceWithId:(NSString *)caseInstanceId
{
	return [[self caseRows:@"WFHistoricCaseInstance" ofInstance:caseInstanceId sort:nil method:_cmd
	                 value:^id(WFHistoricCaseInstanceEntity *row) {
		WFHistoricCaseInstance *instance = [[WFHistoricCaseInstance alloc] init];
		instance.caseInstanceId = row.caseInstanceId;
		instance.businessKey = row.businessKey;
		instance.definitionId = row.definitionId;
		instance.definitionKey = row.definitionKey;
		instance.tenantId = row.tenantId;
		instance.state = row.state;
		instance.startTime = row.startTime;
		instance.endTime = row.endTime;
		instance.closeTime = row.closeTime;
		instance.superProcessInstanceId = row.superProcessInstanceId;
		instance.superCaseInstanceId = row.superCaseInstanceId;
		return instance;
	}] lastObject];
}

- (NSArray<WFHistoricCaseActivityInstance *> *)historicCaseActivityInstancesForCaseInstance:(NSString *)caseInstanceId
{
	return [self caseRows:@"WFHistoricCaseActivityInstance" ofInstance:caseInstanceId
	                 sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"sequence" ascending:YES] ]
	               method:_cmd
	                value:^id(WFHistoricCaseActivityInstanceEntity *row) {
		WFHistoricCaseActivityInstance *instance = [[WFHistoricCaseActivityInstance alloc] init];
		instance.caseActivityInstanceId = row.caseActivityInstanceId;
		instance.caseInstanceId = row.caseInstanceId;
		instance.activityId = row.activityId;
		instance.activityName = row.activityName;
		instance.activityType = row.activityType;
		instance.state = row.state;
		instance.required = row.required;
		instance.startTime = row.startTime;
		instance.endTime = row.endTime;
		instance.taskId = row.taskId;
		instance.calledProcessInstanceId = row.calledProcessInstanceId;
		instance.calledCaseInstanceId = row.calledCaseInstanceId;
		return instance;
	}];
}

@end
