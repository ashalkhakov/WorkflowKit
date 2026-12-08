#import "WFSoundnessChecker.h"
#import "WFProcessDefinition.h"
#import "WFFlowElements.h"
#import "WFTypes.h"
#import "WFDeploymentChecker.h"

NSString * const WFSoundnessTraceKey = @"WFSoundnessTraceKey";

/* What a place in a state holds a count of. */
typedef NS_ENUM(NSInteger, WFPlaceKind) {
	/* A token on a sequence flow. */
	WFPlaceFlow = 0,
	/* A token for a node a scope begins at without a flow in. */
	WFPlaceReady,
	/* An activity running with boundary events that can fire. */
	WFPlaceActive,
	/* A non-interrupting boundary event fired in its activity's run. */
	WFPlaceFired,
	/* An end event reached. */
	WFPlaceEnded
};

@interface WFPlace : NSObject
@property (nonatomic) WFPlaceKind kind;
/* The node the token goes to, runs at, or the event fired or reached. */
@property (nonatomic, copy) NSString *nodeId;
@property (nonatomic, strong) WFSequenceFlow *flow;
@end

@implementation WFPlace
@end

/* A state reached: the counts, how it was reached, and what follows. */
@interface WFReached : NSObject
@property (nonatomic, strong) NSData *counts;
@property (nonatomic) NSInteger parent;
/* The element that ran to reach it. */
@property (nonatomic, copy) NSString *step;
@property (nonatomic, strong) NSMutableIndexSet *next;
/* Whether a step from it went where the exploration stops, unsafe or
 * ending twice: what follows is not known. */
@property (nonatomic) BOOL cut;
@end

@implementation WFReached
@end

/* One scope's states, explored breadth first from its beginnings. */
@interface WFScopeSoundness : NSObject
@property (nonatomic, strong) WFProcessDefinition *scope;
@property (nonatomic, copy) NSString *scopeId;
@property (nonatomic, strong) NSMutableArray<NSError *> *findings;
@property (nonatomic, strong) NSMutableArray<WFPlace *> *places;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *flowPlaces;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *readyPlaces;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *activePlaces;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *firedPlaces;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *endedPlaces;
/* An activity's boundary events, but for compensation's. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<WFEvent *> *> *boundaries;
/* For each flow an inclusive or complex gateway waits on, the places from
 * which a token can still come down it without passing that gateway. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSIndexSet *> *feeding;
@property (nonatomic, strong) NSMutableArray<WFReached *> *reached;
@property (nonatomic, strong) NSMutableDictionary<NSData *, NSNumber *> *indexes;
@property (nonatomic, strong) NSMutableSet<NSString *> *ran;
@property (nonatomic, strong) NSMutableSet<NSString *> *said;
@property (nonatomic) BOOL tooMany;
@end

/* A state being made from another by one step. */
@interface WFStep : NSObject
@property (nonatomic, strong) NSMutableData *counts;
@property (nonatomic, copy) NSString *elementId;
/* Where it went beyond what is explored: an element with two tokens, or an
 * end event reached twice. */
@property (nonatomic, copy) NSString *overflow;
@property (nonatomic) BOOL endedTwice;
@property (nonatomic, strong) NSMutableArray<NSString *> *ran;
@end

@implementation WFStep
@end

@implementation WFScopeSoundness

/* A finding on the element, once, with the states of an instance that
 * shows it, if any. */
- (void)say:(NSString *)elementId trace:(NSArray<WFTraceStep *> *)trace format:(NSString *)format, ...
{
	if ([self.said containsObject:elementId]) {
		return;
	}
	[self.said addObject:elementId];
	va_list arguments;
	va_start(arguments, format);
	NSString *text = [[NSString alloc] initWithFormat:format arguments:arguments];
	va_end(arguments);
	NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:@{
		NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%@: %@", elementId, text],
		WFErrorElementIdKey: elementId }];
	if (trace != nil) {
		[info setObject:trace forKey:WFSoundnessTraceKey];
	}
	[self.findings addObject:[NSError errorWithDomain:WFErrorDomain code:WFErrorInvalidDefinition userInfo:info]];
}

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

- (BOOL)node:(WFFlowNode *)node is:(WFEventKind)kind
{
	return [node isKindOfClass:[WFEvent class]] && [(WFEvent *)node kind] == kind;
}

- (BOOL)isActivity:(WFFlowNode *)node
{
	return [node isKindOfClass:[WFTask class]] || [node isKindOfClass:[WFSubProcess class]]
		|| [node isKindOfClass:[WFCallActivity class]];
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

- (NSUInteger)addPlace:(WFPlaceKind)kind node:(NSString *)nodeId flow:(WFSequenceFlow *)flow
{
	WFPlace *place = [[WFPlace alloc] init];
	place.kind = kind;
	place.nodeId = nodeId;
	place.flow = flow;
	[self.places addObject:place];
	return [self.places count] - 1;
}

/* The scope's beginnings: each start event, each instantiating task
 * without a flow in; in a scope with none, every node without a flow in at
 * once. */
- (NSArray<NSArray<WFFlowNode *> *> *)beginnings
{
	NSMutableArray *each = [NSMutableArray array], *together = [NSMutableArray array];
	for (WFFlowNode *node in [self nodes]) {
		if ([[self.scope incomingFlowsTo:node.elementId] count] > 0 || [self node:node is:WFEventKindBoundary]) {
			continue;
		}
		if ([self node:node is:WFEventKindStart]
		    || ([node isKindOfClass:[WFTask class]] && [(WFTask *)node isInstantiate])) {
			[each addObject:@[node]];
		} else if (![node isKindOfClass:[WFEvent class]] || [(WFEvent *)node trigger] != WFEventTriggerLink) {
			[together addObject:node];
		}
	}
	if ([each count] == 0 && [together count] > 0) {
		[each addObject:together];
	}
	return each;
}

- (void)buildPlaces
{
	self.places = [NSMutableArray array];
	self.flowPlaces = [NSMutableDictionary dictionary];
	self.readyPlaces = [NSMutableDictionary dictionary];
	self.activePlaces = [NSMutableDictionary dictionary];
	self.firedPlaces = [NSMutableDictionary dictionary];
	self.endedPlaces = [NSMutableDictionary dictionary];
	self.boundaries = [NSMutableDictionary dictionary];
	NSArray *nodes = [self nodes];
	NSMutableSet *kept = [NSMutableSet set];
	for (WFFlowNode *node in nodes) {
		[kept addObject:node.elementId];
	}
	for (NSString *flowId in self.scope.flowOrder) {
		WFSequenceFlow *flow = [self.scope.flows objectForKey:flowId];
		if ([kept containsObject:flow.sourceId] && [kept containsObject:flow.targetId]) {
			[self.flowPlaces setObject:@([self addPlace:WFPlaceFlow node:flow.targetId flow:flow]) forKey:flowId];
		}
	}
	for (NSArray *beginning in [self beginnings]) {
		for (WFFlowNode *node in beginning) {
			if ([self.readyPlaces objectForKey:node.elementId] == nil) {
				[self.readyPlaces setObject:@([self addPlace:WFPlaceReady node:node.elementId flow:nil])
				                     forKey:node.elementId];
			}
		}
	}
	for (WFFlowNode *node in nodes) {
		if ([self node:node is:WFEventKindBoundary] && [kept containsObject:[(WFEvent *)node attachedToId]]) {
			NSString *host = [(WFEvent *)node attachedToId];
			NSMutableArray *events = [self.boundaries objectForKey:host];
			if (events == nil) {
				events = [NSMutableArray array];
				[self.boundaries setObject:events forKey:host];
			}
			[events addObject:node];
			if (![(WFEvent *)node isInterrupting]) {
				[self.firedPlaces setObject:@([self addPlace:WFPlaceFired node:node.elementId flow:nil])
				                     forKey:node.elementId];
			}
		}
		if ([self node:node is:WFEventKindEnd]) {
			[self.endedPlaces setObject:@([self addPlace:WFPlaceEnded node:node.elementId flow:nil])
			                     forKey:node.elementId];
		}
	}
	for (NSString *host in [[self.boundaries allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		[self.activePlaces setObject:@([self addPlace:WFPlaceActive node:host flow:nil]) forKey:host];
	}
	[self buildFeeding];
}

/* The flows a node's run puts tokens on, whichever it takes. */
- (NSArray<WFSequenceFlow *> *)flowsOutOf:(NSString *)nodeId
{
	NSMutableArray *flows = [NSMutableArray array];
	for (WFSequenceFlow *flow in [self.scope outgoingFlowsFrom:nodeId]) {
		if ([self.flowPlaces objectForKey:flow.elementId] != nil) {
			[flows addObject:flow];
		}
	}
	return flows;
}

/* The link catch events a link throw event goes on at. */
- (NSArray<WFEvent *> *)catchesOf:(WFEvent *)thrower
{
	NSMutableArray *catches = [NSMutableArray array];
	for (WFFlowNode *node in [self nodes]) {
		if ([self node:node is:WFEventKindIntermediateCatch] && [(WFEvent *)node trigger] == WFEventTriggerLink
		    && [[(WFEvent *)node linkName] isEqualToString:thrower.linkName]) {
			[catches addObject:node];
		}
	}
	return catches;
}

/* The places a token at the given one can go to next, in the graph. */
- (NSArray<NSNumber *> *)placesAfter:(NSUInteger)index
{
	WFPlace *place = [self.places objectAtIndex:index];
	NSMutableArray *after = [NSMutableArray array];
	NSMutableArray *nodeIds = [NSMutableArray arrayWithObject:place.nodeId];
	if (place.kind == WFPlaceActive) {
		for (WFEvent *boundary in [self.boundaries objectForKey:place.nodeId]) {
			[nodeIds addObject:boundary.elementId];
		}
	} else if (place.kind == WFPlaceFlow || place.kind == WFPlaceReady) {
		WFFlowNode *node = [self.scope.nodes objectForKey:place.nodeId];
		NSNumber *active = [self.activePlaces objectForKey:place.nodeId];
		if (active != nil) {
			return @[active];
		}
		if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node trigger] == WFEventTriggerLink
		    && [(WFEvent *)node kind] == WFEventKindIntermediateThrow) {
			[nodeIds removeAllObjects];
			for (WFEvent *catch in [self catchesOf:(WFEvent *)node]) {
				[nodeIds addObject:catch.elementId];
			}
		}
	} else {
		return after;
	}
	for (NSString *nodeId in nodeIds) {
		for (WFSequenceFlow *flow in [self flowsOutOf:nodeId]) {
			[after addObject:[self.flowPlaces objectForKey:flow.elementId]];
		}
	}
	return after;
}

- (void)buildFeeding
{
	self.feeding = [NSMutableDictionary dictionary];
	for (WFFlowNode *node in [self nodes]) {
		if (![node isKindOfClass:[WFGateway class]]) {
			continue;
		}
		WFGatewayKind kind = [(WFGateway *)node kind];
		if (kind != WFGatewayKindInclusive && kind != WFGatewayKindComplex) {
			continue;
		}
		NSMutableIndexSet *ownIn = [NSMutableIndexSet indexSet];
		for (WFSequenceFlow *flow in [self.scope incomingFlowsTo:node.elementId]) {
			NSNumber *place = [self.flowPlaces objectForKey:flow.elementId];
			if (place != nil) {
				[ownIn addIndex:[place unsignedIntegerValue]];
			}
		}
		/* Backwards from each flow in, stopping at the gateway's own. */
		[ownIn enumerateIndexesUsingBlock:^(NSUInteger target, BOOL *stop) {
			NSMutableIndexSet *feeds = [NSMutableIndexSet indexSet];
			BOOL grew = YES;
			while (grew) {
				grew = NO;
				for (NSUInteger index = 0; index < [self.places count]; index++) {
					if ([feeds containsIndex:index] || [ownIn containsIndex:index]) {
						continue;
					}
					for (NSNumber *after in [self placesAfter:index]) {
						NSUInteger next = [after unsignedIntegerValue];
						if (next == target || [feeds containsIndex:next]) {
							[feeds addIndex:index];
							grew = YES;
							break;
						}
					}
				}
			}
			WFPlace *place = [self.places objectAtIndex:target];
			[self.feeding setObject:feeds forKey:place.flow.elementId];
		}];
	}
}

#pragma mark Steps

- (WFStep *)stepFrom:(NSData *)counts element:(NSString *)elementId
{
	WFStep *step = [[WFStep alloc] init];
	step.counts = [counts mutableCopy];
	step.elementId = elementId;
	step.ran = [NSMutableArray arrayWithObject:elementId];
	return step;
}

- (WFStep *)copyStep:(WFStep *)step
{
	WFStep *copy = [[WFStep alloc] init];
	copy.counts = [step.counts mutableCopy];
	copy.elementId = step.elementId;
	copy.overflow = step.overflow;
	copy.endedTwice = step.endedTwice;
	copy.ran = [step.ran mutableCopy];
	return copy;
}

- (void)take:(NSUInteger)place in:(WFStep *)step
{
	uint8_t *bytes = [step.counts mutableBytes];
	if (bytes[place] > 0) {
		bytes[place]--;
	}
}

- (void)put:(NSUInteger)place in:(WFStep *)step
{
	uint8_t *bytes = [step.counts mutableBytes];
	if (bytes[place] > 0 && step.overflow == nil) {
		WFPlace *at = [self.places objectAtIndex:place];
		step.overflow = at.kind == WFPlaceFlow ? at.flow.elementId : at.nodeId;
	}
	if (bytes[place] < 2) {
		bytes[place]++;
	}
}

- (uint8_t)count:(NSUInteger)place in:(NSData *)counts
{
	return ((const uint8_t *)[counts bytes])[place];
}

/* The ways a node's run can leave it: each a set of its flows. */
- (NSArray<NSArray<WFSequenceFlow *> *> *)waysOutOf:(WFFlowNode *)node
{
	NSArray *flows = [self flowsOutOf:node.elementId];
	if ([flows count] == 0) {
		return @[@[]];
	}
	if ([node isKindOfClass:[WFGateway class]]) {
		WFGatewayKind kind = [(WFGateway *)node kind];
		if (kind == WFGatewayKindParallel) {
			return @[flows];
		}
		if (kind == WFGatewayKindExclusive || kind == WFGatewayKindEventBased) {
			NSMutableArray *ways = [NSMutableArray array];
			for (WFSequenceFlow *flow in flows) {
				[ways addObject:@[flow]];
			}
			return ways;
		}
	}
	/* An inclusive or complex gateway, an activity or an event: every flow
	 * without a condition, and any of those with one; or, if nothing else
	 * is taken, the default. */
	NSMutableArray *always = [NSMutableArray array], *maybe = [NSMutableArray array];
	WFSequenceFlow *fallback = nil;
	for (WFSequenceFlow *flow in flows) {
		if (flow.defaultFlow) {
			fallback = flow;
		} else if (flow.condition != nil) {
			[maybe addObject:flow];
		} else {
			[always addObject:flow];
		}
	}
	NSMutableArray *ways = [NSMutableArray array];
	NSUInteger choices = MIN([maybe count], (NSUInteger)8);
	for (NSUInteger mask = 0; mask < ((NSUInteger)1 << choices); mask++) {
		NSMutableArray *way = [always mutableCopy];
		for (NSUInteger bit = 0; bit < choices; bit++) {
			if (mask & ((NSUInteger)1 << bit)) {
				[way addObject:[maybe objectAtIndex:bit]];
			}
		}
		if ([way count] > 0) {
			[ways addObject:way];
		}
	}
	if (fallback != nil && [always count] == 0) {
		[ways addObject:@[fallback]];
	}
	return ways;
}

/* Every way the node's run goes on from the step: the flows it leaves by,
 * a link throw's catch events, an activity's run. */
- (NSArray<WFStep *> *)leave:(WFFlowNode *)node from:(WFStep *)step
{
	if ([self node:node is:WFEventKindIntermediateThrow] && [(WFEvent *)node trigger] == WFEventTriggerLink) {
		NSMutableArray *steps = [NSMutableArray array];
		for (WFEvent *catch in [self catchesOf:(WFEvent *)node]) {
			WFStep *next = [self copyStep:step];
			[next.ran addObject:catch.elementId];
			[steps addObjectsFromArray:[self leave:catch from:next]];
		}
		return steps;
	}
	NSMutableArray *steps = [NSMutableArray array];
	for (NSArray *way in [self waysOutOf:node]) {
		WFStep *next = [self copyStep:step];
		for (WFSequenceFlow *flow in way) {
			[self put:[[self.flowPlaces objectForKey:flow.elementId] unsignedIntegerValue] in:next];
		}
		[steps addObject:next];
	}
	return steps;
}

/* A node reached: an activity with boundary events starts running; an
 * end event ends; anything else goes on at once. */
- (NSArray<WFStep *> *)arrive:(WFFlowNode *)node from:(WFStep *)step
{
	NSNumber *active = [self.activePlaces objectForKey:node.elementId];
	if (active != nil) {
		[self put:[active unsignedIntegerValue] in:step];
		return @[step];
	}
	if ([self node:node is:WFEventKindEnd]) {
		NSUInteger ended = [[self.endedPlaces objectForKey:node.elementId] unsignedIntegerValue];
		uint8_t *bytes = [step.counts mutableBytes];
		if (bytes[ended] > 0) {
			step.endedTwice = YES;
		}
		bytes[ended] = 1;
		WFEventTrigger trigger = [(WFEvent *)node trigger];
		if (trigger == WFEventTriggerTerminate || trigger == WFEventTriggerError || trigger == WFEventTriggerCancel) {
			for (NSUInteger index = 0; index < [self.places count]; index++) {
				if ([[self.places objectAtIndex:index] kind] != WFPlaceEnded) {
					bytes[index] = 0;
				}
			}
		}
		return @[step];
	}
	return [self leave:node from:step];
}

/* Whether an inclusive or complex join may fire: a token on one of its
 * flows, and none that can still come down another. */
- (BOOL)joinMayFire:(WFGateway *)gateway in:(NSData *)counts
{
	NSArray *incoming = [self.scope incomingFlowsTo:gateway.elementId];
	NSMutableIndexSet *waiting = [NSMutableIndexSet indexSet];
	for (WFSequenceFlow *flow in incoming) {
		NSNumber *place = [self.flowPlaces objectForKey:flow.elementId];
		if (place != nil && [self count:[place unsignedIntegerValue] in:counts] == 0) {
			[waiting addIndex:[place unsignedIntegerValue]];
		}
	}
	__block BOOL mayFire = YES;
	[waiting enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
		WFPlace *place = [self.places objectAtIndex:index];
		NSIndexSet *feeds = [self.feeding objectForKey:place.flow.elementId];
		[feeds enumerateIndexesUsingBlock:^(NSUInteger feed, BOOL *innerStop) {
			WFPlace *feeder = [self.places objectAtIndex:feed];
			if (feeder.kind != WFPlaceFired && feeder.kind != WFPlaceEnded && [self count:feed in:counts] > 0) {
				mayFire = NO;
				*innerStop = YES;
			}
		}];
		*stop = !mayFire;
	}];
	return mayFire;
}

- (NSArray<WFStep *> *)stepsFrom:(NSData *)counts
{
	NSMutableArray *steps = [NSMutableArray array];
	NSMutableSet *joined = [NSMutableSet set];
	for (NSUInteger index = 0; index < [self.places count]; index++) {
		if ([self count:index in:counts] == 0) {
			continue;
		}
		WFPlace *place = [self.places objectAtIndex:index];
		WFFlowNode *node = [self.scope.nodes objectForKey:place.nodeId];
		if (place.kind == WFPlaceActive) {
			/* It completes, or one of its boundary events fires. */
			WFStep *done = [self stepFrom:counts element:node.elementId];
			[self take:index in:done];
			for (WFEvent *boundary in [self.boundaries objectForKey:node.elementId]) {
				NSNumber *fired = [self.firedPlaces objectForKey:boundary.elementId];
				if (fired != nil) {
					((uint8_t *)[done.counts mutableBytes])[[fired unsignedIntegerValue]] = 0;
				}
			}
			[steps addObjectsFromArray:[self leave:node from:done]];
			for (WFEvent *boundary in [self.boundaries objectForKey:node.elementId]) {
				NSNumber *fired = [self.firedPlaces objectForKey:boundary.elementId];
				WFStep *step;
				if (fired == nil) {
					step = [self stepFrom:done.counts element:boundary.elementId];
				} else if ([self count:[fired unsignedIntegerValue] in:counts] == 0) {
					step = [self stepFrom:counts element:boundary.elementId];
					((uint8_t *)[step.counts mutableBytes])[[fired unsignedIntegerValue]] = 1;
				} else {
					continue;
				}
				[steps addObjectsFromArray:[self arrive:boundary from:step]];
			}
			continue;
		}
		if (place.kind != WFPlaceFlow && place.kind != WFPlaceReady) {
			continue;
		}
		if ([node isKindOfClass:[WFGateway class]] && place.kind == WFPlaceFlow) {
			WFGateway *gateway = (WFGateway *)node;
			BOOL parallel = gateway.kind == WFGatewayKindParallel;
			BOOL inclusive = gateway.kind == WFGatewayKindInclusive || gateway.kind == WFGatewayKindComplex;
			if (parallel || inclusive) {
				if ([joined containsObject:gateway.elementId]) {
					continue;
				}
				[joined addObject:gateway.elementId];
				WFStep *step = [self stepFrom:counts element:gateway.elementId];
				BOOL ready = YES;
				for (WFSequenceFlow *flow in [self.scope incomingFlowsTo:gateway.elementId]) {
					NSNumber *in = [self.flowPlaces objectForKey:flow.elementId];
					if (in == nil) {
						continue;
					}
					if ([self count:[in unsignedIntegerValue] in:counts] > 0) {
						[self take:[in unsignedIntegerValue] in:step];
					} else if (parallel) {
						ready = NO;
					}
				}
				if (ready && (parallel || [self joinMayFire:gateway in:counts])) {
					[steps addObjectsFromArray:[self leave:gateway from:step]];
				}
				continue;
			}
		}
		WFStep *step = [self stepFrom:counts element:node.elementId];
		[self take:index in:step];
		[steps addObjectsFromArray:[self arrive:node from:step]];
	}
	return steps;
}

#pragma mark Exploring

- (BOOL)isEnd:(NSData *)counts
{
	for (NSUInteger index = 0; index < [self.places count]; index++) {
		if ([[self.places objectAtIndex:index] kind] != WFPlaceEnded && [self count:index in:counts] > 0) {
			return NO;
		}
	}
	return YES;
}

/* The elements run to reach a state, as a phrase. */
- (NSString *)traceTo:(NSInteger)index
{
	NSMutableArray *steps = [NSMutableArray array];
	for (NSInteger at = index; at >= 0; at = [[self.reached objectAtIndex:at] parent]) {
		NSString *step = [[self.reached objectAtIndex:at] step];
		if (step != nil) {
			[steps insertObject:step atIndex:0];
		}
	}
	if ([steps count] > 10) {
		NSArray *first = [steps subarrayWithRange:NSMakeRange(0, 4)];
		NSArray *last = [steps subarrayWithRange:NSMakeRange([steps count] - 5, 5)];
		return [NSString stringWithFormat:@"%@, ..., %@", [first componentsJoinedByString:@", "],
			[last componentsJoinedByString:@", "]];
	}
	return [steps componentsJoinedByString:@", "];
}

/* Where a state's tokens are: an id for each. */
- (NSArray<NSString *> *)tokensIn:(NSData *)counts
{
	NSMutableArray *tokens = [NSMutableArray array];
	for (NSUInteger index = 0; index < [self.places count]; index++) {
		WFPlace *place = [self.places objectAtIndex:index];
		if (place.kind == WFPlaceFired || place.kind == WFPlaceEnded) {
			continue;
		}
		for (uint8_t n = 0; n < [self count:index in:counts]; n++) {
			[tokens addObject:place.kind == WFPlaceFlow ? place.flow.elementId : place.nodeId];
		}
	}
	return tokens;
}

/* The states from a beginning to the one reached, then, if given, the one
 * a step from it went to beyond what is explored. */
- (NSArray<WFTraceStep *> *)statesTo:(NSInteger)index then:(WFStep *)beyond
{
	NSMutableArray *states = [NSMutableArray array];
	for (NSInteger at = index; at >= 0; at = [[self.reached objectAtIndex:at] parent]) {
		WFReached *state = [self.reached objectAtIndex:at];
		[states insertObject:[WFTraceStep stepWithElementId:state.step tokens:[self tokensIn:state.counts]] atIndex:0];
	}
	if (beyond != nil) {
		[states addObject:[WFTraceStep stepWithElementId:beyond.elementId tokens:[self tokensIn:beyond.counts]]];
	}
	return states;
}

- (NSInteger)reach:(NSData *)counts from:(NSInteger)parent step:(NSString *)step
{
	NSNumber *known = [self.indexes objectForKey:counts];
	if (known != nil) {
		return [known integerValue];
	}
	WFReached *state = [[WFReached alloc] init];
	state.counts = counts;
	state.parent = parent;
	state.step = step;
	state.next = [NSMutableIndexSet indexSet];
	[self.reached addObject:state];
	NSInteger index = (NSInteger)[self.reached count] - 1;
	[self.indexes setObject:@(index) forKey:counts];
	return index;
}

- (void)explore
{
	self.reached = [NSMutableArray array];
	self.indexes = [NSMutableDictionary dictionary];
	self.ran = [NSMutableSet set];
	NSMutableData *empty = [NSMutableData dataWithLength:[self.places count]];
	for (NSArray *beginning in [self beginnings]) {
		NSMutableData *counts = [empty mutableCopy];
		for (WFFlowNode *node in beginning) {
			((uint8_t *)[counts mutableBytes])[[[self.readyPlaces objectForKey:node.elementId] unsignedIntegerValue]] = 1;
		}
		[self reach:counts from:-1 step:nil];
	}
	NSUInteger limit = [WFSoundnessChecker stateLimit];
	for (NSUInteger at = 0; at < [self.reached count]; at++) {
		if ([self.reached count] > limit) {
			self.tooMany = YES;
			return;
		}
		WFReached *state = [self.reached objectAtIndex:at];
		for (WFStep *step in [self stepsFrom:state.counts]) {
			[self.ran addObjectsFromArray:step.ran];
			if (step.overflow != nil) {
				state.cut = YES;
				[self say:step.overflow trace:[self statesTo:(NSInteger)at then:step] format:@"two tokens can be on it at once, so what follows it runs twice "
					@"(after %@); a parallel split's branches meet at a parallel join, not an exclusive merge",
					[self traceTo:(NSInteger)at]];
				continue;
			}
			if (step.endedTwice) {
				state.cut = YES;
				[self say:step.elementId trace:[self statesTo:(NSInteger)at then:step] format:@"is reached twice in one instance (after %@); the branches that "
					@"reach it are better joined first", [self traceTo:(NSInteger)at]];
				continue;
			}
			NSInteger next = [self reach:step.counts from:(NSInteger)at step:step.elementId];
			[state.next addIndex:(NSUInteger)next];
		}
	}
}

/* What a stuck state's tokens wait at. */
- (NSArray<NSString *> *)waitingIn:(NSData *)counts
{
	NSMutableArray *waiting = [NSMutableArray array];
	for (NSUInteger index = 0; index < [self.places count]; index++) {
		WFPlace *place = [self.places objectAtIndex:index];
		if (place.kind != WFPlaceEnded && place.kind != WFPlaceFired && [self count:index in:counts] > 0
		    && ![waiting containsObject:place.nodeId]) {
			[waiting addObject:place.nodeId];
		}
	}
	return waiting;
}

- (void)judge
{
	if (self.tooMany) {
		[self say:self.scopeId trace:nil format:@"has more than %lu states to explore; its soundness is not checked",
			(unsigned long)[WFSoundnessChecker stateLimit]];
		return;
	}
	/* The states from which it can still end: backwards from the ends. */
	NSUInteger count = [self.reached count];
	NSMutableArray *before = [NSMutableArray arrayWithCapacity:count];
	for (NSUInteger index = 0; index < count; index++) {
		[before addObject:[NSMutableIndexSet indexSet]];
	}
	NSMutableIndexSet *canEnd = [NSMutableIndexSet indexSet];
	NSMutableArray *queue = [NSMutableArray array];
	for (NSUInteger index = 0; index < count; index++) {
		WFReached *state = [self.reached objectAtIndex:index];
		[state.next enumerateIndexesUsingBlock:^(NSUInteger next, BOOL *stop) {
			[[before objectAtIndex:next] addIndex:index];
		}];
		if (state.cut || [self isEnd:state.counts]) {
			[canEnd addIndex:index];
			[queue addObject:@(index)];
		}
	}
	while ([queue count] > 0) {
		NSUInteger at = [[queue lastObject] unsignedIntegerValue];
		[queue removeLastObject];
		[[before objectAtIndex:at] enumerateIndexesUsingBlock:^(NSUInteger previous, BOOL *stop) {
			if (![canEnd containsIndex:previous]) {
				[canEnd addIndex:previous];
				[queue addObject:@(previous)];
			}
		}];
	}
	BOOL stuck = NO;
	for (NSUInteger index = 0; index < count; index++) {
		WFReached *state = [self.reached objectAtIndex:index];
		if ([canEnd containsIndex:index] || [state.next count] > 0) {
			continue;
		}
		stuck = YES;
		for (NSString *nodeId in [self waitingIn:state.counts]) {
			WFFlowNode *node = [self.scope.nodes objectForKey:nodeId];
			if ([node isKindOfClass:[WFGateway class]] && [(WFGateway *)node kind] == WFGatewayKindParallel) {
				[self say:nodeId trace:[self statesTo:(NSInteger)index then:nil] format:@"waits for ever for a flow no token comes down (after %@); a parallel join "
					@"closes a parallel split, an exclusive merge an exclusive one", [self traceTo:(NSInteger)index]];
			} else {
				[self say:nodeId trace:[self statesTo:(NSInteger)index then:nil] format:@"a token stops here and the instance cannot end (after %@)",
					[self traceTo:(NSInteger)index]];
			}
		}
	}
	if (!stuck) {
		for (NSUInteger index = 0; index < count; index++) {
			if (![canEnd containsIndex:index]) {
				[self say:self.scopeId trace:[self statesTo:(NSInteger)index then:nil] format:@"can go on for ever without ending (after %@); a way out of its loop "
					@"lets it end", [self traceTo:(NSInteger)index]];
				break;
			}
		}
	}
	/* Dead elements: those a path from a beginning reaches but no run
	 * does; what no path reaches is the structure advice's. */
	NSMutableSet *onAPath = [NSMutableSet set];
	NSMutableArray *walk = [NSMutableArray array];
	for (NSArray *beginning in [self beginnings]) {
		for (WFFlowNode *node in beginning) {
			[walk addObject:@([[self.readyPlaces objectForKey:node.elementId] unsignedIntegerValue])];
		}
	}
	NSMutableIndexSet *seen = [NSMutableIndexSet indexSet];
	while ([walk count] > 0) {
		NSUInteger at = [[walk lastObject] unsignedIntegerValue];
		[walk removeLastObject];
		if ([seen containsIndex:at]) {
			continue;
		}
		[seen addIndex:at];
		WFPlace *place = [self.places objectAtIndex:at];
		[onAPath addObject:place.nodeId];
		if (place.kind == WFPlaceActive) {
			for (WFEvent *boundary in [self.boundaries objectForKey:place.nodeId]) {
				[onAPath addObject:boundary.elementId];
			}
		}
		WFFlowNode *node = [self.scope.nodes objectForKey:place.nodeId];
		if ([self node:node is:WFEventKindIntermediateThrow] && [(WFEvent *)node trigger] == WFEventTriggerLink) {
			for (WFEvent *catch in [self catchesOf:(WFEvent *)node]) {
				[onAPath addObject:catch.elementId];
			}
		}
		[walk addObjectsFromArray:[self placesAfter:at]];
	}
	for (WFFlowNode *node in [self nodes]) {
		if ([onAPath containsObject:node.elementId] && ![self.ran containsObject:node.elementId]) {
			[self say:node.elementId trace:nil format:@"can never run: no instance gets a token to it"];
		}
	}
}

@end

@implementation WFSoundnessChecker

+ (NSUInteger)stateLimit
{
	return 20000;
}

+ (void)check:(WFProcessDefinition *)scope scopeId:(NSString *)scopeId into:(NSMutableArray *)findings
{
	if (!scope.adHoc) {
		WFScopeSoundness *soundness = [[WFScopeSoundness alloc] init];
		soundness.scope = scope;
		soundness.scopeId = scopeId;
		soundness.findings = findings;
		soundness.said = [NSMutableSet set];
		[soundness buildPlaces];
		[soundness explore];
		[soundness judge];
	}
	for (NSString *nodeId in [[scope.nodes allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		WFFlowNode *node = [scope.nodes objectForKey:nodeId];
		if ([node isKindOfClass:[WFSubProcess class]]) {
			[self check:[(WFSubProcess *)node innerDefinition] scopeId:nodeId into:findings];
		}
	}
}

+ (NSArray<NSError *> *)findingsOn:(WFProcessDefinition *)definition
{
	NSMutableArray *findings = [NSMutableArray array];
	[self check:definition scopeId:definition.processId into:findings];
	return findings;
}

@end
