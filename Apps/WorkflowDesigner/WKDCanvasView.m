#import "WKDCanvasView.h"
#import "WKDModel.h"
#import "WKDEditor.h"
#import "WKDRenderer.h"
#import "WKDXML.h"
#import <objc/runtime.h>

typedef NS_ENUM(NSInteger, WKDGesture) {
	WKDGestureNone,
	WKDGestureMove,
	WKDGestureConnect,
	WKDGestureResize,
	WKDGestureBand,
	/* A selected flow's end dragged to another node. */
	WKDGestureReconnect,
	/* A selected flow's bend dragged. */
	WKDGestureBend,
	/* A name dragged on its own. */
	WKDGestureLabel,
};

/* Room around the diagram to draw into. */
static const double WKDRoom = 300;
/* A flow's handles: their size, and how near a click must be. */
static const double WKDHandle = 7;

@implementation WKDCanvasView
{
	/* The ids selected (selection). */
	NSSet<NSString *> *_picked;
	WKDGesture _gesture;
	NSPoint _down;
	NSPoint _at;
	NSString *_from;
	/* A reconnection's end, a bend's index. */
	BOOL _atSource;
	NSUInteger _bend;
	/* The selection's order, and the shape a move was started on. */
	NSMutableArray<NSString *> *_order;
	NSString *_grabbed;
	/* The centre lines a move snapped to; NAN when none. */
	double _guideX;
	double _guideY;
	/* The field a name is typed in, and whose name it is. */
	NSTextField *_nameField;
	NSString *_renaming;
	BOOL _cancelRenaming;
}

- (void)setUpCanvas
{
	_picked = [NSSet set];
	_guideX = _guideY = NAN;
	self.dataSource = self;
	self.delegate = self;
	self.margin = WKDRoom;
}

- (instancetype)initWithFrame:(NSRect)frame
{
	if ((self = [super initWithFrame:frame])) {
		[self setUpCanvas];
	}
	return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
	if ((self = [super initWithCoder:coder])) {
		[self setUpCanvas];
	}
	return self;
}

#pragma mark Size

/* The diagram's extent with room around it; DiagramKit's canvas adds its
 * margin and fills the scroll view. */
- (NSRect)diagramBoundsForCanvas:(DKCanvasView *)canvas
{
	NSRect content = self.model.contentBounds;
	return NSIsEmptyRect(content) ? NSZeroRect : NSInsetRect(content, -WKDRoom / 3, -WKDRoom / 3);
}

- (void)setModel:(WKDModel *)diagram
{
	_model = diagram;
	/* What was selected and is gone is no longer selected. */
	NSMutableSet *kept = [NSMutableSet set];
	for (NSString *elementId in _picked) {
		if ([diagram nodeWithId:elementId] != nil || [diagram flowWithId:elementId] != nil) {
			[kept addObject:elementId];
		}
	}
	_picked = kept;
	[self keepOrder];
	if (_renaming != nil && [diagram nodeWithId:_renaming] == nil && [diagram flowWithId:_renaming] == nil) {
		[self endRenaming:NO];
	}
	[self reloadData];
}

/* The selection, in this view's order (orderedSelection): its own, not the
 * DiagramKit canvas's, whose gestures it does not use. */
- (NSSet<NSString *> *)selection
{
	return _picked;
}

- (void)setSelection:(NSSet<NSString *> *)selection
{
	_picked = [selection copy] ?: [NSSet set];
	[self keepOrder];
	[self setNeedsDisplay:YES];
	[self.canvasDelegate canvasSelectionDidChange:self];
}

#pragma mark A replay

- (void)setReplayTokens:(NSCountedSet<NSString *> *)tokens
{
	_replayTokens = [tokens copy];
	[self setNeedsDisplay:YES];
}

- (void)setReplayRan:(NSSet<NSString *> *)ran
{
	_replayRan = [ran copy];
	[self setNeedsDisplay:YES];
}

- (void)setReplayStep:(NSString *)step
{
	_replayStep = [step copy];
	[self setNeedsDisplay:YES];
}

static NSColor *
WKDReplayColor(void)
{
	return [NSColor colorWithCalibratedRed:0.13 green:0.60 blue:0.30 alpha:1];
}

/* The point half way along a line. */
static NSPoint
WKDMidwayAlong(NSArray<NSValue *> *points)
{
	double length = 0;
	for (NSUInteger i = 1; i < [points count]; i++) {
		NSPoint a = [[points objectAtIndex:i - 1] pointValue], b = [[points objectAtIndex:i] pointValue];
		length += hypot(b.x - a.x, b.y - a.y);
	}
	double left = length / 2;
	for (NSUInteger i = 1; i < [points count]; i++) {
		NSPoint a = [[points objectAtIndex:i - 1] pointValue], b = [[points objectAtIndex:i] pointValue];
		double part = hypot(b.x - a.x, b.y - a.y);
		if (part >= left && part > 0) {
			return NSMakePoint(a.x + (b.x - a.x) * left / part, a.y + (b.y - a.y) * left / part);
		}
		left -= part;
	}
	return [points count] > 0 ? [[points firstObject] pointValue] : NSZeroPoint;
}

/* Where an id's token is drawn: half way along its flow, or at the top
 * left of its node; NO when it is not on the diagram. */
- (BOOL)replayPointOf:(NSString *)elementId at:(NSPoint *)point
{
	WKDFlow *flow = [self.model flowWithId:elementId];
	if (flow != nil) {
		NSArray *points = [self pointsOf:flow];
		if ([points count] == 0) {
			return NO;
		}
		*point = WKDMidwayAlong(points);
		return YES;
	}
	WKDNode *node = [self.model nodeWithId:elementId];
	if (node.hasBounds) {
		*point = NSMakePoint(NSMinX(node.bounds) + 8, NSMinY(node.bounds) + 8);
		return YES;
	}
	return NO;
}

- (NSArray<NSValue *> *)replayTokenPoints
{
	NSMutableArray *points = [NSMutableArray array];
	for (NSString *elementId in [[self.replayTokens allObjects] sortedArrayUsingSelector:@selector(compare:)]) {
		NSPoint point;
		if ([self replayPointOf:elementId at:&point]) {
			[points addObject:[NSValue valueWithPoint:point]];
		}
	}
	return points;
}

- (void)drawReplay
{
	NSColor *colour = WKDReplayColor();
	for (NSString *elementId in self.replayRan) {
		WKDNode *node = [self.model nodeWithId:elementId];
		if (!node.hasBounds) {
			continue;
		}
		BOOL last = [elementId isEqualToString:self.replayStep];
		NSBezierPath *outline = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(node.bounds, -4, -4)
		                                                        xRadius:6 yRadius:6];
		[[colour colorWithAlphaComponent:last ? 1 : 0.45] setStroke];
		[outline setLineWidth:last ? 3 : 1.5];
		[outline stroke];
	}
	NSDictionary *attributes = @{ NSFontAttributeName: [NSFont boldSystemFontOfSize:9],
		NSForegroundColorAttributeName: [NSColor whiteColor] };
	for (NSString *elementId in self.replayTokens) {
		NSPoint point;
		if (![self replayPointOf:elementId at:&point]) {
			continue;
		}
		NSUInteger count = [self.replayTokens countForObject:elementId];
		NSRect dot = NSMakeRect(point.x - 7, point.y - 7, 14, 14);
		[colour setFill];
		[[NSBezierPath bezierPathWithOvalInRect:dot] fill];
		[[NSColor whiteColor] setStroke];
		NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:dot];
		[ring setLineWidth:1.5];
		[ring stroke];
		if (count > 1) {
			NSString *text = [NSString stringWithFormat:@"%lu", (unsigned long)count];
			NSSize size = [text sizeWithAttributes:attributes];
			[text drawAtPoint:NSMakePoint(point.x - size.width / 2, point.y - size.height / 2)
			   withAttributes:attributes];
		}
	}
}

/* What stays selected keeps its place; what is new comes after it, in the
 * diagram's order. */
- (void)keepOrder
{
	NSMutableArray *order = [NSMutableArray array];
	for (NSString *elementId in _order) {
		if ([_picked containsObject:elementId]) {
			[order addObject:elementId];
		}
	}
	NSMutableArray *added = [NSMutableArray array];
	for (WKDNode *shape in self.model.nodes) {
		if ([_picked containsObject:shape.elementId] && ![order containsObject:shape.elementId]) {
			[added addObject:shape.elementId];
		}
	}
	for (NSString *elementId in _picked) {
		if (![order containsObject:elementId] && ![added containsObject:elementId]) {
			[added addObject:elementId];
		}
	}
	[order addObjectsFromArray:added];
	_order = order;
}

- (NSArray<NSString *> *)orderedSelection
{
	return [_order copy] ?: @[];
}

- (void)scrollToContent
{
	NSRect content = self.model.contentBounds;
	if (!NSIsEmptyRect(content)) {
		[self scrollPoint:NSMakePoint(NSMinX(content) - 40, NSMinY(content) - 40)];
	}
}

- (void)zoomToFit
{
	NSRect content = self.model.contentBounds;
	NSSize visible = [[self enclosingScrollView] contentSize];
	if (NSIsEmptyRect(content) || visible.width <= 0 || visible.height <= 0) {
		return;
	}
	content = NSInsetRect(content, -40, -40);
	self.zoom = MIN(2, MIN(visible.width / NSWidth(content), visible.height / NSHeight(content)));
	[self scrollPoint:content.origin];
}

- (IBAction)selectAll:(id)sender
{
	self.selection = [self.model.nodeIds mutableCopy] ?: [NSMutableSet set];
}

#pragma mark Labels

/* Where an event's, a gateway's or a flow's name is drawn: where the
 * diagram puts it, else under the node or over the flow's middle; empty
 * for one without a name, or that holds it inside. */
- (NSRect)labelOfShape:(WKDNode *)shape
{
	if ([shape.name length] == 0) {
		return NSZeroRect;
	}
	NSRect drawn = WKDNodeLabelRect(shape.type, shape.bounds);
	return NSIsEmptyRect(drawn) || NSIsEmptyRect(shape.labelBounds) ? drawn : shape.labelBounds;
}

- (NSRect)labelOfConnection:(WKDFlow *)connection
{
	if ([connection.name length] == 0) {
		return NSZeroRect;
	}
	return NSIsEmptyRect(connection.labelBounds) ? WKDFlowLabelRect(connection.waypoints) : connection.labelBounds;
}

/* The owner of the name at the point. */
- (NSString *)labelAt:(NSPoint)point
{
	for (WKDFlow *connection in self.model.flows) {
		if (NSPointInRect(point, [self labelOfConnection:connection])) {
			return connection.elementId;
		}
	}
	for (WKDNode *shape in [self.model.nodes reverseObjectEnumerator]) {
		if (shape.hasBounds && NSPointInRect(point, [self labelOfShape:shape])) {
			return shape.elementId;
		}
	}
	return nil;
}

#pragma mark Hit testing

/* The topmost shape at the point: what is drawn last. */
- (WKDNode *)shapeAt:(NSPoint)point
{
	for (WKDNode *shape in [self.model.nodes reverseObjectEnumerator]) {
		if (!shape.hasBounds) {
			continue;
		}
		if (shape.isContainer) {
			/* A subprocess by its border and title, not its inside. */
			NSRect inner = NSInsetRect(shape.bounds, 8, 8);
			inner.origin.y += 16;
			inner.size.height -= 16;
			if (NSPointInRect(point, shape.bounds) && !NSPointInRect(point, inner)) {
				return shape;
			}
			continue;
		}
		if (NSPointInRect(point, NSInsetRect(shape.bounds, -2, -2))) {
			return shape;
		}
	}
	return nil;
}

/* The pool or lane whose band -- where its name is -- holds the point:
 * the innermost lane's, then the pool's. */
- (WKDLane *)bandAt:(NSPoint)point
{
	for (WKDLane *lane in [self.model.lanes reverseObjectEnumerator]) {
		if (lane.hasBounds && NSPointInRect(point, WKDLaneBandRect(lane.bounds, lane.horizontal))) {
			return lane;
		}
	}
	for (WKDLane *pool in self.model.pools) {
		if (pool.hasBounds && NSPointInRect(point, WKDLaneNameRect(pool.bounds, pool.horizontal, pool.isBlackBox))) {
			return pool;
		}
	}
	return nil;
}

/* The selected pool the gesture moves that holds the process; nil when
 * none does. */
- (WKDLane *)pickedPoolOf:(NSXMLElement *)process
{
	for (WKDLane *pool in self.model.pools) {
		if ([_picked containsObject:pool.elementId] && (pool.process == process || process == nil)) {
			return pool;
		}
	}
	return nil;
}

/* How far a message flow's end goes with the gesture: its node, or its
 * pool. */
- (NSSize)offsetOfEnd:(WKDNode *)node pool:(WKDLane *)pool
{
	if (node != nil) {
		return [self offsetOf:node];
	}
	if (_gesture == WKDGestureMove && pool != nil && [_picked containsObject:pool.elementId]) {
		return [self moveOffset];
	}
	return NSZeroSize;
}

- (NSRect)movedEnd:(WKDNode *)node pool:(WKDLane *)pool
{
	return node != nil ? [self movedBounds:node] : [self movedBand:pool];
}

/* What a flow being drawn from the node would join at the point: the
 * node there, else another process's pool there, for a message flow. */
- (WKDModelElement *)endAt:(NSPoint)point from:(WKDNode *)from flow:(WKDFlow *)flow
{
	WKDNode *shape = [self shapeAt:point];
	if (shape != nil) {
		return shape;
	}
	if (flow != nil && !flow.isMessageFlow) {
		return nil;
	}
	for (WKDLane *pool in self.model.pools) {
		if (pool.hasBounds && NSPointInRect(point, pool.bounds) && (from == nil || pool.process != from.process)) {
			return pool;
		}
	}
	return nil;
}

/* The one pool or lane selected, if one is. */
- (WKDLane *)selectedBand
{
	return [_picked count] == 1 ? [self.model laneWithId:[_picked anyObject]] : nil;
}

- (WKDFlow *)connectionAt:(NSPoint)point
{
	for (WKDFlow *connection in self.model.flows) {
		if (WKDDistanceToPolyline(point, connection.waypoints) < 5 / self.zoom) {
			return connection;
		}
	}
	return nil;
}

/* The data association drawn at the point, if it has an id to select by. */
- (WKDDataAssociation *)dataAssociationAt:(NSPoint)point
{
	for (WKDDataAssociation *association in self.model.dataAssociations) {
		if (association.elementId != nil && association.source.hasBounds && association.target.hasBounds
		    && WKDDistanceToPolyline(point, [association routeFrom:[self movedBounds:association.source]
		                                                        to:[self movedBounds:association.target]])
		           < 5 / self.zoom) {
			return association;
		}
	}
	return nil;
}

/* The one shape selected, if one is. */
- (WKDNode *)selectedShape
{
	return [_picked count] == 1 ? [self.model nodeWithId:[_picked anyObject]] : nil;
}

/* The one flow selected, if one is. */
- (WKDFlow *)selectedConnection
{
	return [_picked count] == 1 ? [self.model flowWithId:[_picked anyObject]] : nil;
}

/* The handle a connection is dragged from, beside the selected shape. */
static NSRect
WKDConnectHandle(NSRect bounds)
{
	return NSMakeRect(NSMaxX(bounds) + 6, NSMinY(bounds) - 14, 12, 12);
}

static NSRect
WKDResizeHandle(NSRect bounds)
{
	return NSMakeRect(NSMaxX(bounds) - 8, NSMaxY(bounds) - 8, 10, 10);
}

static NSRect
WKDPointHandle(NSPoint point, double zoom)
{
	double size = WKDHandle / zoom;
	return NSMakeRect(point.x - size / 2, point.y - size / 2, size, size);
}

#pragma mark Drawing

/* How far the selection has been dragged: the pointer's way, with the
 * grabbed shape's centre snapped to another's within a few pixels. */
- (NSSize)moveOffset
{
	NSSize offset = NSMakeSize(_at.x - _down.x, _at.y - _down.y);
	_guideX = _guideY = NAN;
	WKDNode *grabbed = [self.model nodeWithId:_grabbed];
	if (grabbed == nil || !grabbed.hasBounds) {
		return offset;
	}
	double snap = 6 / self.zoom, bestX = snap, bestY = snap;
	NSPoint centre = NSMakePoint(NSMidX(grabbed.bounds) + offset.width, NSMidY(grabbed.bounds) + offset.height);
	NSSize snapped = offset;
	for (WKDNode *other in self.model.nodes) {
		if (!other.hasBounds || [self isMoving:other] || other.isContainer) {
			continue;
		}
		double dx = NSMidX(other.bounds) - centre.x, dy = NSMidY(other.bounds) - centre.y;
		if (fabs(dx) < bestX) {
			bestX = fabs(dx);
			snapped.width = offset.width + dx;
			_guideX = NSMidX(other.bounds);
		}
		if (fabs(dy) < bestY) {
			bestY = fabs(dy);
			snapped.height = offset.height + dy;
			_guideY = NSMidY(other.bounds);
		}
	}
	return snapped;
}

/* How far a shape has gone in the gesture under way. */
- (NSSize)offsetOf:(WKDNode *)shape
{
	if (_gesture == WKDGestureMove && [self isMoving:shape]) {
		return [self moveOffset];
	}
	return NSZeroSize;
}

- (NSRect)movedBounds:(WKDNode *)shape
{
	NSSize offset = [self offsetOf:shape];
	NSRect bounds = NSOffsetRect(shape.bounds, offset.width, offset.height);
	if (_gesture == WKDGestureResize && [shape.elementId isEqualToString:_from]) {
		bounds.size.width = MAX(60, NSWidth(bounds) + _at.x - _down.x);
		bounds.size.height = MAX(60, NSHeight(bounds) + _at.y - _down.y);
	}
	return bounds;
}

/* A shape moving with the selection: selected, in a selected subprocess,
 * or on a selected activity. */
- (BOOL)isMoving:(WKDNode *)shape
{
	if (shape.process != nil && [self pickedPoolOf:shape.process] != nil) {
		return YES;
	}
	for (WKDNode *s = shape; s != nil; s = s.host ?: s.parent) {
		if ([_picked containsObject:s.elementId]) {
			return YES;
		}
	}
	return NO;
}

/* A pool's or lane's bounds as the gesture under way leaves them: moved
 * with its pool, or resized at its bottom right -- the pool's lanes
 * across with it, the lanes below a lane moved down. */
- (NSRect)movedBand:(WKDLane *)lane
{
	NSRect bounds = lane.bounds;
	if (_gesture == WKDGestureMove
	    && ((lane.isPool && [_picked containsObject:lane.elementId])
	        || (!lane.isPool && [self pickedPoolOf:lane.process] != nil))) {
		NSSize offset = [self moveOffset];
		return NSOffsetRect(bounds, offset.width, offset.height);
	}
	WKDLane *resized = _gesture == WKDGestureResize ? [self.model laneWithId:_from] : nil;
	if (resized == nil) {
		return bounds;
	}
	WKDLane *pool = resized.isPool ? resized : [self.model poolOfProcess:resized.process];
	BOOL same = lane == pool || (!lane.isPool && lane.process == pool.process);
	double dy = MAX(60, NSHeight(resized.bounds) + _at.y - _down.y) - NSHeight(resized.bounds);
	double end = NSMaxX(resized.bounds) + _at.x - _down.x;
	double line = NSMaxY(resized.bounds);
	if (NSMinY(bounds) >= line - 0.5) {
		bounds.origin.y += dy;
	} else if (same && NSMaxY(bounds) >= line - 0.5) {
		bounds.size.height += dy;
	}
	if (same) {
		bounds.size.width = MAX(100, end - NSMinX(bounds));
	}
	return bounds;
}

- (WKDLook *)lookOf:(WKDNode *)shape
{
	WKDLook *look = [WKDLook lookOfType:shape.type eventDefinition:shape.eventMarker];
	look.interrupting = shape.interrupting;
	look.eventSubProcess = shape.eventSubProcess;
	look.loop = shape.loop;
	look.name = shape.name;
	look.dataState = shape.dataState;
	return look;
}

/* Where a bend being dragged goes: the pointer, lined up with the points
 * either side of it when it is within a few pixels of their x or y, so
 * that a segment straight across or up and down is easy to come back to. */
- (NSPoint)bendAt:(NSPoint)point of:(WKDFlow *)connection index:(NSUInteger)index
{
	double snap = 8 / self.zoom;
	NSArray *points = connection.waypoints;
	for (NSInteger neighbour = (NSInteger)index - 1; neighbour <= (NSInteger)index + 1; neighbour += 2) {
		if (neighbour < 0 || neighbour >= (NSInteger)[points count]) {
			continue;
		}
		NSPoint other = [[points objectAtIndex:(NSUInteger)neighbour] pointValue];
		if (fabs(point.x - other.x) < snap) {
			point.x = other.x;
		}
		if (fabs(point.y - other.y) < snap) {
			point.y = other.y;
		}
	}
	return NSMakePoint(round(point.x), round(point.y));
}

/* The flow's route as the gesture under way leaves it: its ends' shapes
 * moved or resized, a bend dragged. */
- (NSArray<NSValue *> *)pointsOf:(WKDFlow *)connection
{
	NSArray *points = connection.waypoints;
	if ([points count] < 2 && connection.isMessageFlow && connection.endsHaveBounds) {
		/* A message flow the diagram gives no route: across the gap. */
		points = [connection routeBetween:connection.sourceBounds and:connection.targetBounds];
	}
	if (_gesture == WKDGestureBend && [connection.elementId isEqualToString:_from] && _bend < [points count]) {
		NSMutableArray *moved = [points mutableCopy];
		[moved replaceObjectAtIndex:_bend withObject:[NSValue valueWithPoint:[self bendAt:_at of:connection index:_bend]]];
		return moved;
	}
	NSSize from = [self offsetOfEnd:connection.source pool:connection.sourcePool];
	NSSize to = [self offsetOfEnd:connection.target pool:connection.targetPool];
	BOOL resized = _gesture == WKDGestureResize
		&& ([connection.sourceId isEqualToString:_from] || [connection.targetId isEqualToString:_from]);
	if (NSEqualSizes(from, to) && !resized) {
		if (from.width == 0 && from.height == 0) {
			return points;
		}
		NSMutableArray *shifted = [NSMutableArray array];
		for (NSValue *value in points) {
			NSPoint point = [value pointValue];
			[shifted addObject:[NSValue valueWithPoint:NSMakePoint(point.x + from.width, point.y + from.height)]];
		}
		return shifted;
	}
	NSRect source = [self movedEnd:connection.source pool:connection.sourcePool];
	NSRect target = [self movedEnd:connection.target pool:connection.targetPool];
	NSArray *kept = resized || connection.isMessageFlow ? nil
		: [WKDEditor keptRoute:points source:source target:target sourceMoved:from targetMoved:to];
	return kept ?: [connection routeBetween:source and:target];
}

#pragma mark The canvas's data source

- (id)canvas:(DKCanvasView *)canvas itemAtPoint:(NSPoint)point
{
	return [self labelAt:point] ?: [self shapeAt:point].elementId ?: [self connectionAt:point].elementId
		?: [self dataAssociationAt:point].elementId ?: [self bandAt:point].elementId;
}

- (NSArray *)canvas:(DKCanvasView *)canvas itemsInRect:(NSRect)rect
{
	NSMutableArray *items = [NSMutableArray array];
	for (WKDNode *shape in self.model.nodes) {
		if (shape.hasBounds && NSContainsRect(rect, shape.bounds)) {
			[items addObject:shape.elementId];
		}
	}
	return items;
}

- (NSRect)canvas:(DKCanvasView *)canvas frameOfItem:(id)item
{
	WKDNode *shape = [self.model nodeWithId:item];
	if (shape != nil) {
		return shape.bounds;
	}
	WKDLane *band = [self.model laneWithId:item];
	if (band != nil) {
		return band.bounds;
	}
	WKDFlow *flow = [self.model flowWithId:item];
	NSRect frame = NSZeroRect;
	for (NSValue *point in flow.waypoints) {
		NSRect at = NSMakeRect([point pointValue].x, [point pointValue].y, 1, 1);
		frame = NSIsEmptyRect(frame) ? at : NSUnionRect(frame, at);
	}
	return frame;
}

/* Its own gestures move things (the canvas's mouse hooks, below), not
 * DiagramKit's. */
- (BOOL)canvas:(DKCanvasView *)canvas canMoveItem:(id)item
{
	return NO;
}

/* Drawn with the renderer (WKDRenderer) into the canvas's graphics context:
 * the view, a print, an export. What is selected and the gesture under way
 * are the view's, not a print's. */
- (void)canvas:(DKCanvasView *)canvas
    drawInRect:(NSRect)dirty
       surface:(id<DKSurface>)surface
         state:(DKDrawingState *)state
{
	WKDBeginDrawing(state.dark);
	[self drawDiagramInRect:dirty surface:surface interactive:!state.forPrinting];
	WKDEndDrawing();
}

- (void)drawDiagramInRect:(NSRect)dirty surface:(id<DKSurface>)surface interactive:(BOOL)interactive
{
	NSSize labelMoved = _gesture == WKDGestureLabel ? NSMakeSize(_at.x - _down.x, _at.y - _down.y) : NSZeroSize;
	/* Pools and lanes, under what they hold. */
	NSMutableArray<WKDLane *> *bands = [NSMutableArray arrayWithArray:self.model.pools];
	[bands addObjectsFromArray:self.model.lanes];
	for (WKDLane *band in bands) {
		if (band.hasBounds && ![band.elementId isEqualToString:_renaming]) {
			WKDDrawLane(surface, [self movedBand:band], band.name, band.horizontal, band.isBlackBox);
		} else if (band.hasBounds) {
			WKDDrawLane(surface, [self movedBand:band], nil, band.horizontal, band.isBlackBox);
		}
	}
	for (WKDNode *shape in self.model.nodes) {
		if (!shape.hasBounds) {
			continue;
		}
		NSRect bounds = [self movedBounds:shape];
		NSRect label = [self labelOfShape:shape];
		if (!NSIsEmptyRect(label)) {
			NSSize offset = [shape.elementId isEqualToString:_from] && _gesture == WKDGestureLabel
				? labelMoved : [self offsetOf:shape];
			label = NSOffsetRect(label, offset.width, offset.height);
		}
		if (!NSIntersectsRect(NSUnionRect(NSInsetRect(bounds, -60, -40), label), dirty)) {
			continue;
		}
		if ([shape.elementId isEqualToString:_renaming]) {
			WKDLook *look = [self lookOf:shape];
			look.name = nil;
			WKDDrawNode(surface, look, bounds, YES);
		} else if (!NSIsEmptyRect(label)) {
			WKDDrawNode(surface, [self lookOf:shape], bounds, NO);
			WKDDrawLabel(surface, WKDNameAndState(shape.name, shape.dataState), label);
		} else {
			WKDDrawNode(surface, [self lookOf:shape], bounds, YES);
		}
	}
	for (WKDDataAssociation *association in self.model.dataAssociations) {
		if (association.source.hasBounds && association.target.hasBounds) {
			WKDDrawAssociation(surface, [association routeFrom:[self movedBounds:association.source]
			                                                to:[self movedBounds:association.target]],
			                   interactive && association.elementId != nil && [_picked containsObject:association.elementId]
			                       ? WKDSelectionInk() : WKDInk(), YES);
		}
	}
	for (WKDFlow *connection in self.model.flows) {
		NSArray *points = [self pointsOf:connection];
		DKColor colour = interactive && [_picked containsObject:connection.elementId] ? WKDSelectionInk() : WKDInk();
		if (connection.isAssociation) {
			WKDDrawAssociation(surface, points, colour, connection.isDirected);
		} else if (connection.isMessageFlow) {
			WKDDrawMessageFlow(surface, points, colour, nil);
		} else {
			WKDDrawFlow(surface, points, colour, connection.isDefault,
			            connection.hasCondition && connection.source.kind == WKDShapeActivity, nil);
		}
		NSRect label = [self labelOfConnection:connection];
		if (!NSIsEmptyRect(label) && ![connection.elementId isEqualToString:_renaming]) {
			if (NSIsEmptyRect(connection.labelBounds)) {
				label = WKDFlowLabelRect(points);
			} else if (_gesture == WKDGestureLabel && [connection.elementId isEqualToString:_from]) {
				label = NSOffsetRect(label, labelMoved.width, labelMoved.height);
			}
			WKDDrawLabel(surface, connection.name, label);
		}
	}
	if (!interactive) {
		return;
	}
	[self drawReplay];
	for (NSString *elementId in _picked) {
		WKDNode *shape = [self.model nodeWithId:elementId];
		WKDLane *band = [self.model laneWithId:elementId];
		if (shape.hasBounds) {
			WKDDrawSelection(surface, [self movedBounds:shape]);
		} else if (band.hasBounds) {
			WKDDrawSelection(surface, [self movedBand:band]);
		}
	}
	/* With several selected, the anchor the others line up with. */
	WKDNode *anchor = [_order count] > 1 ? [self.model nodeWithId:[_order firstObject]] : nil;
	if (anchor.hasBounds) {
		NSRect bounds = [self movedBounds:anchor];
		[WKDSelectionColor() setFill];
		NSRectFill(NSMakeRect(NSMinX(bounds) - 8, NSMinY(bounds) - 8, 6 / self.zoom + 2, 6 / self.zoom + 2));
	}
	if (_gesture == WKDGestureMove) {
		[self moveOffset];
		[self drawGuides];
	}
	[self drawHandles];
	if (_gesture == WKDGestureConnect || _gesture == WKDGestureReconnect) {
		[self drawRubberBand];
	}
	if (_gesture == WKDGestureBand) {
		NSRect band = [self band];
		[[WKDSelectionColor() colorWithAlphaComponent:0.12] setFill];
		NSRectFillUsingOperation(band, NSCompositingOperationSourceOver);
		[WKDSelectionColor() setStroke];
		[NSBezierPath strokeRect:band];
	}
}

/* A selected node's connect and resize handles; a selected flow's ends
 * and bends. */
- (void)drawHandles
{
	if (_gesture != WKDGestureNone) {
		return;
	}
	WKDNode *selected = [self selectedShape];
	if (selected.hasBounds && selected.kind != WKDShapeArtifact) {
		[WKDSelectionColor() setFill];
		NSRect handle = WKDConnectHandle(selected.bounds);
		[[NSBezierPath bezierPathWithOvalInRect:handle] fill];
		NSBezierPath *arrow = [NSBezierPath bezierPath];
		[arrow moveToPoint:NSMakePoint(NSMinX(handle) + 3, NSMidY(handle))];
		[arrow lineToPoint:NSMakePoint(NSMaxX(handle) - 3, NSMidY(handle))];
		[[NSColor whiteColor] setStroke];
		[arrow setLineWidth:1.5];
		[arrow stroke];
		if (selected.isContainer) {
			[WKDSelectionColor() setFill];
			NSRectFill(WKDResizeHandle(selected.bounds));
		}
	}
	WKDLane *band = [self selectedBand];
	if (band.hasBounds) {
		[WKDSelectionColor() setFill];
		NSRectFill(WKDResizeHandle(band.bounds));
	}
	WKDFlow *flow = [self selectedConnection];
	if (flow != nil && !flow.isAssociation) {
		NSArray *points = flow.waypoints;
		for (NSUInteger i = 0; i < [points count]; i++) {
			NSRect handle = WKDPointHandle([[points objectAtIndex:i] pointValue], self.zoom);
			BOOL end = i == 0 || i + 1 == [points count];
			NSBezierPath *path = end ? [NSBezierPath bezierPathWithRect:handle]
			                         : [NSBezierPath bezierPathWithOvalInRect:handle];
			[(end ? WKDSelectionColor() : WKDPaperColor()) setFill];
			[path fill];
			[WKDSelectionColor() setStroke];
			[path setLineWidth:1 / self.zoom];
			[path stroke];
		}
	}
}

/* A new flow or a moved end, dashed from where it stays to the pointer,
 * and the node it would join. */
- (void)drawRubberBand
{
	NSPoint fixed;
	WKDNode *excluded = nil;
	if (_gesture == WKDGestureConnect) {
		excluded = [self.model nodeWithId:_from];
		fixed = NSMakePoint(NSMidX(excluded.bounds), NSMidY(excluded.bounds));
	} else {
		WKDFlow *flow = [self.model flowWithId:_from];
		fixed = [(_atSource ? [flow.waypoints lastObject] : [flow.waypoints firstObject]) pointValue];
	}
	NSBezierPath *line = [NSBezierPath bezierPath];
	[line moveToPoint:fixed];
	[line lineToPoint:_at];
	CGFloat pattern[2] = { 5, 3 };
	[line setLineDash:pattern count:2 phase:0];
	[WKDSelectionColor() setStroke];
	[line setLineWidth:1.5];
	[line stroke];
	WKDFlow *flow = _gesture == WKDGestureConnect ? nil : [self.model flowWithId:_from];
	WKDNode *fixedNode = flow == nil ? excluded : _atSource ? flow.target : flow.source;
	WKDModelElement *target = [self endAt:_at from:fixedNode flow:flow];
	if ([target isKindOfClass:[WKDNode class]] && target != excluded) {
		WKDDrawSelection([DKAppKitSurface surface], ((WKDNode *)target).bounds);
	} else if ([target isKindOfClass:[WKDLane class]]) {
		WKDDrawSelection([DKAppKitSurface surface], ((WKDLane *)target).bounds);
	}
}

/* The centre lines a move has snapped to, dashed across the view. */
- (void)drawGuides
{
	NSRect visible = [self visibleRect];
	NSBezierPath *guides = [NSBezierPath bezierPath];
	if (!isnan(_guideX)) {
		[guides moveToPoint:NSMakePoint(_guideX, NSMinY(visible))];
		[guides lineToPoint:NSMakePoint(_guideX, NSMaxY(visible))];
	}
	if (!isnan(_guideY)) {
		[guides moveToPoint:NSMakePoint(NSMinX(visible), _guideY)];
		[guides lineToPoint:NSMakePoint(NSMaxX(visible), _guideY)];
	}
	CGFloat pattern[2] = { 4, 4 };
	[guides setLineDash:pattern count:2 phase:0];
	[guides setLineWidth:1 / self.zoom];
	[[WKDSelectionColor() colorWithAlphaComponent:0.7] setStroke];
	[guides stroke];
}

- (NSRect)band
{
	return NSMakeRect(MIN(_down.x, _at.x), MIN(_down.y, _at.y), fabs(_at.x - _down.x), fabs(_at.y - _down.y));
}

#pragma mark Mouse and keys

- (NSPoint)pointOf:(NSEvent *)event
{
	return [self convertPoint:[event locationInWindow] fromView:nil];
}

/* A selected flow's handle at the point: its source end, its target end,
 * or a bend. NO when there is none there. */
- (BOOL)flowHandleAt:(NSPoint)point flow:(WKDFlow **)outFlow index:(NSUInteger *)outIndex
{
	WKDFlow *flow = [self selectedConnection];
	if (flow == nil || flow.isAssociation) {
		return NO;
	}
	NSArray *points = flow.waypoints;
	for (NSUInteger i = 0; i < [points count]; i++) {
		NSRect handle = NSInsetRect(WKDPointHandle([[points objectAtIndex:i] pointValue], self.zoom), -3 / self.zoom, -3 / self.zoom);
		if (NSPointInRect(point, handle)) {
			*outFlow = flow;
			*outIndex = i;
			return YES;
		}
	}
	return NO;
}

#pragma mark The canvas's delegate: the mouse

/* Every press is this view's gesture, but a pan (Space-drag, the middle
 * button), which the DiagramKit canvas takes before asking. */
- (BOOL)canvas:(DKCanvasView *)canvas mouseDown:(NSEvent *)event atPoint:(NSPoint)point
{
	[self beginGestureWith:event at:point];
	return YES;
}

- (void)beginGestureWith:(NSEvent *)event at:(NSPoint)point
{
	[self endRenaming:YES];
	[[self window] makeFirstResponder:self];
	_down = _at = point;
	_gesture = WKDGestureNone;
	if (self.tool != nil) {
		[self.canvasDelegate canvas:self insert:self.tool at:point];
		if (([event modifierFlags] & NSEventModifierFlagOption) == 0) {
			self.tool = nil;
			[self.canvasDelegate canvasToolWasUsed:self];
		}
		return;
	}
	WKDNode *selected = [self selectedShape];
	if (selected.hasBounds && NSPointInRect(point, NSInsetRect(WKDConnectHandle(selected.bounds), -3, -3))) {
		_gesture = WKDGestureConnect;
		_from = selected.elementId;
		return;
	}
	if (selected.hasBounds && selected.isContainer
	    && NSPointInRect(point, NSInsetRect(WKDResizeHandle(selected.bounds), -3, -3))) {
		_gesture = WKDGestureResize;
		_from = selected.elementId;
		return;
	}
	WKDLane *selectedBand = [self selectedBand];
	if (selectedBand.hasBounds && NSPointInRect(point, NSInsetRect(WKDResizeHandle(selectedBand.bounds), -3, -3))) {
		_gesture = WKDGestureResize;
		_from = selectedBand.elementId;
		return;
	}
	WKDFlow *handleFlow = nil;
	NSUInteger handle = 0;
	if ([self flowHandleAt:point flow:&handleFlow index:&handle]) {
		_from = handleFlow.elementId;
		if (handle == 0 || handle + 1 == [handleFlow.waypoints count]) {
			_gesture = WKDGestureReconnect;
			_atSource = handle == 0;
		} else {
			_gesture = WKDGestureBend;
			_bend = handle;
		}
		return;
	}
	/* Shift or Command: add to the selection, or take out of it. */
	BOOL extend = ([event modifierFlags] & (NSEventModifierFlagShift | NSEventModifierFlagCommand)) != 0;
	NSString *labelled = [self labelAt:point];
	if (labelled != nil && !extend) {
		if ([event clickCount] >= 2) {
			[self beginRenaming:labelled];
			return;
		}
		self.selection = [NSSet setWithObject:labelled];
		_gesture = WKDGestureLabel;
		_from = labelled;
		return;
	}
	WKDNode *shape = [self shapeAt:point];
	if (shape != nil) {
		if ([event clickCount] >= 2 && !extend) {
			self.selection = [NSSet setWithObject:shape.elementId];
			[self beginRenaming:shape.elementId];
			return;
		}
		if (([event modifierFlags] & NSEventModifierFlagOption) != 0) {
			_gesture = WKDGestureConnect;
			_from = shape.elementId;
			return;
		}
		NSMutableSet *selection = [NSMutableSet setWithSet:extend ? _picked : [NSSet set]];
		if (extend && [_picked containsObject:shape.elementId]) {
			[selection removeObject:shape.elementId];
		} else if (!extend && [_picked containsObject:shape.elementId]) {
			selection = [_picked mutableCopy];
		} else {
			[selection addObject:shape.elementId];
		}
		self.selection = selection;
		_gesture = [selection containsObject:shape.elementId] ? WKDGestureMove : WKDGestureNone;
		_grabbed = shape.elementId;
		return;
	}
	WKDFlow *connection = [self connectionAt:point];
	if (connection != nil) {
		self.selection = extend ? [_picked setByAddingObject:connection.elementId] : [NSSet setWithObject:connection.elementId];
		if ([event clickCount] >= 2 && !extend && !connection.isAssociation) {
			[self beginRenaming:connection.elementId];
		}
		return;
	}
	WKDDataAssociation *association = [self dataAssociationAt:point];
	if (association != nil) {
		self.selection = extend ? [_picked setByAddingObject:association.elementId]
		                        : [NSSet setWithObject:association.elementId];
		return;
	}
	/* A pool or a lane by its band: a pool is dragged with what it holds. */
	WKDLane *band = [self bandAt:point];
	if (band != nil) {
		self.selection = extend ? [_picked setByAddingObject:band.elementId] : [NSSet setWithObject:band.elementId];
		if ([event clickCount] >= 2 && !extend) {
			[self beginRenaming:band.elementId];
			return;
		}
		_gesture = band.isPool && !extend ? WKDGestureMove : WKDGestureNone;
		_grabbed = band.elementId;
		return;
	}
	if (!extend) {
		self.selection = [NSSet set];
	}
	_gesture = WKDGestureBand;
}

- (void)canvas:(DKCanvasView *)canvas mouseDragged:(NSEvent *)event atPoint:(NSPoint)point
{
	if (_gesture == WKDGestureNone) {
		return;
	}
	_at = point;
	[self autoscroll:event];
	[self setNeedsDisplay:YES];
}

- (void)canvas:(DKCanvasView *)canvas mouseUp:(NSEvent *)event atPoint:(NSPoint)point
{
	WKDGesture gesture = _gesture;
	_gesture = WKDGestureNone;
	_at = point;
	NSSize offset = NSMakeSize(round(_at.x - _down.x), round(_at.y - _down.y));
	BOOL dragged = fabs(offset.width) >= 2 || fabs(offset.height) >= 2;
	if (gesture == WKDGestureMove) {
		NSSize snapped = [self moveOffset];
		offset = NSMakeSize(round(snapped.width), round(snapped.height));
	}
	switch (gesture) {
	case WKDGestureMove:
		if (dragged) {
			NSMutableArray *shapes = [NSMutableArray array];
			for (NSString *elementId in _picked) {
				if ([self.model nodeWithId:elementId] != nil || [self.model laneWithId:elementId].isPool) {
					[shapes addObject:elementId];
				}
			}
			[self.canvasDelegate canvas:self move:shapes by:offset];
		}
		break;
	case WKDGestureConnect: {
		WKDModelElement *target = [self endAt:_at from:[self.model nodeWithId:_from] flow:nil];
		if (target != nil && ![target.elementId isEqualToString:_from]) {
			[self.canvasDelegate canvas:self connect:_from to:target.elementId];
		}
		break;
	}
	case WKDGestureReconnect: {
		WKDFlow *flow = [self.model flowWithId:_from];
		WKDModelElement *target = [self endAt:_at from:_atSource ? flow.target : flow.source flow:flow];
		if (target != nil && dragged) {
			[self.canvasDelegate canvas:self reconnect:_from atSource:_atSource to:target.elementId];
		}
		break;
	}
	case WKDGestureBend:
		if (dragged) {
			[self.canvasDelegate canvas:self moveBend:_bend of:_from
			                     to:[self bendAt:_at of:[self.model flowWithId:_from] index:_bend]];
		}
		break;
	case WKDGestureLabel:
		if (dragged) {
			[self.canvasDelegate canvas:self moveLabelOf:_from by:offset];
		}
		break;
	case WKDGestureResize: {
		WKDNode *shape = [self.model nodeWithId:_from];
		WKDLane *band = [self.model laneWithId:_from];
		if (shape != nil) {
			[self.canvasDelegate canvas:self resize:_from to:[self movedBounds:shape]];
		} else if (band != nil && dragged) {
			[self.canvasDelegate canvas:self resize:_from to:[self movedBand:band]];
		}
		break;
	}
	case WKDGestureBand: {
		NSRect band = [self band];
		if (NSWidth(band) > 2 || NSHeight(band) > 2) {
			NSMutableSet *selection = [NSMutableSet setWithSet:_picked];
			for (WKDNode *shape in self.model.nodes) {
				if (shape.hasBounds && NSContainsRect(band, shape.bounds)) {
					[selection addObject:shape.elementId];
				}
			}
			self.selection = selection;
		}
		break;
	}
	default:
		break;
	}
	_from = nil;
	_grabbed = nil;
	[self setNeedsDisplay:YES];
}

- (NSMenu *)menuForEvent:(NSEvent *)event
{
	NSPoint point = [self pointOf:event];
	NSString *hit = [self labelAt:point] ?: [self shapeAt:point].elementId ?: [self connectionAt:point].elementId
		?: [self dataAssociationAt:point].elementId ?: [self bandAt:point].elementId;
	if (hit != nil && ![_picked containsObject:hit]) {
		self.selection = [NSSet setWithObject:hit];
	}
	return [_picked count] > 0 ? [self.canvasDelegate canvasMenu:self] : nil;
}

- (void)keyDown:(NSEvent *)event
{
	NSString *characters = [event charactersIgnoringModifiers];
	unichar key = [characters length] > 0 ? [characters characterAtIndex:0] : 0;
	if (key == NSDeleteCharacter || key == NSBackspaceCharacter || key == NSDeleteFunctionKey) {
		[self delete:self];
		return;
	}
	if (key >= NSUpArrowFunctionKey && key <= NSRightArrowFunctionKey && [_picked count] > 0) {
		double step = ([event modifierFlags] & NSEventModifierFlagShift) != 0 ? 10 : 1;
		NSSize by = NSMakeSize(key == NSLeftArrowFunctionKey ? -step : key == NSRightArrowFunctionKey ? step : 0,
		                       key == NSUpArrowFunctionKey ? -step : key == NSDownArrowFunctionKey ? step : 0);
		[self.canvasDelegate canvas:self nudge:[self orderedSelection] by:by];
		return;
	}
	if ((key == NSCarriageReturnCharacter || key == NSEnterCharacter) && [_picked count] == 1) {
		[self beginRenaming:[_picked anyObject]];
		return;
	}
	if (key == 27) {
		self.tool = nil;
		[self.canvasDelegate canvasToolWasUsed:self];
		self.selection = [NSSet set];
		return;
	}
	[super keyDown:event];
}

- (IBAction)delete:(id)sender
{
	if ([_picked count] > 0) {
		[self.canvasDelegate canvas:self delete:[_picked allObjects]];
	}
}

- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
	if (sel_isEqual([item action], @selector(delete:))) {
		return [_picked count] > 0;
	}
	return YES;
}

#pragma mark Renaming

/* Where a name is typed: inside a task or subprocess, over its label
 * for an event, a gateway or a flow. */
- (NSRect)nameFieldRectFor:(NSString *)elementId
{
	WKDNode *shape = [self.model nodeWithId:elementId];
	if (shape != nil) {
		NSRect label = WKDNodeLabelRect(shape.type, shape.bounds);
		if (NSIsEmptyRect(label)) {
			return shape.isContainer || shape.kind == WKDShapeArtifact
				? NSMakeRect(NSMinX(shape.bounds) + 4, NSMinY(shape.bounds) + 2, MAX(NSWidth(shape.bounds) - 8, 80), 22)
				: NSInsetRect(shape.bounds, 4, MAX(4, NSHeight(shape.bounds) / 2 - 22));
		}
		NSRect at = NSIsEmptyRect(shape.labelBounds) ? label : shape.labelBounds;
		return NSMakeRect(NSMidX(at) - 60, NSMinY(at), 120, 40);
	}
	WKDFlow *flow = [self.model flowWithId:elementId];
	if (flow != nil) {
		NSRect at = NSIsEmptyRect(flow.labelBounds) ? WKDFlowLabelRect(flow.waypoints) : flow.labelBounds;
		return NSMakeRect(NSMidX(at) - 60, NSMinY(at), 120, 40);
	}
	WKDLane *band = [self.model laneWithId:elementId];
	if (band.hasBounds) {
		NSRect at = WKDLaneNameRect(band.bounds, band.horizontal, band.isBlackBox);
		return band.isBlackBox ? NSMakeRect(NSMidX(at) - 100, NSMidY(at) - 11, 200, 22)
		                       : NSMakeRect(NSMinX(at) + 2, NSMidY(at) - 11, 200, 22);
	}
	return NSZeroRect;
}

- (void)beginRenaming:(NSString *)elementId
{
	[self endRenaming:YES];
	WKDNode *shape = [self.model nodeWithId:elementId];
	WKDFlow *flow = shape == nil ? [self.model flowWithId:elementId] : nil;
	WKDLane *band = shape == nil && flow == nil ? [self.model laneWithId:elementId] : nil;
	if ((shape == nil && flow == nil && band == nil) || flow.isAssociation) {
		return;
	}
	NSRect frame = [self nameFieldRectFor:elementId];
	if (NSIsEmptyRect(frame)) {
		return;
	}
	_nameField = [[NSTextField alloc] initWithFrame:frame];
	[_nameField setStringValue:(shape != nil ? shape.name : flow != nil ? flow.name : band.name) ?: @""];
	[_nameField setFont:[NSFont systemFontOfSize:11]];
	[_nameField setAlignment:NSTextAlignmentCenter];
	[_nameField setEditable:YES];
	[_nameField setBezeled:YES];
	[[_nameField cell] setWraps:YES];
	[[_nameField cell] setScrollable:NO];
	[_nameField setDelegate:self];
	_renaming = [elementId copy];
	_cancelRenaming = NO;
	[self addSubview:_nameField];
	[[self window] makeFirstResponder:_nameField];
	[self setNeedsDisplay:YES];
}

/* The field gone; with keep, its name given to the element. */
- (void)endRenaming:(BOOL)keep
{
	if (_nameField == nil) {
		return;
	}
	NSTextField *field = _nameField;
	NSString *elementId = _renaming;
	_nameField = nil;
	_renaming = nil;
	NSString *name = [field stringValue];
	[field setDelegate:nil];
	[field removeFromSuperview];
	[[self window] makeFirstResponder:self];
	[self setNeedsDisplay:YES];
	if (keep && !_cancelRenaming) {
		[self.canvasDelegate canvas:self rename:elementId to:name];
	}
}

- (void)controlTextDidEndEditing:(NSNotification *)notification
{
	if ([notification object] == _nameField) {
		[self endRenaming:YES];
	}
}

/* Escape gives the rename up (cancelOperation: on macOS, complete: from
 * GNUstep's key bindings; on macOS complete: is Option-Esc, completion);
 * Return keeps it. By name: the key bindings' selectors are made from names,
 * on GNUstep not always == @selector(). */
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command
{
	if (control != _nameField) {
		return NO;
	}
	BOOL escape = sel_isEqual(command, @selector(cancelOperation:));
#ifdef GNUSTEP
	escape = escape || sel_isEqual(command, @selector(complete:));
#endif
	if (escape) {
		_cancelRenaming = YES;
		[self endRenaming:NO];
		return YES;
	}
	if (sel_isEqual(command, @selector(insertNewline:))) {
		[self endRenaming:YES];
		return YES;
	}
	return NO;
}

@end
