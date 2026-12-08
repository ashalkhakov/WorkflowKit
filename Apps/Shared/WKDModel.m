#import "WKDModelPriv.h"
#import "WKDXML.h"

@implementation WKDModelElement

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
	return @[ @"elementId", @"name" ];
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
		@"eventSubProcess", @"loop", @"parent", @"process", @"host", @"defaultFlow", @"lane",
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

- (NSString *)embeddedForm
{
	NSString *prefix = @"embedded:deployment:";
	NSString *key = WKDQualifiedAttribute(self.model.document, self.element, WKDCamundaNamespace, @"formKey");
	NSString *name = [key hasPrefix:prefix] ? [key substringFromIndex:[prefix length]] : nil;
	return [name length] > 0 ? name : nil;
}

- (NSString *)decisionRef
{
	return WKDQualifiedAttribute(self.model.document, self.element, WKDCamundaNamespace, @"decisionRef");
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
		@"source", @"target", @"sourcePool", @"targetPool", @"isAssociation", @"isMessageFlow", @"hasCondition",
		@"waypoints", @"labelBounds" ]];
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

@interface WKDDataAssociation ()
@property (nonatomic, readwrite, copy) NSString *elementId;
@property (nonatomic, readwrite, weak) WKDNode *source;
@property (nonatomic, readwrite, weak) WKDNode *target;
@property (nonatomic, readwrite, copy) NSArray<NSValue *> *waypoints;
@end

/* Where the line from the rectangle's centre towards the point leaves it. */
static NSPoint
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
		_changedElements = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
		_deletedElements = [NSMutableArray array];
		_lanes = @[];
		_pools = @[];
		_processes = @[];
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

- (WKDLane *)laneWithId:(NSString *)elementId
{
	return elementId != nil ? [_lanesById objectForKey:elementId] : nil;
}

- (NSArray<WKDDataAssociation *> *)dataAssociations
{
	NSMutableDictionary *edges = [NSMutableDictionary dictionary];
	for (NSXMLNode *child in [self.plane children]) {
		if (WKDIs(child, WKDBpmnDINamespace, @"BPMNEdge")) {
			NSString *ref = WKDAttribute((NSXMLElement *)child, @"bpmnElement");
			if (ref != nil && [edges objectForKey:ref] == nil) {
				[edges setObject:child forKey:ref];
			}
		}
	}
	NSMutableArray *associations = [NSMutableArray array];
	for (WKDNode *node in _nodeList) {
		for (NSXMLElement *association in WKDChildren(node.element, WKDBpmnNamespace, nil)) {
			BOOL input = [[association localName] isEqualToString:@"dataInputAssociation"];
			if (!input && ![[association localName] isEqualToString:@"dataOutputAssociation"]) {
				continue;
			}
			/* The reference at its far end: an input's source, an output's
			 * target. */
			NSString *refName = input ? @"sourceRef" : @"targetRef";
			NSString *refId = [[WKDChild(association, WKDBpmnNamespace, refName) stringValue]
				stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
			WKDNode *reference = [self nodeWithId:refId];
			if (reference == nil || node == reference) {
				continue;
			}
			WKDDataAssociation *drawn = [[WKDDataAssociation alloc] init];
			drawn.elementId = WKDAttribute(association, @"id");
			drawn.element = association;
			drawn.edge = [edges objectForKey:drawn.elementId ?: @""];
			drawn.source = input ? reference : node;
			drawn.target = input ? node : reference;
			NSMutableArray *points = [NSMutableArray array];
			for (NSXMLElement *waypoint in WKDChildren([edges objectForKey:drawn.elementId ?: @""], WKDDINamespace,
			                                           @"waypoint")) {
				[points addObject:[NSValue valueWithPoint:NSMakePoint(WKDNumber(waypoint, @"x"),
				                                                      WKDNumber(waypoint, @"y"))]];
			}
			drawn.waypoints = points;
			[associations addObject:drawn];
		}
	}
	return associations;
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

/* Where a child of the local name goes among a flow node's children: after
 * the last of those the schema puts before it. */
static NSUInteger
WKDPlaceFor(NSXMLElement *node, NSString *local)
{
	NSArray *order = @[ @"documentation", @"extensionElements", @"incoming", @"outgoing", @"ioSpecification",
		@"property", @"dataInput", @"dataInputAssociation", @"dataOutput", @"dataOutputAssociation" ];
	NSUInteger limit = [order indexOfObject:local];
	NSUInteger place = 0, index = 0;
	for (NSXMLNode *child in [node children]) {
		index++;
		if ([child kind] == NSXMLElementKind && [[child URI] isEqualToString:WKDBpmnNamespace]
		    && [order indexOfObject:[child localName]] <= limit) {
			place = index;
		}
	}
	return place;
}

- (void)makeDataAssociationFrom:(WKDNode *)source to:(WKDNode *)target elementId:(NSString *)elementId
                     propertyId:(NSString *)propertyId
{
	BOOL input = WKDIsDataReference(source);
	WKDNode *reference = input ? source : target, *node = input ? target : source;
	NSXMLDocument *document = self.document;
	NSString *local = input ? @"dataInputAssociation" : @"dataOutputAssociation";
	NSXMLElement *association = WKDNewElement(document, WKDBpmnNamespace, local);
	[association addAttribute:[NSXMLNode attributeWithName:@"id" stringValue:elementId]];
	if (input) {
		NSXMLElement *property = WKDNewElement(document, WKDBpmnNamespace, @"property");
		[property addAttribute:[NSXMLNode attributeWithName:@"id" stringValue:propertyId]];
		[property addAttribute:[NSXMLNode attributeWithName:@"name" stringValue:@"__targetRef_placeholder"]];
		WKDLogInsert(self.journal, node.element, property, WKDPlaceFor(node.element, @"property"));
		NSXMLElement *sourceRef = WKDNewElement(document, WKDBpmnNamespace, @"sourceRef");
		[sourceRef setStringValue:reference.elementId];
		[association addChild:sourceRef];
	}
	NSXMLElement *targetRef = WKDNewElement(document, WKDBpmnNamespace, @"targetRef");
	[targetRef setStringValue:input ? propertyId : reference.elementId];
	[association addChild:targetRef];
	WKDLogInsert(self.journal, node.element, association, WKDPlaceFor(node.element, local));
	if (self.plane != nil) {
		NSXMLElement *edge = WKDNewElement(document, WKDBpmnDINamespace, @"BPMNEdge");
		[edge addAttribute:[NSXMLNode attributeWithName:@"id" stringValue:[elementId stringByAppendingString:@"_Edge"]]];
		[edge addAttribute:[NSXMLNode attributeWithName:@"bpmnElement" stringValue:elementId]];
		WKDLogAdd(self.journal, self.plane, edge);
		[self rerouteDataAssociation:[self dataAssociationWithId:elementId]];
	}
}

- (void)removeDataAssociation:(WKDDataAssociation *)association
{
	NSXMLElement *node = (NSXMLElement *)[association.element parent];
	if ([[association.element localName] isEqualToString:@"dataInputAssociation"]) {
		NSString *propertyId = [[WKDChild(association.element, WKDBpmnNamespace, @"targetRef") stringValue]
			stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		for (NSXMLElement *property in WKDChildren(node, WKDBpmnNamespace, @"property")) {
			if ([WKDAttribute(property, @"id") isEqualToString:propertyId]
			    && [WKDAttribute(property, @"name") isEqualToString:@"__targetRef_placeholder"]) {
				WKDLogDetach(self.journal, property);
			}
		}
	}
	WKDLogDetach(self.journal, association.element);
	if (association.edge != nil) {
		WKDLogDetach(self.journal, association.edge);
	}
}

- (void)addDataObject:(NSString *)dataObjectId to:(WKDNode *)reference
{
	NSXMLElement *parent = (NSXMLElement *)[reference.element parent];
	NSXMLElement *dataObject = WKDNewElement(self.document, WKDBpmnNamespace, @"dataObject");
	[dataObject addAttribute:[NSXMLNode attributeWithName:@"id" stringValue:dataObjectId]];
	WKDLogInsert(self.journal, parent, dataObject, [reference.element index]);
	WKDLogAttribute(self.journal, reference.element, @"dataObjectRef", dataObjectId);
}

- (void)removeDataObjectsUnreferenced:(NSSet<NSString *> *)dataObjectIds
{
	if ([dataObjectIds count] == 0) {
		return;
	}
	NSMutableSet *named = [NSMutableSet set];
	for (WKDNode *node in self.nodes) {
		NSString *ref = WKDAttribute(node.element, @"dataObjectRef");
		if (ref != nil) {
			[named addObject:ref];
		}
	}
	for (NSXMLElement *process in self.processes ?: @[ self.process ]) {
		NSMutableArray *scopes = [NSMutableArray arrayWithObject:process];
		while ([scopes count] > 0) {
			NSXMLElement *scope = [scopes lastObject];
			[scopes removeLastObject];
			for (NSXMLElement *child in WKDChildren(scope, WKDBpmnNamespace, nil)) {
				NSString *childId = WKDAttribute(child, @"id");
				if ([[child localName] isEqualToString:@"dataObject"] && [dataObjectIds containsObject:childId ?: @""]
				    && ![named containsObject:childId]) {
					WKDLogDetach(self.journal, child);
				} else if ([[child localName] hasSuffix:@"ubProcess"] || [[child localName] isEqualToString:@"transaction"]) {
					[scopes addObject:child];
				}
			}
		}
	}
}

- (void)rerouteDataAssociation:(WKDDataAssociation *)association
{
	if (association.edge == nil || !association.source.hasBounds || !association.target.hasBounds) {
		return;
	}
	association.waypoints = @[];
	for (NSXMLElement *waypoint in WKDChildren(association.edge, WKDDINamespace, @"waypoint")) {
		WKDLogDetach(self.journal, waypoint);
	}
	for (NSValue *point in [association routeFrom:association.source.bounds to:association.target.bounds]) {
		NSXMLElement *waypoint = WKDNewElement(self.document, WKDDINamespace, @"waypoint");
		[waypoint addAttribute:[NSXMLNode attributeWithName:@"x"
		                                        stringValue:[NSString stringWithFormat:@"%.0f", [point pointValue].x]]];
		[waypoint addAttribute:[NSXMLNode attributeWithName:@"y"
		                                        stringValue:[NSString stringWithFormat:@"%.0f", [point pointValue].y]]];
		WKDLogAdd(self.journal, association.edge, waypoint);
	}
}

- (NSArray<WKDFlow *> *)flowsOf:(WKDNode *)node
{
	return [node.incomingList arrayByAddingObjectsFromArray:node.outgoingList] ?: @[];
}

- (NSArray<WKDNode *> *)nodesIn:(WKDNode *)container
{
	return container != nil ? container.children : self.topNodes;
}

- (NSArray<WKDNode *> *)topNodesOfProcess:(NSXMLElement *)process
{
	NSMutableArray *top = [NSMutableArray array];
	for (WKDNode *node in _nodeList) {
		if (node.parent == nil && node.host == nil && node.process == process) {
			[top addObject:node];
		}
	}
	return top;
}

- (WKDLane *)poolOfProcess:(NSXMLElement *)process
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

- (NSArray<WKDLane *> *)lanesOfProcess:(NSXMLElement *)process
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
}

#pragma mark The journal

- (NSDictionary *)journalState
{
	return @{
		@"nodeList": [self.nodeList copy], @"flowList": [self.flowList copy],
		@"nodesById": [self.nodesById copy], @"flowsById": [self.flowsById copy], @"lanesById": [self.lanesById copy],
		@"pools": self.pools, @"lanes": self.lanes, @"processes": self.processes,
		@"collaboration": self.collaboration ?: [NSNull null], @"plane": self.plane ?: [NSNull null],
	};
}

- (void)journalDidRestore
{
	[self.changedElements removeAllObjects];
	[self.deletedElements removeAllObjects];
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
	self.processes = [state objectForKey:@"processes"];
	id collaboration = [state objectForKey:@"collaboration"];
	self.collaboration = collaboration != [NSNull null] ? collaboration : nil;
	id plane = [state objectForKey:@"plane"];
	self.plane = plane != [NSNull null] ? plane : nil;
}

- (BOOL)containsElement:(WKDModelElement *)element
{
	if ([element isKindOfClass:[WKDNode class]]) {
		return [self.nodesById objectForKey:element.elementId] == element;
	}
	if ([element isKindOfClass:[WKDFlow class]]) {
		return [self.flowsById objectForKey:element.elementId] == element;
	}
	return [element isKindOfClass:[WKDLane class]]
		&& ([self.lanesById objectForKey:element.elementId] == element
		    || [self.pools indexOfObjectIdenticalTo:(WKDLane *)element] != NSNotFound);
}

/* By the id the node names, then by identity: a node with an element's
 * id is not its carrier unless it is the very one. */
- (BOOL)carries:(NSXMLNode *)node
{
	if ([node kind] != NSXMLElementKind) {
		return NO;
	}
	NSXMLElement *element = (NSXMLElement *)node;
	NSMutableArray *candidates = [NSMutableArray arrayWithCapacity:2];
	for (NSString *name in @[ @"bpmnElement", @"id" ]) {
		NSString *elementId = WKDAttribute(element, name);
		WKDModelElement *found = elementId == nil ? nil : [self.nodesById objectForKey:elementId]
			?: [self.flowsById objectForKey:elementId] ?: (WKDModelElement *)[self.lanesById objectForKey:elementId];
		if (found != nil) {
			[candidates addObject:found];
		}
	}
	[candidates addObjectsFromArray:self.pools];
	for (WKDModelElement *candidate in candidates) {
		if (candidate.element == element || candidate.diagramElement == element) {
			return YES;
		}
	}
	return NO;
}

#pragma mark Making and removing

- (WKDNode *)makeNodeOfType:(NSString *)type elementId:(NSString *)elementId in:(WKDNode *)container
{
	return [self makeNodeOfType:type elementId:elementId in:container process:nil];
}

- (WKDNode *)makeNodeOfType:(NSString *)type elementId:(NSString *)elementId in:(WKDNode *)container
                    process:(NSXMLElement *)process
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
	NSMutableDictionary *byId = self.lanesById;
	if ([element isKindOfClass:[WKDNode class]]) {
		byId = self.nodesById;
	} else if ([element isKindOfClass:[WKDFlow class]]) {
		byId = self.flowsById;
	}
	if ([byId objectForKey:element.elementId] != element) {
		return;
	}
	[self.journal willChangeModel];
	[element willChange];
	[byId removeObjectForKey:element.elementId];
	element.elementId = elementId;
	[byId setObject:element forKey:elementId];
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
	for (NSXMLElement *definition in WKDChildren([self.document rootElement], WKDBpmnNamespace, local)) {
		if ([WKDAttribute(definition, key) isEqualToString:value]) {
			return WKDAttribute(definition, @"id");
		}
	}
	return nil;
}

- (NSString *)processId
{
	return WKDAttribute(self.process, @"id");
}

- (NSSet<NSString *> *)nodeIds
{
	return [NSSet setWithArray:[self.nodes valueForKey:@"elementId"]];
}
@end
