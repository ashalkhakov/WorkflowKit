#import <Foundation/Foundation.h>

@class WFCallActivity;
@class WFCommandContext;
@class WFExecutionEntity;

/*
 * What a call activity does: it starts an instance of the process, or the
 * case, it calls, its inputs mapped, and waits; when the called instance
 * ends, the outputs come back and the activity is left.
 */
@interface WFCallActivityBehaviour : NSObject

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)behaviourOf:(WFCallActivity *)call command:(WFCommandContext *)command;

- (void)execute:(WFExecutionEntity *)execution;
/* The called instance has ended with those variables: they come back to
 * the caller, which leaves its call activity. */
+ (void)returnFrom:(NSDictionary *)calledVariables
                to:(WFExecutionEntity *)caller
           command:(WFCommandContext *)command;

@end
