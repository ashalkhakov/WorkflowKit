#import <XCTest/XCTest.h>
#import "WKDEditor.h"
#import "WKDProperties.h"
#import "WKDXML.h"
#import "WKDFixtures.h"
#if __has_include(<WorkflowKit/WorkflowKit.h>)
#import <WorkflowKit/WorkflowKit.h>
#else
#import "WorkflowKit.h"
#endif

@interface WKDPropertiesTests : XCTestCase
@end

@implementation WKDPropertiesTests

- (WKDEditor *)editorOf:(NSString *)xml
{
	return [[WKDEditor alloc] initWithDocument:WKDParse(xml) undoManager:nil];
}

/* The property of that label among the element's sections. */
- (WKDProperty *)property:(NSString *)label of:(NSString *)elementId in:(WKDEditor *)editor
{
	for (WKDSection *section in [WKDInspection sectionsIn:editor of:elementId]) {
		for (WKDProperty *property in section.properties) {
			if ([property.label isEqualToString:label]) {
				return property;
			}
		}
	}
	XCTFail(@"%@ has no %@", elementId, label);
	return nil;
}

- (void)set:(NSString *)label of:(NSString *)elementId to:(NSString *)value in:(WKDEditor *)editor
{
	NSString *reason = nil;
	XCTAssertTrue([[self property:label of:elementId in:editor] setValue:value in:editor of:elementId error:&reason],
	              @"%@: %@", label, reason);
}

- (NSString *)get:(NSString *)label of:(NSString *)elementId in:(WKDEditor *)editor
{
	return [[self property:label of:elementId in:editor] valueIn:editor of:elementId];
}

- (WFProcessDefinition *)engineRead:(WKDEditor *)editor
{
	NSError *error = nil;
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:[editor.document XMLString] error:&error];
	XCTAssertNotNil(definition, @"%@\n%@", error, [editor.document XMLString]);
	return definition;
}

- (void)testEachKindHasItsSections
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	NSArray *(^titles)(NSString *) = ^NSArray *(NSString *elementId) {
		return [[WKDInspection sectionsIn:editor of:elementId] valueForKey:@"title"];
	};
	XCTAssertEqualObjects(titles(@"review"), (@[ @"General", @"Assignment", @"Form", @"Input/Output", @"Loop",
	                                             @"Listeners", @"Continuation" ]));
	XCTAssertEqualObjects(titles(@"f3"), (@[ @"General", @"Flow", @"Listeners" ]));
	XCTAssertEqualObjects(titles(@"late"), (@[ @"General", @"Event", @"Input/Output", @"Listeners", @"Continuation" ]),
		@"a timer catch maps its outputs");
	XCTAssertEqualObjects(titles(@"order"), (@[ @"Process", @"Starting", @"Running", @"Models", @"Listeners" ]));
	XCTAssertEqualObjects(titles(@"start"), (@[ @"General", @"Form", @"Listeners", @"Continuation" ]));
	XCTAssertEqualObjects(titles(@"nothing"), @[]);
}

/* A catch event's outputs, a message or signal throw's inputs: what the
 * engine reads as their data. */
- (void)testAnEventsData
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	NSArray *(^labels)(NSString *) = ^NSArray *(NSString *elementId) {
		NSMutableArray *found = [NSMutableArray array];
		for (WKDSection *section in [WKDInspection sectionsIn:editor of:elementId]) {
			[found addObjectsFromArray:[section.properties valueForKey:@"label"]];
		}
		return found;
	};
	XCTAssertTrue([labels(@"late") containsObject:@"Outputs"]);
	XCTAssertFalse([labels(@"late") containsObject:@"Inputs"], @"a catch event has no inputs");
	XCTAssertFalse([labels(@"refused") containsObject:@"Inputs"], @"a none end event carries nothing");
	NSString *reason = nil;
	XCTAssertTrue([editor changeType:@"refused" to:[WKDNodeType type:@"endEvent"
	                                                eventDefinition:@"messageEventDefinition" title:nil]
	                           error:&reason], @"%@", reason);
	XCTAssertTrue([labels(@"refused") containsObject:@"Inputs"]);
	XCTAssertFalse([labels(@"refused") containsObject:@"Outputs"]);
}

/* A compensation throw: the activity it compensates, and whether it
 * waits for the handlers. */
- (void)testACompensationThrow
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	NSString *reason = nil;
	XCTAssertTrue([editor changeType:@"refused" to:[WKDNodeType type:@"endEvent"
	                                                eventDefinition:@"compensateEventDefinition" title:nil]
	                           error:&reason], @"%@", reason);
	XCTAssertEqualObjects([self get:@"Wait for completion" of:@"refused" in:editor], @"true");
	[self set:@"Wait for completion" of:@"refused" to:@"false" in:editor];
	[self set:@"Activity" of:@"refused" to:@"review" in:editor];
	NSXMLElement *definition = WKDChild([editor elementWithId:@"refused"], WKDBpmnNamespace, @"compensateEventDefinition");
	XCTAssertEqualObjects(WKDAttribute(definition, @"waitForCompletion"), @"false");
	XCTAssertEqualObjects(WKDAttribute(definition, @"activityRef"), @"review");
	WFEvent *end = (WFEvent *)[[self engineRead:editor] nodeWithId:@"refused"];
	XCTAssertFalse(end.waitsForCompletion);
	XCTAssertEqualObjects(end.activityRef, @"review");
}

- (void)testAttributesAreReadAndWritten
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	XCTAssertEqualObjects([self get:@"Candidate groups" of:@"review" in:editor], @"clerks");
	[self set:@"Assignee" of:@"review" to:@"ann" in:editor];
	[self set:@"Candidate groups" of:@"review" to:@"" in:editor];
	[self set:@"Name" of:@"review" to:@"Review the order" in:editor];
	NSXMLElement *review = [editor elementWithId:@"review"];
	XCTAssertEqualObjects(WKDAttribute(review, @"camunda:assignee"), @"ann");
	XCTAssertNil(WKDAttribute(review, @"camunda:candidateGroups"), @"emptied, it is gone");
	XCTAssertEqualObjects([editor.model nodeWithId:@"review"].name, @"Review the order");
	XCTAssertEqualObjects([[self engineRead:editor] nodeWithId:@"review"].name, @"Review the order");
}

- (void)testRenamingCarriesTheReferences
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	NSString *reason = nil;
	XCTAssertFalse([[self property:@"Id" of:@"ok" in:editor] setValue:@"review" in:editor of:@"ok" error:&reason]);
	XCTAssertTrue([reason rangeOfString:@"another"].location != NSNotFound, @"%@", reason);
	XCTAssertFalse([[self property:@"Id" of:@"ok" in:editor] setValue:@"1st" in:editor of:@"ok" error:&reason]);
	[self set:@"Id" of:@"ok" to:@"checked" in:editor];
	[self set:@"Id" of:@"f4" to:@"refusal" in:editor];
	WKDModel *diagram = editor.model;
	XCTAssertNotNil([diagram nodeWithId:@"checked"]);
	XCTAssertEqual([diagram flowWithId:@"f2"].target, [diagram nodeWithId:@"checked"]);
	XCTAssertTrue([diagram flowWithId:@"refusal"].isDefault, @"the gateway's default follows the flow");
	NSString *xml = [editor.document XMLString];
	XCTAssertTrue([xml rangeOfString:@"bpmnElement=\"checked\""].location != NSNotFound);
	XCTAssertTrue([xml rangeOfString:@"<bpmn:outgoing>refusal</bpmn:outgoing>"].location != NSNotFound);
	XCTAssertTrue(NSEqualRects([diagram nodeWithId:@"checked"].bounds, NSMakeRect(360, 93, 50, 50)), @"its shape too");
	[self engineRead:editor];
}

- (void)testAFlowsConditionAndDefault
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	XCTAssertEqualObjects([self get:@"Condition" of:@"f3" in:editor], @"=fine");
	XCTAssertEqualObjects([self get:@"Default flow" of:@"f4" in:editor], @"true");
	[self set:@"Condition" of:@"f4" to:@"=not(fine)" in:editor];
	[self set:@"Default flow" of:@"f3" to:@"true" in:editor];
	XCTAssertEqualObjects([self get:@"Default flow" of:@"f4" in:editor], @"false", @"one default at a time");
	[self set:@"Condition" of:@"f3" to:@"" in:editor];
	NSXMLElement *f4 = [editor elementWithId:@"f4"];
	NSXMLElement *condition = WKDChild(f4, WKDBpmnNamespace, @"conditionExpression");
	XCTAssertEqualObjects([condition stringValue], @"=not(fine)");
	XCTAssertEqualObjects(WKDAttribute(condition, @"xsi:type"), @"bpmn:tFormalExpression");
	WFProcessDefinition *definition = [self engineRead:editor];
	XCTAssertEqualObjects(((WFGateway *)[definition nodeWithId:@"ok"]).defaultFlowId, @"f3");
}

/* A complex gateway keeps its default, and its activation condition is a
 * formal expression the engine reads. */
- (void)testAComplexGatewaysActivationCondition
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	NSString *reason = nil;
	XCTAssertTrue([editor changeType:@"ok" to:[WKDNodeType type:@"complexGateway" eventDefinition:nil title:nil]
	                           error:&reason], @"%@", reason);
	WKDProperty *activation = [self property:@"Activation condition" of:@"ok" in:editor];
	XCTAssertTrue(activation.holdsExpression);
	XCTAssertEqual(activation.place, WFExpressionPlaceExpression);
	[self set:@"Activation condition" of:@"ok" to:@"=activationCount >= 1" in:editor];
	NSXMLElement *condition = WKDChild([editor elementWithId:@"ok"], WKDBpmnNamespace, @"activationCondition");
	XCTAssertEqualObjects([condition stringValue], @"=activationCount >= 1");
	XCTAssertEqualObjects(WKDAttribute(condition, @"xsi:type"), @"bpmn:tFormalExpression");
	WFGateway *gateway = (WFGateway *)[[self engineRead:editor] nodeWithId:@"ok"];
	XCTAssertEqual(gateway.kind, WFGatewayKindComplex);
	XCTAssertEqualObjects([gateway.activationCondition expressionString], @"activationCount >= 1");
	XCTAssertEqualObjects(gateway.defaultFlowId, @"f4", @"the default stays");
}

- (void)testAnAdHocSubprocess
{
	WKDEditor *editor = [self editorOf:
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" "
		 @"xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" id=\"d\">"
		 @"<bpmn:process id=\"p\" isExecutable=\"true\"><bpmn:startEvent id=\"s\"/>"
		 @"<bpmn:adHocSubProcess id=\"jot\"><bpmn:task id=\"write\"/></bpmn:adHocSubProcess>"
		 @"<bpmn:endEvent id=\"e\"/><bpmn:sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"jot\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"jot\" targetRef=\"e\"/></bpmn:process></bpmn:definitions>"];
	XCTAssertEqualObjects([self get:@"Ordering" of:@"jot" in:editor], @"Parallel");
	XCTAssertEqualObjects([self get:@"Cancel remaining instances" of:@"jot" in:editor], @"true");
	[self set:@"Ordering" of:@"jot" to:@"Sequential" in:editor];
	[self set:@"Cancel remaining instances" of:@"jot" to:@"false" in:editor];
	[self set:@"Completion condition" of:@"jot" to:@"done" in:editor];
	NSXMLElement *jot = [editor elementWithId:@"jot"];
	XCTAssertEqualObjects([[[jot children] lastObject] localName], @"completionCondition",
	                      @"after its flow elements, as BPMN's schema has it");
	WFSubProcess *node = (WFSubProcess *)[[self engineRead:editor] nodeWithId:@"jot"];
	XCTAssertTrue(node.isAdHoc);
	XCTAssertTrue(node.isSequential);
	XCTAssertFalse(node.cancelRemainingInstances);
	XCTAssertEqualObjects([node.completionCondition expressionString], @"done");
	[self set:@"Ordering" of:@"jot" to:@"Parallel" in:editor];
	XCTAssertNil(WKDAttribute(jot, @"ordering"));
}

/* Where the engine reads an expression, the inspector colours and checks
 * one, as the engine reads it there; and what the empty fields suggest is
 * something it reads. */
- (void)testExpressionsAreMarkedWhereTheEngineReadsThem
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	WKDProperty *condition = [self property:@"Condition" of:@"f3" in:editor];
	XCTAssertTrue(condition.holdsExpression);
	XCTAssertEqual(condition.place, WFExpressionPlaceExpression);
	WKDProperty *assignee = [self property:@"Assignee" of:@"review" in:editor];
	XCTAssertTrue(assignee.holdsExpression);
	XCTAssertEqual(assignee.place, WFExpressionPlaceAttribute);
	XCTAssertFalse([self property:@"Name" of:@"review" in:editor].holdsExpression);
	XCTAssertTrue([self property:@"When" of:@"late" in:editor].holdsExpression);
	[self set:@"Loop" of:@"review" to:@"parallel" in:editor];
	for (NSString *label in @[ @"Collection", @"Cardinality", @"Completion" ]) {
		WKDProperty *property = [self property:label of:@"review" in:editor];
		XCTAssertTrue(property.holdsExpression, @"%@", label);
		XCTAssertEqual(property.place, WFExpressionPlaceExpression, @"%@", label);
	}
	for (NSString *elementId in @[ @"f3", @"review", @"late", @"start" ]) {
		for (WKDSection *section in [WKDInspection sectionsIn:editor of:elementId]) {
			for (WKDProperty *property in section.properties) {
				if (property.holdsExpression && property.placeholder != nil) {
					XCTAssertNil([WFFeelExpression problemInText:property.placeholder place:property.place],
					             @"%@'s %@: %@", elementId, property.label, property.placeholder);
				}
			}
		}
	}
}

- (void)testAServiceTaskBecomesAnExternalTask
{
	WKDEditor *editor = [[WKDEditor alloc] initWithDocument:[WKDEditor newProcessDocument] undoManager:nil];
	NSString *task = [editor insertNodeOfType:@"serviceTask" eventDefinition:nil at:NSMakePoint(400, 200) error:NULL];
	NSString *end = [editor insertNodeOfType:@"endEvent" eventDefinition:nil at:NSMakePoint(600, 200) error:NULL];
	[editor connect:@"StartEvent_1" to:task error:NULL];
	[editor connect:task to:end error:NULL];
	[self set:@"Implementation" of:task to:@"external" in:editor];
	[self set:@"Topic" of:task to:@"charge" in:editor];
	XCTAssertEqualObjects([self get:@"Implementation" of:task in:editor], @"external");
	[self engineRead:editor];
	[self set:@"Implementation" of:task to:@"class" in:editor];
	XCTAssertNil(WKDAttribute([editor elementWithId:task], @"camunda:topic"), @"a delegate has no topic");
	XCTAssertNil(WKDAttribute([editor elementWithId:task], @"camunda:type"));
}

- (void)testATimersKindAndText
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	XCTAssertEqualObjects([self get:@"Timer" of:@"late" in:editor], @"timeDuration");
	XCTAssertEqualObjects([self get:@"When" of:@"late" in:editor], @"PT1H");
	[self set:@"Timer" of:@"late" to:@"timeCycle" in:editor];
	XCTAssertEqualObjects([self get:@"When" of:@"late" in:editor], @"PT1H", @"the text goes with it");
	[self set:@"When" of:@"late" to:@"R2/PT30M" in:editor];
	[self set:@"Interrupting" of:@"late" to:@"true" in:editor];
	NSXMLElement *late = [editor elementWithId:@"late"];
	NSXMLElement *timer = WKDChild(late, WKDBpmnNamespace, @"timerEventDefinition");
	XCTAssertNil(WKDChild(timer, WKDBpmnNamespace, @"timeDuration"));
	XCTAssertEqualObjects(WKDChildText(timer, WKDBpmnNamespace, @"timeCycle"), @"R2/PT30M");
	XCTAssertNil(WKDAttribute(late, @"cancelActivity"), @"interrupting is the default");
}

- (void)testAMessageIsReferredToByName
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	NSString *catch = [editor insertNodeOfType:@"intermediateCatchEvent" eventDefinition:@"messageEventDefinition"
	                                        at:NSMakePoint(900, 300) error:NULL];
	[self set:@"Message" of:catch to:@"paid" in:editor];
	[self set:@"Message" of:catch to:@"paid" in:editor];
	XCTAssertEqualObjects([self get:@"Message" of:catch in:editor], @"paid");
	NSArray *messages = WKDChildren([editor.document rootElement], WKDBpmnNamespace, @"message");
	XCTAssertEqual([messages count], (NSUInteger)1);
	XCTAssertEqualObjects(WKDAttribute(messages[0], @"name"), @"paid");
	NSXMLElement *definition = WKDChild([editor elementWithId:catch], WKDBpmnNamespace, @"messageEventDefinition");
	XCTAssertEqualObjects(WKDAttribute(definition, @"messageRef"), WKDAttribute(messages[0], @"id"));
	/* Another event naming the same message shares it. */
	NSString *other = [editor insertNodeOfType:@"intermediateCatchEvent" eventDefinition:@"messageEventDefinition"
	                                        at:NSMakePoint(1000, 300) error:NULL];
	[self set:@"Message" of:other to:@"paid" in:editor];
	XCTAssertEqual([WKDChildren([editor.document rootElement], WKDBpmnNamespace, @"message") count], (NSUInteger)1);
}

- (void)testMultiInstanceAndContinuations
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	[self set:@"Loop" of:@"review" to:@"sequential" in:editor];
	[self set:@"Collection" of:@"review" to:@"${clerks}" in:editor];
	[self set:@"Element variable" of:@"review" to:@"clerk" in:editor];
	[self set:@"Asynchronous before" of:@"review" to:@"true" in:editor];
	[self set:@"Exclusive" of:@"review" to:@"false" in:editor];
	[self set:@"Retry cycle" of:@"review" to:@"R5/PT1M" in:editor];
	XCTAssertEqualObjects([editor.model nodeWithId:@"review"].loop, @"sequential");
	NSXMLElement *review = [editor elementWithId:@"review"];
	XCTAssertEqualObjects([[[review children] lastObject] localName], @"multiInstanceLoopCharacteristics",
	                      @"loop characteristics last, as BPMN's schema has them");
	XCTAssertEqualObjects([self get:@"Retry cycle" of:@"review" in:editor], @"R5/PT1M");
	XCTAssertTrue([[[editor.document XMLString] substringFromIndex:0] rangeOfString:@"camunda:inputParameter"].location
	              != NSNotFound, @"the extensions there are kept");
	WFProcessDefinition *definition = [self engineRead:editor];
	WFFlowNode *node = [definition nodeWithId:@"review"];
	XCTAssertTrue(node.asyncBefore);
	XCTAssertFalse(node.exclusive);
	XCTAssertEqualObjects(node.retryTimeCycle, @"R5/PT1M");
	XCTAssertNotNil(node.multiInstance);

	/* Set in another order than BPMN's schema has them, and written in
	 * its order. */
	[self set:@"Collection" of:@"review" to:@"" in:editor];
	[self set:@"Element variable" of:@"review" to:@"" in:editor];
	[self set:@"Completion" of:@"review" to:@"nrOfCompletedInstances >= 2" in:editor];
	[self set:@"Output element" of:@"review" to:@"verdict" in:editor];
	[self set:@"Output collection" of:@"review" to:@"verdicts" in:editor];
	[self set:@"Cardinality" of:@"review" to:@"3" in:editor];
	[self set:@"Body asynchronous before" of:@"review" to:@"true" in:editor];
	[self set:@"Body asynchronous after" of:@"review" to:@"true" in:editor];
	[self set:@"Body exclusive" of:@"review" to:@"false" in:editor];
	NSXMLElement *characteristics = WKDChild([editor elementWithId:@"review"], WKDBpmnNamespace,
	                                         @"multiInstanceLoopCharacteristics");
	XCTAssertEqualObjects([[characteristics children] valueForKey:@"localName"],
	                      (@[ @"loopCardinality", @"loopDataOutputRef", @"outputDataItem", @"completionCondition" ]));
	XCTAssertEqualObjects([self get:@"Output collection" of:@"review" in:editor], @"verdicts");
	XCTAssertEqualObjects([self get:@"Output element" of:@"review" in:editor], @"verdict");
	WFMultiInstance *loop = [[[self engineRead:editor] nodeWithId:@"review"] multiInstance];
	XCTAssertEqualObjects(loop.outputCollection, @"verdicts");
	XCTAssertEqualObjects(loop.outputElement, @"verdict");
	XCTAssertTrue(loop.isAsyncBefore);
	XCTAssertTrue(loop.isAsyncAfter);
	XCTAssertFalse(loop.isExclusive);
	[self set:@"Output element" of:@"review" to:@"" in:editor];
	XCTAssertNil(WKDChild(characteristics, WKDBpmnNamespace, @"outputDataItem"));
	[self set:@"Output collection" of:@"review" to:@"" in:editor];
	XCTAssertEqualObjects([self get:@"Behavior" of:@"review" in:editor], @"All");
	[self set:@"Behavior" of:@"review" to:@"Complex" in:editor];
	XCTAssertEqualObjects(WKDAttribute(characteristics, @"behavior"), @"Complex");
	XCTAssertEqual([[[self engineRead:editor] nodeWithId:@"review"] multiInstance].behavior,
	               WFMultiInstanceBehaviorComplex);
	[self set:@"Behavior" of:@"review" to:@"All" in:editor];
	XCTAssertNil(WKDAttribute(characteristics, @"behavior"));
	[self set:@"Loop" of:@"review" to:@"" in:editor];
	XCTAssertNil(WKDChild([editor elementWithId:@"review"], WKDBpmnNamespace, @"multiInstanceLoopCharacteristics"));
}

/* A standard loop replaces a multi-instance one, and shows its own fields. */
- (void)testStandardLoops
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	NSArray *(^labels)(void) = ^NSArray *(void) {
		for (WKDSection *section in [WKDInspection sectionsIn:editor of:@"review"]) {
			if ([section.title isEqualToString:@"Loop"]) {
				return [section.properties valueForKey:@"label"];
			}
		}
		return nil;
	};
	XCTAssertEqualObjects(labels(), @[ @"Loop" ]);
	[self set:@"Loop" of:@"review" to:@"parallel" in:editor];
	[self set:@"Cardinality" of:@"review" to:@"3" in:editor];
	[self set:@"Loop" of:@"review" to:@"standard" in:editor];
	XCTAssertEqualObjects(labels(), (@[ @"Loop", @"Loop condition", @"Test before", @"Loop maximum" ]));
	NSXMLElement *review = [editor elementWithId:@"review"];
	XCTAssertNil(WKDChild(review, WKDBpmnNamespace, @"multiInstanceLoopCharacteristics"));
	[self set:@"Loop maximum" of:@"review" to:@"5" in:editor];
	[self set:@"Test before" of:@"review" to:@"true" in:editor];
	[self set:@"Loop condition" of:@"review" to:@"not(approved)" in:editor];
	XCTAssertEqualObjects([self get:@"Loop" of:@"review" in:editor], @"standard");
	XCTAssertEqualObjects([self get:@"Loop maximum" of:@"review" in:editor], @"5");
	XCTAssertEqualObjects([[[review children] lastObject] localName], @"standardLoopCharacteristics");
	XCTAssertEqualObjects([editor.model nodeWithId:@"review"].loop, @"standard");
	WFStandardLoop *loop = (WFStandardLoop *)[[[self engineRead:editor] nodeWithId:@"review"] multiInstance];
	XCTAssertTrue([loop isKindOfClass:[WFStandardLoop class]]);
	XCTAssertTrue(loop.isTestBefore);
	XCTAssertEqualObjects(loop.loopMaximum, @5);
	XCTAssertEqualObjects([loop.loopCondition expressionString], @"not(approved)");
	[self set:@"Loop" of:@"review" to:@"sequential" in:editor];
	XCTAssertNil(WKDChild(review, WKDBpmnNamespace, @"standardLoopCharacteristics"));
	XCTAssertNotNil(WKDChild(review, WKDBpmnNamespace, @"multiInstanceLoopCharacteristics"));
}

- (void)testAReceiveTaskThatStartsTheProcess
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	NSString *receive = [editor insertNodeOfType:@"receiveTask" eventDefinition:nil at:NSMakePoint(1000, 300)
	                                       error:NULL];
	XCTAssertNotNil(receive);
	XCTAssertEqualObjects([self get:@"Starts the process" of:receive in:editor], @"false");
	[self set:@"Starts the process" of:receive to:@"true" in:editor];
	XCTAssertEqualObjects(WKDAttribute([editor elementWithId:receive], @"instantiate"), @"true");
	[self set:@"Starts the process" of:receive to:@"false" in:editor];
	XCTAssertNil(WKDAttribute([editor elementWithId:receive], @"instantiate"));
}

/* A send task's message, which it sends as it completes: with no
 * implementation the engine takes it as it is. */
- (void)testASendTasksMessage
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	NSString *send = [editor insertNodeOfType:@"sendTask" eventDefinition:nil at:NSMakePoint(1000, 300) error:NULL];
	XCTAssertNotNil(send);
	[self set:@"Message" of:send to:@"order" in:editor];
	XCTAssertEqualObjects([self get:@"Message" of:send in:editor], @"order");
	NSString *ref = WKDAttribute([editor elementWithId:send], @"messageRef");
	XCTAssertNotNil(ref);
	BOOL named = NO;
	for (NSXMLElement *message in WKDChildren([editor.document rootElement], WKDBpmnNamespace, @"message")) {
		named = named || ([WKDAttribute(message, @"id") isEqualToString:ref]
		                  && [WKDAttribute(message, @"name") isEqualToString:@"order"]);
	}
	XCTAssertTrue(named);
}

- (void)testTheProcessItself
{
	WKDEditor *editor = [self editorOf:WKDUndrawnFile];
	[self set:@"Starter groups" of:@"purchase" to:@"buyers" in:editor];
	[self set:@"Name" of:@"purchase" to:@"Purchase" in:editor];
	XCTAssertEqualObjects([self get:@"Executable" of:@"purchase" in:editor], @"true");
	WFProcessDefinition *definition = [self engineRead:editor];
	XCTAssertEqualObjects(definition.name, @"Purchase");
}

/* The models and flows the process imports (ORMKit's), a row each, and a
 * user task done with one of their forms or flows' entries, chosen from
 * what is beside the process: the form key the engine is deployed with. */
- (void)testATaskIsDoneWithAnImportedModelsForm
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	WKDProperty *imports = [self property:@"Imported models and flows" of:@"order" in:editor];
	NSString *reason = nil;
	NSArray *rows = @[ [WKDRow rowWithValues:@[ @"Logbook.orm" ]], [WKDRow rowWithValues:@[ @"Records.flow" ]] ];
	XCTAssertTrue([imports setRows:rows in:editor of:@"order" master:NSNotFound error:&reason], @"%@", reason);
	XCTAssertEqualObjects([[imports rowsIn:editor of:@"order" master:NSNotFound] valueForKey:@"values"],
	                      (@[ @[ @"Logbook.orm" ], @[ @"Records.flow" ] ]));
	NSXMLElement *definitions = [editor.document rootElement];
	NSArray *written = WKDChildren(definitions, WKDBpmnNamespace, @"import");
	XCTAssertEqual([written count], (NSUInteger)2);
	XCTAssertEqualObjects(WKDAttribute([written lastObject], @"importType"), WFModelFormsFlowImportType);
	XCTAssertEqual([[definitions children] indexOfObject:[written firstObject]], (NSUInteger)0, @"first in definitions");
	XCTAssertEqualObjects([WFModelForms importsOfProcess:[editor.document XMLData]], (@[ @"Logbook.orm", @"Records.flow" ]));

	NSData *model = [@"<ormRoot:ORM2 xmlns:ormRoot=\"http://schemas.neumont.edu/ORM/2006-04/ORMRoot\" "
	                 @"xmlns:ormq=\"http://schemas.ormkit.org/2026-10/Queries\"><ormq:Queries>"
	                 @"<ormq:Query id=\"_q\" Name=\"RecordFillUp\" Kind=\"Form\"/></ormq:Queries></ormRoot:ORM2>"
		dataUsingEncoding:NSUTF8StringEncoding];
	NSData *flow = [@"<flow:Flow xmlns:flow=\"http://schemas.ormkit.org/2026-10/Flows\" Name=\"Records\">"
	                @"<flow:Entry Name=\"Start\" Screen=\"s\"/></flow:Flow>" dataUsingEncoding:NSUTF8StringEncoding];
	editor.resourcesBeside = ^NSDictionary *{
		return @{ @"Logbook.orm": model, @"Records.flow": flow };
	};
	WKDProperty *chosen = [self property:@"Model form" of:@"review" in:editor];
	XCTAssertEqualObjects(chosen.values, (@[ @"", @"ormkit:form:RecordFillUp", @"ormkit:flow:Records.flow#Start" ]));
	XCTAssertEqualObjects(chosen.titles, (@[ @"None", @"RecordFillUp (Logbook.orm)", @"Records: Start (Records.flow)" ]));
	[self set:@"Model form" of:@"review" to:@"ormkit:form:RecordFillUp" in:editor];
	XCTAssertEqualObjects([self get:@"Form key" of:@"review" in:editor], @"ormkit:form:RecordFillUp");
	XCTAssertEqualObjects([self get:@"Model form" of:@"review" in:editor], @"ormkit:form:RecordFillUp");
	WFProcessDefinition *definition = [self engineRead:editor];
	XCTAssertNotNil(definition);
	[self set:@"Model form" of:@"review" to:@"" in:editor];
	XCTAssertEqualObjects([self get:@"Form key" of:@"review" in:editor], @"", @"none: the key gone");
}

- (void)testAPropertyIsOneUndoStep
{
	NSUndoManager *undo = [[NSUndoManager alloc] init];
	[undo setGroupsByEvent:NO];
	WKDEditor *editor = [[WKDEditor alloc] initWithDocument:WKDParse(WKDModellerFile) undoManager:undo];
	NSString *before = [editor.document XMLString];
	[self set:@"Candidate groups" of:@"review" to:@"clerks" in:editor];
	XCTAssertFalse([undo canUndo], @"the value it has already: no change");
	[undo beginUndoGrouping];
	[self set:@"Id" of:@"ok" to:@"checked" in:editor];
	[undo endUndoGrouping];
	[undo undo];
	XCTAssertEqualObjects([editor.document XMLString], before);
}

@end
