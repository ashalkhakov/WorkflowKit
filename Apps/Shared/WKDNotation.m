#import "WKDNotation.h"
#import "WKDXML.h"

@implementation WKDElementType

+ (WKDElementType *)type:(NSString *)name kind:(WKDShapeKind)kind title:(NSString *)title
{
	WKDElementType *type = [[WKDElementType alloc] init];
	type->_name = [name copy];
	type->_kind = kind;
	type->_isNode = YES;
	type->_title = [title copy];
	type->_ownAttributes = @[];
	type->_ownExtensions = @[];
	return type;
}

static NSDictionary<NSString *, WKDElementType *> *
WKDElementTypes(void)
{
	static NSDictionary *types;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSMutableDictionary *table = [NSMutableDictionary dictionary];
		NSArray *kinds = @[
			@[ @(WKDShapeEvent), @[ @[ @"startEvent", @"Start Event" ], @[ @"endEvent", @"End Event" ],
			                        @[ @"intermediateCatchEvent", @"Catch Event" ],
			                        @[ @"intermediateThrowEvent", @"Throw Event" ],
			                        @[ @"boundaryEvent", @"Boundary Event" ] ] ],
			@[ @(WKDShapeActivity), @[ @[ @"task", @"Task" ], @[ @"userTask", @"User Task" ],
			                           @[ @"serviceTask", @"Service Task" ], @[ @"scriptTask", @"Script Task" ],
			                           @[ @"sendTask", @"Send Task" ], @[ @"receiveTask", @"Receive Task" ],
			                           @[ @"manualTask", @"Manual Task" ],
			                           @[ @"businessRuleTask", @"Business Rule Task" ],
			                           @[ @"callActivity", @"Call Activity" ], @[ @"subProcess", @"Subprocess" ],
			                           @[ @"transaction", @"Transaction" ],
			                           @[ @"adHocSubProcess", @"Ad-hoc Subprocess" ] ] ],
			@[ @(WKDShapeGateway), @[ @[ @"exclusiveGateway", @"Exclusive Gateway" ],
			                          @[ @"parallelGateway", @"Parallel Gateway" ],
			                          @[ @"inclusiveGateway", @"Inclusive Gateway" ],
			                          @[ @"eventBasedGateway", @"Event-based Gateway" ],
			                          @[ @"complexGateway", @"Complex Gateway" ] ] ],
			@[ @(WKDShapeArtifact), @[ @[ @"textAnnotation", @"Text Annotation" ],
			                           @[ @"dataObjectReference", @"Data Object" ],
			                           @[ @"dataStoreReference", @"Data Store" ] ] ],
		];
		for (NSArray *kind in kinds) {
			for (NSArray *named in [kind lastObject]) {
				WKDElementType *type = [WKDElementType type:named[0] kind:[kind[0] integerValue] title:named[1]];
				[table setObject:type forKey:type.name];
			}
		}
		NSArray *delegate = @[ @"camunda:class", @"camunda:delegateExpression", @"camunda:expression",
		                       @"camunda:resultVariable", @"camunda:type", @"camunda:topic", @"camunda:taskPriority",
		                       @"implementation" ];
		NSDictionary *attributes = @{
			@"userTask": @[ @"camunda:assignee", @"camunda:candidateUsers", @"camunda:candidateGroups",
			                @"camunda:dueDate", @"camunda:followUpDate", @"camunda:priority", @"camunda:formKey",
			                @"camunda:formHandlerClass" ],
			@"serviceTask": delegate,
			@"sendTask": [delegate arrayByAddingObject:@"messageRef"],
			@"businessRuleTask": [delegate arrayByAddingObjectsFromArray:@[
				@"camunda:decisionRef", @"camunda:decisionRefBinding", @"camunda:decisionRefVersion",
				@"camunda:decisionRefVersionTag", @"camunda:decisionRefTenantId", @"camunda:mapDecisionResult" ]],
			@"scriptTask": @[ @"scriptFormat", @"camunda:resultVariable", @"camunda:resource" ],
			@"receiveTask": @[ @"messageRef" ],
			@"callActivity": @[ @"calledElement", @"camunda:calledElementBinding", @"camunda:calledElementVersion",
			                    @"camunda:calledElementVersionTag", @"camunda:calledElementTenantId",
			                    @"camunda:caseRef", @"camunda:caseBinding", @"camunda:caseVersion",
			                    @"camunda:caseTenantId", @"camunda:variableMappingClass",
			                    @"camunda:variableMappingDelegateExpression" ],
			@"startEvent": @[ @"camunda:formKey", @"camunda:formHandlerClass", @"camunda:initiator",
			                  @"isInterrupting" ],
			@"exclusiveGateway": @[ @"default" ],
			@"inclusiveGateway": @[ @"default" ],
			@"complexGateway": @[ @"default" ],
		};
		NSArray *fields = @[ @"field", @"connector" ];
		NSDictionary *extensions = @{
			@"userTask": @[ @"formData", @"taskListener" ],
			@"startEvent": @[ @"formData" ],
			@"serviceTask": fields,
			@"sendTask": fields,
			@"businessRuleTask": fields,
			@"callActivity": @[ @"in", @"out" ],
		};
		for (WKDElementType *type in [table allValues]) {
			type->_ownAttributes = [attributes objectForKey:type.name] ?: @[];
			type->_ownExtensions = [extensions objectForKey:type.name] ?: @[];
			type->_isContainer = [@[ @"subProcess", @"transaction", @"adHocSubProcess" ] containsObject:type.name];
			type->_holdsForm = [@[ @"userTask", @"startEvent" ] containsObject:type.name];
			type->_evaluatesDecision = [type.name isEqualToString:@"businessRuleTask"];
		}
		types = table;
	});
	return types;
}

+ (WKDElementType *)named:(NSString *)name
{
	WKDElementType *type = name != nil ? [WKDElementTypes() objectForKey:name] : nil;
	if (type == nil) {
		type = [WKDElementType type:name kind:WKDShapeArtifact title:name];
		type->_isNode = NO;
	}
	return type;
}

- (NSString *)idPrefix
{
	if (!_isNode) {
		return nil;
	}
	switch (_kind) {
	case WKDShapeEvent:
		return @"Event";
	case WKDShapeGateway:
		return @"Gateway";
	case WKDShapeArtifact:
		/* As a modeller names them: TextAnnotation_..., DataObjectReference_... */
		return [[[_name substringToIndex:1] uppercaseString] stringByAppendingString:[_name substringFromIndex:1]];
	default:
		return @"Activity";
	}
}

- (NSSize)defaultSize
{
	if (_isContainer) {
		return NSMakeSize(350, 200);
	}
	switch (_kind) {
	case WKDShapeEvent:
		return NSMakeSize(36, 36);
	case WKDShapeGateway:
		return NSMakeSize(50, 50);
	case WKDShapeArtifact:
		return [_name isEqualToString:@"dataObjectReference"] ? NSMakeSize(36, 50)
			: [_name isEqualToString:@"dataStoreReference"] ? NSMakeSize(50, 50) : NSMakeSize(100, 30);
	default:
		return NSMakeSize(100, 80);
	}
}

@end

@implementation WKDNodeType

+ (instancetype)type:(NSString *)type eventDefinition:(NSString *)eventDefinition title:(NSString *)title
{
	WKDNodeType *nodeType = [[self alloc] init];
	nodeType->_type = [type copy];
	nodeType->_eventDefinition = [eventDefinition length] > 0 ? [eventDefinition copy] : nil;
	nodeType->_title = [title copy];
	return nodeType;
}

+ (instancetype)type:(NSString *)type eventDefinition:(NSString *)eventDefinition
{
	NSDictionary *words = @{ @"messageEventDefinition": @"Message ", @"timerEventDefinition": @"Timer ",
	                         @"signalEventDefinition": @"Signal ", @"conditionalEventDefinition": @"Conditional ",
	                         @"errorEventDefinition": @"Error ", @"escalationEventDefinition": @"Escalation ",
	                         @"compensateEventDefinition": @"Compensation ", @"linkEventDefinition": @"Link ",
	                         @"terminateEventDefinition": @"Terminate ", @"cancelEventDefinition": @"Cancel " };
	NSString *word = [eventDefinition length] > 0 ? [words objectForKey:eventDefinition] ?: @"" : @"";
	return [self type:type eventDefinition:eventDefinition
	            title:[word stringByAppendingString:[WKDElementType named:type].title ?: type]];
}

+ (NSArray<WKDNodeType *> *)paletteTypes
{
	NSMutableArray *types = [NSMutableArray array];
	for (NSArray *tool in @[
		@[ @"startEvent", @"" ], @[ @"startEvent", @"timerEventDefinition" ],
		@[ @"startEvent", @"messageEventDefinition" ], @[ @"endEvent", @"" ],
		@[ @"endEvent", @"errorEventDefinition" ], @[ @"endEvent", @"terminateEventDefinition" ],
		@[ @"intermediateCatchEvent", @"timerEventDefinition" ],
		@[ @"intermediateCatchEvent", @"messageEventDefinition" ],
		@[ @"intermediateCatchEvent", @"signalEventDefinition" ],
		@[ @"intermediateThrowEvent", @"messageEventDefinition" ],
		@[ @"boundaryEvent", @"timerEventDefinition" ], @[ @"boundaryEvent", @"messageEventDefinition" ],
		@[ @"boundaryEvent", @"errorEventDefinition" ],
		@[ @"task", @"" ], @[ @"userTask", @"" ], @[ @"serviceTask", @"" ], @[ @"scriptTask", @"" ],
		@[ @"sendTask", @"" ], @[ @"receiveTask", @"" ], @[ @"businessRuleTask", @"" ], @[ @"manualTask", @"" ],
		@[ @"callActivity", @"" ], @[ @"subProcess", @"" ], @[ @"transaction", @"" ], @[ @"adHocSubProcess", @"" ],
		@[ @"exclusiveGateway", @"" ], @[ @"parallelGateway", @"" ], @[ @"inclusiveGateway", @"" ],
		@[ @"eventBasedGateway", @"" ], @[ @"complexGateway", @"" ] ]) {
		[types addObject:[self type:tool[0] eventDefinition:tool[1]]];
	}
	return types;
}

- (WKDElementType *)elementType
{
	return [WKDElementType named:_type];
}

- (BOOL)isEqual:(id)other
{
	if (![other isKindOfClass:[WKDNodeType class]]) {
		return NO;
	}
	WKDNodeType *that = other;
	return [_type isEqualToString:that.type]
		&& (_eventDefinition == that.eventDefinition || [_eventDefinition isEqualToString:that.eventDefinition]);
}

- (NSUInteger)hash
{
	return [_type hash] ^ [_eventDefinition hash];
}

- (NSString *)description
{
	return _eventDefinition != nil ? [NSString stringWithFormat:@"%@/%@", _type, _eventDefinition] : _type;
}

@end

NSRect
WKDNodeLabelRect(NSString *type, NSRect rect)
{
	WKDShapeKind kind = [WKDElementType named:type].kind;
	BOOL data = [type isEqualToString:@"dataObjectReference"] || [type isEqualToString:@"dataStoreReference"];
	if (kind != WKDShapeEvent && kind != WKDShapeGateway && !data) {
		return NSZeroRect;
	}
	return NSMakeRect(NSMidX(rect) - 50, NSMaxY(rect) + 2, 100, 30);
}

const double WKDLaneBandWidth = 30;

NSRect
WKDLaneBandRect(NSRect rect, BOOL horizontal)
{
	return horizontal ? NSMakeRect(NSMinX(rect), NSMinY(rect), MIN(WKDLaneBandWidth, NSWidth(rect)), NSHeight(rect))
	                  : NSMakeRect(NSMinX(rect), NSMinY(rect), NSWidth(rect), MIN(WKDLaneBandWidth, NSHeight(rect)));
}

NSRect
WKDLaneNameRect(NSRect rect, BOOL horizontal, BOOL blackBox)
{
	return blackBox ? rect : WKDLaneBandRect(rect, horizontal);
}

NSRect
WKDFlowLabelRect(NSArray<NSValue *> *points)
{
	if ([points count] < 2) {
		return NSZeroRect;
	}
	NSUInteger middle = ([points count] - 1) / 2;
	NSPoint a = [[points objectAtIndex:middle] pointValue], b = [[points objectAtIndex:middle + 1] pointValue];
	return NSMakeRect((a.x + b.x) / 2 - 50, (a.y + b.y) / 2 - 20, 100, 18);
}
