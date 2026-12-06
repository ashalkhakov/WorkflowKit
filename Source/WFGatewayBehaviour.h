#import <Foundation/Foundation.h>

@class WFGateway;
@class WFProcessDefinition;
@class WFCommandContext;
@class WFExecutionEntity;

/*
 * What a gateway does with the paths that reach it: one behaviour for
 * each kind -- exclusive, parallel, inclusive, complex, event-based --
 * made for the gateway in its scope, working through the command.
 */
@interface WFGatewayBehaviour : NSObject

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)behaviourOf:(WFGateway *)gateway
                      scope:(WFProcessDefinition *)scope
                    command:(WFCommandContext *)command;

/* A path has reached the gateway. */
- (void)arrive:(WFExecutionEntity *)execution;
/* The path leaves by the gateway's choice of flows, its end listeners
 * done: after a join, or in an asyncAfter job. */
- (void)departNow:(WFExecutionEntity *)execution;

/* One path fewer at the level may be what a gateway's join there waits
 * for: those that wait for what can still reach them look again. */
+ (void)retryJoinsAt:(WFExecutionEntity *)level command:(WFCommandContext *)command;

@end
