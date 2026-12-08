#import "WKDEditorPriv.h"
#import "WKDXML.h"
#import "WKDModelPriv.h"
#import "WKDJournal.h"

/*
 * Copying and pasting. What is copied is a BPMN document of its own -- a
 * process holding the copies, a diagram holding their shapes, and the
 * messages, signals, errors and escalations they name -- so that it can
 * be pasted into another document, or into another modeller as text.
 */

/* The attributes that name another element of the process, and the
 * top-level definitions an event or a task names. */
static NSArray<NSString *> *
WKDReferences(void)
{
	return @[ @"sourceRef", @"targetRef", @"attachedToRef", @"default", @"dataObjectRef" ];
}

static NSArray<NSString *> *
WKDDefinitionReferences(void)
{
	return @[ @"messageRef", @"signalRef", @"errorRef", @"escalationRef" ];
}

/* The element and every element below it, in document order. */
static NSArray<NSXMLElement *> *
WKDSelfAndBelow(NSXMLElement *element)
{
	NSMutableArray *all = [NSMutableArray arrayWithObject:element];
	for (NSXMLNode *child in [element children]) {
		if ([child kind] == NSXMLElementKind) {
			[all addObjectsFromArray:WKDSelfAndBelow((NSXMLElement *)child)];
		}
	}
	return all;
}

@implementation WKDEditor (WKDClipboard)

- (NSXMLDocument *)fragmentOfElements:(NSArray<NSString *> *)elementIds
{
	WKDModel *diagram = self.model;
	/* The nodes with what they hold and what is attached to them; a
	 * boundary event without its activity has nothing to sit on. */
	NSMutableSet *nodes = [NSMutableSet set];
	for (NSString *elementId in elementIds) {
		WKDNode *shape = [diagram nodeWithId:elementId];
		if (shape != nil && (shape.host == nil || [elementIds containsObject:shape.host.elementId])) {
			[nodes unionSet:shape.idsGoingWithIt];
		}
	}
	if ([nodes count] == 0) {
		return nil;
	}
	/* What goes at the copy's top: the nodes not inside another copied
	 * one, and the flows between copied nodes that are not either. */
	NSMutableArray *top = [NSMutableArray array];
	NSMutableSet *flows = [NSMutableSet set];
	for (WKDNode *shape in diagram.nodes) {
		if ([nodes containsObject:shape.elementId] && ![nodes containsObject:shape.parent.elementId ?: @""]) {
			[top addObject:shape.element];
		}
	}
	for (WKDFlow *connection in diagram.flows) {
		if ([nodes containsObject:connection.source.elementId] && [nodes containsObject:connection.target.elementId]) {
			[flows addObject:connection.elementId];
			if (![nodes containsObject:connection.target.parent.elementId ?: @""]) {
				[top addObject:connection.element];
			}
		}
	}

	NSXMLElement *root = [self.document rootElement];
	NSXMLElement *definitions = [[NSXMLElement alloc] initWithName:[root name] URI:[root URI]];
	for (NSXMLNode *namespace in [root namespaces]) {
		[definitions addNamespace:[namespace copy]];
	}
	WKDSetAttribute(definitions, @"id", @"Clipboard");
	WKDSetAttribute(definitions, @"targetNamespace", WKDAttribute(root, @"targetNamespace") ?: @"http://bpmn.io/schema/bpmn");
	NSXMLDocument *fragment = [[NSXMLDocument alloc] initWithRootElement:definitions];
	[fragment setCharacterEncoding:@"UTF-8"];
	NSXMLElement *process = WKDNewElement(fragment, WKDBpmnNamespace, @"process");
	WKDSetAttribute(process, @"id", @"Clipboard_process");
	WKDSetAttribute(process, @"isExecutable", @"true");

	NSMutableSet *named = [NSMutableSet set];
	NSMutableSet *copied = [NSMutableSet set];
	for (NSXMLElement *element in top) {
		NSXMLElement *copy = [element copy];
		for (NSXMLElement *below in WKDSelfAndBelow(copy)) {
			/* References to flows not copied go. */
			if ((WKDIs(below, WKDBpmnNamespace, @"incoming") || WKDIs(below, WKDBpmnNamespace, @"outgoing"))
			    && ![flows containsObject:[below stringValue]]) {
				WKDDetach(below);
				continue;
			}
			if (WKDAttribute(below, @"default") != nil && ![flows containsObject:WKDAttribute(below, @"default")]) {
				WKDSetAttribute(below, @"default", nil);
			}
			for (NSString *reference in WKDDefinitionReferences()) {
				if (WKDAttribute(below, reference) != nil) {
					[named addObject:WKDAttribute(below, reference)];
				}
			}
			if (WKDAttribute(below, @"id") != nil) {
				[copied addObject:WKDAttribute(below, @"id")];
			}
		}
		WKDAddChild(process, copy);
	}
	for (NSXMLElement *child in WKDChildren(root, WKDBpmnNamespace, nil)) {
		if ([named containsObject:WKDAttribute(child, @"id") ?: @""]) {
			[definitions addChild:[child copy]];
		}
	}
	WKDAddChild(definitions, process);

	NSXMLElement *diagramElement = WKDNewElement(fragment, WKDBpmnDINamespace, @"BPMNDiagram");
	WKDSetAttribute(diagramElement, @"id", @"Clipboard_diagram");
	NSXMLElement *plane = WKDNewElement(fragment, WKDBpmnDINamespace, @"BPMNPlane");
	WKDSetAttribute(plane, @"id", @"Clipboard_plane");
	WKDSetAttribute(plane, @"bpmnElement", @"Clipboard_process");
	for (NSXMLElement *source in WKDChildren(diagram.plane, WKDBpmnDINamespace, nil)) {
		if ([copied containsObject:WKDAttribute(source, @"bpmnElement") ?: @""]) {
			[plane addChild:[source copy]];
		}
	}
	WKDAddChild(diagramElement, plane);
	WKDAddChild(definitions, diagramElement);
	return fragment;
}

/* An id's prefix for a copy of the element: a node's as a new one gets,
 * a flow's Flow, anything else its own name's. */
static NSString *
WKDCopyPrefix(NSXMLElement *element)
{
	NSString *local = [element localName];
	if ([WKDElementType named:local].isNode) {
		return WKDIdPrefix(local);
	}
	if ([local isEqualToString:@"sequenceFlow"]) {
		return @"Flow";
	}
	return [[[local substringToIndex:1] uppercaseString] stringByAppendingString:[local substringFromIndex:1]];
}

- (NSArray<NSString *> *)paste:(NSXMLDocument *)fragment offset:(NSSize)offset error:(NSString **)reason
{
	NSXMLElement *from = WKDChild([fragment rootElement], WKDBpmnNamespace, @"process");
	NSArray *top = from != nil ? WKDChildren(from, WKDBpmnNamespace, nil) : @[];
	if ([top count] == 0 || self.model.process == nil) {
		if (reason != NULL) {
			*reason = self.model.process == nil ? @"The document has no process." : @"There is nothing to paste.";
		}
		return nil;
	}
	NSXMLElement *fromPlane = [WKDDescendants([fragment rootElement], WKDBpmnDINamespace, @"BPMNPlane") firstObject];
	/* Into the process of the pool the first of them lands in. */
	WKDProcess *into = self.model.process;
	NSMutableSet *topIds = [NSMutableSet set];
	for (NSXMLElement *element in top) {
		[topIds addObject:WKDAttribute(element, @"id") ?: @""];
	}
	for (NSXMLElement *shape in WKDChildren(fromPlane, WKDBpmnDINamespace, @"BPMNShape")) {
		NSXMLElement *bounds = WKDChild(shape, WKDDCNamespace, @"Bounds");
		if (bounds == nil || ![topIds containsObject:WKDAttribute(shape, @"bpmnElement") ?: @""]) {
			continue;
		}
		NSPoint centre = NSMakePoint(WKDNumber(bounds, @"x") + WKDNumber(bounds, @"width") / 2 + offset.width,
		                             WKDNumber(bounds, @"y") + WKDNumber(bounds, @"height") / 2 + offset.height);
		for (WKDLane *pool in self.model.pools) {
			if (pool.process != nil && pool.hasBounds && NSPointInRect(centre, pool.bounds)) {
				into = pool.process;
			}
		}
		break;
	}
	/* A copy of the fragment made ready: fresh ids, references to them,
	 * the diagram moved by the offset; definitions here already, of the
	 * same id and kind, left out. */
	NSXMLDocument *copy = WKDCopyDocument(fragment);
	NSXMLElement *copyRoot = [copy rootElement];
	NSMutableDictionary<NSString *, NSString *> *ids = [NSMutableDictionary dictionary];
	NSMutableSet *taken = [NSMutableSet set];
	NSString *(^fresh)(NSXMLElement *) = ^NSString *(NSXMLElement *element) {
		NSString *made = [self freshId:WKDCopyPrefix(element)];
		while ([taken containsObject:made]) {
			made = [self freshId:WKDCopyPrefix(element)];
		}
		[taken addObject:made];
		return made;
	};
	for (NSXMLElement *definition in WKDChildren(copyRoot, WKDBpmnNamespace, nil)) {
		NSString *definitionId = WKDAttribute(definition, @"id");
		if ([[definition localName] isEqualToString:@"process"] || definitionId == nil) {
			continue;
		}
		WKDDefinition *existing = [self.model definitionWithId:definitionId];
		if ([existing.kind isEqualToString:[definition localName]]) {
			[definition detach];
		} else if (existing != nil || [self.model takesId:definitionId]) {
			[ids setObject:fresh(definition) forKey:definitionId];
		}
	}
	NSXMLElement *copied = WKDChild(copyRoot, WKDBpmnNamespace, @"process");
	for (NSXMLElement *element in WKDChildren(copied, WKDBpmnNamespace, nil)) {
		for (NSXMLElement *below in WKDSelfAndBelow(element)) {
			NSString *old = WKDAttribute(below, @"id");
			if (old != nil) {
				[ids setObject:fresh(below) forKey:old];
			}
		}
	}
	for (NSXMLElement *below in WKDSelfAndBelow(copyRoot)) {
		NSString *old = WKDAttribute(below, @"id");
		BOOL shownElement = WKDIs(below, WKDBpmnDINamespace, @"BPMNShape") || WKDIs(below, WKDBpmnDINamespace, @"BPMNEdge");
		if (old != nil && [ids objectForKey:old] != nil && !shownElement) {
			WKDSetAttribute(below, @"id", [ids objectForKey:old]);
		}
		for (NSString *reference in [WKDReferences() arrayByAddingObjectsFromArray:WKDDefinitionReferences()]) {
			NSString *value = WKDAttribute(below, reference);
			if (value != nil && [ids objectForKey:value] != nil) {
				WKDSetAttribute(below, reference, [ids objectForKey:value]);
			}
		}
		NSString *text = [[below stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if ((WKDIs(below, WKDBpmnNamespace, @"incoming") || WKDIs(below, WKDBpmnNamespace, @"outgoing")
		     || WKDIs(below, WKDBpmnNamespace, @"sourceRef") || WKDIs(below, WKDBpmnNamespace, @"targetRef"))
		    && [ids objectForKey:text] != nil) {
			[below setStringValue:[ids objectForKey:text]];
		}
		if (shownElement) {
			NSString *shown = [ids objectForKey:WKDAttribute(below, @"bpmnElement") ?: @""];
			if (shown == nil) {
				[below detach];
				continue;
			}
			WKDSetAttribute(below, @"bpmnElement", shown);
			WKDSetAttribute(below, @"id", [NSString stringWithFormat:@"%@_di", shown]);
		}
		if (WKDIs(below, WKDDCNamespace, @"Bounds") || WKDIs(below, WKDDINamespace, @"waypoint")) {
			WKDSetAttribute(below, @"x", WKDFormat(WKDNumber(below, @"x") + offset.width));
			WKDSetAttribute(below, @"y", WKDFormat(WKDNumber(below, @"y") + offset.height));
		}
	}
	WKDModel *pasted = [WKDModel modelOfDocument:copy];
	if (pasted == nil) {
		if (reason != NULL) {
			*reason = @"There is nothing to paste.";
		}
		return nil;
	}
	NSMutableArray *added = [NSMutableArray array];
	for (NSXMLElement *element in WKDChildren(copied, WKDBpmnNamespace, nil)) {
		NSString *elementId = WKDAttribute(element, @"id");
		if ([pasted nodeWithId:elementId] != nil || [pasted flowWithId:elementId] != nil) {
			[added addObject:elementId];
		}
	}
	[self change:@"Paste" with:^{
		[self.model takeElementsOf:pasted into:into];
	}];
	return added;
}

@end
