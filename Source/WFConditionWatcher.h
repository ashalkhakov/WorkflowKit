#import <Foundation/Foundation.h>

@class WFCommandContext;
@class WFEvent;
@class WFExecutionEntity;
@class WFVariableEntity;

/*
 * Conditional events, for one command: they wait for their condition, and
 * the variables they see are watched. The variables a command changes are
 * gathered while an operation runs; once it is done, each conditional
 * event waiting where a changed variable is visible looks again, and fires
 * if its condition holds.
 */
@interface WFConditionWatcher : NSObject

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithCommand:(WFCommandContext *)command;

/* Whether the event's condition holds over the variables visible there.
 * A condition that cannot be evaluated fails the command. */
- (BOOL)conditionOf:(WFEvent *)event holdsOn:(WFExecutionEntity *)execution;
/* A boundary event, an event subprocess's start or an event after an
 * event-based gateway starts waiting for its condition: it may hold
 * already, which is seen once what armed it is done. */
- (void)waitFor:(WFEvent *)event on:(WFExecutionEntity *)execution;
/* A variable was created, updated or deleted (the change). */
- (void)variable:(WFVariableEntity *)variable changedBy:(NSString *)change;

@end
