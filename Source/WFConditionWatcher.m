#import "WFConditionWatcher.h"
#import "WFCommandContext+Runtime.h"
#import "WFProcessDefinition+Structure.h"
#import "WFEntities.h"

static BOOL
WFGone(NSManagedObject *object)
{
	return [object isDeleted] || [object managedObjectContext] == nil;
}

/* One variable changed: where it lives, its name, and how. */
@interface WFVariableChange : NSObject
@property (nonatomic, strong) WFExecutionEntity *owner;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *change;
/* Whether a waiting conditional event sees it: its variable name and
 * events allow it, and the event waits where the variable is visible. */
- (BOOL)concerns:(WFEvent *)event on:(WFExecutionEntity *)execution;
@end

@implementation WFVariableChange

- (BOOL)concerns:(WFEvent *)event on:(WFExecutionEntity *)execution
{
	WFEventCondition *condition = [event wf_part:WFEventTriggerConditional].condition;
	if ((condition.variableName != nil && ![condition.variableName isEqualToString:self.name])
	    || (condition.variableEvents != nil && ![condition.variableEvents containsObject:self.change])) {
		return NO;
	}
	/* Only in the subtree of the execution it belongs to. */
	for (WFExecutionEntity *scope = execution; scope != nil; scope = scope.parent) {
		if (scope == self.owner) {
			return YES;
		}
	}
	return NO;
}

@end

@implementation WFConditionWatcher
{
	__unsafe_unretained WFCommandContext *_command;
	/* Changes not yet looked at; nil when none are pending. */
	NSMutableArray<WFVariableChange *> *_changes;
	/* Definition id to whether it has conditional events. */
	NSMutableDictionary<NSString *, NSNumber *> *_watched;
}

- (instancetype)initWithCommand:(WFCommandContext *)command
{
	if ((self = [super init])) {
		_command = command;
		_watched = [NSMutableDictionary dictionary];
	}
	return self;
}

- (BOOL)conditionOf:(WFEvent *)event holdsOn:(WFExecutionEntity *)execution
{
	NSError *error = nil;
	BOOL holds = [[event wf_part:WFEventTriggerConditional].condition.expression evaluateWithVariables:[_command visibleVariables:execution]
	                                                          error:&error];
	if (error != nil) {
		[_command fail:[NSError errorWithDomain:WFErrorDomain code:WFErrorInvalidState
		                               userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%@: %@",
		                                   event.elementId, [error localizedDescription]] }]];
		return NO;
	}
	return holds;
}

- (void)waitFor:(WFEvent *)event on:(WFExecutionEntity *)execution
{
	WFEventSubscriptionEntity *subscription =
		[_command subscribe:execution type:WFEventTypeConditional name:event.elementId activity:event.elementId];
	[_command schedule:^{
		if (!WFGone(subscription) && !WFGone(execution) && [self conditionOf:event holdsOn:execution]) {
			/* A multiple event's conditional part fires the event. */
			WFFlowNode *whole = [self->_command node:event.elementId of:execution] ?: event;
			[self->_command event:whole triggeredOn:execution subscription:subscription];
		}
	}];
}

/* Most definitions have no conditional events, and their variables need
 * no watching. */
- (BOOL)watches:(WFProcessDefinition *)definition
{
	NSNumber *watched = definition.definitionId != nil ? [_watched objectForKey:definition.definitionId] : nil;
	if (watched == nil) {
		watched = [NSNumber numberWithBool:[definition wf_hasConditionalEvents]];
		if (definition.definitionId != nil) {
			[_watched setObject:watched forKey:definition.definitionId];
		}
	}
	return [watched boolValue];
}

- (void)variable:(WFVariableEntity *)variable changedBy:(NSString *)change
{
	if (variable.execution == nil || ![self watches:[_command definitionForExecution:variable.execution]]) {
		return;
	}
	if (_changes == nil) {
		_changes = [NSMutableArray array];
		[_command schedule:^{
			[self dispatch];
		}];
	}
	WFVariableChange *each = [[WFVariableChange alloc] init];
	each.owner = variable.execution;
	each.name = variable.name;
	each.change = change;
	[_changes addObject:each];
}

/* Each conditional event waiting where a changed variable is visible is
 * evaluated, oldest first; each whose condition holds fires. */
- (void)dispatch
{
	NSArray<WFVariableChange *> *changes = _changes;
	_changes = nil;
	NSMutableSet *instances = [NSMutableSet set];
	for (WFVariableChange *change in changes) {
		if (!WFGone(change.owner) && change.owner.processInstanceId != nil) {
			[instances addObject:change.owner.processInstanceId];
		}
	}
	for (NSString *processInstanceId in instances) {
		NSArray *waiting = [_command fetch:@"WFEventSubscription"
		                         predicate:[NSPredicate predicateWithFormat:
		                             @"eventType == %@ AND processInstanceId == %@",
		                             WFEventTypeConditional, processInstanceId]
		                              sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"sequence" ascending:YES] ]
		                             limit:0];
		for (WFEventSubscriptionEntity *subscription in waiting) {
			WFExecutionEntity *execution = subscription.execution;
			if ([_command failed]) {
				return;
			}
			if (WFGone(subscription) || execution == nil || WFGone(execution) || execution.suspended) {
				continue;
			}
			WFFlowNode *node = [_command node:subscription.activityId of:execution];
			if (![node isKindOfClass:[WFEvent class]]) {
				continue;
			}
			WFEvent *event = (WFEvent *)node;
			BOOL concerned = NO;
			for (WFVariableChange *change in changes) {
				concerned = concerned || [change concerns:event on:execution];
			}
			if (concerned && [self conditionOf:event holdsOn:execution]) {
				[_command event:event triggeredOn:execution subscription:subscription];
			}
		}
	}
}

@end
