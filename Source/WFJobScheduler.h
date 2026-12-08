#import <Foundation/Foundation.h>

@class WFCommandContext;
@class WFEvent;
@class WFFlowNode;
@class WFExecutionEntity;
@class WFJobEntity;
@class WFTimer;
@class WFCaseExecutionEntity;

/*
 * The command's jobs: it makes them -- async continuations, timers, a
 * timer start's next firing -- each with the attempts its node's retry
 * cycle gives, and tells the engine of each once the command commits;
 * and it runs one that is due, doing what it was for.
 */
@interface WFJobScheduler : NSObject

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithCommand:(WFCommandContext *)command;

/* A job of that type on the node for the execution, exclusive as the
 * node is. */
- (WFJobEntity *)job:(NSString *)type
          execution:(WFExecutionEntity *)execution
               node:(WFFlowNode *)node
                due:(NSDate *)due;
- (WFJobEntity *)job:(NSString *)type
          execution:(WFExecutionEntity *)execution
               node:(WFFlowNode *)node
                due:(NSDate *)due
          exclusive:(BOOL)exclusive;
/* The event's timer on the execution: its expression is evaluated now,
 * over the variables visible there. */
- (void)timerFor:(WFEvent *)event on:(WFExecutionEntity *)execution;
/* A case timer event listener's timer on its execution, over the case's
 * variables: a duration from now, or a date. */
- (void)caseTimer:(WFTimer *)timer
              for:(WFCaseExecutionEntity *)execution
        variables:(NSDictionary *)variables;

/* Deletes the job and does what it was for: triggers its timer event,
 * starts an instance for a timer start event, continues an async
 * continuation, or has a case's timer event listener occur. */
- (void)run:(WFJobEntity *)job;

@end
