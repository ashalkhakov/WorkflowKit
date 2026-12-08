#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>
#import "WKDCanvasViewController.h"
#import "WKDOutlineViewController.h"
#import "WKDPaletteViewController.h"
#import "WKDInspectorViewController.h"
#import "WKDProcessCommands.h"
#import "WKDFixtures.h"
#import <objc/runtime.h>

/* What the commands told their host. */
@interface WKDTestHost : NSObject <WKDProcessCommandsHost>
@property (nonatomic, copy) NSString *refusal;
@property (nonatomic) NSUInteger arranged;
@end

@implementation WKDTestHost
- (void)commands:(WKDProcessCommands *)commands refused:(NSString *)reason { self.refusal = reason; }
- (void)commands:(WKDProcessCommands *)commands say:(NSString *)status {}
- (void)commands:(WKDProcessCommands *)commands alert:(NSString *)message detail:(NSString *)detail { self.refusal = message; }
- (NSURL *)documentURLForCommands:(WKDProcessCommands *)commands { return nil; }
- (NSDictionary *)editedResourcesForCommands:(WKDProcessCommands *)commands { return @{}; }
- (void)commands:(WKDProcessCommands *)commands open:(NSURL *)url decision:(NSString *)decision {}
- (void)commands:(WKDProcessCommands *)commands rename:(NSString *)elementId {}
- (void)commandsDidArrange:(WKDProcessCommands *)commands { self.arranged++; }
@end

/* The designer's parts, each from its XIB and connected, following the
 * process editor they share. */
@interface WKDPartsTests : XCTestCase
@end

@implementation WKDPartsTests

+ (void)setUp
{
	[NSApplication sharedApplication];
}

- (WKDProcessEditor *)modeller
{
	return [[WKDProcessEditor alloc] initWithData:[WKDModellerFile dataUsingEncoding:NSUTF8StringEncoding]
	                                  undoManager:nil error:NULL];
}

static NSArray *
WKDTitles(NSMenu *menu)
{
	NSMutableArray *titles = [NSMutableArray array];
	for (NSMenuItem *item in [menu itemArray]) {
		if (![item isSeparatorItem]) {
			[titles addObject:[item title]];
		}
	}
	return titles;
}

/* The text read again: the canvas draws the process as it is, and the
 * inspector edits it, not the process read before. */
- (void)testThePartsFollowTheTextReadAgain
{
	WKDProcessEditor *editor = [self modeller];
	WKDCanvasViewController *canvas = [[WKDCanvasViewController alloc] initWithProcessEditor:editor];
	[canvas view];
	WKDInspectorViewController *inspector = [[WKDInspectorViewController alloc] initWithProcessEditor:editor showingProcess:NO];
	[inspector view];
	editor.selection.selectedIds = @[ @"review" ];
	WKDElementModel *before = [inspector.models firstObject];
	NSString *text = [[NSString alloc] initWithData:[editor data] encoding:NSUTF8StringEncoding];
	XCTAssertTrue([editor readData:[[text stringByReplacingOccurrencesOfString:@"name=\"Review\"" withString:@"name=\"Check\""]
	                                   dataUsingEncoding:NSUTF8StringEncoding] error:NULL]);
	XCTAssertEqual(canvas.canvas.model, editor.editor.model);
	WKDElementModel *general = [inspector.models firstObject];
	XCTAssertNotEqual(general, before, @"built again, over the editor of the text as it is");
	XCTAssertEqualObjects(general.editor, editor.editor);
	[general setValue:@"Checked" forKey:@"name"];
	XCTAssertEqualObjects([editor.editor.model nodeWithId:@"review"].name, @"Checked");
}

- (void)testThePartsLoadFromTheirXIBsConnected
{
	WKDProcessEditor *editor = [self modeller];
	WKDCanvasViewController *canvas = [[WKDCanvasViewController alloc] initWithProcessEditor:editor];
	XCTAssertTrue([canvas.view isKindOfClass:[NSScrollView class]]);
	XCTAssertNotNil(canvas.canvas);
	XCTAssertEqual([(NSScrollView *)canvas.view documentView], canvas.canvas);
	XCTAssertEqual(canvas.canvas.canvasDelegate, canvas);
	XCTAssertEqual([canvas.elementMenu numberOfItems], (NSInteger)11, @"the right click's items");
	XCTAssertNotNil([canvas.canvas.model nodeWithId:@"review"]);

	WKDOutlineViewController *outline = [[WKDOutlineViewController alloc] initWithProcessEditor:editor];
	XCTAssertNotNil(outline.view);
	XCTAssertNotNil(outline.outlineView);
	XCTAssertGreaterThan([outline.outlineView numberOfRows], (NSInteger)1, @"the process and its nodes");

	WKDPaletteViewController *palette = [[WKDPaletteViewController alloc] init];
	XCTAssertNotNil(palette.view);
	XCTAssertEqual((id)palette.palette, (id)palette.view);
	XCTAssertEqual((id)palette.palette.delegate, (id)palette);

}

/* A click on a data association, or on a text annotation's
 * association, picks it, as one on a sequence flow does. */
- (void)testAssociationsArePickedOnTheCanvas
{
	WKDProcessEditor *editor = [self modeller];
	WKDCanvasViewController *canvas = [[WKDCanvasViewController alloc] initWithProcessEditor:editor];
	[canvas view];
	/* Below and above everything, so that no flow passes them. */
	NSRect review = [editor.editor.model nodeWithId:@"review"].bounds;
	double top = NSMinY(review), bottom = NSMaxY(review);
	for (WKDNode *node in editor.editor.model.nodes) {
		top = MIN(top, NSMinY(node.bounds));
		bottom = MAX(bottom, NSMaxY(node.bounds));
	}
	for (WKDFlow *flow in editor.editor.model.flows) {
		for (NSValue *point in flow.waypoints) {
			top = MIN(top, [point pointValue].y);
			bottom = MAX(bottom, [point pointValue].y);
		}
	}
	NSString *dataId = [editor.editor insertNodeOfType:@"dataObjectReference" eventDefinition:nil
	                                                at:NSMakePoint(NSMidX(review), bottom + 150) error:NULL];
	NSString *noteId = [editor.editor insertNodeOfType:@"textAnnotation" eventDefinition:nil
	                                                at:NSMakePoint(NSMidX(review) + 250, top - 150) error:NULL];
	NSString *reason = nil;
	NSString *inputId = [editor.editor connect:dataId to:@"review" error:&reason];
	XCTAssertNotNil(inputId, @"%@", reason);
	NSString *associationId = [editor.editor connect:@"review" to:noteId error:&reason];
	XCTAssertTrue([associationId hasPrefix:@"Association_"], @"%@ %@", associationId, reason);
	canvas.canvas.model = editor.editor.model;

	/* Near the data object's end, clear of the flows. */
	NSArray *points = [editor.editor.model dataAssociationWithId:inputId].waypoints;
	NSPoint a = [[points firstObject] pointValue], b = [[points lastObject] pointValue];
	XCTAssertEqualObjects([canvas.canvas canvas:canvas.canvas itemAtPoint:NSMakePoint(a.x + (b.x - a.x) / 5,
		a.y + (b.y - a.y) / 5)], inputId);
	points = [editor.editor.model flowWithId:associationId].waypoints;
	a = [[points firstObject] pointValue];
	b = [[points lastObject] pointValue];
	XCTAssertEqualObjects([canvas.canvas canvas:canvas.canvas itemAtPoint:NSMakePoint((a.x + b.x) / 2, (a.y + b.y) / 2)],
		associationId);
}

- (void)testTheCanvasAndTheOutlineFollowTheSelection
{
	WKDProcessEditor *editor = [self modeller];
	WKDCanvasViewController *canvas = [[WKDCanvasViewController alloc] initWithProcessEditor:editor];
	WKDOutlineViewController *outline = [[WKDOutlineViewController alloc] initWithProcessEditor:editor];
	[canvas view];
	[outline view];
	editor.selection.selectedIds = @[ @"review" ];
	XCTAssertEqualObjects(canvas.canvas.selection, [NSSet setWithObject:@"review"]);
	XCTAssertGreaterThanOrEqual([outline.outlineView selectedRow], (NSInteger)0);

	canvas.canvas.selection = [NSSet setWithObject:@"ok"];
	[canvas canvasSelectionDidChange:canvas.canvas];
	XCTAssertEqualObjects(editor.selection.selectedIds, @[ @"ok" ], @"what the canvas selects is the selection");

	[editor.editor deleteElements:@[ @"ok" ]];
	XCTAssertEqualObjects(canvas.canvas.selection, [NSSet set], @"what went is not selected");
	XCTAssertNil([canvas.canvas.model nodeWithId:@"ok"], @"the canvas shows the process as it is");
}

- (void)testTheRightClicksMenuFitsTheSelection
{
	WKDProcessEditor *editor = [self modeller];
	WKDCanvasViewController *canvas = [[WKDCanvasViewController alloc] initWithProcessEditor:editor];
	[canvas view];
	editor.selection.selectedIds = @[ @"review" ];
	NSMenu *menu = [canvas canvasMenu:canvas.canvas];
	NSArray *titles = WKDTitles(menu);
	XCTAssertTrue([titles containsObject:@"Rename"]);
	XCTAssertFalse([titles containsObject:@"Add Lane"], @"not a lane");
	XCTAssertFalse([titles containsObject:@"Align"], @"one shape");
	NSMenu *types = [[menu itemWithTitle:@"Change Type"] submenu];
	XCTAssertGreaterThan([types numberOfItems], (NSInteger)1, @"the other tasks");
	NSUInteger current = 0;
	for (NSMenuItem *item in [types itemArray]) {
		current += [item state] == NSControlStateValueOn ? 1 : 0;
		XCTAssertTrue(sel_isEqual([item action], @selector(changeType:)));
		XCTAssertNotNil([item representedObject]);
	}
	XCTAssertEqual(current, (NSUInteger)1, @"its own type checked");
	XCTAssertEqual([canvas.elementMenu numberOfItems], (NSInteger)11, @"the XIB's menu as it was");

	editor.selection.selectedIds = @[ @"review", @"ok" ];
	titles = WKDTitles([canvas canvasMenu:canvas.canvas]);
	XCTAssertTrue([titles containsObject:@"Align"]);
	XCTAssertTrue([titles containsObject:@"Distribute"]);
	XCTAssertFalse([titles containsObject:@"Rename"], @"two selected");
	XCTAssertTrue([titles containsObject:@"Copy"]);
}

/* The commands are validated by their actions' names: a XIB's action,
 * made from its name, is not always == the compiler's @selector() on
 * GNUstep. */
- (void)testTheCommandsAreValidatedByTheirActionsNames
{
	WKDProcessEditor *editor = [self modeller];
	WKDProcessCommands *commands = [[WKDProcessCommands alloc] initWithProcessEditor:editor];
	commands.host = [[WKDTestHost alloc] init];
	BOOL (^enabled)(NSString *) = ^BOOL(NSString *action) {
		NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:action action:NSSelectorFromString(action) keyEquivalent:@""];
		return [commands validateUserInterfaceItem:item];
	};
	editor.selection.selectedIds = @[];
	for (NSString *action in @[ @"copy:", @"cut:", @"duplicate:", @"rename:", @"changeType:" ]) {
		XCTAssertFalse(enabled(action), @"%@ with nothing selected", action);
	}
	editor.selection.selectedIds = @[ @"review" ];
	XCTAssertTrue(enabled(@"copy:"));
	XCTAssertTrue(enabled(@"rename:"), @"one selected");
	XCTAssertEqual(enabled(@"addPool:"), editor.editor.model.pool == nil);
	editor.selection.selectedIds = @[ @"review", @"ok" ];
	XCTAssertFalse(enabled(@"rename:"), @"two selected");
}

- (void)testTheCommandsActOnTheSelection
{
	WKDProcessEditor *editor = [self modeller];
	WKDProcessCommands *commands = [[WKDProcessCommands alloc] initWithProcessEditor:editor];
	WKDTestHost *host = [[WKDTestHost alloc] init];
	commands.host = host;
	NSMenuItem *align = [[NSMenuItem alloc] initWithTitle:@"Left Edges" action:@selector(alignLeftEdges:) keyEquivalent:@""];
	editor.selection.selectedIds = @[ @"review" ];
	XCTAssertFalse([commands validateUserInterfaceItem:align], @"one shape");
	[commands alignLeftEdges:nil];
	XCTAssertNotNil(host.refusal);
	editor.selection.selectedIds = @[ @"review", @"ok" ];
	XCTAssertTrue([commands validateUserInterfaceItem:align]);
	[commands alignLeftEdges:nil];
	XCTAssertNil(host.refusal);
	XCTAssertEqual(NSMinX([editor.editor.model nodeWithId:@"ok"].bounds), NSMinX([editor.editor.model nodeWithId:@"review"].bounds));
	[commands arrange:nil];
	XCTAssertEqual(host.arranged, (NSUInteger)1);
	[commands addPool:nil];
	XCTAssertNotNil(editor.editor.model.pool);
	XCTAssertEqualObjects(editor.selection.selectedIds, @[ editor.editor.model.pool.elementId ], @"the pool made, selected");
}

@end
