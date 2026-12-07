#import <Foundation/Foundation.h>

@class WFFlowNode;
@class WFCommandContext;
@class WFExecutionEntity;

/*
 * What a multi-instance activity does around the activity it repeats: its
 * body holds the instances, their counts and the output collection, and
 * decides when another instance starts and when the activity is done. One
 * behaviour for a collection or cardinality (parallel or sequential), one
 * for a standard loop. Each instance runs the activity as it would run
 * once, less the boundary events, which are the body's.
 */
@interface WFMultiInstanceBehaviour : NSObject

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)behaviourOf:(WFFlowNode *)node command:(WFCommandContext *)command;

/* The path arrives at the activity: the body starts, with the activity's
 * boundary events on it, and its first instances. */
- (void)enter:(WFExecutionEntity *)execution;
/* One instance starts the activity. */
- (void)startInstance:(WFExecutionEntity *)instance;
/* An instance has finished: the body counts it, throws what the behavior
 * says, and starts another or ends. */
- (void)instanceCompleted:(WFExecutionEntity *)instance;

/* An instance was removed from the body by something else: one fewer is
 * active. */
+ (void)instanceRemovedFrom:(WFExecutionEntity *)body command:(WFCommandContext *)command;

@end
