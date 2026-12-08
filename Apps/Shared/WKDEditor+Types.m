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

- (void)becomeType:(WKDNodeType *)type
{
	[self willChange];
	WKDElementType *old = self.elementType, *now = type.elementType;
	NSArray *kept = [now.ownAttributes arrayByAddingObjectsFromArray:now.ownExtensions];
	NSArray *own = [old.ownAttributes arrayByAddingObjectsFromArray:old.ownExtensions];
	NSString *oldDefinition = self.eventDefinition, *newDefinition = [type.eventDefinition length] > 0 ? type.eventDefinition : nil;
	BOOL definitionChanges = !(oldDefinition == newDefinition || [oldDefinition isEqualToString:newDefinition]);
	/* What only the old type had, and what the old definition held. */
	for (WKDSetting *setting in [WKDSetting settingsOf:self]) {
		BOOL onlyOld = setting.xmlName != nil && [own containsObject:setting.xmlName] && ![kept containsObject:setting.xmlName];
		BOOL inOldDefinition = definitionChanges && setting.holder != nil && [setting.holder isEqualToString:oldDefinition];
		/* A message task's message is its own; a message event's its
		 * definition's. */
		BOOL message = [setting.key isEqualToString:@"messageRef"]
			&& (definitionChanges ? [oldDefinition isEqualToString:@"messageEventDefinition"] : NO);
		if (onlyOld || inOldDefinition || message) {
			[self setValue:[setting emptyValue] forKey:setting.key];
		}
	}
	if ([own containsObject:@"default"] && ![kept containsObject:@"default"]) {
		[self.model setDefaultFlow:nil ofNode:self];
	}
	if ([own containsObject:@"isInterrupting"] && ![kept containsObject:@"isInterrupting"]) {
		self.interrupting = YES;
	}
	self.type = type.type;
	self.kind = now.kind;
	self.eventDefinition = newDefinition;
	self.eventMarker = newDefinition;
}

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
	[self change:@"Change Type" with:^{
		[shape becomeType:type];
	}];
	return YES;
}

@end
