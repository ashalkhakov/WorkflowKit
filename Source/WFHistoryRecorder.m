#import "WFHistoryRecorder.h"
#import "WFCommandContext.h"
#import "WFProcessEngine+Internal.h"
#import "WFEntities.h"
#import "WFFlowElements.h"
#import "WFProcessDefinition.h"
#import "WFDecision.h"
#import "WFCase.h"

static NSString * const WFHistoricInstanceName = @"WFHistoricProcessInstance";
static NSString * const WFHistoricVariableName = @"WFHistoricVariable";
static NSString * const WFHistoricActivityName = @"WFHistoricActivityInstance";
static NSString * const WFHistoricTaskName = @"WFHistoricTaskInstance";
static NSString * const WFHistoricUpdateName = @"WFHistoricVariableUpdate";
static NSString * const WFHistoricIncidentName = @"WFHistoricIncident";
static NSString * const WFHistoricJobLogName = @"WFHistoricJobLog";
static NSString * const WFHistoricDecisionName = @"WFHistoricDecisionInstance";
static NSString * const WFHistoricCaseInstanceName = @"WFHistoricCaseInstance";
static NSString * const WFHistoricCaseActivityName = @"WFHistoricCaseActivityInstance";

/* The BPMN element a node is, as history names activity types. */
static NSString *
WFActivityType(WFFlowNode *node)
{
	if ([node isKindOfClass:[WFEvent class]]) {
		switch ([(WFEvent *)node kind]) {
		case WFEventKindStart: return @"startEvent";
		case WFEventKindEnd: return @"endEvent";
		case WFEventKindIntermediateCatch: return @"intermediateCatchEvent";
		case WFEventKindIntermediateThrow: return @"intermediateThrowEvent";
		case WFEventKindBoundary: return @"boundaryEvent";
		}
	}
	if ([node isKindOfClass:[WFTask class]]) {
		switch ([(WFTask *)node kind]) {
		case WFTaskKindUser: return @"userTask";
		case WFTaskKindService: return @"serviceTask";
		case WFTaskKindScript: return @"scriptTask";
		case WFTaskKindSend: return @"sendTask";
		case WFTaskKindBusinessRule: return @"businessRuleTask";
		case WFTaskKindReceive: return @"receiveTask";
		case WFTaskKindManual: return @"manualTask";
		case WFTaskKindNone: return @"task";
		}
	}
	if ([node isKindOfClass:[WFGateway class]]) {
		switch ([(WFGateway *)node kind]) {
		case WFGatewayKindExclusive: return @"exclusiveGateway";
		case WFGatewayKindParallel: return @"parallelGateway";
		case WFGatewayKindInclusive: return @"inclusiveGateway";
		case WFGatewayKindEventBased: return @"eventBasedGateway";
		case WFGatewayKindComplex: return @"complexGateway";
		}
	}
	if ([node isKindOfClass:[WFCallActivity class]]) {
		return @"callActivity";
	}
	if ([node isKindOfClass:[WFSubProcess class]]) {
		return [(WFSubProcess *)node isTriggeredByEvent] ? @"eventSubProcess"
			: [(WFSubProcess *)node isTransaction] ? @"transaction"
			: [(WFSubProcess *)node isAdHoc] ? @"adHocSubProcess" : @"subProcess";
	}
	return @"activity";
}

/* A value history can keep as JSON: dates as ISO-8601 text. */
static id
WFJSONValue(id value)
{
	if ([value isKindOfClass:[NSDate class]]) {
		NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
		[formatter setLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
		[formatter setTimeZone:[NSTimeZone timeZoneWithName:@"UTC"]];
		[formatter setDateFormat:@"yyyy-MM-dd'T'HH:mm:ss'Z'"];
		return [formatter stringFromDate:value];
	}
	if ([value isKindOfClass:[NSArray class]]) {
		NSMutableArray *items = [NSMutableArray array];
		for (id item in value) {
			[items addObject:WFJSONValue(item)];
		}
		return items;
	}
	if ([value isKindOfClass:[NSDictionary class]]) {
		NSMutableDictionary *entries = [NSMutableDictionary dictionary];
		for (id key in value) {
			[entries setObject:WFJSONValue([value objectForKey:key]) forKey:[key description]];
		}
		return entries;
	}
	if (value == nil || [value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]]
	    || value == [NSNull null]) {
		return value ?: [NSNull null];
	}
	return [value description];
}

@implementation WFHistoryRecorder
{
	/* The command owns the recorder. */
	__unsafe_unretained WFCommandContext *_command;
	/* Rows this command wrote or found, by their runtime ids. */
	NSMutableDictionary *_variables;
	NSMutableDictionary *_openActivities;
}

- (instancetype)initWithCommand:(WFCommandContext *)command
{
	if ((self = [super init])) {
		_command = command;
		_variables = [NSMutableDictionary dictionary];
		_openActivities = [NSMutableDictionary dictionary];
	}
	return self;
}

- (BOOL)records:(WFHistoryLevel)level
{
	return _command.engine.historyLevel >= level;
}

- (id)row:(NSString *)entity where:(NSString *)key is:(NSString *)value
{
	if (value == nil) {
		return nil;
	}
	return [[_command fetch:entity predicate:[NSPredicate predicateWithFormat:@"%K == %@", key, value]
	                   sort:nil limit:1] lastObject];
}

#pragma mark - Process instances

- (void)processInstanceStarted:(WFExecutionEntity *)root definition:(WFProcessDefinition *)definition
{
	if (![self records:WFHistoryLevelActivity]) {
		return;
	}
	WFHistoricProcessInstanceEntity *history = [_command insert:WFHistoricInstanceName];
	history.processInstanceId = root.processInstanceId;
	history.businessKey = root.businessKey;
	history.definitionId = definition.definitionId;
	history.definitionKey = definition.processId;
	history.tenantId = definition.tenantId;
	history.startTime = [NSDate date];
	history.state = WFHistoricStateActive;
	history.superProcessInstanceId = root.superProcessInstanceId;
}

- (void)processInstance:(NSString *)processInstanceId endedAs:(NSString *)state reason:(NSString *)reason
{
	WFHistoricProcessInstanceEntity *history = [self row:WFHistoricInstanceName where:@"processInstanceId"
	                                                  is:processInstanceId];
	history.endTime = [NSDate date];
	history.state = state;
	if (reason != nil) {
		history.deleteReason = reason;
	}
}

- (void)processInstance:(NSString *)processInstanceId calledByCase:(NSString *)caseInstanceId
{
	WFHistoricProcessInstanceEntity *history = [self row:WFHistoricInstanceName where:@"processInstanceId"
	                                                  is:processInstanceId];
	history.superCaseInstanceId = caseInstanceId;
}

- (void)processInstance:(NSString *)processInstanceId
             migratedTo:(WFProcessDefinition *)target
             activities:(NSString *(^)(NSString *activityId))mapped
{
	if (![self records:WFHistoryLevelActivity]) {
		return;
	}
	WFHistoricProcessInstanceEntity *history = [self row:WFHistoricInstanceName where:@"processInstanceId"
	                                                  is:processInstanceId];
	history.definitionId = target.definitionId;
	history.definitionKey = target.processId;
	for (WFHistoricActivityInstanceEntity *activity in [_command fetch:WFHistoricActivityName
	         predicate:[NSPredicate predicateWithFormat:@"processInstanceId == %@ AND endTime == nil",
	             processInstanceId]
	              sort:nil
	             limit:0]) {
		NSString *activityId = activity.activityId;
		BOOL body = [activityId hasSuffix:@"#multiInstanceBody"];
		NSString *plain = body ? [activityId substringToIndex:[activityId length] - 18] : activityId;
		NSString *moved = mapped(plain);
		if (moved != nil) {
			activity.activityId = body ? [moved stringByAppendingString:@"#multiInstanceBody"] : moved;
		}
	}
}

- (NSString *)tenantOfEndedInstance:(NSString *)processInstanceId
{
	return [[self row:WFHistoricInstanceName where:@"processInstanceId" is:processInstanceId] tenantId];
}

#pragma mark - Activities

- (void)activityStarted:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	[self activityStarted:node execution:execution body:NO];
}

- (void)bodyStarted:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	[self activityStarted:node execution:execution body:YES];
}

- (void)activityStarted:(WFFlowNode *)node execution:(WFExecutionEntity *)execution body:(BOOL)body
{
	if (![self records:WFHistoryLevelActivity] || execution.activityInstanceId == nil) {
		return;
	}
	WFHistoricActivityInstanceEntity *row = [_command insert:WFHistoricActivityName];
	row.activityInstanceId = execution.activityInstanceId;
	row.activityId = body ? [node.elementId stringByAppendingString:@"#multiInstanceBody"] : node.elementId;
	row.activityName = [node.name isEqualToString:node.elementId] ? nil : node.name;
	row.activityType = body ? @"multiInstanceBody" : WFActivityType(node);
	row.processInstanceId = execution.processInstanceId;
	row.tenantId = execution.tenantId;
	row.startTime = [NSDate date];
	row.sequence = [_command.engine wf_nextSequence];
	[_openActivities setObject:row forKey:row.activityInstanceId];
}

- (void)activityEnded:(NSString *)activityInstanceId canceled:(BOOL)canceled
{
	if (![self records:WFHistoryLevelActivity] || activityInstanceId == nil) {
		return;
	}
	WFHistoricActivityInstanceEntity *row = [_openActivities objectForKey:activityInstanceId];
	if (row == nil) {
		row = [[_command fetch:WFHistoricActivityName
		             predicate:[NSPredicate predicateWithFormat:@"activityInstanceId == %@ AND endTime == nil",
		                 activityInstanceId]
		                  sort:nil
		                 limit:1] lastObject];
	}
	if (row == nil || row.endTime != nil) {
		return;
	}
	row.endTime = [NSDate date];
	row.canceled = canceled;
	[_openActivities removeObjectForKey:activityInstanceId];
}

- (void)activityOf:(WFExecutionEntity *)execution calledProcessInstance:(NSString *)processInstanceId
{
	WFHistoricActivityInstanceEntity *row = [_openActivities objectForKey:execution.activityInstanceId ?: @""];
	row.calledProcessInstanceId = processInstanceId;
}

#pragma mark - Tasks

- (void)taskStarted:(WFTaskEntity *)task
{
	if (![self records:WFHistoryLevelActivity]) {
		return;
	}
	WFHistoricTaskInstanceEntity *row = [_command insert:WFHistoricTaskName];
	row.taskId = task.taskId;
	row.name = task.name;
	row.taskDefinitionKey = task.taskDefinitionKey;
	row.assignee = task.assignee;
	row.processInstanceId = task.processInstanceId;
	row.caseInstanceId = task.caseInstanceId;
	row.tenantId = task.tenantId;
	row.startTime = task.createdAt;
}

- (void)task:(NSString *)taskId assignedTo:(NSString *)assignee
{
	if ([self records:WFHistoryLevelActivity]) {
		[(WFHistoricTaskInstanceEntity *)[self row:WFHistoricTaskName where:@"taskId" is:taskId] setAssignee:assignee];
	}
}

- (void)taskCompleted:(NSString *)taskId
{
	[self task:taskId endedBecause:WFTaskDeleteReasonCompleted];
}

- (void)task:(NSString *)taskId endedBecause:(NSString *)reason
{
	if (![self records:WFHistoryLevelActivity]) {
		return;
	}
	WFHistoricTaskInstanceEntity *row = [self row:WFHistoricTaskName where:@"taskId" is:taskId];
	if (row != nil && row.endTime == nil) {
		row.endTime = [NSDate date];
		row.deleteReason = reason;
	}
}

#pragma mark - Variables, jobs, incidents, decisions

- (void)variableChanged:(WFVariableEntity *)variable
{
	if ([self records:WFHistoryLevelFull]) {
		WFHistoricVariableUpdateEntity *update = [_command insert:WFHistoricUpdateName];
		update.updateId = [WFCommandContext newId];
		update.variableId = variable.variableId;
		update.name = variable.name;
		update.processInstanceId = variable.processInstanceId;
		update.caseInstanceId = variable.caseInstanceId;
		update.tenantId = variable.execution != nil ? variable.execution.tenantId
			: variable.caseExecution != nil ? variable.caseExecution.tenantId
			: [_command tenantOfInstance:variable.processInstanceId];
		update.time = [NSDate date];
		update.sequence = [_command.engine wf_nextSequence];
		[update wf_setValue:[variable wf_value]];
	}
	if (![self records:WFHistoryLevelAudit]) {
		return;
	}
	WFHistoricVariableEntity *history = [_variables objectForKey:variable.variableId]
		?: [self row:WFHistoricVariableName where:@"variableId" is:variable.variableId];
	if (history == nil) {
		history = [_command insert:WFHistoricVariableName];
		history.variableId = variable.variableId;
		history.name = variable.name;
		history.processInstanceId = variable.processInstanceId;
		history.caseInstanceId = variable.caseInstanceId;
		history.scopeIsProcessInstance = variable.execution.parent == nil;
	}
	[_variables setObject:history forKey:variable.variableId];
	[history wf_setValue:[variable wf_value]];
	history.updatedAt = [NSDate date];
}

- (void)job:(WFJobEntity *)job loggedAs:(NSString *)state
{
	if (![self records:WFHistoryLevelFull]) {
		return;
	}
	WFHistoricJobLogEntity *row = [_command insert:WFHistoricJobLogName];
	row.logId = [WFCommandContext newId];
	row.jobId = job.jobId;
	row.jobType = job.jobType;
	row.activityId = job.activityId;
	row.processInstanceId = job.processInstanceId;
	row.tenantId = job.tenantId;
	row.timestamp = [NSDate date];
	row.state = state;
	row.exceptionMessage = [state isEqualToString:WFJobLogStateFailed] ? job.exceptionMessage : nil;
	row.retries = job.retries;
	row.sequence = [_command.engine wf_nextSequence];
}

- (void)incidentRaised:(WFIncidentEntity *)incident
{
	if (![self records:WFHistoryLevelFull]) {
		return;
	}
	WFHistoricIncidentEntity *row = [_command insert:WFHistoricIncidentName];
	row.incidentId = incident.incidentId;
	row.incidentType = incident.incidentType;
	row.configuration = incident.configuration;
	row.message = incident.message;
	row.activityId = incident.activityId;
	row.processInstanceId = incident.processInstanceId;
	row.tenantId = incident.tenantId;
	row.createdAt = incident.createdAt;
	row.state = WFIncidentStateOpen;
}

- (void)incident:(NSString *)incidentId endedAs:(NSString *)state
{
	if (![self records:WFHistoryLevelFull]) {
		return;
	}
	WFHistoricIncidentEntity *row = [self row:WFHistoricIncidentName where:@"incidentId" is:incidentId];
	if (row != nil && row.endTime == nil) {
		row.endTime = [NSDate date];
		row.state = state;
	}
}

- (void)decision:(WFDecisionDefinition *)decision
       evaluated:(NSDictionary *)inputs
          result:(WFDecisionResult *)result
       execution:(WFExecutionEntity *)execution
{
	if (![self records:WFHistoryLevelFull]) {
		return;
	}
	WFHistoricDecisionInstanceEntity *row = [_command insert:WFHistoricDecisionName];
	row.decisionInstanceId = [WFCommandContext newId];
	row.decisionDefinitionId = decision.definitionId;
	row.decisionKey = decision.key;
	row.processInstanceId = execution.processInstanceId;
	row.tenantId = decision.tenantId;
	row.activityId = execution.activityId;
	row.activityInstanceId = execution.activityInstanceId;
	row.evaluationTime = [NSDate date];
	row.sequence = [_command.engine wf_nextSequence];
	row.inputs = [NSJSONSerialization dataWithJSONObject:WFJSONValue(inputs) options:0 error:NULL];
	row.outputs = [NSJSONSerialization dataWithJSONObject:WFJSONValue(result.resultList) options:0 error:NULL];
}

#pragma mark - Cases

- (void)caseInstanceStarted:(WFCaseExecutionEntity *)root definition:(WFCaseDefinition *)definition
{
	if (![self records:WFHistoryLevelActivity]) {
		return;
	}
	WFHistoricCaseInstanceEntity *history = [_command insert:WFHistoricCaseInstanceName];
	history.caseInstanceId = root.caseInstanceId;
	history.businessKey = root.businessKey;
	history.definitionId = definition.definitionId;
	history.definitionKey = definition.key;
	history.tenantId = definition.tenantId;
	history.startTime = root.createdAt;
	history.state = WFCaseStateActive;
	history.superProcessInstanceId = root.superProcessInstanceId;
	history.superCaseInstanceId = root.superCaseInstanceId;
}

- (void)caseInstance:(NSString *)caseInstanceId update:(void (^)(WFHistoricCaseInstanceEntity *row))update
{
	if (![self records:WFHistoryLevelActivity]) {
		return;
	}
	WFHistoricCaseInstanceEntity *row = [self row:WFHistoricCaseInstanceName where:@"caseInstanceId"
	                                           is:caseInstanceId];
	if (row != nil) {
		update(row);
	}
}

- (void)planItemCreated:(WFCaseExecutionEntity *)execution item:(WFCasePlanItem *)item
{
	if (![self records:WFHistoryLevelActivity]) {
		return;
	}
	WFHistoricCaseActivityInstanceEntity *row = [_command insert:WFHistoricCaseActivityName];
	row.caseActivityInstanceId = execution.caseExecutionId;
	row.caseInstanceId = execution.caseInstanceId;
	row.activityId = item.planItemId;
	row.activityName = item.name;
	row.activityType = item.activityType;
	row.required = execution.required;
	row.state = execution.state;
	row.tenantId = execution.tenantId;
	row.startTime = [NSDate date];
	row.sequence = [_command.engine wf_nextSequence];
}

- (void)planItemOf:(WFCaseExecutionEntity *)execution
            update:(void (^)(WFHistoricCaseActivityInstanceEntity *row))update
{
	if (![self records:WFHistoryLevelActivity] || execution.parent == nil) {
		return;
	}
	WFHistoricCaseActivityInstanceEntity *row = [self row:WFHistoricCaseActivityName
	                                                where:@"caseActivityInstanceId" is:execution.caseExecutionId];
	if (row != nil) {
		update(row);
	}
}

@end
