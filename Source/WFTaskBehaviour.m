#import "WFTaskBehaviour.h"
#import "WFCommandContext+Runtime.h"
#import "WFDecisionResult+Mapping.h"
#import "WFProcessEngine+Internal.h"
#import "WFEntities.h"

static NSError *
WFTaskError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@interface WFTaskBehaviour ()
{
@protected
	WFTask *_task;
	__unsafe_unretained WFCommandContext *_command;
}
- (instancetype)initWithTask:(WFTask *)task command:(WFCommandContext *)command;
@end

@interface WFPlainTaskBehaviour : WFTaskBehaviour
@end
@interface WFReceiveTaskBehaviour : WFTaskBehaviour
@end
@interface WFDecisionTaskBehaviour : WFTaskBehaviour
@end
@interface WFDelegateTaskBehaviour : WFTaskBehaviour
@end
@interface WFUserTaskBehaviour : WFTaskBehaviour
@end
@interface WFExternalTaskBehaviour : WFTaskBehaviour
@end

@implementation WFTaskBehaviour

+ (instancetype)behaviourOf:(WFTask *)task command:(WFCommandContext *)command
{
	Class kind = [WFExternalTaskBehaviour class];
	if (task.kind == WFTaskKindManual || task.kind == WFTaskKindNone
	    || (task.kind == WFTaskKindSend && task.actionKey == nil && task.delegate == nil)) {
		kind = [WFPlainTaskBehaviour class];
	} else if (task.kind == WFTaskKindReceive) {
		kind = [WFReceiveTaskBehaviour class];
	} else if (task.kind == WFTaskKindBusinessRule && (task.decisionRef != nil || task.decisionRefExpression != nil)) {
		kind = [WFDecisionTaskBehaviour class];
	} else if (task.delegate != nil) {
		kind = [WFDelegateTaskBehaviour class];
	} else if (task.kind == WFTaskKindUser) {
		kind = [WFUserTaskBehaviour class];
	}
	return [[kind alloc] initWithTask:task command:command];
}

- (instancetype)initWithTask:(WFTask *)task command:(WFCommandContext *)command
{
	if ((self = [super init])) {
		_task = task;
		_command = command;
	}
	return self;
}

- (void)execute:(WFExecutionEntity *)execution
{
	[_command completeActivity:execution];
}

@end

@implementation WFPlainTaskBehaviour
@end

@implementation WFReceiveTaskBehaviour

- (void)execute:(WFExecutionEntity *)execution
{
	/* Its message started the instance: it has come. */
	if (_task.isInstantiate && [_command takeMessageStartOf:execution.processInstanceId]) {
		[_command completeActivity:execution];
		return;
	}
	[_command subscribe:execution message:_task.messageName activity:_task.elementId];
}

@end

@implementation WFDecisionTaskBehaviour

- (void)execute:(WFExecutionEntity *)execution
{
	WFDecisionDefinition *decision = [_command decisionOf:_task
	                                             variables:[_command visibleVariables:execution]
	                                                tenant:execution.tenantId
	                                          deploymentId:[[_command definitionForExecution:execution] deploymentId]];
	WFDecisionResult *result = decision != nil
		? [_command evaluateDecision:decision variables:[_command visibleVariables:execution] execution:execution]
		: nil;
	if (result == nil) {
		return;
	}
	if (_task.resultVariable != nil) {
		NSError *error = nil;
		id value = [result wf_valueMappedBy:_task error:&error];
		if (value == nil) {
			[_command fail:error];
			return;
		}
		if (![_command setVariables:@{ _task.resultVariable: value } from:execution]) {
			return;
		}
	}
	[_command completeActivity:execution];
}

@end

@implementation WFDelegateTaskBehaviour

- (void)execute:(WFExecutionEntity *)execution
{
	WFDelegateExecution *context = [[WFDelegateExecution alloc] initWithCommand:_command execution:execution];
	context.activityId = _task.elementId;
	context.fields = [_command fieldsOf:_task.delegate execution:execution];
	NSError *error = nil;
	BOOL ok = [_command call:_task.delegate protocol:@protocol(WFActivityDelegate) fields:context.fields
	                   error:&error invoke:^BOOL(id delegate, NSError **callError) {
		return [delegate executeWithExecution:context error:callError];
	}];
	if ([_command failed]) {
		return;
	}
	if (ok) {
		[_command completeActivity:execution];
		return;
	}
	NSString *code = [[error userInfo] objectForKey:WFErrorRefKey];
	if (code != nil) {
		[_command throwBpmnError:code fromExecution:execution];
		return;
	}
	[_command fail:WFTaskError(WFErrorHandler, [NSString stringWithFormat:@"%@: %@", _task.elementId,
		[error localizedDescription]])];
}

@end

@implementation WFUserTaskBehaviour

- (void)execute:(WFExecutionEntity *)execution
{
	WFTaskEntity *row = [_command insert:@"WFTask"];
	row.taskId = [WFCommandContext newId];
	row.name = _task.name;
	row.taskDefinitionKey = _task.elementId;
	row.assignee = _task.assignee;
	row.processInstanceId = execution.processInstanceId;
	row.definitionId = execution.definitionId;
	row.tenantId = execution.tenantId;
	row.activityInstanceId = execution.activityInstanceId;
	row.createdAt = [NSDate date];
	row.priority = 50;
	row.execution = execution;
	row.processInstance = [execution processInstance];
	if (_task.form != nil) {
		row.form = [[_command fetch:@"WFFormRecord"
		                  predicate:[NSPredicate predicateWithFormat:@"formId == %@",
		                      [NSString stringWithFormat:@"%@:%@", execution.definitionId, _task.elementId]]
		                       sort:nil
		                      limit:1] lastObject];
	}
	if (![_command assign:_task to:row]) {
		return;
	}
	[_command.history taskStarted:row];
	if (![_command fireTaskListeners:WFListenerEventCreate task:row]
	    || (row.assignee != nil && ![_command fireTaskListeners:WFListenerEventAssignment task:row])) {
		return;
	}
	WFWorkItem *value = [WFWorkItem wf_workItemWithEntity:row];
	WFProcessEngine *engine = _command.engine;
	[_command afterCommit:^{
		[engine wf_taskCreated:value];
	}];
}

@end

/* Service, send, business rule and script tasks are external tasks under
 * the action's topic. */
@implementation WFExternalTaskBehaviour

- (void)execute:(WFExecutionEntity *)execution
{
	WFExternalTaskEntity *row = [_command insert:@"WFExternalTask"];
	row.externalTaskId = [WFCommandContext newId];
	row.topic = _task.actionKey ?: _task.elementId;
	row.activityId = _task.elementId;
	row.activityInstanceId = execution.activityInstanceId;
	row.processInstanceId = execution.processInstanceId;
	row.tenantId = execution.tenantId;
	row.createdAt = [NSDate date];
	row.execution = execution;
	/* The task's own priority, else the process's, else 0. */
	NSNumber *priority = _task.taskPriority ?: [[_command definitionForExecution:execution] defaultTaskPriority];
	row.priority = [priority longLongValue];
	NSString *externalTaskId = row.externalTaskId;
	NSString *processInstanceId = row.processInstanceId;
	WFProcessEngine *engine = _command.engine;
	[_command afterCommit:^{
		[engine wf_externalTaskCreated:externalTaskId processInstanceId:processInstanceId];
	}];
}

@end
