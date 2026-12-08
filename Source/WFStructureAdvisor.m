#import "WFStructureAdvisor.h"
#import "WFProcessDefinition.h"
#import "WFFlowElements.h"
#import "WFTypes.h"

static NSString *const WFEntry = @"\x01entry";
static NSString *const WFExit = @"\x01exit";

/*
 * One scope's flow as a graph: its nodes, but for those that stand apart;
 * its sequence flows, an activity's edges to its boundary events, and a
 * link throw event's to the catch events of its name; with an entry before
 * the start events and an exit after the end events.
 */
@interface WFScopeAdvice : NSObject
@property (nonatomic, strong) WFProcessDefinition *scope;
@property (nonatomic, copy) NSString *scopeId;
@property (nonatomic, strong) NSMutableArray<NSError *> *advice;
@property (nonatomic, strong) NSMutableArray<NSString *> *nodeIds;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *successors;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *predecessors;
/* An activity's edges to its non-interrupting boundary events: a thread of
 * its own beside the flow, on its paths but outside its blocks. */
@property (nonatomic, strong) NSMutableSet<NSString *> *sideEdges;
/* Whether the walks leave the side edges out. */
@property (nonatomic) BOOL withoutSides;
@end

@implementation WFScopeAdvice

- (void)say:(NSString *)elementId format:(NSString *)format, ...
{
	va_list arguments;
	va_start(arguments, format);
	NSString *text = [[NSString alloc] initWithFormat:format arguments:arguments];
	va_end(arguments);
	[self.advice addObject:[NSError errorWithDomain:WFErrorDomain code:WFErrorInvalidDefinition userInfo:@{
		NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%@: %@", elementId, text],
		WFErrorElementIdKey: elementId }]];
}

/* What stands apart from the flow: an event subprocess, a compensation
 * handler, and a compensation boundary event, joined to its handler by an
 * association. */
- (BOOL)standsApart:(WFFlowNode *)node
{
	if ([node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTriggeredByEvent]) {
		return YES;
	}
	if (node.forCompensation) {
		return YES;
	}
	return [node isKindOfClass:[WFEvent class]] && [(WFEvent *)node kind] == WFEventKindBoundary
		&& [(WFEvent *)node trigger] == WFEventTriggerCompensation;
}

- (WFEventKind)kindOf:(WFFlowNode *)node fallback:(WFEventKind)fallback
{
	return [node isKindOfClass:[WFEvent class]] ? [(WFEvent *)node kind] : fallback;
}

- (BOOL)node:(WFFlowNode *)node is:(WFEventKind)kind
{
	return [node isKindOfClass:[WFEvent class]] && [(WFEvent *)node kind] == kind;
}

- (BOOL)isLink:(WFFlowNode *)node
{
	return [node isKindOfClass:[WFEvent class]] && [(WFEvent *)node trigger] == WFEventTriggerLink;
}

- (NSUInteger)inCount:(WFFlowNode *)node
{
	return [[self.scope incomingFlowsTo:node.elementId] count];
}

- (NSUInteger)outCount:(WFFlowNode *)node
{
	return [[self.scope outgoingFlowsFrom:node.elementId] count];
}

/* What follows the node, and what goes before it, as the walk sees them. */
- (NSArray<NSString *> *)after:(NSString *)nodeId
{
	NSArray *all = [self.successors objectForKey:nodeId];
	if (!self.withoutSides) {
		return all;
	}
	NSMutableArray *kept = [NSMutableArray array];
	for (NSString *next in all) {
		if (![self.sideEdges containsObject:[NSString stringWithFormat:@"%@>%@", nodeId, next]]) {
			[kept addObject:next];
		}
	}
	return kept;
}

- (NSArray<NSString *> *)before:(NSString *)nodeId
{
	NSArray *all = [self.predecessors objectForKey:nodeId];
	if (!self.withoutSides) {
		return all;
	}
	NSMutableArray *kept = [NSMutableArray array];
	for (NSString *previous in all) {
		if (![self.sideEdges containsObject:[NSString stringWithFormat:@"%@>%@", previous, nodeId]]) {
			[kept addObject:previous];
		}
	}
	return kept;
}

- (void)edgeFrom:(NSString *)from to:(NSString *)to
{
	if ([[self.successors objectForKey:from] containsObject:to]) {
		return;
	}
	[[self.successors objectForKey:from] addObject:to];
	[[self.predecessors objectForKey:to] addObject:from];
}

- (NSArray<WFFlowNode *> *)nodes
{
	NSMutableArray *nodes = [NSMutableArray array];
	for (NSString *nodeId in [[self.scope.nodes allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		WFFlowNode *node = [self.scope.nodes objectForKey:nodeId];
		if (![self standsApart:node]) {
			[nodes addObject:node];
		}
	}
	return nodes;
}

- (void)buildGraph
{
	self.nodeIds = [NSMutableArray arrayWithObjects:WFEntry, WFExit, nil];
	self.successors = [NSMutableDictionary dictionary];
	self.predecessors = [NSMutableDictionary dictionary];
	self.sideEdges = [NSMutableSet set];
	NSArray<WFFlowNode *> *nodes = [self nodes];
	for (WFFlowNode *node in nodes) {
		[self.nodeIds addObject:node.elementId];
	}
	for (NSString *nodeId in self.nodeIds) {
		[self.successors setObject:[NSMutableArray array] forKey:nodeId];
		[self.predecessors setObject:[NSMutableArray array] forKey:nodeId];
	}
	BOOL hasEnd = NO;
	for (WFFlowNode *node in nodes) {
		hasEnd = hasEnd || [self node:node is:WFEventKindEnd];
	}
	for (WFFlowNode *node in nodes) {
		for (WFSequenceFlow *flow in [self.scope outgoingFlowsFrom:node.elementId]) {
			if ([self.successors objectForKey:flow.targetId] != nil) {
				[self edgeFrom:node.elementId to:flow.targetId];
			}
		}
		if ([self node:node is:WFEventKindBoundary]) {
			NSString *host = [(WFEvent *)node attachedToId];
			if ([self.successors objectForKey:host] != nil) {
				[self edgeFrom:host to:node.elementId];
				if (![(WFEvent *)node isInterrupting]) {
					[self.sideEdges addObject:[NSString stringWithFormat:@"%@>%@", host, node.elementId]];
				}
			}
		}
		if ([self isLink:node] && [self node:node is:WFEventKindIntermediateThrow]) {
			for (WFFlowNode *other in nodes) {
				if ([self isLink:other] && [self node:other is:WFEventKindIntermediateCatch]
				    && [[(WFEvent *)other linkName] isEqualToString:[(WFEvent *)node linkName]]) {
					[self edgeFrom:node.elementId to:other.elementId];
				}
			}
		}
		BOOL startsHere = [self node:node is:WFEventKindStart]
			|| ([node isKindOfClass:[WFTask class]] && [(WFTask *)node isInstantiate] && [self inCount:node] == 0);
		if (startsHere) {
			[self edgeFrom:WFEntry to:node.elementId];
		}
		/* The exit follows the end events; in a scope with none, whatever
		 * ends a path there. */
		if ([self node:node is:WFEventKindEnd] || (!hasEnd && [self outCount:node] == 0
		                                          && ![self node:node is:WFEventKindBoundary])) {
			[self edgeFrom:node.elementId to:WFExit];
		}
	}
}

/* What the walk reaches from the node, forwards or backwards. */
- (NSSet<NSString *> *)reachedFrom:(NSString *)nodeId forwards:(BOOL)forwards
{
	NSMutableSet *reached = [NSMutableSet setWithObject:nodeId];
	NSMutableArray *queue = [NSMutableArray arrayWithObject:nodeId];
	while ([queue count] > 0) {
		NSString *at = [queue lastObject];
		[queue removeLastObject];
		for (NSString *next in forwards ? [self after:at] : [self before:at]) {
			if (![reached containsObject:next]) {
				[reached addObject:next];
				[queue addObject:next];
			}
		}
	}
	return reached;
}

/* Each node's dominators among those reached: from the root, forwards for
 * dominators, backwards from the exit for postdominators. */
- (NSDictionary<NSString *, NSSet<NSString *> *> *)dominatorsFrom:(NSString *)root
                                                         forwards:(BOOL)forwards
                                                            among:(NSSet<NSString *> *)among
{
	NSMutableDictionary *dominators = [NSMutableDictionary dictionary];
	for (NSString *nodeId in among) {
		[dominators setObject:[nodeId isEqualToString:root] ? [NSSet setWithObject:root] : among forKey:nodeId];
	}
	BOOL changed = YES;
	while (changed) {
		changed = NO;
		for (NSString *nodeId in self.nodeIds) {
			if (![among containsObject:nodeId] || [nodeId isEqualToString:root]) {
				continue;
			}
			NSMutableSet *meet = nil;
			for (NSString *before in forwards ? [self before:nodeId] : [self after:nodeId]) {
				if (![among containsObject:before]) {
					continue;
				}
				if (meet == nil) {
					meet = [[dominators objectForKey:before] mutableCopy];
				} else {
					[meet intersectSet:[dominators objectForKey:before]];
				}
			}
			meet = meet ?: [NSMutableSet set];
			[meet addObject:nodeId];
			if (![meet isEqualToSet:[dominators objectForKey:nodeId]]) {
				[dominators setObject:meet forKey:nodeId];
				changed = YES;
			}
		}
	}
	return dominators;
}

/* The nearest of a node's strict dominators: the one dominated by all the
 * others. */
- (NSString *)immediateOf:(NSString *)nodeId in:(NSDictionary<NSString *, NSSet<NSString *> *> *)dominators
{
	NSString *nearest = nil;
	for (NSString *candidate in [dominators objectForKey:nodeId]) {
		if ([candidate isEqualToString:nodeId]) {
			continue;
		}
		if (nearest == nil || [[dominators objectForKey:candidate] count] > [[dominators objectForKey:nearest] count]) {
			nearest = candidate;
		}
	}
	return nearest;
}

static NSString *
WFKindName(WFGatewayKind kind)
{
	switch (kind) {
	case WFGatewayKindExclusive:
	case WFGatewayKindEventBased:
		return @"exclusive";
	case WFGatewayKindParallel:
		return @"parallel";
	case WFGatewayKindInclusive:
		return @"inclusive";
	case WFGatewayKindComplex:
		return @"complex";
	}
	return @"";
}

/* An event-based gateway decides, as an exclusive one does: an exclusive
 * merge closes it. */
static WFGatewayKind
WFBlockKind(WFGatewayKind kind)
{
	return kind == WFGatewayKindEventBased ? WFGatewayKindExclusive : kind;
}

- (WFGateway *)gateway:(NSString *)nodeId
{
	WFFlowNode *node = [self.scope.nodes objectForKey:nodeId];
	return [node isKindOfClass:[WFGateway class]] ? (WFGateway *)node : nil;
}

- (NSString *)list:(NSArray<NSString *> *)ids
{
	return [[ids sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "];
}

- (void)adviseOnCounts
{
	NSMutableArray *starts = [NSMutableArray array], *ends = [NSMutableArray array];
	/* An end event only a non-interrupting boundary event's thread reaches
	 * ends that thread, not the flow: it is not counted. */
	self.withoutSides = YES;
	NSSet *onTheFlow = [self reachedFrom:WFEntry forwards:YES];
	self.withoutSides = NO;
	NSSet *reached = [self reachedFrom:WFEntry forwards:YES];
	for (WFFlowNode *node in [self nodes]) {
		NSUInteger in = [self inCount:node], out = [self outCount:node];
		WFEventKind kind = [self kindOf:node fallback:(WFEventKind)-1];
		if (kind == WFEventKindStart) {
			[starts addObject:node.elementId];
		} else if (kind == WFEventKindEnd
		           && ([onTheFlow containsObject:node.elementId] || ![reached containsObject:node.elementId])) {
			[ends addObject:node.elementId];
		}
		if ([node isKindOfClass:[WFGateway class]]) {
			if (in > 1 && out > 1) {
				[self say:node.elementId format:@"merges %lu flows and splits into %lu; a gateway that merges and "
					@"another that splits make each one's part clear", (unsigned long)in, (unsigned long)out];
			} else if (in <= 1 && out <= 1 && in + out > 0) {
				[self say:node.elementId format:@"neither splits nor merges flows; it can go"];
			}
			continue;
		}
		if (kind == WFEventKindStart || kind == WFEventKindBoundary) {
			if (out > 1) {
				[self say:node.elementId format:@"leaves by %lu flows; one flow to a gateway that splits it shows "
					@"how they go on", (unsigned long)out];
			}
			continue;
		}
		if (kind == WFEventKindEnd) {
			if (in > 1) {
				[self say:node.elementId format:@"is reached by %lu flows; a gateway merging them before it shows "
					@"how they come together", (unsigned long)in];
			}
			continue;
		}
		/* Activities and intermediate events: one flow in, one out. A link
		 * event has only the one its side has. */
		if (in > 1) {
			[self say:node.elementId format:@"is reached by %lu flows; a gateway merging them before it shows "
				@"how they come together", (unsigned long)in];
		}
		if (out > 1) {
			[self say:node.elementId format:@"leaves by %lu flows; one flow to a gateway that splits it shows "
				@"how they go on", (unsigned long)out];
		}
	}
	if ([starts count] > 1) {
		[self say:self.scopeId format:@"has %lu start events (%@); with one, it begins in one place",
			(unsigned long)[starts count], [self list:starts]];
	}
	if ([ends count] > 1) {
		[self say:self.scopeId format:@"has %lu end events (%@); with one, after a merge, it ends in one place",
			(unsigned long)[ends count], [self list:ends]];
	}
}

/* The exclusive merges dominating the node that one of its branches comes
 * back to before the branches meet (at the node's nearest postdominator),
 * without passing through it again. */
- (NSArray<NSString *> *)loopMergesOf:(NSString *)nodeId dominators:(NSDictionary *)dominators
                              meeting:(NSString *)meeting
{
	NSMutableArray *merges = [NSMutableArray array];
	NSSet *before = [dominators objectForKey:nodeId];
	for (NSString *after in [self after:nodeId]) {
		if ([after isEqualToString:meeting ?: @""]) {
			continue;
		}
		NSMutableSet *seen = [NSMutableSet setWithObjects:nodeId, after, nil];
		if (meeting != nil) {
			[seen addObject:meeting];
		}
		NSMutableArray *queue = [NSMutableArray arrayWithObject:after];
		while ([queue count] > 0) {
			NSString *at = [queue lastObject];
			[queue removeLastObject];
			WFGateway *merge = [self gateway:at];
			if (merge != nil && WFBlockKind(merge.kind) == WFGatewayKindExclusive && [before containsObject:at]) {
				if (![merges containsObject:at]) {
					[merges addObject:at];
				}
				continue;
			}
			for (NSString *next in [self after:at]) {
				if (![seen containsObject:next]) {
					[seen addObject:next];
					[queue addObject:next];
				}
			}
		}
	}
	return merges;
}

- (void)adviseOnBlocks
{
	self.withoutSides = YES;
	NSSet *reached = [self reachedFrom:WFEntry forwards:YES];
	NSSet *reaching = [self reachedFrom:WFExit forwards:NO];
	NSMutableSet *both = [reached mutableCopy];
	[both intersectSet:reaching];
	NSDictionary *dominators = [self dominatorsFrom:WFEntry forwards:YES among:both];
	NSDictionary *postdominators = [self dominatorsFrom:WFExit forwards:NO among:both];
	NSMutableSet *closed = [NSMutableSet set];
	for (NSString *nodeId in self.nodeIds) {
		if (![both containsObject:nodeId]) {
			continue;
		}
		WFGateway *gateway = [self gateway:nodeId];
		NSArray *next = [self after:nodeId];
		/* A split: a gateway leaving by several flows, or an activity with
		 * interrupting boundary events, which decides as an exclusive one
		 * does. */
		BOOL hosts = NO;
		for (NSString *after in next) {
			WFFlowNode *boundary = [self.scope.nodes objectForKey:after];
			hosts = hosts || ([self node:boundary is:WFEventKindBoundary]
			                  && [(WFEvent *)boundary isInterrupting]
			                  && [[(WFEvent *)boundary attachedToId] isEqualToString:nodeId]);
		}
		if (!(gateway != nil && [self inCount:gateway] <= 1 && [next count] > 1) && !hosts) {
			continue;
		}
		WFGatewayKind kind = gateway != nil ? WFBlockKind(gateway.kind) : WFGatewayKindExclusive;
		/* A decision looping back, along one of its branches, to an
		 * exclusive merge before it that leads to it. */
		BOOL loops = NO;
		NSString *meeting = [self immediateOf:nodeId in:postdominators];
		for (NSString *back in kind == WFGatewayKindExclusive
		                       ? [self loopMergesOf:nodeId dominators:dominators meeting:meeting] : @[]) {
			loops = YES;
			[closed addObject:back];
		}
		if (loops) {
			continue;
		}
		WFGateway *merge = [self gateway:meeting];
		BOOL entered = [[dominators objectForKey:meeting] containsObject:nodeId];
		if (merge != nil && entered && [self inCount:merge] > 1 && WFBlockKind(merge.kind) == kind) {
			[closed addObject:meeting];
			continue;
		}
		if (gateway == nil) {
			[self say:nodeId format:@"the flow from its boundary events does not merge back into its own at an "
				@"exclusive gateway"];
		} else if (merge != nil && entered && [self inCount:merge] > 1) {
			[self say:nodeId format:@"is %@, and its branches meet at %@, which is %@; a block closes with a merge "
				@"of its split's kind", WFKindName(kind), meeting, WFKindName(merge.kind)];
		} else {
			[self say:nodeId format:@"opens no block: its branches do not meet again at one %@ gateway",
				WFKindName(kind)];
		}
	}
	for (NSString *nodeId in self.nodeIds) {
		WFGateway *gateway = [self gateway:nodeId];
		if (gateway == nil || ![both containsObject:nodeId] || [closed containsObject:nodeId]
		    || [self inCount:gateway] < 2 || [self outCount:gateway] > 1) {
			continue;
		}
		/* Merging what no split of its scope opened: an exclusive merge an
		 * exclusive split before it loops back to is a loop. */
		BOOL opened = NO;
		for (NSString *before in [self before:nodeId]) {
			opened = opened || ([[dominators objectForKey:before] containsObject:nodeId]
			                    && WFBlockKind(gateway.kind) == WFGatewayKindExclusive);
		}
		if (!opened) {
			[self say:nodeId format:@"merges flows that no %@ gateway split", WFKindName(gateway.kind)];
		}
	}
}

- (void)adviseOnPaths
{
	self.withoutSides = NO;
	NSSet *reached = [self reachedFrom:WFEntry forwards:YES];
	NSSet *reaching = [self reachedFrom:WFExit forwards:NO];
	for (WFFlowNode *node in [self nodes]) {
		if (![reached containsObject:node.elementId]) {
			[self say:node.elementId format:@"no path from a start event reaches it"];
		} else if (![reaching containsObject:node.elementId]) {
			[self say:node.elementId format:@"no path from it reaches an end event"];
		}
	}
}

@end

@implementation WFStructureAdvisor

+ (void)advise:(WFProcessDefinition *)scope scopeId:(NSString *)scopeId into:(NSMutableArray *)advice
{
	if (scope.adHoc) {
		return;
	}
	WFScopeAdvice *scopeAdvice = [[WFScopeAdvice alloc] init];
	scopeAdvice.scope = scope;
	scopeAdvice.scopeId = scopeId;
	scopeAdvice.advice = advice;
	[scopeAdvice buildGraph];
	[scopeAdvice adviseOnCounts];
	[scopeAdvice adviseOnBlocks];
	[scopeAdvice adviseOnPaths];
	for (NSString *nodeId in [[scope.nodes allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		WFFlowNode *node = [scope.nodes objectForKey:nodeId];
		if ([node isKindOfClass:[WFSubProcess class]] && ![(WFSubProcess *)node isAdHoc]) {
			[self advise:[(WFSubProcess *)node innerDefinition] scopeId:nodeId into:advice];
		}
	}
}

+ (NSArray<NSError *> *)adviceOn:(WFProcessDefinition *)definition
{
	NSMutableArray *advice = [NSMutableArray array];
	[self advise:definition scopeId:definition.processId into:advice];
	return advice;
}

@end
