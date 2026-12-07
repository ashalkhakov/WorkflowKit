#import <Foundation/Foundation.h>

@class WFCommandContext;
@class WFEvent;
@class WFSubProcess;
@class WFExecutionEntity;

/*
 * What a subprocess does with its inside, in the scope execution under
 * its host path: one behaviour for each kind -- embedded (a transaction
 * too), ad-hoc, event subprocess -- made for the subprocess, working
 * through the command.
 */
@interface WFSubProcessBehaviour : NSObject

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)behaviourOf:(WFSubProcess *)node command:(WFCommandContext *)command;

/* Its inside begins on its scope execution: data objects become
 * variables, event subprocesses' starts wait, and an ad-hoc one's free
 * catch events. */
- (void)begin:(WFExecutionEntity *)inner;
/* It begins and runs from its start event; an ad-hoc one waits for its
 * activities to be started. */
- (void)start:(WFExecutionEntity *)inner;

@end

@interface WFAdHocSubProcessBehaviour : WFSubProcessBehaviour

/* The behaviour of the ad-hoc subprocess whose scope execution (or one
 * instance's) this is; nil for any other execution. */
+ (instancetype)of:(WFExecutionEntity *)scope command:(WFCommandContext *)command;

/* Whether it completes now: it was told to, its condition holds over its
 * variables, or something interrupted it. Then the paths still in it are
 * canceled, if it says so; else it completes once they have ended. */
- (BOOL)completes:(WFExecutionEntity *)scope;
/* An activity in it has completed on the path: whether it completes, so
 * that the path goes no further. */
- (BOOL)completesAfter:(WFExecutionEntity *)path;
/* The activities that can be started in it now. */
- (NSArray<NSString *> *)enabledActivitiesIn:(WFExecutionEntity *)scope;
/* Starts one of its enabled activities on a path of its own with the
 * variables; NO, with the command failed, when it cannot. */
- (BOOL)startActivity:(NSString *)activityId in:(WFExecutionEntity *)scope variables:(NSDictionary *)variables;
/* It is told to complete: it does now, or once its paths have ended. */
- (void)complete:(WFExecutionEntity *)scope;

@end

@interface WFEventSubProcessBehaviour : WFSubProcessBehaviour

/* Its start event fired on the scope execution around it: an
 * interrupting one stops everything else there and runs in its place;
 * another runs beside the scope's other paths. */
- (void)triggeredOn:(WFExecutionEntity *)scopeExecution;

@end
