#import <Foundation/Foundation.h>
#import "WKDNotation.h"

/*
 * The process a BPMN document holds, as objects -- or, for a collaboration,
 * the process of each of its pools: their flow nodes, the sequence flows
 * between them and the message flows between pools, the pools and lanes,
 * and where the diagram (BPMN DI) puts each. The objects are the model. Editors change them, and undo puts them
 * back; the XML is what other tools read and write, read once into the
 * model when a document is opened (WKDBpmnReader) and written from it into
 * the same document, the carrier, where it changed (WKDBpmnWriter).
 * Everything the model does not hold -- documentation, extension elements,
 * other processes -- stays in the carrier as it was read.
 *
 * Each element keeps its id and its carrier element for as long as it is
 * in the model, and its links both ways: a node knows its flows, what it
 * contains, what is attached to it and the lane it is in, and they know it.
 * Outside the designer the model is read-only.
 */

@class WKDModel, WKDNode, WKDFlow, WKDLane;

@interface WKDModelElement : NSObject
@property (nonatomic, readonly, weak) WKDModel *model;
@property (nonatomic, readonly, copy) NSString *elementId;
/* The carrier's element it was read from or written to. */
@property (nonatomic, readonly, strong) NSXMLElement *element;
@property (nonatomic, readonly, copy) NSString *name;
@end

@interface WKDNode : WKDModelElement
/* The BPMN element's local name: startEvent, userTask, exclusiveGateway. */
@property (nonatomic, readonly, copy) NSString *type;
@property (nonatomic, readonly) WKDShapeKind kind;
/* Where the diagram puts it; NSZeroRect when it has no shape there. */
@property (nonatomic, readonly) NSRect bounds;
@property (nonatomic, readonly) BOOL hasBounds;
/* Where the diagram puts its name, outside it; NSZeroRect where it says
 * nothing. */
@property (nonatomic, readonly) NSRect labelBounds;
/* An event's definition's local name, or nil for a none event. */
@property (nonatomic, readonly, copy) NSString *eventDefinition;
/* What its circle shows: the definition's local name, or for an event of
 * several, multipleEventDefinition or parallelMultipleEventDefinition. */
@property (nonatomic, readonly, copy) NSString *eventMarker;
@property (nonatomic, readonly) BOOL interrupting;
@property (nonatomic, readonly) BOOL eventSubProcess;
/* multiInstanceLoopCharacteristics: parallel or sequential; standard; nil. */
@property (nonatomic, readonly, copy) NSString *loop;
/* A data object reference's dataState: the state it shows; nil for none. */
@property (nonatomic, readonly, copy) NSString *dataState;
/* The subprocess it is in; nil at the process's top level. */
@property (nonatomic, readonly, weak) WKDNode *parent;
/* The process it is in, whose pool it is drawn in. */
@property (nonatomic, readonly, strong) NSXMLElement *process;
/* What it contains directly, boundary events aside, in document order. */
@property (nonatomic, readonly, copy) NSArray<WKDNode *> *children;
/* A boundary event's activity, and an activity's boundary events. */
@property (nonatomic, readonly, weak) WKDNode *host;
@property (nonatomic, readonly, copy) NSArray<WKDNode *> *attached;
/* The flows into and out of it, sequence flows and associations alike. */
@property (nonatomic, readonly, copy) NSArray<WKDFlow *> *incoming;
@property (nonatomic, readonly, copy) NSArray<WKDFlow *> *outgoing;
/* Its default flow: a gateway's or an activity's default attribute. */
@property (nonatomic, readonly, weak) WKDFlow *defaultFlow;
/* The innermost lane listing it; nil when none does. */
@property (nonatomic, readonly, weak) WKDLane *lane;
/* What its type is and says. */
@property (nonatomic, readonly) WKDElementType *elementType;
@property (nonatomic, readonly) BOOL isContainer;
/* The form it names as camunda:formKey="embedded:deployment:<name>", the
 * file deployed with the process; nil for none, or for a key the
 * application resolves. */
@property (nonatomic, readonly) NSString *embeddedForm;
/* The decision a business rule task names by key; nil when it names none,
 * or names it by an expression, which is known only as it runs. */
@property (nonatomic, readonly) NSString *decisionKey;
@property (nonatomic, readonly) BOOL decidesByExpression;
/* Its id, and those of what it contains and what is attached to any of
 * them: what moves, is copied and is removed with it. */
@property (nonatomic, readonly) NSSet<NSString *> *idsGoingWithIt;
/* A gateway with branches: what comes into it takes its side corner, the
 * branches its top and bottom. */
@property (nonatomic, readonly) BOOL isSplit;
/* Why a sequence flow cannot go from it to the target -- a flow other than
 * `except` joining them already is one reason -- or nil when it can. */
- (NSString *)refusalToFlowTo:(WKDNode *)target except:(NSString *)flowId;
@end

@interface WKDNode (WKDTypes)
/* What it can be changed into in place: the other tasks for a task, the
 * other gateways for a gateway, and for an event the other events its
 * flows, its host and the scope it is in allow, each with the definitions
 * BPMN gives it (WKDEditor+Types.m). */
- (NSArray<WKDNodeType *> *)typesItMayBecome;
@end

@interface WKDFlow : WKDModelElement
/* Its ends: nodes, or for a message flow a node or a pool. */
@property (nonatomic, readonly, weak) WKDNode *source;
@property (nonatomic, readonly, weak) WKDNode *target;
@property (nonatomic, readonly, weak) WKDLane *sourcePool;
@property (nonatomic, readonly, weak) WKDLane *targetPool;
/* Their ids, and their bounds; NSZeroRect for an end without a shape. */
@property (nonatomic, readonly) NSString *sourceId;
@property (nonatomic, readonly) NSString *targetId;
@property (nonatomic, readonly) NSRect sourceBounds;
@property (nonatomic, readonly) NSRect targetBounds;
@property (nonatomic, readonly) BOOL endsHaveBounds;
/* An association rather than a sequence flow: drawn dotted. */
@property (nonatomic, readonly) BOOL isAssociation;
/* A message flow between pools, in the collaboration: drawn dashed. */
@property (nonatomic, readonly) BOOL isMessageFlow;
/* Neither: a sequence flow, what a token takes. */
@property (nonatomic, readonly) BOOL isSequenceFlow;
/* An association with an arrow: its associationDirection is not None. */
@property (nonatomic, readonly) BOOL isDirected;
/* Its source's default flow. */
@property (nonatomic, readonly) BOOL isDefault;
@property (nonatomic, readonly) BOOL hasCondition;
/* NSValue points, in the diagram's coordinates, as the diagram gives them;
 * empty when it gives none. */
@property (nonatomic, readonly, copy) NSArray<NSValue *> *waypoints;
@property (nonatomic, readonly) NSRect labelBounds;
@end

/*
 * A data input or output association: what an activity or event reads
 * from a data object or store, or writes to it: an element of the
 * activity's or event's, read from the document as it is.
 */
@interface WKDDataAssociation : NSObject
@property (nonatomic, readonly, copy) NSString *elementId;
/* The data object or store reference read, and the element reading it; or
 * the element writing, and the reference written. */
@property (nonatomic, readonly, weak) WKDNode *source;
@property (nonatomic, readonly, weak) WKDNode *target;
@property (nonatomic, readonly, copy) NSArray<NSValue *> *waypoints;
/* Its route between its ends where they are drawn now: its waypoints,
 * while they still meet the ends, else straight from one to the other. */
- (NSArray<NSValue *> *)routeFrom:(NSRect)source to:(NSRect)target;
@end

@interface WKDLane : WKDModelElement
@property (nonatomic, readonly) NSRect bounds;
@property (nonatomic, readonly) BOOL hasBounds;
/* A participant rather than a lane. */
@property (nonatomic, readonly) BOOL isPool;
/* The process it divides, or a pool's: nil for a pool whose process is
 * not in the document, which is drawn and not edited. */
@property (nonatomic, readonly, strong) NSXMLElement *process;
/* Its name down its left side; NO: along its top. */
@property (nonatomic, readonly) BOOL horizontal;
/* A black-box pool: a pool whose process is not in the document, with
 * nothing drawn inside, so its name is across its middle. */
@property (nonatomic, readonly) BOOL isBlackBox;
/* The lane it divides; nil for a pool and the lanes dividing it. */
@property (nonatomic, readonly, weak) WKDLane *parent;
@property (nonatomic, readonly) NSUInteger depth;
@property (nonatomic, readonly, copy) NSArray<WKDLane *> *children;
/* The nodes it lists (flowNodeRef), in its order; and their ids, those it
 * lists that are not nodes of the process included. */
@property (nonatomic, readonly, copy) NSArray<WKDNode *> *nodes;
@property (nonatomic, readonly, copy) NSArray<NSString *> *flowNodeIds;
@end

@interface WKDModel : NSObject

/* The document's process -- its first executable one, else its first --
 * read into a model; nil when it has none. The document is kept as the
 * carrier, and written to by -write. */
+ (instancetype)modelOfDocument:(NSXMLDocument *)document;

@property (nonatomic, readonly, strong) NSXMLDocument *document;
@property (nonatomic, readonly, strong) NSXMLElement *process;
@property (nonatomic, readonly) NSString *processId;
/* The BPMNPlane that shows it; nil when the document has no diagram. */
@property (nonatomic, readonly, strong) NSXMLElement *plane;

/* Containers before what they contain, in document order. */
@property (nonatomic, readonly, copy) NSArray<WKDNode *> *nodes;
@property (nonatomic, readonly) NSSet<NSString *> *nodeIds;
@property (nonatomic, readonly, copy) NSArray<WKDFlow *> *flows;
/* The process's top-level nodes, boundary events aside. */
@property (nonatomic, readonly, copy) NSArray<WKDNode *> *topNodes;
- (WKDNode *)nodeWithId:(NSString *)elementId;
- (WKDFlow *)flowWithId:(NSString *)elementId;
/* The id of the document's top-level definition -- bpmn:message, signal,
 * error, escalation -- whose attribute (name, errorCode, escalationCode)
 * has the value; nil when there is none. */
- (NSString *)definitionOf:(NSString *)local key:(NSString *)key value:(NSString *)value;
/* The data associations of the nodes it holds, as the document has them. */
@property (nonatomic, readonly) NSArray<WKDDataAssociation *> *dataAssociations;
- (WKDDataAssociation *)dataAssociationWithId:(NSString *)elementId;
/* Why data cannot go from one to the other, nil when it can: between a
 * data object or store and an activity, a catch event writing it or a
 * throw event reading it, in one process, once. */
- (NSString *)refusalOfDataAssociationFrom:(WKDNode *)source to:(WKDNode *)target;
/* The flows into and out of the node. */
- (NSArray<WKDFlow *> *)flowsOf:(WKDNode *)node;
/* The nodes directly in the container (nil: the process), boundary events
 * aside. */
- (NSArray<WKDNode *> *)nodesIn:(WKDNode *)container;

/* Every process read, the first one (process) first: those the
 * collaboration's pools name. */
@property (nonatomic, readonly, copy) NSArray<NSXMLElement *> *processes;
/* The collaboration; nil when the document has none. */
@property (nonatomic, readonly, strong) NSXMLElement *collaboration;
/* Its participants, in document order. */
@property (nonatomic, readonly, copy) NSArray<WKDLane *> *pools;
/* The process's pool; nil when no collaboration names it. */
@property (nonatomic, readonly) WKDLane *pool;
/* The pool of that process; nil when none names it. */
- (WKDLane *)poolOfProcess:(NSXMLElement *)process;
/* Every process's lanes, each before those dividing it, in document order. */
@property (nonatomic, readonly, copy) NSArray<WKDLane *> *lanes;
@property (nonatomic, readonly, copy) NSArray<WKDLane *> *leafLanes;
/* One process's lanes, and its top-level nodes, boundary events aside. */
- (NSArray<WKDLane *> *)lanesOfProcess:(NSXMLElement *)process;
- (NSArray<WKDNode *> *)topNodesOfProcess:(NSXMLElement *)process;
/* The pools other than the process's own. */
@property (nonatomic, readonly, copy) NSArray<WKDLane *> *otherPools;
/* Why a message flow cannot go from the source to the target -- each a
 * node or a pool -- or nil when it can: it goes between pools, out of what
 * sends and into what receives, and joins two ends not joined already but
 * by `except`. */
- (NSString *)refusalOfMessageFlowFrom:(WKDModelElement *)source to:(WKDModelElement *)target
                                except:(NSString *)flowId;
/* A lane or a pool, the process's or another's, by its id. */
- (WKDLane *)laneWithId:(NSString *)elementId;
/* The innermost lane listing the node; nil when none does. */
- (WKDLane *)laneOf:(WKDNode *)node;

/* A node without a shape. */
@property (nonatomic, readonly) BOOL needsLayout;
/* The union of every shape's bounds, pools' and lanes' too. */
@property (nonatomic, readonly) NSRect contentBounds;

/* What changed since the last write -- elements made, changed or deleted --
 * written into the carrier where it differs from what is there. An
 * unchanged model writes nothing. */
- (void)write;
@property (nonatomic, readonly) BOOL hasChanges;

@end
