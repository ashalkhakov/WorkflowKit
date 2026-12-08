#import "WKDModelPriv.h"
#import "WKDXML.h"

static NSRect
WKDReadBounds(NSXMLElement *box)
{
	return NSMakeRect(WKDNumber(box, @"x"), WKDNumber(box, @"y"), WKDNumber(box, @"width"), WKDNumber(box, @"height"));
}

/* A BPMNLabel's bounds; NSZeroRect when the diagram element has none. */
static NSRect
WKDReadLabelBounds(NSXMLElement *diagramElement)
{
	NSXMLElement *label = WKDChild(diagramElement, WKDBpmnDINamespace, @"BPMNLabel");
	NSXMLElement *box = label != nil ? WKDChild(label, WKDDCNamespace, @"Bounds") : nil;
	return box != nil ? WKDReadBounds(box) : NSZeroRect;
}

/* The element's settings, as its XML has them. */
static void
WKDReadSettings(WKDModelElement *modelled)
{
	NSXMLElement *element = modelled.element;
	NSXMLDocument *document = [element rootDocument];
	for (WKDSetting *setting in [WKDSetting settingsOf:modelled]) {
		[modelled setValue:[setting readFrom:element document:document] forKey:setting.key];
	}
}

/* What a node's own element says of it, besides its id, type and links. */
static void
WKDReadNodeValues(WKDNode *node)
{
	NSXMLElement *element = node.element;
	WKDReadSettings(node);
	node.name = [node.type isEqualToString:@"textAnnotation"]
		? [WKDChild(element, WKDBpmnNamespace, @"text") stringValue]
		: WKDAttribute(element, @"name");
	node.eventDefinition = nil;
	NSUInteger definitions = 0;
	for (NSXMLElement *inner in WKDChildren(element, WKDBpmnNamespace, nil)) {
		if ([[inner localName] hasSuffix:@"EventDefinition"]) {
			node.eventDefinition = node.eventDefinition ?: [inner localName];
			definitions += 1;
		}
	}
	node.eventMarker = definitions < 2 ? node.eventDefinition
		: [WKDAttribute(element, @"parallelMultiple") isEqualToString:@"true"] ? @"parallelMultipleEventDefinition"
		: @"multipleEventDefinition";
	NSString *interrupting = WKDAttribute(element, @"cancelActivity") ?: WKDAttribute(element, @"isInterrupting");
	node.interrupting = ![interrupting isEqualToString:@"false"];
	node.eventSubProcess = [WKDAttribute(element, @"triggeredByEvent") isEqualToString:@"true"];
	node.dataState = WKDAttribute(WKDChild(element, WKDBpmnNamespace, @"dataState"), @"name");
}

static void
WKDReadFlowValues(WKDFlow *flow)
{
	flow.name = WKDAttribute(flow.element, @"name");
	WKDReadSettings(flow);
}

@implementation WKDModel (WKDReading)

/* The document's messages, signals, errors and escalations. */
- (NSArray<WKDDefinition *> *)readDefinitions
{
	NSArray *kinds = @[ @"message", @"signal", @"error", @"escalation" ];
	NSMutableArray *definitions = [NSMutableArray array];
	for (NSXMLElement *child in WKDChildren([self.document rootElement], WKDBpmnNamespace, nil)) {
		if ([kinds containsObject:[child localName]]) {
			WKDDefinition *definition = [[WKDDefinition alloc] init];
			definition.model = self;
			definition.element = child;
			definition.kind = [child localName];
			definition.elementId = WKDAttribute(child, @"id");
			definition.name = WKDAttribute(child, @"name");
			WKDReadSettings(definition);
			[definitions addObject:definition];
		}
	}
	return definitions;
}

- (BOOL)readDocument:(NSXMLDocument *)document
{
	self.document = document;
	NSXMLElement *root = [document rootElement];
	NSArray *processes = WKDChildren(root, WKDBpmnNamespace, @"process");
	NSXMLElement *first = nil;
	for (NSXMLElement *process in processes) {
		if ([WKDAttribute(process, @"isExecutable") isEqualToString:@"true"]) {
			first = process;
			break;
		}
	}
	if (first == nil) {
		first = [processes firstObject];
	}
	if (first == nil) {
		return NO;
	}
	/* With a collaboration, the processes its pools name: the first one's
	 * first, then the others' as the pools come. */
	NSXMLElement *collaboration = WKDChild(root, WKDBpmnNamespace, @"collaboration");
	self.collaborationId = collaboration != nil ? WKDAttribute(collaboration, @"id") ?: @"" : nil;
	NSMutableArray *read = [NSMutableArray arrayWithObject:first];
	for (NSXMLElement *participant in WKDChildren(collaboration, WKDBpmnNamespace, @"participant")) {
		NSString *ref = WKDAttribute(participant, @"processRef");
		for (NSXMLElement *process in processes) {
			if (ref != nil && [WKDAttribute(process, @"id") isEqualToString:ref]
			    && [read indexOfObjectIdenticalTo:process] == NSNotFound) {
				[read addObject:process];
			}
		}
	}
	NSMutableArray *processList = [NSMutableArray array];
	for (NSXMLElement *process in read) {
		WKDProcess *modelled = [[WKDProcess alloc] init];
		modelled.model = self;
		modelled.element = process;
		modelled.elementId = WKDAttribute(process, @"id");
		modelled.name = WKDAttribute(process, @"name");
		WKDReadSettings(modelled);
		[processList addObject:modelled];
		if (modelled.elementId != nil) {
			[self.processesById setObject:modelled forKey:modelled.elementId];
		}
	}
	self.processList = processList;
	self.process = [processList firstObject];
	self.definitionList = [self readDefinitions];
	/* The plane that shows the collaboration, else the process, else the
	 * first. */
	NSString *processId = self.process.elementId;
	NSString *collaborationId = self.collaborationId;
	NSArray *planes = WKDDescendants(root, WKDBpmnDINamespace, @"BPMNPlane");
	for (NSXMLElement *plane in planes) {
		NSString *shows = WKDAttribute(plane, @"bpmnElement");
		if (collaborationId != nil && [shows isEqualToString:collaborationId]) {
			self.plane = plane;
			break;
		}
		if ([shows isEqualToString:processId]) {
			self.plane = plane;
		}
	}
	if (self.plane == nil) {
		self.plane = [planes firstObject];
	}
	/* Every diagram element by the id it shows; the first wins, as for
	 * WKDDiagram. */
	NSMutableDictionary *shown = [NSMutableDictionary dictionary];
	for (NSXMLElement *plane in planes) {
		for (NSXMLNode *child in [plane children]) {
			if (WKDIs(child, WKDBpmnDINamespace, @"BPMNShape") || WKDIs(child, WKDBpmnDINamespace, @"BPMNEdge")) {
				NSString *ref = WKDAttribute((NSXMLElement *)child, @"bpmnElement");
				if (ref != nil && [shown objectForKey:ref] == nil) {
					[shown setObject:child forKey:ref];
				}
			}
		}
	}
	NSMutableArray *flowElements = [NSMutableArray array];
	for (WKDProcess *process in self.processList) {
		[self readContainer:process.element parent:nil process:process shown:shown flows:flowElements];
	}
	/* Boundary events once every activity is known. */
	for (WKDNode *node in self.nodeList) {
		WKDNode *host = [self nodeWithId:WKDAttribute(node.element, @"attachedToRef")];
		if (host != nil) {
			node.host = host;
			[host.attachedList addObject:node];
		}
	}
	for (NSXMLElement *element in flowElements) {
		[self readFlow:element shown:shown];
	}
	for (WKDNode *node in self.nodeList) {
		WKDFlow *flow = [self flowWithId:WKDAttribute(node.element, @"default")];
		if (flow != nil && flow.source == node) {
			node.defaultFlow = flow;
		}
	}
	[self readLanes:root shown:shown];
	for (NSXMLElement *element in WKDChildren(collaboration, WKDBpmnNamespace, @"messageFlow")) {
		[self readFlow:element shown:shown];
	}
	[self readDataAssociations:shown];
	return YES;
}

/* Each node's data input and output associations whose far end is a data
 * object or store reference of the model, with their edges. */
- (void)readDataAssociations:(NSDictionary *)shown
{
	for (WKDNode *node in self.nodeList) {
		for (NSXMLElement *element in WKDChildren(node.element, WKDBpmnNamespace, nil)) {
			BOOL input = [[element localName] isEqualToString:@"dataInputAssociation"];
			if (!input && ![[element localName] isEqualToString:@"dataOutputAssociation"]) {
				continue;
			}
			/* The reference at its far end: an input's source, an output's
			 * target. */
			NSCharacterSet *space = [NSCharacterSet whitespaceAndNewlineCharacterSet];
			NSString *refId = [[WKDChild(element, WKDBpmnNamespace, input ? @"sourceRef" : @"targetRef") stringValue]
				stringByTrimmingCharactersInSet:space];
			WKDNode *reference = [self nodeWithId:refId];
			if (reference == nil || node == reference) {
				continue;
			}
			WKDDataAssociation *association = [[WKDDataAssociation alloc] init];
			association.model = self;
			association.element = element;
			association.elementId = WKDAttribute(element, @"id");
			association.source = input ? reference : node;
			association.target = input ? node : reference;
			association.propertyId = input ? [[WKDChild(element, WKDBpmnNamespace, @"targetRef") stringValue]
				stringByTrimmingCharactersInSet:space] : nil;
			NSXMLElement *edge = association.elementId != nil ? [shown objectForKey:association.elementId] : nil;
			association.diagramElement = WKDIs(edge, WKDBpmnDINamespace, @"BPMNEdge") ? edge : nil;
			association.isDrawn = association.diagramElement != nil;
			NSMutableArray *points = [NSMutableArray array];
			for (NSXMLElement *waypoint in WKDChildren(association.diagramElement, WKDDINamespace, @"waypoint")) {
				[points addObject:[NSValue valueWithPoint:NSMakePoint(WKDNumber(waypoint, @"x"), WKDNumber(waypoint, @"y"))]];
			}
			association.waypoints = points;
			WKDReadSettings(association);
			[self.associationList addObject:association];
		}
	}
}

- (void)readContainer:(NSXMLElement *)container
               parent:(WKDNode *)parent
              process:(WKDProcess *)process
                shown:(NSDictionary *)shown
                flows:(NSMutableArray *)flows
{
	for (NSXMLNode *child in [container children]) {
		if (!WKDIs(child, WKDBpmnNamespace, nil)) {
			continue;
		}
		NSXMLElement *element = (NSXMLElement *)child;
		NSString *type = [element localName];
		if ([type isEqualToString:@"sequenceFlow"] || [type isEqualToString:@"association"]) {
			[flows addObject:element];
			continue;
		}
		WKDElementType *elementType = [WKDElementType named:type];
		NSString *elementId = WKDAttribute(element, @"id");
		if (!elementType.isNode || elementId == nil || [self nodeWithId:elementId] != nil) {
			continue;
		}
		WKDNode *node = [[WKDNode alloc] init];
		node.model = self;
		node.element = element;
		node.elementId = elementId;
		node.type = type;
		node.kind = elementType.kind;
		node.parent = parent;
		node.process = process;
		NSXMLElement *shape = [shown objectForKey:elementId];
		if (shape != nil && WKDIs(shape, WKDBpmnDINamespace, @"BPMNShape")) {
			node.diagramElement = shape;
			NSXMLElement *box = WKDChild(shape, WKDDCNamespace, @"Bounds");
			node.hasBounds = box != nil;
			node.bounds = box != nil ? WKDReadBounds(box) : NSZeroRect;
			node.labelBounds = WKDReadLabelBounds(shape);
		}
		WKDReadNodeValues(node);
		[self.nodeList addObject:node];
		[self.nodesById setObject:node forKey:elementId];
		/* Boundary events are their activity's, not their container's
		 * children: they are known once every node is. */
		if (WKDAttribute(element, @"attachedToRef") == nil) {
			[parent.childList addObject:node];
		}
		if (elementType.isContainer) {
			[self readContainer:element parent:node process:process shown:shown flows:flows];
		}
	}
}

- (void)readFlow:(NSXMLElement *)element shown:(NSDictionary *)shown
{
	NSString *elementId = WKDAttribute(element, @"id");
	BOOL message = [[element localName] isEqualToString:@"messageFlow"];
	WKDNode *source = [self nodeWithId:WKDAttribute(element, @"sourceRef")];
	WKDNode *target = [self nodeWithId:WKDAttribute(element, @"targetRef")];
	/* A message flow's end may be a pool. */
	WKDLane *sourcePool = message && source == nil ? [self laneWithId:WKDAttribute(element, @"sourceRef")] : nil;
	WKDLane *targetPool = message && target == nil ? [self laneWithId:WKDAttribute(element, @"targetRef")] : nil;
	if (!sourcePool.isPool) {
		sourcePool = nil;
	}
	if (!targetPool.isPool) {
		targetPool = nil;
	}
	if (elementId == nil || (source == nil && sourcePool == nil) || (target == nil && targetPool == nil)
	    || [self flowWithId:elementId] != nil) {
		return;
	}
	WKDFlow *flow = [[WKDFlow alloc] init];
	flow.model = self;
	flow.element = element;
	flow.elementId = elementId;
	flow.isAssociation = [[element localName] isEqualToString:@"association"];
	flow.isMessageFlow = message;
	WKDReadFlowValues(flow);
	flow.source = source;
	flow.target = target;
	flow.sourcePool = sourcePool;
	flow.targetPool = targetPool;
	[source.outgoingList addObject:flow];
	[target.incomingList addObject:flow];
	NSXMLElement *edge = [shown objectForKey:elementId];
	NSMutableArray *points = [NSMutableArray array];
	if (edge != nil && WKDIs(edge, WKDBpmnDINamespace, @"BPMNEdge")) {
		flow.diagramElement = edge;
		for (NSXMLElement *waypoint in WKDChildren(edge, WKDDINamespace, @"waypoint")) {
			[points addObject:[NSValue valueWithPoint:NSMakePoint(WKDNumber(waypoint, @"x"), WKDNumber(waypoint, @"y"))]];
		}
		flow.labelBounds = WKDReadLabelBounds(edge);
	}
	flow.waypoints = [points count] >= 2 ? points : @[];
	[self.flowList addObject:flow];
	[self.flowsById setObject:flow forKey:elementId];
}

- (WKDLane *)laneFor:(NSXMLElement *)element pool:(BOOL)pool parent:(WKDLane *)parent shown:(NSDictionary *)shown
{
	WKDLane *lane = [[WKDLane alloc] init];
	lane.model = self;
	lane.element = element;
	lane.elementId = WKDAttribute(element, @"id") ?: @"";
	lane.name = WKDAttribute(element, @"name");
	WKDReadSettings(lane);
	lane.isPool = pool;
	lane.parent = parent;
	lane.depth = parent != nil ? parent.depth + 1 : 0;
	NSXMLElement *shape = [shown objectForKey:lane.elementId];
	if (shape != nil && WKDIs(shape, WKDBpmnDINamespace, @"BPMNShape")) {
		lane.diagramElement = shape;
		NSXMLElement *box = WKDChild(shape, WKDDCNamespace, @"Bounds");
		lane.hasBounds = box != nil;
		lane.bounds = box != nil ? WKDReadBounds(box) : NSZeroRect;
	}
	lane.horizontal = ![WKDAttribute(shape, @"isHorizontal") isEqualToString:@"false"];
	NSMutableArray *others = [NSMutableArray array];
	for (NSXMLElement *ref in WKDChildren(element, WKDBpmnNamespace, @"flowNodeRef")) {
		NSString *nodeId = [[ref stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if ([nodeId length] == 0) {
			continue;
		}
		WKDNode *node = [self nodeWithId:nodeId];
		if (node != nil) {
			[lane.nodeList addObject:node];
		} else {
			[others addObject:nodeId];
		}
	}
	lane.otherIds = others;
	if ([lane.elementId length] > 0) {
		[self.lanesById setObject:lane forKey:lane.elementId];
	}
	return lane;
}

/* A laneSet's lanes, each followed by those dividing it. */
- (NSArray<WKDLane *> *)lanesIn:(NSXMLElement *)laneSet parent:(WKDLane *)parent shown:(NSDictionary *)shown
                            all:(NSMutableArray *)all
{
	NSMutableArray *lanes = [NSMutableArray array];
	for (NSXMLElement *element in WKDChildren(laneSet, WKDBpmnNamespace, @"lane")) {
		WKDLane *lane = [self laneFor:element pool:NO parent:parent shown:shown];
		[lanes addObject:lane];
		[all addObject:lane];
		NSXMLElement *childSet = WKDChild(element, WKDBpmnNamespace, @"childLaneSet");
		lane.children = childSet != nil ? [self lanesIn:childSet parent:lane shown:shown all:all] : @[];
	}
	return lanes;
}

- (void)readLanes:(NSXMLElement *)root shown:(NSDictionary *)shown
{
	NSMutableArray *pools = [NSMutableArray array];
	for (NSXMLElement *collaboration in WKDChildren(root, WKDBpmnNamespace, @"collaboration")) {
		for (NSXMLElement *participant in WKDChildren(collaboration, WKDBpmnNamespace, @"participant")) {
			WKDLane *pool = [self laneFor:participant pool:YES parent:nil shown:shown];
			NSString *ref = WKDAttribute(participant, @"processRef");
			for (WKDProcess *process in self.processList) {
				/* One pool a process: the first naming it. */
				if (ref != nil && [process.elementId isEqualToString:ref] && [self poolOfProcess:process] == nil) {
					pool.process = process;
				}
			}
			[pools addObject:pool];
			self.pools = pools;
		}
	}
	self.pools = pools;
	NSMutableArray *all = [NSMutableArray array];
	for (WKDProcess *process in self.processList) {
		NSMutableArray *own = [NSMutableArray array];
		NSXMLElement *laneSet = WKDChild(process.element, WKDBpmnNamespace, @"laneSet");
		NSArray *top = laneSet != nil ? [self lanesIn:laneSet parent:nil shown:shown all:own] : @[];
		for (WKDLane *lane in own) {
			lane.process = process;
		}
		process.topLanes = top;
		[self poolOfProcess:process].children = top;
		[all addObjectsFromArray:own];
	}
	self.lanes = all;
	/* Each node's innermost lane: lanes come before those dividing them. */
	for (WKDLane *lane in all) {
		for (WKDNode *node in lane.nodeList) {
			if (node.lane == nil || lane.depth >= node.lane.depth) {
				node.lane = lane;
			}
		}
	}
}

@end

@implementation WKDModel (WKDReadingAgain)

static void
WKDCopySettings(WKDModelElement *from, WKDModelElement *to)
{
	for (WKDSetting *setting in [WKDSetting settingsOf:from]) {
		[to setValue:[from valueForKey:setting.key] forKey:setting.key];
	}
}

/* The document read again into these objects: an element whose id is still
 * there is the same object, its values and links those read now; one no
 * longer there leaves the model; one new comes in. For an operation that
 * still edits the XML, and for undo, until they change the model itself. */
- (void)readDocumentAgain:(NSXMLDocument *)document
{
	WKDModel *fresh = [WKDModel modelOfDocument:document];
	NSMutableDictionary *nodes = [NSMutableDictionary dictionary];
	NSMutableDictionary *flows = [NSMutableDictionary dictionary];
	NSMutableDictionary *lanes = [NSMutableDictionary dictionary];
	/* Each fresh element's lasting object: the one of its id, else itself. */
	NSMapTable *lasting = [NSMapTable strongToStrongObjectsMapTable];
	for (WKDNode *node in fresh.nodeList) {
		WKDNode *kept = [self.nodesById objectForKey:node.elementId] ?: node;
		[lasting setObject:kept forKey:node];
		[nodes setObject:kept forKey:node.elementId];
	}
	for (WKDFlow *flow in fresh.flowList) {
		WKDFlow *kept = [self.flowsById objectForKey:flow.elementId] ?: flow;
		[lasting setObject:kept forKey:flow];
		[flows setObject:kept forKey:flow.elementId];
	}
	NSMutableArray *processList = [NSMutableArray array];
	NSMutableDictionary *processesById = [NSMutableDictionary dictionary];
	for (WKDProcess *process in fresh.processList) {
		WKDProcess *kept = (process.elementId != nil ? [self.processesById objectForKey:process.elementId] : nil) ?: process;
		[lasting setObject:kept forKey:process];
		[processList addObject:kept];
		if (kept.elementId != nil) {
			[processesById setObject:kept forKey:kept.elementId];
		}
	}
	NSMutableArray *freshLanes = [NSMutableArray arrayWithArray:fresh.lanes];
	[freshLanes addObjectsFromArray:fresh.pools];
	for (WKDLane *lane in freshLanes) {
		WKDLane *kept = ([lane.elementId length] > 0 ? [self.lanesById objectForKey:lane.elementId] : nil) ?: lane;
		if (kept.isPool != lane.isPool) {
			kept = lane;
		}
		[lasting setObject:kept forKey:lane];
		if ([lane.elementId length] > 0) {
			[lanes setObject:kept forKey:lane.elementId];
		}
	}
	id (^map)(id) = ^id (id object) {
		return object != nil ? [lasting objectForKey:object] : nil;
	};
	NSArray *(^mapAll)(NSArray *) = ^NSArray *(NSArray *objects) {
		NSMutableArray *mapped = [NSMutableArray arrayWithCapacity:[objects count]];
		for (id object in objects) {
			[mapped addObject:map(object)];
		}
		return mapped;
	};
	for (WKDNode *node in fresh.nodeList) {
		WKDNode *kept = map(node);
		kept.model = self;
		kept.element = node.element;
		kept.diagramElement = node.diagramElement;
		kept.name = node.name;
		kept.type = node.type;
		kept.kind = node.kind;
		kept.bounds = node.bounds;
		kept.hasBounds = node.hasBounds;
		kept.labelBounds = node.labelBounds;
		kept.eventDefinition = node.eventDefinition;
		kept.eventMarker = node.eventMarker;
		kept.interrupting = node.interrupting;
		kept.eventSubProcess = node.eventSubProcess;
		kept.dataState = node.dataState;
		WKDCopySettings(node, kept);
		kept.parent = map(node.parent);
		kept.process = map(node.process);
		kept.host = map(node.host);
		kept.defaultFlow = map(node.defaultFlow);
		kept.lane = map(node.lane);
		kept.childList = [mapAll(node.childList) mutableCopy];
		kept.attachedList = [mapAll(node.attachedList) mutableCopy];
		kept.incomingList = [mapAll(node.incomingList) mutableCopy];
		kept.outgoingList = [mapAll(node.outgoingList) mutableCopy];
	}
	for (WKDFlow *flow in fresh.flowList) {
		WKDFlow *kept = map(flow);
		kept.model = self;
		kept.element = flow.element;
		kept.diagramElement = flow.diagramElement;
		kept.name = flow.name;
		kept.isAssociation = flow.isAssociation;
		kept.isMessageFlow = flow.isMessageFlow;
		kept.sourcePool = map(flow.sourcePool);
		kept.targetPool = map(flow.targetPool);
		WKDCopySettings(flow, kept);
		kept.waypoints = flow.waypoints;
		kept.labelBounds = flow.labelBounds;
		kept.source = map(flow.source);
		kept.target = map(flow.target);
	}
	for (WKDLane *lane in freshLanes) {
		WKDLane *kept = map(lane);
		kept.model = self;
		kept.element = lane.element;
		kept.diagramElement = lane.diagramElement;
		kept.elementId = lane.elementId;
		kept.name = lane.name;
		kept.bounds = lane.bounds;
		kept.hasBounds = lane.hasBounds;
		kept.isPool = lane.isPool;
		kept.process = map(lane.process);
		kept.horizontal = lane.horizontal;
		kept.depth = lane.depth;
		kept.parent = map(lane.parent);
		kept.children = mapAll(lane.children);
		kept.nodeList = [mapAll(lane.nodeList) mutableCopy];
		kept.otherIds = lane.otherIds;
		WKDCopySettings(lane, kept);
	}
	self.document = document;
	for (WKDProcess *process in fresh.processList) {
		WKDProcess *kept = map(process);
		kept.model = self;
		kept.element = process.element;
		kept.name = process.name;
		kept.topLanes = mapAll(process.topLanes);
		WKDCopySettings(process, kept);
	}
	self.process = map(fresh.process);
	self.processList = processList;
	self.processesById = processesById;
	NSMutableArray *definitions = [NSMutableArray array];
	for (WKDDefinition *definition in fresh.definitionList) {
		WKDDefinition *kept = [self definitionWithId:definition.elementId] ?: definition;
		kept.model = self;
		kept.element = definition.element;
		kept.kind = definition.kind;
		kept.name = definition.name;
		WKDCopySettings(definition, kept);
		[definitions addObject:kept];
	}
	self.definitionList = definitions;
	NSMutableArray *associations = [NSMutableArray array];
	for (WKDDataAssociation *association in fresh.associationList) {
		WKDDataAssociation *kept = [self dataAssociationWithId:association.elementId] ?: association;
		kept.model = self;
		kept.element = association.element;
		kept.diagramElement = association.diagramElement;
		kept.source = nil;
		kept.target = nil;
		[associations addObject:@[ kept, association ]];
	}
	self.collaborationId = fresh.collaborationId;
	self.collaborationCarrier = nil;
	self.plane = fresh.plane;
	self.nodeList = [mapAll(fresh.nodeList) mutableCopy];
	self.flowList = [mapAll(fresh.flowList) mutableCopy];
	self.nodesById = nodes;
	self.flowsById = flows;
	self.lanesById = lanes;
	self.pools = mapAll(fresh.pools);
	self.lanes = mapAll(fresh.lanes);
	self.associationList = [NSMutableArray array];
	for (NSArray *pair in associations) {
		WKDDataAssociation *kept = pair[0], *association = pair[1];
		kept.source = map(association.source);
		kept.target = map(association.target);
		kept.waypoints = association.waypoints;
		kept.isDrawn = association.isDrawn;
		kept.propertyId = association.propertyId;
		WKDCopySettings(association, kept);
		[self.associationList addObject:kept];
	}
	[self.changedElements removeAllObjects];
	[self.deletedElements removeAllObjects];
}

@end
