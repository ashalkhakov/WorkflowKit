#import <Foundation/Foundation.h>
#import "WKDModel.h"
#import "WKDModel.h"


/* Posted, by the editor, after every change, undo and redo included. */
extern NSString * const WKDEditorDidChangeNotification;
/* Posted, by the editor, as an element is given another id: its old id
 * and its new one, under "from" and "to". The change follows. */
extern NSString * const WKDEditorWillRenameNotification;

/*
 * Every change to a BPMN document goes through here: elements and their
 * references -- a flow's ends, the nodes' incoming and outgoing, a
 * gateway's default -- and the diagram that shows them change together,
 * in the model first and then in its document where they differ. Each
 * change is one step on the undo manager: the journal's record of the
 * elements it touched and the XML it edited, so that undoing it costs what
 * the change did, not the size of the process.
 */
@interface WKDEditor : NSObject

/* A new executable process with a start event, and its diagram. */
+ (NSXMLDocument *)newProcessDocument;

- (instancetype)initWithDocument:(NSXMLDocument *)document undoManager:(NSUndoManager *)undoManager;

/* The model's carrier: changes, undo and redo edit it in place. */
@property (nonatomic, readonly, strong) NSXMLDocument *document;
/* The process as objects: one model for the editor's life, its elements
 * the same objects from one change to the next. */
@property (nonatomic, readonly, strong) WKDModel *model;
/* After every change, undo and redo, the model is compared with one read
 * afresh from the document, and a disagreement raises: for tests. */
@property (class, nonatomic) BOOL checksAgreement;
/* The files beside the document, by name: what a user task's model forms
 * are read from (WFModelForms), the models and flows it imports. nil, or
 * none, where it is not saved anywhere. */
@property (nonatomic, copy) NSDictionary<NSString *, NSData *> *(^resourcesBeside)(void);

/* Shapes for the nodes that have none, laid out with the rest left as
 * they are; nothing when every node has one. Not undoable: for opening. */
- (void)completeDiagram;
/* Every node laid out afresh, left to right, flows routed between. */
- (void)arrange;

/* A node of the type -- userTask, exclusiveGateway, endEvent -- centred
 * at the point, in the subprocess there; a boundary event on the activity
 * there. The event definition (timerEventDefinition, ...) or nil. Its id,
 * or nil with the reason. */
- (NSString *)insertNodeOfType:(NSString *)type
               eventDefinition:(NSString *)eventDefinition
                            at:(NSPoint)point
                         error:(NSString **)reason;
/* A sequence flow; its id, or nil with why it cannot be. */
- (NSString *)connect:(NSString *)sourceId to:(NSString *)targetId error:(NSString **)reason;
/* Shapes moved by the offset, with what they contain and what is attached
 * to them; a boundary event alone slides along its activity's edge. */
- (void)moveElements:(NSArray<NSString *> *)elementIds by:(NSSize)offset;
- (void)resizeElement:(NSString *)elementId to:(NSRect)bounds;
/* Nodes with what they contain and the flows that touch them, and flows. */
- (void)deleteElements:(NSArray<NSString *> *)elementIds;

/* The model's element of the id -- a node, a flow, a lane or pool, a
 * process, a definition, a data association -- whose settings the
 * inspector shows; nil when there is none. */
- (WKDModelElement *)settingsHolder:(NSString *)elementId;
/* A setting of the element (WKDSettings.h) -- a string, nil or empty for
 * none, or an NSNumber for a flag -- as one undo step named for it; NO
 * when the model has no element of the id. The node decides what goes
 * with it (-[WKDNode setSetting:to:]). */
- (BOOL)setSetting:(NSString *)key to:(id)value of:(NSString *)elementId action:(NSString *)action;

/* A new id, and every reference to the old one with it: flows' ends,
 * boundary events' activities, defaults, incoming and outgoing, the
 * diagram. NO, with why, for an id that is taken or not an XML name. */
- (BOOL)renameElement:(NSString *)elementId to:(NSString *)newId error:(NSString **)reason;
/* Why the element cannot have the id; nil when it can. */
- (NSString *)refusalToRename:(NSString *)elementId to:(NSString *)newId;
/* The form the node is done with, a file deployed with the process:
 * camunda:formKey="embedded:deployment:<name>". */
- (void)setEmbeddedForm:(NSString *)name of:(NSString *)elementId;
/* The decision a business rule task evaluates, by key. */
- (void)setDecisionKey:(NSString *)key of:(NSString *)elementId;
/* The flow its source's default, or no longer: written on the source. */
- (BOOL)setFlow:(NSString *)flowId isDefault:(BOOL)isDefault;
/* An element of the document anywhere, by id, as the document is written
 * now (-document): for what reads the XML, never for editing. */
- (NSXMLElement *)elementWithId:(NSString *)elementId;
/* The element's reference (messageRef, signalRef, errorRef, escalationRef)
 * to the definition of the kind whose name or code -- by "name", or by
 * "errorCode" or "escalationCode" -- is the value, as one step: one is
 * made, the value its name and code, when there is none; none for nil or
 * empty. NO when the model has no element of the id. */
- (BOOL)setReference:(NSString *)key to:(NSString *)value of:(NSString *)elementId
                kind:(NSString *)local by:(NSString *)by action:(NSString *)action;

/* The flow's route between two shapes, as a modeller draws it: straight
 * where they face each other, with right-angle bends where they do not. */
+ (NSArray<NSValue *> *)routeFrom:(NSRect)source to:(NSRect)target fromBoundary:(BOOL)fromBoundary;
/* From a gateway, a branch leaves by the corner on the target's side. */
+ (NSArray<NSValue *> *)routeFrom:(NSRect)source to:(NSRect)target fromBoundary:(BOOL)fromBoundary
                      fromGateway:(BOOL)fromGateway;
/* Into an activity's side, a flow goes straight across wherever the two
 * face each other; a gateway or an event it enters at its corner. */
+ (NSArray<NSValue *> *)routeFrom:(NSRect)source to:(NSRect)target fromBoundary:(BOOL)fromBoundary
                      fromGateway:(BOOL)fromGateway toActivity:(BOOL)toActivity;
/* Into a gateway's side corner, its top and bottom corners left to the
 * branches of a split. */
+ (NSArray<NSValue *> *)routeFrom:(NSRect)source to:(NSRect)target fromBoundary:(BOOL)fromBoundary
                      fromGateway:(BOOL)fromGateway toActivity:(BOOL)toActivity intoSide:(BOOL)intoSide;

@end

@interface WKDFlow (WKDRouting)
/* Its route were its ends' shapes at those bounds, as the editor's router
 * starts from: what a gesture under way shows. */
- (NSArray<NSValue *> *)routeBetween:(NSRect)source and:(NSRect)target;
@end

/* What the canvas changes directly (WKDEditor+Canvas.m). */
@interface WKDEditor (WKDCanvas)

/* Its name, as one step: a node's or flow's name attribute, an
 * annotation's text; nil or empty for none. */
- (void)setName:(NSString *)name of:(NSString *)elementId;
/* The flow's source (atSource) or target is another node now, by the
 * rules a new flow keeps to; its route is drawn afresh. NO, with why, when
 * it cannot be. */
- (BOOL)reconnect:(NSString *)flowId atSource:(BOOL)atSource to:(NSString *)nodeId error:(NSString **)reason;
/* One of a flow's bends -- a waypoint other than its ends -- at the point. */
- (void)moveBend:(NSUInteger)index of:(NSString *)flowId to:(NSPoint)point;
/* The name of an event, a gateway or a flow moved by the offset, from where
 * the diagram puts it or, when it says nothing, where it is drawn. */
- (void)moveLabelOf:(NSString *)elementId by:(NSSize)offset;
/* A flow's route after its ends moved by these offsets, its bends kept:
 * each end's point goes with its shape, and the bend next to it slides
 * along to keep the segment between them straight across or up and
 * down. nil when the route cannot keep them -- it has none, or the
 * bend would land inside the shape -- and the router should draw it. */
+ (NSArray<NSValue *> *)keptRoute:(NSArray<NSValue *> *)points source:(NSRect)source target:(NSRect)target
                      sourceMoved:(NSSize)sourceMoved targetMoved:(NSSize)targetMoved;

@end

/* Pools and lanes (WKDEditor+Lanes.m). Once the process has them, every
 * change keeps them right: the pool grows round what is moved past its
 * edge, and each node is listed by the lane it is in (flowNodeRef). */
@interface WKDEditor (WKDLanes)

/* The process in a pool: a collaboration whose participant it is, round
 * what the diagram shows. Its id; the pool's when it has one already. */
- (NSString *)addPool;
/* A lane after the lane, or at the bottom of the pool for the pool's id
 * (the main process's for nil), what is below it moved down to make room;
 * a process without a pool is given one, and a pool without lanes a lane
 * holding what it holds first. The new lane's id; nil for a pool with no
 * process. */
- (NSString *)addLaneAfter:(NSString *)elementId;
/* Another participant in the collaboration, below the lowest pool: a new
 * process with a start event, in a pool of its own. The process is put in
 * a pool first when it has none. The new pool's id. */
- (NSString *)addParticipant;

@end

/* Copying and pasting (WKDEditor+Clipboard.m). */
@interface WKDEditor (WKDClipboard)

/* The elements as a BPMN document of their own, for the clipboard: the
 * nodes, with what they contain and what is attached to them, the flows
 * between them, their diagram, and the messages, signals, errors and
 * escalations they name. nil when none of them can be copied. */
- (NSXMLDocument *)fragmentOfElements:(NSArray<NSString *> *)elementIds;
/* What -fragmentOfElements: made -- from this document or another -- added to
 * the process under fresh ids, its diagram moved by the offset, as one
 * step. The ids of the nodes and flows added at the top, or nil with why
 * there is nothing to paste. */
- (NSArray<NSString *> *)paste:(NSXMLDocument *)copy offset:(NSSize)offset error:(NSString **)reason;

@end

/* A node's type changed in place (WKDEditor+Types.m). */
@interface WKDEditor (WKDTypes)

/* What a node can be changed into in place: the other tasks for a task,
 * the other gateways for a gateway, and for an event the other events its
 * flows allow, each with the definitions BPMN gives it. */
- (NSArray<WKDNodeType *> *)typesFor:(NSString *)elementId;
/* The node, of the type now, as one step: what only its old type had --
 * a form for a user task, a topic for a service task, a gateway's default
 * where the new one has none -- goes, the rest stays. NO, with why, for a
 * type -typesFor: does not offer. */
- (BOOL)changeType:(NSString *)elementId to:(WKDNodeType *)type error:(NSString **)reason;

@end

/* How shapes are lined up with the anchor: by their left edges, centres
 * or right edges, or their tops, middles or bottoms. */
typedef NS_ENUM(NSInteger, WKDAlignment) {
	WKDAlignLeft,
	WKDAlignCentre,
	WKDAlignRight,
	WKDAlignTop,
	WKDAlignMiddle,
	WKDAlignBottom,
};

/* Several shapes arranged at once (WKDEditor+Alignment.m). A shape inside
 * or on another of those given goes with it rather than on its own. */
@interface WKDEditor (WKDAlignment)

/* Moved by the offset, a burst of nudges within a second of each other
 * one undo step. */
- (void)nudgeElements:(NSArray<NSString *> *)elementIds by:(NSSize)offset;
/* The others lined up with the first, the anchor, as one step; NO when
 * fewer than two are given. */
- (BOOL)alignElements:(NSArray<NSString *> *)elementIds to:(WKDAlignment)alignment;
/* Spread out so the gaps between them are equal, the outermost two where
 * they are, as one step; NO when fewer than three are given. */
- (BOOL)distributeElements:(NSArray<NSString *> *)elementIds vertically:(BOOL)vertically;

@end
