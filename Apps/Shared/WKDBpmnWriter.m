#import "WKDModelPriv.h"
#import "WKDXML.h"

/* Numbers are compared as read, so the digits a file was written with
 * stay where the value has not changed. */
static BOOL
WKDSameNumber(NSXMLElement *element, NSString *name, double value)
{
	return WKDAttribute(element, name) != nil && fabs(WKDNumber(element, name) - value) < 1e-9;
}

/* Numbers are compared as read, so the digits a file was written with
 * stay where the value has not changed. */
static void
WKDWriteNumber(NSXMLElement *element, NSString *name, double value)
{
	if (!WKDSameNumber(element, name, value)) {
		WKDSetAttribute(element, name, WKDFormat(value));
	}
}

static void
WKDWriteAttribute(NSXMLElement *element, NSString *name, NSString *value)
{
	NSString *now = WKDAttribute(element, name);
	if (value == now || [value isEqualToString:now]) {
		return;
	}
	WKDSetAttribute(element, name, value);
}

/* YES when anything was written. */
static BOOL
WKDWriteBounds(NSXMLElement *box, NSRect rect)
{
	BOOL same = WKDSameNumber(box, @"x", rect.origin.x) && WKDSameNumber(box, @"y", rect.origin.y)
		&& WKDSameNumber(box, @"width", rect.size.width) && WKDSameNumber(box, @"height", rect.size.height);
	WKDWriteNumber(box, @"x", rect.origin.x);
	WKDWriteNumber(box, @"y", rect.origin.y);
	WKDWriteNumber(box, @"width", rect.size.width);
	WKDWriteNumber(box, @"height", rect.size.height);
	return !same;
}

/* The texts of the element's children of that local name, trimmed. */
static NSArray<NSString *> *
WKDChildTexts(NSXMLElement *element, NSString *local)
{
	NSMutableArray *texts = [NSMutableArray array];
	for (NSXMLElement *child in WKDChildren(element, WKDBpmnNamespace, local)) {
		[texts addObject:[[child stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
	}
	return texts;
}

static NSInteger WKDByDiagramIndex(id a, id b, void *context);
static NSInteger WKDByDepthThenIndex(id a, id b, void *context);

@interface WKDModel (WKDWritingHelpers)
/* An element's index in the model's list of its kind. */
- (NSUInteger)orderOf:(WKDModelElement *)element;
- (void)writeRenames;
- (NSXMLElement *)collaborationElement;
- (void)writeCollaboration;
- (NSXMLElement *)newLaneElementFor:(WKDLane *)lane;
- (void)placeLane:(WKDLane *)lane carrier:(NSXMLElement *)carrier;
- (void)insertRefs:(NSArray<NSString *> *)ids into:(NSXMLElement *)element local:(NSString *)local;
@end

@implementation WKDModel (WKDWriting)

- (void)writeChanges
{
	[self writeRenames];
	BOOL listsFlows = [self documentListsFlows];
	/* What left the model leaves the carrier, remembering where it was:
	 * every place first, then the detaching, so each index is the one it
	 * had among all its siblings. */
	NSMutableArray *leaving = [NSMutableArray array];
	for (WKDModelElement *element in self.deletedElements) {
		if (![self containsElement:element] && ![leaving containsObject:element]) {
			[self rememberPlaceOf:element];
			[leaving addObject:element];
		}
	}
	NSMutableArray *sets = [NSMutableArray array];
	for (WKDModelElement *element in leaving) {
		if ([element isKindOfClass:[WKDLane class]] && !((WKDLane *)element).isPool && [element.element parent] != nil) {
			[sets addObject:[element.element parent]];
		}
		/* An input association's placeholder property goes with it. */
		NSString *propertyId = [element isKindOfClass:[WKDDataAssociation class]]
			? ((WKDDataAssociation *)element).propertyId : nil;
		for (NSXMLElement *property in WKDChildren((NSXMLElement *)[element.element parent], WKDBpmnNamespace, @"property")) {
			if (propertyId != nil && [WKDAttribute(property, @"id") isEqualToString:propertyId]
			    && [WKDAttribute(property, @"name") isEqualToString:@"__targetRef_placeholder"]) {
				WKDDetach(property);
			}
		}
		WKDDetach(element.element);
		WKDDetach(element.diagramElement);
	}
	/* A lane set its last lane left goes with it. */
	for (NSXMLElement *set in sets) {
		if ([set parent] != nil && [WKDChildren(set, WKDBpmnNamespace, @"lane") count] == 0) {
			WKDDetach(set);
		}
	}
	[self removeDataObjectsOf:leaving];
	self.leavingIds = [NSSet setWithArray:[leaving valueForKey:@"elementId"]];
	/* What is in it has a carrier element: one put back where it was, in
	 * the order they were, or one made. Containers before what they hold. */
	NSMutableArray *present = [NSMutableArray array];
	for (WKDModelElement *element in [self.changedElements allObjects]) {
		if ([self containsElement:element]) {
			[present addObject:element];
		}
	}
	[present sortUsingFunction:WKDByDepthThenIndex context:(__bridge void *)self];
	for (WKDModelElement *element in present) {
		[self attach:element];
	}
	/* Their diagram elements, by where each was in the plane. */
	NSArray *shown = [present sortedArrayUsingFunction:WKDByDiagramIndex context:NULL];
	for (WKDModelElement *element in shown) {
		[self attachDiagramElementOf:element];
	}
	for (WKDModelElement *element in present) {
		if ([element isKindOfClass:[WKDNode class]]) {
			WKDNode *node = (WKDNode *)element;
			[self writeNode:node listsFlows:listsFlows || node.flowsChanged];
			node.flowsChanged = NO;
		} else if ([element isKindOfClass:[WKDFlow class]]) {
			[self writeFlow:(WKDFlow *)element];
		} else if ([element isKindOfClass:[WKDLane class]]) {
			[self writeLane:(WKDLane *)element];
		} else if ([element isKindOfClass:[WKDDataAssociation class]]) {
			[self writeAssociation:(WKDDataAssociation *)element];
		} else if ([element isKindOfClass:[WKDProcess class]] || [element isKindOfClass:[WKDDefinition class]]) {
			WKDWriteAttribute(element.element, @"name", element.name);
		}
		[self writeSettingsOf:element];
	}
	[self keepDataObjectsOf:present];
	[self writeCollaboration];
	[self.changedElements removeAllObjects];
	[self.deletedElements removeAllObjects];
	self.leavingIds = nil;
}

/* The element's settings, where its XML says otherwise; recorded as an
 * edit of its XML, and of the root's, where a namespace is declared. */
- (void)writeSettingsOf:(WKDModelElement *)modelled
{
	NSXMLElement *element = modelled.element;
	NSMutableArray *differing = [NSMutableArray array];
	for (WKDSetting *setting in [WKDSetting settingsOf:modelled]) {
		id value = [modelled valueForKey:setting.key];
		id written = [setting readFrom:element document:self.document];
		if (!(value == written || [value isEqual:written])) {
			[differing addObject:setting];
		}
	}
	if ([differing count] == 0) {
		return;
	}
	for (WKDSetting *setting in differing) {
		[setting write:[modelled valueForKey:setting.key] to:element document:self.document];
	}
}

/* A reference the model writes: to an element it has, or one leaving. */
- (BOOL)knowsFlow:(NSString *)ref
{
	return [self flowWithId:ref] != nil || [self.leavingIds containsObject:ref];
}

- (BOOL)knowsNode:(NSString *)ref
{
	return [self nodeWithId:ref] != nil || [self.leavingIds containsObject:ref];
}

static NSUInteger
WKDDepth(WKDModelElement *element)
{
	NSUInteger depth = 0;
	if ([element isKindOfClass:[WKDNode class]]) {
		depth = 10;
		for (WKDNode *up = ((WKDNode *)element).parent; up != nil; up = up.parent) {
			depth++;
		}
	} else if ([element isKindOfClass:[WKDLane class]]) {
		depth = ((WKDLane *)element).isPool ? 1 : 500 + ((WKDLane *)element).depth;
	} else if ([element isKindOfClass:[WKDFlow class]]) {
		depth = 1000;
	} else if ([element isKindOfClass:[WKDDataAssociation class]]) {
		depth = 2000;
	}
	return depth;
}

/* Containers before their contents, nodes before flows; then where their
 * carrier elements were, so each goes back at its own index. */
static NSInteger
WKDByDepthThenIndex(id a, id b, void *context)
{
	NSUInteger da = WKDDepth(a), db = WKDDepth(b);
	if (da != db) {
		return da < db ? NSOrderedAscending : NSOrderedDescending;
	}
	NSUInteger ia = ((WKDModelElement *)a).carrierIndex, ib = ((WKDModelElement *)b).carrierIndex;
	if (ia == ib) {
		/* Elements made in one change: as the model has them. */
		WKDModel *model = (__bridge WKDModel *)context;
		ia = [model orderOf:a];
		ib = [model orderOf:b];
	}
	return ia < ib ? NSOrderedAscending : ia > ib ? NSOrderedDescending : NSOrderedSame;
}

- (NSUInteger)orderOf:(WKDModelElement *)element
{
	for (NSArray *list in @[ self.nodeList, self.flowList, self.lanes, self.pools, self.processList,
	                         self.definitionList, self.associationList ]) {
		NSUInteger index = [list indexOfObjectIdenticalTo:element];
		if (index != NSNotFound) {
			return index;
		}
	}
	return NSNotFound;
}

- (void)rememberPlaceOf:(WKDModelElement *)element
{
	NSXMLElement *carrier = element.element;
	if ([carrier parent] != nil) {
		element.carrierParent = (NSXMLElement *)[carrier parent];
		element.carrierIndex = [carrier index];
	}
	NSXMLElement *shown = element.diagramElement;
	if ([shown parent] != nil) {
		element.diagramParent = (NSXMLElement *)[shown parent];
		element.diagramIndex = [shown index];
	}
}

/* A pasted element's carrier adopted into the document where it goes, and
 * what it holds rebound: each element of the model whose carrier came
 * with it is the adopted one of its id. */
- (void)adopt:(WKDModelElement *)element
{
	NSXMLDocument *from = element.carrierFrom;
	NSXMLElement *parent = element.carrierParent;
	NSXMLElement *adopted = WKDAdoptInto(self.document, element.element, from, parent,
	                                     MIN(element.carrierIndex, [parent childCount]));
	NSMutableArray *pending = [NSMutableArray arrayWithObject:adopted];
	while ([pending count] > 0) {
		NSXMLElement *below = [pending lastObject];
		[pending removeLastObject];
		NSString *belowId = WKDAttribute(below, @"id");
		WKDModelElement *modelled = belowId == nil ? nil : [self nodeWithId:belowId] ?: [self flowWithId:belowId]
			?: [self dataAssociationWithId:belowId] ?: (WKDModelElement *)[self definitionWithId:belowId];
		if (modelled.carrierFrom == from) {
			modelled.element = below;
			modelled.carrierFrom = nil;
		}
		for (NSXMLNode *child in [below children]) {
			if ([child kind] == NSXMLElementKind) {
				[pending addObject:child];
			}
		}
	}
}

- (void)attach:(WKDModelElement *)element
{
	NSXMLElement *carrier = element.element;
	if (element.carrierFrom != nil) {
		if (element.carrierParent != nil) {
			[self adopt:element];
		}
		return;
	}
	if (carrier == nil) {
		element.element = [self newCarrierElementFor:element];
	} else if ([carrier parent] == nil && [element isKindOfClass:[WKDLane class]]) {
		/* Back where its pool's or its lane set is now. */
		[self placeLane:(WKDLane *)element carrier:carrier];
	} else if ([carrier parent] == nil && element.carrierParent != nil) {
		NSXMLElement *parent = element.carrierParent;
		WKDInsertChild(parent, carrier, MIN(element.carrierIndex, [[parent children] count]));
	}
}

- (void)attachDiagramElementOf:(WKDModelElement *)element
{
	NSXMLElement *shown = element.diagramElement;
	if (element.diagramFrom != nil) {
		NSXMLElement *plane = [self ensurePlane];
		element.diagramElement = WKDAdoptInto(self.document, shown, element.diagramFrom, plane, [plane childCount]);
		element.diagramFrom = nil;
		return;
	}
	if (shown != nil && [shown parent] == nil && element.diagramParent != nil) {
		NSXMLElement *parent = element.diagramParent;
		WKDInsertChild(parent, shown, MIN(element.diagramIndex, [[parent children] count]));
	}
}

static NSInteger
WKDByDiagramIndex(id a, id b, void *context)
{
	NSUInteger ia = ((WKDModelElement *)a).diagramIndex, ib = ((WKDModelElement *)b).diagramIndex;
	return ia < ib ? NSOrderedAscending : ia > ib ? NSOrderedDescending : NSOrderedSame;
}

/* A new element's XML, where the editor has always put it: a node at the
 * end of its container, with its event definition; a flow at the end of
 * its target's container. */
- (NSXMLElement *)newCarrierElementFor:(WKDModelElement *)element
{
	if ([element isKindOfClass:[WKDDataAssociation class]]) {
		return [self newAssociationElementFor:(WKDDataAssociation *)element];
	}
	if ([element isKindOfClass:[WKDDefinition class]]) {
		/* Before the collaboration and the processes, after the others of
		 * its kind, as modellers put them. */
		NSXMLElement *root = [self.document rootElement];
		NSXMLElement *carrier = WKDNewElement(self.document, WKDBpmnNamespace, ((WKDDefinition *)element).kind);
		WKDSetAttribute(carrier, @"id", element.elementId);
		NSUInteger index = 0;
		NSArray *children = [root children];
		for (NSUInteger i = 0; i < [children count]; i++) {
			NSXMLNode *child = [children objectAtIndex:i];
			if (WKDIs(child, WKDBpmnNamespace, @"process") || WKDIs(child, WKDBpmnNamespace, @"collaboration")
			    || WKDIs(child, WKDBpmnDINamespace, @"BPMNDiagram")) {
				break;
			}
			index = i + 1;
		}
		WKDInsertChild(root, carrier, index);
		return carrier;
	}
	if ([element isKindOfClass:[WKDProcess class]]) {
		/* After the last process. */
		NSXMLElement *root = [self.document rootElement];
		NSXMLElement *carrier = WKDNewElement(self.document, WKDBpmnNamespace, @"process");
		WKDSetAttribute(carrier, @"id", element.elementId);
		NSUInteger index = [root childCount];
		for (NSXMLElement *process in WKDChildren(root, WKDBpmnNamespace, @"process")) {
			index = [process index] + 1;
		}
		WKDInsertChild(root, carrier, index);
		return carrier;
	}
	if ([element isKindOfClass:[WKDLane class]]) {
		return [self newLaneElementFor:(WKDLane *)element];
	}
	if ([element isKindOfClass:[WKDNode class]]) {
		WKDNode *node = (WKDNode *)element;
		NSXMLElement *carrier = WKDNewElement(self.document, WKDBpmnNamespace, node.type);
		WKDSetAttribute(carrier, @"id", node.elementId);
		if (node.eventDefinition != nil) {
			NSXMLElement *definition = WKDNewElement(self.document, WKDBpmnNamespace, node.eventDefinition);
			NSString *prefix = [[[node.eventDefinition substringToIndex:1] uppercaseString]
				stringByAppendingString:[node.eventDefinition substringFromIndex:1]];
			WKDSetAttribute(definition, @"id", [NSString stringWithFormat:@"%@_%@", prefix, node.elementId]);
			[carrier addChild:definition];
		}
		WKDAddChild(node.parent != nil ? node.parent.element : (node.process ?: self.process).element, carrier);
		return carrier;
	}
	WKDFlow *flow = (WKDFlow *)element;
	NSXMLElement *carrier = WKDNewElement(self.document, WKDBpmnNamespace,
		flow.isMessageFlow ? @"messageFlow" : flow.isAssociation ? @"association" : @"sequenceFlow");
	WKDSetAttribute(carrier, @"id", flow.elementId);
	if (flow.isMessageFlow) {
		/* After the collaboration's participants and message flows. */
		NSXMLElement *collaboration = [self collaborationElement];
		NSUInteger index = 0;
		for (NSXMLNode *child in [collaboration children]) {
			if (WKDIs(child, WKDBpmnNamespace, @"participant") || WKDIs(child, WKDBpmnNamespace, @"messageFlow")
			    || WKDIs(child, WKDBpmnNamespace, @"documentation") || WKDIs(child, WKDBpmnNamespace, @"extensionElements")) {
				index = [child index] + 1;
			}
		}
		WKDInsertChild(collaboration, carrier, index);
		return carrier;
	}
	WKDAddChild(flow.target.parent != nil ? flow.target.parent.element : (flow.target.process ?: self.process).element,
	          carrier);
	return carrier;
}

/* Whether the document lists each node's flows (incoming, outgoing), as
 * Camunda Modeler writes it; some writers leave them out, and the writer
 * then does too. */
- (BOOL)documentListsFlows
{
	for (WKDNode *node in self.nodeList) {
		if (WKDChild(node.element, WKDBpmnNamespace, @"incoming") != nil
		    || WKDChild(node.element, WKDBpmnNamespace, @"outgoing") != nil) {
			return YES;
		}
	}
	return NO;
}

#pragma mark Nodes

/* The attribute as the document writes it: camunda:x by the prefix it
 * gives camunda's namespace. */
- (void)removeOwnAttribute:(NSString *)name of:(NSXMLElement *)element
{
	if ([name hasPrefix:@"camunda:"]) {
		NSXMLNode *attribute = [element attributeForLocalName:[name substringFromIndex:8] URI:WKDCamundaNamespace];
		if (attribute != nil) {
			WKDSetAttribute(element, [attribute name], nil);
		}
	} else {
		WKDSetAttribute(element, name, nil);
	}
}

static NSString *
WKDTypeKey(NSString *type, NSString *definition)
{
	return [NSString stringWithFormat:@"%@ %@", type, definition ?: @""];
}

/* The event definition child's local name; nil when it has none. */
static NSString *
WKDDefinitionIn(NSXMLElement *element)
{
	for (NSXMLElement *child in WKDChildren(element, WKDBpmnNamespace, nil)) {
		if ([[child localName] hasSuffix:@"EventDefinition"]) {
			return [child localName];
		}
	}
	return nil;
}

/* Its element of its type, renamed in place, with what only the old type
 * had that the model does not hold gone -- a script, a connector -- and
 * its event definition, the old one going and the new one coming. What
 * goes is kept, and comes back as it was when the node is of that type
 * again: an undone type change writes the bytes it found. */
- (void)writeTypeOf:(WKDNode *)node
{
	NSXMLElement *element = node.element;
	NSString *was = [element localName];
	NSString *definition = WKDDefinitionIn(element);
	BOOL sameType = [was isEqualToString:node.type];
	BOOL sameDefinition = definition == node.eventDefinition || [definition isEqualToString:node.eventDefinition]
		|| [node.eventMarker hasSuffix:@"MultipleEventDefinition"];
	if (sameType && sameDefinition) {
		return;
	}
	NSArray *attributes = [[NSArray alloc] initWithArray:[element attributes] ?: @[] copyItems:YES];
	NSMutableArray *removed = [NSMutableArray array];
	void (^remove)(NSXMLNode *) = ^(NSXMLNode *child) {
		if ([child parent] != nil) {
			[removed addObject:@[ child, [child parent], @([child index]) ]];
			[child detach];
		}
	};
	if (!sameType) {
		WKDElementType *old = [WKDElementType named:was], *now = node.elementType;
		for (NSString *name in old.ownAttributes) {
			if (![now.ownAttributes containsObject:name]) {
				[self removeOwnAttribute:name of:element];
			}
		}
		NSXMLElement *extensions = WKDChild(element, WKDBpmnNamespace, @"extensionElements");
		for (NSString *local in old.ownExtensions) {
			if (![now.ownExtensions containsObject:local]) {
				for (NSXMLElement *extension in WKDChildren(extensions, WKDCamundaNamespace, local)) {
					remove(extension);
				}
			}
		}
		if (extensions != nil && [extensions childCount] == 0) {
			remove(extensions);
		}
		if ([was isEqualToString:@"scriptTask"]) {
			for (NSXMLElement *script in WKDChildren(element, WKDBpmnNamespace, @"script")) {
				remove(script);
			}
		}
		NSString *prefix = [element prefix];
		WKDSetName(element, [prefix length] > 0 ? [NSString stringWithFormat:@"%@:%@", prefix, node.type] : node.type);
	}
	if (!sameDefinition) {
		for (NSXMLElement *child in WKDChildren(element, WKDBpmnNamespace, nil)) {
			if ([[child localName] hasSuffix:@"EventDefinition"]) {
				remove(child);
			}
		}
	}
	if (node.leftOfType == nil) {
		node.leftOfType = [NSMutableDictionary dictionary];
	}
	NSString *wanted = WKDTypeKey(node.type, node.eventDefinition);
	NSDictionary *left = [node.leftOfType objectForKey:wanted];
	[node.leftOfType setObject:@{ @"attributes": attributes, @"removed": removed } forKey:WKDTypeKey(was, definition)];
	if (left != nil) {
		/* What it had when it was of this type, where it was. */
		[node.leftOfType removeObjectForKey:wanted];
		[element setAttributes:[[NSArray alloc] initWithArray:[left objectForKey:@"attributes"] copyItems:YES]];
		for (NSArray *entry in [[left objectForKey:@"removed"] reverseObjectEnumerator]) {
			NSXMLNode *child = entry[0];
			if ([child parent] == nil) {
				WKDInsertChild(entry[1], child, [entry[2] unsignedIntegerValue]);
			}
		}
	}
	if (node.eventDefinition == nil || [WKDDefinitionIn(element) isEqualToString:node.eventDefinition]) {
		return;
	}
	NSString *local = node.eventDefinition;
	NSXMLElement *made = WKDNewElement(self.document, WKDBpmnNamespace, local);
	WKDSetAttribute(made, @"id", [NSString stringWithFormat:@"%@_%@", [[[local substringToIndex:1] uppercaseString]
		stringByAppendingString:[local substringFromIndex:1]], node.elementId]);
	/* After documentation, extensions, incoming and outgoing. */
	NSUInteger index = 0;
	NSArray *children = [element children];
	for (NSUInteger i = 0; i < [children count]; i++) {
		NSXMLNode *child = [children objectAtIndex:i];
		if (WKDIs(child, WKDBpmnNamespace, nil)
		    && [@[ @"documentation", @"extensionElements", @"incoming", @"outgoing", @"property",
		           @"dataOutput", @"dataOutputAssociation", @"outputSet" ] containsObject:[child localName]]) {
			index = i + 1;
		}
	}
	WKDInsertChild(element, made, index);
}

- (void)writeNode:(WKDNode *)node listsFlows:(BOOL)listsFlows
{
	NSXMLElement *element = node.element;
	[self writeTypeOf:node];
	if ([node.type isEqualToString:@"textAnnotation"]) {
		NSString *text = WKDChildText(element, WKDBpmnNamespace, @"text");
		if (!(text == node.name || [text isEqualToString:node.name])) {
			NSXMLElement *child = WKDChild(element, WKDBpmnNamespace, @"text");
			if ([node.name length] == 0) {
				WKDDetach(child);
			} else if (child != nil) {
				[child setStringValue:node.name];
			} else {
				child = WKDNewElement(self.document, WKDBpmnNamespace, @"text");
				[child setStringValue:node.name];
				WKDAddChild(element, child);
			}
		}
	} else {
		WKDWriteAttribute(element, @"name", node.name);
	}
	if (node.host != nil) {
		WKDWriteAttribute(element, @"attachedToRef", node.host.elementId);
		[self writeInterrupting:node.interrupting of:element attribute:@"cancelActivity"];
	} else if ([node.type isEqualToString:@"startEvent"] && node.parent.eventSubProcess) {
		[self writeInterrupting:node.interrupting of:element attribute:@"isInterrupting"];
	}
	if (node.isContainer) {
		BOOL triggered = [WKDAttribute(element, @"triggeredByEvent") isEqualToString:@"true"];
		if (triggered != node.eventSubProcess) {
			WKDSetAttribute(element, @"triggeredByEvent", node.eventSubProcess ? @"true" : nil);
		}
	}
	/* A default that names a flow the model knows -- or one leaving -- is the
	 * model's to write; one naming what it never knew is left as it is. */
	NSString *written = WKDAttribute(element, @"default");
	if (node.defaultFlow != nil || (written != nil && [self knowsFlow:written])) {
		WKDWriteAttribute(element, @"default", node.defaultFlow.elementId);
	}
	if (listsFlows) {
		[self writeFlowRefs:node.incomingList of:element local:@"incoming"];
		[self writeFlowRefs:node.outgoingList of:element local:@"outgoing"];
	}
	[self writeShapeOf:node bounds:node.bounds hasBounds:node.hasBounds labelBounds:node.labelBounds];
}

- (void)writeInterrupting:(BOOL)interrupting of:(NSXMLElement *)element attribute:(NSString *)attribute
{
	BOOL written = ![WKDAttribute(element, attribute) isEqualToString:@"false"];
	if (written != interrupting) {
		WKDSetAttribute(element, attribute, interrupting ? nil : @"false");
	}
}

/* A node's incoming or outgoing: the sequence flows the model has, as a
 * set; references to what the model does not know are kept. */
- (void)writeFlowRefs:(NSArray<WKDFlow *> *)flows of:(NSXMLElement *)element local:(NSString *)local
{
	NSMutableSet *wanted = [NSMutableSet set];
	for (WKDFlow *flow in flows) {
		if (flow.isSequenceFlow) {
			[wanted addObject:flow.elementId];
		}
	}
	NSMutableSet *known = [NSMutableSet set];
	for (NSString *ref in WKDChildTexts(element, local)) {
		if ([self knowsFlow:ref]) {
			[known addObject:ref];
		}
	}
	if ([known isEqualToSet:wanted]) {
		return;
	}
	for (NSXMLElement *child in WKDChildren(element, WKDBpmnNamespace, local)) {
		NSString *ref = [[child stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if ([self knowsFlow:ref] && ![wanted containsObject:ref]) {
			WKDDetach(child);
		}
	}
	NSMutableArray *ids = [NSMutableArray array];
	for (WKDFlow *flow in flows) {
		if (flow.isSequenceFlow) {
			[ids addObject:flow.elementId];
		}
	}
	[self insertRefs:ids into:element local:local];
}

/* A reference of that local name to each id the element does not list
 * yet, after the one before it in the order given, as it was. */
- (void)insertRefs:(NSArray<NSString *> *)ids into:(NSXMLElement *)element local:(NSString *)local
{
	NSMutableDictionary *listed = [NSMutableDictionary dictionary];
	for (NSXMLElement *child in WKDChildren(element, WKDBpmnNamespace, local)) {
		NSString *ref = [[child stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if ([listed objectForKey:ref] == nil) {
			[listed setObject:child forKey:ref];
		}
	}
	NSXMLElement *previous = nil;
	for (NSString *refId in ids) {
		NSXMLElement *there = [listed objectForKey:refId];
		if (there != nil) {
			previous = there;
			continue;
		}
		NSXMLElement *ref = WKDNewElement(self.document, WKDBpmnNamespace, local);
		[ref setStringValue:refId];
		NSXMLElement *first = WKDChildren(element, WKDBpmnNamespace, local).firstObject;
		if (previous != nil) {
			WKDInsertChild(element, ref, [previous index] + 1);
		} else if (first != nil) {
			WKDInsertChild(element, ref, [first index]);
		} else {
			[self insertRef:ref into:element local:local];
		}
		previous = ref;
	}
}

/* After the last child of that local name, else where BPMN's schema puts
 * it: incoming before outgoing, both after documentation and extensions. */
- (void)insertRef:(NSXMLElement *)ref into:(NSXMLElement *)element local:(NSString *)local
{
	NSArray *same = WKDChildren(element, WKDBpmnNamespace, local);
	if ([same count] > 0) {
		WKDInsertChild(element, ref, [[same lastObject] index] + 1);
		return;
	}
	NSUInteger index = 0;
	for (NSXMLNode *child in [element children]) {
		NSString *name = [child localName];
		if (WKDIs(child, WKDBpmnNamespace, @"documentation") || WKDIs(child, WKDBpmnNamespace, @"extensionElements")
		    || ([local isEqualToString:@"outgoing"] && WKDIs(child, WKDBpmnNamespace, @"incoming"))) {
			index = [child index] + 1;
		} else if (name != nil) {
			break;
		}
	}
	WKDInsertChild(element, ref, index);
}

#pragma mark Flows

- (void)writeFlow:(WKDFlow *)flow
{
	NSXMLElement *element = flow.element;
	WKDWriteAttribute(element, @"name", flow.name);
	WKDWriteAttribute(element, @"sourceRef", flow.sourceId);
	WKDWriteAttribute(element, @"targetRef", flow.targetId);
	[self writeEdgeOf:flow];
}

- (void)writeEdgeOf:(WKDFlow *)flow
{
	if ([flow.waypoints count] < 2 && NSIsEmptyRect(flow.labelBounds)) {
		return;
	}
	NSXMLElement *edge = flow.diagramElement ?: [self newDiagramElement:@"BPMNEdge" for:flow];
	if (edge == nil) {
		return;
	}
	if ([flow.waypoints count] >= 2) {
		NSArray *written = WKDChildren(edge, WKDDINamespace, @"waypoint");
		BOOL same = [written count] == [flow.waypoints count];
		for (NSUInteger i = 0; same && i < [written count]; i++) {
			NSPoint point = [[flow.waypoints objectAtIndex:i] pointValue];
			same = WKDSameNumber([written objectAtIndex:i], @"x", point.x)
				&& WKDSameNumber([written objectAtIndex:i], @"y", point.y);
		}
		if (!same) {
			NSUInteger index = [written count] > 0 ? [[written firstObject] index] : 0;
			for (NSXMLElement *waypoint in written) {
				WKDDetach(waypoint);
			}
			for (NSValue *value in flow.waypoints) {
				NSXMLElement *waypoint = WKDNewElement(self.document, WKDDINamespace, @"waypoint");
				WKDSetAttribute(waypoint, @"x", WKDFormat([value pointValue].x));
				WKDSetAttribute(waypoint, @"y", WKDFormat([value pointValue].y));
				WKDInsertChild(edge, waypoint, index++);
			}
		}
	}
	[self writeLabelBounds:flow.labelBounds of:edge];
}

#pragma mark Data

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

/* A data association's element on the node reading or writing, an input's
 * with the placeholder property it targets. */
- (NSXMLElement *)newAssociationElementFor:(WKDDataAssociation *)association
{
	BOOL input = association.propertyId != nil;
	WKDNode *node = input ? association.target : association.source;
	NSString *local = input ? @"dataInputAssociation" : @"dataOutputAssociation";
	NSXMLElement *carrier = WKDNewElement(self.document, WKDBpmnNamespace, local);
	WKDSetAttribute(carrier, @"id", association.elementId);
	if (input) {
		NSXMLElement *property = WKDNewElement(self.document, WKDBpmnNamespace, @"property");
		WKDSetAttribute(property, @"id", association.propertyId);
		WKDSetAttribute(property, @"name", @"__targetRef_placeholder");
		WKDInsertChild(node.element, property, WKDPlaceFor(node.element, @"property"));
		[carrier addChild:WKDNewElement(self.document, WKDBpmnNamespace, @"sourceRef")];
	}
	[carrier addChild:WKDNewElement(self.document, WKDBpmnNamespace, @"targetRef")];
	WKDInsertChild(node.element, carrier, WKDPlaceFor(node.element, local));
	return carrier;
}

/* Its ends, by id, and its edge where the diagram draws it. */
- (void)writeAssociation:(WKDDataAssociation *)association
{
	NSXMLElement *carrier = association.element;
	BOOL input = association.propertyId != nil;
	NSString *sourceRef = input ? association.source.elementId : nil;
	NSString *targetRef = input ? association.propertyId : association.target.elementId;
	for (NSString *local in @[ @"sourceRef", @"targetRef" ]) {
		NSString *value = [local isEqualToString:@"sourceRef"] ? sourceRef : targetRef;
		NSXMLElement *child = WKDChild(carrier, WKDBpmnNamespace, local);
		NSString *now = [[child stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if (value != nil && child != nil && ![now isEqualToString:value]) {
			WKDSetText(child, value);
		}
	}
	if (!association.isDrawn) {
		return;
	}
	NSXMLElement *edge = association.diagramElement ?: [self newDiagramElement:@"BPMNEdge" for:association];
	NSArray *written = WKDChildren(edge, WKDDINamespace, @"waypoint");
	BOOL same = [written count] == [association.waypoints count];
	for (NSUInteger i = 0; same && i < [written count]; i++) {
		NSPoint point = [[association.waypoints objectAtIndex:i] pointValue];
		same = WKDSameNumber([written objectAtIndex:i], @"x", point.x) && WKDSameNumber([written objectAtIndex:i], @"y", point.y);
	}
	if (same) {
		return;
	}
	for (NSXMLElement *waypoint in written) {
		WKDDetach(waypoint);
	}
	for (NSValue *value in association.waypoints) {
		NSXMLElement *waypoint = WKDNewElement(self.document, WKDDINamespace, @"waypoint");
		WKDSetAttribute(waypoint, @"x", [NSString stringWithFormat:@"%.0f", [value pointValue].x]);
		WKDSetAttribute(waypoint, @"y", [NSString stringWithFormat:@"%.0f", [value pointValue].y]);
		WKDAddChild(edge, waypoint);
	}
}

/* The data objects the references refer to, beside them where there is
 * none of that id in their scope. */
- (void)keepDataObjectsOf:(NSArray<WKDModelElement *> *)present
{
	for (WKDModelElement *element in present) {
		WKDNode *node = [element isKindOfClass:[WKDNode class]] ? (WKDNode *)element : nil;
		NSXMLElement *scope = (NSXMLElement *)[node.element parent];
		if (node.dataObjectRef == nil || scope == nil) {
			continue;
		}
		BOOL there = NO;
		for (NSXMLElement *dataObject in WKDChildren(scope, WKDBpmnNamespace, @"dataObject")) {
			there = there || [WKDAttribute(dataObject, @"id") isEqualToString:node.dataObjectRef];
		}
		if (!there) {
			NSXMLElement *dataObject = WKDNewElement(self.document, WKDBpmnNamespace, @"dataObject");
			WKDSetAttribute(dataObject, @"id", node.dataObjectRef);
			WKDInsertChild(scope, dataObject, [node.element index]);
		}
	}
}

/* The data objects of references leaving that no reference left refers
 * to. */
- (void)removeDataObjectsOf:(NSArray<WKDModelElement *> *)leaving
{
	NSMutableSet *named = [NSMutableSet set];
	for (WKDNode *node in self.nodeList) {
		if (node.dataObjectRef != nil) {
			[named addObject:node.dataObjectRef];
		}
	}
	for (WKDModelElement *element in leaving) {
		WKDNode *node = [element isKindOfClass:[WKDNode class]] ? (WKDNode *)element : nil;
		if (node.dataObjectRef == nil || [named containsObject:node.dataObjectRef]) {
			continue;
		}
		for (NSXMLElement *dataObject in WKDChildren(node.carrierParent, WKDBpmnNamespace, @"dataObject")) {
			if ([WKDAttribute(dataObject, @"id") isEqualToString:node.dataObjectRef]) {
				WKDDetach(dataObject);
			}
		}
	}
}

#pragma mark Ids

/* Each carrier whose element the model gives another id renamed, and what
 * names it in the document -- references, flow lists, lane lists, the
 * diagram -- naming the new id. */
- (void)writeRenames
{
	NSMutableDictionary<NSString *, NSString *> *renamed = [NSMutableDictionary dictionary];
	for (WKDModelElement *element in [self.changedElements allObjects]) {
		NSString *written = WKDAttribute(element.element, @"id");
		if ([self containsElement:element] && written != nil && element.elementId != nil
		    && ![written isEqualToString:element.elementId] && element.carrierFrom == nil) {
			[renamed setObject:element.elementId forKey:written];
			WKDSetAttribute(element.element, @"id", element.elementId);
		}
	}
	if ([renamed count] == 0) {
		return;
	}
	NSArray *references = @[ @"sourceRef", @"targetRef", @"attachedToRef", @"default", @"bpmnElement", @"processRef",
	                         @"activityRef", @"messageRef", @"signalRef", @"errorRef", @"escalationRef" ];
	NSArray *texts = @[ @"incoming", @"outgoing", @"flowNodeRef", @"sourceRef", @"targetRef" ];
	NSMutableArray *pending = [NSMutableArray arrayWithObject:[self.document rootElement]];
	while ([pending count] > 0) {
		NSXMLElement *element = [pending lastObject];
		[pending removeLastObject];
		for (NSString *reference in references) {
			NSString *now = [renamed objectForKey:WKDAttribute(element, reference) ?: @""];
			if (now != nil) {
				WKDSetAttribute(element, reference, now);
			}
		}
		if (WKDIs(element, WKDBpmnNamespace, nil) && [texts containsObject:[element localName]]) {
			NSString *ref = [[element stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
			NSString *now = [renamed objectForKey:ref];
			if (now != nil) {
				WKDSetText(element, now);
			}
		}
		for (NSXMLNode *child in [element children]) {
			if ([child kind] == NSXMLElementKind) {
				[pending addObject:child];
			}
		}
	}
}

#pragma mark Pools and lanes

/* The collaboration's element; made, before the processes, when the model
 * has one and the document not. */
- (NSXMLElement *)collaborationElement
{
	NSXMLElement *root = [self.document rootElement];
	NSXMLElement *collaboration = WKDChild(root, WKDBpmnNamespace, @"collaboration");
	if (collaboration == nil && self.collaborationId != nil) {
		/* The one that left with the last pool, when it comes back. */
		collaboration = [WKDAttribute(self.collaborationCarrier, @"id") isEqualToString:self.collaborationId]
			? self.collaborationCarrier : WKDNewElement(self.document, WKDBpmnNamespace, @"collaboration");
		WKDSetAttribute(collaboration, @"id", self.collaborationId);
		NSXMLElement *first = WKDChild(root, WKDBpmnNamespace, @"process");
		WKDInsertChild(root, collaboration, first != nil ? [first index] : [root childCount]);
	}
	return collaboration;
}

/* A collaboration the model no longer has goes; the plane shows the
 * collaboration when there is one, the process when not. */
- (void)writeCollaboration
{
	NSXMLElement *root = [self.document rootElement];
	NSXMLElement *collaboration = WKDChild(root, WKDBpmnNamespace, @"collaboration");
	if (self.collaborationId == nil && collaboration != nil) {
		self.collaborationCarrier = collaboration;
		WKDDetach(collaboration);
		collaboration = nil;
	}
	NSString *shows = WKDAttribute(self.plane, @"bpmnElement");
	NSString *wanted = self.collaborationId != nil && collaboration != nil ? self.collaborationId : self.processId;
	if (self.plane != nil && wanted != nil && ![shows isEqualToString:wanted]
	    && ([shows isEqualToString:self.processId] || [shows isEqualToString:WKDAttribute(collaboration, @"id")]
	        || ![self documentHasId:shows])) {
		WKDWriteAttribute(self.plane, @"bpmnElement", wanted);
	}
}

- (BOOL)documentHasId:(NSString *)elementId
{
	if (elementId == nil) {
		return NO;
	}
	NSMutableArray *pending = [NSMutableArray arrayWithObject:[self.document rootElement]];
	while ([pending count] > 0) {
		NSXMLElement *element = [pending lastObject];
		[pending removeLastObject];
		if ([WKDAttribute(element, @"id") isEqualToString:elementId]) {
			return YES;
		}
		if (WKDIs(element, WKDBpmnDINamespace, @"BPMNDiagram")) {
			continue;
		}
		for (NSXMLNode *child in [element children]) {
			if ([child kind] == NSXMLElementKind) {
				[pending addObject:child];
			}
		}
	}
	return NO;
}

/* A pool's participant, after the collaboration's others; a lane in its
 * parent's lane set, or its process's, made when there is none, after the
 * lane before it. */
- (NSXMLElement *)newLaneElementFor:(WKDLane *)lane
{
	NSXMLElement *carrier = WKDNewElement(self.document, WKDBpmnNamespace, lane.isPool ? @"participant" : @"lane");
	WKDSetAttribute(carrier, @"id", lane.elementId);
	[self placeLane:lane carrier:carrier];
	return carrier;
}

- (void)placeLane:(WKDLane *)lane carrier:(NSXMLElement *)carrier
{
	if (lane.isPool) {
		NSXMLElement *collaboration = [self collaborationElement];
		NSUInteger index = 0;
		for (NSXMLElement *child in WKDChildren(collaboration, WKDBpmnNamespace, nil)) {
			NSString *local = [child localName];
			if ([local isEqualToString:@"documentation"] || [local isEqualToString:@"extensionElements"]
			    || [local isEqualToString:@"participant"]) {
				index = [child index] + 1;
			}
		}
		if (lane.carrierParent == collaboration) {
			index = MIN(lane.carrierIndex, [collaboration childCount]);
		}
		WKDInsertChild(collaboration, carrier, index);
		return;
	}
	NSXMLElement *holder = lane.parent != nil ? lane.parent.element : lane.process.element;
	NSString *local = lane.parent != nil ? @"childLaneSet" : @"laneSet";
	NSXMLElement *set = WKDChild(holder, WKDBpmnNamespace, local);
	if (set == nil) {
		/* The set it left, when it left with its last lane; else a new one. */
		NSXMLElement *left = lane.carrierParent;
		if (left != nil && [left parent] == nil && WKDIs(left, WKDBpmnNamespace, local)) {
			set = left;
		} else {
			set = WKDNewElement(self.document, WKDBpmnNamespace, local);
			WKDSetAttribute(set, @"id", [@"LaneSet_" stringByAppendingString:lane.parent.elementId ?: lane.process.elementId]);
		}
		WKDInsertChild(holder, set, lane.parent != nil ? [holder childCount] : WKDIndexForChild(holder, WKDBpmnNamespace, local));
	}
	NSArray<WKDLane *> *siblings = lane.parent != nil ? lane.parent.children : lane.process.topLanes;
	NSUInteger at = [siblings indexOfObjectIdenticalTo:lane];
	NSUInteger index = [set childCount];
	for (NSUInteger i = at; i != NSNotFound && i > 0; i--) {
		NSXMLElement *before = [siblings objectAtIndex:i - 1].element;
		if ([before parent] == set) {
			index = [before index] + 1;
			break;
		}
	}
	if (index == [set childCount]) {
		for (NSUInteger i = at + 1; at != NSNotFound && i < [siblings count]; i++) {
			NSXMLElement *after = [siblings objectAtIndex:i].element;
			if ([after parent] == set) {
				index = [after index];
				break;
			}
		}
	}
	WKDInsertChild(set, carrier, index);
}

- (void)writeLane:(WKDLane *)lane
{
	WKDWriteAttribute(lane.element, @"name", lane.name);
	if (lane.isPool) {
		WKDWriteAttribute(lane.element, @"processRef", lane.process.elementId
		                  ?: WKDAttribute(lane.element, @"processRef"));
	} else {
		NSMutableSet *wanted = [NSMutableSet setWithArray:[lane.nodeList valueForKey:@"elementId"]];
		NSMutableSet *known = [NSMutableSet set];
		NSMutableSet *listed = [NSMutableSet set];
		for (NSString *ref in WKDChildTexts(lane.element, @"flowNodeRef")) {
			[listed addObject:ref];
			if ([self knowsNode:ref]) {
				[known addObject:ref];
			}
		}
		NSMutableSet *others = [listed mutableCopy];
		[others minusSet:known];
		if (![known isEqualToSet:wanted] || ![others isEqualToSet:[NSSet setWithArray:lane.otherIds]]) {
			for (NSXMLElement *child in WKDChildren(lane.element, WKDBpmnNamespace, @"flowNodeRef")) {
				NSString *ref = [[child stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
				if ([self knowsNode:ref] ? ![wanted containsObject:ref] : ![lane.otherIds containsObject:ref]) {
					WKDDetach(child);
				}
			}
			[self insertRefs:[lane.nodeList valueForKey:@"elementId"] into:lane.element local:@"flowNodeRef"];
		}
	}
	[self writeShapeOf:lane bounds:lane.bounds hasBounds:lane.hasBounds labelBounds:NSZeroRect];
	NSXMLElement *shape = lane.diagramElement;
	if (shape != nil && [WKDAttribute(shape, @"isHorizontal") isEqualToString:@"false"] == lane.horizontal) {
		WKDWriteAttribute(shape, @"isHorizontal", lane.horizontal ? @"true" : @"false");
	}
}

#pragma mark The diagram

- (void)writeShapeOf:(WKDModelElement *)element bounds:(NSRect)bounds hasBounds:(BOOL)hasBounds labelBounds:(NSRect)label
{
	if (!hasBounds) {
		return;
	}
	NSXMLElement *shape = element.diagramElement;
	if (shape == nil) {
		shape = [self newDiagramElement:@"BPMNShape" for:element];
		if ([element isKindOfClass:[WKDLane class]]) {
			WKDWriteAttribute(shape, @"isHorizontal", ((WKDLane *)element).horizontal ? @"true" : @"false");
		}
	}
	NSXMLElement *box = WKDChild(shape, WKDDCNamespace, @"Bounds");
	if (box == nil) {
		box = WKDNewElement(self.document, WKDDCNamespace, @"Bounds");
		WKDInsertChild(shape, box, 0);
	}
	/* A container's shape is drawn expanded, as the editor has always
	 * written it whenever it placed one. */
	if (WKDWriteBounds(box, bounds) && [element isKindOfClass:[WKDNode class]]
	    && ((WKDNode *)element).isContainer) {
		WKDWriteAttribute(shape, @"isExpanded", @"true");
	}
	[self writeLabelBounds:label of:shape];
}

/* A label's bounds where the model has them; one the model has not is left
 * as it is. */
- (void)writeLabelBounds:(NSRect)rect of:(NSXMLElement *)diagramElement
{
	if (NSIsEmptyRect(rect)) {
		return;
	}
	NSXMLElement *label = WKDChild(diagramElement, WKDBpmnDINamespace, @"BPMNLabel");
	if (label == nil) {
		label = WKDNewElement(self.document, WKDBpmnDINamespace, @"BPMNLabel");
		WKDAddChild(diagramElement, label);
	}
	NSXMLElement *box = WKDChild(label, WKDDCNamespace, @"Bounds");
	if (box == nil) {
		box = WKDNewElement(self.document, WKDDCNamespace, @"Bounds");
		WKDAddChild(label, box);
	}
	WKDWriteBounds(box, rect);
}

- (NSXMLElement *)ensurePlane
{
	if (self.plane == nil) {
		/* The collaboration's, when there is one: its pools are shown. */
		NSString *processId = self.processId;
		NSString *shown = self.collaborationId ?: processId;
		NSXMLElement *diagram = WKDNewElement(self.document, WKDBpmnDINamespace, @"BPMNDiagram");
		WKDSetAttribute(diagram, @"id", [NSString stringWithFormat:@"BPMNDiagram_%@", processId]);
		NSXMLElement *plane = WKDNewElement(self.document, WKDBpmnDINamespace, @"BPMNPlane");
		WKDSetAttribute(plane, @"id", [NSString stringWithFormat:@"BPMNPlane_%@", processId]);
		WKDSetAttribute(plane, @"bpmnElement", shown);
		[diagram addChild:plane];
		WKDAddChild([self.document rootElement], diagram);
		self.plane = plane;
	}
	return self.plane;
}

/* A BPMNShape or BPMNEdge for the element, at the end of the plane, which
 * is made when the document has no diagram. */
- (NSXMLElement *)newDiagramElement:(NSString *)local for:(WKDModelElement *)element
{
	[self ensurePlane];
	NSXMLElement *diagramElement = WKDNewElement(self.document, WKDBpmnDINamespace, local);
	NSString *suffix = [local isEqualToString:@"BPMNShape"] ? @"Shape" : @"Edge";
	WKDSetAttribute(diagramElement, @"id", [NSString stringWithFormat:@"%@_%@", element.elementId, suffix]);
	WKDSetAttribute(diagramElement, @"bpmnElement", element.elementId);
	WKDAddChild(self.plane, diagramElement);
	element.diagramElement = diagramElement;
	return diagramElement;
}

@end
