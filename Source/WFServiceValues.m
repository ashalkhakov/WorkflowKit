#import "WFProcessEngine+Internal.h"
#import "WFCommandContext.h"
#import "WFMigration.h"
#import "WFModification.h"
#import "WFEntities.h"
#import "WFTaskQuery+Internal.h"
#import "WFFlowElements.h"
#import "WFProcessDefinition.h"
#import "WFServiceValues.h"

NSString * const WFProcessInstanceStateActive = @"ACTIVE";
NSString * const WFProcessInstanceStateCompleted = @"COMPLETED";
NSString * const WFProcessInstanceStateInternallyTerminated = @"INTERNALLY_TERMINATED";
NSString * const WFProcessInstanceStateExternallyTerminated = @"EXTERNALLY_TERMINATED";
NSString * const WFTaskDeleteReasonCompleted = @"completed";
NSString * const WFTaskDeleteReasonDeleted = @"deleted";
NSString * const WFIncidentStateOpen = @"open";
NSString * const WFIncidentStateResolved = @"resolved";
NSString * const WFIncidentStateDeleted = @"deleted";
NSString * const WFJobLogStateCreated = @"created";
NSString * const WFJobLogStateSuccessful = @"successful";
NSString * const WFJobLogStateFailed = @"failed";
NSString * const WFJobLogStateDeleted = @"deleted";


#pragma mark - Values

@implementation WFProcessInstance

+ (instancetype)wf_instanceWithExecution:(WFExecutionEntity *)root
                              definition:(WFProcessDefinition *)definition
                                   ended:(BOOL)ended
{
	WFProcessInstance *instance = [[WFProcessInstance alloc] init];
	instance.processInstanceId = root.processInstanceId;
	instance.businessKey = root.businessKey;
	instance.definitionId = root.definitionId;
	instance.definitionKey = definition.processId;
	instance.tenantId = root.tenantId;
	instance.superProcessInstanceId = root.superProcessInstanceId;
	instance.superCaseInstanceId = root.superCaseInstanceId;
	instance.suspended = root.suspended;
	instance.ended = ended;
	return instance;
}

+ (instancetype)wf_endedInstance:(NSString *)processInstanceId
                     businessKey:(NSString *)businessKey
                      definition:(WFProcessDefinition *)definition
{
	WFProcessInstance *instance = [[WFProcessInstance alloc] init];
	instance.processInstanceId = processInstanceId;
	instance.businessKey = businessKey;
	instance.definitionId = definition.definitionId;
	instance.definitionKey = definition.processId;
	instance.tenantId = definition.tenantId;
	instance.ended = YES;
	return instance;
}

+ (instancetype)wf_instanceWithHistory:(WFHistoricProcessInstanceEntity *)history
{
	WFProcessInstance *instance = [[WFProcessInstance alloc] init];
	instance.processInstanceId = history.processInstanceId;
	instance.businessKey = history.businessKey;
	instance.definitionId = history.definitionId;
	instance.definitionKey = history.definitionKey;
	instance.tenantId = history.tenantId;
	instance.superProcessInstanceId = history.superProcessInstanceId;
	instance.superCaseInstanceId = history.superCaseInstanceId;
	instance.ended = history.endTime != nil;
	return instance;
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<WFProcessInstance %@ %@%@>",
		self.processInstanceId, self.definitionKey, self.ended ? @" ended" : @""];
}

@end

@implementation WFWorkItem

+ (instancetype)wf_workItemWithEntity:(WFTaskEntity *)entity
{
	WFWorkItem *task = [[WFWorkItem alloc] init];
	task.taskId = entity.taskId;
	task.name = entity.name;
	task.taskDefinitionKey = entity.taskDefinitionKey;
	task.assignee = entity.assignee;
	task.processInstanceId = entity.processInstanceId;
	task.definitionId = entity.definitionId;
	task.caseInstanceId = entity.caseInstanceId;
	task.caseExecutionId = entity.caseExecutionId;
	task.caseDefinitionId = entity.caseDefinitionId;
	task.tenantId = entity.tenantId;
	task.createdAt = entity.createdAt;
	task.dueDate = entity.dueDate;
	task.priority = entity.priority;
	task.suspended = entity.suspended;
	task.followUpDate = entity.followUpDate;
	NSMutableArray *users = [NSMutableArray array];
	NSMutableArray *groups = [NSMutableArray array];
	for (WFIdentityLinkEntity *link in entity.identityLinks) {
		if ([link isDeleted] || ![link.type isEqualToString:WFIdentityLinkCandidate]) {
			continue;
		}
		if (link.userId != nil) {
			[users addObject:link.userId];
		}
		if (link.groupId != nil) {
			[groups addObject:link.groupId];
		}
		if (link.claimName != nil) {
			[groups addObject:[NSString stringWithFormat:@"%@:%@", link.claimName, link.claimValue ?: @""]];
		}
	}
	task.candidateUsers = [users sortedArrayUsingSelector:@selector(compare:)];
	task.candidateGroups = [groups sortedArrayUsingSelector:@selector(compare:)];
	return task;
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<WFWorkItem %@ %@>", self.taskDefinitionKey, self.taskId];
}

@end

@implementation WFHistoricProcessInstance

+ (instancetype)wf_instanceWithEntity:(WFHistoricProcessInstanceEntity *)entity
{
	WFHistoricProcessInstance *instance = [[WFHistoricProcessInstance alloc] init];
	instance.processInstanceId = entity.processInstanceId;
	instance.businessKey = entity.businessKey;
	instance.definitionId = entity.definitionId;
	instance.definitionKey = entity.definitionKey;
	instance.tenantId = entity.tenantId;
	instance.startTime = entity.startTime;
	instance.endTime = entity.endTime;
	instance.state = entity.state;
	instance.superProcessInstanceId = entity.superProcessInstanceId;
	instance.superCaseInstanceId = entity.superCaseInstanceId;
	instance.deleteReason = entity.deleteReason;
	return instance;
}

@end
