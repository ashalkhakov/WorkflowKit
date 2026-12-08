#import "WFCompensation.h"
#import "WFCommandContext+Runtime.h"
#import "WFProcessEngine+Internal.h"
#import "WFProcessDefinition+Structure.h"
#import "WFHistoryRecorder.h"
#import "WFJobScheduler.h"
#import "WFEntities.h"

static BOOL
WFGone(NSManagedObject *object)
{
	return object == nil || [object isDeleted] || [object managedObjectContext] == nil;
}

static NSError *
WFCompensationError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@implementation WFCompensation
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

#pragma mark - Waiting compensations

/* The activity's compensation boundary event, if it has one. */
- (WFEvent *)boundaryOf:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	return [[_command scopeOf:node.elementId execution:execution] wf_boundaryOn:node
	                                                                   catching:WFEventTriggerCompensation
	                                                                       code:nil];
}

/* The scope execution in which the node's flow runs, from an execution
 * at or under it. */
- (WFExecutionEntity *)scopeExecutionFor:(WFFlowNode *)node from:(WFExecutionEntity *)execution
{
	WFProcessDefinition *scope = [_command scopeOf:node.elementId execution:execution];
	for (WFExecutionEntity *at = execution; at != nil; at = at.parent) {
		if ([_command definitionScopeOf:at] == scope) {
			return at;
		}
	}
	return nil;
}

- (NSArray<WFEventSubscriptionEntity *> *)waitingOn:(WFExecutionEntity *)execution
{
	return [execution subscriptionsOfType:WFEventTypeCompensate];
}

- (void)activityCompleted:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	if (![node isKindOfClass:[WFTask class]] && ![node isKindOfClass:[WFSubProcess class]]
	    && ![node isKindOfClass:[WFCallActivity class]]) {
		return;
	}
	if ([self boundaryOf:node execution:execution] == nil) {
		return;
	}
	WFExecutionEntity *scopeExecution = [self scopeExecutionFor:node from:execution];
	if (scopeExecution != nil) {
		[_command subscribe:scopeExecution type:WFEventTypeCompensate name:@"" activity:node.elementId];
	}
}

- (BOOL)subProcess:(WFFlowNode *)node completed:(WFExecutionEntity *)inner host:(WFExecutionEntity *)host
{
	if ([self keepEventScope:inner of:node host:host]) {
		return YES;
	}
	[self carryOutOf:inner node:node host:host];
	return NO;
}

/* A subprocess completed: the handlers waiting in it move up to the
 * scope around it -- unless it has a handler of its own, which stands for
 * them. */
- (void)carryOutOf:(WFExecutionEntity *)inner node:(WFFlowNode *)node host:(WFExecutionEntity *)host
{
	NSArray *waiting = [self waitingOn:inner];
	if ([waiting count] == 0) {
		return;
	}
	WFExecutionEntity *outer = [self boundaryOf:node execution:host] == nil
		? [self scopeExecutionFor:node from:host] : nil;
	/* The event scopes of completed subprocesses in it go along with
	 * their compensations, or with it. */
	for (WFExecutionEntity *eventScope in [inner.eventScopes allObjects]) {
		if (outer != nil && ![eventScope isDeleted]) {
			eventScope.eventScopeParent = outer;
		}
	}
	/* Oldest first, keeping their order. */
	for (WFEventSubscriptionEntity *subscription in [[waiting reverseObjectEnumerator] allObjects]) {
		if (outer != nil) {
			subscription.execution = outer;
			subscription.eventName = node.elementId;
			subscription.sequence = [_command.engine wf_nextSequence];
		} else {
			[_command remove:subscription];
		}
	}
}

/* What an execution kept as an event scope still waited for, its event
 * subprocesses' starts and its jobs, goes: only its compensations stay. */
- (void)stopWaitsOf:(WFExecutionEntity *)kept
{
	for (WFEventSubscriptionEntity *subscription in [kept.eventSubscriptions allObjects]) {
		if (![subscription isDeleted] && ![subscription.eventType isEqualToString:WFEventTypeCompensate]) {
			[_command remove:subscription];
		}
	}
	for (WFJobEntity *job in [kept.jobs allObjects]) {
		if (![job isDeleted]) {
			[_command.history job:job loggedAs:WFJobLogStateDeleted];
			[_command remove:job];
		}
	}
}

/* A called instance completed: when it can be compensated -- by its
 * process's compensation event subprocess, or by the handlers of what it
 * completed -- and its call activity has no compensation handler of its
 * own, its root stays, out of the tree, as an event scope of the call
 * activity in the calling instance: its variables as they are now, the
 * compensations waiting in it. It is the caller's from now on, with an id
 * of its own: the called instance has ended. */
- (BOOL)keepCalledInstance:(WFExecutionEntity *)root for:(WFExecutionEntity *)caller
{
	WFFlowNode *call = [_command node:caller.activityId of:caller];
	if (![call isKindOfClass:[WFCallActivity class]] || [self boundaryOf:call execution:caller] != nil) {
		return NO;
	}
	if ([[_command definitionForExecution:root] wf_compensationEventSubProcess] == nil
	    && [[self waitingOn:root] count] == 0) {
		return NO;
	}
	WFExecutionEntity *outer = [self scopeExecutionFor:call from:caller];
	if (outer == nil) {
		return NO;
	}
	[self stopWaitsOf:root];
	NSString *processInstanceId = caller.processInstanceId;
	NSMutableArray *kept = [NSMutableArray arrayWithObject:root];
	for (NSUInteger i = 0; i < [kept count]; i++) {
		WFExecutionEntity *at = [kept objectAtIndex:i];
		at.processInstanceId = processInstanceId;
		for (WFVariableEntity *variable in at.variables) {
			variable.processInstanceId = processInstanceId;
		}
		for (WFEventSubscriptionEntity *subscription in at.eventSubscriptions) {
			subscription.processInstanceId = processInstanceId;
		}
		[kept addObjectsFromArray:[at.eventScopes allObjects]];
		[kept addObjectsFromArray:[at.children allObjects]];
	}
	root.executionId = [WFCommandContext newId];
	root.superExecution = nil;
	root.eventScopeParent = outer;
	root.isActive = NO;
	root.activityId = call.elementId;
	root.activityInstanceId = nil;
	WFEventSubscriptionEntity *subscription = [_command subscribe:outer type:WFEventTypeCompensate name:@""
	                                                     activity:call.elementId];
	subscription.configuration = root.executionId;
	return YES;
}

/* A subprocess with a compensation event subprocess completed: its scope
 * execution stays, out of the tree, as an event scope -- its variables as
 * they are now, the compensations waiting in it -- on the scope execution
 * where the subprocess's own compensation waits. NO when it has none. */
- (BOOL)keepEventScope:(WFExecutionEntity *)scopeExecution
                    of:(WFFlowNode *)node
                  host:(WFExecutionEntity *)host
{
	if ([node wf_compensationEventSubProcess] == nil) {
		return NO;
	}
	WFExecutionEntity *outer = [self scopeExecutionFor:node from:host];
	if (outer == nil) {
		return NO;
	}
	[self stopWaitsOf:scopeExecution];
	/* One instance of a multi-instance subprocess: what is the
	 * instance's own -- its loop counter, element variable and inputs --
	 * is the subprocess's too. */
	if ([host isInstanceOf:node.elementId]) {
		for (WFVariableEntity *variable in [host.variables allObjects]) {
			if (![variable isDeleted] && [scopeExecution localVariableNamed:variable.name] == nil
			    && ![_command setLocal:variable.name value:[variable wf_value] on:scopeExecution]) {
				return NO;
			}
		}
	}
	scopeExecution.parent = nil;
	scopeExecution.eventScopeParent = outer;
	scopeExecution.isActive = NO;
	scopeExecution.activityId = node.elementId;
	scopeExecution.activityInstanceId = nil;
	WFEventSubscriptionEntity *subscription = [_command subscribe:outer type:WFEventTypeCompensate name:@""
	                                                     activity:node.elementId];
	subscription.configuration = scopeExecution.executionId;
	return YES;
}

#pragma mark - Compensating

/* The handlers of the completed activities in the event's scope -- the
 * one named, or all -- run one after another, newest first, and the
 * thrower waits for them. */
- (void)throw:(WFEvent *)event execution:(WFExecutionEntity *)execution
{
	WFExecutionEntity *scopeExecution = [self scopeExecutionFor:event from:execution];
	/* In an event subprocess it compensates the scope around it: for a
	 * compensation event subprocess, the completed subprocess's, kept in
	 * its event scope. */
	WFExecutionEntity *host = scopeExecution.parent;
	WFFlowNode *owner = host.activityId != nil
		? [[_command definitionForExecution:host] flowNodeWithId:host.activityId] : nil;
	if ([owner isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)owner isTriggeredByEvent]) {
		scopeExecution = host.isCompensation ? host : [self scopeExecutionFor:owner from:host];
	}
	WFEvent *compensate = [event wf_part:WFEventTriggerCompensation] ?: event;
	NSString *target = compensate.activityRef;
	NSMutableArray *queued = [NSMutableArray array];
	for (WFEventSubscriptionEntity *subscription in [self waitingOn:scopeExecution]) {
		if (target == nil || [subscription.activityId isEqualToString:target]
		    || [subscription.eventName isEqualToString:target]) {
			[queued addObject:subscription];
		}
	}
	/* Queued on the thrower, which works through them; or, when it does
	 * not wait for them, on a path of their own beside it, which ends with
	 * the last. */
	WFExecutionEntity *runner = execution;
	if (!compensate.waitsForCompletion && [queued count] > 0) {
		WFExecutionEntity *level = [self scopeExecutionFor:event from:execution];
		BOOL alone = execution == level;
		runner = [_command pathBeside:level keeping:[_command scopeWaitsOf:[_command definitionScopeOf:level]]];
		runner.activityId = nil;
		runner.isActive = NO;
		if (alone) {
			for (WFExecutionEntity *path in [level concurrentChildren]) {
				if (path != runner) {
					execution = path;
				}
			}
		}
	}
	for (WFEventSubscriptionEntity *subscription in queued) {
		subscription.eventType = WFEventTypeCompensating;
		subscription.execution = runner;
	}
	execution.isActive = NO;
	if (runner != execution) {
		WFExecutionEntity *thrower = execution;
		[_command schedule:^{
			if (!WFGone(runner)) {
				[self next:runner];
			}
		}];
		[self next:thrower];
		return;
	}
	[self next:execution];
}

- (void)handlerEnded:(WFExecutionEntity *)scopeExecution
{
	WFExecutionEntity *thrower = scopeExecution.parent;
	[_command remove:scopeExecution];
	[self next:thrower];
}

/* The next handler queued on the thrower runs; with none left, the
 * thrower goes on. */
- (void)next:(WFExecutionEntity *)thrower
{
	WFEventSubscriptionEntity *next = [[thrower subscriptionsOfType:WFEventTypeCompensating] firstObject];
	if (next == nil && thrower.activityId == nil) {
		/* Done, where no event threw: a called instance's handlers have
		 * run, or those a throw that did not wait for set going. */
		if (thrower.isCompensation) {
			[_command scopeEnded:thrower];
		} else {
			[_command endPath:thrower];
		}
		return;
	}
	if (next == nil) {
		/* Done: the thrower goes on, or its path ends. */
		thrower.isActive = YES;
		WFFlowNode *event = [_command node:thrower.activityId of:thrower];
		if (event == nil) {
			return;
		}
		if ([(WFEvent *)event kind] == WFEventKindEnd) {
			[_command.history activityEnded:thrower.activityInstanceId canceled:NO];
			[_command endPath:thrower];
		} else {
			[_command leave:event execution:thrower];
		}
		return;
	}
	WFFlowNode *activity = [_command node:next.activityId of:thrower];
	if (next.configuration != nil) {
		NSString *eventScopeId = next.configuration;
		[_command remove:next];
		[self compensate:activity in:eventScopeId thrower:thrower];
		return;
	}
	WFEvent *boundary = activity != nil ? [self boundaryOf:activity execution:thrower] : nil;
	WFFlowNode *handler = boundary != nil ? [_command node:boundary.compensationHandlerId of:thrower] : nil;
	[_command remove:next];
	if (handler == nil) {
		[self next:thrower];
		return;
	}
	WFExecutionEntity *compensating = [_command newChildOf:thrower concurrent:NO];
	compensating.isCompensation = YES;
	WFCommandContext *command = _command;
	[command schedule:^{
		if (!WFGone(compensating)) {
			[command enter:handler execution:compensating];
		}
	}];
}

/* A subprocess compensated by its compensation event subprocess, which
 * runs in the event scope the subprocess left; a call activity by its
 * called process's, in the instance it kept, or without one by the
 * handlers of what that instance completed. */
- (void)compensate:(WFFlowNode *)activity in:(NSString *)eventScopeId thrower:(WFExecutionEntity *)thrower
{
	WFExecutionEntity *eventScope = [thrower eventScopeWithId:eventScopeId];
	BOOL called = [activity isKindOfClass:[WFCallActivity class]];
	WFSubProcess *handler = called && eventScope != nil
		? [[_command definitionForExecution:eventScope] wf_compensationEventSubProcess]
		: [activity wf_compensationEventSubProcess];
	if (eventScope == nil || (handler == nil && !called)) {
		[self next:thrower];
		return;
	}
	eventScope.eventScopeParent = nil;
	eventScope.parent = thrower;
	eventScope.isCompensation = YES;
	eventScope.isActive = YES;
	if (handler == nil) {
		eventScope.activityId = nil;
		eventScope.isActive = NO;
		for (WFEventSubscriptionEntity *waiting in [self waitingOn:eventScope]) {
			waiting.eventType = WFEventTypeCompensating;
		}
		[_command schedule:^{
			if (!WFGone(eventScope)) {
				[self next:eventScope];
			}
		}];
		return;
	}
	WFCommandContext *command = _command;
	[command schedule:^{
		if (!WFGone(eventScope)) {
			[command enter:handler execution:eventScope];
		}
	}];
}

#pragma mark - Transactions

/* A cancel end event cancels the transaction it is in, through the cancel
 * boundary event on it: whatever runs in the transaction -- every instance
 * of a multi-instance one -- is interrupted, the activities it completed
 * are compensated, newest first, and then the path leaves through the
 * boundary. Subprocesses in it that had not completed are not
 * compensated. */
- (void)cancelTransaction:(WFEvent *)event execution:(WFExecutionEntity *)execution
{
	[_command.history activityEnded:execution.activityInstanceId canceled:NO];
	/* Ended: canceling the transaction does not end it again. */
	execution.activityInstanceId = nil;
	WFExecutionEntity *scopeExecution = [self scopeExecutionFor:event from:execution];
	/* The boundary events wait on the transaction's scope execution, or
	 * for a multi-instance one on its body, above the instance. */
	WFExecutionEntity *inner = scopeExecution.parent.parent.isMultiInstanceBody
		? scopeExecution.parent.parent : scopeExecution;
	WFExecutionEntity *host = inner.parent;
	WFFlowNode *node = host != nil ? [_command node:host.activityId of:host] : nil;
	WFEvent *boundary = nil;
	if ([node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTransaction]) {
		boundary = [[_command scopeOf:node.elementId execution:host] wf_boundaryOn:node
		                                                                  catching:WFEventTriggerCancel
		                                                                      code:nil];
	}
	if (boundary == nil) {
		[_command fail:WFCompensationError(WFErrorInvalidDefinition, [NSString stringWithFormat:
			@"cancel end event %@ is not in a transaction with a cancel boundary event", event.elementId])];
		return;
	}
	/* What the transaction completed, in each instance of it. */
	WFProcessDefinition *transaction = [(WFSubProcess *)node innerDefinition];
	NSMutableArray *completed = [NSMutableArray array];
	for (WFExecutionEntity *under in [inner subtree]) {
		if ([_command definitionScopeOf:under] == transaction) {
			[completed addObjectsFromArray:[self waitingOn:under]];
			for (WFExecutionEntity *eventScope in [under.eventScopes allObjects]) {
				eventScope.eventScopeParent = host;
			}
		}
	}
	[_command cancelSubtree:inner];
	[_command fireCanceledEndOf:host];
	[_command.history activityEnded:host.activityInstanceId canceled:YES];
	/* Queued on the boundary's path, which works through them. */
	for (WFEventSubscriptionEntity *subscription in completed) {
		subscription.eventType = WFEventTypeCompensating;
		subscription.execution = host;
	}
	[_command remove:inner];
	host.activityId = boundary.elementId;
	host.isActive = NO;
	if (boundary.isAsyncBefore) {
		host.activityInstanceId = nil;
		[_command.jobs job:WFJobTypeAsyncBefore execution:host node:boundary due:[NSDate date]];
		return;
	}
	[self compensateTransaction:boundary on:host];
}

- (void)compensateTransaction:(WFEvent *)boundary on:(WFExecutionEntity *)path
{
	path.activityInstanceId = [WFCommandContext newId];
	[_command.history activityStarted:boundary execution:path];
	path.isActive = NO;
	[self next:path];
}

@end
