#import "WFMessageCorrelation.h"
#import "WFCommandContext+Runtime.h"
#import "WFProcessEngine+Internal.h"
#import "WFProcessDefinition.h"
#import "WFEntities.h"

static NSError *
WFMessageError(NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain
	                           code:WFErrorNoPath
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@implementation WFMessageCorrelation {
	__unsafe_unretained WFCommandContext *_command;
}

- (instancetype)initWithCommand:(WFCommandContext *)command
{
	if ((self = [super init])) {
		_command = command;
	}
	return self;
}

/* Whether the instance has each of the values. */
- (BOOL)instance:(WFExecutionEntity *)root has:(NSDictionary *)values
{
	for (NSString *key in values) {
		id value = [[root localVariableNamed:key] wf_value];
		if (value == nil || ![value isEqual:[values objectForKey:key]]) {
			return NO;
		}
	}
	return YES;
}

- (NSArray<WFEventSubscriptionEntity *> *)recipientsOf:(NSString *)messageName
                                           businessKey:(NSString *)businessKey
                                       correlationKeys:(NSDictionary *)correlationKeys
                                     processInstanceId:(NSString *)processInstanceId
                                               tenants:(NSArray *)tenants
                                               payload:(NSDictionary *)payload
{
	WFCommandContext *command = _command;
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
		NSDictionary *conversation = [[command definitionForExecution:root] correlationKeysOfMessage:messageName
		                                                                                     payload:payload];
		if ([self instance:root has:correlationKeys] && [self instance:root has:conversation]) {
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

/* The instance keeps what the message gives the correlation properties
 * it has no value for yet. */
- (BOOL)keep:(NSString *)messageName payload:(NSDictionary *)payload on:(WFExecutionEntity *)root
{
	NSDictionary *keys = [[_command definitionForExecution:root] correlationKeysOfMessage:messageName payload:payload];
	for (NSString *key in keys) {
		if ([root localVariableNamed:key] == nil
		    && ![_command setLocal:key value:[keys objectForKey:key] on:root]) {
			return NO;
		}
	}
	return YES;
}

- (NSString *)deliver:(NSString *)messageName
                   to:(WFEventSubscriptionEntity *)subscription
          businessKey:(NSString *)businessKey
              payload:(NSDictionary *)payload
{
	WFCommandContext *command = _command;
	if (subscription.execution != nil) {
		NSString *processInstanceId = subscription.processInstanceId;
		if (![self keep:messageName payload:payload on:[subscription.execution processInstance]]) {
			return nil;
		}
		[command deliverSubscription:subscription variables:payload];
		return [command failed] ? nil : processInstanceId;
	}
	NSError *error = nil;
	WFProcessDefinition *definition = [command.engine.repositoryService definitionWithId:subscription.definitionId
	                                                                               error:&error];
	if (definition == nil) {
		[command fail:error];
		return nil;
	}
	WFExecutionEntity *root = [command startProcessInstance:definition
	                                            businessKey:businessKey
	                                              onMessage:messageName
	                                              variables:payload];
	if (root == nil) {
		return nil;
	}
	NSString *processInstanceId = root.processInstanceId;
	if ([root managedObjectContext] != nil && ![root isDeleted]
	    && ![self keep:messageName payload:payload on:root]) {
		return nil;
	}
	return [command failed] ? nil : processInstanceId;
}

- (void)send:(NSString *)messageName
        from:(WFFlowNode *)node
     payload:(NSDictionary *)payload
   execution:(WFExecutionEntity *)execution
{
	WFCommandContext *command = _command;
	NSString *processInstanceId = execution.processInstanceId;
	WFProcessEngine *engine = command.engine;
	[command afterCommit:^{
		[engine wf_messageThrown:messageName variables:payload processInstanceId:processInstanceId];
	}];
	WFExecutionEntity *root = [execution processInstance];
	WFProcessDefinition *definition = [command definitionForExecution:execution];
	if (![self keep:messageName payload:payload on:root]) {
		return;
	}
	for (WFMessageFlow *flow in [definition messageFlowsFrom:node.elementId]) {
		/* A flow that names its message carries that one only. */
		if (flow.messageName != nil && ![flow.messageName isEqualToString:messageName]) {
			continue;
		}
		NSString *name = messageName;
		NSError *error = nil;
		WFProcessDefinition *target = [engine.repositoryService definitionForKey:flow.targetProcessKey
		                                                            inDeployment:definition.deploymentId
		                                                                   error:&error];
		if (target == nil) {
			[command fail:error];
			return;
		}
		/* Without correlation properties, the sender's business key. */
		BOOL keyed = [[target correlationKeysOfMessage:name payload:payload] count] > 0;
		NSArray *recipients = [self recipientsOf:name
		                             businessKey:keyed ? nil : root.businessKey
		                         correlationKeys:nil
		                       processInstanceId:nil
		                                 tenants:[command tenantsReachedFrom:execution]
		                                 payload:payload];
		NSMutableArray *waiting = [NSMutableArray array];
		NSMutableArray *starts = [NSMutableArray array];
		for (WFEventSubscriptionEntity *subscription in recipients) {
			NSString *definitionId = subscription.execution != nil
				? [[command definitionForExecution:subscription.execution] definitionId] : subscription.definitionId;
			/* A start subscription names the process it starts: a flow
			 * to its start event reaches it as one to its pool does. */
			NSString *reached = subscription.execution != nil ? subscription.activityId : nil;
			if (![definitionId isEqualToString:target.definitionId]
			    || (flow.targetId != nil && reached != nil && ![reached isEqualToString:flow.targetId])) {
				continue;
			}
			[subscription.execution != nil ? waiting : starts addObject:subscription];
		}
		NSArray *chosen = [waiting count] > 0 ? waiting : starts;
		if ([chosen count] != 1) {
			[command fail:WFMessageError([NSString stringWithFormat:
				@"message %@ along %@ to %@ reached %lu %@", name, flow.flowId,
				flow.targetId ?: flow.targetProcessKey, (unsigned long)[chosen count],
				[waiting count] > 0 ? @"waiting instances" : @"receivers: one is needed"])];
			return;
		}
		if ([self deliver:name to:[chosen firstObject] businessKey:root.businessKey payload:payload] == nil) {
			return;
		}
	}
}

@end
