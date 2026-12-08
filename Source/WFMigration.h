#import <Foundation/Foundation.h>

@class WFProcessDefinition;
@class WFFlowNode;
@class WFCommandContext;
@class WFExecutionEntity;

/*
 * A migration plan resolved against its two definitions: which target
 * activity each source activity becomes, and whether its event trigger
 * changes with it. It decides whether the plan holds and whether an
 * instance can move, and moves one in a command.
 */
@interface WFMigration : NSObject

@property (nonatomic, readonly, strong) WFProcessDefinition *source;
@property (nonatomic, readonly, strong) WFProcessDefinition *target;

- (instancetype)init NS_UNAVAILABLE;
/* The mappings -- each a dictionary of source, target and
 * updateEventTrigger -- checked against the definitions; with mapEqual,
 * activities of the same id, kind and scope are added. nil, with the
 * error, for a plan that cannot be. */
+ (instancetype)migrationFrom:(WFProcessDefinition *)source
                           to:(WFProcessDefinition *)target
                     mappings:(NSArray<NSDictionary *> *)mappings
                     mapEqual:(BOOL)mapEqual
                        error:(NSError **)error;

/* The target activity the source one becomes; nil when it is not mapped. */
- (WFFlowNode *)targetOf:(NSString *)activityId;
- (NSString *)targetIdOf:(NSString *)activityId;
- (BOOL)updatesEventTriggerOf:(NSString *)activityId;

/* Moves the instance onto the target definition; NO, with the command
 * failed, when it cannot be. */
- (BOOL)migrate:(WFExecutionEntity *)root in:(WFCommandContext *)command;

@end
