#import "WKDEditorPriv.h"
#import "WKDXML.h"
#import "WKDModelPriv.h"
#import "WKDJournal.h"

/* A new lane's height, the least a lane may have, and the room round what
 * a pool holds. */
static const double WKDLaneHeight = 125;
static const double WKDLaneMinimum = 60;
static const double WKDPoolMargin = 40;

static NSValue *
WKDPointAt(double x, double y)
{
	return [NSValue valueWithPoint:NSMakePoint(x, y)];
}

/* What the lanes' changes share. */
@interface WKDEditor (WKDLanesHelpers)
- (NSArray<WKDNode *> *)laneMembersOf:(WKDProcess *)process;
- (NSUInteger)laneLevelsOf:(WKDProcess *)process;
- (WKDLane *)leafLaneAt:(NSPoint)point of:(WKDProcess *)process;
- (void)setRefs:(NSArray<NSString *> *)ids of:(WKDLane *)lane;
- (NSString *)makePool;
- (WKDLane *)newLaneIn:(WKDProcess *)process parent:(WKDLane *)parent at:(NSUInteger)index bounds:(NSRect)bounds;
- (void)shiftBelow:(double)line by:(double)dy pool:(WKDLane *)changing;
@end

@implementation WKDEditor (WKDLanesHelpers)

/* A process's own nodes at its top level, boundary events with them:
 * what its lanes list. */
- (NSArray<WKDNode *> *)laneMembersOf:(WKDProcess *)process
{
	NSMutableArray *members = [NSMutableArray array];
	for (WKDNode *shape in self.model.nodes) {
		if (shape.parent == nil && shape.kind != WKDShapeArtifact && shape.process == process) {
			[members addObject:shape];
		}
	}
	return members;
}

/* How many bands of lanes a pool's content is to the right of. */
- (NSUInteger)laneLevelsOf:(WKDProcess *)process
{
	NSUInteger levels = 0;
	for (WKDLane *lane in [self.model lanesOfProcess:process]) {
		levels = MAX(levels, lane.depth + 1);
	}
	return levels;
}

/* The process's leaf lane a point is in: the one holding it, else the
 * nearest across. nil when none of its leaf lanes has bounds. */
- (WKDLane *)leafLaneAt:(NSPoint)point of:(WKDProcess *)process
{
	WKDLane *nearest = nil;
	double best = DBL_MAX;
	for (WKDLane *lane in self.model.leafLanes) {
		if (!lane.hasBounds || lane.process != process) {
			continue;
		}
		NSRect r = lane.bounds;
		double dy = point.y < NSMinY(r) ? NSMinY(r) - point.y : point.y > NSMaxY(r) ? point.y - NSMaxY(r) : 0;
		if (dy < best) {
			best = dy;
			nearest = lane;
		}
	}
	return nearest;
}

/* The lane's flowNodeRefs, as the ids given: its nodes the model's, the
 * refs naming no node of the process kept only where given. */
- (void)setRefs:(NSArray<NSString *> *)ids of:(WKDLane *)lane
{
	WKDModel *model = self.model;
	NSMutableArray<WKDNode *> *nodes = [NSMutableArray array];
	NSMutableArray<NSString *> *others = [NSMutableArray array];
	for (NSString *nodeId in ids) {
		WKDNode *node = [model nodeWithId:nodeId];
		if (node != nil) {
			[nodes addObject:node];
		} else {
			[others addObject:nodeId];
		}
	}
	[model setNodes:nodes others:others ofLane:lane];
}

/* The process's participant, and the collaboration it is in, made: the
 * diagram's plane shows the collaboration then. Its id. */
- (NSString *)makePool
{
	WKDProcess *process = self.model.process;
	NSString *collaborationId = self.model.collaborationId ?: [self freshId:@"Collaboration"];
	NSString *poolId = [self freshId:@"Participant"];
	[self.model addPoolWithId:poolId name:process.name process:process collaborationId:collaborationId];
	/* Round what the diagram shows, the process's lanes' band left of it. */
	NSRect content = NSZeroRect;
	for (WKDNode *shape in self.model.nodes) {
		if (shape.hasBounds) {
			content = NSIsEmptyRect(content) ? shape.bounds : NSUnionRect(content, shape.bounds);
		}
	}
	for (WKDLane *lane in self.model.lanes) {
		if (lane.hasBounds) {
			content = NSIsEmptyRect(content) ? lane.bounds : NSUnionRect(content, lane.bounds);
		}
	}
	NSRect bounds = NSIsEmptyRect(content) ? NSMakeRect(100, 80, 600, 250)
		: NSInsetRect(content, -WKDPoolMargin, -WKDPoolMargin);
	if ([self.model.lanes count] > 0) {
		bounds = content;
	}
	bounds.origin.x -= WKDLaneBandWidth;
	bounds.size.width += WKDLaneBandWidth;
	bounds.size.width = MAX(NSWidth(bounds), 600);
	bounds.size.height = MAX(NSHeight(bounds), 250);
	[self setBounds:bounds of:poolId];
	return poolId;
}

/* A new lane, with its shape. */
- (WKDLane *)newLaneIn:(WKDProcess *)process parent:(WKDLane *)parent at:(NSUInteger)index bounds:(NSRect)bounds
{
	WKDLane *lane = [self.model addLaneWithId:[self freshId:@"Lane"] to:process parent:parent atIndex:index];
	[self setBounds:bounds of:lane.elementId];
	return lane;
}

/* Everything below the line moved down by dy (up, for less than 0), and
 * the pool changing and its lanes the line crosses or ends made taller by
 * it: shapes, names, bends, lanes; the other pools below it move. */
- (void)shiftBelow:(double)line by:(double)dy pool:(WKDLane *)changing
{
	for (WKDNode *shape in self.model.nodes) {
		if (shape.hasBounds && NSMidY(shape.bounds) > line) {
			[self setBounds:NSOffsetRect(shape.bounds, 0, dy) of:shape.elementId];
			if (!NSIsEmptyRect(shape.labelBounds)) {
				[self setLabelBounds:NSOffsetRect(shape.labelBounds, 0, dy) of:shape.elementId];
			}
		}
	}
	for (WKDFlow *connection in self.model.flows) {
		NSMutableArray *points = [NSMutableArray array];
		BOOL moved = NO;
		for (NSValue *value in connection.waypoints) {
			NSPoint point = [value pointValue];
			if (point.y > line) {
				point.y += dy;
				moved = YES;
			}
			[points addObject:WKDPointAt(point.x, point.y)];
		}
		if (moved) {
			[self setWaypoints:points of:connection.elementId];
			if (!NSIsEmptyRect(connection.labelBounds) && NSMidY(connection.labelBounds) > line) {
				[self setLabelBounds:NSOffsetRect(connection.labelBounds, 0, dy) of:connection.elementId];
			}
		}
	}
	/* The pool and its lanes, and the other pools and theirs below. */
	NSMutableArray *bands = [NSMutableArray arrayWithArray:self.model.lanes];
	[bands addObjectsFromArray:self.model.pools];
	for (WKDLane *lane in bands) {
		NSRect r = lane.bounds;
		if (!lane.hasBounds) {
			continue;
		}
		BOOL other = (lane.isPool && lane != changing) || (!lane.isPool && lane.process != changing.process);
		if (other && NSMinY(r) < line - 0.5) {
			continue;
		}
		if (NSMinY(r) >= line - 0.5) {
			[self setBounds:NSOffsetRect(r, 0, dy) of:lane.elementId];
		} else if (NSMaxY(r) >= line - 0.5) {
			[self setBounds:NSMakeRect(NSMinX(r), NSMinY(r), NSWidth(r), NSHeight(r) + dy) of:lane.elementId];
		}
	}
}

@end

@implementation WKDEditor (WKDLanesInternal)

/* After every change: the pool round what it holds, and each node listed
 * by the lane it is in -- a node moved into another lane changes lanes, a
 * node added joins the lane it was put in, and what is gone or renamed is
 * no longer listed. Only what changed is written. */
- (void)keepLanes
{
	for (WKDProcess *process in self.model.processList) {
		[self keepLanesOf:process];
	}
}

- (void)keepLanesOf:(WKDProcess *)process
{
	WKDLane *pool = [self.model poolOfProcess:process];
	NSArray<WKDLane *> *lanes = [self.model lanesOfProcess:process];
	if (pool == nil && [lanes count] == 0) {
		return;
	}
	NSArray<WKDNode *> *members = [self laneMembersOf:process];
	if (pool.hasBounds && pool.horizontal) {
		NSRect content = NSZeroRect;
		for (WKDNode *shape in members) {
			if (shape.hasBounds) {
				NSRect r = shape.bounds;
				if (!NSIsEmptyRect(shape.labelBounds)) {
					r = NSUnionRect(r, shape.labelBounds);
				}
				content = NSIsEmptyRect(content) ? r : NSUnionRect(content, r);
			}
		}
		NSRect old = pool.bounds;
		double left = 0, right = 0, top = 0, bottom = 0;
		if (!NSIsEmptyRect(content)) {
			double inner = NSMinX(old) + WKDLaneBandWidth * (1 + [self laneLevelsOf:process]);
			left = MAX(0, inner - (NSMinX(content) - 20));
			right = MAX(0, NSMaxX(content) + 20 - NSMaxX(old));
			top = MAX(0, NSMinY(old) - (NSMinY(content) - 20));
			bottom = MAX(0, NSMaxY(content) + 20 - NSMaxY(old));
		}
		if (left + right + top + bottom > 0) {
			[self setBounds:NSMakeRect(NSMinX(old) - left, NSMinY(old) - top, NSWidth(old) + left + right,
			                           NSHeight(old) + top + bottom) of:pool.elementId];
			for (WKDLane *lane in lanes) {
				NSRect r = lane.bounds;
				if (!lane.hasBounds) {
					continue;
				}
				double y = NSMinY(r), height = NSHeight(r);
				if (fabs(NSMinY(r) - NSMinY(old)) < 1) {
					y -= top;
					height += top;
				}
				if (fabs(NSMaxY(r) - NSMaxY(old)) < 1) {
					height += bottom;
				}
				[self setBounds:NSMakeRect(NSMinX(r) - left, y, NSWidth(r) + left + right, height) of:lane.elementId];
			}
		}
	}

	lanes = [self.model lanesOfProcess:process];
	BOOL leaves = NO;
	for (WKDLane *lane in lanes) {
		leaves = leaves || [lane.children count] == 0;
	}
	if (!leaves) {
		return;
	}
	NSMutableSet *present = [NSMutableSet set];
	for (WKDNode *shape in self.model.nodes) {
		[present addObject:shape.elementId];
	}
	NSMutableDictionary<NSString *, NSMutableArray *> *refs = [NSMutableDictionary dictionary];
	for (WKDLane *lane in lanes) {
		NSMutableArray *kept = [NSMutableArray array];
		for (NSString *nodeId in lane.flowNodeIds) {
			if ([present containsObject:nodeId]) {
				[kept addObject:nodeId];
			}
		}
		[refs setObject:kept forKey:lane.elementId];
	}
	for (WKDNode *shape in members) {
		WKDNode *placed = shape.host ?: shape;
		if (!placed.hasBounds) {
			continue;
		}
		WKDLane *target = [self leafLaneAt:NSMakePoint(NSMidX(placed.bounds), NSMidY(placed.bounds)) of:process];
		WKDLane *current = [self.model laneOf:shape];
		if (target == nil || target == current) {
			continue;
		}
		for (WKDLane *lane in lanes) {
			[[refs objectForKey:lane.elementId] removeObject:shape.elementId];
		}
		/* Listed by its lane, and by the lanes round it that list theirs. */
		for (WKDLane *lane = target; lane != nil; lane = lane.parent) {
			if (lane == target || [lane.flowNodeIds count] > 0) {
				[[refs objectForKey:lane.elementId] addObject:shape.elementId];
			}
		}
	}
	for (WKDLane *lane in lanes) {
		NSArray *now = [refs objectForKey:lane.elementId];
		if (![now isEqualToArray:lane.flowNodeIds]) {
			[self setRefs:now of:lane];
		}
	}
}

/* A lane's or a pool's shape and its new size: a lane is made taller or
 * shorter at its bottom, and what is below it moves; a pool's width is its
 * lanes', and its height its bottom lanes'. */
- (void)resizeBand:(NSString *)elementId to:(NSRect)bounds
{
	WKDLane *band = [self.model laneWithId:elementId];
	WKDLane *pool = band.isPool ? band : [self.model poolOfProcess:band.process];
	if (band == nil || !band.hasBounds) {
		return;
	}
	NSArray<WKDLane *> *lanes = band.process != nil ? [self.model lanesOfProcess:band.process] : @[];
	NSRect old = band.bounds;
	/* No lane shorter than the least: the ones at the bottom included. */
	double least = WKDLaneMinimum;
	for (WKDLane *lane in lanes) {
		if (lane != band && fabs(NSMaxY(lane.bounds) - NSMaxY(old)) < 1 && NSMinY(lane.bounds) >= NSMinY(old) - 0.5) {
			least = MAX(least, NSHeight(old) - NSHeight(lane.bounds) + WKDLaneMinimum);
		}
	}
	double dy = MAX(NSHeight(bounds), least) - NSHeight(old);
	double right = NSMaxX(bounds) - NSMaxX(old);
	if (fabs(dy) < 1 && fabs(right) < 1) {
		return;
	}
	[self change:@"Resize" with:^{
		if (fabs(dy) >= 1) {
			[self shiftBelow:NSMaxY(old) by:dy pool:pool];
		}
		if (fabs(right) >= 1) {
			/* Across: the pool and every lane in it end where it now does. */
			double end = MAX(NSMaxX(old) + right, NSMinX(pool.bounds) + 200);
			NSMutableArray *bands = [NSMutableArray arrayWithArray:lanes];
			if (pool != nil) {
				[bands addObject:pool];
			}
			for (WKDLane *lane in bands) {
				NSRect r = lane.bounds;
				[self setBounds:NSMakeRect(NSMinX(r), NSMinY(r), end - NSMinX(r), NSHeight(r)) of:lane.elementId];
			}
		}
	}];
}

/* Removed, inside a change: a lane gives its room to the lane before it,
 * or after it, and the last lane of a set takes the set with it; a pool
 * takes its lanes, and its collaboration when it was its last
 * participant. The nodes stay. */
- (void)removeBands:(NSArray<NSString *> *)elementIds
{
	NSMutableArray<WKDLane *> *poolsGoing = [NSMutableArray array];
	NSMutableArray<WKDLane *> *lanesGoing = [NSMutableArray array];
	for (NSString *elementId in elementIds) {
		WKDLane *lane = [self.model laneWithId:elementId];
		if (lane.isPool) {
			[poolsGoing addObject:lane];
		} else if (lane != nil) {
			[lanesGoing addObject:lane];
		}
	}
	for (WKDLane *lane in lanesGoing) {
		if (![self.model containsElement:lane] || [poolsGoing containsObject:[self.model poolOfProcess:lane.process] ?: (id)[NSNull null]]) {
			continue;
		}
		NSArray<WKDLane *> *siblings = lane.parent != nil ? lane.parent.children : lane.process.topLanes;
		NSUInteger index = [siblings indexOfObjectIdenticalTo:lane];
		WKDLane *taker = index > 0 ? [siblings objectAtIndex:index - 1]
			: [siblings count] > 1 ? [siblings objectAtIndex:1] : nil;
		if (taker.hasBounds && lane.hasBounds) {
			[self setBounds:NSUnionRect(taker.bounds, lane.bounds) of:taker.elementId];
		}
		[self.model removeLane:lane];
	}
	for (WKDLane *pool in poolsGoing) {
		[self.model removePool:pool];
	}
}

/* After the layout: each lane's nodes stacked in a band of their own, top
 * to bottom as the lanes are, and the pool and its lanes round them. The
 * nodes keep their lanes, which `membership` gives -- leaf lane id to the
 * ids of the nodes it held before. */
- (double)stackLanes:(NSDictionary<NSString *, NSArray<NSString *> *> *)membership of:(WKDProcess *)process
                right:(double)least
{
	WKDLane *pool = [self.model poolOfProcess:process];
	NSArray<WKDLane *> *lanes = [self.model lanesOfProcess:process];
	NSMutableArray<WKDLane *> *leaves = [NSMutableArray array];
	for (WKDLane *lane in lanes) {
		if ([lane.children count] == 0) {
			[leaves addObject:lane];
		}
	}
	NSRect content = [self contentOf:process];
	if (pool == nil && [leaves count] == 0) {
		return NSMaxY(content);
	}
	/* What is not in a lane goes in the first. */
	NSMutableDictionary<NSString *, NSMutableArray *> *held = [NSMutableDictionary dictionary];
	NSMutableSet *placed = [NSMutableSet set];
	for (WKDLane *lane in leaves) {
		NSMutableArray *ids = [NSMutableArray arrayWithArray:[membership objectForKey:lane.elementId] ?: @[]];
		[held setObject:ids forKey:lane.elementId];
		[placed addObjectsFromArray:ids];
	}
	for (WKDNode *shape in [self laneMembersOf:process]) {
		if (shape.host == nil && ![placed containsObject:shape.elementId] && [leaves count] > 0) {
			[[held objectForKey:[[leaves firstObject] elementId]] addObject:shape.elementId];
		}
	}
	/* The shapes' bounds, read once: moving one changes the diagram. */
	NSArray<WKDNode *> *shapes = self.model.nodes;
	double band = WKDLaneBandWidth;
	double left = NSMinX(content) - WKDPoolMargin - band * (1 + [self laneLevelsOf:process]);
	double right = MAX(NSMaxX(content) + WKDPoolMargin, least);
	double top = NSMinY(content) - WKDPoolMargin;
	NSMutableDictionary<NSString *, NSValue *> *spans = [NSMutableDictionary dictionary];
	double y = top;
	for (WKDLane *lane in leaves) {
		NSMutableSet *ids = [NSMutableSet set];
		for (NSString *nodeId in [held objectForKey:lane.elementId]) {
			WKDNode *shape = [self.model nodeWithId:nodeId];
			if (shape != nil && shape.host == nil) {
				[ids unionSet:shape.idsGoingWithIt];
			}
		}
		NSRect box = NSZeroRect;
		for (WKDNode *shape in shapes) {
			if ([ids containsObject:shape.elementId] && shape.hasBounds) {
				NSRect r = shape.bounds;
				NSRect label = WKDNodeLabelRect(shape.type, r);
				r = NSIsEmptyRect(label) ? r : NSUnionRect(r, label);
				box = NSIsEmptyRect(box) ? r : NSUnionRect(box, r);
			}
		}
		double height = WKDLaneHeight;
		if (!NSIsEmptyRect(box)) {
			double dy = y + WKDPoolMargin - NSMinY(box);
			for (WKDNode *shape in shapes) {
				if ([ids containsObject:shape.elementId] && shape.hasBounds) {
					[self setBounds:NSOffsetRect(shape.bounds, 0, dy) of:shape.elementId];
					if (!NSIsEmptyRect(shape.labelBounds)) {
						[self setLabelBounds:NSOffsetRect(shape.labelBounds, 0, dy) of:shape.elementId];
					}
				}
			}
			height = MAX(WKDLaneHeight, NSHeight(box) + 2 * WKDPoolMargin);
		}
		[spans setObject:[NSValue valueWithRect:NSMakeRect(0, y, 0, height)] forKey:lane.elementId];
		y += height;
	}
	if ([leaves count] == 0) {
		y = NSMaxY(content) + WKDPoolMargin;
	}
	/* Lanes round the lanes dividing them, innermost first. */
	for (WKDLane *lane in [lanes reverseObjectEnumerator]) {
		NSRect span = NSZeroRect;
		if ([spans objectForKey:lane.elementId] != nil) {
			span = [[spans objectForKey:lane.elementId] rectValue];
		} else {
			for (WKDLane *child in lane.children) {
				NSRect inner = [[spans objectForKey:child.elementId] rectValue];
				span = NSIsEmptyRect(span) && NSHeight(span) == 0 ? inner : NSUnionRect(span, inner);
			}
		}
		[spans setObject:[NSValue valueWithRect:span] forKey:lane.elementId];
		double x = left + band * (1 + lane.depth);
		[self setBounds:NSMakeRect(x, NSMinY(span), right - x, NSHeight(span)) of:lane.elementId];
		[self makeHorizontal:lane];
	}
	if (pool != nil) {
		[self setBounds:NSMakeRect(left, top, right - left, y - top) of:pool.elementId];
		[self makeHorizontal:pool];
	}
	return y;
}

/* Its name down its left side, as the layout stacks it. */
- (void)makeHorizontal:(WKDLane *)lane
{
	if (!lane.horizontal) {
		[lane willChange];
		lane.horizontal = YES;
	}
}

/* Where the process's nodes are, their names under them. */
- (NSRect)contentOf:(WKDProcess *)process
{
	NSRect content = NSZeroRect;
	for (WKDNode *shape in self.model.nodes) {
		if (shape.hasBounds && shape.process == process) {
			NSRect r = shape.bounds;
			NSRect label = WKDNodeLabelRect(shape.type, r);
			r = NSIsEmptyRect(label) ? r : NSUnionRect(r, label);
			content = NSIsEmptyRect(content) ? r : NSUnionRect(content, r);
		}
	}
	return content;
}

/* Leaf lane id to the nodes it lists, as the document says now. */
- (NSDictionary<NSString *, NSArray<NSString *> *> *)laneMembership
{
	NSMutableDictionary *membership = [NSMutableDictionary dictionary];
	for (WKDNode *shape in self.model.nodes) {
		if (shape.parent != nil || shape.kind == WKDShapeArtifact) {
			continue;
		}
		WKDLane *lane = [self.model laneOf:shape];
		while (lane != nil && [lane.children count] > 0) {
			lane = [lane.children firstObject];
		}
		if (lane == nil) {
			continue;
		}
		NSMutableArray *ids = [membership objectForKey:lane.elementId];
		if (ids == nil) {
			ids = [NSMutableArray array];
			[membership setObject:ids forKey:lane.elementId];
		}
		[ids addObject:shape.elementId];
	}
	return membership;
}

@end

@implementation WKDEditor (WKDLanes)

- (NSString *)addPool
{
	if (self.model.pool != nil) {
		return self.model.pool.elementId;
	}
	__block NSString *made = nil;
	[self change:@"Add Pool" with:^{
		made = [self makePool];
	}];
	return made;
}

- (NSString *)addLaneAfter:(NSString *)elementId
{
	WKDLane *after = [self.model laneWithId:elementId];
	WKDProcess *process = after != nil ? after.process : self.model.process;
	if (process == nil) {
		return nil;
	}
	__block NSString *made = nil;
	[self change:@"Add Lane" with:^{
		if ([self.model poolOfProcess:process] == nil) {
			[self makePool];
		}
		WKDLane *pool = [self.model poolOfProcess:process];
		WKDLane *target = after != nil && !after.isPool ? after : nil;
		if ([[self.model lanesOfProcess:process] count] == 0) {
			/* A pool without lanes: one lane first, holding all it holds. */
			NSRect r = pool.bounds;
			target = [self newLaneIn:process parent:nil at:0
			                  bounds:NSMakeRect(NSMinX(r) + WKDLaneBandWidth, NSMinY(r), NSWidth(r) - WKDLaneBandWidth,
			                                    NSHeight(r))];
			[self keepLanes];
		}
		if (target == nil) {
			/* At the bottom of the pool: after its last lane. */
			target = [process.topLanes lastObject];
		}
		NSRect r = target.bounds;
		[self shiftBelow:NSMaxY(r) by:WKDLaneHeight pool:pool];
		/* The line ended the lane it is added after, which is not taller. */
		[self setBounds:r of:target.elementId];
		NSArray<WKDLane *> *siblings = target.parent != nil ? target.parent.children : process.topLanes;
		WKDLane *lane = [self newLaneIn:process parent:target.parent at:[siblings indexOfObjectIdenticalTo:target] + 1
		                         bounds:NSMakeRect(NSMinX(r), NSMaxY(r), NSWidth(r), WKDLaneHeight)];
		made = lane.elementId;
	}];
	return made;
}

- (NSString *)addParticipant
{
	if (self.model.process == nil) {
		return nil;
	}
	__block NSString *made = nil;
	[self change:@"Add Participant" with:^{
		if (self.model.pool == nil) {
			[self makePool];
		}
		/* Below the lowest pool, as wide as the widest. */
		double bottom = 0, left = DBL_MAX, right = 0;
		for (WKDLane *pool in self.model.pools) {
			if (pool.hasBounds) {
				bottom = MAX(bottom, NSMaxY(pool.bounds));
				left = MIN(left, NSMinX(pool.bounds));
				right = MAX(right, NSMaxX(pool.bounds));
			}
		}
		if (left == DBL_MAX) {
			left = 100, right = 700;
		}
		WKDModel *model = self.model;
		WKDProcess *process = [model addProcessWithId:[self freshId:@"Process"]];
		/* A start event, flowing to an end event. */
		WKDNode *start = [model makeNodeOfType:@"startEvent" elementId:[self freshId:@"StartEvent"] in:nil process:process];
		WKDNode *end = [model makeNodeOfType:@"endEvent" elementId:[self freshId:@"EndEvent"] in:nil process:process];
		NSString *startId = start.elementId, *endId = end.elementId;
		NSString *flowId = [model makeFlowFrom:start to:end elementId:[self freshId:@"Flow"] association:NO].elementId;
		made = [self freshId:@"Participant"];
		[model addPoolWithId:made name:@"Participant" process:process collaborationId:model.collaborationId];
		NSRect bounds = NSMakeRect(left, bottom + WKDPoolMargin, MAX(right - left, 600), 250);
		[self setBounds:bounds of:made];
		double x = NSMinX(bounds) + WKDLaneBandWidth + 60;
		[self setBounds:NSMakeRect(x, NSMidY(bounds) - 18, 36, 36) of:startId];
		[self setBounds:NSMakeRect(x + 200, NSMidY(bounds) - 18, 36, 36) of:endId];
		[self setWaypoints:@[ [NSValue valueWithPoint:NSMakePoint(x + 36, NSMidY(bounds))],
		                      [NSValue valueWithPoint:NSMakePoint(x + 200, NSMidY(bounds))] ] of:flowId];
	}];
	return made;
}

@end
