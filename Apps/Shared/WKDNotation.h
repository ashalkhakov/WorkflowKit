#import <Foundation/Foundation.h>

/* What BPMN's notation says of its elements' kinds and where their names
 * and bands go, whatever holds them. */

typedef NS_ENUM(NSInteger, WKDShapeKind) {
	WKDShapeEvent,
	WKDShapeActivity,
	WKDShapeGateway,
	/* An artifact with a shape of its own: an annotation, a data object. */
	WKDShapeArtifact,
};

/* Where a node's name goes when the diagram does not say: under an event,
 * a gateway, a data object or a data store; NSZeroRect for a node that
 * holds its name inside. */
NSRect WKDNodeLabelRect(NSString *type, NSRect rect);
/* Where a flow's name goes when the diagram does not say: over the middle
 * of its middle segment. */
NSRect WKDFlowLabelRect(NSArray<NSValue *> *points);

/* How wide a pool's or a lane's band is: where its name is. */
extern const double WKDLaneBandWidth;
/* The band of a pool or a lane in the rectangle: down its left side, or
 * along its top when it is not drawn horizontally. */
NSRect WKDLaneBandRect(NSRect rect, BOOL horizontal);
/* Where a pool's or a lane's name is: its band, or a black-box pool's
 * whole rectangle. */
NSRect WKDLaneNameRect(NSRect rect, BOOL horizontal, BOOL blackBox);

/*
 * A BPMN element by its local name -- startEvent, userTask, transaction --
 * and what the notation and the engine say of all elements of it: its
 * kind, whether it is a shape and whether it holds others, its size
 * when first drawn, what to call it, what only it has, and whether it
 * holds a form or evaluates a decision.
 */
@interface WKDElementType : NSObject
/* The type of the name; a name the designer does not know is an artifact
 * but no shape. */
+ (WKDElementType *)named:(NSString *)name;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly) WKDShapeKind kind;
/* One of the shapes a diagram has: a flow node or an artifact. */
@property (nonatomic, readonly) BOOL isNode;
/* A subprocess, transaction or ad-hoc subprocess: a node others are in. */
@property (nonatomic, readonly) BOOL isContainer;
@property (nonatomic, readonly, copy) NSString *title;
/* How the ids of new elements of it begin: Event, Gateway, Activity. */
@property (nonatomic, readonly, copy) NSString *idPrefix;
@property (nonatomic, readonly) NSSize defaultSize;
/* Its attributes (camunda's by local name, qualified as camunda:) and
 * camunda extension elements that no other type has: what goes when a node
 * changes to another type. */
@property (nonatomic, readonly, copy) NSArray<NSString *> *ownAttributes;
@property (nonatomic, readonly, copy) NSArray<NSString *> *ownExtensions;
/* A user task's form, or a start event's. */
@property (nonatomic, readonly) BOOL holdsForm;
/* A business rule task's decision. */
@property (nonatomic, readonly) BOOL evaluatesDecision;
@end

/* A type a node can have: its element's, with its event's definition (nil
 * for none), and what to call it. */
@interface WKDNodeType : NSObject
@property (nonatomic, readonly, copy) NSString *type;
@property (nonatomic, readonly, copy) NSString *eventDefinition;
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, readonly) WKDElementType *elementType;
+ (instancetype)type:(NSString *)type eventDefinition:(NSString *)eventDefinition title:(NSString *)title;
/* Titled as the notation calls it: Timer Start Event, User Task. */
+ (instancetype)type:(NSString *)type eventDefinition:(NSString *)eventDefinition;
/* What a palette offers to draw, the common first. */
+ (NSArray<WKDNodeType *> *)paletteTypes;
@end
