#import "WKDEditorPriv.h"
#import "WKDXML.h"
#import "WKDModelPriv.h"
#import "WKDJournal.h"

/* The node types of the element type with each of the definitions given:
 * "" for a none event, none for a type without definitions. */
static NSArray<WKDNodeType *> *
WKDEvents(NSString *type, NSArray<NSString *> *definitions)
{
	NSMutableArray *types = [NSMutableArray array];
	for (NSString *definition in definitions) {
		[types addObject:[WKDNodeType type:type eventDefinition:definition]];
	}
	return types;
}

static NSArray<WKDNodeType *> *
WKDTypes(NSArray<NSString *> *names)
{
	NSMutableArray *types = [NSMutableArray array];
	for (NSString *name in names) {
		[types addObject:[WKDNodeType type:name eventDefinition:nil]];
	}
	return types;
}

static NSArray<WKDNodeType *> *
WKDTasks(void)
{
	return WKDTypes(@[ @"task", @"userTask", @"serviceTask", @"scriptTask", @"sendTask", @"receiveTask",
	                   @"businessRuleTask", @"manualTask", @"callActivity" ]);
}

static NSArray<WKDNodeType *> *
WKDGateways(void)
{
	return WKDTypes(@[ @"exclusiveGateway", @"parallelGateway", @"inclusiveGateway", @"eventBasedGateway",
	                   @"complexGateway" ]);
}

@implementation WKDNode (WKDTypes)

- (NSArray<WKDNodeType *> *)typesItMayBecome
{
	WKDNode *shape = self;
	switch (shape.kind) {
	case WKDShapeActivity:
		return shape.isContainer ? @[] : WKDTasks();
	case WKDShapeGateway:
		return WKDGateways();
	case WKDShapeEvent:
		break;
	default:
		return @[];
	}
	if ([shape.type isEqualToString:@"boundaryEvent"]) {
		NSMutableArray *boundaries = [@[ @"messageEventDefinition", @"timerEventDefinition", @"signalEventDefinition",
		                                 @"conditionalEventDefinition", @"errorEventDefinition",
		                                 @"escalationEventDefinition", @"compensateEventDefinition" ] mutableCopy];
		/* A transaction's cancel is caught on it alone. */
		if ([shape.host.type isEqualToString:@"transaction"]) {
			[boundaries addObject:@"cancelEventDefinition"];
		}
		return WKDEvents(@"boundaryEvent", boundaries);
	}
	BOOL incoming = NO, outgoing = NO;
	for (WKDFlow *connection in [shape.incoming arrayByAddingObjectsFromArray:shape.outgoing]) {
		if (!connection.isSequenceFlow) {
			continue;
		}
		incoming = incoming || connection.target == shape;
		outgoing = outgoing || connection.source == shape;
	}
	NSMutableArray *types = [NSMutableArray array];
	if (!incoming) {
		NSMutableArray *starts = [@[ @"", @"messageEventDefinition", @"timerEventDefinition", @"signalEventDefinition",
		                            @"conditionalEventDefinition" ] mutableCopy];
		if (shape.parent.eventSubProcess) {
			[starts addObjectsFromArray:@[ @"errorEventDefinition", @"escalationEventDefinition" ]];
			/* A compensation event subprocess compensates the subprocess it
			 * is in. */
			if (shape.parent.parent.isContainer
			    && !shape.parent.parent.eventSubProcess) {
				[starts addObject:@"compensateEventDefinition"];
			}
		}
		[types addObjectsFromArray:WKDEvents(@"startEvent", starts)];
	}
	[types addObjectsFromArray:WKDEvents(@"intermediateCatchEvent", @[ @"messageEventDefinition", @"timerEventDefinition", @"signalEventDefinition",
	                                        @"conditionalEventDefinition", @"linkEventDefinition" ])];
	[types addObjectsFromArray:WKDEvents(@"intermediateThrowEvent", @[ @"", @"messageEventDefinition", @"signalEventDefinition",
	                                        @"escalationEventDefinition", @"compensateEventDefinition",
	                                        @"linkEventDefinition" ])];
	if (!outgoing) {
		NSMutableArray *ends = [@[ @"", @"messageEventDefinition", @"errorEventDefinition", @"signalEventDefinition",
		                           @"escalationEventDefinition", @"compensateEventDefinition",
		                           @"terminateEventDefinition" ] mutableCopy];
		/* A cancel end event is only ever directly in a transaction. */
		if ([shape.parent.type isEqualToString:@"transaction"]) {
			[ends addObject:@"cancelEventDefinition"];
		}
		[types addObjectsFromArray:WKDEvents(@"endEvent", ends)];
	}
	return types;
}

@end

@implementation WKDEditor (WKDTypes)

- (NSArray<WKDNodeType *> *)typesFor:(NSString *)elementId
{
	return [[self.model nodeWithId:elementId] typesItMayBecome] ?: @[];
}


/* The attribute's name as the document writes it: camunda:x by the
 * prefix it gives camunda's namespace. */
static void
WKDRemoveOwnAttribute(WKDJournal *journal, NSXMLElement *element, NSString *name)
{
	if ([name hasPrefix:@"camunda:"]) {
		NSXMLNode *attribute = [element attributeForLocalName:[name substringFromIndex:8] URI:WKDCamundaNamespace];
		if (attribute != nil) {
			WKDLogAttribute(journal, element, [attribute name], nil);
		}
	} else {
		WKDLogAttribute(journal, element, name, nil);
	}
}

- (BOOL)changeType:(NSString *)elementId to:(WKDNodeType *)type error:(NSString **)reason
{
	WKDNode *shape = [self.model nodeWithId:elementId];
	WKDNodeType *now = shape != nil ? [WKDNodeType type:shape.type eventDefinition:shape.eventDefinition title:nil] : nil;
	if (shape == nil || type == nil || ![[self typesFor:elementId] containsObject:type]) {
		if (reason != NULL) {
			*reason = shape == nil ? @"There is no such node." : @"The node cannot become that.";
		}
		return NO;
	}
	if ([now isEqual:type]) {
		return YES;
	}
	NSString *oldType = shape.type;
	[self change:@"Change Type" with:^{
		self.needsSync = YES;
		NSXMLDocument *document = self.document;
		NSXMLElement *element = shape.element;
		/* What only the old type had. */
		WKDElementType *old = [WKDElementType named:oldType];
		NSArray *kept = type.elementType.ownAttributes;
		for (NSString *name in old.ownAttributes) {
			if (![kept containsObject:name]) {
				WKDRemoveOwnAttribute(self.model.journal, element, name);
			}
		}
		NSArray *keptExtensions = type.elementType.ownExtensions;
		NSXMLElement *extensionElements = WKDChild(element, WKDBpmnNamespace, @"extensionElements");
		for (NSString *local in old.ownExtensions) {
			if (![keptExtensions containsObject:local]) {
				for (NSXMLElement *extension in WKDChildren(extensionElements, WKDCamundaNamespace, local)) {
					WKDLogDetach(self.model.journal, extension);
				}
			}
		}
		if (extensionElements != nil && [extensionElements childCount] == 0) {
			WKDLogDetach(self.model.journal, extensionElements);
		}
		if ([oldType isEqualToString:@"scriptTask"]) {
			for (NSXMLElement *script in WKDChildren(element, WKDBpmnNamespace, @"script")) {
				WKDLogDetach(self.model.journal, script);
			}
		}
		/* The new name, in the namespace and prefix it had. */
		NSString *prefix = [element prefix];
		[element setName:[prefix length] > 0 ? [NSString stringWithFormat:@"%@:%@", prefix, type.type] : type.type];
		/* An event's definition: the old one goes, the new one comes. */
		if (![shape.eventDefinition ?: @"" isEqualToString:type.eventDefinition ?: @""]) {
			for (NSXMLElement *child in WKDChildren(element, WKDBpmnNamespace, nil)) {
				if ([[child localName] hasSuffix:@"EventDefinition"]) {
					WKDLogDetach(self.model.journal, child);
				}
			}
			if (type.eventDefinition != nil) {
				NSXMLElement *definition = WKDNewElement(document, WKDBpmnNamespace, type.eventDefinition);
				NSString *local = type.eventDefinition;
				WKDLogAttribute(self.model.journal, definition, @"id", [self freshId:[[[local substringToIndex:1] uppercaseString]
				                                                     stringByAppendingString:[local substringFromIndex:1]]]);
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
				WKDLogInsert(self.model.journal, element, definition, index);
			}
		}
	}];
	return YES;
}

@end
