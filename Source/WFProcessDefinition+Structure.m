#import "WFProcessDefinition+Structure.h"

@implementation WFProcessDefinition (WFStructure)

- (BOOL)wf_isScopeActivity:(WFFlowNode *)node
{
	if ([node isKindOfClass:[WFSubProcess class]]) {
		return YES;
	}
	if (![node isKindOfClass:[WFTask class]] && ![node isKindOfClass:[WFCallActivity class]]) {
		return NO;
	}
	/* Boundary events wait on the activity's own scope, and its mapped
	 * inputs are variables of it. */
	return [[self boundaryEventsAttachedTo:node.elementId] count] > 0
		|| [node.inputParameters count] > 0 || [node.outputParameters count] > 0;
}

- (WFSubProcess *)wf_containerOf:(WFProcessDefinition *)scope
{
	for (WFFlowNode *node in [self.nodes allValues]) {
		if (![node isKindOfClass:[WFSubProcess class]]) {
			continue;
		}
		WFProcessDefinition *inner = [(WFSubProcess *)node innerDefinition];
		if (inner == scope) {
			return (WFSubProcess *)node;
		}
		WFSubProcess *nested = [inner wf_containerOf:scope];
		if (nested != nil) {
			return nested;
		}
	}
	return nil;
}

- (NSString *)wf_containerIdOf:(NSString *)nodeId
{
	WFProcessDefinition *scope = [self scopeOfFlowNode:nodeId];
	return scope == self ? nil : [[self wf_containerOf:scope] elementId];
}

- (WFSubProcess *)wf_eventSubProcessStartedBy:(NSString *)startId
{
	for (WFSubProcess *handler in [self wf_eventSubProcesses]) {
		if ([[handler.innerDefinition startEvent].elementId isEqualToString:startId]) {
			return handler;
		}
	}
	return nil;
}

- (WFSubProcess *)wf_compensationEventSubProcess
{
	for (WFSubProcess *handler in [self wf_eventSubProcesses]) {
		if ([handler.innerDefinition startEvent].trigger == WFEventTriggerCompensation) {
			return handler;
		}
	}
	return nil;
}

- (NSArray<WFSubProcess *> *)wf_eventSubProcesses
{
	NSMutableArray *found = [NSMutableArray array];
	for (WFFlowNode *node in [self.nodes allValues]) {
		if ([node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTriggeredByEvent]) {
			[found addObject:node];
		}
	}
	return [found sortedArrayUsingComparator:^NSComparisonResult(WFFlowNode *a, WFFlowNode *b) {
		return [a.elementId compare:b.elementId];
	}];
}

- (WFSequenceFlow *)wf_flowWithId:(NSString *)flowId
{
	WFSequenceFlow *flow = [self flowWithId:flowId];
	for (WFFlowNode *node in [self.nodes allValues]) {
		if (flow == nil && [node isKindOfClass:[WFSubProcess class]]) {
			flow = [[(WFSubProcess *)node innerDefinition] wf_flowWithId:flowId];
		}
	}
	return flow;
}

- (NSArray<WFSequenceFlow *> *)wf_ordered:(NSArray<WFSequenceFlow *> *)flows
{
	NSArray *order = self.flowOrder;
	return [flows sortedArrayUsingComparator:^NSComparisonResult(WFSequenceFlow *a, WFSequenceFlow *b) {
		NSUInteger ia = [order indexOfObject:a.elementId];
		NSUInteger ib = [order indexOfObject:b.elementId];
		return ia < ib ? NSOrderedAscending : ia > ib ? NSOrderedDescending : NSOrderedSame;
	}];
}

/* The flows out of the node and of its boundary events. */
- (NSArray<WFSequenceFlow *> *)wf_flowsLeaving:(NSString *)nodeId
{
	NSMutableArray *flows = [[self outgoingFlowsFrom:nodeId] mutableCopy];
	for (WFEvent *boundary in [self boundaryEventsAttachedTo:nodeId]) {
		[flows addObjectsFromArray:[self outgoingFlowsFrom:boundary.elementId]];
	}
	return flows;
}

- (BOOL)wf_canReach:(NSString *)target from:(NSString *)from
{
	if (from == nil) {
		return NO;
	}
	NSMutableSet *seen = [NSMutableSet setWithObject:from];
	NSMutableArray *queue = [NSMutableArray arrayWithObject:from];
	while ([queue count] > 0) {
		NSString *current = [queue objectAtIndex:0];
		[queue removeObjectAtIndex:0];
		for (WFSequenceFlow *flow in [self wf_flowsLeaving:current]) {
			if ([flow.targetId isEqualToString:target]) {
				return YES;
			}
			if (![seen containsObject:flow.targetId]) {
				[seen addObject:flow.targetId];
				[queue addObject:flow.targetId];
			}
		}
	}
	return NO;
}

- (NSSet<NSString *> *)wf_flowsInto:(NSString *)target from:(NSString *)from
{
	NSMutableSet *found = [NSMutableSet set];
	if (from == nil || [from isEqualToString:target]) {
		return found;
	}
	NSMutableSet *seen = [NSMutableSet setWithObject:from];
	NSMutableArray *queue = [NSMutableArray arrayWithObject:from];
	while ([queue count] > 0) {
		NSString *current = [queue objectAtIndex:0];
		[queue removeObjectAtIndex:0];
		for (WFSequenceFlow *flow in [self wf_flowsLeaving:current]) {
			if ([flow.targetId isEqualToString:target]) {
				[found addObject:flow.elementId];
			} else if (![seen containsObject:flow.targetId]) {
				[seen addObject:flow.targetId];
				[queue addObject:flow.targetId];
			}
		}
	}
	return found;
}

- (BOOL)wf_hasReachingJoin
{
	for (WFFlowNode *node in [self.nodes allValues]) {
		if ([node isKindOfClass:[WFGateway class]]
		    && (([(WFGateway *)node kind] == WFGatewayKindInclusive
		         && [[self incomingFlowsTo:node.elementId] count] > 1)
		        || [(WFGateway *)node kind] == WFGatewayKindComplex)) {
			return YES;
		}
		if ([node isKindOfClass:[WFSubProcess class]] && [[(WFSubProcess *)node innerDefinition] wf_hasReachingJoin]) {
			return YES;
		}
	}
	return NO;
}

- (BOOL)wf_isPlainReceiveTask:(WFFlowNode *)node
{
	return [node isKindOfClass:[WFTask class]] && [(WFTask *)node kind] == WFTaskKindReceive
		&& ![self wf_isScopeActivity:node] && node.multiInstance == nil && !node.isAsyncBefore;
}

- (BOOL)wf_hasConditionalEvents
{
	for (WFFlowNode *node in [self.nodes allValues]) {
		if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node wf_part:WFEventTriggerConditional] != nil) {
			return YES;
		}
		if ([node isKindOfClass:[WFSubProcess class]]
		    && [[(WFSubProcess *)node innerDefinition] wf_hasConditionalEvents]) {
			return YES;
		}
	}
	return NO;
}

- (WFEvent *)wf_linkCatchNamed:(NSString *)linkName
{
	WFEvent *target = nil;
	for (WFFlowNode *node in [self.nodes allValues]) {
		if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node trigger] == WFEventTriggerLink
		    && [(WFEvent *)node kind] == WFEventKindIntermediateCatch
		    && [[(WFEvent *)node linkName] isEqualToString:linkName]) {
			target = (WFEvent *)node;
		}
	}
	return target;
}

- (NSArray<WFEvent *> *)wf_freeCatches
{
	NSMutableArray *found = [NSMutableArray array];
	for (WFFlowNode *node in [self.nodes allValues]) {
		if ([node wf_isFreeCatch]) {
			[found addObject:node];
		}
	}
	return found;
}

/* Whether a catching event's reference takes the code: the code itself,
 * or none (a catch-all). */
static BOOL
WFCatchesAll(NSString *ref)
{
	return ref == nil || [ref length] == 0 || [ref isEqualToString:@"*"];
}

- (WFEvent *)wf_boundaryOn:(WFFlowNode *)node catching:(WFEventTrigger)trigger code:(NSString *)code
{
	WFEvent *catchAll = nil;
	for (WFEvent *boundary in [self boundaryEventsAttachedTo:node.elementId]) {
		if (boundary.trigger != trigger) {
			continue;
		}
		if (WFCatchesAll(boundary.errorRef)) {
			catchAll = catchAll ?: boundary;
		} else if ([boundary.errorRef isEqualToString:code]) {
			return boundary;
		}
	}
	return catchAll;
}

- (WFSubProcess *)wf_eventSubProcessCatching:(WFEventTrigger)trigger code:(NSString *)code
{
	WFSubProcess *catchAll = nil;
	for (WFSubProcess *handler in [self wf_eventSubProcesses]) {
		WFEvent *start = [handler.innerDefinition startEvent];
		if (start.trigger != trigger) {
			continue;
		}
		if (WFCatchesAll(start.errorRef)) {
			catchAll = catchAll ?: handler;
		} else if ([start.errorRef isEqualToString:code]) {
			return handler;
		}
	}
	return catchAll;
}

- (BOOL)wf_isEventSubProcess:(NSString *)activityId
{
	WFFlowNode *node = activityId != nil ? [self nodeWithId:activityId] : nil;
	return [node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTriggeredByEvent];
}

- (NSArray<WFFlowNode *> *)wf_allFlowNodes
{
	NSMutableArray *nodes = [NSMutableArray array];
	for (WFFlowNode *node in [self.nodes allValues]) {
		[nodes addObject:node];
		if ([node isKindOfClass:[WFSubProcess class]]) {
			[nodes addObjectsFromArray:[[(WFSubProcess *)node innerDefinition] wf_allFlowNodes]];
		}
	}
	return nodes;
}

@end

@implementation WFFlowNode (WFStructure)

- (BOOL)wf_timerRepeats
{
	if (![self isKindOfClass:[WFEvent class]]) {
		return NO;
	}
	WFEvent *event = (WFEvent *)self;
	return [event wf_isFreeCatch] || (!event.isInterrupting && !event.isParallelMultiple
		&& (event.kind == WFEventKindBoundary || event.kind == WFEventKindStart));
}

- (BOOL)wf_isFreeCatch
{
	return [self isKindOfClass:[WFEvent class]] && [(WFEvent *)self kind] == WFEventKindIntermediateCatch
		&& [(WFEvent *)self trigger] != WFEventTriggerLink && [self.incomingFlowIds count] == 0;
}

- (BOOL)wf_isSameKindAs:(WFFlowNode *)other
{
	if ([self class] != [other class] || (self.multiInstance == nil) != (other.multiInstance == nil)) {
		return NO;
	}
	if ([self isKindOfClass:[WFTask class]]) {
		return [(WFTask *)self kind] == [(WFTask *)other kind];
	}
	if ([self isKindOfClass:[WFEvent class]]) {
		return [(WFEvent *)self kind] == [(WFEvent *)other kind]
			&& [(WFEvent *)self trigger] == [(WFEvent *)other trigger];
	}
	if ([self isKindOfClass:[WFGateway class]]) {
		return [(WFGateway *)self kind] == [(WFGateway *)other kind];
	}
	if ([self isKindOfClass:[WFSubProcess class]]) {
		return [(WFSubProcess *)self isTriggeredByEvent] == [(WFSubProcess *)other isTriggeredByEvent]
			&& [(WFSubProcess *)self isTransaction] == [(WFSubProcess *)other isTransaction];
	}
	return YES;
}

- (WFSubProcess *)wf_compensationEventSubProcess
{
	if (![self isKindOfClass:[WFSubProcess class]] || [(WFSubProcess *)self isTriggeredByEvent]) {
		return nil;
	}
	return [[(WFSubProcess *)self innerDefinition] wf_compensationEventSubProcess];
}

- (NSArray<NSString *> *)wf_messages:(BOOL)sent
{
	if ([self isKindOfClass:[WFTask class]]) {
		WFTask *task = (WFTask *)self;
		NSString *name = task.messageName;
		return name != nil && (task.kind == WFTaskKindSend) == sent ? @[ name ] : @[];
	}
	if (![self isKindOfClass:[WFEvent class]]) {
		return @[];
	}
	WFEvent *event = (WFEvent *)self;
	BOOL throwing = event.kind == WFEventKindEnd || event.kind == WFEventKindIntermediateThrow;
	if (throwing != sent) {
		return @[];
	}
	NSMutableArray *names = [NSMutableArray array];
	for (WFEvent *part in event.trigger == WFEventTriggerMultiple ? event.parts : @[ event ]) {
		if (part.trigger == WFEventTriggerMessage && part.messageName != nil) {
			[names addObject:part.messageName];
		}
	}
	return names;
}

- (NSArray<NSString *> *)wf_messagesSent
{
	return [self wf_messages:YES];
}

- (NSArray<NSString *> *)wf_messagesReceived
{
	return [self wf_messages:NO];
}

@end

@implementation WFEvent (WFStructure)

- (WFEvent *)wf_part:(WFEventTrigger)trigger
{
	if (self.trigger == trigger) {
		return self;
	}
	for (WFEvent *part in self.parts) {
		if (part.trigger == trigger) {
			return part;
		}
	}
	return nil;
}

- (WFEventTrigger)wf_actingTrigger
{
	if (self.trigger != WFEventTriggerMultiple) {
		return self.trigger;
	}
	for (WFEvent *part in self.parts) {
		switch (part.trigger) {
		case WFEventTriggerEscalation:
		case WFEventTriggerCompensation:
		case WFEventTriggerError:
		case WFEventTriggerTerminate:
		case WFEventTriggerCancel:
			return part.trigger;
		default:
			break;
		}
	}
	return WFEventTriggerMultiple;
}

@end
