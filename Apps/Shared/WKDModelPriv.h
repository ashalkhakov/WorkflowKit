#import "WKDModel.h"
#import "WKDJournal.h"
#import "WKDSettings.h"

/* Where the line from the rectangle's centre towards the point leaves it. */
NSPoint WKDEdgeTowards(NSRect rect, NSPoint point);

/*
 * The model as the reader, the writer and the editors see it: values set
 * through here mark the element changed, for the writer; links are kept
 * both ways by the setters that make them. Settings (WKDSettings.h) are
 * set by key, through -setValue:forKey:.
 */

@interface WKDModelElement () <WKDJournalElement>
@property (nonatomic, readwrite, weak) WKDModel *model;
@property (nonatomic, readwrite, copy) NSString *elementId;
@property (nonatomic, readwrite, strong) NSXMLElement *element;
@property (nonatomic, readwrite, copy) NSString *name;
/* The diagram element that shows it: a BPMNShape or a BPMNEdge; nil when
 * the diagram has none. */
@property (nonatomic, strong) NSXMLElement *diagramElement;
/* Where its carrier element and its diagram element were when it left the
 * model, for undo to put them back. */
@property (nonatomic, weak) NSXMLElement *carrierParent;
@property (nonatomic) NSUInteger carrierIndex;
@property (nonatomic, weak) NSXMLElement *diagramParent;
@property (nonatomic) NSUInteger diagramIndex;
/* A pasted element's: the document its carrier and its diagram element
 * come from, to be adopted into this one where they go (carrierParent,
 * diagramParent) as it is written. */
@property (nonatomic, strong) NSXMLDocument *carrierFrom;
@property (nonatomic, strong) NSXMLDocument *diagramFrom;
/* Marked for the writer: its values are written at the next -write. */
- (void)changed;
/* Before its values or links change: recorded in the model's journal when
 * a step is being recorded, and marked for the writer. */
- (void)willChange;
/* A setting changed, recorded for undo: an empty string is none. What
 * goes with it is the element's to decide: a node's called process
 * forgets its case and the other way round, and its implementation
 * (external, class, expression, none) keeps only what that one says. */
- (void)setSetting:(NSString *)key to:(id)value;
/* Its values and links, for the journal; and put back. */
- (NSDictionary *)journalState;
- (void)restoreJournalState:(NSDictionary *)state;
@end

@interface WKDNode ()
@property (nonatomic, readwrite, copy) NSString *type;
@property (nonatomic, readwrite) WKDShapeKind kind;
@property (nonatomic, readwrite) NSRect bounds;
@property (nonatomic, readwrite) BOOL hasBounds;
@property (nonatomic, readwrite) NSRect labelBounds;
@property (nonatomic, readwrite, copy) NSString *eventDefinition;
@property (nonatomic, readwrite, copy) NSString *eventMarker;
@property (nonatomic, readwrite) BOOL interrupting;
@property (nonatomic, readwrite) BOOL eventSubProcess;
@property (nonatomic, readwrite, copy) NSString *loop;
@property (nonatomic, readwrite, copy) NSString *dataState;
@property (nonatomic, readwrite, weak) WKDNode *parent;
@property (nonatomic, readwrite, weak) WKDProcess *process;
@property (nonatomic, readwrite, weak) WKDNode *host;
@property (nonatomic, readwrite, weak) WKDFlow *defaultFlow;
@property (nonatomic, readwrite, weak) WKDLane *lane;
@property (nonatomic, strong) NSMutableArray<WKDNode *> *childList;
@property (nonatomic, strong) NSMutableArray<WKDNode *> *attachedList;
@property (nonatomic, strong) NSMutableArray<WKDFlow *> *incomingList;
@property (nonatomic, strong) NSMutableArray<WKDFlow *> *outgoingList;
/* Its flows changed since the last write: its incoming and outgoing are
 * written even in a document that lists none. */
@property (nonatomic) BOOL flowsChanged;
/* The writer's: what its carrier had of each type it left -- the
 * attributes, and what went with the type -- keyed by type and event
 * definition, to be given back when it is of that type again. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *leftOfType;
@end

@interface WKDFlow ()
@property (nonatomic, readwrite, weak) WKDNode *source;
@property (nonatomic, readwrite, weak) WKDNode *target;
@property (nonatomic, readwrite, weak) WKDLane *sourcePool;
@property (nonatomic, readwrite, weak) WKDLane *targetPool;
@property (nonatomic, readwrite) BOOL isAssociation;
@property (nonatomic, readwrite) BOOL isMessageFlow;
@property (nonatomic, readwrite, copy) NSArray<NSValue *> *waypoints;
@property (nonatomic, readwrite) NSRect labelBounds;
@end

@interface WKDLane ()
@property (nonatomic, readwrite) NSRect bounds;
@property (nonatomic, readwrite) BOOL hasBounds;
@property (nonatomic, readwrite) BOOL isPool;
@property (nonatomic, readwrite, weak) WKDProcess *process;
@property (nonatomic, readwrite) BOOL horizontal;
@property (nonatomic, readwrite, weak) WKDLane *parent;
@property (nonatomic, readwrite) NSUInteger depth;
@property (nonatomic, readwrite, copy) NSArray<WKDLane *> *children;
@property (nonatomic, strong) NSMutableArray<WKDNode *> *nodeList;
/* What it lists that is not a node of the process, kept as read. */
@property (nonatomic, copy) NSArray<NSString *> *otherIds;
@end

@interface WKDProcess ()
@property (nonatomic, readwrite, copy) NSArray<WKDLane *> *topLanes;
@end

@interface WKDDefinition ()
@property (nonatomic, readwrite, copy) NSString *kind;
@end

@interface WKDModel () <WKDJournalModel>
@property (nonatomic, readwrite, strong) NSXMLDocument *document;
@property (nonatomic, readwrite, strong) WKDProcess *process;
@property (nonatomic, readwrite, strong) NSXMLElement *plane;
@property (nonatomic, readwrite, copy) NSString *collaborationId;
/* The writer's: the collaboration's element after it left the document
 * with its last pool, to go back with it. */
@property (nonatomic, strong) NSXMLElement *collaborationCarrier;
@property (nonatomic, readwrite, copy) NSArray<WKDLane *> *pools;
@property (nonatomic, readwrite, copy) NSArray<WKDLane *> *lanes;
@property (nonatomic, strong) NSMutableArray<WKDNode *> *nodeList;
@property (nonatomic, strong) NSMutableArray<WKDFlow *> *flowList;
@property (nonatomic, strong) NSMutableDictionary<NSString *, WKDNode *> *nodesById;
@property (nonatomic, strong) NSMutableDictionary<NSString *, WKDFlow *> *flowsById;
@property (nonatomic, strong) NSMutableDictionary<NSString *, WKDLane *> *lanesById;
@property (nonatomic, readwrite, copy) NSArray<WKDProcess *> *processList;
@property (nonatomic, strong) NSMutableDictionary<NSString *, WKDProcess *> *processesById;
@property (nonatomic, readwrite, copy) NSArray<WKDDefinition *> *definitionList;
@property (nonatomic, strong) NSMutableArray<WKDDataAssociation *> *associationList;
/* Elements to write: changed or made since the last write, and deleted. */
@property (nonatomic, strong) NSHashTable<WKDModelElement *> *changedElements;
@property (nonatomic, strong) NSMutableArray<WKDModelElement *> *deletedElements;
/* While writing: the ids of what leaves the carrier now. References to
 * them go too; references to ids the model never knew stay. */
@property (nonatomic, strong) NSSet<NSString *> *leavingIds;

/* Every element marked changed: for the check that writing what the model
 * holds changes nothing in a carrier it was read from. */
- (void)markEverythingChanged;

/* The model's journal: an editor operation's steps for undo. */
@property (nonatomic, readonly, strong) WKDJournal *journal;
/* The model's lists, for the journal; and put back. */
- (NSDictionary *)journalState;
- (void)restoreJournalState:(NSDictionary *)state;
/* Whether the element is in the model now. */
- (BOOL)containsElement:(WKDModelElement *)element;

/* Elements made and removed. A node of the type in the container (nil: the
 * top level of the process, or of the first process), with no carrier
 * element until the writer makes it; a flow between two nodes; a message
 * flow between nodes or pools (the other end nil); an element removed
 * with its links -- a node's flows and boundary events go with it, as do
 * what it contains. */
- (WKDNode *)makeNodeOfType:(NSString *)type elementId:(NSString *)elementId in:(WKDNode *)container;
- (WKDNode *)makeNodeOfType:(NSString *)type elementId:(NSString *)elementId in:(WKDNode *)container
                    process:(WKDProcess *)process;
- (WKDFlow *)makeFlowFrom:(WKDNode *)source to:(WKDNode *)target elementId:(NSString *)elementId
              association:(BOOL)association;
- (WKDFlow *)makeMessageFlowFrom:(WKDNode *)source pool:(WKDLane *)sourcePool
                              to:(WKDNode *)target pool:(WKDLane *)targetPool elementId:(NSString *)elementId;
- (void)removeNode:(WKDNode *)node;
/* The element under another id, which no element has. */
- (void)renameElement:(WKDModelElement *)element to:(NSString *)elementId;
- (void)removeFlow:(WKDFlow *)flow;
/* A data association, written in the XML with its edge, journalled: a
 * data input association on the node reading (its target a placeholder
 * property of the node's, as Camunda Modeler writes it), or a data output
 * association on the node writing. Removed, its placeholder goes too. Its
 * edge drawn straight between its ends' shapes. */
- (WKDDataAssociation *)makeDataAssociationFrom:(WKDNode *)source to:(WKDNode *)target elementId:(NSString *)elementId
                     propertyId:(NSString *)propertyId;
- (void)removeDataAssociation:(WKDDataAssociation *)association;
- (void)rerouteDataAssociation:(WKDDataAssociation *)association;

/* Links, both ways. */
- (void)setSource:(WKDNode *)source ofFlow:(WKDFlow *)flow;
- (void)setTarget:(WKDNode *)target ofFlow:(WKDFlow *)flow;
- (void)setHost:(WKDNode *)host ofNode:(WKDNode *)node;
- (void)setDefaultFlow:(WKDFlow *)flow ofNode:(WKDNode *)node;
/* A new definition, in the model and to be written. */
/* What another model read from a pasted fragment holds -- its nodes, their
 * flows and data associations, their definitions -- made this model's, in
 * the process: its top nodes and flows in the process, its shapes and
 * edges in the plane. */
- (void)takeElementsOf:(WKDModel *)pasted into:(WKDProcess *)process;
/* Pools, lanes and processes made and removed. A process, executable; a
 * pool of the process (nil: a black box), in the collaboration, which is
 * made with the id given when there is none; a lane in the process, at
 * the index in its parent's lanes (nil parent: the process's top lanes),
 * listing nothing. Removed, a lane takes the lanes dividing it, its nodes
 * listed by the lanes round it still; a pool takes its process's lanes,
 * and its process, nodes and all, unless it is the model's own; the
 * collaboration goes with its last pool, and the message flows with what
 * they join. */
- (WKDProcess *)addProcessWithId:(NSString *)elementId;
- (WKDLane *)addPoolWithId:(NSString *)elementId name:(NSString *)name process:(WKDProcess *)process
             collaborationId:(NSString *)collaborationId;
- (WKDLane *)addLaneWithId:(NSString *)elementId to:(WKDProcess *)process parent:(WKDLane *)parent
                   atIndex:(NSUInteger)index;
- (void)removeLane:(WKDLane *)lane;
- (void)removePool:(WKDLane *)pool;
/* The lane's nodes, the given ones and what it lists that names none;
 * each node's lane the innermost listing it. */
- (void)setNodes:(NSArray<WKDNode *> *)nodes others:(NSArray<NSString *> *)others ofLane:(WKDLane *)lane;
/* A lane's or a pool's place and orientation. */
- (void)setBounds:(NSRect)bounds ofLane:(WKDLane *)lane;
- (WKDDefinition *)addDefinitionOf:(NSString *)kind elementId:(NSString *)elementId name:(NSString *)name code:(NSString *)code;
@end

@interface WKDDataAssociation ()
@property (nonatomic, readwrite, weak) WKDNode *source;
@property (nonatomic, readwrite, weak) WKDNode *target;
@property (nonatomic, readwrite, copy) NSArray<NSValue *> *waypoints;
@property (nonatomic, readwrite) BOOL isDrawn;
/* An input's: the placeholder property of its node it targets. */
@property (nonatomic, copy) NSString *propertyId;
@end

/* WKDBpmnReader.m: the carrier read into the model. */
@interface WKDModel (WKDReading)
- (BOOL)readDocument:(NSXMLDocument *)document;
@end

@interface WKDModel (WKDReadingAgain)
- (void)readDocumentAgain:(NSXMLDocument *)document;
@end

/* WKDModelCheck.m: how the model differs from another, read afresh: nil
 * when they agree element for element -- ids, values and links. */
@interface WKDModel (WKDChecking)
- (NSString *)disagreementWith:(WKDModel *)other;
@end

/* WKDBpmnWriter.m: the model's changes written into the carrier. */
@interface WKDModel (WKDWriting)
/* The plane that shows the collaboration, or the process when there is
 * none, made when the document has none. */
- (NSXMLElement *)ensurePlane;
- (void)writeChanges;
/* Whether an element of the document, as last written, has the id. */
- (BOOL)documentHasId:(NSString *)elementId;
@end
