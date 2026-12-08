#import "WFEventBehaviour.h"
#import "WFCommandContext+Runtime.h"
#import "WFCompensation.h"
#import "WFGatewayBehaviour.h"
#import "WFThrownEvent.h"
#import "WFSubProcessBehaviour.h"
#import "WFProcessDefinition+Structure.h"
#import "WFEntities.h"

static BOOL
WFGone(NSManagedObject *object)
{
	return [object isDeleted] || [object managedObjectContext] == nil;
}

@interface WFEventBehaviour ()
{
@protected
	WFEvent *_event;
	__unsafe_unretained WFCommandContext *_command;
}
- (instancetype)initWithEvent:(WFEvent *)event command:(WFCommandContext *)command;
/* A part of a parallel multiple event has come: the subscription goes,
 * and YES while other parts still wait. */
- (BOOL)waitsForOtherParts:(WFExecutionEntity *)execution subscription:(WFEventSubscriptionEntity *)subscription;
@end

@interface WFStartEventBehaviour : WFEventBehaviour
@end
@interface WFThrowEventBehaviour : WFEventBehaviour
@end
@interface WFEndEventBehaviour : WFEventBehaviour
@end
@interface WFCatchEventBehaviour : WFEventBehaviour
@end
@interface WFBoundaryEventBehaviour : WFEventBehaviour
@end

@implementation WFEventBehaviour

+ (instancetype)behaviourOf:(WFEvent *)event command:(WFCommandContext *)command
{
	Class kind = Nil;
	switch (event.kind) {
	case WFEventKindStart: kind = [WFStartEventBehaviour class]; break;
	case WFEventKindIntermediateThrow: kind = [WFThrowEventBehaviour class]; break;
	case WFEventKindEnd: kind = [WFEndEventBehaviour class]; break;
	case WFEventKindIntermediateCatch: kind = [WFCatchEventBehaviour class]; break;
	case WFEventKindBoundary: kind = [WFBoundaryEventBehaviour class]; break;
	}
	return [[kind alloc] initWithEvent:event command:command];
}

- (instancetype)initWithEvent:(WFEvent *)event command:(WFCommandContext *)command
{
	if ((self = [super init])) {
		_event = event;
		_command = command;
	}
	return self;
}

- (void)execute:(WFExecutionEntity *)execution
{
	[_command leave:_event execution:execution];
}

- (void)triggeredOn:(WFExecutionEntity *)execution subscription:(WFEventSubscriptionEntity *)subscription
{
	if (subscription != nil) {
		[_command remove:subscription];
	}
	[_command leave:_event execution:execution];
}

- (BOOL)waitsForOtherParts:(WFExecutionEntity *)execution subscription:(WFEventSubscriptionEntity *)subscription
{
	if (subscription != nil) {
		[_command remove:subscription];
	}
	return [execution isWaitingFor:_event.elementId];
}

@end

@implementation WFStartEventBehaviour

/* However the instance was started, it has been -- once every part of a
 * parallel multiple start that started it has come. */
- (void)execute:(WFExecutionEntity *)execution
{
	if (_event.isParallelMultiple && [execution isWaitingFor:_event.elementId]) {
		return;
	}
	[_command leave:_event execution:execution];
}

- (void)triggeredOn:(WFExecutionEntity *)execution subscription:(WFEventSubscriptionEntity *)subscription
{
	if (execution.parent == nil && [execution.activityId isEqualToString:_event.elementId]) {
		/* A part of the parallel multiple start the instance waits at. */
		if ([self waitsForOtherParts:execution subscription:subscription]) {
			return;
		}
		for (WFJobEntity *job in execution.jobs) {
			if (![job isDeleted] && [job.jobType isEqualToString:WFJobTypeAsyncBefore]
			    && [job.activityId isEqualToString:_event.elementId]) {
				/* Its job passes the start. */
				return;
			}
		}
		[_command leave:_event execution:execution];
		return;
	}
	/* An event subprocess's start. Each part of a parallel multiple one
	 * once; it starts with the last, and a non-interrupting one waits for
	 * every part again. */
	if (_event.isParallelMultiple) {
		if ([self waitsForOtherParts:execution subscription:subscription]) {
			return;
		}
		if (!_event.isInterrupting) {
			[_command arm:_event on:execution];
		}
	}
	WFSubProcess *handler = [[_command definitionScopeOf:execution] wf_eventSubProcessStartedBy:_event.elementId];
	if (handler == nil) {
		[_command fail:[NSError errorWithDomain:WFErrorDomain code:WFErrorUnknownElement userInfo:@{
			NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%@ starts no event subprocess of its scope",
			                                                       _event.elementId] }]];
		return;
	}
	[(WFEventSubProcessBehaviour *)[WFSubProcessBehaviour behaviourOf:handler command:_command] triggeredOn:execution];
}

@end

@implementation WFThrowEventBehaviour

- (void)execute:(WFExecutionEntity *)execution
{
	if (_event.trigger == WFEventTriggerMultiple) {
		/* Its messages and signals first; then what its other part does. */
		[_command throwParts:_event execution:execution];
	}
	switch ([_event wf_actingTrigger]) {
	case WFEventTriggerEscalation:
		[_command throwEscalation:_event execution:execution];
		return;
	case WFEventTriggerCompensation:
		[_command.compensation throw:_event execution:execution];
		return;
	case WFEventTriggerLink:
		[self jump:execution];
		return;
	case WFEventTriggerMultiple:
		[_command leave:_event execution:execution];
		return;
	default:
		[_command throwParts:_event execution:execution];
		[_command leave:_event execution:execution];
		return;
	}
}

/* A link throw event: the path goes on at the catch event of the same
 * name in its scope. */
- (void)jump:(WFExecutionEntity *)execution
{
	WFProcessDefinition *scope = [_command scopeOf:_event.elementId execution:execution];
	WFFlowNode *target = [scope wf_linkCatchNamed:_event.linkName];
	if (![_command fire:_event.executionListeners event:WFListenerEventEnd on:execution
	           activity:_event.elementId canceled:NO]) {
		return;
	}
	[_command.history activityEnded:execution.activityInstanceId canceled:NO];
	WFCommandContext *command = _command;
	[_command schedule:^{
		if (!WFGone(execution)) {
			[command enter:target execution:execution];
		}
	}];
}

@end

@implementation WFEndEventBehaviour

- (void)execute:(WFExecutionEntity *)execution
{
	if (![_command fire:_event.executionListeners event:WFListenerEventEnd on:execution
	           activity:_event.elementId canceled:NO]) {
		return;
	}
	if (_event.trigger == WFEventTriggerMultiple) {
		/* Its messages and signals first; then what its other part does. */
		[_command throwParts:_event execution:execution];
	}
	switch ([_event wf_actingTrigger]) {
	case WFEventTriggerTerminate:
		[_command terminate:execution];
		return;
	case WFEventTriggerEscalation:
		[_command throwEscalation:_event execution:execution];
		return;
	case WFEventTriggerCompensation:
		[_command.compensation throw:_event execution:execution];
		return;
	case WFEventTriggerCancel:
		[_command.compensation cancelTransaction:_event execution:execution];
		return;
	case WFEventTriggerError:
		[_command.history activityEnded:execution.activityInstanceId canceled:NO];
		if (![[WFThrownEvent throwing:WFEventTriggerError code:[_event wf_part:WFEventTriggerError].errorRef
		                      command:_command]
		        propagateFrom:execution]) {
			/* Uncaught, as an end event its path ends all the same. */
			[_command endPath:execution];
		}
		return;
	case WFEventTriggerMultiple:
		[_command.history activityEnded:execution.activityInstanceId canceled:NO];
		[_command endPath:execution];
		return;
	default:
		[_command throwParts:_event execution:execution];
		[_command.history activityEnded:execution.activityInstanceId canceled:NO];
		[_command endPath:execution];
		return;
	}
}

@end

@implementation WFCatchEventBehaviour

- (void)execute:(WFExecutionEntity *)execution
{
	switch (_event.trigger) {
	case WFEventTriggerMessage:
	case WFEventTriggerSignal:
	case WFEventTriggerTimer:
	case WFEventTriggerMultiple:
		[_command arm:_event on:execution];
		return;
	case WFEventTriggerConditional:
		/* Holding already, it does not wait. */
		if ([_command.conditions conditionOf:_event holdsOn:execution]) {
			if ([_command setPayload:nil of:_event on:execution]) {
				[_command leave:_event execution:execution];
			}
		} else if (![_command failed]) {
			[_command subscribe:execution type:WFEventTypeConditional name:_event.elementId
			           activity:_event.elementId];
		}
		return;
	default:
		/* A link catch event: the path has jumped here. */
		[_command leave:_event execution:execution];
		return;
	}
}

- (void)triggeredOn:(WFExecutionEntity *)execution subscription:(WFEventSubscriptionEntity *)subscription
{
	if ([_event wf_isFreeCatch]) {
		/* An ad-hoc subprocess's catch event with no incoming flow: a path
		 * goes on from it, and it waits again -- a timer only when it
		 * repeats. */
		WFExecutionEntity *path = [_command pathBeside:execution
		                                       keeping:[_command scopeWaitsOf:[_command definitionScopeOf:execution]]];
		path.activityId = _event.elementId;
		path.activityInstanceId = [WFCommandContext newId];
		[_command.history activityStarted:_event execution:path];
		[_command leave:_event execution:path];
		return;
	}
	if ([WFGatewayBehaviour event:_event cameAfterGatewayOf:execution command:_command]) {
		if (![_command failed]) {
			[_command leave:_event execution:execution];
		}
		return;
	}
	if (subscription != nil) {
		[_command remove:subscription];
	}
	if (_event.trigger == WFEventTriggerMultiple) {
		if (_event.isParallelMultiple && [execution isWaitingFor:_event.elementId]) {
			/* Not every part has fired yet. */
			return;
		}
		/* The first part to fire is the event's; the others stop. */
		[_command disarm:_event.elementId on:execution];
	}
	[_command leave:_event execution:execution];
}

@end

@implementation WFBoundaryEventBehaviour

- (void)execute:(WFExecutionEntity *)execution
{
	(void)execution;
	[_command fail:[NSError errorWithDomain:WFErrorDomain code:WFErrorInvalidDefinition
	                               userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:
	                                   @"boundary event %@ has an incoming flow", _event.elementId] }]];
}

/* Each part of a parallel multiple one once; it fires with the last. */
- (void)triggeredOn:(WFExecutionEntity *)execution subscription:(WFEventSubscriptionEntity *)subscription
{
	if (_event.isParallelMultiple && [self waitsForOtherParts:execution subscription:subscription]) {
		return;
	}
	[_command boundary:_event firedOn:execution subscription:subscription];
}

@end
