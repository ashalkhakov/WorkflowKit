#import <Foundation/Foundation.h>

@class WFCommandContext;
@class WFEvent;
@class WFFlowNode;
@class WFExecutionEntity;

/*
 * The command's compensation: it keeps, for each completed activity with
 * a compensation handler, a compensation that waits in the activity's
 * scope; it moves those of a completed subprocess out to the scope around
 * it, or keeps the subprocess's scope execution -- or a called instance --
 * as an event scope for its compensation event subprocess; and when
 * compensation is thrown, or a transaction canceled, it runs the handlers
 * one after another, newest first.
 */
@interface WFCompensation : NSObject

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithCommand:(WFCommandContext *)command;

/* The activity completed: with a compensation handler, its compensation
 * now waits on its scope. */
- (void)activityCompleted:(WFFlowNode *)node execution:(WFExecutionEntity *)execution;
/* The subprocess on the host completed in its scope execution: YES when
 * that stays, out of the tree, as an event scope for the subprocess's
 * compensation event subprocess; NO when it can go, the compensations in
 * it moved to the scope around the subprocess. */
- (BOOL)subProcess:(WFFlowNode *)node completed:(WFExecutionEntity *)inner host:(WFExecutionEntity *)host;
/* A called instance completed: YES when its root stays as an event scope
 * of the call activity in the calling instance, to be compensated; NO
 * when it can go. */
- (BOOL)keepCalledInstance:(WFExecutionEntity *)root for:(WFExecutionEntity *)caller;

/* A compensation throw or end event: the handlers of the completed
 * activities in its scope -- the one it names, or all -- run. */
- (void)throw:(WFEvent *)event execution:(WFExecutionEntity *)execution;
/* One handler has run in its scope execution: the next one runs. */
- (void)handlerEnded:(WFExecutionEntity *)scopeExecution;

/* A cancel end event cancels the transaction it is in. */
- (void)cancelTransaction:(WFEvent *)event execution:(WFExecutionEntity *)execution;
/* The path at the transaction's cancel boundary event runs the
 * compensation queued on it, and then leaves through the boundary. */
- (void)compensateTransaction:(WFEvent *)boundary on:(WFExecutionEntity *)path;

@end
