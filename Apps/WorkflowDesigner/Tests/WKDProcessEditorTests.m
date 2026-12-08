#import <XCTest/XCTest.h>
#import "WKDProcessEditor.h"
#import "WKDFixtures.h"
#if __has_include(<WorkflowKit/WorkflowKit.h>)
#import <WorkflowKit/WorkflowKit.h>
#else
#import "WorkflowKit.h"
#endif

/* What the designer's parts share: the process, the selection that follows
 * its changes, and what the engine finds wrong with it. */
@interface WKDProcessEditorTests : XCTestCase
@end

static NSString *const WKDTwoEndsFile =
	@"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
	@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" id=\"d\">\n"
	@"  <bpmn:process id=\"order\" isExecutable=\"true\">\n"
	@"    <bpmn:startEvent id=\"s\"/>\n"
	@"    <bpmn:exclusiveGateway id=\"x\"/>\n"
	@"    <bpmn:endEvent id=\"yes\"/>\n"
	@"    <bpmn:endEvent id=\"no\"/>\n"
	@"    <bpmn:sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"x\"/>\n"
	@"    <bpmn:sequenceFlow id=\"f2\" sourceRef=\"x\" targetRef=\"yes\"/>\n"
	@"    <bpmn:sequenceFlow id=\"f3\" sourceRef=\"x\" targetRef=\"no\"/>\n"
	@"  </bpmn:process>\n"
	@"</bpmn:definitions>\n";

@implementation WKDProcessEditorTests

- (WKDProcessEditor *)modeller
{
	NSError *error = nil;
	WKDProcessEditor *editor = [[WKDProcessEditor alloc] initWithData:[WKDModellerFile dataUsingEncoding:NSUTF8StringEncoding]
	                                                      undoManager:nil error:&error];
	XCTAssertNotNil(editor, @"%@", error);
	return editor;
}

- (void)testTheTextIsReadAndWrittenBack
{
	WKDProcessEditor *editor = [self modeller];
	XCTAssertFalse(editor.laidOut, @"it has its diagram");
	WKDProcessEditor *again = [[WKDProcessEditor alloc] initWithData:[editor data] undoManager:nil error:NULL];
	XCTAssertNotNil([again.editor.model nodeWithId:@"review"]);
	NSError *error = nil;
	XCTAssertNil([[WKDProcessEditor alloc] initWithData:[@"<notBpmn/>" dataUsingEncoding:NSUTF8StringEncoding]
	                                        undoManager:nil error:&error]);
	XCTAssertNotNil(error);
	WKDProcessEditor *fresh = [[WKDProcessEditor alloc] initNewProcessWithUndoManager:nil];
	XCTAssertEqual([fresh.editor.model.nodes count], (NSUInteger)1, @"a start event");
}

- (void)testTheSelectionFollowsTheProcess
{
	WKDProcessEditor *editor = [self modeller];
	__block NSUInteger selections = 0, changes = 0;
	NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
	id selected = [center addObserverForName:WKDSelectionDidChangeNotification object:editor.selection queue:nil
	                              usingBlock:^(NSNotification *note) { selections++; }];
	id changed = [center addObserverForName:WKDProcessEditorDidChangeNotification object:editor queue:nil
	                             usingBlock:^(NSNotification *note) { changes++; }];
	editor.selection.selectedIds = @[ @"review", @"ok" ];
	XCTAssertEqualObjects(editor.selection.selectedId, @"review");
	editor.selection.selectedIds = @[ @"review", @"ok" ];
	XCTAssertEqual(selections, (NSUInteger)1, @"the same again is no change");
	[editor.editor deleteElements:@[ @"review" ]];
	XCTAssertEqualObjects(editor.selection.selectedIds, @[ @"ok" ], @"what went is not selected");
	XCTAssertEqual(selections, (NSUInteger)2);
	XCTAssertEqual(changes, (NSUInteger)1);
	[center removeObserver:selected];
	[center removeObserver:changed];
}

/* The text changed some other way -- undone in, or typed into, the text
 * the process is the model of -- read again: what is selected kept where
 * it still is. */
- (void)testTheTextIsReadAgain
{
	WKDProcessEditor *editor = [self modeller];
	editor.selection.selectedIds = @[ @"review", @"ok" ];
	__block NSUInteger changes = 0;
	id changed = [[NSNotificationCenter defaultCenter] addObserverForName:WKDProcessEditorDidChangeNotification
	                                                               object:editor queue:nil
	                                                           usingBlock:^(NSNotification *note) { changes++; }];
	WKDEditor *before = editor.editor;
	NSString *text = [[NSString alloc] initWithData:[editor data] encoding:NSUTF8StringEncoding];
	text = [text stringByReplacingOccurrencesOfString:@"name=\"Review\"" withString:@"name=\"Check\""];
	/* ok renamed, and the flows and the shape naming it */
	text = [text stringByReplacingOccurrencesOfString:@"\"ok\"" withString:@"\"fine\""];
	NSError *error = nil;
	XCTAssertTrue([editor readData:[text dataUsingEncoding:NSUTF8StringEncoding] error:&error], @"%@", error);
	XCTAssertNotEqual(editor.editor, before, @"an editor of the text as it is");
	XCTAssertEqualObjects([editor.editor.model nodeWithId:@"review"].name, @"Check");
	XCTAssertEqualObjects(editor.selection.selectedIds, @[ @"review" ], @"what is no longer there is not selected");
	XCTAssertEqual(changes, (NSUInteger)1);
	XCTAssertFalse(editor.laidOut, @"its diagram read with it");

	XCTAssertFalse([editor readData:[@"<notBpmn/>" dataUsingEncoding:NSUTF8StringEncoding] error:&error]);
	XCTAssertNotNil(error);
	XCTAssertEqualObjects([editor.editor.model nodeWithId:@"review"].name, @"Check", @"nothing changed");
	XCTAssertEqual(changes, (NSUInteger)1);

	/* Its changes are followed, not the last editor's. */
	[editor.editor deleteElements:@[ @"review" ]];
	XCTAssertEqualObjects(editor.selection.selectedIds, @[]);
	XCTAssertEqual(changes, (NSUInteger)2);
	[[NSNotificationCenter defaultCenter] removeObserver:changed];
}

- (void)testTheEnginesProblemsAreCheckedWithWhatIsBeside
{
	WKDProcessEditor *editor = [self modeller];
	editor.fileName = @"order.bpmn";
	[editor checkNow];
	NSArray *before = editor.problems;
	__block NSUInteger told = 0;
	id observer = [[NSNotificationCenter defaultCenter] addObserverForName:WKDProcessEditorProblemsDidChangeNotification
	                                                                object:editor queue:nil
	                                                            usingBlock:^(NSNotification *note) { told++; }];
	/* review's outgoing flow gone: it ends nowhere. */
	[editor.editor deleteElements:@[ @"f2" ]];
	[editor checkNow];
	XCTAssertEqualObjects([before valueForKey:@"isAdvice"], (@[ @YES, @YES ]), @"only advice before: %@", before);
	XCTAssertFalse([[editor.problems firstObject] isAdvice], @"%@", editor.problems);
	XCTAssertTrue([[editor.problems valueForKey:@"elementId"] containsObject:@"review"], @"%@", editor.problems);
	XCTAssertEqualObjects([[editor.problems firstObject] resourceName], @"order.bpmn");
	XCTAssertNotNil(editor.problem);
	XCTAssertEqual(told, (NSUInteger)1);
	[editor checkNow];
	XCTAssertEqual(told, (NSUInteger)1, @"the same problems are no news");
	[[NSNotificationCenter defaultCenter] removeObserver:observer];
}

/* Advice on the structure comes after the problems, and does not make the
 * process one the engine refuses. */
- (void)testAdviceIsNoProblem
{
	NSError *error = nil;
	WKDProcessEditor *editor = [[WKDProcessEditor alloc] initWithData:[WKDTwoEndsFile dataUsingEncoding:NSUTF8StringEncoding]
	                                                      undoManager:nil error:&error];
	XCTAssertNotNil(editor, @"%@", error);
	[editor checkNow];
	XCTAssertEqual([editor.problems count], (NSUInteger)2, @"two end events, a decision closed by no merge: %@",
	               editor.problems);
	for (WFProblem *problem in editor.problems) {
		XCTAssertTrue(problem.isAdvice, @"%@", problem);
	}
	XCTAssertNil(editor.problem, @"the engine runs it");
}

@end
