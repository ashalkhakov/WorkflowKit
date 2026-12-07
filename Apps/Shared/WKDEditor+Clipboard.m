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
	return @[ @"sourceRef", @"targetRef", @"attachedToRef", @"default" ];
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
	WKDLogAttribute(self.model.journal, definitions, @"id", @"Clipboard");
	WKDLogAttribute(self.model.journal, definitions, @"targetNamespace", WKDAttribute(root, @"targetNamespace") ?: @"http://bpmn.io/schema/bpmn");
	NSXMLDocument *fragment = [[NSXMLDocument alloc] initWithRootElement:definitions];
	[fragment setCharacterEncoding:@"UTF-8"];
	NSXMLElement *process = WKDNewElement(fragment, WKDBpmnNamespace, @"process");
	WKDLogAttribute(self.model.journal, process, @"id", @"Clipboard_process");
	WKDLogAttribute(self.model.journal, process, @"isExecutable", @"true");

	NSMutableSet *named = [NSMutableSet set];
	NSMutableSet *copied = [NSMutableSet set];
	for (NSXMLElement *element in top) {
		NSXMLElement *copy = [element copy];
		for (NSXMLElement *below in WKDSelfAndBelow(copy)) {
			/* References to flows not copied go. */
			if ((WKDIs(below, WKDBpmnNamespace, @"incoming") || WKDIs(below, WKDBpmnNamespace, @"outgoing"))
			    && ![flows containsObject:[below stringValue]]) {
				WKDLogDetach(self.model.journal, below);
				continue;
			}
			if (WKDAttribute(below, @"default") != nil && ![flows containsObject:WKDAttribute(below, @"default")]) {
				WKDLogAttribute(self.model.journal, below, @"default", nil);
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
		WKDLogAdd(self.model.journal, process, copy);
	}
	for (NSXMLElement *child in WKDChildren(root, WKDBpmnNamespace, nil)) {
		if ([named containsObject:WKDAttribute(child, @"id") ?: @""]) {
			[definitions addChild:[child copy]];
		}
	}
	WKDLogAdd(self.model.journal, definitions, process);

	NSXMLElement *diagramElement = WKDNewElement(fragment, WKDBpmnDINamespace, @"BPMNDiagram");
	WKDLogAttribute(self.model.journal, diagramElement, @"id", @"Clipboard_diagram");
	NSXMLElement *plane = WKDNewElement(fragment, WKDBpmnDINamespace, @"BPMNPlane");
	WKDLogAttribute(self.model.journal, plane, @"id", @"Clipboard_plane");
	WKDLogAttribute(self.model.journal, plane, @"bpmnElement", @"Clipboard_process");
	for (NSXMLElement *source in WKDChildren(diagram.plane, WKDBpmnDINamespace, nil)) {
		if ([copied containsObject:WKDAttribute(source, @"bpmnElement") ?: @""]) {
			[plane addChild:[source copy]];
		}
	}
	WKDLogAdd(self.model.journal, diagramElement, plane);
	WKDLogAdd(self.model.journal, definitions, diagramElement);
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
	NSXMLElement *into = self.model.process;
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
	NSMutableArray *added = [NSMutableArray array];
	[self change:@"Paste" with:^{
		NSXMLElement *rootElement = [self.document rootElement];
		[self.model.journal willEditXML:rootElement];
		NSXMLDocument *document = self.document;
		NSXMLElement *root = [document rootElement];
		/* The definitions they name: the one of that id here when there is
		 * one of the same kind, else a copy. */
		NSMutableDictionary<NSString *, NSString *> *ids = [NSMutableDictionary dictionary];
		NSXMLElement *firstProcess = WKDChild(root, WKDBpmnNamespace, @"process");
		for (NSXMLElement *definition in WKDChildren([fragment rootElement], WKDBpmnNamespace, nil)) {
			NSString *definitionId = WKDAttribute(definition, @"id");
			if ([[definition localName] isEqualToString:@"process"] || definitionId == nil) {
				continue;
			}
			NSXMLElement *existing = [self elementWithId:definitionId];
			if (existing != nil && [[existing localName] isEqualToString:[definition localName]]) {
				continue;
			}
			NSXMLElement *copy = [definition copy];
			if (existing != nil) {
				NSString *fresh = [self freshId:WKDCopyPrefix(definition)];
				[ids setObject:fresh forKey:definitionId];
				WKDLogAttribute(self.model.journal, copy, @"id", fresh);
			}
			WKDAdoptInto(document, copy, fragment, root, firstProcess != nil ? [firstProcess index] : [root childCount]);
			/* The root's own XML is recorded round the whole paste. */
		}
		/* Everything pasted gets an id of its own. */
		NSMutableArray *copies = [NSMutableArray array];
		for (NSXMLElement *element in top) {
			NSXMLElement *copy = [element copy];
			for (NSXMLElement *below in WKDSelfAndBelow(copy)) {
				NSString *old = WKDAttribute(below, @"id");
				if (old != nil) {
					NSString *fresh = [self freshId:WKDCopyPrefix(below)];
					/* freshId reads the document; hold the new id against
					 * the next one until the copy is in it. */
					while ([[ids allValues] containsObject:fresh]) {
						fresh = [self freshId:WKDCopyPrefix(below)];
					}
					[ids setObject:fresh forKey:old];
				}
			}
			[copies addObject:copy];
		}
		for (NSXMLElement *copy in copies) {
			for (NSXMLElement *below in WKDSelfAndBelow(copy)) {
				NSString *old = WKDAttribute(below, @"id");
				if (old != nil && [ids objectForKey:old] != nil) {
					WKDLogAttribute(self.model.journal, below, @"id", [ids objectForKey:old]);
				}
				for (NSString *reference in [WKDReferences() arrayByAddingObjectsFromArray:WKDDefinitionReferences()]) {
					NSString *value = WKDAttribute(below, reference);
					if (value != nil && [ids objectForKey:value] != nil) {
						WKDLogAttribute(self.model.journal, below, reference, [ids objectForKey:value]);
					}
				}
				if ((WKDIs(below, WKDBpmnNamespace, @"incoming") || WKDIs(below, WKDBpmnNamespace, @"outgoing"))
				    && [ids objectForKey:[below stringValue]] != nil) {
					WKDLogText(self.model.journal, below, [ids objectForKey:[below stringValue]]);
				}
			}
			NSXMLElement *adopted = WKDAdoptInto(document, copy, fragment, into, [into childCount]);
			[self.model.journal didInsert:adopted into:(NSXMLElement *)[adopted parent] at:[adopted index]];
			[added addObject:WKDAttribute(adopted, @"id")];
		}
		/* Their shapes and edges, moved by the offset. */
		for (NSXMLElement *source in WKDChildren(fromPlane, WKDBpmnDINamespace, nil)) {
			NSString *shown = [ids objectForKey:WKDAttribute(source, @"bpmnElement") ?: @""];
			if (shown == nil) {
				continue;
			}
			NSXMLElement *copy = [source copy];
			WKDLogAttribute(self.model.journal, copy, @"bpmnElement", shown);
			WKDLogAttribute(self.model.journal, copy, @"id", [NSString stringWithFormat:@"%@_di", shown]);
			for (NSXMLElement *below in WKDSelfAndBelow(copy)) {
				if (WKDIs(below, WKDDCNamespace, @"Bounds") || WKDIs(below, WKDDINamespace, @"waypoint")) {
					WKDLogAttribute(self.model.journal, below, @"x", WKDFormat(WKDNumber(below, @"x") + offset.width));
					WKDLogAttribute(self.model.journal, below, @"y", WKDFormat(WKDNumber(below, @"y") + offset.height));
				}
			}
			NSXMLElement *plane = [self plane];
			NSXMLElement *adoptedShape = WKDAdoptInto(document, copy, fragment, plane, [plane childCount]);
			[self.model.journal didInsert:adoptedShape into:plane at:[adoptedShape index]];
		}
		[self.model.journal didEditXML:rootElement];
		self.needsSync = YES;
	}];
	return added;
}

@end
