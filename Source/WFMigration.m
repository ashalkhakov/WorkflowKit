#import "WFMigration.h"
#import "WFCommandContext.h"
#import "WFProcessDefinition+Structure.h"
#import "WFEntities.h"

static NSError *
WFMigrationError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@implementation WFMigration
{
	/* Source activity id to its target activity. */
	NSDictionary<NSString *, WFFlowNode *> *_targets;
	NSSet<NSString *> *_updatingTriggers;
}

- (instancetype)initWithSource:(WFProcessDefinition *)source
                        target:(WFProcessDefinition *)target
                       targets:(NSDictionary *)targets
              updatingTriggers:(NSSet *)updatingTriggers
{
	if ((self = [super init])) {
		_source = source;
		_target = target;
		_targets = [targets copy];
		_updatingTriggers = [updatingTriggers copy];
	}
	return self;
}

+ (instancetype)migrationFrom:(WFProcessDefinition *)source
                           to:(WFProcessDefinition *)target
                     mappings:(NSArray<NSDictionary *> *)mappings
                     mapEqual:(BOOL)mapEqual
                        error:(NSError **)error
{
	NSMutableDictionary *targets = [NSMutableDictionary dictionary];
	NSMutableSet *updatingTriggers = [NSMutableSet set];
	NSMutableArray *problems = [NSMutableArray array];
	for (NSDictionary *mapping in mappings) {
		NSString *from = [mapping objectForKey:@"source"];
		NSString *to = [mapping objectForKey:@"target"];
		WFFlowNode *a = [source flowNodeWithId:from];
		WFFlowNode *b = [target flowNodeWithId:to];
		if (a == nil || b == nil) {
			[problems addObject:[NSString stringWithFormat:@"%@ -> %@: %@ is not in the %@ definition",
				from, to, a == nil ? from : to, a == nil ? @"source" : @"target"]];
		} else if ([targets objectForKey:from] != nil) {
			[problems addObject:[NSString stringWithFormat:@"%@ is mapped twice", from]];
		} else if (![a wf_isSameKindAs:b]) {
			[problems addObject:[NSString stringWithFormat:@"%@ -> %@: they are not the same kind of activity", from, to]];
		} else {
			[targets setObject:b forKey:from];
			if ([[mapping objectForKey:@"updateEventTrigger"] boolValue]) {
				[updatingTriggers addObject:from];
			}
		}
	}
	if (mapEqual) {
		for (WFFlowNode *a in [source wf_allFlowNodes]) {
			WFFlowNode *b = [target flowNodeWithId:a.elementId];
			NSString *containerA = [source wf_containerIdOf:a.elementId];
			NSString *containerB = b != nil ? [target wf_containerIdOf:b.elementId] : nil;
			if ([targets objectForKey:a.elementId] == nil && b != nil && [a wf_isSameKindAs:b]
			    && (containerA == containerB || [containerA isEqualToString:containerB])) {
				[targets setObject:b forKey:a.elementId];
			}
		}
	}
	/* Each mapping stays in corresponding scopes, and a boundary event
	 * with its activity. */
	for (NSString *from in targets) {
		WFFlowNode *b = [targets objectForKey:from];
		NSString *containerA = [source wf_containerIdOf:from];
		NSString *containerB = [target wf_containerIdOf:b.elementId];
		NSString *mappedContainer = containerA != nil ? [[targets objectForKey:containerA] elementId] : nil;
		if (!(containerA == nil && containerB == nil) && ![mappedContainer isEqualToString:containerB]) {
			[problems addObject:[NSString stringWithFormat:
				@"%@ -> %@: the subprocess around %@ must be mapped to the one around %@", from, b.elementId,
				from, b.elementId]];
		}
		WFFlowNode *a = [source flowNodeWithId:from];
		if ([a isKindOfClass:[WFEvent class]] && [(WFEvent *)a kind] == WFEventKindBoundary) {
			NSString *host = [[targets objectForKey:[(WFEvent *)a attachedToId]] elementId];
			if (![host isEqualToString:[(WFEvent *)b attachedToId]]) {
				[problems addObject:[NSString stringWithFormat:
					@"%@ -> %@: a boundary event's activity must be mapped to the target's", from, b.elementId]];
			}
		}
	}
	if ([problems count] > 0) {
		if (error != NULL) {
			*error = WFMigrationError(WFErrorInvalidDefinition, [NSString stringWithFormat:
				@"migration plan from %@ to %@: %@", source.definitionId, target.definitionId,
				[[problems sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"; "]]);
		}
		return nil;
	}
	return [[self alloc] initWithSource:source target:target targets:targets updatingTriggers:updatingTriggers];
}

- (WFFlowNode *)targetOf:(NSString *)activityId
{
	return activityId != nil ? [_targets objectForKey:activityId] : nil;
}

- (NSString *)targetIdOf:(NSString *)activityId
{
	return [[self targetOf:activityId] elementId];
}

- (BOOL)updatesEventTriggerOf:(NSString *)activityId
{
	return activityId != nil && [_updatingTriggers containsObject:activityId];
}

/* Why the instance cannot move: an activity it is at that is not mapped,
 * or mapped to one that differs in having a scope of its own. */
- (NSArray<NSString *> *)problemsMoving:(NSArray<WFExecutionEntity *> *)executions
{
	NSMutableSet *problems = [NSMutableSet set];
	for (WFExecutionEntity *execution in executions) {
		NSString *activityId = execution.activityId;
		if (activityId == nil) {
			continue;
		}
		WFFlowNode *b = [self targetOf:activityId];
		if (b == nil) {
			[problems addObject:[NSString stringWithFormat:@"%@ is not mapped", activityId]];
			continue;
		}
		WFFlowNode *a = [_source flowNodeWithId:activityId];
		if ([[_source scopeOfFlowNode:activityId] wf_isScopeActivity:a]
		    != [[_target scopeOfFlowNode:b.elementId] wf_isScopeActivity:b]) {
			[problems addObject:[NSString stringWithFormat:
				@"%@ -> %@: one has boundary events or parameters and the other not", activityId, b.elementId]];
		}
	}
	return [[problems allObjects] sortedArrayUsingSelector:@selector(compare:)];
}

- (BOOL)migrate:(WFExecutionEntity *)root in:(WFCommandContext *)command
{
	if (![root.definitionId isEqualToString:_source.definitionId]) {
		[command fail:WFMigrationError(WFErrorInvalidState, [NSString stringWithFormat:
			@"process instance %@ runs on %@, not on the plan's %@", root.processInstanceId,
			root.definitionId, _source.definitionId])];
		return NO;
	}
	NSArray *executions = [root subtree];
	NSArray *problems = [self problemsMoving:executions];
	if ([problems count] > 0) {
		[command fail:WFMigrationError(WFErrorInvalidState, [NSString stringWithFormat:
			@"process instance %@ cannot be migrated: %@", root.processInstanceId,
			[problems componentsJoinedByString:@"; "]])];
		return NO;
	}
	NSString *(^mapped)(NSString *) = ^NSString *(NSString *activityId) {
		return [self targetIdOf:activityId];
	};
	NSPredicate *mine = [NSPredicate predicateWithFormat:@"processInstanceId == %@", root.processInstanceId];
	for (WFExecutionEntity *execution in executions) {
		execution.definitionId = _target.definitionId;
		execution.activityId = mapped(execution.activityId) ?: execution.activityId;
	}
	for (WFTaskEntity *task in [command fetch:@"WFTask" predicate:mine sort:nil limit:0]) {
		task.taskDefinitionKey = mapped(task.taskDefinitionKey) ?: task.taskDefinitionKey;
		task.definitionId = _target.definitionId;
	}
	for (WFExternalTaskEntity *externalTask in [command fetch:@"WFExternalTask" predicate:mine sort:nil limit:0]) {
		externalTask.activityId = mapped(externalTask.activityId) ?: externalTask.activityId;
	}
	for (WFIncidentEntity *incident in [command fetch:@"WFIncident" predicate:mine sort:nil limit:0]) {
		incident.activityId = mapped(incident.activityId) ?: incident.activityId;
	}
	[self moveJobsOf:mine in:command];
	[self moveSubscriptionsOf:mine in:command];
	[self moveEventScopesUnder:executions in:command];
	[command armWhatTheTargetAdds:executions target:_target];
	[command.history processInstance:root.processInstanceId migratedTo:_target activities:mapped];
	return ![command failed];
}

/* Waits for events that were not mapped go; those mapped keep their
 * trigger unless the mapping updates it. */
- (void)moveJobsOf:(NSPredicate *)mine in:(WFCommandContext *)command
{
	for (WFJobEntity *job in [command fetch:@"WFJob" predicate:mine sort:nil limit:0]) {
		WFFlowNode *b = [self targetOf:job.activityId];
		if (b == nil) {
			[command.history job:job loggedAs:WFJobLogStateDeleted];
			[command remove:job];
			continue;
		}
		BOOL updates = [self updatesEventTriggerOf:job.activityId];
		job.activityId = b.elementId;
		if (updates && [job.jobType isEqualToString:WFJobTypeTimer]
		    && [b isKindOfClass:[WFEvent class]] && [(WFEvent *)b timer] != nil) {
			WFExecutionEntity *execution = job.execution;
			[command.history job:job loggedAs:WFJobLogStateDeleted];
			[command remove:job];
			[command.jobs timerFor:(WFEvent *)b on:execution];
		}
	}
}

- (void)moveSubscriptionsOf:(NSPredicate *)mine in:(WFCommandContext *)command
{
	for (WFEventSubscriptionEntity *subscription in [command fetch:@"WFEventSubscription" predicate:mine sort:nil
	                                                          limit:0]) {
		WFFlowNode *b = [self targetOf:subscription.activityId];
		if (b == nil) {
			[command remove:subscription];
			continue;
		}
		BOOL updates = [self updatesEventTriggerOf:subscription.activityId];
		subscription.activityId = b.elementId;
		if ([subscription.eventType isEqualToString:WFEventTypeCompensate]
		    || [subscription.eventType isEqualToString:WFEventTypeCompensating]) {
			subscription.eventName = [self targetIdOf:subscription.eventName] ?: subscription.eventName;
		} else if ([subscription.eventType isEqualToString:WFEventTypeConditional]) {
			subscription.eventName = b.elementId;
		} else if (updates) {
			NSString *name = [b isKindOfClass:[WFTask class]] ? [(WFTask *)b messageName]
				: [subscription.eventType isEqualToString:WFEventTypeSignal] ? [(WFEvent *)b signalName]
				: [(WFEvent *)b messageName];
			subscription.eventName = name ?: subscription.eventName;
		}
	}
}

/* Event scopes follow their subprocess, or go when it is not mapped. */
- (void)moveEventScopesUnder:(NSArray<WFExecutionEntity *> *)executions in:(WFCommandContext *)command
{
	NSMutableArray *eventScopes = [NSMutableArray array];
	NSMutableArray *pending = [executions mutableCopy];
	while ([pending count] > 0) {
		WFExecutionEntity *at = [pending lastObject];
		[pending removeLastObject];
		for (WFExecutionEntity *eventScope in at.eventScopes) {
			if (![eventScope isDeleted]) {
				[eventScopes addObject:eventScope];
				[pending addObject:eventScope];
			}
		}
	}
	for (WFExecutionEntity *eventScope in eventScopes) {
		NSString *moved = [self targetIdOf:eventScope.activityId];
		if (moved == nil) {
			if (![eventScope isDeleted]) {
				[command remove:eventScope];
			}
			continue;
		}
		eventScope.definitionId = _target.definitionId;
		eventScope.activityId = moved;
	}
}

@end
