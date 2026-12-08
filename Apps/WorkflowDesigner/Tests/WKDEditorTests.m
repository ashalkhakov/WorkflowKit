#import <XCTest/XCTest.h>
#import "WKDEditor.h"
#import "WKDXML.h"
#import "WKDFixtures.h"
#if __has_include(<WorkflowKit/WorkflowKit.h>)
#import <WorkflowKit/WorkflowKit.h>
#else
#import "WorkflowKit.h"
#endif

@interface WKDEditorTests : XCTestCase
@end

@implementation WKDEditorTests
{
	NSUndoManager *_undo;
}

- (void)setUp
{
	[super setUp];
	_undo = [[NSUndoManager alloc] init];
	/* Each change its own step, as the run loop's events make them. */
	[_undo setGroupsByEvent:NO];
}

- (WKDEditor *)editorOf:(NSString *)xml
{
	return [[WKDEditor alloc] initWithDocument:WKDParse(xml) undoManager:nil];
}

/* The change, as one undo step. */
- (void)step:(void (^)(void))change
{
	[_undo beginUndoGrouping];
	change();
	[_undo endUndoGrouping];
}

/* What the engine makes of the document: nil, with the error, when it
 * would not deploy it. */
- (WFProcessDefinition *)engineRead:(WKDEditor *)editor
{
	NSError *error = nil;
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:[editor.document XMLString] error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

static NSArray *
WKDReferences(NSXMLElement *node, NSString *local)
{
	return [WKDChildren(node, WKDBpmnNamespace, local) valueForKey:@"stringValue"];
}

- (void)testANewProcessIsAStartEvent
{
	WKDEditor *editor = [[WKDEditor alloc] initWithDocument:[WKDEditor newProcessDocument] undoManager:nil];
	XCTAssertEqual([editor.model.nodes count], (NSUInteger)1);
	XCTAssertTrue([editor.model.nodes.firstObject hasBounds]);
	XCTAssertTrue(WKDAttribute(editor.model.process.element, @"isExecutable") != nil);
	/* Not yet one the engine runs: what the designer's check reports. */
	NSError *error = nil;
	XCTAssertNil([WFBpmnReader definitionFromXMLString:[editor.document XMLString] error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"end event"].location != NSNotFound, @"%@", error);
}

- (void)testAProcessWithoutADiagramIsLaidOut
{
	WKDEditor *editor = [self editorOf:WKDUndrawnFile];
	[editor completeDiagram];
	WKDModel *diagram = editor.model;
	XCTAssertFalse(diagram.needsLayout);
	for (WKDNode *a in diagram.nodes) {
		for (WKDNode *b in diagram.nodes) {
			XCTAssertTrue(a == b || !NSIntersectsRect(a.bounds, b.bounds), @"%@ overlaps %@", a, b);
		}
	}
	/* Left to right, along the flows -- the loop back aside. */
	for (WKDFlow *connection in diagram.flows) {
		XCTAssertGreaterThanOrEqual([connection.waypoints count], (NSUInteger)2, @"%@", connection.elementId);
		if (![connection.elementId isEqualToString:@"back"]) {
			XCTAssertLessThan(NSMidX(connection.source.bounds), NSMidX(connection.target.bounds), @"%@", connection.elementId);
		}
	}
	XCTAssertEqual(NSMidY([diagram nodeWithId:@"request"].bounds), NSMidY([diagram nodeWithId:@"approve"].bounds),
	               @"a chain is a straight line");
	XCTAssertEqualObjects(WKDAttribute([diagram nodeWithId:@"approve"].element, @"camunda:candidateGroups"), @"managers");
	[self engineRead:editor];
}

- (void)testAddingAndConnectingKeepTheReferences
{
	WKDEditor *editor = [[WKDEditor alloc] initWithDocument:[WKDEditor newProcessDocument] undoManager:_undo];
	__block NSString *taskId = nil, *flowId = nil;
	[self step:^{
		taskId = [editor insertNodeOfType:@"userTask" eventDefinition:nil at:NSMakePoint(400, 200) error:NULL];
	}];
	XCTAssertTrue([taskId hasPrefix:@"Activity_"]);
	WKDNode *task = [editor.model nodeWithId:taskId];
	XCTAssertTrue(NSEqualRects(task.bounds, NSMakeRect(350, 160, 100, 80)), @"%@", task);
	[self step:^{
		flowId = [editor connect:@"StartEvent_1" to:taskId error:NULL];
	}];
	XCTAssertNotNil(flowId);
	WKDModel *diagram = editor.model;
	XCTAssertEqualObjects(WKDReferences([diagram nodeWithId:@"StartEvent_1"].element, @"outgoing"), @[ flowId ]);
	XCTAssertEqualObjects(WKDReferences([diagram nodeWithId:taskId].element, @"incoming"), @[ flowId ]);
	WKDFlow *flow = [diagram flowWithId:flowId];
	XCTAssertTrue(NSEqualPoints([[flow.waypoints firstObject] pointValue], NSMakePoint(NSMaxX(flow.source.bounds), NSMidY(flow.source.bounds))));
	/* Level with the task: straight across into its side. */
	XCTAssertEqual([flow.waypoints count], (NSUInteger)2, @"%@", flow.waypoints);
	XCTAssertTrue(NSEqualPoints([[flow.waypoints lastObject] pointValue],
	                            NSMakePoint(NSMinX(task.bounds), NSMidY(flow.source.bounds))), @"%@", flow.waypoints);
	__block NSString *endId = nil;
	[self step:^{
		endId = [editor insertNodeOfType:@"endEvent" eventDefinition:nil at:NSMakePoint(560, 200) error:NULL];
	}];
	[self step:^{
		XCTAssertNotNil([editor connect:taskId to:endId error:NULL]);
	}];
	WFProcessDefinition *definition = [self engineRead:editor];
	XCTAssertEqualObjects([definition nodeWithId:taskId].incomingFlowIds, @[ flowId ]);
}

/* A flow whose way is blocked goes over or under what is in the way,
 * forward or back. */
- (void)testRoutesGoRoundShapesInTheWay
{
	WKDEditor *editor = [[WKDEditor alloc] initWithDocument:[WKDEditor newProcessDocument] undoManager:nil];
	NSString *a = [editor insertNodeOfType:@"task" eventDefinition:nil at:NSMakePoint(300, 300) error:NULL];
	NSString *b = [editor insertNodeOfType:@"task" eventDefinition:nil at:NSMakePoint(500, 300) error:NULL];
	NSString *c = [editor insertNodeOfType:@"task" eventDefinition:nil at:NSMakePoint(700, 300) error:NULL];
	NSRect middle = NSInsetRect([editor.model nodeWithId:b].bounds, -2, -2);
	for (NSArray *ends in @[ @[ a, c ], @[ c, a ] ]) {
		NSString *flowId = [editor connect:ends[0] to:ends[1] error:NULL];
		NSArray *points = [editor.model flowWithId:flowId].waypoints;
		XCTAssertGreaterThan([points count], (NSUInteger)2, @"%@", points);
		for (NSUInteger i = 1; i < [points count]; i++) {
			NSPoint p = [points[i - 1] pointValue], q = [points[i] pointValue];
			for (int step = 0; step <= 20; step++) {
				NSPoint on = NSMakePoint(p.x + (q.x - p.x) * step / 20.0, p.y + (q.y - p.y) * step / 20.0);
				XCTAssertFalse(NSPointInRect(on, middle), @"%@ -> %@ through %@: %@", ends[0], ends[1], b, points);
			}
		}
	}
}

/* A text annotation is associated with what it is about, as Camunda
 * Modeler writes it; the engine passes it over. */
- (void)testTextAnnotationsAreAssociated
{
	WKDEditor *editor = [[WKDEditor alloc] initWithDocument:[WKDEditor newProcessDocument] undoManager:_undo];
	__block NSString *noteId = nil, *otherId = nil, *associationId = nil;
	[self step:^{
		noteId = [editor insertNodeOfType:@"textAnnotation" eventDefinition:nil at:NSMakePoint(400, 100) error:NULL];
		otherId = [editor insertNodeOfType:@"textAnnotation" eventDefinition:nil at:NSMakePoint(600, 100) error:NULL];
		NSString *endId = [editor insertNodeOfType:@"endEvent" eventDefinition:nil at:NSMakePoint(600, 300) error:NULL];
		[editor connect:@"StartEvent_1" to:endId error:NULL];
	}];
	NSString *before = [editor.document XMLString];
	[self step:^{
		associationId = [editor connect:noteId to:@"StartEvent_1" error:NULL];
	}];
	XCTAssertTrue([associationId hasPrefix:@"Association_"], @"%@", associationId);
	WKDFlow *association = [editor.model flowWithId:associationId];
	XCTAssertTrue(association.isAssociation);
	XCTAssertEqual([association.waypoints count], (NSUInteger)2);
	NSString *xml = [editor.document XMLString];
	NSString *written = [NSString stringWithFormat:@"<bpmn:association id=\"%@\" sourceRef=\"%@\" targetRef=\"StartEvent_1\"",
		associationId, noteId];
	NSString *edge = [NSString stringWithFormat:@"bpmnElement=\"%@\"", associationId];
	XCTAssertTrue([xml rangeOfString:written].location != NSNotFound, @"%@", xml);
	XCTAssertTrue([xml rangeOfString:edge].location != NSNotFound, @"its edge: %@", xml);
	XCTAssertNil(WKDChild([editor.model nodeWithId:@"StartEvent_1"].element, WKDBpmnNamespace, @"incoming"),
		@"an association is no flow of the event's");
	XCTAssertNotNil([self engineRead:editor]);

	NSString *reason = nil;
	XCTAssertNil([editor connect:noteId to:otherId error:&reason]);
	XCTAssertEqualObjects(reason, @"A text annotation is associated with another shape, not a text annotation.");
	XCTAssertNil([editor connect:noteId to:noteId error:&reason]);
	[_undo undo];
	XCTAssertEqualObjects([editor.document XMLString], before);
}

/* A connection to or from a data object is a data association: written as
 * Camunda Modeler writes it, with its edge, rerouted as its ends move,
 * deleted alone or with its end, every step undone. */
- (void)testDataAssociationsAreDrawnAndDeleted
{
	WKDEditor *editor = [[WKDEditor alloc] initWithDocument:[WKDEditor newProcessDocument] undoManager:_undo];
	__block NSString *taskId = nil, *dataId = nil, *storeId = nil, *inputId = nil, *outputId = nil;
	[self step:^{
		taskId = [editor insertNodeOfType:@"userTask" eventDefinition:nil at:NSMakePoint(400, 200) error:NULL];
	}];
	[self step:^{
		dataId = [editor insertNodeOfType:@"dataObjectReference" eventDefinition:nil at:NSMakePoint(400, 400) error:NULL];
	}];
	[self step:^{
		storeId = [editor insertNodeOfType:@"dataStoreReference" eventDefinition:nil at:NSMakePoint(600, 400) error:NULL];
	}];
	/* A data object reference as a modeller makes one: its data object beside
	 * it, its shape a page's. */
	WKDNode *data = [editor.model nodeWithId:dataId];
	XCTAssertTrue([dataId hasPrefix:@"DataObjectReference_"], @"%@", dataId);
	XCTAssertTrue(NSEqualSizes(data.bounds.size, NSMakeSize(36, 50)), @"%@", data);
	NSString *dataObjectId = WKDAttribute(data.element, @"dataObjectRef");
	XCTAssertEqualObjects([WKDChildren(editor.model.process.element, WKDBpmnNamespace, @"dataObject") valueForKey:@"XMLString"],
		(@[ [NSString stringWithFormat:@"<bpmn:dataObject id=\"%@\"></bpmn:dataObject>", dataObjectId] ]));
	[self step:^{
		NSString *endId = [editor insertNodeOfType:@"endEvent" eventDefinition:nil at:NSMakePoint(600, 200) error:NULL];
		[editor connect:@"StartEvent_1" to:taskId error:NULL];
		[editor connect:taskId to:endId error:NULL];
	}];
	NSString *before = [editor.document XMLString];
	[self step:^{
		inputId = [editor connect:dataId to:taskId error:NULL];
	}];
	[self step:^{
		outputId = [editor connect:taskId to:storeId error:NULL];
	}];
	XCTAssertTrue([inputId hasPrefix:@"DataInputAssociation"], @"%@", inputId);
	XCTAssertTrue([outputId hasPrefix:@"DataOutputAssociation"], @"%@", outputId);
	NSXMLElement *task = [editor.model nodeWithId:taskId].element;
	NSXMLElement *input = WKDChild(task, WKDBpmnNamespace, @"dataInputAssociation");
	NSString *propertyId = [WKDChild(input, WKDBpmnNamespace, @"targetRef") stringValue];
	XCTAssertEqualObjects([WKDChild(input, WKDBpmnNamespace, @"sourceRef") stringValue], dataId);
	XCTAssertEqualObjects(WKDAttribute(WKDChild(task, WKDBpmnNamespace, @"property"), @"id"), propertyId);
	XCTAssertEqualObjects([WKDChild(WKDChild(task, WKDBpmnNamespace, @"dataOutputAssociation"), WKDBpmnNamespace,
		@"targetRef") stringValue], storeId);
	/* In the schema's order: after the flows, the property before the
	 * associations. */
	NSArray *order = [[WKDChildren(task, WKDBpmnNamespace, nil) valueForKey:@"localName"]
		filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF != %@", @"extensionElements"]];
	XCTAssertEqualObjects(order, (@[ @"incoming", @"outgoing", @"property", @"dataInputAssociation",
		@"dataOutputAssociation" ]));
	WKDDataAssociation *drawn = [editor.model dataAssociationWithId:inputId];
	XCTAssertEqual(drawn.source, [editor.model nodeWithId:dataId]);
	XCTAssertEqual([drawn.waypoints count], (NSUInteger)2);
	XCTAssertTrue(NSPointInRect([[drawn.waypoints lastObject] pointValue],
		NSInsetRect([editor.model nodeWithId:taskId].bounds, -1, -1)), @"%@", drawn.waypoints);

	/* The engine reads them: the task reads the data object, writes the store. */
	XCTAssertNotNil([self engineRead:editor]);
	/* Joined already, and what data does not join. */
	NSString *reason = nil;
	XCTAssertNil([editor connect:dataId to:taskId error:&reason]);
	XCTAssertEqualObjects(reason, @"The two are joined already.");
	XCTAssertNil([editor connect:dataId to:@"StartEvent_1" error:&reason]);
	XCTAssertEqualObjects(reason, @"A catch event writes data; it reads none.");
	XCTAssertNil([editor connect:dataId to:storeId error:&reason]);
	XCTAssertEqualObjects(reason, @"Data goes between a data object or store and an activity or event.");

	[self step:^{
		[editor moveElements:@[ dataId ] by:NSMakeSize(-200, 0)];
	}];
	drawn = [editor.model dataAssociationWithId:inputId];
	XCTAssertTrue(NSPointInRect([[drawn.waypoints firstObject] pointValue],
		NSInsetRect([editor.model nodeWithId:dataId].bounds, -1, -1)), @"%@", drawn.waypoints);

	[self step:^{
		[editor deleteElements:@[ inputId ]];
	}];
	task = [editor.model nodeWithId:taskId].element;
	XCTAssertNil(WKDChild(task, WKDBpmnNamespace, @"dataInputAssociation"));
	XCTAssertNil(WKDChild(task, WKDBpmnNamespace, @"property"));
	XCTAssertNil([editor.model dataAssociationWithId:inputId]);
	[self step:^{
		[editor deleteElements:@[ storeId ]];
	}];
	XCTAssertNil(WKDChild([editor.model nodeWithId:taskId].element, WKDBpmnNamespace, @"dataOutputAssociation"));
	XCTAssertEqual([[editor.document XMLString] rangeOfString:@"_Edge\" bpmnElement=\"DataOutput"].location,
		(NSUInteger)NSNotFound, @"its edge went with it");
	for (int i = 0; i < 5; i++) {
		[_undo undo];
	}
	XCTAssertEqualObjects([editor.document XMLString], before);
	/* Its data object goes with the last reference to it. */
	[self step:^{
		[editor deleteElements:@[ dataId ]];
	}];
	XCTAssertEqualObjects(WKDChildren(editor.model.process.element, WKDBpmnNamespace, @"dataObject"), @[]);
}


/* What the inspector changes by name: a default flow, a loop, a timer's
 * kind; and the route a flow takes, into a split gateway's side. */
- (void)testNamedChangesOfFlowsLoopsAndTimers
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	XCTAssertTrue([editor setFlow:@"f4" isDefault:YES]);
	XCTAssertEqualObjects(WKDAttribute([editor elementWithId:@"ok"], @"default"), @"f4");
	XCTAssertTrue([editor setFlow:@"f3" isDefault:NO]);
	XCTAssertEqualObjects(WKDAttribute([editor elementWithId:@"ok"], @"default"), @"f4", @"another's default stays");
	XCTAssertTrue([editor setFlow:@"f4" isDefault:NO]);
	XCTAssertNil(WKDAttribute([editor elementWithId:@"ok"], @"default"));
	XCTAssertFalse([editor setFlow:@"nothing" isDefault:YES]);

	XCTAssertTrue([editor setSetting:@"loop" to:@"sequential" of:@"review" action:@"Loop"]);
	XCTAssertEqualObjects([editor.model nodeWithId:@"review"].loop, @"sequential");
	XCTAssertTrue([editor setSetting:@"collection" to:@"reviewers" of:@"review" action:@"Collection"]);
	XCTAssertEqualObjects(WKDQualifiedAttribute(editor.document, WKDChild([editor elementWithId:@"review"], WKDBpmnNamespace,
		@"multiInstanceLoopCharacteristics"), WKDCamundaNamespace, @"collection"), @"reviewers");
	XCTAssertTrue([editor setSetting:@"loop" to:@"standard" of:@"review" action:@"Loop"]);
	XCTAssertEqualObjects([editor.model nodeWithId:@"review"].loop, @"standard", @"one kind or the other");
	XCTAssertNil([editor.model nodeWithId:@"review"].collection, @"what the other kind held goes");
	XCTAssertNil(WKDChild([editor elementWithId:@"review"], WKDBpmnNamespace, @"multiInstanceLoopCharacteristics"));
	XCTAssertTrue([editor setSetting:@"loop" to:@"" of:@"review" action:@"Loop"]);
	XCTAssertNil([editor.model nodeWithId:@"review"].loop);

	XCTAssertTrue([editor setSetting:@"timerKind" to:@"timeCycle" of:@"late" action:@"Timer"]);
	NSXMLElement *timer = WKDChild([editor elementWithId:@"late"], WKDBpmnNamespace, @"timerEventDefinition");
	XCTAssertNil(WKDChild(timer, WKDBpmnNamespace, @"timeDuration"));
	XCTAssertEqualObjects(WKDChildText(timer, WKDBpmnNamespace, @"timeCycle"), @"PT1H", @"the value kept");

	WKDNode *gateway = [editor.model nodeWithId:@"ok"];
	XCTAssertTrue(gateway.isSplit);
	XCTAssertFalse([editor.model nodeWithId:@"review"].isSplit);
	WKDFlow *into = [editor.model flowWithId:@"f2"];
	NSArray *route = [into routeBetween:into.source.bounds and:gateway.bounds];
	NSPoint end = [[route lastObject] pointValue];
	XCTAssertEqualWithAccuracy(end.y, NSMidY(gateway.bounds), 0.5, @"into the split's side corner");
}

- (void)testFlowsTheEngineWouldRefuseAreNotMade
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	NSString *reason = nil;
	XCTAssertNil([editor connect:@"done" to:@"review" error:&reason]);
	XCTAssertTrue([reason rangeOfString:@"end event"].location != NSNotFound, @"%@", reason);
	XCTAssertNil([editor connect:@"review" to:@"start" error:&reason]);
	XCTAssertNil([editor connect:@"review" to:@"pack" error:&reason]);
	XCTAssertTrue([reason rangeOfString:@"subprocess"].location != NSNotFound, @"%@", reason);
	XCTAssertNil([editor connect:@"start" to:@"review" error:&reason]);
	XCTAssertNil([editor connect:@"review" to:@"review" error:&reason]);
	XCTAssertNotNil([editor connect:@"late" to:@"done" error:&reason], @"%@", reason);
}

- (void)testMovingRoutesTheFlowsAgain
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	[editor moveElements:@[ @"review" ] by:NSMakeSize(0, 100)];
	WKDModel *diagram = editor.model;
	XCTAssertTrue(NSEqualRects([diagram nodeWithId:@"review"].bounds, NSMakeRect(200, 178, 100, 80)));
	XCTAssertTrue(NSEqualRects([diagram nodeWithId:@"late"].bounds, NSMakeRect(232, 240, 36, 36)),
	              @"its boundary event goes with it");
	NSArray *f2 = [diagram flowWithId:@"f2"].waypoints;
	XCTAssertTrue(NSEqualPoints([[f2 firstObject] pointValue], NSMakePoint(300, 218)), @"%@", f2);
	XCTAssertTrue(NSEqualPoints([[f2 lastObject] pointValue], NSMakePoint(360, 118)),
	              @"into the split's side, its bottom f4's: %@", f2);
	XCTAssertTrue(NSEqualPoints([[[diagram flowWithId:@"f6"].waypoints firstObject] pointValue], NSMakePoint(820, 118)),
	              @"a flow between shapes that did not move keeps its route");
}

- (void)testASubprocessMovesWithWhatItHolds
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	[editor moveElements:@[ @"ship" ] by:NSMakeSize(10, 20)];
	WKDModel *diagram = editor.model;
	XCTAssertTrue(NSEqualRects([diagram nodeWithId:@"pack"].bounds, NSMakeRect(600, 98, 100, 80)));
	XCTAssertTrue(NSEqualPoints([[[diagram flowWithId:@"s1"].waypoints firstObject] pointValue], NSMakePoint(546, 138)),
	              @"a flow inside goes with it as it was");
}

- (void)testABoundaryEventStaysOnItsActivitysEdge
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	[editor moveElements:@[ @"late" ] by:NSMakeSize(30, 200)];
	NSRect late = [editor.model nodeWithId:@"late"].bounds;
	XCTAssertEqual(NSMidY(late), 158.0, @"on the bottom edge: %@", NSStringFromRect(late));
	XCTAssertEqual(NSMidX(late), 280.0);
	NSString *reason = nil;
	XCTAssertNil([editor insertNodeOfType:@"boundaryEvent" eventDefinition:@"messageEventDefinition"
	                                   at:NSMakePoint(1000, 1000) error:&reason]);
	NSString *added = [editor insertNodeOfType:@"boundaryEvent" eventDefinition:@"messageEventDefinition"
	                                        at:NSMakePoint(305, 100) error:&reason];
	WKDNode *message = [editor.model nodeWithId:added];
	XCTAssertEqual(message.host, [editor.model nodeWithId:@"review"], @"%@", reason);
	XCTAssertEqual(NSMidX(message.bounds), 300.0, @"on the right edge");
	XCTAssertEqualObjects(message.eventDefinition, @"messageEventDefinition");
}

- (void)testANodeAddedInASubprocessIsItsOwn
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	NSString *added = [editor insertNodeOfType:@"serviceTask" eventDefinition:nil at:NSMakePoint(640, 190) error:NULL];
	XCTAssertEqual([editor.model nodeWithId:added].parent, [editor.model nodeWithId:@"ship"]);
	XCTAssertNotNil([editor connect:@"pack" to:added error:NULL]);
}

- (void)testDeletingTakesTheFlowsAndTheirReferences
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	[editor deleteElements:@[ @"refused" ]];
	WKDModel *diagram = editor.model;
	XCTAssertNil([diagram nodeWithId:@"refused"]);
	XCTAssertNil([diagram flowWithId:@"f4"]);
	NSXMLElement *gateway = [diagram nodeWithId:@"ok"].element;
	XCTAssertEqualObjects(WKDReferences(gateway, @"outgoing"), @[ @"f3" ]);
	XCTAssertNil(WKDAttribute(gateway, @"default"), @"its default went with it");
	NSString *xml = [editor.document XMLString];
	XCTAssertTrue([xml rangeOfString:@"refused_di"].location == NSNotFound);
	XCTAssertTrue([xml rangeOfString:@"f4_di"].location == NSNotFound);

	[editor deleteElements:@[ @"ship" ]];
	xml = [editor.document XMLString];
	for (NSString *gone in @[ @"pack_di", @"s1_di", @"f3_di", @"f6_di", @"<bpmn:incoming>f6" ]) {
		XCTAssertTrue([xml rangeOfString:gone].location == NSNotFound, @"%@ left", gone);
	}
	[editor deleteElements:@[ @"review" ]];
	XCTAssertNil([editor.model nodeWithId:@"late"], @"its boundary event went with it");
	XCTAssertNil([editor.model flowWithId:@"f5"]);
}

- (void)testWhatTheDesignerDoesNotDrawIsKept
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	[editor moveElements:@[ @"start" ] by:NSMakeSize(-20, 0)];
	[editor deleteElements:@[ @"refused" ]];
	NSString *xml = [editor.document XMLString];
	for (NSString *kept in @[ @"Orders, reviewed and shipped.", @"camunda:inputParameter", @"Ask the warehouse",
	                          @"note_di", @"PT1H", @"=fine", @"isMarkerVisible" ]) {
		XCTAssertTrue([xml rangeOfString:kept].location != NSNotFound, @"%@ lost", kept);
	}
	[self engineRead:editor];
}

- (void)testUndoAndRedoRestoreTheDocument
{
	WKDEditor *editor = [[WKDEditor alloc] initWithDocument:WKDParse(WKDModellerFile) undoManager:_undo];
	NSString *before = [editor.document XMLString];
	__block NSUInteger changes = 0;
	id observer = [[NSNotificationCenter defaultCenter] addObserverForName:WKDEditorDidChangeNotification
	                                                                object:editor queue:nil
	                                                            usingBlock:^(NSNotification *note) {
		changes++;
	}];
	[self step:^{
		[editor moveElements:@[ @"review" ] by:NSMakeSize(40, 0)];
	}];
	NSString *moved = [editor.document XMLString];
	[self step:^{
		[editor deleteElements:@[ @"ok" ]];
	}];
	[_undo undo];
	XCTAssertEqualObjects([editor.document XMLString], moved);
	[_undo undo];
	XCTAssertEqualObjects([editor.document XMLString], before);
	XCTAssertNotNil([editor.model nodeWithId:@"ok"]);
	[_undo redo];
	XCTAssertEqualObjects([editor.document XMLString], moved);
	XCTAssertEqual(changes, (NSUInteger)5, @"two changes, two undos, a redo");
	[[NSNotificationCenter defaultCenter] removeObserver:observer];
}

- (void)testArrangeLaysOutEveryScope
{
	WKDEditor *editor = [self editorOf:WKDModellerFile];
	[editor arrange];
	WKDModel *diagram = editor.model;
	NSRect ship = [diagram nodeWithId:@"ship"].bounds;
	for (NSString *inside in @[ @"shipStart", @"pack", @"shipEnd" ]) {
		XCTAssertTrue(NSContainsRect(ship, [diagram nodeWithId:inside].bounds), @"%@ outside its subprocess", inside);
	}
	XCTAssertLessThan(NSMaxX([diagram nodeWithId:@"ok"].bounds), NSMinX(ship));
	NSRect review = [diagram nodeWithId:@"review"].bounds;
	XCTAssertEqual(NSMidY([diagram nodeWithId:@"late"].bounds), NSMaxY(review), @"on its activity's edge");
	[self engineRead:editor];
}

/* A split's branches leave by corners of their own: one level with it by
 * its side corner, not back through it; what comes into it by its other
 * side corner, not where a branch leaves (the expense review's "Any line
 * over 500?"). */
- (void)testABranchLeavesByACornerOfItsOwn
{
	NSRect split = NSMakeRect(186, 296, 50, 50), above = NSMakeRect(306, 228, 100, 80);
	NSRect level = NSMakeRect(476, 303, 50, 50), start = NSMakeRect(80, 80, 36, 36);
	NSArray *no = [WKDEditor routeFrom:split to:level fromBoundary:NO fromGateway:YES toActivity:NO];
	XCTAssertTrue(NSEqualPoints([no[0] pointValue], NSMakePoint(236, 321)), @"by the side corner: %@", no);
	XCTAssertTrue(NSEqualPoints([[no lastObject] pointValue], NSMakePoint(476, 328)), @"%@", no);
	NSArray *yes = [WKDEditor routeFrom:split to:above fromBoundary:NO fromGateway:YES toActivity:YES];
	XCTAssertTrue(NSEqualPoints([yes[0] pointValue], NSMakePoint(211, 296)), @"by the top corner: %@", yes);
	NSArray *in = [WKDEditor routeFrom:start to:split fromBoundary:NO fromGateway:NO toActivity:NO intoSide:YES];
	XCTAssertTrue(NSEqualPoints([[in lastObject] pointValue], NSMakePoint(186, 321)), @"into the side: %@", in);
	NSArray *back = [WKDEditor routeFrom:NSMakeRect(582, 360, 100, 80) to:split fromBoundary:NO fromGateway:NO
	                          toActivity:NO intoSide:YES];
	XCTAssertTrue(NSEqualPoints([[back lastObject] pointValue], NSMakePoint(186, 321)), @"back round: %@", back);

	WKDEditor *editor = [self editorOf:WKDModellerFile];
	[editor arrange];
	for (WKDNode *node in editor.model.nodes) {
		if (node.kind != WKDShapeGateway || [node.outgoing count] < 2) {
			continue;
		}
		for (WKDFlow *into in node.incoming) {
			for (WKDFlow *out in node.outgoing) {
				XCTAssertFalse(NSEqualPoints([[into.waypoints lastObject] pointValue], [out.waypoints[0] pointValue]),
				               @"%@ and %@ share a corner of %@", into.elementId, out.elementId, node.elementId);
			}
		}
	}
}

@end
