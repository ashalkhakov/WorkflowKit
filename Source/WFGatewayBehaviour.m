#import "WFGatewayBehaviour.h"
#import "WFCommandContext+Runtime.h"
#import "WFSubProcessBehaviour.h"
#import "WFProcessDefinition+Structure.h"
#import "WFEntities.h"

static NSError *
WFGatewayError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

static BOOL
WFGone(NSManagedObject *object)
{
	return [object isDeleted] || [object managedObjectContext] == nil;
}

@interface WFGatewayBehaviour ()
{
@protected
	WFGateway *_gateway;
	WFProcessDefinition *_scope;
	__unsafe_unretained WFCommandContext *_command;
}
- (instancetype)initWithGateway:(WFGateway *)gateway
                          scope:(WFProcessDefinition *)scope
                        command:(WFCommandContext *)command;
/* A path fewer may complete the join: by default, there is none. */
- (void)tryJoinAt:(WFExecutionEntity *)level;
@end

@interface WFExclusiveGatewayBehaviour : WFGatewayBehaviour
@end
@interface WFParallelGatewayBehaviour : WFGatewayBehaviour
@end
@interface WFInclusiveGatewayBehaviour : WFGatewayBehaviour
@end
@interface WFComplexGatewayBehaviour : WFGatewayBehaviour
@end
@interface WFEventBasedGatewayBehaviour : WFGatewayBehaviour
@end

@implementation WFGatewayBehaviour

+ (instancetype)behaviourOf:(WFGateway *)gateway
                      scope:(WFProcessDefinition *)scope
                    command:(WFCommandContext *)command
{
	Class kind = Nil;
	switch (gateway.kind) {
	case WFGatewayKindExclusive: kind = [WFExclusiveGatewayBehaviour class]; break;
	case WFGatewayKindParallel: kind = [WFParallelGatewayBehaviour class]; break;
	case WFGatewayKindInclusive: kind = [WFInclusiveGatewayBehaviour class]; break;
	case WFGatewayKindComplex: kind = [WFComplexGatewayBehaviour class]; break;
	case WFGatewayKindEventBased: kind = [WFEventBasedGatewayBehaviour class]; break;
	}
	return [[kind alloc] initWithGateway:gateway scope:scope command:command];
}

- (instancetype)initWithGateway:(WFGateway *)gateway
                          scope:(WFProcessDefinition *)scope
                        command:(WFCommandContext *)command
{
	if ((self = [super init])) {
		_gateway = gateway;
		_scope = scope;
		_command = command;
	}
	return self;
}

- (void)arrive:(WFExecutionEntity *)execution
{
	[self depart:execution];
}

- (void)departNow:(WFExecutionEntity *)execution
{
	(void)execution;
}

- (void)tryJoinAt:(WFExecutionEntity *)level
{
	(void)level;
}

+ (void)retryJoinsAt:(WFExecutionEntity *)level command:(WFCommandContext *)command
{
	/* A path fewer may be what a path waiting at an inclusive join waits
	 * for, so the paths are read as an arrival reads them, and the scope
	 * execution updated: a path ending as another arrives conflicts. */
	WFProcessDefinition *definition = [command definitionForExecution:level];
	if (definition == nil || ![definition wf_hasReachingJoin]) {
		return;
	}
	[self arriveAtJoin:level command:command];
	NSMutableSet *gateways = [NSMutableSet set];
	for (WFExecutionEntity *path in [command pathsAt:level]) {
		if (path.isActive || path.activityId == nil) {
			continue;
		}
		WFFlowNode *node = [command node:path.activityId of:path];
		if ([node isKindOfClass:[WFGateway class]]
		    && ([(WFGateway *)node kind] == WFGatewayKindInclusive
		        || [(WFGateway *)node kind] == WFGatewayKindComplex)) {
			[gateways addObject:node.elementId];
		}
	}
	for (NSString *gatewayId in gateways) {
		WFGatewayBehaviour *behaviour = [self behaviourOf:(WFGateway *)[command node:gatewayId of:level]
		                                            scope:[command scopeOf:gatewayId execution:level]
		                                          command:command];
		[command schedule:^{
			if (!WFGone(level)) {
				[behaviour tryJoinAt:level];
			}
		}];
	}
}

+ (BOOL)event:(WFFlowNode *)node cameAfterGatewayOf:(WFExecutionEntity *)execution command:(WFCommandContext *)command
{
	WFFlowNode *at = [command node:execution.activityId of:execution];
	if (![at isKindOfClass:[WFGateway class]] || [(WFGateway *)at kind] != WFGatewayKindEventBased) {
		return NO;
	}
	/* Only the gateway's events stop: an event subprocess of the scope
	 * may be waiting on the same execution. */
	NSMutableSet *targets = [NSMutableSet set];
	WFProcessDefinition *scope = [command scopeOf:at.elementId execution:execution];
	for (WFSequenceFlow *flow in [scope outgoingFlowsFrom:at.elementId]) {
		[targets addObject:flow.targetId];
	}
	for (WFEventSubscriptionEntity *other in [execution.eventSubscriptions allObjects]) {
		if ([targets containsObject:other.activityId]) {
			[command remove:other];
		}
	}
	for (WFJobEntity *other in [execution.jobs allObjects]) {
		if ([targets containsObject:other.activityId]) {
			[command.history job:other loggedAs:WFJobLogStateDeleted];
			[command remove:other];
		}
	}
	if (![command fire:at.executionListeners event:WFListenerEventEnd on:execution activity:at.elementId
	          canceled:NO]) {
		return YES;
	}
	[command.history activityEnded:execution.activityInstanceId canceled:NO];
	execution.activityId = node.elementId;
	execution.activityInstanceId = [WFCommandContext newId];
	[command.history activityStarted:node execution:execution];
	return YES;
}

/* The path leaves the gateway, after any join: by its choice of flows, or,
 * with asyncAfter, by a job that makes that choice. */
- (void)depart:(WFExecutionEntity *)execution
{
	if (![_command fire:_gateway.executionListeners event:WFListenerEventEnd on:execution
	           activity:_gateway.elementId canceled:NO]) {
		return;
	}
	if (_gateway.isAsyncAfter) {
		[_command.history activityEnded:execution.activityInstanceId canceled:NO];
		[_command.jobs job:WFJobTypeAsyncAfter execution:execution node:_gateway due:[NSDate date]];
		return;
	}
	[self departNow:execution];
}

/* A path arrives at a join, which reads the other paths and writes none
 * of them. Every arrival updates the scope execution, so of two commands
 * arriving at once the second to commit conflicts instead of each missing
 * the other -- provided what a command saw of the other paths is no older
 * than its snapshot of the scope execution. A path this context loaded
 * earlier in the command keeps the values it had then, so the scope
 * execution is read first and the other paths again after it. */
+ (void)arriveAtJoin:(WFExecutionEntity *)level command:(WFCommandContext *)command
{
	level.lockRevision += 1;
	/* Each path is made a fault again and read at once, with no staleness
	 * allowed: Core Data otherwise fulfils a fault from a row it cached. */
	NSManagedObjectContext *context = command.context;
	NSTimeInterval staleness = [context stalenessInterval];
	[context setStalenessInterval:0.0];
	for (WFExecutionEntity *path in [level.children allObjects]) {
		if (![path isInserted] && ![path isDeleted] && ![path hasChanges]) {
			[context refreshObject:path mergeChanges:NO];
			(void)path.activityId;
		}
	}
	[context setStalenessInterval:staleness];
}

/* The path stops at the join; answers the level whose paths it joins. */
- (WFExecutionEntity *)waitAtJoin:(WFExecutionEntity *)execution
{
	execution.isActive = NO;
	WFExecutionEntity *level = [_command levelOf:execution];
	[WFGatewayBehaviour arriveAtJoin:level command:_command];
	return level;
}

- (NSArray<WFExecutionEntity *> *)waitingAt:(WFExecutionEntity *)level
{
	NSMutableArray *waiting = [NSMutableArray array];
	for (WFExecutionEntity *path in [_command pathsAt:level]) {
		if (!path.isActive && [path.activityId isEqualToString:_gateway.elementId]) {
			[waiting addObject:path];
		}
	}
	return waiting;
}

/* The other arrivals end; the survivor goes on, folded back into its
 * scope execution when it is the one path left. */
- (void)join:(NSArray<WFExecutionEntity *> *)others into:(WFExecutionEntity *)survivor level:(WFExecutionEntity *)level
{
	for (WFExecutionEntity *other in others) {
		[_command.history activityEnded:other.activityInstanceId canceled:NO];
		[_command remove:other];
	}
	survivor.isActive = YES;
	WFExecutionEntity *path = survivor;
	if (survivor.isConcurrent && [[level concurrentChildren] count] == 1 && [WFAdHocSubProcessBehaviour of:level command:_command] == nil) {
		[_command compact:level into:survivor];
		path = level;
	}
	[self depart:path];
}

/* The outgoing flows, the default apart, whose conditions hold; the
 * default as the second answer. nil, the command failed, when a condition
 * cannot be evaluated. */
- (NSArray<WFSequenceFlow *> *)flowsHoldingFor:(WFExecutionEntity *)execution
                                         first:(BOOL)first
                                      fallback:(WFSequenceFlow **)fallback
{
	NSMutableArray *taken = [NSMutableArray array];
	for (WFSequenceFlow *flow in [_scope wf_ordered:[_scope outgoingFlowsFrom:_gateway.elementId]]) {
		if (flow.isDefaultFlow || [flow.elementId isEqualToString:_gateway.defaultFlowId]) {
			*fallback = flow;
			continue;
		}
		NSError *error = nil;
		BOOL holds = [_command condition:flow holdsFor:execution error:&error];
		if (error != nil) {
			[_command fail:error];
			return nil;
		}
		if (holds) {
			[taken addObject:flow];
			if (first) {
				return taken;
			}
		}
	}
	return taken;
}

- (void)noPath
{
	NSString *kind = _gateway.kind == WFGatewayKindExclusive ? @"exclusive"
		: _gateway.kind == WFGatewayKindInclusive ? @"inclusive" : @"complex";
	[_command fail:WFGatewayError(WFErrorNoPath, [NSString stringWithFormat:@"%@ gateway %@ matched no outgoing flow",
		kind, _gateway.elementId])];
}

@end

/* The first flow whose condition holds, in document order, else the
 * default. */
@implementation WFExclusiveGatewayBehaviour

- (void)departNow:(WFExecutionEntity *)execution
{
	WFSequenceFlow *fallback = nil;
	NSArray *flows = [self flowsHoldingFor:execution first:YES fallback:&fallback];
	if (flows == nil) {
		return;
	}
	WFSequenceFlow *flow = [flows firstObject] ?: fallback;
	if (flow == nil) {
		[self noPath];
		return;
	}
	[_command take:@[ flow ] scope:_scope execution:execution];
}

@end

/* Every flow, conditions ignored, once a path has come by each incoming
 * one. */
@implementation WFParallelGatewayBehaviour

- (void)arrive:(WFExecutionEntity *)execution
{
	NSUInteger incoming = [[_scope incomingFlowsTo:_gateway.elementId] count];
	if (incoming <= 1) {
		[self depart:execution];
		return;
	}
	WFExecutionEntity *level = [self waitAtJoin:execution];
	NSArray *waiting = [self waitingAt:level];
	if ([waiting count] < incoming) {
		return;
	}
	NSMutableArray *others = [NSMutableArray array];
	for (WFExecutionEntity *other in waiting) {
		if (other != execution && [others count] + 1 < incoming) {
			[others addObject:other];
		}
	}
	[self join:others into:execution level:level];
}

- (void)departNow:(WFExecutionEntity *)execution
{
	[_command take:[_scope outgoingFlowsFrom:_gateway.elementId] scope:_scope execution:execution];
}

@end

/* Every flow whose condition holds, else the default; as a join, it waits
 * until no other path can still reach it. */
@implementation WFInclusiveGatewayBehaviour

- (void)arrive:(WFExecutionEntity *)execution
{
	if ([[_scope incomingFlowsTo:_gateway.elementId] count] <= 1) {
		[self depart:execution];
		return;
	}
	[self tryJoinAt:[self waitAtJoin:execution]];
}

- (void)tryJoinAt:(WFExecutionEntity *)level
{
	NSArray *waiting = [self waitingAt:level];
	if ([waiting count] == 0) {
		return;
	}
	for (WFExecutionEntity *path in [_command pathsAt:level]) {
		if (![waiting containsObject:path] && [_scope wf_canReach:_gateway.elementId from:path.activityId]) {
			return;
		}
	}
	WFExecutionEntity *survivor = [waiting objectAtIndex:0];
	NSMutableArray *others = [waiting mutableCopy];
	[others removeObject:survivor];
	[self join:others into:survivor level:level];
}

- (void)departNow:(WFExecutionEntity *)execution
{
	WFSequenceFlow *fallback = nil;
	NSMutableArray *flows = [[self flowsHoldingFor:execution first:NO fallback:&fallback] mutableCopy];
	if (flows == nil) {
		return;
	}
	if ([flows count] == 0 && fallback != nil) {
		[flows addObject:fallback];
	}
	if ([flows count] == 0) {
		[self noPath];
		return;
	}
	[_command take:flows scope:_scope execution:execution];
}

@end

/*
 * BPMN 2.0.2's two phases: it activates when its activationCondition
 * holds over the tokens that have arrived, then waits for the remaining
 * flows' tokens and resets once nothing else in the scope can bring them.
 * The paths it took tokens from stay, inactive and joined, as its record
 * of the flows that gave one.
 */
@implementation WFComplexGatewayBehaviour

- (void)arrive:(WFExecutionEntity *)execution
{
	[self tryJoinAt:[self waitAtJoin:execution]];
}

/* It chooses its flows as it activates or resets. */
- (void)departNow:(WFExecutionEntity *)execution
{
	(void)execution;
}

/* A path arrived, or one fewer may now come: it activates, while waiting
 * for start, or resets. */
- (void)tryJoinAt:(WFExecutionEntity *)level
{
	NSMutableArray *tokens = [NSMutableArray array];
	NSMutableArray *record = [NSMutableArray array];
	for (WFExecutionEntity *path in [self waitingAt:level]) {
		[path.hasJoined ? record : tokens addObject:path];
	}
	if ([record count] == 0) {
		[self activate:level tokens:tokens];
	} else {
		[self reset:level tokens:tokens record:record];
	}
}

/* The flows it sends tokens on: every one whose condition holds, seeing
 * waitingForStart; a flow without one only as it activates; else the
 * default. nil, the command failed, when it activates and none is taken. */
- (NSArray<WFSequenceFlow *> *)choose:(WFExecutionEntity *)execution starting:(BOOL)starting
{
	NSMutableDictionary *variables = [[_command visibleVariables:execution] mutableCopy];
	[variables setObject:starting ? @YES : @NO forKey:@"waitingForStart"];
	NSMutableArray *taken = [NSMutableArray array];
	WFSequenceFlow *fallback = nil;
	for (WFSequenceFlow *flow in [_scope wf_ordered:[_scope outgoingFlowsFrom:_gateway.elementId]]) {
		if (flow.isDefaultFlow || [flow.elementId isEqualToString:_gateway.defaultFlowId]) {
			fallback = flow;
			continue;
		}
		BOOL holds = starting;
		if (flow.condition != nil) {
			NSError *error = nil;
			holds = [flow.condition evaluateWithVariables:variables error:&error];
			if (error != nil) {
				[_command fail:error];
				return nil;
			}
		}
		if (holds) {
			[taken addObject:flow];
		}
	}
	if ([taken count] == 0 && fallback != nil) {
		[taken addObject:fallback];
	}
	if ([taken count] == 0 && starting) {
		[self noPath];
		return nil;
	}
	return taken;
}

- (void)activate:(WFExecutionEntity *)level tokens:(NSArray<WFExecutionEntity *> *)tokens
{
	if ([tokens count] == 0) {
		return;
	}
	/* One token from each flow that has one, the first to arrive. */
	NSMutableDictionary *counts = [NSMutableDictionary dictionary];
	for (WFSequenceFlow *flow in [_scope incomingFlowsTo:_gateway.elementId]) {
		[counts setObject:@0 forKey:flow.elementId];
	}
	NSMutableDictionary *firsts = [NSMutableDictionary dictionary];
	for (WFExecutionEntity *token in tokens) {
		NSString *flowId = token.transitionId ?: @"";
		[counts setObject:@([[counts objectForKey:flowId] integerValue] + 1) forKey:flowId];
		if ([firsts objectForKey:flowId] == nil) {
			[firsts setObject:token forKey:flowId];
		}
	}
	if (_gateway.activationCondition != nil) {
		NSMutableDictionary *variables = [[_command visibleVariables:level] mutableCopy];
		[variables setObject:@([tokens count]) forKey:@"activationCount"];
		[variables setObject:counts forKey:@"activationCounts"];
		NSError *error = nil;
		BOOL holds = [_gateway.activationCondition evaluateWithVariables:variables error:&error];
		if (error != nil) {
			[_command fail:WFGatewayError(WFErrorInvalidState, [NSString stringWithFormat:@"%@: %@",
				_gateway.elementId, [error localizedDescription]])];
			return;
		}
		if (!holds) {
			return;
		}
	}
	NSArray *taken = [[firsts allValues] sortedArrayUsingComparator:^NSComparisonResult(WFExecutionEntity *a,
	                                                                                    WFExecutionEntity *b) {
		return [a.transitionId ?: @"" compare:b.transitionId ?: @""];
	}];
	WFExecutionEntity *leaving = [taken firstObject];
	NSArray *flows = [self choose:leaving starting:YES];
	if (flows == nil) {
		return;
	}
	if (!leaving.isConcurrent) {
		/* The scope's one path: it steps back for two, the one that leaves
		 * and the gateway's record of the flow it came by. */
		WFExecutionEntity *path = [_command newChildOf:level concurrent:YES];
		path.activityId = level.activityId;
		path.activityInstanceId = level.activityInstanceId;
		path.transitionId = level.transitionId;
		level.isActive = NO;
		level.activityId = nil;
		level.activityInstanceId = nil;
		level.transitionId = nil;
		leaving = path;
	}
	/* The gateway remembers the flows it took tokens from. */
	WFExecutionEntity *kept = [_command newChildOf:level concurrent:YES];
	kept.activityId = _gateway.elementId;
	kept.transitionId = leaving.transitionId;
	kept.isActive = NO;
	kept.hasJoined = YES;
	for (WFExecutionEntity *token in taken) {
		if (token != [taken firstObject]) {
			[_command.history activityEnded:token.activityInstanceId canceled:NO];
			token.activityInstanceId = nil;
			token.hasJoined = YES;
		}
	}
	leaving.isActive = YES;
	leaving.transitionId = nil;
	[self leave:leaving by:flows];
	/* Every flow may have given its token: then it resets at once. */
	[self lookAgainAt:level];
}

- (void)reset:(WFExecutionEntity *)level
       tokens:(NSArray<WFExecutionEntity *> *)tokens
       record:(NSArray<WFExecutionEntity *> *)record
{
	NSMutableSet *given = [NSMutableSet set];
	for (WFExecutionEntity *kept in record) {
		[given addObject:kept.transitionId ?: @""];
	}
	NSMutableSet *arrived = [NSMutableSet set];
	for (WFExecutionEntity *token in tokens) {
		[arrived addObject:token.transitionId ?: @""];
	}
	NSMutableSet *pending = [NSMutableSet set];
	for (WFSequenceFlow *flow in [_scope incomingFlowsTo:_gateway.elementId]) {
		if (![given containsObject:flow.elementId] && ![arrived containsObject:flow.elementId]) {
			[pending addObject:flow.elementId];
		}
	}
	if ([pending count] > 0) {
		/* It waits for a path that can still bring a token on a pending
		 * flow, unless that path could as well arrive by another. */
		NSMutableSet *done = [given mutableCopy];
		[done unionSet:arrived];
		for (WFExecutionEntity *path in [_command pathsAt:level]) {
			if ([tokens containsObject:path] || [record containsObject:path]) {
				continue;
			}
			NSSet *reach = [_scope wf_flowsInto:_gateway.elementId from:path.activityId];
			if ([reach intersectsSet:pending] && ![reach intersectsSet:done]) {
				return;
			}
		}
	}
	/* It resets: one token from each flow that had given none. */
	NSMutableSet *consumed = [NSMutableSet set];
	for (WFExecutionEntity *token in tokens) {
		NSString *flowId = token.transitionId ?: @"";
		if (![given containsObject:flowId] && ![consumed containsObject:flowId]) {
			[consumed addObject:flowId];
			[_command.history activityEnded:token.activityInstanceId canceled:NO];
			[_command remove:token];
		}
	}
	WFExecutionEntity *leaving = [record firstObject];
	for (WFExecutionEntity *kept in record) {
		if (kept != leaving) {
			[_command remove:kept];
		}
	}
	leaving.hasJoined = NO;
	leaving.transitionId = nil;
	leaving.isActive = YES;
	NSArray *flows = [self choose:leaving starting:NO];
	if (flows == nil) {
		return;
	}
	if ([flows count] == 0) {
		/* Nothing to send: the record goes, as a path that ends. */
		[_command endPath:leaving];
	} else {
		leaving.activityInstanceId = [WFCommandContext newId];
		[_command.history activityStarted:_gateway execution:leaving];
		[self leave:leaving by:flows];
	}
	/* Tokens on flows that had given one wait for its next activation. */
	[self lookAgainAt:level];
}

- (void)leave:(WFExecutionEntity *)execution by:(NSArray<WFSequenceFlow *> *)flows
{
	if (![_command fire:_gateway.executionListeners event:WFListenerEventEnd on:execution
	           activity:_gateway.elementId canceled:NO]) {
		return;
	}
	[_command take:flows scope:_scope execution:execution];
}

- (void)lookAgainAt:(WFExecutionEntity *)level
{
	[_command schedule:^{
		if (!WFGone(level)) {
			[self tryJoinAt:level];
		}
	}];
}

@end

/* It waits on every event, or receive task, after it: the first to come
 * takes the path. */
@implementation WFEventBasedGatewayBehaviour

- (void)arrive:(WFExecutionEntity *)execution
{
	for (WFSequenceFlow *flow in [_scope outgoingFlowsFrom:_gateway.elementId]) {
		WFFlowNode *target = [_scope nodeWithId:flow.targetId];
		WFEvent *event = [target isKindOfClass:[WFEvent class]] ? (WFEvent *)target : nil;
		if (event.kind == WFEventKindIntermediateCatch
		    && (event.trigger == WFEventTriggerMessage || event.trigger == WFEventTriggerTimer
		        || event.trigger == WFEventTriggerSignal || event.trigger == WFEventTriggerConditional
		        || (event.trigger == WFEventTriggerMultiple && !event.isParallelMultiple))) {
			/* A multiple event's first part wins, as any event does. */
			[_command arm:event on:execution];
		} else if ([_scope wf_isPlainReceiveTask:target]) {
			[_command subscribe:execution message:[(WFTask *)target messageName] activity:target.elementId];
		} else {
			[_command fail:WFGatewayError(WFErrorInvalidDefinition, [NSString stringWithFormat:
				@"event-based gateway %@ may only be followed by message, timer, signal or conditional "
				@"catch events, and receive tasks without boundary events, loops or parameters",
				_gateway.elementId])];
			return;
		}
	}
}

/* Its path leaves by the event that came. */
- (void)departNow:(WFExecutionEntity *)execution
{
	(void)execution;
}

@end
