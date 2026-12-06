#import <Foundation/Foundation.h>

@class WFTask;
@class WFCommandContext;
@class WFExecutionEntity;

/*
 * What a task does once a path has entered it: one behaviour for each way
 * a task works -- done at once (manual and plain tasks), waiting for a
 * message (receive), evaluating its decision (business rule), running its
 * delegate, waiting for a person (user), or waiting for a worker (an
 * external task under its topic) -- made for the task, working through the
 * command.
 */
@interface WFTaskBehaviour : NSObject

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)behaviourOf:(WFTask *)task command:(WFCommandContext *)command;

- (void)execute:(WFExecutionEntity *)execution;

@end
