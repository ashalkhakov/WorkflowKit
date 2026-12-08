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
	/* A one-step activity running with boundary events that can fire. */
	WFPlaceActive,
	/* A scope running: a process, a subprocess, an event subprocess. */
	WFPlaceScope,
	/* A non-interrupting boundary event fired in its activity's run. */
	WFPlaceFired,
	/* An event subprocess started in its scope's run. */
	WFPlaceTriggered,
	/* An end event reached in its scope's run. */
	WFPlaceEnded,
	/* A message on a message flow, sent and not yet received. */
	WFPlaceMessage,
	/* A message start event that has started its process. */
	WFPlaceStarted
};

/* Whether a place holds tokens -- what must be gone for an instance to
 * have ended -- rather than a mark of what has happened. */
static BOOL
WFHoldsTokens(WFPlaceKind kind)
{
	return kind == WFPlaceFlow || kind == WFPlaceReady || kind == WFPlaceActive || kind == WFPlaceScope;
}

@interface WFPlace : NSObject
@property (nonatomic) WFPlaceKind kind;
/* The node the token goes to or runs at, the scope running, or the event
 * fired, started or reached. */
@property (nonatomic, copy) NSString *nodeId;
@property (nonatomic, strong) WFSequenceFlow *flow;
/* A message place's message flow. */
@property (nonatomic, copy) NSString *messageFlowId;
/* The scope it is in, cleared with it; nil for a process's own running,
 * for messages and for message starts. */
@property (nonatomic, copy) NSString *owner;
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
/* Whether a step from it went where the exploration stops, unsafe, ending
 * twice or past the messages counted: what follows is not known. */
@property (nonatomic) BOOL cut;
@end

@implementation WFReached
@end

/* A state being made from another by one step. */
@interface WFStep : NSObject
@property (nonatomic, strong) NSMutableData *counts;
@property (nonatomic, copy) NSString *elementId;
/* Where it went beyond what is explored: an element with two tokens, an
 * end event reached twice, more messages on a flow than are counted. */
@property (nonatomic, copy) NSString *overflow;
@property (nonatomic) BOOL endedTwice;
@property (nonatomic, copy) NSString *messagesOverflow;
@property (nonatomic, strong) NSMutableArray<NSString *> *ran;
@end

@implementation WFStep
@end

/*
 * The states of one or more processes -- a collaboration's, explored
 * together -- breadth first from their beginnings. Their subprocesses and
 * event subprocesses are scopes inside them, each with a place saying it
 * runs; a scope's places are cleared with it.
 */
@interface WFScopeSoundness : NSObject
@property (nonatomic, copy) NSArray<WFProcessDefinition *> *roots;
/* The ids the roots are known by: their processes', or a subprocess's
 * explored on its own. */
@property (nonatomic, copy) NSArray<NSString *> *rootIds;
@property (nonatomic, copy) NSString *scopeId;
@property (nonatomic, strong) NSMutableArray<NSError *> *findings;
/* The scopes: each one's definition, the one it is in, and each node's. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, WFProcessDefinition *> *scopeDefinitions;
@property (nonatomic, strong) NSMutableArray<NSString *> *scopeOrder;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *parents;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *owners;
/* The subprocesses explored inside their scope, each scope's event
 * subprocesses, and the scopes something may throw an error in. */
@property (nonatomic, strong) NSMutableSet<NSString *> *inlined;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<WFSubProcess *> *> *eventSubs;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *throwing;
@property (nonatomic, strong) NSMutableArray<WFPlace *> *places;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *flowPlaces;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *readyPlaces;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *activePlaces;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *scopePlaces;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *firedPlaces;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *triggeredPlaces;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *endedPlaces;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *startedPlaces;
/* The message places a node sends on, and those a receiver waits on. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *sends;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *receives;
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

#pragma mark The scopes

- (BOOL)node:(WFFlowNode *)node is:(WFEventKind)kind
{
	return [node isKindOfClass:[WFEvent class]] && [(WFEvent *)node kind] == kind;
}

- (WFEventTrigger)triggerOf:(WFFlowNode *)node
{
	return [node isKindOfClass:[WFEvent class]] ? [(WFEvent *)node trigger] : WFEventTriggerNone;
}

/* An event subprocess's start event. */
+ (WFEvent *)startOf:(WFSubProcess *)eventSub
{
	for (NSString *nodeId in [[eventSub.innerDefinition.nodes allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		WFFlowNode *node = [eventSub.innerDefinition.nodes objectForKey:nodeId];
		if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node kind] == WFEventKindStart) {
			return (WFEvent *)node;
		}
	}
	return nil;
}

- (WFEvent *)startOf:(WFSubProcess *)eventSub
{
	return [[self class] startOf:eventSub];
}

/* A subprocess explored inside its scope: one that runs once at a time --
 * not ad-hoc, not parallel multi-instance. */
+ (BOOL)inlines:(WFSubProcess *)subprocess
{
	if (subprocess.adHoc || subprocess.triggeredByEvent) {
		return NO;
	}
	WFMultiInstance *many = subprocess.multiInstance;
	return many == nil || [many isKindOfClass:[WFStandardLoop class]] || many.sequential;
}

/* What stands apart from the flow: an event subprocess (a scope of its
 * own, started by its event), a compensation handler, and a compensation
 * boundary event. */
- (BOOL)standsApart:(WFFlowNode *)node
{
	if ([node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTriggeredByEvent]) {
		return YES;
	}
	if (node.forCompensation) {
		return YES;
	}
	return [self node:node is:WFEventKindBoundary] && [self triggerOf:node] == WFEventTriggerCompensation;
}

- (void)addScope:(WFProcessDefinition *)definition id:(NSString *)scopeId parent:(NSString *)parent
{
	[self.scopeDefinitions setObject:definition forKey:scopeId];
	[self.scopeOrder addObject:scopeId];
	if (parent != nil) {
		[self.parents setObject:parent forKey:scopeId];
	}
	for (NSString *nodeId in [[definition.nodes allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		WFFlowNode *node = [definition.nodes objectForKey:nodeId];
		[self.owners setObject:scopeId forKey:nodeId];
		if (![node isKindOfClass:[WFSubProcess class]]) {
			continue;
		}
		WFSubProcess *subprocess = (WFSubProcess *)node;
		if (subprocess.triggeredByEvent) {
			WFEvent *start = [self startOf:subprocess];
			if (start == nil || start.trigger == WFEventTriggerCompensation) {
				continue;
			}
			NSMutableArray *subs = [self.eventSubs objectForKey:scopeId];
			if (subs == nil) {
				subs = [NSMutableArray array];
				[self.eventSubs setObject:subs forKey:scopeId];
			}
			[subs addObject:subprocess];
			[self addScope:subprocess.innerDefinition id:nodeId parent:scopeId];
		} else if ([[self class] inlines:subprocess]) {
			[self.inlined addObject:nodeId];
			[self addScope:subprocess.innerDefinition id:nodeId parent:scopeId];
		}
	}
}

- (void)buildScopes
{
	self.scopeDefinitions = [NSMutableDictionary dictionary];
	self.scopeOrder = [NSMutableArray array];
	self.parents = [NSMutableDictionary dictionary];
	self.owners = [NSMutableDictionary dictionary];
	self.inlined = [NSMutableSet set];
	self.eventSubs = [NSMutableDictionary dictionary];
	self.throwing = [NSMutableDictionary dictionary];
	for (NSUInteger i = 0; i < [self.roots count]; i++) {
		[self addScope:[self.roots objectAtIndex:i] id:[self.rootIds objectAtIndex:i] parent:nil];
	}
}

- (NSArray<WFFlowNode *> *)nodesOf:(WFProcessDefinition *)scope
{
	NSMutableArray *nodes = [NSMutableArray array];
	for (NSString *nodeId in [[scope.nodes allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		WFFlowNode *node = [scope.nodes objectForKey:nodeId];
		if (![self standsApart:node]) {
			[nodes addObject:node];
		}
	}
	return nodes;
}

/* Every scope's nodes on its flow. */
- (NSArray<WFFlowNode *> *)nodes
{
	NSMutableArray *nodes = [NSMutableArray array];
	for (NSString *scopeId in self.scopeOrder) {
		[nodes addObjectsFromArray:[self nodesOf:[self.scopeDefinitions objectForKey:scopeId]]];
	}
	return nodes;
}

- (WFFlowNode *)nodeWithId:(NSString *)nodeId
{
	NSString *owner = nodeId != nil ? [self.owners objectForKey:nodeId] : nil;
	return owner != nil ? [[self.scopeDefinitions objectForKey:owner].nodes objectForKey:nodeId] : nil;
}

- (NSArray<WFSequenceFlow *> *)incomingTo:(NSString *)nodeId
{
	NSString *owner = [self.owners objectForKey:nodeId];
	return owner != nil ? [[self.scopeDefinitions objectForKey:owner] incomingFlowsTo:nodeId] : @[];
}

- (NSArray<WFSequenceFlow *> *)outgoingFrom:(NSString *)nodeId
{
	NSString *owner = [self.owners objectForKey:nodeId];
	return owner != nil ? [[self.scopeDefinitions objectForKey:owner] outgoingFlowsFrom:nodeId] : @[];
}

/* Whether the scope is the given one or inside it. */
- (BOOL)scope:(NSString *)scopeId isWithin:(NSString *)outer
{
	for (NSString *at = scopeId; at != nil; at = [self.parents objectForKey:at]) {
		if ([at isEqualToString:outer]) {
			return YES;
		}
	}
	return NO;
}

/* Whether something in the scope, inside its inlined subprocesses too, may
 * throw an error of its own: a task that runs code, a call activity. */
- (BOOL)mayThrowIn:(NSString *)scopeId
{
	NSNumber *known = [self.throwing objectForKey:scopeId];
	if (known != nil) {
		return [known boolValue];
	}
	BOOL throws = NO;
	for (WFFlowNode *node in [self nodes]) {
		if (![self scope:[self.owners objectForKey:node.elementId] isWithin:scopeId]) {
			continue;
		}
		if ([node isKindOfClass:[WFCallActivity class]]) {
			throws = YES;
		} else if ([node isKindOfClass:[WFTask class]]) {
			WFTaskKind kind = [(WFTask *)node kind];
			throws = throws || kind == WFTaskKindService || kind == WFTaskKindScript || kind == WFTaskKindSend
				|| kind == WFTaskKindBusinessRule;
		}
	}
	[self.throwing setObject:@(throws) forKey:scopeId];
	return throws;
}

/* A receiver: what waits for a message on its message flows. */
- (BOOL)isReceiver:(WFFlowNode *)node
{
	if ([node isKindOfClass:[WFTask class]]) {
		return [(WFTask *)node kind] == WFTaskKindReceive;
	}
	return [self triggerOf:node] == WFEventTriggerMessage
		&& [(WFEvent *)node kind] != WFEventKindEnd && [(WFEvent *)node kind] != WFEventKindIntermediateThrow;
}

/* A process's start event a message on a message flow starts it at. */
- (BOOL)isMessageStart:(WFFlowNode *)node
{
	return [self node:node is:WFEventKindStart] && [self.receives objectForKey:node.elementId] != nil
		&& [self.rootIds containsObject:[self.owners objectForKey:node.elementId] ?: @""];
}

- (NSUInteger)addPlace:(WFPlaceKind)kind node:(NSString *)nodeId flow:(WFSequenceFlow *)flow owner:(NSString *)owner
{
	WFPlace *place = [[WFPlace alloc] init];
	place.kind = kind;
	place.nodeId = nodeId;
	place.flow = flow;
	place.owner = owner;
	[self.places addObject:place];
	return [self.places count] - 1;
}

/* Where the roots begin together: one of each root's beginnings, of
 * those that begin without a message. */
- (NSArray<NSArray<WFFlowNode *> *> *)beginnings
{
	NSMutableArray *product = [NSMutableArray arrayWithObject:@[]];
	for (WFProcessDefinition *root in self.roots) {
		NSMutableArray *own = [NSMutableArray array];
		for (NSArray *beginning in [self beginningsOf:root]) {
			if (!([beginning count] == 1 && [self isMessageStart:[beginning firstObject]])) {
				[own addObject:beginning];
			}
		}
		if ([own count] == 0) {
			continue;
		}
		NSMutableArray *next = [NSMutableArray array];
		for (NSArray *sofar in product) {
			for (NSArray *beginning in own) {
				[next addObject:[sofar arrayByAddingObjectsFromArray:beginning]];
			}
		}
		product = next;
	}
	return [product isEqualToArray:@[@[]]] ? @[] : product;
}

/* A scope's beginnings: each start event, each instantiating task without
 * a flow in; in a scope with none, every node without a flow in at once. */
- (NSArray<NSArray<WFFlowNode *> *> *)beginningsOf:(WFProcessDefinition *)scope
{
	NSMutableArray *each = [NSMutableArray array], *together = [NSMutableArray array];
	for (WFFlowNode *node in [self nodesOf:scope]) {
		if ([[scope incomingFlowsTo:node.elementId] count] > 0 || [self node:node is:WFEventKindBoundary]) {
			continue;
		}
		if ([self node:node is:WFEventKindStart]
		    || ([node isKindOfClass:[WFTask class]] && [(WFTask *)node isInstantiate])) {
			[each addObject:@[node]];
		} else if ([self triggerOf:node] != WFEventTriggerLink) {
			[together addObject:node];
		}
	}
	if ([each count] == 0 && [together count] > 0) {
		[each addObject:together];
	}
	return each;
}

- (NSNumber *)readyPlaceOf:(WFFlowNode *)node
{
	NSNumber *place = [self.readyPlaces objectForKey:node.elementId];
	if (place == nil) {
		place = @([self addPlace:WFPlaceReady node:node.elementId flow:nil owner:[self.owners objectForKey:node.elementId]]);
		[self.readyPlaces setObject:place forKey:node.elementId];
	}
	return place;
}

- (void)buildPlaces
{
	[self buildScopes];
	self.places = [NSMutableArray array];
	self.flowPlaces = [NSMutableDictionary dictionary];
	self.readyPlaces = [NSMutableDictionary dictionary];
	self.activePlaces = [NSMutableDictionary dictionary];
	self.scopePlaces = [NSMutableDictionary dictionary];
	self.firedPlaces = [NSMutableDictionary dictionary];
	self.triggeredPlaces = [NSMutableDictionary dictionary];
	self.endedPlaces = [NSMutableDictionary dictionary];
	self.startedPlaces = [NSMutableDictionary dictionary];
	self.sends = [NSMutableDictionary dictionary];
	self.receives = [NSMutableDictionary dictionary];
	self.boundaries = [NSMutableDictionary dictionary];
	NSArray *nodes = [self nodes];
	NSMutableSet *kept = [NSMutableSet set];
	for (WFFlowNode *node in nodes) {
		[kept addObject:node.elementId];
	}
	for (NSString *scopeId in self.scopeOrder) {
		WFProcessDefinition *scope = [self.scopeDefinitions objectForKey:scopeId];
		[self.scopePlaces setObject:@([self addPlace:WFPlaceScope node:scopeId flow:nil
		                                       owner:[self.parents objectForKey:scopeId]]) forKey:scopeId];
		for (NSString *flowId in scope.flowOrder) {
			WFSequenceFlow *flow = [scope.flows objectForKey:flowId];
			if ([kept containsObject:flow.sourceId] && [kept containsObject:flow.targetId]) {
				[self.flowPlaces setObject:@([self addPlace:WFPlaceFlow node:flow.targetId flow:flow owner:scopeId])
				                    forKey:flowId];
			}
		}
	}
	[self buildMessagePlaces:kept];
	for (NSArray *beginning in [self beginnings]) {
		for (WFFlowNode *node in beginning) {
			[self readyPlaceOf:node];
		}
	}
	for (NSString *scopeId in self.scopeOrder) {
		if (![self.inlined containsObject:scopeId]) {
			continue;
		}
		for (NSArray *beginning in [self beginningsOf:[self.scopeDefinitions objectForKey:scopeId]]) {
			for (WFFlowNode *node in beginning) {
				[self readyPlaceOf:node];
			}
		}
	}
	for (NSString *scopeId in self.scopeOrder) {
		for (WFSubProcess *eventSub in [self.eventSubs objectForKey:scopeId]) {
			[self.triggeredPlaces setObject:@([self addPlace:WFPlaceTriggered node:eventSub.elementId flow:nil
			                                           owner:scopeId]) forKey:eventSub.elementId];
		}
	}
	for (WFFlowNode *node in nodes) {
		NSString *owner = [self.owners objectForKey:node.elementId];
		if ([self node:node is:WFEventKindBoundary] && [kept containsObject:[(WFEvent *)node attachedToId]]) {
			NSString *host = [(WFEvent *)node attachedToId];
			NSMutableArray *events = [self.boundaries objectForKey:host];
			if (events == nil) {
				events = [NSMutableArray array];
				[self.boundaries setObject:events forKey:host];
			}
			[events addObject:node];
			if (![(WFEvent *)node isInterrupting]) {
				[self.firedPlaces setObject:@([self addPlace:WFPlaceFired node:node.elementId flow:nil owner:owner])
				                     forKey:node.elementId];
			}
		}
		if ([self node:node is:WFEventKindEnd]) {
			[self.endedPlaces setObject:@([self addPlace:WFPlaceEnded node:node.elementId flow:nil owner:owner])
			                     forKey:node.elementId];
		}
	}
	for (NSString *host in [[self.boundaries allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		if (![self.inlined containsObject:host]) {
			[self.activePlaces setObject:@([self addPlace:WFPlaceActive node:host flow:nil
			                                        owner:[self.owners objectForKey:host]]) forKey:host];
		}
	}
	[self buildFeeding];
}

/* A place for each message flow between the roots' nodes to a receiver,
 * or to a pool with message start events: what sends on it and what waits
 * for it. */
- (void)buildMessagePlaces:(NSSet<NSString *> *)kept
{
	if ([self.roots count] < 2) {
		return;
	}
	for (NSString *scopeId in self.scopeOrder) {
		for (WFMessageFlow *message in [self.scopeDefinitions objectForKey:scopeId].messageFlows) {
			if (![kept containsObject:message.sourceId]) {
				continue;
			}
			NSMutableArray *receivers = [NSMutableArray array];
			if (message.targetId != nil) {
				WFFlowNode *target = [self nodeWithId:message.targetId];
				if ([kept containsObject:message.targetId] && [self isReceiver:target]) {
					[receivers addObject:target];
				}
			} else {
				for (NSUInteger i = 0; i < [self.roots count]; i++) {
					if (![[self.rootIds objectAtIndex:i] isEqualToString:message.targetProcessKey]) {
						continue;
					}
					for (WFFlowNode *node in [self nodesOf:[self.roots objectAtIndex:i]]) {
						if ([self node:node is:WFEventKindStart] && [self triggerOf:node] == WFEventTriggerMessage
						    && (message.messageName == nil || [(WFEvent *)node messageName] == nil
						        || [[(WFEvent *)node messageName] isEqualToString:message.messageName])) {
							[receivers addObject:node];
						}
					}
				}
			}
			if ([receivers count] == 0) {
				continue;
			}
			NSUInteger index = [self addPlace:WFPlaceMessage node:[[receivers firstObject] elementId] flow:nil owner:nil];
			[[self.places objectAtIndex:index] setMessageFlowId:message.flowId];
			NSMutableArray *sends = [self.sends objectForKey:message.sourceId];
			if (sends == nil) {
				sends = [NSMutableArray array];
				[self.sends setObject:sends forKey:message.sourceId];
			}
			[sends addObject:@(index)];
			for (WFFlowNode *receiver in receivers) {
				NSMutableArray *waits = [self.receives objectForKey:receiver.elementId];
				if (waits == nil) {
					waits = [NSMutableArray array];
					[self.receives setObject:waits forKey:receiver.elementId];
				}
				[waits addObject:@(index)];
			}
		}
	}
	for (NSString *receiver in [[self.receives allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		if ([self isMessageStart:[self nodeWithId:receiver]]) {
			[self.startedPlaces setObject:@([self addPlace:WFPlaceStarted node:receiver flow:nil owner:nil])
			                       forKey:receiver];
		}
	}
}

/* The flows a node's run puts tokens on, whichever it takes. */
- (NSArray<WFSequenceFlow *> *)flowsOutOf:(NSString *)nodeId
{
	NSMutableArray *flows = [NSMutableArray array];
	for (WFSequenceFlow *flow in [self outgoingFrom:nodeId]) {
		if ([self.flowPlaces objectForKey:flow.elementId] != nil) {
			[flows addObject:flow];
		}
	}
	return flows;
}

/* The link catch events a link throw event goes on at, in its scope. */
- (NSArray<WFEvent *> *)catchesOf:(WFEvent *)thrower
{
	NSMutableArray *catches = [NSMutableArray array];
	NSString *owner = [self.owners objectForKey:thrower.elementId];
	for (WFFlowNode *node in [self nodesOf:[self.scopeDefinitions objectForKey:owner]]) {
		if ([self node:node is:WFEventKindIntermediateCatch] && [self triggerOf:node] == WFEventTriggerLink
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
	} else if (place.kind == WFPlaceScope) {
		/* A scope running: what follows it, its boundary events, its event
		 * subprocesses. */
		for (WFEvent *boundary in [self.boundaries objectForKey:place.nodeId]) {
			[nodeIds addObject:boundary.elementId];
		}
		for (WFSubProcess *eventSub in [self.eventSubs objectForKey:place.nodeId]) {
			WFEvent *start = [self startOf:eventSub];
			if (start != nil) {
				[nodeIds addObject:start.elementId];
			}
			[after addObject:[self.scopePlaces objectForKey:eventSub.elementId]];
		}
		if (![self.inlined containsObject:place.nodeId]) {
			[nodeIds removeObject:place.nodeId];
		}
	} else if (place.kind == WFPlaceFlow || place.kind == WFPlaceReady) {
		WFFlowNode *node = [self nodeWithId:place.nodeId];
		NSNumber *active = [self.activePlaces objectForKey:place.nodeId];
		if (active != nil) {
			return @[active];
		}
		if ([self.inlined containsObject:place.nodeId]) {
			[after addObject:[self.scopePlaces objectForKey:place.nodeId]];
			for (NSArray *beginning in [self beginningsOf:[self.scopeDefinitions objectForKey:place.nodeId]]) {
				for (WFFlowNode *first in beginning) {
					[after addObject:[self.readyPlaces objectForKey:first.elementId]];
				}
			}
			return after;
		}
		if ([self node:node is:WFEventKindIntermediateThrow] && [self triggerOf:node] == WFEventTriggerLink) {
			[nodeIds removeAllObjects];
			for (WFEvent *catch in [self catchesOf:(WFEvent *)node]) {
				[nodeIds addObject:catch.elementId];
			}
		}
	} else if (place.kind == WFPlaceMessage) {
		/* A message starts its process at its message start events. */
		[nodeIds removeAllObjects];
		for (NSString *receiver in [self.startedPlaces allKeys]) {
			if ([[self.receives objectForKey:receiver] containsObject:@(index)]) {
				[nodeIds addObject:receiver];
			}
		}
	} else {
		return after;
	}
	for (NSString *nodeId in nodeIds) {
		for (WFSequenceFlow *flow in [self flowsOutOf:nodeId]) {
			[after addObject:[self.flowPlaces objectForKey:flow.elementId]];
		}
		[after addObjectsFromArray:[self.sends objectForKey:nodeId] ?: @[]];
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
		for (WFSequenceFlow *flow in [self incomingTo:node.elementId]) {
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
	copy.messagesOverflow = step.messagesOverflow;
	copy.ran = [step.ran mutableCopy];
	return copy;
}

- (uint8_t)count:(NSUInteger)place in:(NSData *)counts
{
	return ((const uint8_t *)[counts bytes])[place];
}

- (void)set:(NSUInteger)place to:(uint8_t)value in:(WFStep *)step
{
	((uint8_t *)[step.counts mutableBytes])[place] = value;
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
	WFPlace *at = [self.places objectAtIndex:place];
	if (at.kind == WFPlaceMessage) {
		if (bytes[place] >= 2 && step.messagesOverflow == nil) {
			step.messagesOverflow = at.messageFlowId;
		}
	} else if (bytes[place] > 0 && step.overflow == nil) {
		step.overflow = at.kind == WFPlaceFlow ? at.flow.elementId : at.nodeId;
	}
	if (bytes[place] < 2) {
		bytes[place]++;
	}
}

/* Everything in the scope cleared: its tokens, its inner scopes, and what
 * has happened in this run of it; not the scope's own running. */
- (void)clear:(NSString *)scopeId in:(WFStep *)step
{
	uint8_t *bytes = [step.counts mutableBytes];
	for (NSUInteger index = 0; index < [self.places count]; index++) {
		WFPlace *place = [self.places objectAtIndex:index];
		if (place.owner != nil && [self scope:place.owner isWithin:scopeId]) {
			bytes[index] = 0;
		}
	}
}

/* Whether the scope holds no token. */
- (BOOL)isEmpty:(NSString *)scopeId in:(NSData *)counts
{
	for (NSUInteger index = 0; index < [self.places count]; index++) {
		WFPlace *place = [self.places objectAtIndex:index];
		if (WFHoldsTokens(place.kind) && place.owner != nil && [self count:index in:counts] > 0
		    && [self scope:place.owner isWithin:scopeId]) {
			return NO;
		}
	}
	return YES;
}

/* The message places a receiver waits on that hold a message. */
- (NSArray<NSNumber *> *)messagesFor:(NSString *)nodeId in:(NSData *)counts
{
	NSMutableArray *present = [NSMutableArray array];
	for (NSNumber *place in [self.receives objectForKey:nodeId]) {
		if ([self count:[place unsignedIntegerValue] in:counts] > 0) {
			[present addObject:place];
		}
	}
	return present;
}

/* A node's run sends its messages. */
- (void)send:(NSString *)nodeId in:(WFStep *)step
{
	for (NSNumber *place in [self.sends objectForKey:nodeId]) {
		[self put:[place unsignedIntegerValue] in:step];
	}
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
 * a link throw's catch events. */
- (NSArray<WFStep *> *)leave:(WFFlowNode *)node from:(WFStep *)step
{
	if ([self node:node is:WFEventKindIntermediateThrow] && [self triggerOf:node] == WFEventTriggerLink) {
		NSMutableArray *steps = [NSMutableArray array];
		for (WFEvent *catch in [self catchesOf:(WFEvent *)node]) {
			WFStep *next = [self copyStep:step];
			[next.ran addObject:catch.elementId];
			[steps addObjectsFromArray:[self leave:catch from:next]];
		}
		return steps;
	}
	[self send:node.elementId in:step];
	NSMutableArray *steps = [NSMutableArray array];
	BOOL waitsForEvents = [node isKindOfClass:[WFGateway class]] && [(WFGateway *)node kind] == WFGatewayKindEventBased;
	for (NSArray *way in [self waysOutOf:node]) {
		WFStep *next = [self copyStep:step];
		for (WFSequenceFlow *flow in way) {
			[self put:[[self.flowPlaces objectForKey:flow.elementId] unsignedIntegerValue] in:next];
		}
		/* An event-based gateway goes to a message it waits for only once
		 * the message has come. */
		WFSequenceFlow *flow = [way firstObject];
		if (waitsForEvents && flow != nil && [self.receives objectForKey:flow.targetId] != nil
		    && [[self messagesFor:flow.targetId in:next.counts] count] == 0) {
			continue;
		}
		[steps addObject:next];
	}
	return steps;
}

/* An inlined subprocess entered: running, what happened in its last run
 * forgotten, and a token at each node of one of its beginnings. */
- (NSArray<WFStep *> *)enter:(NSString *)scopeId from:(WFStep *)step
{
	[self clear:scopeId in:step];
	[self put:[[self.scopePlaces objectForKey:scopeId] unsignedIntegerValue] in:step];
	NSArray *beginnings = [self beginningsOf:[self.scopeDefinitions objectForKey:scopeId]];
	if ([beginnings count] == 0) {
		return @[step];
	}
	NSMutableArray *steps = [NSMutableArray array];
	for (NSArray *beginning in beginnings) {
		WFStep *next = [self copyStep:step];
		for (WFFlowNode *node in beginning) {
			[self put:[[self.readyPlaces objectForKey:node.elementId] unsignedIntegerValue] in:next];
		}
		[steps addObject:next];
	}
	return steps;
}

/* An event subprocess started in its scope: an interrupting one ends what
 * else runs there first. */
- (NSArray<WFStep *> *)startEventSub:(WFSubProcess *)eventSub from:(WFStep *)step
{
	NSString *scopeId = [self.owners objectForKey:eventSub.elementId];
	WFEvent *start = [self startOf:eventSub];
	if (start.isInterrupting) {
		[self clear:scopeId in:step];
	}
	[self set:[[self.triggeredPlaces objectForKey:eventSub.elementId] unsignedIntegerValue] to:1 in:step];
	[self clear:eventSub.elementId in:step];
	[self put:[[self.scopePlaces objectForKey:eventSub.elementId] unsignedIntegerValue] in:step];
	[step.ran addObject:eventSub.elementId];
	[step.ran addObject:start.elementId];
	return [self leave:start from:step];
}

/* An inlined subprocess, or a one-step activity, ended by its boundary
 * event: it no longer runs, and the event goes on. */
- (NSArray<WFStep *> *)interrupt:(NSString *)hostId by:(WFEvent *)boundary from:(WFStep *)step
{
	if ([self.inlined containsObject:hostId]) {
		[self clear:hostId in:step];
		[self set:[[self.scopePlaces objectForKey:hostId] unsignedIntegerValue] to:0 in:step];
	}
	for (WFEvent *other in [self.boundaries objectForKey:hostId]) {
		NSNumber *fired = [self.firedPlaces objectForKey:other.elementId];
		if (fired != nil) {
			[self set:[fired unsignedIntegerValue] to:0 in:step];
		}
	}
	return [self leave:boundary from:step];
}

/* An error or cancel end event's catchers: the nearest scope out from it
 * with an event subprocess for errors, or an inlined subprocess with a
 * boundary event for it. None: it ends as a plain end event does. */
- (NSArray<WFStep *> *)throwFrom:(WFEvent *)thrower step:(WFStep *)step
{
	BOOL cancel = thrower.trigger == WFEventTriggerCancel;
	for (NSString *scopeId = [self.owners objectForKey:thrower.elementId]; scopeId != nil;
	     scopeId = [self.parents objectForKey:scopeId]) {
		NSMutableArray *steps = [NSMutableArray array];
		if (!cancel) {
			for (WFSubProcess *eventSub in [self.eventSubs objectForKey:scopeId]) {
				if ([self startOf:eventSub].trigger == WFEventTriggerError
				    && ![eventSub.elementId isEqualToString:[self.owners objectForKey:thrower.elementId]]) {
					WFStep *next = [self copyStep:step];
					[self clear:scopeId in:next];
					[steps addObjectsFromArray:[self startEventSub:eventSub from:next]];
				}
			}
		}
		if ([self.inlined containsObject:scopeId]) {
			for (WFEvent *boundary in [self.boundaries objectForKey:scopeId]) {
				if (boundary.trigger == (cancel ? WFEventTriggerCancel : WFEventTriggerError)) {
					WFStep *next = [self copyStep:step];
					[next.ran addObject:boundary.elementId];
					[steps addObjectsFromArray:[self interrupt:scopeId by:boundary from:next]];
				}
			}
		}
		if ([steps count] > 0) {
			return steps;
		}
	}
	return @[step];
}

/* A node reached: an inlined subprocess is entered; an activity with
 * boundary events starts running; an end event ends; anything else goes
 * on at once. */
- (NSArray<WFStep *> *)arrive:(WFFlowNode *)node from:(WFStep *)step
{
	if ([self.inlined containsObject:node.elementId]) {
		return [self enter:node.elementId from:step];
	}
	NSNumber *active = [self.activePlaces objectForKey:node.elementId];
	if (active != nil) {
		[self put:[active unsignedIntegerValue] in:step];
		return @[step];
	}
	if ([self node:node is:WFEventKindEnd]) {
		NSUInteger ended = [[self.endedPlaces objectForKey:node.elementId] unsignedIntegerValue];
		if ([self count:ended in:step.counts] > 0) {
			step.endedTwice = YES;
		}
		[self set:ended to:1 in:step];
		[self send:node.elementId in:step];
		WFEventTrigger trigger = [(WFEvent *)node trigger];
		if (trigger == WFEventTriggerError || trigger == WFEventTriggerCancel) {
			return [self throwFrom:(WFEvent *)node step:step];
		}
		if (trigger == WFEventTriggerTerminate) {
			/* Its scope's other tokens end; what has happened stays. */
			NSString *scopeId = [self.owners objectForKey:node.elementId];
			uint8_t *bytes = [step.counts mutableBytes];
			for (NSUInteger index = 0; index < [self.places count]; index++) {
				WFPlace *place = [self.places objectAtIndex:index];
				if (WFHoldsTokens(place.kind) && place.owner != nil && [self scope:place.owner isWithin:scopeId]) {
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
	NSMutableIndexSet *waiting = [NSMutableIndexSet indexSet];
	for (WFSequenceFlow *flow in [self incomingTo:gateway.elementId]) {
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
			if ((WFHoldsTokens(feeder.kind) || feeder.kind == WFPlaceMessage) && [self count:feed in:counts] > 0) {
				mayFire = NO;
				*innerStop = YES;
			}
		}];
		*stop = !mayFire;
	}];
	return mayFire;
}

/* Whether an event that waits for its trigger -- a boundary event, an
 * event subprocess's start -- may come now: a message only once it has
 * come; within an inlined scope, an error only from something there that
 * may throw one; a cancel only from a cancel end event. */
- (BOOL)mayCome:(WFEvent *)event in:(NSData *)counts within:(NSString *)scopeId
{
	if (event.trigger == WFEventTriggerCancel) {
		return NO;
	}
	if (event.trigger == WFEventTriggerError && scopeId != nil) {
		return [self mayThrowIn:scopeId];
	}
	if ([self.receives objectForKey:event.elementId] != nil) {
		return [[self messagesFor:event.elementId in:counts] count] > 0;
	}
	return YES;
}

/* An event that came: the message it waits for taken. */
- (void)takeMessageOf:(WFEvent *)event in:(WFStep *)step
{
	NSArray *messages = [self messagesFor:event.elementId in:step.counts];
	if ([messages count] > 0) {
		[self take:[[messages firstObject] unsignedIntegerValue] in:step];
	}
}

/* A host's boundary events firing: an interrupting one instead of the
 * host going on, a non-interrupting one once in its run, beside it. */
- (NSArray<WFStep *> *)boundaryStepsOf:(NSString *)hostId in:(NSData *)counts ended:(WFStep *)ended
{
	NSMutableArray *steps = [NSMutableArray array];
	NSString *within = [self.inlined containsObject:hostId] ? hostId : nil;
	for (WFEvent *boundary in [self.boundaries objectForKey:hostId]) {
		if (![self mayCome:boundary in:counts within:within]) {
			continue;
		}
		NSNumber *fired = [self.firedPlaces objectForKey:boundary.elementId];
		if (fired == nil) {
			WFStep *step = [self stepFrom:ended.counts element:boundary.elementId];
			[self takeMessageOf:boundary in:step];
			[steps addObjectsFromArray:[self interrupt:hostId by:boundary from:step]];
		} else if ([self count:[fired unsignedIntegerValue] in:counts] == 0) {
			WFStep *step = [self stepFrom:counts element:boundary.elementId];
			[self set:[fired unsignedIntegerValue] to:1 in:step];
			[self takeMessageOf:boundary in:step];
			[steps addObjectsFromArray:[self arrive:boundary from:step]];
		}
	}
	return steps;
}

/* What a running scope may do: end, when nothing is left in it (a loop
 * may run it again); have a boundary event fire; start an event
 * subprocess. */
- (NSArray<WFStep *> *)scopeSteps:(NSString *)scopeId index:(NSUInteger)index in:(NSData *)counts
{
	NSMutableArray *steps = [NSMutableArray array];
	BOOL inlined = [self.inlined containsObject:scopeId];
	if ([self isEmpty:scopeId in:counts]) {
		WFStep *done = [self stepFrom:counts element:scopeId];
		[done.ran removeAllObjects];
		[self clear:scopeId in:done];
		[self set:index to:0 in:done];
		if (!inlined) {
			[steps addObject:done];
			return steps;
		}
		WFSubProcess *subprocess = (WFSubProcess *)[self nodeWithId:scopeId];
		for (WFEvent *boundary in [self.boundaries objectForKey:scopeId]) {
			NSNumber *fired = [self.firedPlaces objectForKey:boundary.elementId];
			if (fired != nil) {
				[self set:[fired unsignedIntegerValue] to:0 in:done];
			}
		}
		if (subprocess.multiInstance != nil) {
			[steps addObjectsFromArray:[self enter:scopeId from:[self copyStep:done]]];
		}
		[steps addObjectsFromArray:[self leave:subprocess from:done]];
		return steps;
	}
	if (inlined) {
		WFStep *ended = [self stepFrom:counts element:scopeId];
		[self set:index to:0 in:ended];
		[steps addObjectsFromArray:[self boundaryStepsOf:scopeId in:counts ended:ended]];
	}
	for (WFSubProcess *eventSub in [self.eventSubs objectForKey:scopeId]) {
		NSUInteger triggered = [[self.triggeredPlaces objectForKey:eventSub.elementId] unsignedIntegerValue];
		WFEvent *start = [self startOf:eventSub];
		if ([self count:triggered in:counts] > 0 || ![self mayCome:start in:counts within:scopeId]) {
			continue;
		}
		WFStep *step = [self stepFrom:counts element:start.elementId];
		[step.ran removeAllObjects];
		[self takeMessageOf:start in:step];
		[steps addObjectsFromArray:[self startEventSub:eventSub from:step]];
	}
	return steps;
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
		WFFlowNode *node = [self nodeWithId:place.nodeId];
		if (place.kind == WFPlaceScope) {
			[steps addObjectsFromArray:[self scopeSteps:place.nodeId index:index in:counts]];
			continue;
		}
		if (place.kind == WFPlaceActive) {
			/* It completes, or one of its boundary events fires. */
			WFStep *done = [self stepFrom:counts element:node.elementId];
			[self take:index in:done];
			for (WFEvent *boundary in [self.boundaries objectForKey:node.elementId]) {
				NSNumber *fired = [self.firedPlaces objectForKey:boundary.elementId];
				if (fired != nil) {
					[self set:[fired unsignedIntegerValue] to:0 in:done];
				}
			}
			[steps addObjectsFromArray:[self boundaryStepsOf:node.elementId in:counts ended:done]];
			[steps addObjectsFromArray:[self leave:node from:done]];
			continue;
		}
		if (place.kind == WFPlaceMessage) {
			/* A message starts a process at a message start event, each
			 * start once: an instance at a time, so only while the process
			 * runs no other -- a message for a busy one waits. */
			for (NSString *receiver in [[self.startedPlaces allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
				NSUInteger started = [[self.startedPlaces objectForKey:receiver] unsignedIntegerValue];
				NSString *root = [self.owners objectForKey:receiver];
				NSUInteger running = [[self.scopePlaces objectForKey:root] unsignedIntegerValue];
				if ([self count:started in:counts] > 0 || [self count:running in:counts] > 0
				    || ![[self.receives objectForKey:receiver] containsObject:@(index)]) {
					continue;
				}
				WFStep *step = [self stepFrom:counts element:receiver];
				[self take:index in:step];
				[self set:started to:1 in:step];
				[self clear:root in:step];
				[self put:running in:step];
				[steps addObjectsFromArray:[self leave:[self nodeWithId:receiver] from:step]];
			}
			continue;
		}
		if (place.kind != WFPlaceFlow && place.kind != WFPlaceReady) {
			continue;
		}
		if ([self.receives objectForKey:node.elementId] != nil) {
			/* A receiver takes a message, when one has come. */
			for (NSNumber *message in [self messagesFor:node.elementId in:counts]) {
				WFStep *step = [self stepFrom:counts element:node.elementId];
				[self take:index in:step];
				[self take:[message unsignedIntegerValue] in:step];
				[steps addObjectsFromArray:[self arrive:node from:step]];
			}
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
				for (WFSequenceFlow *flow in [self incomingTo:gateway.elementId]) {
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
		if (WFHoldsTokens([[self.places objectAtIndex:index] kind]) && [self count:index in:counts] > 0) {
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

/* Where a state's tokens are, an id for each: the flows, the activities
 * running, the messages on their way. */
- (NSArray<NSString *> *)tokensIn:(NSData *)counts
{
	NSMutableArray *tokens = [NSMutableArray array];
	for (NSUInteger index = 0; index < [self.places count]; index++) {
		WFPlace *place = [self.places objectAtIndex:index];
		if (place.kind != WFPlaceFlow && place.kind != WFPlaceReady && place.kind != WFPlaceActive
		    && place.kind != WFPlaceMessage) {
			continue;
		}
		for (uint8_t n = 0; n < [self count:index in:counts]; n++) {
			[tokens addObject:place.kind == WFPlaceFlow ? place.flow.elementId
			                  : place.kind == WFPlaceMessage ? place.messageFlowId : place.nodeId];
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
		uint8_t *bytes = [counts mutableBytes];
		for (WFFlowNode *node in beginning) {
			bytes[[[self.readyPlaces objectForKey:node.elementId] unsignedIntegerValue]] = 1;
			bytes[[[self.scopePlaces objectForKey:[self.owners objectForKey:node.elementId]] unsignedIntegerValue]] = 1;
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
				[self say:step.overflow trace:[self statesTo:(NSInteger)at then:step] format:@"two tokens can be on "
					@"it at once, so what follows it runs twice (after %@); a parallel split's branches meet at a "
					@"parallel join, not an exclusive merge", [self traceTo:(NSInteger)at]];
				continue;
			}
			if (step.messagesOverflow != nil) {
				state.cut = YES;
				[self say:step.messagesOverflow trace:[self statesTo:(NSInteger)at then:step] format:@"more than two "
					@"of its messages can be waiting at once (after %@); what follows is not checked",
					[self traceTo:(NSInteger)at]];
				continue;
			}
			if (step.endedTwice) {
				state.cut = YES;
				[self say:step.elementId trace:[self statesTo:(NSInteger)at then:step] format:@"is reached twice in "
					@"one instance (after %@); the branches that reach it are better joined first",
					[self traceTo:(NSInteger)at]];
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
		if ((place.kind == WFPlaceFlow || place.kind == WFPlaceReady || place.kind == WFPlaceActive)
		    && [self count:index in:counts] > 0 && ![waiting containsObject:place.nodeId]) {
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
		if (state.cut || ([self isEnd:state.counts] && [state.next count] == 0)) {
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
	/* Ended with a message no one took: no token left, and none can start
	 * a process. */
	for (NSUInteger index = 0; index < count; index++) {
		WFReached *state = [self.reached objectAtIndex:index];
		if (state.cut || ![self isEnd:state.counts] || [state.next count] > 0) {
			continue;
		}
		for (NSUInteger place = 0; place < [self.places count]; place++) {
			WFPlace *message = [self.places objectAtIndex:place];
			if (message.kind == WFPlaceMessage && [self count:place in:state.counts] > 0) {
				[self say:message.messageFlowId trace:[self statesTo:(NSInteger)index then:nil] format:@"its message "
					@"is sent but never received: everything has ended (after %@)", [self traceTo:(NSInteger)index]];
			}
		}
	}
	BOOL stuck = NO;
	for (NSUInteger index = 0; index < count; index++) {
		WFReached *state = [self.reached objectAtIndex:index];
		if ([canEnd containsIndex:index] || [state.next count] > 0) {
			continue;
		}
		stuck = YES;
		for (NSString *nodeId in [self waitingIn:state.counts]) {
			WFFlowNode *node = [self nodeWithId:nodeId];
			NSArray *trace = [self statesTo:(NSInteger)index then:nil];
			if ([node isKindOfClass:[WFGateway class]] && [(WFGateway *)node kind] == WFGatewayKindParallel) {
				[self say:nodeId trace:trace format:@"waits for ever for a flow no token comes down (after %@); a "
					@"parallel join closes a parallel split, an exclusive merge an exclusive one",
					[self traceTo:(NSInteger)index]];
			} else if ([self.receives objectForKey:nodeId] != nil) {
				[self say:nodeId trace:trace format:@"waits for ever for a message that is not sent (after %@)",
					[self traceTo:(NSInteger)index]];
			} else {
				[self say:nodeId trace:trace format:@"a token stops here and the instance cannot end (after %@)",
					[self traceTo:(NSInteger)index]];
			}
		}
	}
	if (!stuck) {
		for (NSUInteger index = 0; index < count; index++) {
			if (![canEnd containsIndex:index]) {
				[self say:self.scopeId trace:[self statesTo:(NSInteger)index then:nil] format:@"can go on for ever "
					@"without ending (after %@); a way out of its loop lets it end", [self traceTo:(NSInteger)index]];
				break;
			}
		}
	}
	[self judgeDeadElements];
}

/* Dead elements: those a path from a beginning reaches but no run does;
 * what no path reaches is the structure advice's. */
- (void)judgeDeadElements
{
	NSMutableSet *onAPath = [NSMutableSet set];
	NSMutableArray *walk = [NSMutableArray array];
	for (NSArray *beginning in [self beginnings]) {
		for (WFFlowNode *node in beginning) {
			[walk addObject:[self.readyPlaces objectForKey:node.elementId]];
			[walk addObject:[self.scopePlaces objectForKey:[self.owners objectForKey:node.elementId]]];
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
		if (place.kind == WFPlaceActive || place.kind == WFPlaceScope) {
			for (WFEvent *boundary in [self.boundaries objectForKey:place.nodeId]) {
				[onAPath addObject:boundary.elementId];
			}
		}
		WFFlowNode *node = [self nodeWithId:place.nodeId];
		if ([self node:node is:WFEventKindIntermediateThrow] && [self triggerOf:node] == WFEventTriggerLink) {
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

+ (void)explore:(NSArray<WFProcessDefinition *> *)roots ids:(NSArray<NSString *> *)rootIds
           into:(NSMutableArray *)findings
{
	WFScopeSoundness *soundness = [[WFScopeSoundness alloc] init];
	soundness.roots = roots;
	soundness.rootIds = rootIds;
	soundness.scopeId = [rootIds firstObject];
	soundness.findings = findings;
	soundness.said = [NSMutableSet set];
	[soundness buildPlaces];
	[soundness explore];
	[soundness judge];
}

/* The subprocesses an exploration takes as one step -- parallel
 * multi-instance ones, and those in an ad-hoc subprocess -- each explored
 * on its own. */
+ (void)checkStepsIn:(WFProcessDefinition *)scope adHoc:(BOOL)adHoc into:(NSMutableArray *)findings
{
	for (NSString *nodeId in [[scope.nodes allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		WFFlowNode *node = [scope.nodes objectForKey:nodeId];
		if (![node isKindOfClass:[WFSubProcess class]]) {
			continue;
		}
		WFSubProcess *subprocess = (WFSubProcess *)node;
		BOOL alone = !subprocess.adHoc && !subprocess.triggeredByEvent
			&& (adHoc || ![WFScopeSoundness inlines:subprocess]);
		if (alone) {
			[self explore:@[subprocess.innerDefinition] ids:@[nodeId] into:findings];
		}
		[self checkStepsIn:subprocess.innerDefinition adHoc:subprocess.adHoc into:findings];
	}
}

+ (NSArray<NSError *> *)findingsOn:(WFProcessDefinition *)definition
{
	return [self findingsOnProcesses:@[definition]];
}

/* Each process's group: the ids of those message flows join it to. */
+ (NSDictionary<NSString *, NSSet<NSString *> *> *)groupsOf:(NSArray<WFProcessDefinition *> *)definitions
{
	NSMutableDictionary *group = [NSMutableDictionary dictionary];
	for (WFProcessDefinition *definition in definitions) {
		[group setObject:[NSMutableSet setWithObject:definition.processId] forKey:definition.processId];
	}
	for (WFProcessDefinition *definition in definitions) {
		for (WFMessageFlow *message in definition.messageFlows) {
			NSMutableSet *from = [group objectForKey:definition.processId];
			NSMutableSet *to = message.targetProcessKey != nil ? [group objectForKey:message.targetProcessKey] : nil;
			if (to == nil || to == from) {
				continue;
			}
			[from unionSet:to];
			for (NSString *processId in to) {
				[group setObject:from forKey:processId];
			}
		}
	}
	return group;
}

+ (NSArray<NSError *> *)findingsOnProcesses:(NSArray<WFProcessDefinition *> *)definitions
{
	/* The processes that message flows join, each group explored together. */
	NSDictionary *group = [self groupsOf:definitions];
	NSMutableArray *findings = [NSMutableArray array];
	NSMutableSet *explored = [NSMutableSet set];
	for (WFProcessDefinition *definition in definitions) {
		NSSet *members = [group objectForKey:definition.processId];
		if (![explored containsObject:definition.processId]) {
			NSMutableArray *roots = [NSMutableArray array], *ids = [NSMutableArray array];
			for (WFProcessDefinition *member in definitions) {
				if ([members containsObject:member.processId] && !member.adHoc) {
					[roots addObject:member];
					[ids addObject:member.processId];
				}
			}
			[explored unionSet:members];
			if ([roots count] > 0) {
				[self explore:roots ids:ids into:findings];
			}
		}
		[self checkStepsIn:definition adHoc:definition.adHoc into:findings];
	}
	return findings;
}

/* Whether the element is a node or a flow of the scope, or of a
 * subprocess in it. */
+ (BOOL)scope:(WFProcessDefinition *)scope has:(NSString *)elementId
{
	if ([scope.nodes objectForKey:elementId] != nil || [scope.flows objectForKey:elementId] != nil) {
		return YES;
	}
	for (WFFlowNode *node in [scope.nodes allValues]) {
		if ([node isKindOfClass:[WFSubProcess class]]
		    && [self scope:[(WFSubProcess *)node innerDefinition] has:elementId]) {
			return YES;
		}
	}
	return NO;
}

+ (NSArray<WFTraceStep *> *)traceToTokens:(NSDictionary<NSString *, NSNumber *> *)tokens
                              inProcesses:(NSArray<WFProcessDefinition *> *)definitions
                                    error:(NSError **)error
{
	/* The processes the tokens are in, with those message flows join them
	 * to. */
	NSDictionary *group = [self groupsOf:definitions];
	NSMutableSet *named = [NSMutableSet set];
	for (WFProcessDefinition *definition in definitions) {
		for (NSString *elementId in tokens) {
			if ([self scope:definition has:elementId]
			    || [[definition.messageFlows valueForKey:@"flowId"] containsObject:elementId]) {
				[named unionSet:[group objectForKey:definition.processId]];
			}
		}
	}
	NSMutableArray *roots = [NSMutableArray array];
	for (WFProcessDefinition *definition in definitions) {
		if ([named containsObject:definition.processId] && !definition.adHoc) {
			[roots addObject:definition];
		}
	}
	WFScopeSoundness *soundness = [[WFScopeSoundness alloc] init];
	soundness.roots = roots;
	soundness.rootIds = [roots valueForKey:@"processId"];
	soundness.scopeId = [soundness.rootIds firstObject];
	soundness.findings = [NSMutableArray array];
	soundness.said = [NSMutableSet set];
	[soundness buildPlaces];
	NSMutableSet *known = [NSMutableSet set];
	for (WFPlace *place in soundness.places) {
		if (place.kind == WFPlaceFlow || place.kind == WFPlaceReady || place.kind == WFPlaceActive
		    || place.kind == WFPlaceMessage) {
			[known addObject:place.kind == WFPlaceFlow ? place.flow.elementId
			                 : place.kind == WFPlaceMessage ? place.messageFlowId : place.nodeId];
		}
	}
	for (NSString *elementId in [[tokens allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		if (![known containsObject:elementId]) {
			if (error != NULL) {
				*error = [NSError errorWithDomain:WFErrorDomain code:WFErrorUnknownElement userInfo:@{
					NSLocalizedDescriptionKey: [NSString stringWithFormat:
						@"%@: no token can be there: not a sequence flow, an activity or a message flow explored",
						elementId],
					WFErrorElementIdKey: elementId }];
			}
			return nil;
		}
	}
	[soundness explore];
	/* Breadth first: the first found is reached in the fewest steps. */
	for (NSUInteger at = 0; at < [soundness.reached count]; at++) {
		NSCountedSet *where = [[NSCountedSet alloc] initWithArray:[soundness tokensIn:[soundness.reached[at] counts]]];
		BOOL matches = YES;
		for (NSString *elementId in tokens) {
			matches = matches && [where countForObject:elementId] == [[tokens objectForKey:elementId] unsignedIntegerValue];
		}
		if (matches) {
			if (error != NULL) {
				*error = nil;
			}
			return [soundness statesTo:(NSInteger)at then:nil];
		}
	}
	if (error != NULL) {
		*error = !soundness.tooMany ? nil : [NSError errorWithDomain:WFErrorDomain code:WFErrorInvalidState
			userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:
				@"more than %lu states; not every run was explored", (unsigned long)[self stateLimit]] }];
	}
	return nil;
}

@end
