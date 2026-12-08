#import <CoreData/CoreData.h>

/* What WFExecution's generated properties name. */
@class WFEventSubscriptionEntity, WFExternalTaskEntity, WFIncidentEntity, WFJobEntity, WFTaskEntity, WFVariableEntity;

/*
 * One path of the execution tree. A process instance is its root; one
 * started by a call activity has superProcessInstanceId and
 * superExecution, the execution at the call activity, whose
 * subProcessInstance it is. A multi-instance body's activity is the
 * multi-instance activity, its children the instances; a compensation
 * execution runs one handler for the throw its parent waits at. An event
 * scope is a completed subprocess's scope execution kept, out of the tree,
 * for its compensation event subprocess: no parent, its variables as the
 * subprocess left them, the compensations waiting in it; it hangs off the
 * scope execution where the subprocess's compensation waits
 * (eventScopeParent), and goes with it.
 * lockRevision is bumped to make concurrent commands on a scope conflict.
 * A path waiting at a complex gateway has the flow it came by,
 * transitionId; the paths the gateway took when it activated stay there,
 * inactive and hasJoined, as its record of the flows that gave a token,
 * until it resets.
 */
@interface WFExecutionEntity : NSManagedObject
- (BOOL)isProcessInstance;
- (WFExecutionEntity *)processInstance;
/* This execution if it is a scope, else the nearest scope above it. */
- (WFExecutionEntity *)scopeExecution;
- (NSArray<WFExecutionEntity *> *)concurrentChildren;
- (WFVariableEntity *)localVariableNamed:(NSString *)name;
/* Its own variables' values, by name; NSNull for null. */
- (NSDictionary<NSString *, id> *)localVariables;
/* This execution and every one under it, those gone left out. */
- (NSArray<WFExecutionEntity *> *)subtree;
/* The execution under this one that holds the activity instance: the
 * topmost of those that carry its id -- a scope activity's host, not its
 * inner scope. */
- (WFExecutionEntity *)executionOfActivityInstance:(NSString *)activityInstanceId;
/* Whether this execution, or one above it, is that activity instance. */
- (BOOL)isUnderActivityInstance:(NSString *)activityInstanceId;
/* Whether the event still waits on it: a subscription or a timer of the
 * event's. */
- (BOOL)isWaitingFor:(NSString *)activityId;
/* Whether it is one instance of the multi-instance activity: a scope
 * under the activity's body. */
- (BOOL)isInstanceOf:(NSString *)activityId;
/* Its event subscriptions of that type, newest first. */
- (NSArray<WFEventSubscriptionEntity *> *)subscriptionsOfType:(NSString *)eventType;
/* The event scope with that id, kept on this execution or one above it. */
- (WFExecutionEntity *)eventScopeWithId:(NSString *)executionId;
@end
