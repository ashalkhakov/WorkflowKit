#import "WFProcessEngine+Internal.h"
#import "WFCommandContext.h"
#import "WFMigration.h"
#import "WFModification.h"
#import "WFEntities.h"
#import "WFTaskQuery+Internal.h"
#import "WFFlowElements.h"
#import "WFProcessDefinition.h"
#import "WFServiceValues.h"

static NSError *
WFServiceError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain
	                           code:code
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}

#pragma mark - Runtime service

@interface WFActivityInstance (WFInternal)
+ (instancetype)wf_instanceWithTree:(NSDictionary *)tree;
@end

@interface WFMigrationPlan ()
@property (nonatomic) BOOL mapsEqualActivities;
- (NSArray<NSDictionary *> *)mappings;
@end

@implementation WFRuntimeService
{
	__weak WFProcessEngine *_engine;
}

- (instancetype)initWithProcessEngine:(WFProcessEngine *)engine
{
	self = [super init];
	if (self) {
		_engine = engine;
	}
	return self;
}

- (WFExecutionEntity *)root:(NSString *)processInstanceId in:(WFCommandContext *)command
{
	return [[command fetch:@"WFExecution"
	             predicate:[NSPredicate predicateWithFormat:
	                 @"executionId == %@ AND parent == nil", processInstanceId]
	                  sort:nil
	                 limit:1] lastObject];
}

- (NSError *)notRunning:(NSString *)processInstanceId
{
	return WFServiceError(WFErrorUnknownElement,
		[NSString stringWithFormat:@"no running process instance %@", processInstanceId]);
}

- (WFProcessInstance *)startProcessInstanceByKey:(NSString *)key
                                       variables:(NSDictionary *)variables
                                           error:(NSError **)error
{
	return [self startProcessInstanceByKey:key businessKey:nil variables:variables error:error];
}

- (WFProcessInstance *)startProcessInstanceByKey:(NSString *)key
                                     businessKey:(NSString *)businessKey
                                       variables:(NSDictionary *)variables
                                           error:(NSError **)error
{
	return [self startByKey:key tenants:nil businessKey:businessKey variables:variables method:_cmd error:error];
}

- (WFProcessInstance *)startProcessInstanceByKey:(NSString *)key
                                        tenantId:(NSString *)tenantId
                                     businessKey:(NSString *)businessKey
                                       variables:(NSDictionary *)variables
                                           error:(NSError **)error
{
	return [self startByKey:key tenants:WFTenantSelection(tenantId) businessKey:businessKey variables:variables
	                 method:_cmd error:error];
}

- (WFProcessInstance *)wf_startProcessInstanceByKey:(NSString *)key
                                            tenants:(NSArray *)tenants
                                        businessKey:(NSString *)businessKey
                                          variables:(NSDictionary *)variables
                                              error:(NSError **)error
{
	return [self startByKey:key tenants:tenants businessKey:businessKey variables:variables
	                 method:@selector(startProcessInstanceByKey:tenantId:businessKey:variables:error:) error:error];
}

/* The span of its command is named for method. */
- (WFProcessInstance *)startByKey:(NSString *)key
                          tenants:(NSArray *)tenants
                      businessKey:(NSString *)businessKey
                        variables:(NSDictionary *)variables
                           method:(SEL)method
                            error:(NSError **)error
{
	WFProcessEngine *engine = _engine;
	WFProcessDefinition *definition =
		[engine.repositoryService wf_definitionForKey:key version:0 versionTag:nil tenants:tenants error:error];
	if (definition == nil
	    || ![WFCommandContext areStorableVariables:variables error:error]) {
		return nil;
	}
	__block NSString *processInstanceId = nil;
	BOOL ok = [engine wf_runCommand:method of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		WFExecutionEntity *root = [command startProcessInstance:definition
		                                            businessKey:businessKey
		                                              variables:variables
		                                             startEvent:nil];
		processInstanceId = root.processInstanceId;
		return root != nil;
	} error:error];
	if (!ok) {
		return nil;
	}
	WFProcessInstance *running = [self processInstanceWithId:processInstanceId error:NULL];
	if (running != nil) {
		return running;
	}
	/* It ran to its end within the start command. */
	return [self endedInstance:processInstanceId]
		?: [WFProcessInstance wf_endedInstance:processInstanceId
		                           businessKey:businessKey
		                            definition:definition];
}

- (NSArray<WFProcessInstance *> *)evaluateStartConditions:(NSDictionary *)variables
                                              businessKey:(NSString *)businessKey
                                                    error:(NSError **)error
{
	if (![WFCommandContext areStorableVariables:variables error:error]) {
		return nil;
	}
	WFProcessEngine *engine = _engine;
	NSMutableArray *started = [NSMutableArray array];
	NSMutableArray *definitions = [NSMutableArray array];
	BOOL ok = [engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		NSArray *starts = [command fetch:@"WFEventSubscription"
		                        predicate:[NSPredicate predicateWithFormat:
		                            @"execution == nil AND eventType == %@", WFEventTypeConditional]
		                             sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"activityId"
		                                                                   ascending:YES] ]
		                            limit:0];
		if ([starts count] == 0) {
			if (commandError != NULL) {
				*commandError = WFServiceError(WFErrorNoPath,
					@"no deployed process has a conditional start event");
			}
			return NO;
		}
		for (WFEventSubscriptionEntity *start in starts) {
			if ([command isDefinitionSuspended:start.definitionId]) {
				continue;
			}
			WFProcessDefinition *definition =
				[engine.repositoryService definitionWithId:start.definitionId error:commandError];
			if (definition == nil) {
				return NO;
			}
			WFEvent *event = [definition startEvent];
			NSError *conditionError = nil;
			BOOL holds = [event.condition.expression evaluateWithVariables:variables ?: @{}
			                                                         error:&conditionError];
			if (conditionError != nil) {
				if (commandError != NULL) {
					*commandError = WFServiceError(WFErrorInvalidState, [NSString stringWithFormat:@"%@: %@",
						event.elementId, [conditionError localizedDescription]]);
				}
				return NO;
			}
			if (!holds) {
				continue;
			}
			WFExecutionEntity *root = [command startProcessInstance:definition
			                                            businessKey:businessKey
			                                              variables:variables
			                                             startEvent:event];
			if (root == nil) {
				return NO;
			}
			[started addObject:root.processInstanceId];
			[definitions addObject:definition];
		}
		return YES;
	} error:error];
	if (!ok) {
		return nil;
	}
	NSMutableArray *instances = [NSMutableArray array];
	for (NSUInteger i = 0; i < [started count]; i++) {
		NSString *processInstanceId = [started objectAtIndex:i];
		WFProcessInstance *instance = [self processInstanceWithId:processInstanceId error:NULL]
			?: [self endedInstance:processInstanceId]
			?: [WFProcessInstance wf_endedInstance:processInstanceId
			                           businessKey:businessKey
			                            definition:[definitions objectAtIndex:i]];
		[instances addObject:instance];
	}
	return instances;
}

- (WFProcessInstance *)endedInstance:(NSString *)processInstanceId
{
	__block WFProcessInstance *instance = nil;
	[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **error) {
		(void)error;
		WFHistoricProcessInstanceEntity *history =
			[[command fetch:@"WFHistoricProcessInstance"
			      predicate:[NSPredicate predicateWithFormat:@"processInstanceId == %@",
			          processInstanceId]
			           sort:nil
			          limit:1] lastObject];
		if (history != nil) {
			instance = [WFProcessInstance wf_instanceWithHistory:history];
		}
		return YES;
	} error:NULL];
	return instance;
}

- (WFProcessInstance *)processInstanceWithId:(NSString *)processInstanceId
                                       error:(NSError **)error
{
	__block WFProcessInstance *instance = nil;
	[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		WFExecutionEntity *root = [self root:processInstanceId in:command];
		if (root != nil) {
			instance = [WFProcessInstance wf_instanceWithExecution:root
				definition:[command definitionForExecution:root]
				ended:NO];
		}
		return YES;
	} error:NULL];
	if (instance == nil && error != NULL) {
		*error = [self notRunning:processInstanceId];
	}
	return instance;
}

- (BOOL)deleteProcessInstance:(NSString *)processInstanceId
                       reason:(NSString *)reason
                        error:(NSError **)error
{
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		WFExecutionEntity *root = [self root:processInstanceId in:command];
		if (root == nil) {
			if (commandError != NULL) {
				*commandError = [self notRunning:processInstanceId];
			}
			return NO;
		}
		if (root.superProcessInstanceId != nil) {
			if (commandError != NULL) {
				*commandError = WFServiceError(WFErrorInvalidState, [NSString stringWithFormat:
					@"%@ was started by a call activity of %@; delete that instance",
					processInstanceId, root.superProcessInstanceId]);
			}
			return NO;
		}
		[command deleteProcessInstance:root reason:reason];
		return YES;
	} error:error];
}

- (WFActivityInstance *)activityInstanceTreeOfProcessInstance:(NSString *)processInstanceId
                                                        error:(NSError **)error
{
	__block NSDictionary *tree = nil;
	BOOL ok = [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		WFExecutionEntity *root = [self root:processInstanceId in:command];
		if (root == nil) {
			if (commandError != NULL) {
				*commandError = [self notRunning:processInstanceId];
			}
			return NO;
		}
		tree = [command activityInstanceTreeOf:root];
		return YES;
	} error:error];
	return ok ? [WFActivityInstance wf_instanceWithTree:tree] : nil;
}

- (BOOL)modifyProcessInstance:(WFProcessInstanceModification *)modification error:(NSError **)error
{
	NSString *processInstanceId = modification.processInstanceId;
	if (![modification wf_checkVariables:error]) {
		return NO;
	}
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		WFExecutionEntity *root = [self root:processInstanceId in:command];
		if (root == nil) {
			if (commandError != NULL) {
				*commandError = [self notRunning:processInstanceId];
			}
			return NO;
		}
		[modification wf_applyTo:root in:command];
		return YES;
	} error:error];
}

- (NSArray<NSString *> *)enabledActivitiesInAdHocSubProcess:(NSString *)activityInstanceId
                                                      error:(NSError **)error
{
	__block NSArray *enabled = nil;
	BOOL ok = [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		enabled = [command enabledActivitiesInAdHocSubProcess:activityInstanceId];
		return enabled != nil;
	} error:error];
	return ok ? enabled : nil;
}

- (BOOL)startActivity:(NSString *)activityId
    inAdHocSubProcess:(NSString *)activityInstanceId
            variables:(NSDictionary *)variables
                error:(NSError **)error
{
	if (variables != nil && ![WFCommandContext areStorableVariables:variables error:error]) {
		return NO;
	}
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		return [command startActivity:activityId inAdHocSubProcess:activityInstanceId variables:variables];
	} error:error];
}

- (BOOL)completeAdHocSubProcess:(NSString *)activityInstanceId error:(NSError **)error
{
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		return [command completeAdHocSubProcess:activityInstanceId];
	} error:error];
}

/* The plan resolved against its two definitions; nil, with the error,
 * when it cannot be. */
- (WFMigration *)resolve:(WFMigrationPlan *)plan error:(NSError **)error
{
	WFProcessDefinition *source = [_engine.repositoryService definitionWithId:plan.sourceDefinitionId error:error];
	WFProcessDefinition *target = source != nil
		? [_engine.repositoryService definitionWithId:plan.targetDefinitionId error:error] : nil;
	if (target == nil) {
		return nil;
	}
	/* An instance stays with its tenant. */
	if (target.tenantId != source.tenantId && ![target.tenantId isEqualToString:source.tenantId]) {
		if (error != NULL) {
			*error = WFServiceError(WFErrorInvalidState, [NSString stringWithFormat:
				@"%@ is %@'s and %@ is %@'s: instances do not move between tenants",
				source.definitionId, source.tenantId ?: @"no tenant", target.definitionId,
				target.tenantId ?: @"no tenant"]);
		}
		return nil;
	}
	return [WFMigration migrationFrom:source to:target mappings:plan.mappings mapEqual:plan.mapsEqualActivities
	                            error:error];
}

- (BOOL)validateMigrationPlan:(WFMigrationPlan *)plan error:(NSError **)error
{
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		return [self resolve:plan error:commandError] != nil;
	} error:error];
}

- (BOOL)migrateProcessInstances:(NSArray<NSString *> *)processInstanceIds
                           plan:(WFMigrationPlan *)plan
                          error:(NSError **)error
{
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		WFMigration *migration = [self resolve:plan error:commandError];
		if (migration == nil) {
			return NO;
		}
		for (NSString *processInstanceId in processInstanceIds) {
			WFExecutionEntity *root = [self root:processInstanceId in:command];
			if (root == nil) {
				if (commandError != NULL) {
					*commandError = [self notRunning:processInstanceId];
				}
				return NO;
			}
			if (![migration migrate:root in:command]) {
				return NO;
			}
		}
		return YES;
	} error:error];
}

- (BOOL)setSuspended:(BOOL)suspended processInstance:(NSString *)processInstanceId error:(NSError **)error
{
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		if ([self root:processInstanceId in:command] == nil) {
			if (commandError != NULL) {
				*commandError = [self notRunning:processInstanceId];
			}
			return NO;
		}
		[command setSuspended:suspended processInstance:processInstanceId];
		return YES;
	} error:error];
}

- (BOOL)suspendProcessInstance:(NSString *)processInstanceId error:(NSError **)error
{
	return [self setSuspended:YES processInstance:processInstanceId error:error];
}

- (BOOL)activateProcessInstance:(NSString *)processInstanceId error:(NSError **)error
{
	BOOL ok = [self setSuspended:NO processInstance:processInstanceId error:error];
	if (ok) {
		/* Its jobs and external tasks are there to be taken again. */
		[_engine wf_reschedule];
	}
	return ok;
}

- (NSArray<WFProcessInstance *> *)subProcessInstancesOf:(NSString *)processInstanceId
                                                  error:(NSError **)error
{
	__block NSMutableArray *instances = nil;
	BOOL ok = [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		instances = [NSMutableArray array];
		NSArray *roots = [command fetch:@"WFExecution"
		                      predicate:[NSPredicate predicateWithFormat:
		                          @"superProcessInstanceId == %@ AND parent == nil",
		                          processInstanceId]
		                           sort:nil
		                          limit:0];
		for (WFExecutionEntity *root in roots) {
			[instances addObject:[WFProcessInstance wf_instanceWithExecution:root
				definition:[command definitionForExecution:root]
				ended:NO]];
		}
		return YES;
	} error:error];
	if (!ok) {
		return nil;
	}
	return instances;
}

- (NSArray<NSString *> *)activeActivityIdsForProcessInstance:(NSString *)processInstanceId
                                                       error:(NSError **)error
{
	__block NSArray *ids = nil;
	[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		NSArray *executions = [command fetch:@"WFExecution"
		                           predicate:[NSPredicate predicateWithFormat:
		                               @"processInstanceId == %@", processInstanceId]
		                                sort:nil
		                               limit:0];
		if ([executions count] > 0) {
			NSMutableSet *active = [NSMutableSet set];
			for (WFExecutionEntity *execution in executions) {
				if (execution.isActive && execution.activityId != nil) {
					[active addObject:execution.activityId];
				}
			}
			ids = [[active allObjects] sortedArrayUsingSelector:@selector(compare:)];
		}
		return YES;
	} error:NULL];
	if (ids == nil && error != NULL) {
		*error = [self notRunning:processInstanceId];
	}
	return ids;
}

- (NSDictionary *)variablesForProcessInstance:(NSString *)processInstanceId
                                        error:(NSError **)error
{
	__block NSMutableDictionary *variables = nil;
	[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		WFExecutionEntity *root = [self root:processInstanceId in:command];
		if (root != nil) {
			variables = [NSMutableDictionary dictionary];
			for (WFVariableEntity *variable in root.variables) {
				[variables setObject:[variable wf_value] ?: [NSNull null] forKey:variable.name];
			}
		}
		return YES;
	} error:NULL];
	if (variables == nil && error != NULL) {
		*error = [self notRunning:processInstanceId];
	}
	return variables;
}

- (id)valueOfDataStore:(NSString *)name error:(NSError **)error
{
	return [self valueOfDataStore:name tenantId:nil error:error];
}

- (id)valueOfDataStore:(NSString *)name tenantId:(NSString *)tenantId error:(NSError **)error
{
	__block id value = nil;
	[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		WFDataStoreEntity *store = [[command fetch:@"WFDataStore"
		                                 predicate:[NSCompoundPredicate andPredicateWithSubpredicates:@[
		                                     [NSPredicate predicateWithFormat:@"name == %@", name ?: @""],
		                                     WFTenantPredicate(@"tenantId", WFTenantSelection(tenantId)) ]]
		                                      sort:nil
		                                     limit:1] lastObject];
		value = store != nil ? ([store wf_value] ?: [NSNull null]) : nil;
		return YES;
	} error:NULL];
	if (value == nil && error != NULL) {
		*error = WFServiceError(WFErrorUnknownElement, [NSString stringWithFormat:@"no data store %@", name]);
	}
	return value;
}

- (BOOL)setVariables:(NSDictionary *)variables
   processInstanceId:(NSString *)processInstanceId
               error:(NSError **)error
{
	if (![WFCommandContext areStorableVariables:variables error:error]) {
		return NO;
	}
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		WFExecutionEntity *root = [self root:processInstanceId in:command];
		if (root == nil) {
			if (commandError != NULL) {
				*commandError = [self notRunning:processInstanceId];
			}
			return NO;
		}
		return [command setVariables:variables from:root];
	} error:error];
}

- (BOOL)removeVariables:(NSArray<NSString *> *)names
      processInstanceId:(NSString *)processInstanceId
                  error:(NSError **)error
{
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		WFExecutionEntity *root = [self root:processInstanceId in:command];
		if (root == nil) {
			if (commandError != NULL) {
				*commandError = [self notRunning:processInstanceId];
			}
			return NO;
		}
		[command removeVariables:names from:root];
		return YES;
	} error:error];
}

/* Recipients of a message: waiting subscriptions, and start subscriptions
 * unless the caller named a running instance by id or variables. */
- (NSArray *)recipientsOf:(NSString *)messageName
              businessKey:(NSString *)businessKey
          correlationKeys:(NSDictionary *)correlationKeys
        processInstanceId:(NSString *)processInstanceId
                  tenants:(NSArray *)tenants
                  command:(WFCommandContext *)command
{
	NSMutableArray *recipients = [NSMutableArray array];
	NSPredicate *named = [NSPredicate predicateWithFormat:@"eventType == %@ AND eventName == %@",
		WFEventTypeMessage, messageName];
	NSPredicate *tenant = WFTenantPredicate(@"tenantId", tenants);
	NSArray *subscriptions = [command fetch:@"WFEventSubscription"
	                              predicate:tenant != nil
	                                  ? [NSCompoundPredicate andPredicateWithSubpredicates:@[ named, tenant ]] : named
	                                   sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"createdAt"
	                                                                           ascending:YES] ]
	                                  limit:0];
	for (WFEventSubscriptionEntity *subscription in subscriptions) {
		if (subscription.execution == nil) {
			if (processInstanceId == nil && [correlationKeys count] == 0
			    && ![command isDefinitionSuspended:subscription.definitionId]) {
				[recipients addObject:subscription];
			}
			continue;
		}
		if (subscription.execution.suspended) {
			/* A suspended instance is passed by. */
			continue;
		}
		WFExecutionEntity *root = [subscription.execution processInstance];
		if (processInstanceId != nil
		    && ![root.processInstanceId isEqualToString:processInstanceId]) {
			continue;
		}
		if (businessKey != nil && ![root.businessKey isEqualToString:businessKey]) {
			continue;
		}
		BOOL matches = YES;
		for (NSString *key in correlationKeys) {
			id value = [[root localVariableNamed:key] wf_value];
			if (value == nil || ![value isEqual:[correlationKeys objectForKey:key]]) {
				matches = NO;
				break;
			}
		}
		if (matches) {
			[recipients addObject:subscription];
		}
	}
	/* An instance waiting at its parallel multiple start for the message
	 * gets it; the start does not start another. */
	NSMutableSet *waiting = [NSMutableSet set];
	for (WFEventSubscriptionEntity *subscription in recipients) {
		NSString *key = [command processWaitingToStartOn:subscription];
		if (key != nil) {
			[waiting addObject:key];
		}
	}
	if ([waiting count] > 0) {
		[recipients filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(WFEventSubscriptionEntity *subscription,
		                                                                       NSDictionary *bindings) {
			(void)bindings;
			return subscription.execution != nil || ![waiting containsObject:subscription.activityId];
		}]];
	}
	return recipients;
}

- (NSArray<NSString *> *)correlate:(NSString *)messageName
                       businessKey:(NSString *)businessKey
                   correlationKeys:(NSDictionary *)correlationKeys
                 processInstanceId:(NSString *)processInstanceId
                           tenants:(NSArray *)tenants
                         variables:(NSDictionary *)variables
                        exactlyOne:(BOOL)exactlyOne
                             error:(NSError **)error
{
	if (![WFCommandContext areStorableVariables:variables error:error]) {
		return nil;
	}
	WFProcessEngine *engine = _engine;
	NSMutableArray *reached = [NSMutableArray array];
	BOOL ok = [engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		NSArray *recipients = [self recipientsOf:messageName
		                             businessKey:businessKey
		                         correlationKeys:correlationKeys
		                       processInstanceId:processInstanceId
		                                 tenants:tenants
		                                 command:command];
		if ([recipients count] == 0 || (exactlyOne && [recipients count] > 1)) {
			if (commandError != NULL) {
				*commandError = WFServiceError(WFErrorNoPath,
					[NSString stringWithFormat:@"message %@ matched %lu recipients",
						messageName, (unsigned long)[recipients count]]);
			}
			return NO;
		}
		for (WFEventSubscriptionEntity *subscription in recipients) {
			if (subscription.execution != nil) {
				[reached addObject:subscription.processInstanceId];
				[command deliverSubscription:subscription variables:variables];
				continue;
			}
			WFProcessDefinition *definition =
				[engine.repositoryService definitionWithId:subscription.definitionId
				                                     error:commandError];
			if (definition == nil) {
				return NO;
			}
			WFExecutionEntity *root = [command startProcessInstance:definition
			                                            businessKey:businessKey
			                                              onMessage:messageName
			                                              variables:variables];
			if (root == nil) {
				return NO;
			}
			[reached addObject:root.processInstanceId];
		}
		return YES;
	} error:error];
	return ok ? reached : nil;
}

- (BOOL)correlateMessage:(NSString *)messageName
             businessKey:(NSString *)businessKey
         correlationKeys:(NSDictionary *)correlationKeys
               variables:(NSDictionary *)variables
                   error:(NSError **)error
{
	return [self correlate:messageName
	           businessKey:businessKey
	       correlationKeys:correlationKeys
	     processInstanceId:nil
	               tenants:nil
	             variables:variables
	            exactlyOne:YES
	                 error:error] != nil;
}

- (BOOL)correlateMessage:(NSString *)messageName
                tenantId:(NSString *)tenantId
             businessKey:(NSString *)businessKey
         correlationKeys:(NSDictionary *)correlationKeys
               variables:(NSDictionary *)variables
                   error:(NSError **)error
{
	return [self correlate:messageName
	           businessKey:businessKey
	       correlationKeys:correlationKeys
	     processInstanceId:nil
	               tenants:WFTenantSelection(tenantId)
	             variables:variables
	            exactlyOne:YES
	                 error:error] != nil;
}

- (BOOL)wf_correlateMessage:(NSString *)messageName
                    tenants:(NSArray *)tenants
                businessKey:(NSString *)businessKey
                  variables:(NSDictionary *)variables
                      error:(NSError **)error
{
	return [self correlate:messageName
	           businessKey:businessKey
	       correlationKeys:nil
	     processInstanceId:nil
	               tenants:tenants
	             variables:variables
	            exactlyOne:YES
	                 error:error] != nil;
}

- (NSArray<NSString *> *)correlateMessageToAll:(NSString *)messageName
                                   businessKey:(NSString *)businessKey
                               correlationKeys:(NSDictionary *)correlationKeys
                                     variables:(NSDictionary *)variables
                                         error:(NSError **)error
{
	return [self correlate:messageName
	           businessKey:businessKey
	       correlationKeys:correlationKeys
	     processInstanceId:nil
	               tenants:nil
	             variables:variables
	            exactlyOne:NO
	                 error:error];
}

- (NSArray<NSString *> *)correlateMessageToAll:(NSString *)messageName
                                      tenantId:(NSString *)tenantId
                                   businessKey:(NSString *)businessKey
                               correlationKeys:(NSDictionary *)correlationKeys
                                     variables:(NSDictionary *)variables
                                         error:(NSError **)error
{
	return [self correlate:messageName
	           businessKey:businessKey
	       correlationKeys:correlationKeys
	     processInstanceId:nil
	               tenants:WFTenantSelection(tenantId)
	             variables:variables
	            exactlyOne:NO
	                 error:error];
}

- (BOOL)signal:(NSString *)signalName
     variables:(NSDictionary *)variables
         error:(NSError **)error
{
	return [self signal:signalName processInstanceId:nil variables:variables error:error];
}

- (BOOL)signal:(NSString *)signalName
      tenantId:(NSString *)tenantId
     variables:(NSDictionary *)variables
         error:(NSError **)error
{
	if (![WFCommandContext areStorableVariables:variables error:error]) {
		return NO;
	}
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		[command broadcastSignal:signalName variables:variables processInstanceId:nil
		                 tenants:WFTenantSelection(tenantId)];
		return YES;
	} error:error];
}

- (BOOL)signal:(NSString *)signalName
processInstanceId:(NSString *)processInstanceId
     variables:(NSDictionary *)variables
         error:(NSError **)error
{
	if (![WFCommandContext areStorableVariables:variables error:error]) {
		return NO;
	}
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		[command broadcastSignal:signalName variables:variables processInstanceId:processInstanceId tenants:nil];
		return YES;
	} error:error];
}

- (BOOL)correlateMessage:(NSString *)messageName
       processInstanceId:(NSString *)processInstanceId
               variables:(NSDictionary *)variables
                   error:(NSError **)error
{
	return [self correlate:messageName
	           businessKey:nil
	       correlationKeys:nil
	     processInstanceId:processInstanceId
	               tenants:nil
	             variables:variables
	            exactlyOne:YES
	                 error:error] != nil;
}

@end

#pragma mark - Activity instances and modification

@interface WFActivityInstance ()
@property (nonatomic, readwrite, copy) NSString *activityInstanceId;
@property (nonatomic, readwrite, copy) NSString *activityId;
@property (nonatomic, readwrite, copy) NSString *parentActivityInstanceId;
@property (nonatomic, readwrite, copy) NSArray<WFActivityInstance *> *childActivityInstances;
@end

@implementation WFActivityInstance

+ (instancetype)wf_instanceWithTree:(NSDictionary *)tree
{
	WFActivityInstance *instance = [[WFActivityInstance alloc] init];
	instance.activityInstanceId = [tree objectForKey:@"activityInstanceId"];
	instance.activityId = [tree objectForKey:@"activityId"];
	instance.parentActivityInstanceId = [tree objectForKey:@"parentActivityInstanceId"];
	NSMutableArray *children = [NSMutableArray array];
	for (NSDictionary *child in [tree objectForKey:@"children"]) {
		[children addObject:[self wf_instanceWithTree:child]];
	}
	instance.childActivityInstances = children;
	return instance;
}

- (NSArray<WFActivityInstance *> *)activityInstancesForActivity:(NSString *)activityId
{
	NSMutableArray *found = [NSMutableArray array];
	if ([self.activityId isEqualToString:activityId]) {
		[found addObject:self];
	}
	for (WFActivityInstance *child in self.childActivityInstances) {
		[found addObjectsFromArray:[child activityInstancesForActivity:activityId]];
	}
	return found;
}

- (NSString *)description
{
	NSMutableString *text = [NSMutableString stringWithFormat:@"%@ (%@)", self.activityId, self.activityInstanceId];
	for (WFActivityInstance *child in self.childActivityInstances) {
		[text appendFormat:@"\n  %@", [[child description] stringByReplacingOccurrencesOfString:@"\n"
		                                                                               withString:@"\n  "]];
	}
	return text;
}

@end

@implementation WFMigrationPlan
{
	NSMutableArray *_mappings;
}

+ (instancetype)planFromDefinition:(NSString *)sourceDefinitionId toDefinition:(NSString *)targetDefinitionId
{
	return [[self alloc] initFrom:sourceDefinitionId to:targetDefinitionId];
}

- (instancetype)initFrom:(NSString *)source to:(NSString *)target
{
	self = [super init];
	if (self) {
		_sourceDefinitionId = [source copy];
		_targetDefinitionId = [target copy];
		_mappings = [NSMutableArray array];
	}
	return self;
}

- (NSArray<NSDictionary *> *)mappings
{
	return [_mappings copy];
}

- (instancetype)mapActivity:(NSString *)sourceActivityId toActivity:(NSString *)targetActivityId
{
	return [self mapActivity:sourceActivityId toActivity:targetActivityId updateEventTrigger:NO];
}

- (instancetype)mapActivity:(NSString *)sourceActivityId
                 toActivity:(NSString *)targetActivityId
         updateEventTrigger:(BOOL)updateEventTrigger
{
	[_mappings addObject:@{ @"source": sourceActivityId ?: @"", @"target": targetActivityId ?: @"",
		@"updateEventTrigger": [NSNumber numberWithBool:updateEventTrigger] }];
	return self;
}

- (instancetype)mapEqualActivities
{
	_mapsEqualActivities = YES;
	return self;
}

@end
