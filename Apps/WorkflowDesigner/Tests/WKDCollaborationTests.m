#import <XCTest/XCTest.h>
#import "WKDEditor.h"
#import "WKDProperties.h"
#import "WKDXML.h"
#import "WKDFixtures.h"
#if __has_include(<WorkflowKit/WFBpmn.h>)
#import <WorkflowKit/WFBpmn.h>
#else
#import "WFBpmn.h"
#endif

/* Collaborations: several pools, each with a process of its own or none,
 * and the message flows between them -- read, drawn between, made,
 * reconnected, moved with their pools, removed with them, and laid out. */
@interface WKDCollaborationTests : XCTestCase
@end

@implementation WKDCollaborationTests

- (WKDEditor *)deal:(NSUndoManager *)undo
{
	return [[WKDEditor alloc] initWithDocument:WKDParse(WKDCollaborationFile) undoManager:undo];
}

static NSRect
WKDBoundsOf(WKDEditor *editor, NSString *elementId)
{
	WKDNode *shape = [editor.model nodeWithId:elementId];
	return shape != nil ? shape.bounds : [editor.model laneWithId:elementId].bounds;
}

static NSArray<NSString *> *
WKDIds(NSArray<NSXMLElement *> *elements)
{
	NSMutableArray *ids = [NSMutableArray array];
	for (NSXMLElement *element in elements) {
		[ids addObject:WKDAttribute(element, @"id") ?: @""];
	}
	return ids;
}

/* The collaboration's message flow elements' ids, in order. */
static NSArray<NSString *> *
WKDMessageFlowIds(WKDEditor *editor)
{
	NSXMLElement *collaboration = WKDChild([editor.document rootElement], WKDBpmnNamespace, @"collaboration");
	return WKDIds(WKDChildren(collaboration, WKDBpmnNamespace, @"messageFlow"));
}

static BOOL
WKDRuns(WKDEditor *editor, NSError **error)
{
	return [WFBpmnReader definitionFromXMLString:[editor.document XMLString] error:error] != nil;
}

- (void)testEveryPoolAndItsProcessAreRead
{
	WKDModel *model = [self deal:nil].model;
	XCTAssertEqualObjects([model.pools valueForKey:@"elementId"], (@[ @"buyer", @"seller", @"bank" ]));
	XCTAssertEqualObjects(WKDIds(model.processes), (@[ @"order", @"supply" ]));
	XCTAssertEqualObjects(model.pool.elementId, @"buyer", @"the first process's pool");
	NSXMLElement *supply = [model.processes lastObject];
	XCTAssertEqualObjects([model poolOfProcess:supply].elementId, @"seller");
	XCTAssertNil([model laneWithId:@"bank"].process, @"a pool with no process");
	XCTAssertEqual([model nodeWithId:@"ship"].process, supply);
	XCTAssertEqualObjects([[model topNodesOfProcess:supply] valueForKey:@"elementId"], (@[ @"receive", @"ship", @"shipped" ]));
	WKDFlow *po = [model flowWithId:@"po"];
	XCTAssertTrue(po.isMessageFlow);
	XCTAssertFalse(po.isSequenceFlow);
	XCTAssertEqualObjects(po.source.elementId, @"send");
	XCTAssertEqualObjects(po.target.elementId, @"receive");
	WKDFlow *invoice = [model flowWithId:@"invoice"];
	XCTAssertNil(invoice.target);
	XCTAssertEqualObjects(invoice.targetPool.elementId, @"buyer");
	XCTAssertEqualObjects(invoice.targetId, @"buyer");
	XCTAssertTrue(NSEqualRects(invoice.targetBounds, NSMakeRect(100, 80, 600, 200)));
	XCTAssertFalse([model nodeWithId:@"send"].isSplit, @"a message flow is no branch");
}

- (void)testAFlowBetweenPoolsIsAMessageFlow
{
	NSUndoManager *undo = [[NSUndoManager alloc] init];
	WKDEditor *editor = [self deal:undo];
	NSString *reason = nil;
	NSString *flowId = [editor connect:@"send" to:@"ship" error:&reason];
	XCTAssertNotNil(flowId, @"%@", reason);
	WKDFlow *flow = [editor.model flowWithId:flowId];
	XCTAssertTrue(flow.isMessageFlow);
	XCTAssertTrue([WKDMessageFlowIds(editor) containsObject:flowId], @"in the collaboration");
	for (NSXMLElement *incoming in WKDChildren([editor elementWithId:@"ship"], WKDBpmnNamespace, @"incoming")) {
		XCTAssertNotEqualObjects([incoming stringValue], flowId, @"a message flow is no node's incoming");
	}
	/* Straight down across the gap between the pools. */
	NSArray *points = flow.waypoints;
	XCTAssertGreaterThanOrEqual([points count], (NSUInteger)2);
	XCTAssertEqual([[points firstObject] pointValue].y, NSMaxY(WKDBoundsOf(editor, @"send")));
	XCTAssertEqual([[points lastObject] pointValue].y, NSMinY(WKDBoundsOf(editor, @"ship")));
	[undo undo];
	XCTAssertNil([editor.model flowWithId:flowId]);
	XCTAssertFalse([WKDMessageFlowIds(editor) containsObject:flowId]);
}

- (void)testAMessageFlowMayEndAtAPool
{
	WKDEditor *editor = [self deal:nil];
	NSString *reason = nil;
	NSString *flowId = [editor connect:@"send" to:@"bank" error:&reason];
	XCTAssertNotNil(flowId, @"%@", reason);
	NSXMLElement *flow = [editor elementWithId:flowId];
	XCTAssertEqualObjects(WKDAttribute(flow, @"sourceRef"), @"send");
	XCTAssertEqualObjects(WKDAttribute(flow, @"targetRef"), @"bank");
	WKDFlow *made = [editor.model flowWithId:flowId];
	XCTAssertEqualObjects(made.targetPool.elementId, @"bank");
	XCTAssertEqual([[made.waypoints lastObject] pointValue].y, 560.0, @"into the pool's top");
	NSError *error = nil;
	XCTAssertTrue(WKDRuns(editor, &error), @"%@", error);
}

- (void)testMessageFlowsThatBPMNForbidsAreRefused
{
	WKDEditor *editor = [self deal:nil];
	NSString *reason = nil;
	XCTAssertNil([editor connect:@"send" to:@"buyer" error:&reason], @"its own pool");
	XCTAssertNotNil(reason);
	XCTAssertNil([editor connect:@"ordered" to:@"receive" error:&reason], @"a start event sends nothing");
	XCTAssertNotNil(reason);
	reason = nil;
	XCTAssertNil([editor connect:@"send" to:@"shipped" error:&reason], @"an end event receives nothing");
	XCTAssertNotNil(reason);
	reason = nil;
	XCTAssertNil([editor connect:@"send" to:@"receive" error:&reason], @"joined already");
	XCTAssertNotNil(reason);
}

- (void)testAMessageFlowsEndMovesToAnotherNodeOrPool
{
	NSUndoManager *undo = [[NSUndoManager alloc] init];
	WKDEditor *editor = [self deal:undo];
	NSString *reason = nil;
	XCTAssertTrue([editor reconnect:@"po" atSource:NO to:@"ship" error:&reason], @"%@", reason);
	XCTAssertEqualObjects(WKDAttribute([editor elementWithId:@"po"], @"targetRef"), @"ship");
	XCTAssertTrue([editor reconnect:@"po" atSource:NO to:@"seller" error:&reason], @"%@", reason);
	XCTAssertEqualObjects([editor.model flowWithId:@"po"].targetPool.elementId, @"seller");
	XCTAssertFalse([editor reconnect:@"po" atSource:NO to:@"done" error:&reason], @"into its own process");
	[undo undo];
	[undo undo];
	XCTAssertEqualObjects(WKDAttribute([editor elementWithId:@"po"], @"targetRef"), @"receive");
	XCTAssertEqualObjects([editor.model flowWithId:@"po"].target.elementId, @"receive");
}

- (void)testAParticipantIsAddedUnderThePools
{
	NSUndoManager *undo = [[NSUndoManager alloc] init];
	WKDEditor *editor = [self deal:undo];
	NSString *poolId = [editor addParticipant];
	XCTAssertNotNil(poolId);
	WKDLane *pool = [editor.model laneWithId:poolId];
	XCTAssertTrue(pool.isPool);
	XCTAssertNotNil(pool.process);
	XCTAssertEqual([editor.model.processes count], (NSUInteger)3);
	XCTAssertGreaterThanOrEqual(NSMinY(pool.bounds), 660.0, @"under the bank");
	NSArray *nodes = [editor.model topNodesOfProcess:pool.process];
	XCTAssertEqualObjects([nodes valueForKey:@"type"], (@[ @"startEvent", @"endEvent" ]));
	for (WKDNode *node in nodes) {
		XCTAssertTrue(NSContainsRect(pool.bounds, node.bounds), @"%@", node.elementId);
	}
	XCTAssertTrue([[nodes firstObject] outgoing].count == 1, @"joined");
	NSError *error = nil;
	XCTAssertTrue(WKDRuns(editor, &error), @"%@", error);
	[undo undo];
	XCTAssertNil([editor.model laneWithId:poolId]);
	XCTAssertEqual([editor.model.processes count], (NSUInteger)2);
}

- (void)testANodeDroppedInAPoolIsItsProcesss
{
	WKDEditor *editor = [self deal:nil];
	NSString *reason = nil;
	NSString *task = [editor insertNodeOfType:@"userTask" eventDefinition:nil at:NSMakePoint(620, 480) error:&reason];
	XCTAssertNotNil(task, @"%@", reason);
	XCTAssertEqual([editor.model nodeWithId:task].process, [editor.model.processes lastObject]);
	XCTAssertEqualObjects(WKDAttribute((NSXMLElement *)[[editor elementWithId:task] parent], @"id"), @"supply");
	NSString *ordered = [editor connect:@"ship" to:task error:&reason];
	XCTAssertTrue([editor.model flowWithId:ordered].isSequenceFlow, @"%@", reason);
}

- (void)testAnotherProcesssPoolGoesWithItsProcess
{
	NSUndoManager *undo = [[NSUndoManager alloc] init];
	WKDEditor *editor = [self deal:undo];
	[editor deleteElements:@[ @"seller" ]];
	XCTAssertNil([editor.model laneWithId:@"seller"]);
	XCTAssertNil([editor elementWithId:@"supply"], @"its process");
	XCTAssertNil([editor.model nodeWithId:@"ship"]);
	XCTAssertEqualObjects(WKDMessageFlowIds(editor), @[], @"the flows to and from it");
	XCTAssertEqual([editor.model.processes count], (NSUInteger)1);
	NSError *error = nil;
	XCTAssertTrue(WKDRuns(editor, &error), @"%@", error);
	[undo undo];
	XCTAssertNotNil([editor.model nodeWithId:@"ship"]);
	XCTAssertEqualObjects(WKDMessageFlowIds(editor), (@[ @"po", @"invoice" ]));
	[editor deleteElements:@[ @"bank" ]];
	XCTAssertNil([editor.model laneWithId:@"bank"]);
	XCTAssertEqual([editor.model.processes count], (NSUInteger)2);
}

- (void)testAPoolMovesWithItsNodesAndItsMessageFlowsFollow
{
	WKDEditor *editor = [self deal:nil];
	[editor moveElements:@[ @"seller" ] by:NSMakeSize(40, 60)];
	XCTAssertTrue(NSEqualRects(WKDBoundsOf(editor, @"seller"), NSMakeRect(140, 380, 600, 200)));
	XCTAssertTrue(NSEqualRects(WKDBoundsOf(editor, @"ship"), NSMakeRect(420, 440, 100, 80)));
	XCTAssertTrue(NSEqualRects(WKDBoundsOf(editor, @"send"), NSMakeRect(260, 140, 100, 80)), @"the other pool's stay");
	NSArray *po = [editor.model flowWithId:@"po"].waypoints;
	XCTAssertEqual([[po lastObject] pointValue].y, NSMinY(WKDBoundsOf(editor, @"receive")));
	XCTAssertEqual([[po lastObject] pointValue].x, NSMidX(WKDBoundsOf(editor, @"receive")));
	NSArray *invoice = [editor.model flowWithId:@"invoice"].waypoints;
	XCTAssertEqual([[invoice firstObject] pointValue].y, NSMinY(WKDBoundsOf(editor, @"ship")));
	XCTAssertEqual([[invoice lastObject] pointValue].y, 280.0, @"into the buyer's pool's bottom");
}

- (void)testArrangingStacksThePools
{
	WKDEditor *editor = [self deal:nil];
	[editor arrange];
	NSRect buyer = WKDBoundsOf(editor, @"buyer"), seller = WKDBoundsOf(editor, @"seller"), bank = WKDBoundsOf(editor, @"bank");
	XCTAssertLessThan(NSMaxY(buyer), NSMinY(seller));
	XCTAssertLessThan(NSMaxY(seller), NSMinY(bank));
	XCTAssertEqual(NSMinX(buyer), NSMinX(seller), @"in line");
	XCTAssertEqual(NSMaxX(buyer), NSMaxX(seller), @"as wide");
	for (NSString *nodeId in @[ @"ordered", @"send", @"done" ]) {
		XCTAssertTrue(NSContainsRect(buyer, WKDBoundsOf(editor, nodeId)), @"%@", nodeId);
	}
	for (NSString *nodeId in @[ @"receive", @"ship", @"shipped" ]) {
		XCTAssertTrue(NSContainsRect(seller, WKDBoundsOf(editor, nodeId)), @"%@", nodeId);
	}
	NSArray *po = [editor.model flowWithId:@"po"].waypoints;
	XCTAssertEqual([[po firstObject] pointValue].y, NSMaxY(WKDBoundsOf(editor, @"send")));
	XCTAssertEqual([[po lastObject] pointValue].y, NSMinY(WKDBoundsOf(editor, @"receive")));
}

- (void)testAMessageFlowIsInspectedForItsMessage
{
	WKDEditor *editor = [self deal:nil];
	NSArray *titles = [[WKDInspection sectionsIn:editor of:@"po"] valueForKey:@"title"];
	XCTAssertEqualObjects(titles, (@[ @"General", @"Message" ]));
	for (WKDSection *section in [WKDInspection sectionsIn:editor of:@"po"]) {
		for (WKDProperty *property in section.properties) {
			if ([property.label isEqualToString:@"Message"]) {
				XCTAssertEqualObjects([property valueIn:editor of:@"po"], @"order");
			}
		}
	}
}

@end
