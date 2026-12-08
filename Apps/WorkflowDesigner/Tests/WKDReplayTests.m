#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>
#import "WKDProcessEditor.h"
#import "WKDReplay.h"
#import "WKDReplayViewController.h"
#import "WKDCanvasViewController.h"
#if __has_include(<WorkflowKit/WorkflowKit.h>)
#import <WorkflowKit/WorkflowKit.h>
#else
#import "WorkflowKit.h"
#endif

/* A decision closed by a parallel join: the join waits for ever. */
static NSString *const WKDStuckJoinFile =
	@"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
	@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" id=\"d\">\n"
	@"  <bpmn:process id=\"order\" isExecutable=\"true\">\n"
	@"    <bpmn:startEvent id=\"s\"/>\n"
	@"    <bpmn:exclusiveGateway id=\"x\"/>\n"
	@"    <bpmn:userTask id=\"a\"/>\n"
	@"    <bpmn:userTask id=\"b\"/>\n"
	@"    <bpmn:parallelGateway id=\"join\"/>\n"
	@"    <bpmn:endEvent id=\"e\"/>\n"
	@"    <bpmn:sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"x\"/>\n"
	@"    <bpmn:sequenceFlow id=\"f2\" sourceRef=\"x\" targetRef=\"a\"/>\n"
	@"    <bpmn:sequenceFlow id=\"f3\" sourceRef=\"x\" targetRef=\"b\"/>\n"
	@"    <bpmn:sequenceFlow id=\"f4\" sourceRef=\"a\" targetRef=\"join\"/>\n"
	@"    <bpmn:sequenceFlow id=\"f5\" sourceRef=\"b\" targetRef=\"join\"/>\n"
	@"    <bpmn:sequenceFlow id=\"f6\" sourceRef=\"join\" targetRef=\"e\"/>\n"
	@"  </bpmn:process>\n"
	@"</bpmn:definitions>\n";

/* A soundness problem's instance replayed: the replay's steps, the
 * canvas's tokens, and the replay bar from its XIB. */
@interface WKDReplayTests : XCTestCase
@end

@implementation WKDReplayTests

+ (void)setUp
{
	[NSApplication sharedApplication];
}

- (WKDProcessEditor *)stuck
{
	NSError *error = nil;
	WKDProcessEditor *editor = [[WKDProcessEditor alloc]
		initWithData:[WKDStuckJoinFile dataUsingEncoding:NSUTF8StringEncoding] undoManager:nil error:&error];
	XCTAssertNotNil(editor, @"%@", error);
	[editor checkNow];
	return editor;
}

- (WFProblem *)joinProblemOf:(WKDProcessEditor *)editor
{
	for (WFProblem *problem in editor.problems) {
		if ([problem.elementId isEqualToString:@"join"] && problem.trace != nil) {
			return problem;
		}
	}
	XCTFail(@"no finding on join with a trace in %@", editor.problems);
	return nil;
}

- (void)testAReplayStepsThroughTheInstance
{
	WKDProcessEditor *editor = [self stuck];
	WFProblem *problem = [self joinProblemOf:editor];
	WKDReplay *replay = [[WKDReplay alloc] initWithProblem:problem];
	XCTAssertEqual([replay.steps count], (NSUInteger)4, @"%@", replay.steps);
	XCTAssertTrue(replay.atStart);
	XCTAssertNil([replay stepElementId]);
	XCTAssertEqualObjects([[replay tokens] allObjects], @[ @"s" ]);
	XCTAssertEqualObjects([replay summary], @"Step 1 of 4: it begins");
	[replay stepForward];
	XCTAssertEqualObjects([replay stepElementId], @"s");
	XCTAssertEqualObjects([[replay tokens] allObjects], @[ @"f1" ]);
	replay.index = 99;
	XCTAssertTrue(replay.atEnd);
	XCTAssertEqual(replay.index, (NSUInteger)3);
	NSSet *ran = [replay ran];
	XCTAssertTrue([ran containsObject:@"s"] && [ran containsObject:@"x"]);
	NSString *last = [[[replay tokens] allObjects] firstObject];
	XCTAssertTrue([last isEqualToString:@"f4"] || [last isEqualToString:@"f5"], @"%@", last);
	XCTAssertTrue([[replay summary] hasSuffix:problem.message], @"%@", [replay summary]);
	[replay stepBack];
	XCTAssertEqual(replay.index, (NSUInteger)2);
	XCTAssertNil([[WKDReplay alloc] initWithProblem:nil]);
}

/* Replayed, the problem's element is selected and the canvas draws the
 * step's tokens; a change to the process ends it. */
- (void)testTheCanvasDrawsTheReplaysTokens
{
	WKDProcessEditor *editor = [self stuck];
	WKDCanvasViewController *canvas = [[WKDCanvasViewController alloc] initWithProcessEditor:editor];
	[canvas view];
	XCTAssertEqual([canvas.canvas.replayTokens count], (NSUInteger)0);
	XCTAssertTrue([editor replayProblem:[self joinProblemOf:editor]]);
	XCTAssertEqualObjects(editor.selection.selectedIds, @[ @"join" ]);
	XCTAssertEqualObjects([canvas.canvas.replayTokens allObjects], @[ @"s" ]);
	XCTAssertEqual([[canvas.canvas replayTokenPoints] count], (NSUInteger)1);
	editor.replay.index = 3;
	XCTAssertEqual([[canvas.canvas replayTokenPoints] count], (NSUInteger)1, @"a token on the flow into the join");
	XCTAssertEqualObjects(canvas.canvas.replayStep, [editor.replay stepElementId]);
	XCTAssertTrue([canvas.canvas.replayRan containsObject:@"x"]);
	[canvas.canvas display];
	[editor.editor setName:@"Approve" of:@"a"];
	XCTAssertNil(editor.replay, @"a change ends it");
	XCTAssertEqual([canvas.canvas.replayTokens count], (NSUInteger)0);
}

- (void)testTheReplayBarLoadsConnectedAndSteps
{
	WKDProcessEditor *editor = [self stuck];
	WKDReplayViewController *bar = [[WKDReplayViewController alloc] initWithProcessEditor:editor];
	XCTAssertNotNil([bar view]);
	XCTAssertNotNil(bar.summaryField);
	XCTAssertNotNil(bar.backButton);
	XCTAssertNotNil(bar.forwardButton);
	XCTAssertNotNil(bar.playButton);
	for (NSButton *button in @[ bar.backButton, bar.forwardButton, bar.playButton ]) {
		XCTAssertEqual([button target], bar);
	}
	XCTAssertFalse([bar.playButton isEnabled], @"nothing to replay");
	[editor replayProblem:[self joinProblemOf:editor]];
	XCTAssertEqualObjects([bar.summaryField stringValue], @"Step 1 of 4: it begins");
	XCTAssertFalse([bar.backButton isEnabled]);
	XCTAssertTrue([bar.forwardButton isEnabled]);
	[bar stepForward:nil];
	XCTAssertEqualObjects([bar.summaryField stringValue], @"Step 2 of 4: s ran");
	XCTAssertTrue([bar.backButton isEnabled]);
	[bar play:nil];
	XCTAssertTrue(bar.playing);
	XCTAssertEqualObjects([bar.playButton title], @"Pause");
	NSDate *until = [NSDate dateWithTimeIntervalSinceNow:5];
	while (bar.playing && [until timeIntervalSinceNow] > 0) {
		[[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
	}
	XCTAssertFalse(bar.playing, @"it stops at the last step");
	XCTAssertTrue(editor.replay.atEnd);
	XCTAssertFalse([bar.forwardButton isEnabled]);
	XCTAssertEqualObjects([bar.playButton title], @"Play");
	[bar done:nil];
	XCTAssertNil(editor.replay);
	XCTAssertEqualObjects([bar.summaryField stringValue], @"");
}

@end
