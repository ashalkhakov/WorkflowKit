#import <Foundation/Foundation.h>
#import "WKDNotation.h"
#import "WKDTables.h"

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

@class WKDModel, WKDNode, WKDFlow, WKDLane, WKDProcess;

/*
 * Besides what is drawn, each element holds the settings the inspector
 * edits, as typed values (WKDSettings.h says where the XML keeps each): a
 * string, nil when it is not set, or a flag. They are set through the
 * editor, which records them for undo; the writer writes them.
 */
@interface WKDModelElement : NSObject
@property (nonatomic, readonly, weak) WKDModel *model;
@property (nonatomic, readonly, copy) NSString *elementId;
/* The carrier's element it was read from or written to. */
@property (nonatomic, readonly, strong) NSXMLElement *element;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *documentation;
/* A setting by its key; nil when it is not set. */
- (id)setting:(NSString *)key;
@end

/* A top-level definition of the document: a message or a signal, by its
 * name; an error or an escalation, by its name and code. Nodes and message
 * flows refer to it by id (messageRef, signalRef, errorRef, escalationRef). */
@interface WKDDefinition : WKDModelElement
/* Its local name: message, signal, error, escalation. */
@property (nonatomic, readonly, copy) NSString *kind;
/* An error's errorCode or an escalation's escalationCode. */
@property (nonatomic, readonly, copy) NSString *code;
@end

/* A process the document holds -- the first one, or a pool's -- with its
 * own settings. */
@interface WKDProcess : WKDModelElement
@property (nonatomic, readonly) BOOL isExecutable;
@property (nonatomic, readonly, copy) NSString *versionTag;
@property (nonatomic, readonly, copy) NSString *candidateStarterGroups;
@property (nonatomic, readonly, copy) NSString *candidateStarterUsers;
@property (nonatomic, readonly, copy) NSString *historyTimeToLive;
@property (nonatomic, readonly, copy) NSString *taskPriority;
@property (nonatomic, readonly, copy) NSArray<WKDListener *> *executionListeners;
/* The models and flows it imports. */
@property (nonatomic, readonly, copy) NSArray<WKDImport *> *imports;
/* Its lanes at the top: those its pool, if any, is divided into. */
@property (nonatomic, readonly, copy) NSArray<WKDLane *> *topLanes;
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
@property (nonatomic, readonly, weak) WKDProcess *process;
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

/* A user task's assignment and form (camunda:). */
@property (nonatomic, readonly, copy) NSString *assignee;
@property (nonatomic, readonly, copy) NSString *candidateUsers;
@property (nonatomic, readonly, copy) NSString *candidateGroups;
@property (nonatomic, readonly, copy) NSString *dueDate;
@property (nonatomic, readonly, copy) NSString *followUpDate;
@property (nonatomic, readonly, copy) NSString *priority;
@property (nonatomic, readonly, copy) NSString *formKey;
@property (nonatomic, readonly, copy) NSString *formHandlerClass;
/* How a service or send task runs: camunda:type ("external", with its
 * topic), a delegate class or expression. */
@property (nonatomic, readonly, copy) NSString *camundaType;
/* Which of them: external, class, expression, or the empty string. */
@property (nonatomic, readonly) NSString *implementation;
@property (nonatomic, readonly, copy) NSString *topic;
@property (nonatomic, readonly, copy) NSString *delegateClass;
@property (nonatomic, readonly, copy) NSString *delegateExpression;
@property (nonatomic, readonly, copy) NSString *taskPriority;
/* A business rule task's decision, as camunda: says it. */
@property (nonatomic, readonly, copy) NSString *decisionRef;
@property (nonatomic, readonly, copy) NSString *decisionRefBinding;
@property (nonatomic, readonly, copy) NSString *decisionRefVersion;
@property (nonatomic, readonly, copy) NSString *decisionRefVersionTag;
@property (nonatomic, readonly, copy) NSString *decisionRefTenantId;
@property (nonatomic, readonly, copy) NSString *resultVariable;
@property (nonatomic, readonly, copy) NSString *mapDecisionResult;
/* A call activity's process (calledElement) or case. */
@property (nonatomic, readonly, copy) NSString *calledElement;
@property (nonatomic, readonly, copy) NSString *calledElementBinding;
@property (nonatomic, readonly, copy) NSString *calledElementVersion;
@property (nonatomic, readonly, copy) NSString *calledElementVersionTag;
@property (nonatomic, readonly, copy) NSString *calledElementTenantId;
@property (nonatomic, readonly, copy) NSString *variableMappingClass;
@property (nonatomic, readonly, copy) NSString *variableMappingDelegateExpression;
@property (nonatomic, readonly, copy) NSString *caseRef;
@property (nonatomic, readonly, copy) NSString *caseBinding;
@property (nonatomic, readonly, copy) NSString *caseVersion;
@property (nonatomic, readonly, copy) NSString *caseTenantId;
/* A script task's service handler action. */
@property (nonatomic, readonly, copy) NSString *scriptAction;
/* A receive task that starts its process. */
@property (nonatomic, readonly) BOOL instantiate;
/* Its continuations and their retries. */
@property (nonatomic, readonly) BOOL asyncBefore;
@property (nonatomic, readonly) BOOL asyncAfter;
@property (nonatomic, readonly) BOOL exclusive;
@property (nonatomic, readonly, copy) NSString *retryTimeCycle;
/* A complex gateway's activation; an ad-hoc subprocess's ordering (nil:
 * parallel) and completion. */
@property (nonatomic, readonly, copy) NSString *activationCondition;
@property (nonatomic, readonly, copy) NSString *ordering;
@property (nonatomic, readonly) BOOL cancelRemainingInstances;
@property (nonatomic, readonly, copy) NSString *completionCondition;
/* A multi-instance loop's (with -loop): what it runs over, each
 * instance's variable, how many, when it is done, what it collects, the
 * events it throws, and its body's continuations. */
@property (nonatomic, readonly, copy) NSString *collection;
@property (nonatomic, readonly, copy) NSString *elementVariable;
@property (nonatomic, readonly, copy) NSString *loopCardinality;
@property (nonatomic, readonly, copy) NSString *instancesCompletion;
@property (nonatomic, readonly, copy) NSString *loopDataOutputRef;
@property (nonatomic, readonly, copy) NSString *outputElement;
@property (nonatomic, readonly, copy) NSString *behavior;
@property (nonatomic, readonly) BOOL bodyAsyncBefore;
@property (nonatomic, readonly) BOOL bodyAsyncAfter;
@property (nonatomic, readonly) BOOL bodyExclusive;
/* A standard loop's. */
@property (nonatomic, readonly, copy) NSString *loopCondition;
@property (nonatomic, readonly) BOOL testBefore;
@property (nonatomic, readonly, copy) NSString *loopMaximum;
/* A timer's kind -- timeDuration, timeDate, timeCycle -- and its text. */
@property (nonatomic, readonly, copy) NSString *timerKind;
@property (nonatomic, readonly, copy) NSString *timerValue;
/* What its event definition says: an error's code variable, a
 * condition's, a link's name, what a compensation throw compensates and
 * whether it waits. */
@property (nonatomic, readonly, copy) NSString *errorCodeVariable;
@property (nonatomic, readonly, copy) NSString *eventCondition;
@property (nonatomic, readonly, copy) NSString *variableName;
@property (nonatomic, readonly, copy) NSString *variableEvents;
@property (nonatomic, readonly, copy) NSString *linkName;
@property (nonatomic, readonly, copy) NSString *compensatedActivity;
@property (nonatomic, readonly) BOOL waitForCompletion;
/* The definitions it refers to, by id: a message task's or a message
 * event's message, an event's signal, error or escalation. */
@property (nonatomic, readonly, copy) NSString *messageRef;
@property (nonatomic, readonly, copy) NSString *signalRef;
@property (nonatomic, readonly, copy) NSString *errorRef;
@property (nonatomic, readonly, copy) NSString *escalationRef;
/* A data object reference's data object, by id: one beside it, which goes
 * when nothing refers to it. */
@property (nonatomic, readonly, copy) NSString *dataObjectRef;
/* Its tables: camunda:inputOutput, a delegate's fields, its listeners, a
 * call activity's in and out, a form's fields and business key field. */
@property (nonatomic, readonly, copy) NSArray<WKDParameter *> *inputParameters;
@property (nonatomic, readonly, copy) NSArray<WKDParameter *> *outputParameters;
@property (nonatomic, readonly, copy) NSArray<WKDField *> *fields;
@property (nonatomic, readonly, copy) NSArray<WKDListener *> *executionListeners;
@property (nonatomic, readonly, copy) NSArray<WKDListener *> *taskListeners;
@property (nonatomic, readonly, copy) NSArray<WKDCallVariable *> *inVariables;
@property (nonatomic, readonly, copy) NSArray<WKDCallVariable *> *outVariables;
@property (nonatomic, readonly, copy) NSArray<WKDFormField *> *formFields;
@property (nonatomic, readonly, copy) NSString *businessKeyField;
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
/* Of the type now, in an editor's step: what only its old type had -- a
 * user task's form, a gateway's default -- and what its old definition
 * held go, the rest stays. */
- (void)becomeType:(WKDNodeType *)type;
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
/* Its condition expression; nil for none. */
@property (nonatomic, readonly, copy) NSString *condition;
@property (nonatomic, readonly, copy) NSArray<WKDListener *> *executionListeners;
/* A message flow's message, by id. */
@property (nonatomic, readonly, copy) NSString *messageRef;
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
@interface WKDDataAssociation : WKDModelElement
/* The data object or store reference read, and the element reading it; or
 * the element writing, and the reference written. */
@property (nonatomic, readonly, weak) WKDNode *source;
@property (nonatomic, readonly, weak) WKDNode *target;
@property (nonatomic, readonly, copy) NSArray<NSValue *> *waypoints;
/* Whether the diagram draws it: an edge in the plane. */
@property (nonatomic, readonly) BOOL isDrawn;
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
@property (nonatomic, readonly, weak) WKDProcess *process;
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
@property (nonatomic, readonly, strong) WKDProcess *process;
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
/* The id of the model's definition of the kind -- message, signal,
 * error, escalation -- whose name (key "name") or code (any other key:
 * errorCode, escalationCode) is the value; nil when there is none. */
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

/* Every process, the first one (process) first: those the
 * collaboration's pools name; and one by its id. */
@property (nonatomic, readonly, copy) NSArray<WKDProcess *> *processList;
- (WKDProcess *)processWithId:(NSString *)elementId;
/* Its messages, signals, errors and escalations, in document order. */
@property (nonatomic, readonly, copy) NSArray<WKDDefinition *> *definitionList;
- (WKDDefinition *)definitionWithId:(NSString *)elementId;
/* Whether an element of the model, or of its document, has the id. */
- (BOOL)takesId:(NSString *)elementId;
/* The collaboration's id; nil when there is none. */
@property (nonatomic, readonly, copy) NSString *collaborationId;
/* Its participants, in document order. */
@property (nonatomic, readonly, copy) NSArray<WKDLane *> *pools;
/* The process's pool; nil when no collaboration names it. */
@property (nonatomic, readonly) WKDLane *pool;
/* The pool of that process; nil when none names it. */
- (WKDLane *)poolOfProcess:(WKDProcess *)process;
/* Every process's lanes, each before those dividing it, in document order. */
@property (nonatomic, readonly, copy) NSArray<WKDLane *> *lanes;
@property (nonatomic, readonly, copy) NSArray<WKDLane *> *leafLanes;
/* One process's lanes, and its top-level nodes, boundary events aside. */
- (NSArray<WKDLane *> *)lanesOfProcess:(WKDProcess *)process;
- (NSArray<WKDNode *> *)topNodesOfProcess:(WKDProcess *)process;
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
