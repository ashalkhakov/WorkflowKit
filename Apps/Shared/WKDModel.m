#import "WKDModelPriv.h"
#import "WKDXML.h"

@implementation WKDModelElement

- (instancetype)init
{
	if ((self = [super init])) {
		/* Its settings as an element without them has them. */
		for (WKDSetting *setting in [WKDSetting settingsOf:self]) {
			[self setValue:[setting emptyValue] forKey:setting.key];
		}
	}
	return self;
}

- (void)changed
{
	[self.model.changedElements addObject:self];
}

- (void)willChange
{
	[self.model.journal willChange:self];
	[self changed];
}

/* The keys of its state, for the journal. */
+ (NSArray<NSString *> *)journalKeys
{
	/* Its carrier and diagram elements, and where they were, are the
	 * writer's to keep, not the element's state. */
	NSMutableArray *keys = [NSMutableArray arrayWithObjects:@"elementId", @"name", nil];
	[keys addObjectsFromArray:[[WKDSetting settingsOfClass:self] valueForKey:@"key"]];
	return keys;
}

- (NSDictionary *)journalState
{
	NSMutableDictionary *state = [NSMutableDictionary dictionary];
	for (NSString *key in [[self class] journalKeys]) {
		id value = [self valueForKey:key];
		/* Lists by their contents as they are now. */
		if ([value isKindOfClass:[NSMutableArray class]]) {
			value = [value copy];
		}
		[state setObject:value ?: [NSNull null] forKey:key];
	}
	return state;
}

- (void)restoreJournalState:(NSDictionary *)state
{
	for (NSString *key in [[self class] journalKeys]) {
		id value = [state objectForKey:key];
		if (value == [NSNull null]) {
			value = nil;
		}
		if ([key hasSuffix:@"List"]) {
			value = [value mutableCopy] ?: [NSMutableArray array];
		}
		[self setValue:value forKey:key];
	}
}

- (id)setting:(NSString *)key
{
	return [self valueForKey:key];
}

- (void)setSetting:(NSString *)key to:(id)value
{
	if ([value isKindOfClass:[NSString class]] && [value length] == 0) {
		value = nil;
	}
	/* A table is never nil: none is an empty one. */
	if (value == nil && [[self valueForKey:key] isKindOfClass:[NSArray class]]) {
		value = @[];
	}
	[self willChange];
	[self setValue:value forKey:key];
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), self.elementId];
}

@end

@implementation WKDNode

- (WKDElementType *)elementType
{
	return [WKDElementType named:_type];
}

- (BOOL)isContainer
{
	return self.elementType.isContainer;
}

- (instancetype)init
{
	if ((self = [super init])) {
		_childList = [NSMutableArray array];
		_attachedList = [NSMutableArray array];
		_incomingList = [NSMutableArray array];
		_outgoingList = [NSMutableArray array];
		_interrupting = YES;
	}
	return self;
}

+ (NSArray<NSString *> *)journalKeys
{
	return [[super journalKeys] arrayByAddingObjectsFromArray:@[
		@"type", @"kind", @"bounds", @"hasBounds", @"labelBounds", @"eventDefinition", @"interrupting",
		@"eventSubProcess", @"parent", @"process", @"host", @"defaultFlow", @"lane",
		@"childList", @"attachedList", @"incomingList", @"outgoingList" ]];
}

- (NSArray<WKDNode *> *)children { return [_childList copy]; }
- (NSArray<WKDNode *> *)attached { return [_attachedList copy]; }
- (NSArray<WKDFlow *> *)incoming { return [_incomingList copy]; }
- (NSArray<WKDFlow *> *)outgoing { return [_outgoingList copy]; }


- (void)collectInto:(NSMutableSet *)ids
{
	if ([ids containsObject:self.elementId]) {
		return;
	}
	[ids addObject:self.elementId];
	for (WKDNode *other in [self.children arrayByAddingObjectsFromArray:self.attached]) {
		[other collectInto:ids];
	}
}

- (BOOL)isSplit
{
	if (self.kind != WKDShapeGateway) {
		return NO;
	}
	NSUInteger branches = 0;
	for (WKDFlow *flow in self.outgoing) {
		branches += flow.isSequenceFlow;
	}
	return branches > 1;
}

- (NSSet<NSString *> *)idsGoingWithIt
{
	NSMutableSet *ids = [NSMutableSet set];
	[self collectInto:ids];
	return ids;
}

- (NSString *)refusalToFlowTo:(WKDNode *)target except:(NSString *)flowId
{
	WKDNode *scope = self.host != nil ? self.host.parent : self.parent;
	if (target == nil || self.kind == WKDShapeArtifact || target.kind == WKDShapeArtifact) {
		return @"Sequence flows join flow nodes.";
	}
	if (self == target) {
		return @"A flow cannot go back into the node it leaves.";
	}
	if ([self.type isEqualToString:@"endEvent"]) {
		return @"Nothing flows out of an end event.";
	}
	if ([target.type isEqualToString:@"startEvent"] || [target.type isEqualToString:@"boundaryEvent"]) {
		return @"Nothing flows into a start or boundary event.";
	}
	if (scope != target.parent || self.process != target.process) {
		return @"A flow stays within its process or subprocess.";
	}
	for (WKDFlow *flow in self.outgoing) {
		if (flow.isSequenceFlow && flow.target == target && ![flow.elementId isEqualToString:flowId ?: @""]) {
			return @"The two are joined already.";
		}
	}
	return nil;
}

- (NSString *)implementation
{
	if ([self.camundaType isEqualToString:@"external"]) {
		return @"external";
	}
	return self.delegateClass != nil ? @"class" : self.delegateExpression != nil ? @"expression" : @"";
}

- (void)setSetting:(NSString *)key to:(id)value
{
	if ([key isEqualToString:@"implementation"]) {
		[self willChange];
		NSDictionary *kept = @{ @"external": @[ @"camundaType", @"topic" ], @"class": @[ @"delegateClass" ],
		                        @"expression": @[ @"delegateExpression" ] };
		for (NSString *other in @[ @"camundaType", @"topic", @"delegateClass", @"delegateExpression" ]) {
			if (![[kept objectForKey:value] containsObject:other]) {
				[self setValue:nil forKey:other];
			}
		}
		if ([value isEqualToString:@"external"]) {
			[self setValue:@"external" forKey:@"camundaType"];
		}
		return;
	}
	[super setSetting:key to:value];
	/* What a loop of another kind held goes with it. */
	if ([key isEqualToString:@"loop"]) {
		NSString *kept = [@[ @"parallel", @"sequential" ] containsObject:self.loop ?: @""] ? @"multiInstanceLoopCharacteristics"
			: [self.loop isEqualToString:@"standard"] ? @"standardLoopCharacteristics" : nil;
		for (WKDSetting *setting in [WKDSetting settingsOf:self]) {
			if ([setting.holder hasSuffix:@"LoopCharacteristics"] && ![setting.holder isEqualToString:kept]) {
				[self setValue:[setting emptyValue] forKey:setting.key];
			}
		}
	}
	/* A call activity calls a process or a case. */
	if ([key isEqualToString:@"calledElement"] && self.calledElement != nil) {
		[self setValue:nil forKey:@"caseRef"];
	} else if ([key isEqualToString:@"caseRef"] && self.caseRef != nil) {
		[self setValue:nil forKey:@"calledElement"];
	}
}

- (NSString *)embeddedForm
{
	NSString *prefix = @"embedded:deployment:";
	NSString *key = self.formKey;
	NSString *name = [key hasPrefix:prefix] ? [key substringFromIndex:[prefix length]] : nil;
	return [name length] > 0 ? name : nil;
}

- (BOOL)decidesByExpression
{
	NSString *ref = [self decisionRef];
	return [ref hasPrefix:@"${"] || [ref hasPrefix:@"#{"] || [ref hasPrefix:@"="];
}

- (NSString *)decisionKey
{
	NSString *ref = [self decisionRef];
	return [ref length] > 0 && ![self decidesByExpression] ? ref : nil;
}
@end

@implementation WKDFlow

+ (NSArray<NSString *> *)journalKeys
{
	return [[super journalKeys] arrayByAddingObjectsFromArray:@[
		@"source", @"target", @"sourcePool", @"targetPool", @"isAssociation", @"isMessageFlow",
		@"waypoints", @"labelBounds" ]];
}

- (BOOL)hasCondition
{
	return self.condition != nil;
}

- (BOOL)isSequenceFlow
{
	return !self.isAssociation && !self.isMessageFlow;
}

- (NSString *)sourceId
{
	return self.source.elementId ?: self.sourcePool.elementId;
}

- (NSString *)targetId
{
	return self.target.elementId ?: self.targetPool.elementId;
}

static NSRect
WKDEndBounds(WKDNode *node, WKDLane *pool)
{
	if (node != nil) {
		return node.hasBounds ? node.bounds : NSZeroRect;
	}
	return pool.hasBounds ? pool.bounds : NSZeroRect;
}

- (NSRect)sourceBounds
{
	return WKDEndBounds(self.source, self.sourcePool);
}

- (NSRect)targetBounds
{
	return WKDEndBounds(self.target, self.targetPool);
}

- (BOOL)endsHaveBounds
{
	return (self.source != nil ? self.source.hasBounds : self.sourcePool.hasBounds)
		&& (self.target != nil ? self.target.hasBounds : self.targetPool.hasBounds);
}

- (BOOL)isDefault
{
	return self.source != nil && self.source.defaultFlow == self;
}


- (BOOL)isDirected
{
	NSString *direction = WKDAttribute(self.element, @"associationDirection");
	return self.isAssociation && direction != nil && ![direction isEqualToString:@"None"];
}

@end


NSPoint
WKDEdgeTowards(NSRect rect, NSPoint point)
{
	NSPoint centre = NSMakePoint(NSMidX(rect), NSMidY(rect));
	double dx = point.x - centre.x, dy = point.y - centre.y;
	if (dx == 0 && dy == 0) {
		return centre;
	}
	double sx = dx != 0 ? (NSWidth(rect) / 2) / fabs(dx) : INFINITY;
	double sy = dy != 0 ? (NSHeight(rect) / 2) / fabs(dy) : INFINITY;
	double s = MIN(sx, sy);
	return NSMakePoint(round(centre.x + dx * s), round(centre.y + dy * s));
}

@implementation WKDDataAssociation

+ (NSArray<NSString *> *)journalKeys
{
	return [[super journalKeys] arrayByAddingObjectsFromArray:@[ @"source", @"target", @"waypoints", @"isDrawn",
	                                                             @"propertyId" ]];
}

- (BOOL)isInput
{
	return [@[ @"dataObjectReference", @"dataStoreReference" ] containsObject:self.source.type ?: @""];
}

- (NSArray<NSValue *> *)routeFrom:(NSRect)source to:(NSRect)target
{
	NSArray *points = self.waypoints;
	if ([points count] >= 2) {
		NSRect near = NSInsetRect(source, -4, -4), farEnd = NSInsetRect(target, -4, -4);
		if (NSPointInRect([[points firstObject] pointValue], near)
		    && NSPointInRect([[points lastObject] pointValue], farEnd)) {
			return points;
		}
	}
	NSPoint from = WKDEdgeTowards(source, NSMakePoint(NSMidX(target), NSMidY(target)));
	NSPoint to = WKDEdgeTowards(target, NSMakePoint(NSMidX(source), NSMidY(source)));
	return @[ [NSValue valueWithPoint:from], [NSValue valueWithPoint:to] ];
}

@end

@implementation WKDLane

- (BOOL)isBlackBox
{
	return self.isPool && self.process == nil;
}

- (instancetype)init
{
	if ((self = [super init])) {
		_nodeList = [NSMutableArray array];
		_children = @[];
		_otherIds = @[];
	}
	return self;
}

+ (NSArray<NSString *> *)journalKeys
{
	return [[super journalKeys] arrayByAddingObjectsFromArray:@[
		@"bounds", @"hasBounds", @"isPool", @"process", @"horizontal", @"parent", @"depth", @"children", @"nodeList",
		@"otherIds" ]];
}

- (NSArray<WKDNode *> *)nodes { return [_nodeList copy]; }

- (NSArray<NSString *> *)flowNodeIds
{
	NSMutableArray *ids = [[_nodeList valueForKey:@"elementId"] mutableCopy];
	[ids addObjectsFromArray:_otherIds];
	return ids;
}

@end

@implementation WKDDefinition

+ (NSArray<NSString *> *)journalKeys
{
	return [[super journalKeys] arrayByAddingObject:@"kind"];
}

@end

@implementation WKDProcess

- (instancetype)init
{
	if ((self = [super init])) {
		_topLanes = @[];
	}
	return self;
}

+ (NSArray<NSString *> *)journalKeys
{
	return [[super journalKeys] arrayByAddingObject:@"topLanes"];
}

@end

@implementation WKDModel

+ (instancetype)modelOfDocument:(NSXMLDocument *)document
{
	WKDModel *model = [[self alloc] init];
	return [model readDocument:document] ? model : nil;
}

- (instancetype)init
{
	if ((self = [super init])) {
		_nodeList = [NSMutableArray array];
		_flowList = [NSMutableArray array];
		_nodesById = [NSMutableDictionary dictionary];
		_flowsById = [NSMutableDictionary dictionary];
		_lanesById = [NSMutableDictionary dictionary];
		_processList = @[];
		_processesById = [NSMutableDictionary dictionary];
		_definitionList = @[];
		_associationList = [NSMutableArray array];
		_changedElements = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
		_deletedElements = [NSMutableArray array];
		_lanes = @[];
		_pools = @[];
		_journal = [[WKDJournal alloc] initWithModel:self];
	}
	return self;
}

- (NSArray<WKDNode *> *)nodes { return [_nodeList copy]; }
- (NSArray<WKDFlow *> *)flows { return [_flowList copy]; }

- (NSArray<WKDNode *> *)topNodes
{
	NSMutableArray *top = [NSMutableArray array];
	for (WKDNode *node in _nodeList) {
		if (node.parent == nil && node.host == nil) {
			[top addObject:node];
		}
	}
	return top;
}

- (WKDNode *)nodeWithId:(NSString *)elementId
{
	return elementId != nil ? [_nodesById objectForKey:elementId] : nil;
}

- (WKDFlow *)flowWithId:(NSString *)elementId
{
	return elementId != nil ? [_flowsById objectForKey:elementId] : nil;
}

- (WKDProcess *)processWithId:(NSString *)elementId
{
	return elementId != nil ? [_processesById objectForKey:elementId] : nil;
}

- (BOOL)takesId:(NSString *)elementId
{
	if (elementId == nil) {
		return NO;
	}
	if ([self nodeWithId:elementId] != nil || [self flowWithId:elementId] != nil || [self laneWithId:elementId] != nil
	    || [self processWithId:elementId] != nil || [self definitionWithId:elementId] != nil
	    || [self dataAssociationWithId:elementId] != nil || [self documentHasId:elementId]) {
		return YES;
	}
	for (WKDLane *pool in self.pools) {
		if ([pool.elementId isEqualToString:elementId]) {
			return YES;
		}
	}
	for (WKDDataAssociation *association in self.associationList) {
		if ([association.propertyId isEqualToString:elementId]) {
			return YES;
		}
	}
	for (WKDNode *node in self.nodeList) {
		if ([node.dataObjectRef isEqualToString:elementId]) {
			return YES;
		}
	}
	return NO;
}

- (WKDDefinition *)definitionWithId:(NSString *)elementId
{
	for (WKDDefinition *definition in _definitionList) {
		if ([definition.elementId isEqualToString:elementId]) {
			return definition;
		}
	}
	return nil;
}

- (WKDLane *)laneWithId:(NSString *)elementId
{
	return elementId != nil ? [_lanesById objectForKey:elementId] : nil;
}

- (NSArray<WKDDataAssociation *> *)dataAssociations
{
	return [_associationList copy];
}

- (WKDDataAssociation *)dataAssociationWithId:(NSString *)elementId
{
	for (WKDDataAssociation *association in self.dataAssociations) {
		if (elementId != nil && [association.elementId isEqualToString:elementId]) {
			return association;
		}
	}
	return nil;
}

static BOOL
WKDIsDataReference(WKDNode *node)
{
	return [node.type isEqualToString:@"dataObjectReference"] || [node.type isEqualToString:@"dataStoreReference"];
}

- (NSString *)refusalOfDataAssociationFrom:(WKDNode *)source to:(WKDNode *)target
{
	BOOL input = WKDIsDataReference(source);
	WKDNode *reference = input ? source : target, *node = input ? target : source;
	if (node == nil || reference == nil || !WKDIsDataReference(reference) || WKDIsDataReference(node)
	    || (node.kind != WKDShapeActivity && node.kind != WKDShapeEvent)) {
		return @"Data goes between a data object or store and an activity or event.";
	}
	if (node.kind == WKDShapeEvent) {
		BOOL catches = [@[ @"startEvent", @"intermediateCatchEvent", @"boundaryEvent" ] containsObject:node.type];
		if (input && catches) {
			return @"A catch event writes data; it reads none.";
		}
		if (!input && !catches) {
			return @"A throw or end event reads data; it writes none.";
		}
	}
	if (node.process != reference.process) {
		return @"Data goes within its process.";
	}
	for (WKDDataAssociation *association in self.dataAssociations) {
		if (association.source == source && association.target == target) {
			return @"The two are joined already.";
		}
	}
	return nil;
}

- (WKDDataAssociation *)makeDataAssociationFrom:(WKDNode *)source to:(WKDNode *)target elementId:(NSString *)elementId
                                    propertyId:(NSString *)propertyId
{
	[self.journal willChangeModel];
	WKDDataAssociation *association = [[WKDDataAssociation alloc] init];
	association.model = self;
	association.elementId = elementId;
	association.source = source;
	association.target = target;
	association.waypoints = @[];
	association.propertyId = WKDIsDataReference(source) ? propertyId : nil;
	association.isDrawn = self.plane != nil;
	[association willChange];
	[self.associationList addObject:association];
	[self rerouteDataAssociation:association];
	return association;
}

- (void)removeDataAssociation:(WKDDataAssociation *)association
{
	if (![self containsElement:association]) {
		return;
	}
	[self.journal willChangeModel];
	[association willChange];
	[self.associationList removeObjectIdenticalTo:association];
	[self.deletedElements addObject:association];
}

- (void)rerouteDataAssociation:(WKDDataAssociation *)association
{
	if (!association.isDrawn || !association.source.hasBounds || !association.target.hasBounds) {
		return;
	}
	[association willChange];
	association.waypoints = @[];
	association.waypoints = [association routeFrom:association.source.bounds to:association.target.bounds];
}

- (NSArray<WKDFlow *> *)flowsOf:(WKDNode *)node
{
	return [node.incomingList arrayByAddingObjectsFromArray:node.outgoingList] ?: @[];
}

- (NSArray<WKDNode *> *)nodesIn:(WKDNode *)container
{
	return container != nil ? container.children : self.topNodes;
}

- (NSArray<WKDNode *> *)topNodesOfProcess:(WKDProcess *)process
{
	NSMutableArray *top = [NSMutableArray array];
	for (WKDNode *node in _nodeList) {
		if (node.parent == nil && node.host == nil && node.process == process) {
			[top addObject:node];
		}
	}
	return top;
}

- (WKDLane *)poolOfProcess:(WKDProcess *)process
{
	for (WKDLane *pool in _pools) {
		if (process != nil && pool.process == process) {
			return pool;
		}
	}
	return nil;
}

- (WKDLane *)pool
{
	return [self poolOfProcess:_process];
}

- (NSArray<WKDLane *> *)otherPools
{
	WKDLane *own = self.pool;
	NSMutableArray *others = [NSMutableArray array];
	for (WKDLane *pool in _pools) {
		if (pool != own) {
			[others addObject:pool];
		}
	}
	return others;
}

- (NSArray<WKDLane *> *)lanesOfProcess:(WKDProcess *)process
{
	NSMutableArray *lanes = [NSMutableArray array];
	for (WKDLane *lane in _lanes) {
		if (lane.process == process) {
			[lanes addObject:lane];
		}
	}
	return lanes;
}

- (WKDLane *)laneOf:(WKDNode *)node
{
	return node.lane;
}

- (NSArray<WKDLane *> *)leafLanes
{
	NSMutableArray *leaves = [NSMutableArray array];
	for (WKDLane *lane in _lanes) {
		if ([lane.children count] == 0) {
			[leaves addObject:lane];
		}
	}
	return leaves;
}

- (BOOL)needsLayout
{
	for (WKDNode *node in _nodeList) {
		if (!node.hasBounds) {
			return YES;
		}
	}
	return NO;
}

- (NSRect)contentBounds
{
	NSRect bounds = NSZeroRect;
	for (WKDNode *node in _nodeList) {
		if (node.hasBounds) {
			bounds = NSIsEmptyRect(bounds) ? node.bounds : NSUnionRect(bounds, node.bounds);
		}
	}
	NSMutableArray *bands = [NSMutableArray arrayWithArray:_lanes];
	[bands addObjectsFromArray:_pools];
	for (WKDLane *lane in bands) {
		if (lane.hasBounds) {
			bounds = NSIsEmptyRect(bounds) ? lane.bounds : NSUnionRect(bounds, lane.bounds);
		}
	}
	/* Flows routed around what they join. */
	for (WKDFlow *flow in _flowList) {
		for (NSValue *value in flow.waypoints) {
			NSRect point = NSMakeRect([value pointValue].x, [value pointValue].y, 1, 1);
			bounds = NSIsEmptyRect(bounds) ? point : NSUnionRect(bounds, point);
		}
	}
	return bounds;
}

- (NSString *)refusalOfMessageFlowFrom:(WKDModelElement *)source to:(WKDModelElement *)target
                                except:(NSString *)flowId
{
	WKDNode *from = [source isKindOfClass:[WKDNode class]] ? (WKDNode *)source : nil;
	WKDNode *to = [target isKindOfClass:[WKDNode class]] ? (WKDNode *)target : nil;
	WKDLane *fromPool = [source isKindOfClass:[WKDLane class]] && ((WKDLane *)source).isPool ? (WKDLane *)source : nil;
	WKDLane *toPool = [target isKindOfClass:[WKDLane class]] && ((WKDLane *)target).isPool ? (WKDLane *)target : nil;
	if ((from == nil && fromPool == nil) || (to == nil && toPool == nil)
	    || from.kind == WKDShapeArtifact || to.kind == WKDShapeArtifact) {
		return @"Message flows join flow nodes and pools.";
	}
	WKDLane *sourceSide = fromPool ?: [self poolOfProcess:from.process];
	WKDLane *targetSide = toPool ?: [self poolOfProcess:to.process];
	if ((from != nil && to != nil && from.process == to.process) || (sourceSide != nil && sourceSide == targetSide)) {
		return @"A message flow goes between pools, not within one.";
	}
	NSArray *silent = @[ @"startEvent", @"intermediateCatchEvent", @"boundaryEvent" ];
	if (from.kind == WKDShapeGateway || [silent containsObject:from.type ?: @""]) {
		return @"Gateways and catching events send no messages.";
	}
	NSArray *deaf = @[ @"endEvent", @"intermediateThrowEvent" ];
	if (to.kind == WKDShapeGateway || [deaf containsObject:to.type ?: @""]) {
		return @"Gateways and throwing events receive no messages.";
	}
	for (WKDFlow *flow in _flowList) {
		if (flow.isMessageFlow && ![flow.elementId isEqualToString:flowId ?: @""]
		    && [flow.sourceId isEqualToString:source.elementId] && [flow.targetId isEqualToString:target.elementId]) {
			return @"The two are joined already.";
		}
	}
	return nil;
}

#pragma mark Changes

- (BOOL)hasChanges
{
	return [_changedElements count] > 0 || [_deletedElements count] > 0;
}

- (void)write
{
	if ([self hasChanges]) {
		[self writeChanges];
	}
}

- (void)markEverythingChanged
{
	for (WKDNode *node in _nodeList) {
		[_changedElements addObject:node];
	}
	for (WKDFlow *flow in _flowList) {
		[_changedElements addObject:flow];
	}
	for (WKDLane *lane in _lanes) {
		[_changedElements addObject:lane];
	}
	for (WKDLane *pool in _pools) {
		[_changedElements addObject:pool];
	}
	for (WKDProcess *process in _processList) {
		[_changedElements addObject:process];
	}
	for (WKDDefinition *definition in _definitionList) {
		[_changedElements addObject:definition];
	}
	for (WKDDataAssociation *association in _associationList) {
		[_changedElements addObject:association];
	}
}

#pragma mark The journal

- (NSDictionary *)journalState
{
	return @{
		@"nodeList": [self.nodeList copy], @"flowList": [self.flowList copy],
		@"nodesById": [self.nodesById copy], @"flowsById": [self.flowsById copy], @"lanesById": [self.lanesById copy],
		@"pools": self.pools, @"lanes": self.lanes,
		@"processList": self.processList, @"processesById": [self.processesById copy],
		@"definitionList": self.definitionList, @"associationList": [self.associationList copy],
		@"collaborationId": self.collaborationId ?: [NSNull null],
	};
}

- (void)journalDidRestore:(NSArray<id<WKDJournalElement>> *)elements
{
	for (WKDModelElement *element in elements) {
		if ([self containsElement:element]) {
			[self.changedElements addObject:element];
			if ([element isKindOfClass:[WKDNode class]]) {
				((WKDNode *)element).flowsChanged = YES;
			}
		} else if (element.element != nil && [self.deletedElements indexOfObjectIdenticalTo:element] == NSNotFound) {
			[self.deletedElements addObject:element];
		}
	}
}

- (void)restoreJournalState:(NSDictionary *)state
{
	self.nodeList = [[state objectForKey:@"nodeList"] mutableCopy];
	self.flowList = [[state objectForKey:@"flowList"] mutableCopy];
	self.nodesById = [[state objectForKey:@"nodesById"] mutableCopy];
	self.flowsById = [[state objectForKey:@"flowsById"] mutableCopy];
	self.lanesById = [[state objectForKey:@"lanesById"] mutableCopy];
	self.pools = [state objectForKey:@"pools"];
	self.lanes = [state objectForKey:@"lanes"];
	self.processList = [state objectForKey:@"processList"];
	self.processesById = [[state objectForKey:@"processesById"] mutableCopy];
	self.definitionList = [state objectForKey:@"definitionList"];
	self.associationList = [[state objectForKey:@"associationList"] mutableCopy];
	id collaborationId = [state objectForKey:@"collaborationId"];
	self.collaborationId = collaborationId != [NSNull null] ? collaborationId : nil;
}

- (BOOL)containsElement:(WKDModelElement *)element
{
	if ([element isKindOfClass:[WKDNode class]]) {
		return [self.nodesById objectForKey:element.elementId] == element;
	}
	if ([element isKindOfClass:[WKDFlow class]]) {
		return [self.flowsById objectForKey:element.elementId] == element;
	}
	if ([element isKindOfClass:[WKDProcess class]]) {
		return [self.processesById objectForKey:element.elementId] == element;
	}
	if ([element isKindOfClass:[WKDDefinition class]]) {
		return [self.definitionList indexOfObjectIdenticalTo:(WKDDefinition *)element] != NSNotFound;
	}
	if ([element isKindOfClass:[WKDDataAssociation class]]) {
		return [self.associationList indexOfObjectIdenticalTo:(WKDDataAssociation *)element] != NSNotFound;
	}
	return [element isKindOfClass:[WKDLane class]]
		&& ([self.lanesById objectForKey:element.elementId] == element
		    || [self.pools indexOfObjectIdenticalTo:(WKDLane *)element] != NSNotFound);
}

#pragma mark Making and removing

- (WKDNode *)makeNodeOfType:(NSString *)type elementId:(NSString *)elementId in:(WKDNode *)container
{
	return [self makeNodeOfType:type elementId:elementId in:container process:nil];
}

- (WKDNode *)makeNodeOfType:(NSString *)type elementId:(NSString *)elementId in:(WKDNode *)container
                    process:(WKDProcess *)process
{
	[self.journal willChangeModel];
	WKDNode *node = [[WKDNode alloc] init];
	node.model = self;
	node.elementId = elementId;
	node.type = type;
	node.kind = [WKDElementType named:type].kind;
	node.process = container != nil ? container.process : process ?: self.process;
	[node willChange];
	if (container != nil) {
		[container willChange];
		[container.childList addObject:node];
		node.parent = container;
	}
	/* Containers before what they contain: after the container's last
	 * descendant, else at the end. */
	NSUInteger index = [self.nodeList count];
	if (container != nil) {
		NSUInteger at = [self.nodeList indexOfObjectIdenticalTo:container];
		index = at + 1;
		while (index < [self.nodeList count] && [self node:[self.nodeList objectAtIndex:index] isIn:container]) {
			index++;
		}
	}
	[self.nodeList insertObject:node atIndex:index];
	[self.nodesById setObject:node forKey:elementId];
	return node;
}

- (BOOL)node:(WKDNode *)node isIn:(WKDNode *)container
{
	for (WKDNode *up = node.parent ?: node.host.parent; up != nil; up = up.parent) {
		if (up == container) {
			return YES;
		}
	}
	return NO;
}

- (WKDFlow *)makeFlowFrom:(WKDNode *)source to:(WKDNode *)target elementId:(NSString *)elementId
              association:(BOOL)association
{
	[self.journal willChangeModel];
	WKDFlow *flow = [[WKDFlow alloc] init];
	flow.model = self;
	flow.elementId = elementId;
	flow.isAssociation = association;
	flow.waypoints = @[];
	[flow willChange];
	[self setSource:source ofFlow:flow];
	[self setTarget:target ofFlow:flow];
	[self.flowList addObject:flow];
	[self.flowsById setObject:flow forKey:elementId];
	return flow;
}

- (WKDFlow *)makeMessageFlowFrom:(WKDNode *)source pool:(WKDLane *)sourcePool
                              to:(WKDNode *)target pool:(WKDLane *)targetPool elementId:(NSString *)elementId
{
	[self.journal willChangeModel];
	WKDFlow *flow = [[WKDFlow alloc] init];
	flow.model = self;
	flow.elementId = elementId;
	flow.isMessageFlow = YES;
	flow.waypoints = @[];
	[flow willChange];
	if (source != nil) {
		[self setSource:source ofFlow:flow];
	}
	flow.sourcePool = source == nil ? sourcePool : nil;
	if (target != nil) {
		[self setTarget:target ofFlow:flow];
	}
	flow.targetPool = target == nil ? targetPool : nil;
	[self.flowList addObject:flow];
	[self.flowsById setObject:flow forKey:elementId];
	return flow;
}

- (void)renameElement:(WKDModelElement *)element to:(NSString *)elementId
{
	NSString *old = element.elementId;
	NSMutableDictionary *byId = nil;
	if ([element isKindOfClass:[WKDNode class]]) {
		byId = self.nodesById;
	} else if ([element isKindOfClass:[WKDFlow class]]) {
		byId = self.flowsById;
	} else if ([element isKindOfClass:[WKDLane class]]) {
		byId = self.lanesById;
	} else if ([element isKindOfClass:[WKDProcess class]]) {
		byId = self.processesById;
	}
	if (![self containsElement:element] || old == nil || [old isEqualToString:elementId]) {
		return;
	}
	[self.journal willChangeModel];
	[element willChange];
	if ([byId objectForKey:old] == element) {
		[byId removeObjectForKey:old];
		[byId setObject:element forKey:elementId];
	}
	element.elementId = elementId;
	/* What names it in a setting names it still; what links to it writes
	 * its new id. */
	NSMutableArray *all = [NSMutableArray arrayWithArray:self.nodeList];
	[all addObjectsFromArray:self.flowList];
	for (WKDModelElement *other in all) {
		NSArray *keys = [[WKDSetting settingsOf:other] valueForKey:@"key"];
		for (NSString *key in @[ @"compensatedActivity", @"messageRef", @"signalRef", @"errorRef", @"escalationRef" ]) {
			if ([keys containsObject:key] && [[other valueForKey:key] isEqual:old]) {
				[other willChange];
				[other setValue:elementId forKey:key];
			}
		}
	}
	NSMutableArray *linked = [NSMutableArray array];
	if ([element isKindOfClass:[WKDNode class]]) {
		WKDNode *node = (WKDNode *)element;
		[linked addObjectsFromArray:node.incomingList];
		[linked addObjectsFromArray:node.outgoingList];
		[linked addObjectsFromArray:node.attachedList];
		for (WKDLane *lane in self.lanes) {
			if ([lane.nodeList indexOfObjectIdenticalTo:node] != NSNotFound) {
				[linked addObject:lane];
			}
		}
		for (WKDDataAssociation *association in self.associationList) {
			if (association.source == node || association.target == node) {
				[linked addObject:association];
			}
		}
	} else if ([element isKindOfClass:[WKDFlow class]]) {
		WKDFlow *flow = (WKDFlow *)element;
		[linked addObjectsFromArray:@[ flow.source ?: (id)[NSNull null], flow.target ?: (id)[NSNull null] ]];
	} else if ([element isKindOfClass:[WKDProcess class]]) {
		[linked addObject:[self poolOfProcess:(WKDProcess *)element] ?: (id)[NSNull null]];
	}
	for (id other in linked) {
		if (other != [NSNull null]) {
			[(WKDModelElement *)other willChange];
		}
	}
}

- (void)removeFlow:(WKDFlow *)flow
{
	if (![self containsElement:flow]) {
		return;
	}
	[self.journal willChangeModel];
	[flow willChange];
	if (flow.source.defaultFlow == flow) {
		[self setDefaultFlow:nil ofNode:flow.source];
	}
	[flow.source willChange];
	[flow.source.outgoingList removeObjectIdenticalTo:flow];
	flow.source.flowsChanged = YES;
	[flow.target willChange];
	[flow.target.incomingList removeObjectIdenticalTo:flow];
	flow.target.flowsChanged = YES;
	[self.flowList removeObjectIdenticalTo:flow];
	[self.flowsById removeObjectForKey:flow.elementId];
	[self.deletedElements addObject:flow];
}

- (void)removeNode:(WKDNode *)node
{
	if (![self containsElement:node]) {
		return;
	}
	for (WKDNode *child in [node.childList copy]) {
		[self removeNode:child];
	}
	for (WKDNode *attached in [node.attachedList copy]) {
		[self removeNode:attached];
	}
	for (WKDFlow *flow in [node.incomingList arrayByAddingObjectsFromArray:node.outgoingList]) {
		[self removeFlow:flow];
	}
	[self.journal willChangeModel];
	[node willChange];
	if (node.parent != nil) {
		[node.parent willChange];
		[node.parent.childList removeObjectIdenticalTo:node];
	}
	if (node.host != nil) {
		[node.host willChange];
		[node.host.attachedList removeObjectIdenticalTo:node];
	}
	if (node.lane != nil) {
		[node.lane willChange];
		[node.lane.nodeList removeObjectIdenticalTo:node];
	}
	[self.nodeList removeObjectIdenticalTo:node];
	[self.nodesById removeObjectForKey:node.elementId];
	[self.deletedElements addObject:node];
}

#pragma mark Links

- (void)setSource:(WKDNode *)source ofFlow:(WKDFlow *)flow
{
	if (flow.source == source) {
		return;
	}
	[flow willChange];
	[flow.source willChange];
	[source willChange];
	[flow.source.outgoingList removeObjectIdenticalTo:flow];
	flow.source.flowsChanged = YES;
	flow.source = source;
	[source.outgoingList addObject:flow];
	source.flowsChanged = YES;
}

- (void)setTarget:(WKDNode *)target ofFlow:(WKDFlow *)flow
{
	if (flow.target == target) {
		return;
	}
	[flow willChange];
	[flow.target willChange];
	[target willChange];
	[flow.target.incomingList removeObjectIdenticalTo:flow];
	flow.target.flowsChanged = YES;
	flow.target = target;
	[target.incomingList addObject:flow];
	target.flowsChanged = YES;
}

- (void)setHost:(WKDNode *)host ofNode:(WKDNode *)node
{
	if (node.host == host) {
		return;
	}
	[node willChange];
	[node.host willChange];
	[host willChange];
	[node.host.attachedList removeObjectIdenticalTo:node];
	node.host = host;
	[host.attachedList addObject:node];
}

- (void)setDefaultFlow:(WKDFlow *)flow ofNode:(WKDNode *)node
{
	if (node.defaultFlow == flow) {
		return;
	}
	[node willChange];
	node.defaultFlow = flow;
}


- (NSString *)definitionOf:(NSString *)local key:(NSString *)key value:(NSString *)value
{
	for (WKDDefinition *definition in self.definitionList) {
		if ([definition.kind isEqualToString:local]
		    && [[key isEqualToString:@"name"] ? definition.name : definition.code isEqualToString:value]) {
			return definition.elementId;
		}
	}
	return nil;
}

- (void)takeElementsOf:(WKDModel *)pasted into:(WKDProcess *)process
{
	[self.journal willChangeModel];
	NSXMLElement *copied = pasted.process.element;
	__block NSUInteger taken = 0;
	/* Each carrier and diagram element out of the fragment, to be adopted
	 * where it goes; one inside another goes with it. */
	void (^take)(WKDModelElement *, NSXMLElement *) = ^(WKDModelElement *element, NSXMLElement *parent) {
		element.model = self;
		if (parent != nil && [element.element parent] == copied) {
			/* In the order they came, after what the process holds. */
			element.carrierIndex = [parent childCount] + taken++;
			[element.element detach];
			element.carrierFrom = pasted.document;
			element.carrierParent = parent;
		} else if ([element.element parent] != nil) {
			element.carrierFrom = pasted.document;
		}
		if (element.diagramElement != nil) {
			[element.diagramElement detach];
			element.diagramFrom = pasted.document;
			element.diagramParent = nil;
			element.diagramIndex = NSNotFound;
		}
		[element willChange];
	};
	/* Definitions before the first process, as modellers put them. */
	NSXMLElement *root = [self.document rootElement];
	NSXMLElement *firstProcess = WKDChild(root, WKDBpmnNamespace, @"process");
	for (WKDDefinition *definition in pasted.definitionList) {
		take(definition, nil);
		[definition.element detach];
		definition.carrierParent = root;
		definition.carrierIndex = firstProcess != nil ? [firstProcess index] : [root childCount];
		self.definitionList = [self.definitionList arrayByAddingObject:definition];
	}
	/* After the process's last node, as the document will have them. */
	NSUInteger order = [self.processList indexOfObjectIdenticalTo:process];
	NSUInteger index = [self.nodeList count];
	for (NSUInteger i = 0; i < [self.nodeList count]; i++) {
		NSUInteger its = [self.processList indexOfObjectIdenticalTo:[self.nodeList objectAtIndex:i].process];
		if (order != NSNotFound && its != NSNotFound && its > order) {
			index = i;
			break;
		}
	}
	for (WKDNode *node in pasted.nodeList) {
		take(node, process.element);
		node.process = process;
		node.lane = nil;
		[self.nodeList insertObject:node atIndex:index++];
		[self.nodesById setObject:node forKey:node.elementId];
	}
	for (WKDFlow *flow in pasted.flowList) {
		take(flow, process.element);
		[self.flowList addObject:flow];
		[self.flowsById setObject:flow forKey:flow.elementId];
	}
	for (WKDDataAssociation *association in pasted.associationList) {
		take(association, nil);
		[self.associationList addObject:association];
	}
}

- (WKDDefinition *)addDefinitionOf:(NSString *)kind elementId:(NSString *)elementId name:(NSString *)name code:(NSString *)code
{
	WKDDefinition *definition = [[WKDDefinition alloc] init];
	definition.model = self;
	definition.kind = kind;
	definition.elementId = elementId;
	definition.name = name;
	[definition setValue:code forKey:@"code"];
	[self.journal willChangeModel];
	self.definitionList = [self.definitionList arrayByAddingObject:definition];
	[definition willChange];
	return definition;
}

- (NSString *)processId
{
	return self.process.elementId;
}

#pragma mark Processes, pools and lanes

- (WKDProcess *)addProcessWithId:(NSString *)elementId
{
	[self.journal willChangeModel];
	WKDProcess *process = [[WKDProcess alloc] init];
	process.model = self;
	process.elementId = elementId;
	[process setValue:@YES forKey:@"isExecutable"];
	[process willChange];
	self.processList = [self.processList arrayByAddingObject:process];
	[self.processesById setObject:process forKey:elementId];
	return process;
}

- (WKDLane *)addPoolWithId:(NSString *)elementId name:(NSString *)name process:(WKDProcess *)process
             collaborationId:(NSString *)collaborationId
{
	[self.journal willChangeModel];
	if (self.collaborationId == nil) {
		self.collaborationId = collaborationId;
	}
	WKDLane *pool = [[WKDLane alloc] init];
	pool.model = self;
	pool.elementId = elementId;
	pool.name = name;
	pool.isPool = YES;
	pool.horizontal = YES;
	pool.process = process;
	pool.children = process.topLanes;
	[pool willChange];
	self.pools = [self.pools arrayByAddingObject:pool];
	[self.lanesById setObject:pool forKey:elementId];
	return pool;
}

/* The lanes in order again: each process's, each lane before those
 * dividing it; each pool divided as its process is. */
- (void)relistLanes
{
	NSMutableArray *all = [NSMutableArray array];
	__block void (^visit)(NSArray<WKDLane *> *);
	__block __weak void (^weakVisit)(NSArray<WKDLane *> *);
	weakVisit = visit = ^(NSArray<WKDLane *> *lanes) {
		for (WKDLane *lane in lanes) {
			[all addObject:lane];
			weakVisit(lane.children);
		}
	};
	for (WKDProcess *process in self.processList) {
		visit(process.topLanes);
		WKDLane *pool = [self poolOfProcess:process];
		if (pool != nil && ![pool.children isEqualToArray:process.topLanes]) {
			[pool willChange];
			pool.children = process.topLanes;
		}
	}
	self.lanes = all;
}

- (WKDLane *)addLaneWithId:(NSString *)elementId to:(WKDProcess *)process parent:(WKDLane *)parent
                   atIndex:(NSUInteger)index
{
	[self.journal willChangeModel];
	WKDLane *lane = [[WKDLane alloc] init];
	lane.model = self;
	lane.elementId = elementId;
	lane.horizontal = YES;
	lane.process = process;
	lane.parent = parent;
	lane.depth = parent != nil ? parent.depth + 1 : 0;
	[lane willChange];
	NSMutableArray *siblings = [(parent != nil ? parent.children : process.topLanes) mutableCopy];
	[siblings insertObject:lane atIndex:MIN(index, [siblings count])];
	if (parent != nil) {
		[parent willChange];
		parent.children = siblings;
	} else {
		[process willChange];
		process.topLanes = siblings;
	}
	[self.lanesById setObject:lane forKey:elementId];
	[self relistLanes];
	return lane;
}

- (void)removeLane:(WKDLane *)lane
{
	if ([self.lanesById objectForKey:lane.elementId] != lane) {
		return;
	}
	[self.journal willChangeModel];
	for (WKDLane *inner in [lane.children copy]) {
		[self removeLane:inner];
	}
	[lane willChange];
	if (lane.parent != nil) {
		[lane.parent willChange];
		lane.parent.children = [lane.parent.children filteredArrayUsingPredicate:
			[NSPredicate predicateWithBlock:^BOOL(id other, NSDictionary *bindings) { return other != lane; }]];
	} else {
		[lane.process willChange];
		lane.process.topLanes = [lane.process.topLanes filteredArrayUsingPredicate:
			[NSPredicate predicateWithBlock:^BOOL(id other, NSDictionary *bindings) { return other != lane; }]];
	}
	/* Its nodes in the lane round it that lists them, else in none. */
	for (WKDNode *node in lane.nodeList) {
		if (node.lane == lane) {
			[node willChange];
			WKDLane *up = lane.parent;
			while (up != nil && [up.nodeList indexOfObjectIdenticalTo:node] == NSNotFound) {
				up = up.parent;
			}
			node.lane = up;
		}
	}
	[self.lanesById removeObjectForKey:lane.elementId];
	[self relistLanes];
	[self.deletedElements addObject:lane];
}

- (void)removePool:(WKDLane *)pool
{
	if ([self.pools indexOfObjectIdenticalTo:pool] == NSNotFound) {
		return;
	}
	[self.journal willChangeModel];
	WKDProcess *process = pool.process;
	for (WKDLane *lane in [process.topLanes copy]) {
		[self removeLane:lane];
	}
	if (process != nil && process != self.process) {
		/* Another process goes with its pool, nodes and all. */
		for (WKDNode *node in [self topNodesOfProcess:process]) {
			[self removeNode:node];
		}
		for (WKDNode *node in [self.nodeList copy]) {
			if (node.process == process) {
				[self removeNode:node];
			}
		}
		for (WKDDataAssociation *association in [self.associationList copy]) {
			if ([self nodeWithId:association.source.elementId] != association.source
			    || [self nodeWithId:association.target.elementId] != association.target) {
				[self removeDataAssociation:association];
			}
		}
		[process willChange];
		self.processList = [self.processList filteredArrayUsingPredicate:
			[NSPredicate predicateWithBlock:^BOOL(id other, NSDictionary *bindings) { return other != process; }]];
		[self.processesById removeObjectForKey:process.elementId];
		[self.deletedElements addObject:process];
	}
	for (WKDFlow *flow in [self.flowList copy]) {
		if (flow.sourcePool == pool || flow.targetPool == pool) {
			[self removeFlow:flow];
		}
	}
	[pool willChange];
	self.pools = [self.pools filteredArrayUsingPredicate:
		[NSPredicate predicateWithBlock:^BOOL(id other, NSDictionary *bindings) { return other != pool; }]];
	if ([self.lanesById objectForKey:pool.elementId] == pool) {
		[self.lanesById removeObjectForKey:pool.elementId];
	}
	[self.deletedElements addObject:pool];
	if ([self.pools count] == 0) {
		/* The collaboration goes, and what it still joins. */
		for (WKDFlow *flow in [self.flowList copy]) {
			if (flow.isMessageFlow) {
				[self removeFlow:flow];
			}
		}
		self.collaborationId = nil;
	}
}

- (void)setNodes:(NSArray<WKDNode *> *)nodes others:(NSArray<NSString *> *)others ofLane:(WKDLane *)lane
{
	NSMutableSet<WKDNode *> *moved = [NSMutableSet setWithArray:lane.nodeList];
	[moved minusSet:[NSSet setWithArray:nodes]];
	for (WKDNode *node in nodes) {
		if ([lane.nodeList indexOfObjectIdenticalTo:node] == NSNotFound) {
			[moved addObject:node];
		}
	}
	[lane willChange];
	lane.nodeList = [nodes mutableCopy];
	lane.otherIds = others;
	/* Each node's lane: the innermost listing it. */
	for (WKDNode *node in moved) {
		WKDLane *innermost = nil;
		for (WKDLane *listing in self.lanes) {
			if ((innermost == nil || listing.depth >= innermost.depth)
			    && [listing.nodeList indexOfObjectIdenticalTo:node] != NSNotFound) {
				innermost = listing;
			}
		}
		if (node.lane != innermost) {
			[node willChange];
			node.lane = innermost;
		}
	}
}

- (void)setBounds:(NSRect)bounds ofLane:(WKDLane *)lane
{
	if (lane.hasBounds && NSEqualRects(lane.bounds, bounds)) {
		return;
	}
	[lane willChange];
	lane.bounds = bounds;
	lane.hasBounds = YES;
}

- (NSSet<NSString *> *)nodeIds
{
	return [NSSet setWithArray:[self.nodes valueForKey:@"elementId"]];
}
@end
