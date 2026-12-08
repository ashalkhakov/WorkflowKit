#import <XCTest/XCTest.h>
#import "WKDEditor.h"
#import "WKDXML.h"
#import "WKDFixtures.h"

/* A node's type changed in place, and what goes with its old one. */
@interface WKDTypesTests : XCTestCase
@end

@implementation WKDTypesTests

- (WKDEditor *)modeller
{
	return [[WKDEditor alloc] initWithDocument:WKDParse(WKDModellerFile) undoManager:nil];
}

static NSArray *
WKDTitles(NSArray<WKDNodeType *> *types)
{
	return [types valueForKey:@"title"];
}

- (void)testWhatANodeCanBecome
{
	WKDEditor *editor = [self modeller];
	XCTAssertTrue([WKDTitles([editor typesFor:@"review"]) containsObject:@"Service Task"]);
	XCTAssertEqualObjects([editor typesFor:@"ship"], @[], @"a subprocess stays one");
	XCTAssertEqualObjects(WKDTitles([editor typesFor:@"ok"]),
	                      (@[ @"Exclusive Gateway", @"Parallel Gateway", @"Inclusive Gateway", @"Event-based Gateway",
	                         @"Complex Gateway" ]));
	NSArray *refused = WKDTitles([editor typesFor:@"refused"]);
	XCTAssertTrue([refused containsObject:@"Terminate End Event"]);
	XCTAssertTrue([refused containsObject:@"Timer Catch Event"]);
	XCTAssertFalse([refused containsObject:@"Start Event"], @"a flow comes into it");
	NSArray *start = WKDTitles([editor typesFor:@"start"]);
	XCTAssertTrue([start containsObject:@"Timer Start Event"]);
	XCTAssertFalse([start containsObject:@"End Event"], @"a flow leaves it");
	XCTAssertFalse([start containsObject:@"Error Start Event"], @"only an event subprocess starts on an error");
	XCTAssertTrue([WKDTitles([editor typesFor:@"late"]) containsObject:@"Message Boundary Event"]);
	XCTAssertFalse([WKDTitles([editor typesFor:@"late"]) containsObject:@"End Event"]);
}

- (void)testACancelEndEventIsOnlyInATransaction
{
	XCTAssertFalse([WKDTitles([[self modeller] typesFor:@"shipEnd"]) containsObject:@"Cancel End Event"],
	               @"a plain subprocess is not canceled");
	NSString *xml = [[WKDModellerFile stringByReplacingOccurrencesOfString:@"<bpmn:subProcess id=\"ship\""
	                                                            withString:@"<bpmn:transaction id=\"ship\""]
		stringByReplacingOccurrencesOfString:@"</bpmn:subProcess>" withString:@"</bpmn:transaction>"];
	WKDEditor *editor = [[WKDEditor alloc] initWithDocument:WKDParse(xml) undoManager:nil];
	XCTAssertTrue([WKDTitles([editor typesFor:@"shipEnd"]) containsObject:@"Cancel End Event"]);
	XCTAssertFalse([WKDTitles([editor typesFor:@"refused"]) containsObject:@"Cancel End Event"],
	               @"nor is the process");
	XCTAssertFalse([WKDTitles([editor typesFor:@"late"]) containsObject:@"Cancel Boundary Event"],
	               @"only on a transaction");
	NSString *reason = nil;
	XCTAssertTrue([editor changeType:@"shipEnd" to:[WKDNodeType type:@"endEvent"
	                                               eventDefinition:@"cancelEventDefinition" title:nil]
	                           error:&reason], @"%@", reason);
	XCTAssertEqualObjects([editor.model nodeWithId:@"shipEnd"].eventDefinition, @"cancelEventDefinition");
}

/* An event subprocess in the subprocess ship (undoShip) and one in the
 * process (onSignal), each with a none start. */
- (WKDEditor *)withEventSubProcesses
{
	NSString *xml = [[[WKDModellerFile stringByReplacingOccurrencesOfString:@"</bpmn:subProcess>"
		withString:@"<bpmn:subProcess id=\"undoShip\" triggeredByEvent=\"true\">"
		           @"<bpmn:startEvent id=\"undoStart\"/></bpmn:subProcess></bpmn:subProcess>"
		           @"<bpmn:subProcess id=\"onSignal\" triggeredByEvent=\"true\">"
		           @"<bpmn:startEvent id=\"signalStart\"/></bpmn:subProcess>"]
		stringByReplacingOccurrencesOfString:@"<bpmndi:BPMNShape id=\"shipStart_di\""
		withString:@"<bpmndi:BPMNShape id=\"undoShip_di\" bpmnElement=\"undoShip\" isExpanded=\"true\">"
		           @"<dc:Bounds x=\"490\" y=\"150\" width=\"120\" height=\"60\"/></bpmndi:BPMNShape>"
		           @"<bpmndi:BPMNShape id=\"undoStart_di\" bpmnElement=\"undoStart\">"
		           @"<dc:Bounds x=\"500\" y=\"162\" width=\"36\" height=\"36\"/></bpmndi:BPMNShape>"
		           @"<bpmndi:BPMNShape id=\"onSignal_di\" bpmnElement=\"onSignal\" isExpanded=\"true\">"
		           @"<dc:Bounds x=\"470\" y=\"260\" width=\"120\" height=\"60\"/></bpmndi:BPMNShape>"
		           @"<bpmndi:BPMNShape id=\"signalStart_di\" bpmnElement=\"signalStart\">"
		           @"<dc:Bounds x=\"480\" y=\"272\" width=\"36\" height=\"36\"/></bpmndi:BPMNShape>"
		           @"<bpmndi:BPMNShape id=\"shipStart_di\""]
		self];
	return [[WKDEditor alloc] initWithDocument:WKDParse(xml) undoManager:nil];
}

- (void)testACompensationStartIsOnlyInASubprocessEventSubprocess
{
	WKDEditor *editor = [self withEventSubProcesses];
	XCTAssertEqualObjects([editor.model nodeWithId:@"undoStart"].parent.elementId, @"undoShip");
	XCTAssertTrue([WKDTitles([editor typesFor:@"undoStart"]) containsObject:@"Compensation Start Event"]);
	NSArray *process = WKDTitles([editor typesFor:@"signalStart"]);
	XCTAssertTrue([process containsObject:@"Error Start Event"], @"it is an event subprocess");
	XCTAssertFalse([process containsObject:@"Compensation Start Event"], @"but the process is not compensated");
	XCTAssertFalse([WKDTitles([editor typesFor:@"shipStart"]) containsObject:@"Compensation Start Event"],
	               @"nor does a subprocess start on it");
	NSString *reason = nil;
	XCTAssertTrue([editor changeType:@"undoStart" to:[WKDNodeType type:@"startEvent"
	                                                   eventDefinition:@"compensateEventDefinition" title:nil]
	                           error:&reason], @"%@", reason);
	XCTAssertEqualObjects([editor.model nodeWithId:@"undoStart"].eventDefinition, @"compensateEventDefinition");
}

- (void)testATaskBecomesAnother
{
	WKDEditor *editor = [self modeller];
	NSString *reason = nil;
	XCTAssertTrue([editor changeType:@"review" to:[WKDNodeType type:@"serviceTask" eventDefinition:nil title:nil]
	                           error:&reason], @"%@", reason);
	WKDNode *review = [editor.model nodeWithId:@"review"];
	XCTAssertEqualObjects(review.type, @"serviceTask");
	XCTAssertEqualObjects([review.element name], @"bpmn:serviceTask", @"in its prefix");
	XCTAssertEqualObjects(review.name, @"Review");
	XCTAssertNil(WKDQualifiedAttribute(editor.document, review.element, WKDCamundaNamespace, @"candidateGroups"),
	             @"who does a user task goes");
	XCTAssertNotNil(WKDDescendants(review.element, WKDCamundaNamespace, @"inputParameter").firstObject,
	                @"its parameters stay");
	XCTAssertEqual([[editor.model flowsOf:review] count], (NSUInteger)2, @"and its flows");
	XCTAssertNotNil([editor.model nodeWithId:@"late"].host, @"and what is attached to it");
}

- (void)testATypeChangeIsUndone
{
	NSUndoManager *undo = [[NSUndoManager alloc] init];
	[undo setGroupsByEvent:NO];
	WKDEditor *editor = [[WKDEditor alloc] initWithDocument:WKDParse(WKDModellerFile) undoManager:undo];
	NSString *before = [editor.document XMLString];
	[undo beginUndoGrouping];
	XCTAssertTrue([editor changeType:@"review" to:[WKDNodeType type:@"serviceTask" eventDefinition:nil title:nil] error:NULL]);
	[undo endUndoGrouping];
	NSString *after = [editor.document XMLString];
	[undo beginUndoGrouping];
	XCTAssertTrue([editor changeType:@"late" to:[WKDNodeType type:@"boundaryEvent" eventDefinition:@"messageEventDefinition"
	                                                           title:nil] error:NULL]);
	[undo endUndoGrouping];
	WKDNode *review = [editor.model nodeWithId:@"review"], *late = [editor.model nodeWithId:@"late"];
	XCTAssertNil(late.timerValue, @"what the timer held goes with it");
	XCTAssertEqualObjects(late.eventDefinition, @"messageEventDefinition");

	[undo undo];
	XCTAssertEqualObjects([editor.document XMLString], after);
	XCTAssertEqualObjects(late.timerValue, @"PT1H");
	[undo undo];
	XCTAssertEqualObjects([editor.document XMLString], before);
	XCTAssertEqualObjects(review.type, @"userTask");
	XCTAssertEqualObjects(review.candidateGroups, @"clerks");
	[undo redo];
	XCTAssertEqualObjects([editor.document XMLString], after);
	XCTAssertNil(review.candidateGroups);
}

- (void)testAGatewayBecomesAnother
{
	WKDEditor *editor = [self modeller];
	XCTAssertTrue([editor changeType:@"ok" to:[WKDNodeType type:@"inclusiveGateway" eventDefinition:nil title:nil]
	                           error:NULL]);
	XCTAssertEqualObjects(WKDAttribute([editor elementWithId:@"ok"], @"default"), @"f4", @"an inclusive one has defaults");
	XCTAssertTrue([editor changeType:@"ok" to:[WKDNodeType type:@"parallelGateway" eventDefinition:nil title:nil]
	                           error:NULL]);
	XCTAssertNil(WKDAttribute([editor elementWithId:@"ok"], @"default"), @"a parallel one has none");
}

- (void)testAnEventChangesItsDefinition
{
	WKDEditor *editor = [self modeller];
	NSString *reason = nil;
	XCTAssertTrue([editor changeType:@"late" to:[WKDNodeType type:@"boundaryEvent"
	                                            eventDefinition:@"messageEventDefinition" title:nil] error:&reason]);
	WKDNode *late = [editor.model nodeWithId:@"late"];
	XCTAssertEqualObjects(late.eventDefinition, @"messageEventDefinition");
	XCTAssertNil(WKDChild(late.element, WKDBpmnNamespace, @"timerEventDefinition"));
	XCTAssertEqualObjects([[WKDChildren(late.element, WKDBpmnNamespace, nil) lastObject] localName],
	                      @"messageEventDefinition", @"after its outgoing");

	XCTAssertTrue([editor changeType:@"refused" to:[WKDNodeType type:@"endEvent"
	                                               eventDefinition:@"terminateEventDefinition" title:nil] error:NULL]);
	XCTAssertEqualObjects([editor.model nodeWithId:@"refused"].eventDefinition, @"terminateEventDefinition");
	XCTAssertTrue([editor changeType:@"refused" to:[WKDNodeType type:@"endEvent" eventDefinition:nil title:nil]
	                           error:NULL]);
	XCTAssertNil([editor.model nodeWithId:@"refused"].eventDefinition, @"a none event again");

	XCTAssertFalse([editor changeType:@"refused" to:[WKDNodeType type:@"startEvent" eventDefinition:nil title:nil]
	                            error:&reason]);
	XCTAssertEqualObjects(reason, @"The node cannot become that.");
	XCTAssertFalse([editor changeType:@"review" to:[WKDNodeType type:@"exclusiveGateway" eventDefinition:nil title:nil]
	                            error:&reason]);
}

@end
