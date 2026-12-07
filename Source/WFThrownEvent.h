#import <Foundation/Foundation.h>
#import "WFFlowElements.h"

@class WFCommandContext;
@class WFExecutionEntity;

/*
 * A thrown error or escalation, with its code. It travels outward through
 * the scopes around the thrower -- the activity's own, if it has boundary
 * events, then each enclosing subprocess, then, out of a called instance,
 * the call activity and the scopes around it. At each scope its event
 * subprocesses catch it first, inside the boundary events of the activity
 * around the scope -- unless it comes out of one of them.
 */
@interface WFThrownEvent : NSObject

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)throwing:(WFEventTrigger)trigger code:(NSString *)code command:(WFCommandContext *)command;

/* Whatever catches it first takes it; NO when nothing does. */
- (BOOL)propagateFrom:(WFExecutionEntity *)execution;
/* Thrown by a multi-instance body: the activity's boundary event catches
 * it, else it goes on from the body's scope. */
- (void)propagateFromBody:(WFExecutionEntity *)body of:(WFFlowNode *)node;

@end
