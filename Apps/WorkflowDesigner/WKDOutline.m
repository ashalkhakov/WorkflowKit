#import "WKDOutline.h"
#import "WKDModel.h"
#import "WKDXML.h"

/* A row: what it shows and the element it is. */
@interface WKDOutlineItem : NSObject
@property (nonatomic, copy) NSString *elementId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) NSMutableArray<WKDOutlineItem *> *children;
@end

@implementation WKDOutlineItem
@end

static NSString *
WKDTitle(WKDNode *shape)
{
	return [shape.name length] > 0 ? shape.name : shape.elementType.title ?: shape.type;
}

@implementation WKDOutline
{
	NSOutlineView *_outlineView;
	WKDOutlineItem *_root;
	BOOL _selecting;
}

- (instancetype)initWithOutlineView:(NSOutlineView *)outlineView
{
	if ((self = [super init])) {
		_outlineView = outlineView;
		[outlineView setDataSource:(id)self];
		[outlineView setDelegate:(id)self];
	}
	return self;
}

/* A row for each flow out of the node or pool. */
- (void)addFlowsOf:(NSString *)elementId to:(WKDOutlineItem *)item in:(WKDModel *)diagram
{
	for (WKDFlow *connection in diagram.flows) {
		if (![connection.sourceId isEqualToString:elementId]) {
			continue;
		}
		WKDOutlineItem *flow = [[WKDOutlineItem alloc] init];
		flow.elementId = connection.elementId;
		NSString *arrow = connection.isAssociation ? @"⇢" : connection.isMessageFlow ? @"⤳" : @"→";
		NSString *target = connection.target != nil ? WKDTitle(connection.target)
			: connection.targetPool.name ?: connection.targetId;
		flow.title = [connection.name length] > 0
			? [NSString stringWithFormat:@"%@ %@ %@", connection.name, arrow, target]
			: [NSString stringWithFormat:@"%@ %@", arrow, target];
		[item.children addObject:flow];
	}
}

- (WKDOutlineItem *)itemFor:(WKDNode *)shape in:(WKDModel *)diagram
{
	WKDOutlineItem *item = [[WKDOutlineItem alloc] init];
	item.elementId = shape.elementId;
	item.title = WKDTitle(shape);
	item.children = [NSMutableArray array];
	NSMutableArray *inside = [NSMutableArray array];
	if (shape.isContainer) {
		[inside addObjectsFromArray:[diagram nodesIn:shape]];
	}
	for (WKDNode *other in diagram.nodes) {
		if (other.host == shape) {
			[inside addObject:other];
		}
	}
	for (WKDNode *child in inside) {
		[item.children addObject:[self itemFor:child in:diagram]];
	}
	[self addFlowsOf:shape.elementId to:item in:diagram];
	return item;
}

- (void)showDiagram:(WKDModel *)diagram
{
	WKDOutlineItem *root = [[WKDOutlineItem alloc] init];
	root.elementId = diagram.processId;
	root.title = WKDAttribute(diagram.process, @"name") ?: @"Process";
	root.children = [NSMutableArray array];
	for (WKDNode *shape in [diagram topNodesOfProcess:diagram.process]) {
		[root.children addObject:[self itemFor:shape in:diagram]];
	}
	if (diagram.pool != nil) {
		[self addFlowsOf:diagram.pool.elementId to:root in:diagram];
	}
	/* The other participants, each with its process's nodes. */
	for (WKDLane *pool in diagram.otherPools) {
		WKDOutlineItem *item = [[WKDOutlineItem alloc] init];
		item.elementId = pool.elementId;
		item.title = [pool.name length] > 0 ? pool.name : @"Participant";
		item.children = [NSMutableArray array];
		for (WKDNode *shape in pool.process != nil ? [diagram topNodesOfProcess:pool.process] : @[]) {
			[item.children addObject:[self itemFor:shape in:diagram]];
		}
		[self addFlowsOf:pool.elementId to:item in:diagram];
		[root.children addObject:item];
	}
	_root = root;
	NSString *selected = [self selectedId];
	_selecting = YES;
	[_outlineView reloadData];
	/* The root by name: gnustep-gui expands nothing from nil. */
	if (_root != nil) {
		[_outlineView expandItem:_root expandChildren:YES];
	}
	_selecting = NO;
	[self select:selected];
}

- (NSString *)selectedId
{
	NSInteger row = [_outlineView selectedRow];
	return row >= 0 ? [(WKDOutlineItem *)[_outlineView itemAtRow:row] elementId] : nil;
}

- (void)select:(NSString *)elementId
{
	_selecting = YES;
	NSInteger found = -1;
	for (NSInteger row = 0; row < [_outlineView numberOfRows] && elementId != nil; row++) {
		if ([[(WKDOutlineItem *)[_outlineView itemAtRow:row] elementId] isEqualToString:elementId]) {
			found = row;
			break;
		}
	}
	if (found >= 0) {
		[_outlineView selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)found] byExtendingSelection:NO];
		[_outlineView scrollRowToVisible:found];
	} else {
		[_outlineView deselectAll:nil];
	}
	_selecting = NO;
}

#pragma mark Data source and delegate

- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item
{
	if (item == nil) {
		return _root != nil ? 1 : 0;
	}
	return (NSInteger)[[(WKDOutlineItem *)item children] count];
}

- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item
{
	return item == nil ? _root : [[(WKDOutlineItem *)item children] objectAtIndex:(NSUInteger)index];
}

- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item
{
	return [[(WKDOutlineItem *)item children] count] > 0;
}

- (id)outlineView:(NSOutlineView *)outlineView objectValueForTableColumn:(NSTableColumn *)column byItem:(id)item
{
	return [(WKDOutlineItem *)item title];
}

- (BOOL)outlineView:(NSOutlineView *)outlineView shouldEditTableColumn:(NSTableColumn *)column item:(id)item
{
	return NO;
}

- (void)outlineViewSelectionDidChange:(NSNotification *)notification
{
	NSString *selected = [self selectedId];
	if (!_selecting && selected != nil) {
		[self.delegate outline:self didSelect:selected];
	}
}

@end
