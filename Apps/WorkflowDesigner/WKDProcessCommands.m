#import "WKDProcessCommands.h"
#import "WKDDecisions.h"
#import "WKDDeployment.h"
#import "WKDXML.h"
#import <objc/runtime.h>

static NSString * const WKDFragmentPasteboardType = @"local.workflowkit.bpmn-fragment";

@implementation WKDProcessCommands
{
	/* Pastes since the last copy: each lands a step further down. */
	NSUInteger _pastes;
}

- (instancetype)initWithProcessEditor:(WKDProcessEditor *)processEditor
{
	if ((self = [super init])) {
		_processEditor = processEditor;
	}
	return self;
}

- (WKDEditor *)editor
{
	return _processEditor.editor;
}

- (WKDSelection *)selection
{
	return _processEditor.selection;
}

/* The one element selected, if one is. */
- (NSString *)selectedId
{
	NSArray *ids = [self selection].selectedIds;
	return [ids count] == 1 ? [ids firstObject] : nil;
}

- (void)refuse:(NSString *)reason
{
	[self.host commands:self refused:reason];
}

- (void)select:(NSArray<NSString *> *)elementIds
{
	[self selection].selectedIds = elementIds;
}

#pragma mark Arranging

- (IBAction)arrange:(id)sender
{
	[self refuse:nil];
	[[self editor] arrange];
	[self.host commandsDidArrange:self];
}

- (NSArray<NSString *> *)selectedShapes
{
	NSMutableArray *shapes = [NSMutableArray array];
	for (NSString *elementId in [self selection].selectedIds) {
		if ([[self editor].model nodeWithId:elementId] != nil) {
			[shapes addObject:elementId];
		}
	}
	return shapes;
}

- (void)align:(WKDAlignment)alignment
{
	[self refuse:[[self editor] alignElements:[self selectedShapes] to:alignment]
	                 ? nil : @"Select two shapes or more to line up with the first."];
}

- (IBAction)alignLeftEdges:(id)sender
{
	[self align:WKDAlignLeft];
}

- (IBAction)alignCentres:(id)sender
{
	[self align:WKDAlignCentre];
}

- (IBAction)alignRightEdges:(id)sender
{
	[self align:WKDAlignRight];
}

- (IBAction)alignTopEdges:(id)sender
{
	[self align:WKDAlignTop];
}

- (IBAction)alignMiddles:(id)sender
{
	[self align:WKDAlignMiddle];
}

- (IBAction)alignBottomEdges:(id)sender
{
	[self align:WKDAlignBottom];
}

- (void)distributeVertically:(BOOL)vertically
{
	[self refuse:[[self editor] distributeElements:[self selectedShapes] vertically:vertically]
	                 ? nil : @"Select three shapes or more to spread out."];
}

- (IBAction)distributeAcross:(id)sender
{
	[self distributeVertically:NO];
}

- (IBAction)distributeDown:(id)sender
{
	[self distributeVertically:YES];
}

#pragma mark Pools, lanes, types and names

- (IBAction)addPool:(id)sender
{
	NSString *pool = [[self editor] addPool];
	if (pool != nil) {
		[self select:@[ pool ]];
	}
}

- (IBAction)addParticipant:(id)sender
{
	NSString *pool = [[self editor] addParticipant];
	if (pool != nil) {
		[self select:@[ pool ]];
	}
}

- (IBAction)addLane:(id)sender
{
	/* After the lane selected, else at the bottom of the pool. */
	NSString *selected = [self selectedId];
	NSString *after = [[self editor].model laneWithId:selected] != nil ? selected : nil;
	NSString *lane = [[self editor] addLaneAfter:after];
	if (lane != nil) {
		[self select:@[ lane ]];
	}
}

- (IBAction)changeType:(id)sender
{
	WKDNodeType *type = [sender representedObject];
	NSString *selected = [self selectedId];
	if (![type isKindOfClass:[WKDNodeType class]] || selected == nil) {
		return;
	}
	NSString *reason = nil;
	BOOL done = [[self editor] changeType:selected to:type error:&reason];
	[self refuse:done ? nil : reason];
}

- (IBAction)rename:(id)sender
{
	if ([self selectedId] != nil) {
		[self.host commands:self rename:[self selectedId]];
	}
}

#pragma mark The clipboard

/* The selection as a fragment of BPMN; nil, with a beep, when there is
 * nothing in it to copy. */
- (NSXMLDocument *)fragmentOfSelection
{
	NSXMLDocument *fragment = [[self editor] fragmentOfElements:[self selection].selectedIds];
	if (fragment == nil) {
		NSBeep();
	}
	return fragment;
}

- (IBAction)copy:(id)sender
{
	NSXMLDocument *fragment = [self fragmentOfSelection];
	if (fragment == nil) {
		return;
	}
	NSString *xml = [fragment XMLStringWithOptions:NSXMLNodePrettyPrint];
	NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
	[pasteboard declareTypes:@[ WKDFragmentPasteboardType, NSPasteboardTypeString ] owner:nil];
	[pasteboard setString:xml forType:WKDFragmentPasteboardType];
	[pasteboard setString:xml forType:NSPasteboardTypeString];
	_pastes = 0;
}

- (IBAction)cut:(id)sender
{
	if ([self fragmentOfSelection] != nil) {
		[self copy:sender];
		[[self editor] deleteElements:[self selection].selectedIds];
	}
}

/* Pasted a step further down each time, the elements pasted selected. */
- (void)pasteFragment:(NSXMLDocument *)fragment
{
	_pastes++;
	NSString *reason = nil;
	NSArray *added = [[self editor] paste:fragment offset:NSMakeSize(30.0 * _pastes, 30.0 * _pastes) error:&reason];
	[self refuse:added == nil ? reason : nil];
	if (added != nil) {
		[self select:added];
	}
}

- (IBAction)paste:(id)sender
{
	NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
	NSString *xml = [pasteboard stringForType:WKDFragmentPasteboardType] ?: [pasteboard stringForType:NSPasteboardTypeString];
	NSXMLDocument *fragment = [xml length] > 0 ? [[NSXMLDocument alloc] initWithXMLString:xml options:0 error:NULL] : nil;
	if (fragment == nil) {
		[self refuse:@"The clipboard holds no BPMN to paste."];
		NSBeep();
		return;
	}
	[self pasteFragment:fragment];
}

- (IBAction)duplicate:(id)sender
{
	NSXMLDocument *fragment = [self fragmentOfSelection];
	if (fragment != nil) {
		_pastes = 0;
		[self pasteFragment:fragment];
	}
}

#pragma mark Forms and decisions

/* The node whose form is edited: the one selected, if it holds one. */
- (WKDNode *)formNode
{
	WKDNode *node = [[self editor].model nodeWithId:[self selectedId] ?: @""];
	return node.elementType.holdsForm ? node : nil;
}

/* What is beside the process, which is saved; nil, said, when it is not. */
- (WKDDeployment *)deploymentKeeping:(NSString *)what
{
	NSURL *file = [self.host documentURLForCommands:self];
	if (file == nil) {
		[self.host commands:self alert:@"Save the process first."
		              detail:[NSString stringWithFormat:@"Its %@ are kept beside it, and deployed with it.", what]];
		return nil;
	}
	return [[WKDDeployment alloc] initWithModel:[self editor].model directory:[file URLByDeletingLastPathComponent]
	                                     edited:[self.host editedResourcesForCommands:self]];
}

- (IBAction)editForm:(id)sender
{
	WKDNode *node = [self formNode];
	if (node == nil) {
		[self.host commands:self alert:@"Select a user task or a start event."
		              detail:@"Their forms are what the form designer edits."];
		return;
	}
	WKDDeployment *deployment = [self deploymentKeeping:@"forms"];
	if (deployment == nil) {
		return;
	}
	NSError *error = nil;
	NSURL *form = [deployment formFileOf:node error:&error];
	if (form == nil) {
		[self.host commands:self alert:@"Could not make the form." detail:[error localizedDescription]];
		return;
	}
	if (node.embeddedForm == nil) {
		[[self editor] setEmbeddedForm:[form lastPathComponent] of:node.elementId];
	}
	[self.host commands:self open:form decision:nil];
}

/* The business rule task selected. */
- (WKDNode *)decisionNode
{
	WKDNode *node = [[self editor].model nodeWithId:[self selectedId] ?: @""];
	return node.elementType.evaluatesDecision ? node : nil;
}

- (IBAction)editDecision:(id)sender
{
	WKDNode *node = [self decisionNode];
	if (node == nil) {
		[self.host commands:self alert:@"Select a business rule task."
		              detail:@"Its decision is what the decision editor edits."];
		return;
	}
	if (node.decidesByExpression) {
		[self.host commands:self alert:@"The task names its decision by an expression."
		              detail:@"Which decision it evaluates is known only as it runs."];
		return;
	}
	WKDDeployment *deployment = [self deploymentKeeping:@"decisions"];
	if (deployment == nil) {
		return;
	}
	NSString *key = node.decisionKey ?: node.elementId;
	NSError *error = nil;
	NSURL *url = [deployment decisionFileOf:node key:key error:&error];
	if (url == nil) {
		[self.host commands:self alert:@"Could not make the decision's file." detail:[error localizedDescription]];
		return;
	}
	if (node.decisionKey == nil) {
		[[self editor] setDecisionKey:key of:node.elementId];
	}
	[self.host commands:self open:url decision:key];
}

#pragma mark Validation

- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
	SEL action = [item action];
	if (sel_isEqual(action, @selector(editForm:))) {
		return [self formNode] != nil;
	}
	if (sel_isEqual(action, @selector(editDecision:))) {
		return [self decisionNode] != nil;
	}
	if (sel_isEqual(action, @selector(addPool:))) {
		return [self editor].model.pool == nil;
	}
	if (sel_isEqual(action, @selector(addParticipant:))) {
		return [self editor].model.process != nil;
	}
	if (sel_isEqual(action, @selector(addLane:))) {
		/* Not into a pool with no process. */
		WKDLane *band = [[self editor].model laneWithId:[self selectedId]];
		return band == nil || band.process != nil;
	}
	if (sel_isEqual(action, @selector(copy:)) || sel_isEqual(action, @selector(cut:)) || sel_isEqual(action, @selector(duplicate:))) {
		return [[self selection].selectedIds count] > 0;
	}
	NSString *name = NSStringFromSelector(action);
	if ([name hasPrefix:@"align"]) {
		return [[self selectedShapes] count] >= 2;
	}
	if ([name hasPrefix:@"distribute"]) {
		return [[self selectedShapes] count] >= 3;
	}
	if (sel_isEqual(action, @selector(rename:)) || sel_isEqual(action, @selector(changeType:))) {
		return [self selectedId] != nil;
	}
	if (sel_isEqual(action, @selector(paste:))) {
		NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
		return [pasteboard availableTypeFromArray:@[ WKDFragmentPasteboardType, NSPasteboardTypeString ]] != nil;
	}
	return YES;
}

@end
