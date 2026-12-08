#import <Foundation/Foundation.h>

@class WFCommandContext;
@class WFFlowNode;
@class WFExecutionEntity;
@class WFEventSubscriptionEntity;

/*
 * Messages, for one command: who a message reaches, delivering it, and
 * sending one along the message flows of its sender's collaboration.
 *
 * A waiting instance is reached when it is the one named, has the
 * business key and the variables asked for, and has the values the
 * message gives its conversations' correlation properties (the root
 * variables named for them). A start subscription is reached when no
 * running instance was asked for.
 */
@interface WFMessageCorrelation : NSObject

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithCommand:(WFCommandContext *)command;

/* Waiting subscriptions in the order they were made, and start
 * subscriptions unless processInstanceId or correlationKeys name a
 * running instance. tenants as WFTenantPredicate takes them. */
- (NSArray<WFEventSubscriptionEntity *> *)recipientsOf:(NSString *)messageName
                                           businessKey:(NSString *)businessKey
                                       correlationKeys:(NSDictionary *)correlationKeys
                                     processInstanceId:(NSString *)processInstanceId
                                               tenants:(NSArray *)tenants
                                               payload:(NSDictionary *)payload;
/* Delivers the message to a waiting subscription, or starts an instance
 * on a start subscription with the business key. The instance keeps what
 * the message gives its correlation properties. Answers the instance's
 * id; nil, with the command failed, when it cannot. */
- (NSString *)deliver:(NSString *)messageName
                   to:(WFEventSubscriptionEntity *)subscription
          businessKey:(NSString *)businessKey
              payload:(NSDictionary *)payload;
/* The node sends the message: its instance keeps what the message gives
 * its correlation properties, the message goes along each message flow
 * from the node to the one instance waiting for it there -- by the
 * correlation properties, else by the sender's business key -- or, with
 * none waiting, to a new instance on its message start; and the engine's
 * delegate hears of it once the command commits. No receiver, or more
 * than one, fails the command. */
- (void)send:(NSString *)messageName
        from:(WFFlowNode *)node
     payload:(NSDictionary *)payload
   execution:(WFExecutionEntity *)execution;

@end
