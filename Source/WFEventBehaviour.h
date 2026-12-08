#import <Foundation/Foundation.h>

@class WFEvent;
@class WFCommandContext;
@class WFExecutionEntity;
@class WFEventSubscriptionEntity;

/*
 * What an event does: one behaviour for each kind -- start, intermediate
 * throw, end, intermediate catch, boundary -- made for the event, working
 * through the command. A path entering it is executed; what it waits for
 * coming (a message, a signal, a timer, a condition) is triggered, what
 * came with it already set.
 */
@interface WFEventBehaviour : NSObject

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)behaviourOf:(WFEvent *)event command:(WFCommandContext *)command;

- (void)execute:(WFExecutionEntity *)execution;
- (void)triggeredOn:(WFExecutionEntity *)execution subscription:(WFEventSubscriptionEntity *)subscription;

@end
