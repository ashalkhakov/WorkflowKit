#import "WKDEditor.h"

/*
 * What WKDEditor's own files share. The editor is split by what it
 * changes -- WKDEditor.m the nodes, flows and layout, WKDEditor+Canvas.m
 * names, labels, bends and reconnections, WKDEditor+Clipboard.m copying
 * and pasting, WKDEditor+Types.m a node's type, WKDEditor+Alignment.m
 * arranging several shapes, WKDEditor+Lanes.m pools and lanes -- and
 * every change in any of them is one -change:with: step, after which the
 * lanes are kept right.
 */
@interface WKDEditor ()
@property (nonatomic, readwrite, strong) NSXMLDocument *document;

/* One undoable step named for the change: what it changed in the model and
 * the XML is what undo takes back. */
- (void)change:(NSString *)name with:(void (^)(void))change;
/* The same, joining the last step when it was a change of the same name
 * made within a second, with nothing undone since. */
- (void)change:(NSString *)name coalescing:(BOOL)coalescing with:(void (^)(void))change;
/* Shapes moved by offsets of their own, as one step of the action's name:
 * each with what it holds and what is attached to it; a boundary event
 * without its activity slides along the activity's edge. */
- (void)moveShapes:(NSDictionary<NSString *, NSValue *> *)offsets action:(NSString *)action coalescing:(BOOL)coalescing;
/* An id of the prefix no element has. */
- (NSString *)freshId:(NSString *)prefix;
- (void)setBounds:(NSRect)bounds of:(NSString *)elementId;
- (void)setWaypoints:(NSArray<NSValue *> *)points of:(NSString *)flowId;
/* The BPMNLabel's bounds of the element's shape or edge. */
- (void)setLabelBounds:(NSRect)bounds of:(NSString *)elementId;
/* The router's way for the flow, round the shapes in the way. */
- (NSArray<NSValue *> *)routeFor:(WKDFlow *)connection;
- (void)reroute:(WKDFlow *)connection;
@end

/* What the lanes category does for the rest of the editor. */
@interface WKDEditor (WKDLanesInternal)
/* After a change: the pool round its nodes, the lanes listing theirs. */
- (void)keepLanes;
/* A lane's or the pool's new size (-resizeElement:to: for them). */
- (void)resizeBand:(NSString *)elementId to:(NSRect)bounds;
/* Lanes and pools removed, inside a change; the nodes stay, but for
 * another process's pool: its process goes with it. */
- (void)removeBands:(NSArray<NSString *> *)elementIds;
/* Leaf lane id to the ids of the nodes it lists. */
- (NSDictionary<NSString *, NSArray<NSString *> *> *)laneMembership;
/* After a layout: each of the process's lanes' nodes stacked in a band of
 * their own, its pool round them reaching right at least to `least`. The
 * pool's bottom. */
- (double)stackLanes:(NSDictionary<NSString *, NSArray<NSString *> *> *)membership of:(WKDProcess *)process
                right:(double)least;
/* Where the process's nodes are, their names with them. */
- (NSRect)contentOf:(WKDProcess *)process;
/* A lane or a pool named down its left side. */
- (void)makeHorizontal:(WKDLane *)lane;
@end

/* The prefix of a new node's id: Event, Gateway, Activity. */
NSString *WKDIdPrefix(NSString *type);
/* A boundary event's centre on its activity's edge nearest the point. */
NSPoint WKDOnEdge(NSRect host, NSPoint point);
