#import "WFJobScheduler.h"
#import "WFCommandContext+Runtime.h"
#import "WFCompensation.h"
#import "WFProcessEngine+Internal.h"
#import "WFProcessDefinition+Structure.h"
#import "WFGatewayBehaviour.h"
#import "WFTimers.h"
#import "WFDuration.h"
#import "WFEntities.h"
#import "WFCaseRuntime.h"
#import "WFFeelInternal.h"

static NSError *
WFJobError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@implementation WFJobScheduler
{
	__unsafe_unretained WFCommandContext *_command;
}

- (instancetype)initWithCommand:(WFCommandContext *)command
{
	if ((self = [super init])) {
		_command = command;
	}
	return self;
}

#pragma mark - Making

/* A new job row, its attempts from the node's retry cycle, the engine
 * told of it once the command commits. */
- (WFJobEntity *)newJob:(NSString *)type
                   node:(WFFlowNode *)node
                    due:(NSDate *)due
              exclusive:(BOOL)exclusive
      processInstanceId:(NSString *)processInstanceId
               tenantId:(NSString *)tenantId
{
	return [self newJob:type activityId:node.elementId retryCycle:node.retryTimeCycle due:due exclusive:exclusive
	  processInstanceId:processInstanceId tenantId:tenantId];
}

- (WFJobEntity *)newJob:(NSString *)type
             activityId:(NSString *)activityId
             retryCycle:(NSString *)retryCycle
                    due:(NSDate *)due
              exclusive:(BOOL)exclusive
      processInstanceId:(NSString *)processInstanceId
               tenantId:(NSString *)tenantId
{
	NSInteger attempts = WF_DEFAULT_ATTEMPTS;
	NSArray *delays = nil;
	WFParseRetryCycle(retryCycle, &attempts, &delays);
	WFJobEntity *job = [_command insert:@"WFJob"];
	job.jobId = [WFCommandContext newId];
	job.jobType = type;
	job.activityId = activityId;
	job.processInstanceId = processInstanceId;
	job.tenantId = tenantId;
	job.dueDate = due;
	job.createdAt = [NSDate date];
	job.retries = (int32_t)attempts;
	job.exclusive = exclusive;
	[_command.history job:job loggedAs:WFJobLogStateCreated];
	NSString *jobId = job.jobId;
	WFProcessEngine *engine = _command.engine;
	[_command afterCommit:^{
		[engine wf_jobCreated:jobId processInstanceId:processInstanceId dueDate:due exclusive:exclusive];
	}];
	return job;
}

- (WFJobEntity *)job:(NSString *)type
          execution:(WFExecutionEntity *)execution
               node:(WFFlowNode *)node
                due:(NSDate *)due
{
	return [self job:type execution:execution node:node due:due exclusive:node.isExclusive];
}

- (WFJobEntity *)job:(NSString *)type
          execution:(WFExecutionEntity *)execution
               node:(WFFlowNode *)node
                due:(NSDate *)due
          exclusive:(BOOL)exclusive
{
	WFJobEntity *job = [self newJob:type node:node due:due exclusive:exclusive
	              processInstanceId:execution.processInstanceId tenantId:execution.tenantId];
	job.execution = execution;
	job.priority = [(node.jobPriority ?: [[_command definitionForExecution:execution] defaultJobPriority])
		longLongValue];
	return job;
}

- (void)timerFor:(WFEvent *)event on:(WFExecutionEntity *)execution
{
	NSDate *due = nil;
	NSString *repeat = nil;
	NSError *error = nil;
	if (!WFTimerSchedule(event.timer, [_command visibleVariables:execution], [NSDate date], &due, &repeat, &error)) {
		[_command fail:WFJobError(WFErrorInvalidState, [NSString stringWithFormat:@"%@: %@",
			event.elementId, [error localizedDescription]])];
		return;
	}
	WFJobEntity *job = [self job:WFJobTypeTimer execution:execution node:event due:due];
	job.repeat = repeat;
}

- (void)caseTimer:(WFTimer *)timer
              for:(WFCaseExecutionEntity *)execution
        variables:(NSDictionary *)variables
{
	NSDate *due = nil;
	NSString *repeat = nil;
	NSError *error = nil;
	BOOL scheduled = WFTimerSchedule(timer, variables, [NSDate date], &due, &repeat, &error);
	if (!scheduled && timer.kind == WFTimerKindDuration && [timer.expression root].kind != WFFeelNodeLiteral) {
		/* A computed timer that is not a duration may be a date, or a
		 * cycle. */
		for (NSNumber *kind in @[ @(WFTimerKindDate), @(WFTimerKindCycle) ]) {
			WFTimer *other = [[WFTimer alloc] initWithKind:(WFTimerKind)[kind integerValue] expression:timer.expression];
			NSError *otherError = nil;
			scheduled = scheduled || WFTimerSchedule(other, variables, [NSDate date], &due, &repeat, &otherError);
		}
	}
	if (!scheduled) {
		[_command fail:WFJobError(WFErrorInvalidState, [NSString stringWithFormat:@"%@: %@",
			execution.activityId, [[error localizedDescription] stringByReplacingOccurrencesOfString:@"not a duration"
			                                                                withString:@"not a duration, a date or a cycle"]])];
		return;
	}
	[self caseTimerDue:due repeat:repeat activityId:execution.activityId caseExecutionId:execution.caseExecutionId
	          tenantId:execution.tenantId];
}

- (void)caseTimerDue:(NSDate *)due
              repeat:(NSString *)repeat
          activityId:(NSString *)activityId
     caseExecutionId:(NSString *)caseExecutionId
            tenantId:(NSString *)tenantId
{
	WFJobEntity *job = [self newJob:WFJobTypeCaseTimer activityId:activityId retryCycle:nil due:due
	                      exclusive:YES processInstanceId:nil tenantId:tenantId];
	job.caseExecutionId = caseExecutionId;
	job.repeat = repeat;
}

/* A timer start event's cycle: the next job that starts an instance. */
- (void)nextTimerStart:(WFFlowNode *)start
            definition:(WFProcessDefinition *)definition
                 after:(NSDate *)last
                repeat:(NSString *)repeat
{
	NSDate *due = nil;
	NSString *remaining = nil;
	if (!WFTimerNextDue(repeat, last, &due, &remaining)) {
		return;
	}
	WFJobEntity *job = [self newJob:WFJobTypeTimerStart node:start due:due exclusive:YES processInstanceId:nil
	                      tenantId:definition.tenantId];
	job.definitionId = definition.definitionId;
	job.priority = [(start.jobPriority ?: definition.defaultJobPriority) longLongValue];
	job.repeat = remaining;
}

#pragma mark - Running

- (void)run:(WFJobEntity *)job
{
	[_command.span setAttribute:job.jobType forKey:@"workflow.job.type"];
	[_command.span setAttribute:job.activityId forKey:@"workflow.activity.id"];
	[_command.span setAttribute:job.processInstanceId forKey:@"workflow.process_instance.id"];
	[_command.history job:job loggedAs:WFJobLogStateSuccessful];
	if ([job.jobType isEqualToString:WFJobTypeTimerStart]) {
		[self runTimerStart:job];
		return;
	}
	if ([job.jobType isEqualToString:WFJobTypeCaseTimer]) {
		NSString *caseExecutionId = job.caseExecutionId;
		NSString *repeat = job.repeat;
		NSDate *last = job.dueDate ?: [NSDate date];
		NSString *activityId = job.activityId;
		NSString *tenantId = job.tenantId;
		[_command remove:job];
		/* A cycle's next firing waits on the same listener; it goes with
		 * the listener. */
		NSDate *due = nil;
		NSString *remaining = nil;
		BOOL again = repeat != nil && WFTimerNextDue(repeat, last, &due, &remaining);
		if (again) {
			[self caseTimerDue:due repeat:remaining activityId:activityId caseExecutionId:caseExecutionId
			          tenantId:tenantId];
		}
		[_command.cases timerFiredFor:caseExecutionId last:!again];
		return;
	}
	NSString *type = job.jobType;
	NSString *repeat = job.repeat;
	NSDate *last = job.dueDate ?: [NSDate date];
	WFExecutionEntity *execution = job.execution;
	WFFlowNode *node = [_command node:job.activityId of:execution];
	[_command remove:job];
	if (node == nil) {
		return;
	}
	if ([type isEqualToString:WFJobTypeTimer] && repeat != nil && [node wf_timerRepeats]) {
		/* The cycle's next firing waits on the same execution. */
		NSDate *due = nil;
		NSString *remaining = nil;
		if (WFTimerNextDue(repeat, last, &due, &remaining)) {
			WFJobEntity *next = [self job:WFJobTypeTimer execution:execution node:node due:due];
			next.repeat = remaining;
		}
	}
	BOOL boundary = [node isKindOfClass:[WFEvent class]] && [(WFEvent *)node kind] == WFEventKindBoundary;
	if ([type isEqualToString:WFJobTypeAsyncBefore] && boundary
	    && [(WFEvent *)node trigger] == WFEventTriggerCancel) {
		/* The transaction was canceled in an earlier command; its
		 * compensation runs now. */
		[_command.compensation compensateTransaction:(WFEvent *)node on:execution];
	} else if ([type isEqualToString:WFJobTypeAsyncBefore] && boundary) {
		/* The boundary fired in an earlier command; its path now passes
		 * the event. */
		execution.activityInstanceId = [WFCommandContext newId];
		[_command.history activityStarted:node execution:execution];
		[_command leave:node execution:execution];
	} else if ([type isEqualToString:WFJobTypeAsyncBefore]) {
		[_command enterNow:node execution:execution];
	} else if ([type isEqualToString:WFJobTypeAsyncAfter] && [node isKindOfClass:[WFGateway class]]) {
		[[WFGatewayBehaviour behaviourOf:(WFGateway *)node scope:[_command scopeOf:node.elementId execution:execution]
		                         command:_command] departNow:execution];
	} else if ([type isEqualToString:WFJobTypeAsyncAfter]) {
		[_command leaveNow:node execution:execution];
	} else {
		[_command event:node triggeredOn:execution subscription:nil];
	}
}

/* A timer start event fires: its next firing is scheduled, and it starts
 * an instance -- or, for a parallel multiple start, gives its timer to the
 * instances waiting at the start for it. */
- (void)runTimerStart:(WFJobEntity *)job
{
	NSString *repeat = job.repeat;
	NSDate *last = job.dueDate ?: [NSDate date];
	NSError *error = nil;
	WFProcessDefinition *definition = [_command.engine.repositoryService definitionWithId:job.definitionId error:&error];
	WFFlowNode *start = [definition flowNodeWithId:job.activityId];
	[_command remove:job];
	if (definition == nil || ![start isKindOfClass:[WFEvent class]]) {
		[_command fail:error ?: WFJobError(WFErrorInvalidDefinition, @"the timer start event is gone from its definition")];
		return;
	}
	if (repeat != nil) {
		[self nextTimerStart:start definition:definition after:last repeat:repeat];
	}
	if ([(WFEvent *)start isParallelMultiple]) {
		/* Only with none waiting does it start another. */
		NSUInteger delivered = 0;
		for (WFEventSubscriptionEntity *subscription in [_command fetch:@"WFEventSubscription"
		         predicate:[NSPredicate predicateWithFormat:@"eventType == %@ AND eventName == %@",
		             WFEventTypeTimerStart, start.elementId]
		              sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"createdAt" ascending:YES] ]
		             limit:0]) {
			if (![subscription isDeleted] && !subscription.execution.suspended
			    && [[_command processWaitingToStartOn:subscription] isEqualToString:definition.processId]) {
				[_command deliverSubscription:subscription variables:nil];
				delivered += 1;
			}
		}
		if (delivered > 0) {
			return;
		}
	}
	[_command startProcessInstance:definition businessKey:nil variables:nil startEvent:(WFEvent *)start
	                          part:[_command partOf:(WFEvent *)start trigger:WFEventTriggerTimer name:nil]
	                superExecution:nil];
}

@end
