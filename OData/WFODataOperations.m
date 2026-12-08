#import "WFODataInternal.h"
#import "WFEntities.h"
#import "WFRuntimeService.h"
#import "WFTaskService.h"
#import "WFManagementService.h"
#import "WFRepositoryService.h"
#import "WFExternalTaskService.h"
#import "WFIdentity.h"
#import "WFProcessDefinition.h"
#import "WFFormService.h"
#import "WFCaseService.h"
#import "WFProcessEngine+Internal.h"
#import <ODataKit/ODataError.h>

@protocol WFODataTaskFunctions <ODataFunctions>
/* The XForms instance the task's form opens with, as XML. */
- (NSString *)formInstance:(ODataReply *)reply;
@end

@protocol WFODataTaskActions <ODataActions>
- (void)submitFormWithInstance:(NSString *)instance reply:(ODataReply *)reply;
- (void)completeWithVariables:(NSDictionary *)variables reply:(ODataReply *)reply;
- (void)claimWithUserId:(NSString *)userId reply:(ODataReply *)reply;
- (void)unclaim:(ODataReply *)reply;
/* To nobody, without a user. */
- (void)assignWithUserId:(NSString *)userId reply:(ODataReply *)reply;
@end

@protocol WFODataProcessInstanceActions <ODataActions>
- (void)suspend:(ODataReply *)reply;
- (void)activate:(ODataReply *)reply;
- (void)cancelWithReason:(NSString *)reason reply:(ODataReply *)reply;
- (void)setVariablesWithVariables:(NSDictionary *)variables reply:(ODataReply *)reply;
- (void)removeVariablesWithNames:(NSArray *)names reply:(ODataReply *)reply;
/* In one of its ad-hoc subprocesses, by activity instance id. */
- (void)startActivityWithActivityId:(NSString *)activityId
                 activityInstanceId:(NSString *)activityInstanceId
                          variables:(NSDictionary *)variables
                              reply:(ODataReply *)reply;
- (void)completeAdHocSubProcessWithActivityInstanceId:(NSString *)activityInstanceId reply:(ODataReply *)reply;
@end

@protocol WFODataProcessInstanceFunctions <ODataFunctions>
/* The activities it is in now, each once. */
- (NSArray *)activeActivities:(ODataReply *)reply;
/* What can start in one of its ad-hoc subprocesses. */
- (NSArray *)enabledActivitiesWithActivityInstanceId:(NSString *)activityInstanceId reply:(ODataReply *)reply;
@end

@protocol WFODataJobActions <ODataActions>
/* Runs it now, whatever its due date; a failure counts as an attempt. */
- (void)execute:(ODataReply *)reply;
/* Gives a failed job attempts again, which resolves its incident. */
- (void)setRetriesWithRetries:(int32_t)retries reply:(ODataReply *)reply;
@end

@protocol WFODataExternalTaskActions <ODataActions>
- (void)completeWithWorkerId:(NSString *)workerId variables:(NSDictionary *)variables reply:(ODataReply *)reply;
/* RetryTimeout in seconds; with no retries, an incident. */
- (void)handleFailureWithWorkerId:(NSString *)workerId
                     errorMessage:(NSString *)errorMessage
                          retries:(int32_t)retries
                     retryTimeout:(int32_t)retryTimeout
                            reply:(ODataReply *)reply;
- (void)handleBpmnErrorWithWorkerId:(NSString *)workerId
                          errorCode:(NSString *)errorCode
                          variables:(NSDictionary *)variables
                              reply:(ODataReply *)reply;
/* Duration in seconds from now. */
- (void)extendLockWithWorkerId:(NSString *)workerId duration:(int32_t)duration reply:(ODataReply *)reply;
- (void)unlock:(ODataReply *)reply;
/* Above 0, resolves the task's incident. */
- (void)setRetriesWithRetries:(int32_t)retries reply:(ODataReply *)reply;
@end

@protocol WFODataCaseExecutionActions <ODataActions>
- (void)manualStartWithVariables:(NSDictionary *)variables reply:(ODataReply *)reply;
- (void)disable:(ODataReply *)reply;
- (void)reenable:(ODataReply *)reply;
- (void)completeWithVariables:(NSDictionary *)variables reply:(ODataReply *)reply;
- (void)terminate:(ODataReply *)reply;
/* A completed or terminated case instance's. */
- (void)close:(ODataReply *)reply;
/* The case instance's. */
- (void)setVariablesWithVariables:(NSDictionary *)variables reply:(ODataReply *)reply;
- (void)removeVariablesWithNames:(NSArray *)names reply:(ODataReply *)reply;
/* A user event listener's. */
- (void)occur:(ODataReply *)reply;
/* In a stage, or through a human task: one of DiscretionaryItems(). */
- (void)planItemWithPlanItemId:(NSString *)planItemId variables:(NSDictionary *)variables reply:(ODataReply *)reply;
@end

@protocol WFODataCaseExecutionFunctions <ODataFunctions>
/* The discretionary items that can be planned now, by plan item id. */
- (NSArray *)discretionaryItems:(ODataReply *)reply;
@end

@protocol WFODataDefinitionActions <ODataActions>
- (void)suspendWithIncludeInstances:(BOOL)includeInstances reply:(ODataReply *)reply;
- (void)activateWithIncludeInstances:(BOOL)includeInstances reply:(ODataReply *)reply;
@end

@protocol WFODataDefinitionFunctions <ODataFunctions>
/* The BPMN it was deployed from, as text: what a client draws. */
- (NSString *)bpmn:(ODataReply *)reply;
@end

/* Finishes the reply with the engine's answer: nothing, or its error. */
static void
WFODataFinish(ODataReply *reply, BOOL done, NSError *error)
{
	if (done) {
		[reply finishWithResult:nil];
	} else {
		[reply failWithError:WFODataError(error)];
	}
}

NSXMLDocument *
WFODataInstance(NSString *text, ODataReply *reply)
{
	NSError *error = nil;
	NSXMLDocument *instance = [text isKindOfClass:[NSString class]]
		? [[NSXMLDocument alloc] initWithXMLString:text options:0 error:&error] : nil;
	if (instance == nil) {
		[reply failWithError:ODataServiceError(400, [NSString stringWithFormat:@"the instance is not XML: %@",
			[error localizedDescription] ?: @"none given"])];
	}
	return instance;
}

/* NSNull, which a JSON null is, as no value. */
static id
WFODataValue(id value)
{
	return value == [NSNull null] ? nil : value;
}

/*
 * The tenants a key is looked up among for the caller (-[WFRepositoryService
 * wf_definitionForKey:...]'s): the one named, which must be one of the
 * principal's tenants, or, naming none, its tenants and the shared
 * definitions, or every tenant's for a principal tenants do not limit.
 * *refused is set, the reply answered 403, for a tenant not the caller's.
 */
static NSArray *
WFODataTenantsFor(id tenantId, ODataReply *reply, BOOL *refused)
{
	NSArray *mine = WFODataTenants(reply.request);
	tenantId = WFODataValue(tenantId);
	*refused = NO;
	if (tenantId != nil) {
		if (mine != nil && ![mine containsObject:tenantId]) {
			[reply failWithError:ODataServiceError(403, [NSString stringWithFormat:
				@"tenant %@ is not one the caller works for", tenantId])];
			*refused = YES;
			return nil;
		}
		return @[ tenantId ];
	}
	return mine != nil ? [mine arrayByAddingObject:[NSNull null]] : nil;
}

/* Answers 403 and NO when the caller may not start the process. */
static BOOL
WFODataMayStart(WFProcessEngine *engine, NSString *key, NSArray *tenants, ODataReply *reply)
{
	WFIdentity *identity = WFODataIdentity(reply.request);
	if (identity == nil || WFODataHasScope(reply.request, WFODataScopeStartAny)) {
		return YES;
	}
	WFProcessDefinition *definition = [engine.repositoryService wf_definitionForKey:key version:0 versionTag:nil
	                                                                        tenants:tenants error:NULL];
	if (definition == nil || [definition isStartableBy:identity]) {
		return YES;  /* an unknown key is answered as the engine answers it */
	}
	[reply failWithError:ODataServiceError(403, [NSString stringWithFormat:@"%@ may not start %@", identity.userId, key])];
	return NO;
}

/* Answers 403 and NO unless the caller acts for themselves, or may act
 * for anyone. */
static BOOL
WFODataForThemselves(NSString *userId, ODataReply *reply)
{
	WFIdentity *identity = WFODataIdentity(reply.request);
	if (identity == nil || [userId isEqualToString:identity.userId]
	    || WFODataHasScope(reply.request, WFODataScopeAssignTasks)) {
		return YES;
	}
	[reply failWithError:ODataServiceError(403, [NSString stringWithFormat:@"%@ may assign tasks to themselves only",
		identity.userId])];
	return NO;
}

/* A date as JSON writes one: ISO 8601 text, in UTC. */
static NSString *
WFODataDateText(NSDate *date)
{
	NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
	[formatter setLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
	[formatter setTimeZone:[NSTimeZone timeZoneForSecondsFromGMT:0]];
	[formatter setDateFormat:@"yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"];
	return [formatter stringFromDate:date];
}

/* A variable's value as JSON can hold it: dates as text, bytes as base64. */
static id
WFODataJSONValue(id value)
{
	if (value == nil) {
		return [NSNull null];
	}
	if ([value isKindOfClass:[NSDate class]]) {
		return WFODataDateText(value);
	}
	if ([value isKindOfClass:[NSData class]]) {
		return [(NSData *)value base64EncodedStringWithOptions:0];
	}
	if ([value isKindOfClass:[NSDictionary class]]) {
		NSMutableDictionary *object = [NSMutableDictionary dictionary];
		for (id key in value) {
			[object setObject:WFODataJSONValue([value objectForKey:key]) forKey:[key description]];
		}
		return object;
	}
	if ([value isKindOfClass:[NSArray class]]) {
		NSMutableArray *array = [NSMutableArray array];
		for (id element in value) {
			[array addObject:WFODataJSONValue(element)];
		}
		return array;
	}
	if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]] || value == [NSNull null]) {
		return value;
	}
	return [value description];
}

@implementation WFODataOperations

+ (NSDictionary *)ODataOperationTypes
{
	return @{ @"fetchAndLockWithWorkerId:maxTasks:topics:reply:": @"Collection(Edm.Untyped)" };
}

+ (NSDictionary *)ODataOperationScopes
{
	NSArray *start = @[ WFODataScopeWork, WFODataScopeStartAny ];
	return @{ @"fetchAndLockWithWorkerId:maxTasks:topics:reply:": @[ WFODataScopeExternalWork ],
	          @"startProcessInstanceWithKey:businessKey:variables:tenantId:reply:": start,
	          @"submitStartFormWithKey:businessKey:instance:tenantId:reply:": start,
	          @"startFormInstanceWithKey:tenantId:reply:": start,
	          @"correlateMessageWithName:businessKey:processInstanceId:variables:tenantId:reply:":
	              @[ WFODataScopeOperationsManage ],
	          @"deployWithName:resources:tenantId:reply:": @[ WFODataScopeDeploy ],
	          @"createCaseInstanceWithKey:businessKey:variables:tenantId:reply:":
	              @[ WFODataScopeCaseWork, WFODataScopeOperationsManage ] };
}

- (instancetype)initWithEngine:(WFProcessEngine *)engine
{
	if ((self = [super init])) {
		_engine = engine;
	}
	return self;
}

+ (WFODataOperations *)operationsOf:(ODataRequest *)request
{
	return request.service.serviceOperations;
}

- (WFExecutionEntity *)startProcessInstanceWithKey:(NSString *)key
                                       businessKey:(NSString *)businessKey
                                         variables:(NSDictionary *)variables
                                          tenantId:(NSString *)tenantId
                                             reply:(ODataReply *)reply
{
	BOOL refused = NO;
	NSArray *tenants = WFODataTenantsFor(tenantId, reply, &refused);
	if (refused || !WFODataMayStart(_engine, key, tenants, reply)) {
		return nil;
	}
	NSError *error = nil;
	WFProcessInstance *instance = [_engine.runtimeService wf_startProcessInstanceByKey:key
	                                                                           tenants:tenants
	                                                                       businessKey:WFODataValue(businessKey)
	                                                                         variables:WFODataValue(variables)
	                                                                             error:&error];
	if (instance == nil) {
		[reply failWithError:WFODataError(error)];
		return nil;
	}
	/* As the request reads it; none when it has ended already. */
	NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:@"WFExecution"];
	[fetch setPredicate:[NSPredicate predicateWithFormat:@"executionId == %@", instance.processInstanceId]];
	return [[reply.request.context executeFetchRequest:fetch error:NULL] firstObject];
}

- (WFCaseExecutionEntity *)createCaseInstanceWithKey:(NSString *)key
                                         businessKey:(NSString *)businessKey
                                           variables:(NSDictionary *)variables
                                            tenantId:(NSString *)tenantId
                                               reply:(ODataReply *)reply
{
	BOOL refused = NO;
	NSArray *tenants = WFODataTenantsFor(tenantId, reply, &refused);
	if (refused) {
		return nil;
	}
	NSError *error = nil;
	WFCaseExecution *instance = [_engine.caseService wf_createCaseInstanceByKey:key tenants:tenants
	                                                                businessKey:WFODataValue(businessKey)
	                                                                  variables:WFODataValue(variables)
	                                                                      error:&error];
	if (instance == nil) {
		[reply failWithError:WFODataError(error)];
		return nil;
	}
	NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:@"WFCaseExecution"];
	[fetch setPredicate:[NSPredicate predicateWithFormat:@"caseExecutionId == %@", instance.caseInstanceId]];
	return [[reply.request.context executeFetchRequest:fetch error:NULL] firstObject];
}

- (void)correlateMessageWithName:(NSString *)name
                     businessKey:(NSString *)businessKey
               processInstanceId:(NSString *)processInstanceId
                       variables:(NSDictionary *)variables
                        tenantId:(NSString *)tenantId
                           reply:(ODataReply *)reply
{
	BOOL refused = NO;
	NSArray *tenants = WFODataTenantsFor(tenantId, reply, &refused);
	if (refused) {
		return;
	}
	NSError *error = nil;
	BOOL done = NO;
	if (WFODataValue(processInstanceId) != nil) {
		/* An instance of a tenant not the caller's is not there for it. */
		WFProcessInstance *instance = [_engine.runtimeService processInstanceWithId:processInstanceId error:&error];
		if (instance != nil && tenants != nil
		    && ![tenants containsObject:instance.tenantId ?: (id)[NSNull null]]) {
			instance = nil;
			error = [NSError errorWithDomain:WFErrorDomain code:WFErrorUnknownElement userInfo:@{
				NSLocalizedDescriptionKey: [NSString stringWithFormat:@"no running process instance %@",
					processInstanceId] }];
		}
		done = instance != nil
			&& [_engine.runtimeService correlateMessage:name processInstanceId:processInstanceId
			                                  variables:WFODataValue(variables) error:&error];
	} else {
		done = [_engine.runtimeService wf_correlateMessage:name tenants:tenants businessKey:WFODataValue(businessKey)
		                                         variables:WFODataValue(variables) error:&error];
	}
	WFODataFinish(reply, done, error);
}

- (NSString *)deployWithName:(NSString *)name
                   resources:(NSDictionary *)resources
                    tenantId:(NSString *)tenantId
                       reply:(ODataReply *)reply
{
	/* For a tenant of the caller's: the one named, or its only one. */
	NSArray *mine = WFODataTenants(reply.request);
	NSString *tenant = WFODataValue(tenantId);
	if (tenant == nil && mine != nil) {
		if ([mine count] != 1) {
			[reply failWithError:ODataServiceError(400, @"name the tenant to deploy for: TenantId")];
			return nil;
		}
		tenant = [mine firstObject];
	}
	BOOL refused = NO;
	WFODataTenantsFor(tenant, reply, &refused);
	if (refused) {
		return nil;
	}
	/* Text resources -- BPMN, DMN, XForms -- by name. */
	NSMutableDictionary *bytes = [NSMutableDictionary dictionary];
	for (NSString *resource in WFODataValue(resources)) {
		id text = [resources objectForKey:resource];
		if (![text isKindOfClass:[NSString class]]) {
			[reply failWithError:ODataServiceError(400, [NSString stringWithFormat:@"%@ is not text", resource])];
			return nil;
		}
		[bytes setObject:[text dataUsingEncoding:NSUTF8StringEncoding] forKey:resource];
	}
	NSError *error = nil;
	WFDeployment *deployment = [_engine.repositoryService deployResources:bytes name:WFODataValue(name) ?: @"deployment"
	                                                             tenantId:tenant filterDuplicates:YES error:&error];
	if (deployment == nil) {
		[reply failWithError:WFODataError(error)];
		return nil;
	}
	return deployment.deploymentId;
}

- (NSArray *)fetchAndLockWithWorkerId:(NSString *)workerId
                             maxTasks:(int32_t)maxTasks
                               topics:(NSDictionary *)topics
                                reply:(ODataReply *)reply
{
	NSString *problem = nil;
	if ([WFODataValue(workerId) length] == 0) {
		problem = @"a worker needs an id";
	} else if (maxTasks <= 0) {
		problem = @"MaxTasks must be above 0";
	} else if (![WFODataValue(topics) isKindOfClass:[NSDictionary class]] || [topics count] == 0) {
		problem = @"Topics is an object of topic to lock duration in seconds";
	}
	for (id topic in [topics isKindOfClass:[NSDictionary class]] ? topics : @{}) {
		id duration = [topics objectForKey:topic];
		if (problem == nil && (![duration isKindOfClass:[NSNumber class]] || [duration doubleValue] <= 0)) {
			problem = [NSString stringWithFormat:@"the lock duration of %@ is not a number of seconds above 0", topic];
		}
	}
	if (problem != nil) {
		[reply failWithError:ODataServiceError(400, problem)];
		return nil;
	}
	NSError *error = nil;
	NSArray *mine = WFODataTenants(reply.request);
	NSArray *locked = [_engine.externalTaskService fetchAndLock:(NSUInteger)maxTasks workerId:workerId topics:topics
	                                              variableNames:nil
	                                                    tenants:mine != nil ? [mine arrayByAddingObject:[NSNull null]] : nil
	                                                      error:&error];
	if (locked == nil) {
		[reply failWithError:WFODataError(error)];
		return nil;
	}
	NSMutableArray *tasks = [NSMutableArray array];
	for (WFExternalTask *task in locked) {
		[tasks addObject:@{ @"ExternalTaskId": task.externalTaskId, @"Topic": task.topic,
		                    @"ProcessInstanceId": WFODataJSONValue(task.processInstanceId),
		                    @"ProcessDefinitionId": WFODataJSONValue(task.definitionId),
		                    @"TenantId": WFODataJSONValue(task.tenantId),
		                    @"BusinessKey": WFODataJSONValue(task.businessKey),
		                    @"ActivityId": WFODataJSONValue(task.activityId),
		                    @"Retries": WFODataJSONValue(task.retries),
		                    @"ErrorMessage": WFODataJSONValue(task.errorMessage),
		                    @"Priority": [NSNumber numberWithInteger:task.priority],
		                    @"LockExpiration": WFODataJSONValue(task.lockExpiration),
		                    @"Variables": WFODataJSONValue(task.variables ?: @{}) }];
	}
	return tasks;
}

- (WFExecutionEntity *)submitStartFormWithKey:(NSString *)key
                                  businessKey:(NSString *)businessKey
                                     instance:(NSString *)text
                                     tenantId:(NSString *)tenantId
                                        reply:(ODataReply *)reply
{
	NSXMLDocument *document = WFODataInstance(text, reply);
	BOOL refused = NO;
	NSArray *tenants = document != nil ? WFODataTenantsFor(tenantId, reply, &refused) : nil;
	if (document == nil || refused || !WFODataMayStart(_engine, key, tenants, reply)) {
		return nil;
	}
	NSError *error = nil;
	WFProcessInstance *instance = [_engine.formService wf_submitStartFormForKey:key tenants:tenants
	                                                                businessKey:WFODataValue(businessKey)
	                                                                   instance:document
	                                                                      error:&error];
	if (instance == nil) {
		[reply failWithError:WFODataError(error)];
		return nil;
	}
	NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:@"WFExecution"];
	[fetch setPredicate:[NSPredicate predicateWithFormat:@"executionId == %@", instance.processInstanceId]];
	return [[reply.request.context executeFetchRequest:fetch error:NULL] firstObject];
}

- (NSString *)startFormInstanceWithKey:(NSString *)key tenantId:(NSString *)tenantId reply:(ODataReply *)reply
{
	BOOL refused = NO;
	NSArray *tenants = WFODataTenantsFor(tenantId, reply, &refused);
	if (refused) {
		return nil;
	}
	NSError *error = nil;
	WFFormData *data = [_engine.formService wf_startFormDataForKey:key tenants:tenants error:&error];
	if (data == nil) {
		[reply failWithError:WFODataError(error)];
		return nil;
	}
	return [data.instance XMLString];
}

@end

@interface WFTaskEntity (WFOData) <WFODataTaskActions, WFODataTaskFunctions>
@end

@implementation WFTaskEntity (WFOData)

+ (NSDictionary *)ODataOperationScopes
{
	NSArray *work = @[ WFODataScopeWork, WFODataScopeAssignTasks ];
	return @{ @"formInstance:": work, @"submitFormWithInstance:reply:": work,
	          @"completeWithVariables:reply:": work, @"claimWithUserId:reply:": work,
	          @"unclaim:": work, @"assignWithUserId:reply:": work };
}

- (WFTaskService *)wf_taskServiceFor:(ODataReply *)reply
{
	return [WFODataOperations operationsOf:reply.request].engine.taskService;
}

- (NSString *)formInstance:(ODataReply *)reply
{
	NSError *error = nil;
	WFFormData *data = [[WFODataOperations operationsOf:reply.request].engine.formService formDataForTask:self.taskId
	                                                                                                 error:&error];
	if (data == nil) {
		[reply failWithError:WFODataError(error)];
		return nil;
	}
	return [data.instance XMLString];
}

- (void)submitFormWithInstance:(NSString *)text reply:(ODataReply *)reply
{
	NSXMLDocument *instance = WFODataInstance(text, reply);
	if (instance == nil) {
		return;
	}
	NSError *error = nil;
	BOOL done = [[WFODataOperations operationsOf:reply.request].engine.formService submitTaskForm:self.taskId
	                                                                                      instance:instance
	                                                                                         error:&error];
	WFODataFinish(reply, done, error);
}

- (void)completeWithVariables:(NSDictionary *)variables reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_taskServiceFor:reply] completeTask:self.taskId variables:WFODataValue(variables) error:&error];
	WFODataFinish(reply, done, error);
}

- (void)claimWithUserId:(NSString *)userId reply:(ODataReply *)reply
{
	/* For the caller, unless named. */
	NSString *user = WFODataValue(userId) ?: WFODataIdentity(reply.request).userId;
	if (!WFODataForThemselves(user, reply)) {
		return;
	}
	NSError *error = nil;
	BOOL done = [[self wf_taskServiceFor:reply] claimTask:self.taskId user:user error:&error];
	WFODataFinish(reply, done, error);
}

- (void)unclaim:(ODataReply *)reply
{
	if (self.assignee != nil && !WFODataForThemselves(self.assignee, reply)) {
		return;
	}
	NSError *error = nil;
	BOOL done = [[self wf_taskServiceFor:reply] unclaimTask:self.taskId error:&error];
	WFODataFinish(reply, done, error);
}

- (void)assignWithUserId:(NSString *)userId reply:(ODataReply *)reply
{
	if (!WFODataForThemselves(WFODataValue(userId), reply)) {
		return;
	}
	NSError *error = nil;
	BOOL done = [[self wf_taskServiceFor:reply] setAssignee:WFODataValue(userId) forTask:self.taskId error:&error];
	WFODataFinish(reply, done, error);
}

@end

@interface WFExecutionEntity (WFOData) <WFODataProcessInstanceActions, WFODataProcessInstanceFunctions>
@end

@implementation WFExecutionEntity (WFOData)

+ (NSDictionary *)ODataOperationTypes
{
	return @{ @"removeVariablesWithNames:reply:.names": @"Collection(Edm.String)",
	          @"activeActivities:": @"Collection(Edm.String)",
	          @"enabledActivitiesWithActivityInstanceId:reply:": @"Collection(Edm.String)" };
}

+ (NSDictionary *)ODataOperationScopes
{
	NSArray *manage = @[ WFODataScopeOperationsManage ];
	return @{ @"suspend:": manage, @"activate:": manage, @"cancelWithReason:reply:": manage,
	          @"setVariablesWithVariables:reply:": manage, @"removeVariablesWithNames:reply:": manage,
	          @"startActivityWithActivityId:activityInstanceId:variables:reply:": manage,
	          @"completeAdHocSubProcessWithActivityInstanceId:reply:": manage,
	          @"activeActivities:": @[ WFODataScopeOperationsRead ],
	          @"enabledActivitiesWithActivityInstanceId:reply:": @[ WFODataScopeOperationsRead ] };
}

- (WFRuntimeService *)wf_runtimeServiceFor:(ODataReply *)reply
{
	return [WFODataOperations operationsOf:reply.request].engine.runtimeService;
}

- (void)suspend:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_runtimeServiceFor:reply] suspendProcessInstance:self.executionId error:&error];
	WFODataFinish(reply, done, error);
}

- (void)activate:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_runtimeServiceFor:reply] activateProcessInstance:self.executionId error:&error];
	WFODataFinish(reply, done, error);
}

- (void)cancelWithReason:(NSString *)reason reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_runtimeServiceFor:reply] deleteProcessInstance:self.executionId
	                                                              reason:WFODataValue(reason) error:&error];
	WFODataFinish(reply, done, error);
}

- (void)setVariablesWithVariables:(NSDictionary *)variables reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_runtimeServiceFor:reply] setVariables:WFODataValue(variables) ?: @{}
	                                         processInstanceId:self.executionId error:&error];
	WFODataFinish(reply, done, error);
}

- (void)removeVariablesWithNames:(NSArray *)names reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_runtimeServiceFor:reply] removeVariables:WFODataValue(names) ?: @[]
	                                            processInstanceId:self.executionId error:&error];
	WFODataFinish(reply, done, error);
}

/* Whether the activity instance is this instance's; answered 404 if not. */
- (BOOL)wf_holds:(NSString *)activityInstanceId reply:(ODataReply *)reply
{
	NSError *error = nil;
	WFActivityInstance *tree = [[self wf_runtimeServiceFor:reply] activityInstanceTreeOfProcessInstance:self.executionId
	                                                                                              error:&error];
	NSMutableArray *pending = tree != nil ? [NSMutableArray arrayWithObject:tree] : [NSMutableArray array];
	while ([pending count] > 0) {
		WFActivityInstance *each = [pending lastObject];
		[pending removeLastObject];
		if ([each.activityInstanceId isEqualToString:activityInstanceId]) {
			return YES;
		}
		[pending addObjectsFromArray:each.childActivityInstances];
	}
	[reply failWithError:WFODataError(error ?: [NSError errorWithDomain:WFErrorDomain code:WFErrorUnknownElement
		userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"process instance %@ has no activity instance %@",
			self.executionId, activityInstanceId] }])];
	return NO;
}

- (void)startActivityWithActivityId:(NSString *)activityId
                 activityInstanceId:(NSString *)activityInstanceId
                          variables:(NSDictionary *)variables
                              reply:(ODataReply *)reply
{
	if (![self wf_holds:WFODataValue(activityInstanceId) reply:reply]) {
		return;
	}
	NSError *error = nil;
	BOOL done = [[self wf_runtimeServiceFor:reply] startActivity:WFODataValue(activityId)
	                                           inAdHocSubProcess:WFODataValue(activityInstanceId)
	                                                   variables:WFODataValue(variables) error:&error];
	WFODataFinish(reply, done, error);
}

- (void)completeAdHocSubProcessWithActivityInstanceId:(NSString *)activityInstanceId reply:(ODataReply *)reply
{
	if (![self wf_holds:WFODataValue(activityInstanceId) reply:reply]) {
		return;
	}
	NSError *error = nil;
	BOOL done = [[self wf_runtimeServiceFor:reply] completeAdHocSubProcess:WFODataValue(activityInstanceId)
	                                                                 error:&error];
	WFODataFinish(reply, done, error);
}

@end

@implementation WFExecutionEntity (WFODataFunctions)

- (NSArray *)activeActivities:(ODataReply *)reply
{
	NSError *error = nil;
	NSArray *active = [[self wf_runtimeServiceFor:reply] activeActivityIdsForProcessInstance:self.executionId error:&error];
	if (active == nil) {
		[reply failWithError:WFODataError(error)];
		return nil;
	}
	return [[NSOrderedSet orderedSetWithArray:active] array];
}

- (NSArray *)enabledActivitiesWithActivityInstanceId:(NSString *)activityInstanceId reply:(ODataReply *)reply
{
	if (![self wf_holds:WFODataValue(activityInstanceId) reply:reply]) {
		return nil;
	}
	NSError *error = nil;
	NSArray *enabled = [[self wf_runtimeServiceFor:reply] enabledActivitiesInAdHocSubProcess:WFODataValue(activityInstanceId)
	                                                                                    error:&error];
	if (enabled == nil) {
		[reply failWithError:WFODataError(error)];
	}
	return enabled;
}

@end

@interface WFJobEntity (WFOData) <WFODataJobActions>
@end

@implementation WFJobEntity (WFOData)

+ (NSDictionary *)ODataOperationScopes
{
	return @{ @"execute:": @[ WFODataScopeOperationsManage ], @"setRetriesWithRetries:reply:": @[ WFODataScopeOperationsManage ] };
}

- (WFManagementService *)wf_managementServiceFor:(ODataReply *)reply
{
	return [WFODataOperations operationsOf:reply.request].engine.managementService;
}

- (void)execute:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_managementServiceFor:reply] executeJob:self.jobId error:&error];
	WFODataFinish(reply, done, error);
}

- (void)setRetriesWithRetries:(int32_t)retries reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_managementServiceFor:reply] setRetries:retries forJob:self.jobId error:&error];
	WFODataFinish(reply, done, error);
}

@end

@interface WFExternalTaskEntity (WFOData) <WFODataExternalTaskActions>
@end

@implementation WFExternalTaskEntity (WFOData)

+ (NSDictionary *)ODataOperationScopes
{
	NSArray *work = @[ WFODataScopeExternalWork ];
	NSArray *manage = @[ WFODataScopeOperationsManage ];
	return @{ @"completeWithWorkerId:variables:reply:": work,
	          @"handleFailureWithWorkerId:errorMessage:retries:retryTimeout:reply:": work,
	          @"handleBpmnErrorWithWorkerId:errorCode:variables:reply:": work,
	          @"extendLockWithWorkerId:duration:reply:": work,
	          @"unlock:": manage, @"setRetriesWithRetries:reply:": manage };
}

- (WFExternalTaskService *)wf_externalTaskServiceFor:(ODataReply *)reply
{
	return [WFODataOperations operationsOf:reply.request].engine.externalTaskService;
}

- (void)completeWithWorkerId:(NSString *)workerId variables:(NSDictionary *)variables reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_externalTaskServiceFor:reply] complete:self.externalTaskId workerId:WFODataValue(workerId)
	                                                   variables:WFODataValue(variables) error:&error];
	WFODataFinish(reply, done, error);
}

- (void)handleFailureWithWorkerId:(NSString *)workerId
                     errorMessage:(NSString *)errorMessage
                          retries:(int32_t)retries
                     retryTimeout:(int32_t)retryTimeout
                            reply:(ODataReply *)reply
{
	if (retries < 0 || retryTimeout < 0) {
		[reply failWithError:ODataServiceError(400, @"Retries and RetryTimeout are 0 or more")];
		return;
	}
	NSError *error = nil;
	BOOL done = [[self wf_externalTaskServiceFor:reply] handleFailure:self.externalTaskId
	                                                         workerId:WFODataValue(workerId)
	                                                     errorMessage:WFODataValue(errorMessage)
	                                                          retries:retries
	                                                     retryTimeout:retryTimeout
	                                                            error:&error];
	WFODataFinish(reply, done, error);
}

- (void)handleBpmnErrorWithWorkerId:(NSString *)workerId
                          errorCode:(NSString *)errorCode
                          variables:(NSDictionary *)variables
                              reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_externalTaskServiceFor:reply] handleBpmnError:self.externalTaskId
	                                                           workerId:WFODataValue(workerId)
	                                                          errorCode:WFODataValue(errorCode)
	                                                          variables:WFODataValue(variables)
	                                                              error:&error];
	WFODataFinish(reply, done, error);
}

- (void)extendLockWithWorkerId:(NSString *)workerId duration:(int32_t)duration reply:(ODataReply *)reply
{
	if (duration <= 0) {
		[reply failWithError:ODataServiceError(400, @"Duration is a number of seconds above 0")];
		return;
	}
	NSError *error = nil;
	BOOL done = [[self wf_externalTaskServiceFor:reply] extendLock:self.externalTaskId workerId:WFODataValue(workerId)
	                                                      duration:duration error:&error];
	WFODataFinish(reply, done, error);
}

- (void)unlock:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_externalTaskServiceFor:reply] unlock:self.externalTaskId error:&error];
	WFODataFinish(reply, done, error);
}

- (void)setRetriesWithRetries:(int32_t)retries reply:(ODataReply *)reply
{
	if (retries < 0) {
		[reply failWithError:ODataServiceError(400, @"Retries is 0 or more")];
		return;
	}
	NSError *error = nil;
	BOOL done = [[self wf_externalTaskServiceFor:reply] setRetries:retries forExternalTask:self.externalTaskId
	                                                         error:&error];
	WFODataFinish(reply, done, error);
}

@end

@interface WFDefinitionRecordEntity (WFOData) <WFODataDefinitionActions, WFODataDefinitionFunctions>
@end

@implementation WFDefinitionRecordEntity (WFOData)

+ (NSDictionary *)ODataOperationScopes
{
	NSArray *manage = @[ WFODataScopeOperationsManage ];
	return @{ @"suspendWithIncludeInstances:reply:": manage, @"activateWithIncludeInstances:reply:": manage,
	          @"bpmn:": @[ WFODataScopeOperationsRead, WFODataScopeWork ] };
}

- (WFRepositoryService *)wf_repositoryServiceFor:(ODataReply *)reply
{
	return [WFODataOperations operationsOf:reply.request].engine.repositoryService;
}

- (void)suspendWithIncludeInstances:(BOOL)includeInstances reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_repositoryServiceFor:reply] suspendDefinition:self.definitionId
	                                                    includeInstances:includeInstances error:&error];
	WFODataFinish(reply, done, error);
}

- (void)activateWithIncludeInstances:(BOOL)includeInstances reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_repositoryServiceFor:reply] activateDefinition:self.definitionId
	                                                     includeInstances:includeInstances error:&error];
	WFODataFinish(reply, done, error);
}

- (NSString *)bpmn:(ODataReply *)reply
{
	for (WFResourceEntity *resource in self.deployment.resources) {
		if ([resource.name isEqualToString:self.resourceName]) {
			return [[NSString alloc] initWithData:resource.bytes encoding:NSUTF8StringEncoding];
		}
	}
	[reply failWithError:ODataServiceError(404, [NSString stringWithFormat:@"%@ is not deployed", self.resourceName])];
	return nil;
}

@end

@interface WFCaseExecutionEntity (WFOData) <WFODataCaseExecutionActions, WFODataCaseExecutionFunctions>
@end

@implementation WFCaseExecutionEntity (WFOData)

+ (NSDictionary *)ODataOperationTypes
{
	return @{ @"removeVariablesWithNames:reply:.names": @"Collection(Edm.String)",
	          @"discretionaryItems:": @"Collection(Edm.String)" };
}

+ (NSDictionary *)ODataOperationScopes
{
	NSArray *work = @[ WFODataScopeCaseWork, WFODataScopeOperationsManage ];
	return @{ @"manualStartWithVariables:reply:": work, @"disable:": work, @"reenable:": work,
	          @"completeWithVariables:reply:": work, @"terminate:": work, @"close:": work,
	          @"setVariablesWithVariables:reply:": work, @"removeVariablesWithNames:reply:": work,
	          @"occur:": work, @"planItemWithPlanItemId:variables:reply:": work,
	          @"discretionaryItems:": @[ WFODataScopeCaseWork, WFODataScopeOperationsRead ] };
}

- (WFCaseService *)wf_caseServiceFor:(ODataReply *)reply
{
	return [WFODataOperations operationsOf:reply.request].engine.caseService;
}

- (void)manualStartWithVariables:(NSDictionary *)variables reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_caseServiceFor:reply] manuallyStartCaseExecution:self.caseExecutionId
	                                                             variables:WFODataValue(variables) error:&error];
	WFODataFinish(reply, done, error);
}

- (void)disable:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_caseServiceFor:reply] disableCaseExecution:self.caseExecutionId error:&error];
	WFODataFinish(reply, done, error);
}

- (void)reenable:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_caseServiceFor:reply] reenableCaseExecution:self.caseExecutionId error:&error];
	WFODataFinish(reply, done, error);
}

- (void)completeWithVariables:(NSDictionary *)variables reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_caseServiceFor:reply] completeCaseExecution:self.caseExecutionId
	                                                        variables:WFODataValue(variables) error:&error];
	WFODataFinish(reply, done, error);
}

- (void)terminate:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_caseServiceFor:reply] terminateCaseExecution:self.caseExecutionId error:&error];
	WFODataFinish(reply, done, error);
}

- (void)close:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_caseServiceFor:reply] closeCaseInstance:self.caseExecutionId error:&error];
	WFODataFinish(reply, done, error);
}

- (void)setVariablesWithVariables:(NSDictionary *)variables reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_caseServiceFor:reply] setVariables:WFODataValue(variables) ?: @{}
	                                         ofCaseExecution:self.caseExecutionId error:&error];
	WFODataFinish(reply, done, error);
}

- (void)removeVariablesWithNames:(NSArray *)names reply:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_caseServiceFor:reply] removeVariables:WFODataValue(names) ?: @[]
	                                            ofCaseExecution:self.caseExecutionId error:&error];
	WFODataFinish(reply, done, error);
}

- (void)occur:(ODataReply *)reply
{
	NSError *error = nil;
	BOOL done = [[self wf_caseServiceFor:reply] occurCaseExecution:self.caseExecutionId
	                                                       identity:WFODataIdentity(reply.request) error:&error];
	WFODataFinish(reply, done, error);
}

- (void)planItemWithPlanItemId:(NSString *)planItemId variables:(NSDictionary *)variables reply:(ODataReply *)reply
{
	NSError *error = nil;
	WFCaseExecution *planned = [[self wf_caseServiceFor:reply] planDiscretionaryItem:WFODataValue(planItemId)
	                                                                 inCaseExecution:self.caseExecutionId
	                                                                       variables:WFODataValue(variables)
	                                                                        identity:WFODataIdentity(reply.request)
	                                                                           error:&error];
	WFODataFinish(reply, planned != nil, error);
}

- (NSArray *)discretionaryItems:(ODataReply *)reply
{
	NSError *error = nil;
	NSArray *items = [[self wf_caseServiceFor:reply] discretionaryItemsOfCaseExecution:self.caseExecutionId
	                                                                          identity:WFODataIdentity(reply.request)
	                                                                             error:&error];
	if (items == nil) {
		[reply failWithError:WFODataError(error)];
		return nil;
	}
	return [items valueForKey:@"planItemId"];
}

@end
