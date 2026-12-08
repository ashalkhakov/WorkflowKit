#import "WFCommandContext+Runtime.h"
#import "WFCaseRuntime.h"
#import "WFGatewayBehaviour.h"
#import "WFTaskBehaviour.h"
#import "WFConditionWatcher.h"
#import "WFEventBehaviour.h"
#import "WFThrownEvent.h"
#import "WFJobScheduler.h"
#import "WFCompensation.h"
#import "WFSubProcessBehaviour.h"
#import "WFMultiInstanceBehaviour.h"
#import "WFCallActivityBehaviour.h"
#import "WFCallActivity+Mapping.h"
#import "WFProcessDefinition+Structure.h"
#import "WFEntities.h"
#import "WFIdentity+Internal.h"
#import "WFProcessEngine+Internal.h"
#import "WFFlowElements.h"
#import "WFProcessDefinition.h"
#import "WFCondition.h"
#import "WFDuration.h"
#import "WFTimers.h"
#import "WFFeelInternal.h"
#import "WFDecision.h"
#include <math.h>

static NSString * const WFExecutionName = @"WFExecution";
static NSString * const WFVariableName = @"WFVariable";
static NSString * const WFDataStoreName = @"WFDataStore";
static NSString * const WFTaskName = @"WFTask";
static NSString * const WFSubscriptionName = @"WFEventSubscription";
static NSString * const WFJobName = @"WFJob";
static NSString * const WFExternalTaskName = @"WFExternalTask";
static NSString * const WFIncidentName = @"WFIncident";
static NSString * const WFDefinitionRecordName = @"WFDefinitionRecord";
static NSString * const WFIdentityLinkName = @"WFIdentityLink";

static NSError *
WFCommandError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain
	                           code:code
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}


@interface WFDelegateTask ()
@property (nonatomic, strong) WFTaskEntity *row;
@end

@implementation WFDelegateExecution

- (instancetype)initWithCommand:(WFCommandContext *)command execution:(WFExecutionEntity *)execution
{
	self = [super init];
	if (self) {
		_command = command;
		_execution = execution;
		_processInstanceId = [execution.processInstanceId copy];
		_businessKey = [[execution processInstance].businessKey copy];
		_processDefinitionId = [execution.definitionId copy];
		_activityInstanceId = [execution.activityInstanceId copy];
		_fields = @{};
	}
	return self;
}

- (instancetype)initWithCommand:(WFCommandContext *)command caseExecution:(WFCaseExecutionEntity *)execution
{
	self = [super init];
	if (self) {
		_command = command;
		_caseExecution = execution;
		_caseInstanceId = [execution.caseInstanceId copy];
		_caseExecutionId = [execution.caseExecutionId copy];
		_caseDefinitionId = [execution.definitionId copy];
		_activityId = [execution.activityId copy];
		_businessKey = [[command.cases caseInstanceWithId:execution.caseInstanceId].businessKey copy];
		_fields = @{};
	}
	return self;
}

- (NSDictionary *)variables
{
	if (self.caseExecution != nil) {
		return [self.command.cases caseVariablesOfInstance:self.caseInstanceId];
	}
	return [self.command visibleVariables:self.execution];
}

- (id)variableNamed:(NSString *)name
{
	return [[self variables] objectForKey:name];
}

- (NSDictionary *)localVariables
{
	if (self.caseExecution != nil) {
		return [self variables];
	}
	NSMutableDictionary *variables = [NSMutableDictionary dictionary];
	for (WFVariableEntity *variable in self.execution.variables) {
		if (![variable isDeleted]) {
			[variables setObject:[variable wf_value] ?: [NSNull null] forKey:variable.name];
		}
	}
	return variables;
}

- (BOOL)storable:(id)value named:(NSString *)name error:(NSError **)error
{
	if (name != nil && [WFCommandContext isStorableValue:value ?: [NSNull null]]) {
		return YES;
	}
	if (error != NULL) {
		*error = WFCommandError(WFErrorInvalidState,
			[NSString stringWithFormat:@"variable %@ is not a value the engine stores", name]);
	}
	return NO;
}

- (BOOL)setVariable:(NSString *)name value:(id)value error:(NSError **)error
{
	if (self.caseExecution != nil) {
		return [self storable:value named:name error:error]
			&& [self.command.cases setCaseVariables:@{ name: value ?: [NSNull null] } on:self.caseExecution];
	}
	return [self storable:value named:name error:error]
		&& [self.command setVariables:@{ name: value ?: [NSNull null] } from:self.execution];
}

- (BOOL)setLocalVariable:(NSString *)name value:(id)value error:(NSError **)error
{
	if (self.caseExecution != nil) {
		return [self setVariable:name value:value error:error];
	}
	return [self storable:value named:name error:error]
		&& [self.command setLocal:name value:value ?: [NSNull null] on:self.execution];
}

@end

@implementation WFDelegateTask

- (NSString *)taskId
{
	return self.row.taskId;
}

- (NSString *)name
{
	return self.row.name;
}

- (NSString *)taskDefinitionKey
{
	return self.row.taskDefinitionKey;
}

- (NSString *)assignee
{
	return self.row.assignee;
}

- (void)setAssignee:(NSString *)assignee
{
	self.row.assignee = assignee;
	[self.command.history task:self.row.taskId assignedTo:assignee];
}

- (NSInteger)priority
{
	return self.row.priority;
}

- (void)setPriority:(NSInteger)priority
{
	self.row.priority = (int32_t)priority;
}

- (NSDate *)dueDate
{
	return self.row.dueDate;
}

- (void)setDueDate:(NSDate *)dueDate
{
	self.row.dueDate = dueDate;
}

@end

@implementation WFCommandContext
{
	NSMutableArray *_agenda;
	NSMutableArray *_afterCommit;
	NSError *_failure;
	NSMutableDictionary *_definitions;
	/* Instances a message started at an instantiating receive task. */
	NSMutableSet *_messageStarts;
	/* Variable changes conditional events have yet to see: @[owner
	 * execution, name, "create" or "update"]. */
}

- (instancetype)initWithEngine:(WFProcessEngine *)engine
{
	self = [super init];
	if (self) {
		_engine = engine;
		_context = [engine.store newCommandContext];
		_agenda = [NSMutableArray array];
		_afterCommit = [NSMutableArray array];
		_definitions = [NSMutableDictionary dictionary];
		_messageStarts = [NSMutableSet set];
		_history = [[WFHistoryRecorder alloc] initWithCommand:self];
		_conditions = [[WFConditionWatcher alloc] initWithCommand:self];
		_jobs = [[WFJobScheduler alloc] initWithCommand:self];
		_messages = [[WFMessageCorrelation alloc] initWithCommand:self];
		_cases = [[WFCaseRuntime alloc] initWithCommand:self];
		_compensation = [[WFCompensation alloc] initWithCommand:self];
	}
	return self;
}

+ (NSString *)newId
{
	return [[NSUUID UUID] UUIDString];
}

+ (BOOL)isStorableValue:(id)value
{
	if (value == nil || value == [NSNull null]
	    || [value isKindOfClass:[NSString class]]
	    || [value isKindOfClass:[NSNumber class]]
	    || [value isKindOfClass:[NSDate class]]
	    || [value isKindOfClass:[NSData class]]) {
		return YES;
	}
	return ([value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSDictionary class]])
		&& [NSJSONSerialization isValidJSONObject:value];
}

+ (BOOL)areStorableVariables:(NSDictionary *)variables error:(NSError **)error
{
	for (NSString *name in variables) {
		if (![name isKindOfClass:[NSString class]]
		    || ![self isStorableValue:[variables objectForKey:name]]) {
			if (error != NULL) {
				*error = WFCommandError(WFErrorInvalidState,
					[NSString stringWithFormat:
						@"variable %@ is not a value the engine stores", name]);
			}
			return NO;
		}
	}
	return YES;
}

#pragma mark - Running

- (BOOL)failed
{
	return _failure != nil;
}

- (void)fail:(NSError *)error
{
	if (_failure == nil) {
		_failure = error ?: WFCommandError(WFErrorInvalidState, @"command failed");
	}
}

- (void)afterCommit:(void (^)(void))block
{
	[_afterCommit addObject:[block copy]];
}

- (void)schedule:(void (^)(void))operation
{
	[_agenda addObject:[operation copy]];
}

/* Removed since the operation was scheduled: a terminate end event or an
 * interruption took it away. Its operations have nothing left to do. */
static BOOL
WFGone(NSManagedObject *object)
{
	return [object isDeleted] || [object managedObjectContext] == nil;
}

- (void)runAgenda
{
	while ([_agenda count] > 0 && _failure == nil) {
		void (^operation)(void) = [_agenda objectAtIndex:0];
		[_agenda removeObjectAtIndex:0];
		operation();
	}
}

- (NSError *)translateSaveError:(NSError *)error
{
	NSInteger code = [error code];
	if ([[error domain] isEqualToString:NSCocoaErrorDomain]
	    && (code == NSManagedObjectMergeError
	        || code == NSPersistentStoreSaveConflictsError
	        || code == NSManagedObjectConstraintMergeError)) {
		return [NSError errorWithDomain:WFErrorDomain
		                           code:WFErrorConflict
		                       userInfo:@{
			NSLocalizedDescriptionKey:
				@"another command changed the same data first; nothing was committed",
			NSUnderlyingErrorKey: error }];
	}
	return error;
}

- (BOOL)execute:(BOOL (^)(WFCommandContext *, NSError **))body error:(NSError **)error
{
	__block BOOL ok = NO;
	__block NSError *localError = nil;
	[_context performBlockAndWait:^{
		NSError *bodyError = nil;
		@try {
			ok = body(self, &bodyError);
			if (ok) {
				[self runAgenda];
				if (self->_failure != nil) {
					ok = NO;
					bodyError = self->_failure;
				}
			} else if (bodyError == nil) {
				bodyError = self->_failure;
			}
			if (ok) {
				ok = [self->_context save:&bodyError];
				if (!ok) {
					bodyError = [self translateSaveError:bodyError];
				}
			}
		} @catch (NSException *exception) {
			ok = NO;
			/* A row another command deleted after this one loaded it. */
			bodyError = [[exception name] isEqualToString:NSObjectInaccessibleException]
				? [NSError errorWithDomain:WFErrorDomain code:WFErrorConflict userInfo:@{
					NSLocalizedDescriptionKey:
						@"another command removed what this one read; nothing was committed" }]
				: WFCommandError(WFErrorInvalidState,
					[NSString stringWithFormat:@"%@: %@", [exception name], [exception reason]]);
		}
		if (!ok) {
			[self->_context rollback];
		}
		[self->_context reset];
		localError = bodyError;
	}];
	if (ok) {
		for (void (^block)(void) in _afterCommit) {
			block();
		}
	} else if (error != NULL) {
		*error = localError;
	}
	return ok;
}

#pragma mark - Rows

- (NSArray *)fetch:(NSString *)entity
         predicate:(NSPredicate *)predicate
              sort:(NSArray *)sort
             limit:(NSUInteger)limit
{
	NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:entity];
	[request setPredicate:predicate];
	[request setSortDescriptors:sort];
	if (limit > 0) {
		[request setFetchLimit:limit];
	}
	return [_context executeFetchRequest:request error:NULL] ?: @[];
}

- (id)insert:(NSString *)entity
{
	return [NSEntityDescription insertNewObjectForEntityForName:entity
	                                     inManagedObjectContext:_context];
}

/* The tenant of a process instance, running or in history. */
- (NSString *)tenantOfInstance:(NSString *)processInstanceId
{
	if (processInstanceId == nil) {
		return nil;
	}
	WFExecutionEntity *root = [[self fetch:WFExecutionName
	                             predicate:[NSPredicate predicateWithFormat:@"executionId == %@", processInstanceId]
	                                  sort:nil
	                                 limit:1] lastObject];
	if (root != nil) {
		return root.tenantId;
	}
	return [_history tenantOfEndedInstance:processInstanceId];
}

- (void)remove:(NSManagedObject *)object
{
	[_context deleteObject:object];
}

- (WFProcessDefinition *)definitionForExecution:(WFExecutionEntity *)execution
{
	NSString *definitionId = execution.definitionId;
	WFProcessDefinition *definition = [_definitions objectForKey:definitionId];
	if (definition == nil) {
		NSError *error = nil;
		definition = [self.engine.repositoryService definitionWithId:definitionId error:&error];
		if (definition == nil) {
			[self fail:error];
			return nil;
		}
		[_definitions setObject:definition forKey:definitionId];
	}
	return definition;
}

- (WFFlowNode *)node:(NSString *)activityId of:(WFExecutionEntity *)execution
{
	WFFlowNode *node = [[self definitionForExecution:execution] flowNodeWithId:activityId];
	if (node == nil) {
		[self fail:WFCommandError(WFErrorUnknownElement,
			[NSString stringWithFormat:@"no activity %@ in the definition", activityId])];
	}
	return node;
}

- (WFProcessDefinition *)scopeOf:(NSString *)activityId execution:(WFExecutionEntity *)execution
{
	return [[self definitionForExecution:execution] scopeOfFlowNode:activityId];
}

- (WFExecutionEntity *)newChildOf:(WFExecutionEntity *)parent concurrent:(BOOL)concurrent
{
	WFExecutionEntity *child = [self insert:WFExecutionName];
	child.executionId = [WFCommandContext newId];
	child.processInstanceId = parent.processInstanceId;
	child.definitionId = parent.definitionId;
	child.tenantId = parent.tenantId;
	child.isConcurrent = concurrent;
	child.isScope = !concurrent;
	child.isActive = YES;
	child.parent = parent;
	return child;
}

/* The execution that holds the concurrent paths this one is part of. */
- (WFExecutionEntity *)levelOf:(WFExecutionEntity *)execution
{
	return execution.isConcurrent ? execution.parent : execution;
}

- (NSArray<WFExecutionEntity *> *)pathsAt:(WFExecutionEntity *)level
{
	NSArray *paths = [level concurrentChildren];
	return [paths count] > 0 ? paths : @[ level ];
}

#pragma mark - Starting and entering

- (WFExecutionEntity *)startProcessInstance:(WFProcessDefinition *)definition
                                businessKey:(NSString *)businessKey
                                  variables:(NSDictionary *)variables
                                 startEvent:(WFEvent *)startEvent
{
	return [self startProcessInstance:definition businessKey:businessKey variables:variables
	                       startEvent:startEvent superExecution:nil];
}

- (WFExecutionEntity *)startProcessInstance:(WFProcessDefinition *)definition
                                businessKey:(NSString *)businessKey
                                  variables:(NSDictionary *)variables
                                 startEvent:(WFEvent *)startEvent
                             superExecution:(WFExecutionEntity *)superExecution
{
	return [self startProcessInstance:definition businessKey:businessKey variables:variables
	                       startEvent:startEvent part:nil superExecution:superExecution];
}

/* part is what started the instance: its start event, or the part of a
 * multiple one; nil when the API or a call activity started it. What the
 * trigger brought, variables, goes through the start's outputs, as a catch
 * event's does. Started by one part of a parallel multiple start, the
 * instance waits at the start for the others: BPMN 2.0.2 13.2 has the
 * later triggers go to the instance the first one created. Started any
 * other way it passes the start, as from any. */
- (WFExecutionEntity *)startProcessInstance:(WFProcessDefinition *)definition
                                businessKey:(NSString *)businessKey
                                  variables:(NSDictionary *)variables
                                 startEvent:(WFEvent *)startEvent
                                       part:(WFEvent *)part
                             superExecution:(WFExecutionEntity *)superExecution
{
	WFFlowNode *start = startEvent ?: [definition startEvent] ?: [definition instantiatingTask];
	if (start == nil) {
		[self fail:WFCommandError(WFErrorInvalidDefinition, [[definition startEvents] count] > 1
			? [NSString stringWithFormat:@"%@ has several start events and no none start event: "
			                              @"its messages, signals, timers or conditions start it", definition.processId]
			: @"the definition has no start event")];
		return nil;
	}
	/* However it is started -- by the API, a message, a signal, a timer or
	 * a call activity -- a suspended definition starts nothing. */
	if ([self isDefinitionSuspended:definition.definitionId]) {
		[self fail:WFCommandError(WFErrorSuspended, [NSString stringWithFormat:
			@"%@ version %ld is suspended", definition.processId, (long)definition.version])];
		return nil;
	}
	[_definitions setObject:definition forKey:definition.definitionId];
	WFExecutionEntity *root = [self insert:WFExecutionName];
	root.executionId = [WFCommandContext newId];
	root.processInstanceId = root.executionId;
	root.definitionId = definition.definitionId;
	root.tenantId = definition.tenantId;
	root.businessKey = businessKey;
	root.isScope = YES;
	root.isActive = YES;
	root.superExecution = superExecution;
	root.superProcessInstanceId = superExecution.processInstanceId;
	if (superExecution == nil) {
		[_span setAttribute:definition.processId forKey:@"workflow.process_definition.key"];
		[_span setAttribute:root.processInstanceId forKey:@"workflow.process_instance.id"];
	}

	[_history processInstanceStarted:root definition:definition];

	if (!(part != nil ? [self setPayload:variables of:start on:root] : [self setVariables:variables from:root])
	    || ![self fire:definition.executionListeners event:WFListenerEventStart on:root activity:nil canceled:NO]) {
		return nil;
	}
	[self beginScope:definition on:root];
	if (part != nil && [start isKindOfClass:[WFEvent class]] && [(WFEvent *)start isParallelMultiple]) {
		for (WFEvent *other in [(WFEvent *)start parts]) {
			if (other != part) {
				[self armStartPart:other on:root];
			}
		}
	}
	[self schedule:^{
		if (!WFGone(root)) {
			[self enter:start execution:root];
		}
	}];
	return root;
}

/* An instance waits for a part of its parallel multiple start: a message
 * or signal as any catch event does, the definition's timer start as a
 * subscription that names the start event. */
- (void)armStartPart:(WFEvent *)part on:(WFExecutionEntity *)root
{
	if (part.trigger == WFEventTriggerTimer) {
		[self subscribe:root type:WFEventTypeTimerStart name:part.elementId activity:part.elementId];
	} else {
		[self arm:part on:root];
	}
}

/* The part of a multiple start event with that trigger and name: what
 * started the instance. Any other start event is its own. */
- (WFEvent *)partOf:(WFEvent *)start trigger:(WFEventTrigger)trigger name:(NSString *)name
{
	if (start.trigger != WFEventTriggerMultiple) {
		return start;
	}
	for (WFEvent *part in start.parts) {
		if (part.trigger == trigger && (trigger == WFEventTriggerTimer
		    || [(trigger == WFEventTriggerMessage ? part.messageName : part.signalName) isEqualToString:name])) {
			return part;
		}
	}
	return nil;
}

- (NSString *)processWaitingToStartOn:(WFEventSubscriptionEntity *)subscription
{
	WFExecutionEntity *root = subscription.execution;
	if (root == nil || root.parent != nil || [root isDeleted]) {
		return nil;
	}
	WFProcessDefinition *definition = [self definitionForExecution:root];
	WFFlowNode *node = [definition flowNodeWithId:subscription.activityId];
	WFEvent *start = [node isKindOfClass:[WFEvent class]] ? (WFEvent *)node : nil;
	if (start.kind != WFEventKindStart || !start.isParallelMultiple
	    || ![root.activityId isEqualToString:start.elementId]) {
		return nil;
	}
	return definition.processId;
}

- (WFExecutionEntity *)startProcessInstance:(WFProcessDefinition *)definition
                                businessKey:(NSString *)businessKey
                                  onMessage:(NSString *)messageName
                                  variables:(NSDictionary *)variables
{
	WFEvent *start = [definition startEventTriggeredBy:WFEventTriggerMessage name:messageName];
	WFExecutionEntity *root = [self startProcessInstance:definition businessKey:businessKey variables:variables
	                                          startEvent:start
	                                                part:start != nil ? [self partOf:start trigger:WFEventTriggerMessage
	                                                                           name:messageName] : nil
	                                      superExecution:nil];
	if (root != nil && [[definition startEvents] count] == 0) {
		[_messageStarts addObject:root.processInstanceId];
	}
	return root;
}

/* Is this the scope execution created for a task with boundary events? */
- (BOOL)isActivityScope:(WFExecutionEntity *)execution node:(WFFlowNode *)node
{
	return execution.isScope && execution.parent != nil
		&& ![node isKindOfClass:[WFSubProcess class]]
		&& !execution.parent.isMultiInstanceBody
		&& [execution.parent.activityId isEqualToString:node.elementId];
}

/* The path enters the node: now, or in a job for asyncBefore. */
- (void)enter:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	/* A multi-instance activity's asyncBefore is each instance's; the
	 * loop characteristics' is its body's. */
	BOOL body = node.multiInstance != nil && ![execution isInstanceOf:node.elementId];
	if (body ? node.multiInstance.isAsyncBefore : node.isAsyncBefore) {
		/* The command stops here; a job enters the node. */
		execution.activityId = node.elementId;
		execution.activityInstanceId = [WFCommandContext newId];
		execution.isActive = YES;
		[_jobs job:WFJobTypeAsyncBefore execution:execution node:node due:[NSDate date]
		    exclusive:body ? node.multiInstance.isExclusive : node.isExclusive];
		return;
	}
	[self enterNow:node execution:execution];
}

- (void)enterNow:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	if ([execution isInstanceOf:node.elementId]) {
		[[WFMultiInstanceBehaviour behaviourOf:node command:self] startInstance:execution];
		return;
	}
	if (node.multiInstance != nil) {
		[[WFMultiInstanceBehaviour behaviourOf:node command:self] enter:execution];
		return;
	}
	WFProcessDefinition *scope = [self scopeOf:node.elementId execution:execution];
	execution.activityId = node.elementId;
	execution.activityInstanceId = [WFCommandContext newId];
	execution.isActive = YES;
	[_history activityStarted:node execution:execution];
	if (![scope wf_isScopeActivity:node]) {
		if ([self fire:node.executionListeners event:WFListenerEventStart on:execution activity:node.elementId
		      canceled:NO]) {
			[self execute:node scope:scope execution:execution];
		}
		return;
	}
	/* A scope activity runs in a child scope execution: its boundary
	 * subscriptions and timers hang there, and interrupting it removes
	 * exactly that subtree. */
	WFExecutionEntity *inner = [self newChildOf:execution concurrent:NO];
	execution.isActive = NO;
	if (![self mapInputsOf:node from:execution into:inner]) {
		return;
	}
	[self armBoundaryEventsOf:node scope:scope on:inner];
	if (![self fire:node.executionListeners event:WFListenerEventStart on:inner activity:node.elementId canceled:NO]) {
		return;
	}
	if ([node isKindOfClass:[WFSubProcess class]]) {
		[[WFSubProcessBehaviour behaviourOf:(WFSubProcess *)node command:self] start:inner];
		return;
	}
	inner.activityId = node.elementId;
	inner.activityInstanceId = execution.activityInstanceId;
	[self execute:node scope:scope execution:inner];
}

/* The activity's message, signal and timer boundary events wait on its
 * scope execution. */
- (void)armBoundaryEventsOf:(WFFlowNode *)node
                      scope:(WFProcessDefinition *)scope
                         on:(WFExecutionEntity *)inner
{
	for (WFEvent *boundary in [scope boundaryEventsAttachedTo:node.elementId]) {
		[self arm:boundary on:inner];
	}
}

/* The event waits on the execution for its message, signal, timer or
 * condition; a multiple event for each of its parts'. Others wait for
 * nothing here. */
- (void)arm:(WFEvent *)event on:(WFExecutionEntity *)execution
{
	if (event.trigger == WFEventTriggerMultiple) {
		for (WFEvent *part in event.parts) {
			[self arm:part on:execution];
		}
	} else if (event.trigger == WFEventTriggerMessage) {
		[self subscribe:execution message:event.messageName activity:event.elementId];
	} else if (event.trigger == WFEventTriggerSignal) {
		[self subscribe:execution type:WFEventTypeSignal name:event.signalName activity:event.elementId];
	} else if (event.trigger == WFEventTriggerTimer) {
		[_jobs timerFor:event on:execution];
	} else if (event.trigger == WFEventTriggerConditional) {
		[_conditions waitFor:event on:execution];
	}
}

/* The event stops waiting on the execution. */
- (void)disarm:(NSString *)activityId on:(WFExecutionEntity *)execution
{
	for (WFEventSubscriptionEntity *subscription in [execution.eventSubscriptions allObjects]) {
		if (![subscription isDeleted] && [subscription.activityId isEqualToString:activityId]) {
			[self remove:subscription];
		}
	}
	for (WFJobEntity *job in [execution.jobs allObjects]) {
		if (![job isDeleted] && [job.jobType isEqualToString:WFJobTypeTimer]
		    && [job.activityId isEqualToString:activityId]) {
			[_history job:job loggedAs:WFJobLogStateDeleted];
			[self remove:job];
		}
	}
}

/* A message or signal throw, or each part of a multiple one. What it
 * carries is its inputs (its data input associations), evaluated where it
 * is; without any, a message carries the variables there, and a signal
 * nothing. */
- (void)throwParts:(WFEvent *)event execution:(WFExecutionEntity *)execution
{
	NSDictionary *inputs = nil;
	if ([event.inputParameters count] > 0) {
		NSDictionary *variables = [self variablesOf:event seenFrom:execution];
		NSMutableDictionary *values = [NSMutableDictionary dictionary];
		for (WFParameter *parameter in event.inputParameters) {
			[values setObject:parameter.expression != nil ? [parameter.expression valueWithVariables:variables]
				: [NSNull null] forKey:parameter.name];
		}
		inputs = values;
	}
	for (WFEvent *part in event.trigger == WFEventTriggerMultiple ? event.parts : @[ event ]) {
		if (part.trigger == WFEventTriggerMessage) {
			[_messages send:part.messageName from:part payload:inputs ?: [self visibleVariables:execution]
			      execution:execution];
		} else if (part.trigger == WFEventTriggerSignal) {
			[self broadcastSignal:part.signalName variables:inputs processInstanceId:nil
			              tenants:[self tenantsReachedFrom:execution]];
		}
	}
}

- (BOOL)takeMessageStartOf:(NSString *)processInstanceId
{
	if (processInstanceId == nil || ![_messageStarts containsObject:processInstanceId]) {
		return NO;
	}
	[_messageStarts removeObject:processInstanceId];
	return YES;
}

- (void)execute:(WFFlowNode *)node
          scope:(WFProcessDefinition *)scope
      execution:(WFExecutionEntity *)execution
{
	if ([node isKindOfClass:[WFEvent class]]) {
		[[WFEventBehaviour behaviourOf:(WFEvent *)node command:self] execute:execution];
	} else if ([node isKindOfClass:[WFTask class]]) {
		[[WFTaskBehaviour behaviourOf:(WFTask *)node command:self] execute:execution];
	} else if ([node isKindOfClass:[WFGateway class]]) {
		[[WFGatewayBehaviour behaviourOf:(WFGateway *)node scope:scope command:self] arrive:execution];
	} else if ([node isKindOfClass:[WFCallActivity class]]) {
		[[WFCallActivityBehaviour behaviourOf:(WFCallActivity *)node command:self] execute:execution];
	} else {
		[self fail:WFCommandError(WFErrorUnknownElement,
			[NSString stringWithFormat:@"%@ cannot be executed", node.elementId])];
	}
}

#pragma mark - Events

#pragma mark - Delegates and listeners

/* The reference's fields, evaluated over the variables on the path. */
- (NSDictionary *)fieldsOf:(WFDelegateReference *)reference execution:(WFExecutionEntity *)execution
{
	if ([reference.fields count] == 0) {
		return @{};
	}
	return [self fieldsOf:reference variables:[self visibleVariables:execution]];
}

- (NSDictionary *)fieldsOf:(WFDelegateReference *)reference variables:(NSDictionary *)variables
{
	NSMutableDictionary *fields = [NSMutableDictionary dictionary];
	for (WFParameter *field in reference.fields) {
		[fields setObject:[field.expression valueWithVariables:variables] forKey:field.name];
	}
	return fields;
}

/* Finds what the reference names and calls it; NO, with an error, when it
 * cannot be found, fails, or raises. */
- (BOOL)call:(WFDelegateReference *)reference
    protocol:(Protocol *)protocol
      fields:(NSDictionary *)fields
       error:(NSError **)error
      invoke:(BOOL (^)(id delegate, NSError **error))invoke
{
	NSError *problem = nil;
	id delegate = [self.engine wf_delegateFor:reference protocol:protocol error:&problem];
	BOOL ok = NO;
	if (delegate != nil) {
		@try {
			/* A fresh instance of a class is given its fields as well. */
			if (reference.className != nil) {
				for (NSString *name in fields) {
					NSString *setter = [NSString stringWithFormat:@"set%@%@:",
						[[name substringToIndex:1] uppercaseString], [name substringFromIndex:1]];
					if ([delegate respondsToSelector:NSSelectorFromString(setter)]) {
						id value = [fields objectForKey:name];
						[delegate setValue:value == [NSNull null] ? nil : value forKey:name];
					}
				}
			}
			ok = invoke(delegate, &problem);
		} @catch (NSException *exception) {
			problem = WFCommandError(WFErrorHandler, [NSString stringWithFormat:@"%@ raised %@: %@",
				reference, [exception name], [exception reason]]);
			ok = NO;
		}
		if (!ok && problem == nil) {
			problem = WFCommandError(WFErrorHandler, [NSString stringWithFormat:@"%@ failed without saying why", reference]);
		}
	}
	if (!ok && error != NULL) {
		*error = problem;
	}
	return ok;
}

/* The listeners for the event, in order, on the path. NO, with the
 * command failed, when one fails. */
- (BOOL)fire:(NSArray<WFListener *> *)listeners
       event:(WFListenerEvent)event
          on:(WFExecutionEntity *)execution
    activity:(NSString *)activityId
    canceled:(BOOL)canceled
{
	for (WFListener *listener in listeners) {
		if (listener.event != event || _failure != nil) {
			continue;
		}
		WFDelegateExecution *context = [[WFDelegateExecution alloc] initWithCommand:self execution:execution];
		context.activityId = activityId;
		context.eventName = [WFListener nameOfEvent:event];
		context.canceled = canceled;
		context.fields = [self fieldsOf:listener.delegate execution:execution];
		NSError *error = nil;
		if (![self call:listener.delegate protocol:@protocol(WFExecutionListener) fields:context.fields error:&error
		         invoke:^BOOL(id delegate, NSError **callError) {
			return [delegate notifyWithExecution:context error:callError];
		}]) {
			[self fail:WFCommandError(WFErrorHandler, [NSString stringWithFormat:@"the %@ listener on %@: %@",
				context.eventName, activityId ?: [[self definitionForExecution:execution] processId],
				[error localizedDescription]])];
			return NO;
		}
	}
	return _failure == nil;
}

/* A user task's listeners for the event. */
- (BOOL)fireTaskListeners:(WFListenerEvent)event task:(WFTaskEntity *)row
{
	WFExecutionEntity *execution = row.execution;
	/* A case's human task: its plan item's work. */
	WFCaseExecutionEntity *caseExecution = execution == nil && row.caseInstanceId != nil
		? [self.cases caseExecutionOfTask:row] : nil;
	WFFlowNode *node = execution != nil ? [self node:row.taskDefinitionKey of:execution]
		: caseExecution != nil ? [self.cases workOfTask:row] : nil;
	if (![node isKindOfClass:[WFTask class]]) {
		return YES;
	}
	for (WFListener *listener in [(WFTask *)node taskListeners]) {
		if (listener.event != event || _failure != nil) {
			continue;
		}
		WFDelegateTask *context = caseExecution != nil
			? [[WFDelegateTask alloc] initWithCommand:self caseExecution:caseExecution]
			: [[WFDelegateTask alloc] initWithCommand:self execution:execution];
		context.row = row;
		context.activityId = row.taskDefinitionKey;
		context.eventName = [WFListener nameOfEvent:event];
		context.fields = caseExecution != nil
			? [self fieldsOf:listener.delegate variables:[self.cases caseVariablesOfInstance:row.caseInstanceId]]
			: [self fieldsOf:listener.delegate execution:execution];
		NSError *error = nil;
		if (![self call:listener.delegate protocol:@protocol(WFTaskListener) fields:context.fields error:&error
		         invoke:^BOOL(id delegate, NSError **callError) {
			return [delegate notifyWithTask:context error:callError];
		}]) {
			[self fail:WFCommandError(WFErrorHandler, [NSString stringWithFormat:@"the %@ task listener on %@: %@",
				context.eventName, row.taskDefinitionKey, [error localizedDescription]])];
			return NO;
		}
	}
	return _failure == nil;
}

- (BOOL)taskAssigned:(WFTaskEntity *)row
{
	return [self fireTaskListeners:WFListenerEventAssignment task:row];
}

- (BOOL)taskCompleting:(WFTaskEntity *)row
{
	return [self fireTaskListeners:WFListenerEventComplete task:row];
}

/* A service, send or business rule task's delegate: done, the task is
 * left; a BPMN error is thrown from it; any other failure fails the
 * command. */
/* An activity's end listeners as it is canceled: once per activity
 * instance, on the execution that holds it, and per instance of a
 * multi-instance activity rather than for its body. */
- (void)fireCanceledEndOf:(WFExecutionEntity *)execution
{
	NSString *activityInstanceId = execution.activityInstanceId;
	if (execution.activityId == nil || activityInstanceId == nil
	    || [execution.parent.activityInstanceId isEqualToString:activityInstanceId]) {
		return;
	}
	WFFlowNode *node = [self node:execution.activityId of:execution];
	if (node == nil || (node.multiInstance != nil && ![execution isInstanceOf:node.elementId])) {
		return;
	}
	[self fire:node.executionListeners event:WFListenerEventEnd on:execution activity:node.elementId canceled:YES];
}

#pragma mark - Subscriptions, incidents and triggers

- (void)subscribe:(WFExecutionEntity *)execution
          message:(NSString *)messageName
         activity:(NSString *)activityId
{
	[self subscribe:execution type:WFEventTypeMessage name:messageName activity:activityId];
}

- (WFEventSubscriptionEntity *)subscribe:(WFExecutionEntity *)execution
                                    type:(NSString *)eventType
                                    name:(NSString *)eventName
                                activity:(NSString *)activityId
{
	WFEventSubscriptionEntity *subscription = [self insert:WFSubscriptionName];
	subscription.subscriptionId = [WFCommandContext newId];
	subscription.eventType = eventType;
	subscription.eventName = eventName;
	subscription.activityId = activityId;
	subscription.processInstanceId = execution.processInstanceId;
	subscription.tenantId = execution.tenantId;
	subscription.createdAt = [NSDate date];
	subscription.sequence = [self.engine wf_nextSequence];
	subscription.execution = execution;
	return subscription;
}

- (void)deliverSubscription:(WFEventSubscriptionEntity *)subscription
                  variables:(NSDictionary *)variables
{
	WFExecutionEntity *execution = subscription.execution;
	WFFlowNode *node = [self node:subscription.activityId of:execution];
	if (node == nil) {
		return;
	}
	[self event:node triggeredOn:execution subscription:subscription payload:variables];
}

- (void)raiseIncident:(NSString *)type
        configuration:(NSString *)configuration
              message:(NSString *)message
           activityId:(NSString *)activityId
    processInstanceId:(NSString *)processInstanceId
            execution:(WFExecutionEntity *)execution
{
	WFIncidentEntity *incident = [self insert:WFIncidentName];
	incident.incidentId = [WFCommandContext newId];
	incident.incidentType = type;
	incident.configuration = configuration;
	incident.message = message;
	incident.activityId = activityId;
	incident.processInstanceId = processInstanceId;
	incident.tenantId = execution != nil ? execution.tenantId : [self tenantOfInstance:processInstanceId];
	incident.createdAt = [NSDate date];
	incident.execution = execution;
	[_history incidentRaised:incident];
}

- (void)resolveIncidentsFor:(NSString *)configuration
{
	for (WFIncidentEntity *incident in [self fetch:WFIncidentName
	                                     predicate:[NSPredicate predicateWithFormat:
	                                         @"configuration == %@", configuration]
	                                          sort:nil
	                                         limit:0]) {
		[_history incident:incident.incidentId endedAs:WFIncidentStateResolved];
		[self remove:incident];
	}
}

/* What came with an event -- a message's or signal's variables -- set
 * where the execution is; or, for a catch event with outputs (its data
 * output associations), only what they give, evaluated over it. */
- (BOOL)setPayload:(NSDictionary *)payload of:(WFFlowNode *)node on:(WFExecutionEntity *)execution
{
	if (![node isKindOfClass:[WFEvent class]] || [node.outputParameters count] == 0) {
		return [payload count] == 0 || [self setVariables:payload from:execution];
	}
	NSMutableDictionary *variables = [[self variablesOf:node seenFrom:execution] mutableCopy];
	[variables addEntriesFromDictionary:payload ?: @{}];
	NSMutableDictionary *outputs = [NSMutableDictionary dictionary];
	for (WFParameter *parameter in node.outputParameters) {
		[outputs setObject:parameter.expression != nil ? [parameter.expression valueWithVariables:variables]
			: [NSNull null] forKey:parameter.name];
	}
	return [self setOutputs:outputs of:node from:execution];
}

- (void)event:(WFFlowNode *)node
  triggeredOn:(WFExecutionEntity *)execution
 subscription:(WFEventSubscriptionEntity *)subscription
{
	[self event:node triggeredOn:execution subscription:subscription payload:nil];
}

/* What a path waits for has come: an event, or a receive task's
 * message, with what came with it. */
- (void)event:(WFFlowNode *)node
  triggeredOn:(WFExecutionEntity *)execution
 subscription:(WFEventSubscriptionEntity *)subscription
      payload:(NSDictionary *)payload
{
	if (![self setPayload:payload of:node on:execution]) {
		return;
	}
	if ([node isKindOfClass:[WFEvent class]]) {
		[[WFEventBehaviour behaviourOf:(WFEvent *)node command:self] triggeredOn:execution subscription:subscription];
		return;
	}
	/* A receive task, which may be a scope of its own. */
	if ([WFGatewayBehaviour event:node cameAfterGatewayOf:execution command:self]) {
		if (_failure == nil) {
			[self leave:node execution:execution];
		}
		return;
	}
	if (subscription != nil) {
		[self remove:subscription];
	}
	[self completeActivity:execution];
}

/* inner is the scope execution of the activity the boundary event is on. */
- (void)boundary:(WFEvent *)boundary
         firedOn:(WFExecutionEntity *)inner
    subscription:(WFEventSubscriptionEntity *)subscription
{
	WFExecutionEntity *host = inner.parent;
	if (boundary.isInterrupting) {
		[self cancelSubtree:inner];
		[self fireCanceledEndOf:host];
		/* The interrupted activity's own instance: the host's, which for a
		 * subprocess is not the scope's. */
		[_history activityEnded:host.activityInstanceId canceled:YES];
		[self remove:inner];
		host.isActive = YES;
		[self pass:boundary on:host];
		return;
	}
	/* Non-interrupting: the activity goes on, and the boundary's flow runs
	 * beside it. A message boundary stays armed; a timer has fired. */
	WFExecutionEntity *path = nil;
	if (host.isConcurrent) {
		path = [self newChildOf:host.parent concurrent:YES];
	} else {
		/* The host path becomes one of two concurrent paths. */
		WFExecutionEntity *moved = [self newChildOf:host concurrent:YES];
		moved.activityId = host.activityId;
		moved.activityInstanceId = host.activityInstanceId;
		moved.isActive = NO;
		inner.parent = moved;
		host.activityId = nil;
		host.activityInstanceId = nil;
		host.isActive = NO;
		path = [self newChildOf:host concurrent:YES];
	}
	[self pass:boundary on:path];
}

/* The path has left the activity for the boundary event: it passes the
 * event now, or, with asyncBefore, in a job. */
- (void)pass:(WFEvent *)boundary on:(WFExecutionEntity *)path
{
	path.activityId = boundary.elementId;
	if (boundary.isAsyncBefore) {
		path.activityInstanceId = nil;
		[_jobs job:WFJobTypeAsyncBefore execution:path node:boundary due:[NSDate date]];
		return;
	}
	path.activityInstanceId = [WFCommandContext newId];
	[_history activityStarted:boundary execution:path];
	[self leave:boundary execution:path];
}

- (void)throwBpmnError:(NSString *)errorCode fromExecution:(WFExecutionEntity *)execution
{
	if ([[WFThrownEvent throwing:WFEventTriggerError code:errorCode command:self] propagateFrom:execution]) {
		return;
	}
	/* Nothing catches it: the path ends, as the reference does by default. */
	WFProcessDefinition *definition = [self definitionForExecution:execution];
	WFFlowNode *node = [definition flowNodeWithId:execution.activityId];
	if (node != nil && [self isActivityScope:execution node:node]) {
		WFExecutionEntity *host = execution.parent;
		[self cancelSubtree:execution];
		[self remove:execution];
		[self endPath:host];
	} else {
		[_history activityEnded:execution.activityInstanceId canceled:YES];
		[self endPath:execution];
	}
}

/* An escalation from a throw or end event. Unlike an error it is not
 * critical: uncaught, or caught without interrupting the thrower, an
 * intermediate throw goes on and an end event ends its path. */
- (void)throwEscalation:(WFEvent *)event execution:(WFExecutionEntity *)execution
{
	NSString *instance = execution.activityInstanceId;
	WFExecutionEntity *level = execution;
	[[WFThrownEvent throwing:WFEventTriggerEscalation code:[event wf_part:WFEventTriggerEscalation].escalationCode
	                  command:self] propagateFrom:execution];
	/* A non-interrupting catch in this scope may have moved the throwing
	 * path into a concurrent child; an interrupting one removed it. */
	WFExecutionEntity *thrower = nil;
	if (!WFGone(execution) && [execution.activityInstanceId isEqualToString:instance]) {
		thrower = execution;
	} else if (!WFGone(level)) {
		for (WFExecutionEntity *child in [level concurrentChildren]) {
			if ([child.activityInstanceId isEqualToString:instance]) {
				thrower = child;
			}
		}
	}
	if (thrower == nil) {
		return;
	}
	if (event.kind == WFEventKindEnd) {
		[_history activityEnded:thrower.activityInstanceId canceled:NO];
		[self endPath:thrower];
	} else {
		[self leave:event execution:thrower];
	}
}

#pragma mark - Call activities

/* A key that is literal, or an expression's value over the path's
 * variables: nil, with the command failed, when that is not text. */
- (NSString *)keyFrom:(NSString *)literal
           expression:(WFFeelExpression *)expression
                   of:(NSString *)activityId
                 what:(NSString *)what
            execution:(WFExecutionEntity *)execution
{
	return [self keyFrom:literal expression:expression of:activityId what:what
	           variables:expression != nil ? [self visibleVariables:execution] : nil];
}

- (NSString *)keyFrom:(NSString *)literal
           expression:(WFFeelExpression *)expression
                   of:(NSString *)activityId
                 what:(NSString *)what
            variables:(NSDictionary *)variables
{
	if (expression == nil) {
		return literal;
	}
	id value = [expression valueWithVariables:variables];
	if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0) {
		return value;
	}
	[self fail:WFCommandError(WFErrorInvalidDefinition, [NSString stringWithFormat:
		@"%@: %@ is %@, not the key of a %@", activityId, [expression expressionString],
		value == [NSNull null] ? @"null" : value, what])];
	return nil;
}

/* The tenants a call activity's process or a business rule task's
 * decision is looked up among: the one the attribute names, literally or
 * as an expression's value (null: none); without one, the path's own and
 * then the shared ones. nil, with the command failed, when the value is
 * no tenant id. */
- (NSArray *)tenantsFrom:(NSString *)literal
              expression:(WFFeelExpression *)expression
                      of:(NSString *)activityId
               execution:(WFExecutionEntity *)execution
{
	return [self tenantsFrom:literal expression:expression of:activityId own:execution.tenantId
	               variables:expression != nil ? [self visibleVariables:execution] : nil];
}

- (NSArray *)tenantsFrom:(NSString *)literal
              expression:(WFFeelExpression *)expression
                      of:(NSString *)activityId
                     own:(NSString *)own
               variables:(NSDictionary *)variables
{
	if (literal != nil) {
		return WFTenantSelection(literal);
	}
	if (expression == nil) {
		return own != nil ? @[ own, [NSNull null] ] : WFTenantSelection(nil);
	}
	id value = [expression valueWithVariables:variables];
	if (value == nil || value == [NSNull null]) {
		return WFTenantSelection(nil);
	}
	if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0) {
		return WFTenantSelection(value);
	}
	[self fail:WFCommandError(WFErrorInvalidDefinition, [NSString stringWithFormat:
		@"%@: %@ is %@, not a tenant id", activityId, [expression expressionString], value])];
	return nil;
}

/* The version of what the call activity calls that its binding picks,
 * from wherever it is called: the variables there, its tenant, and the
 * deployment the caller came in. A process, or a case for one calling a
 * case. nil, with the command failed, when there is none. */
- (id)calledDefinition:(WFCallActivity *)call
             variables:(NSDictionary *)variables
                tenant:(NSString *)own
          deploymentId:(NSString *)deploymentId
{
	WFRepositoryService *repository = self.engine.repositoryService;
	NSString *key = [self keyFrom:call.calledElement expression:call.calledElementExpression
	                           of:call.elementId what:call.callsCase ? @"case" : @"process" variables:variables];
	NSArray *tenants = key != nil ? [self tenantsFrom:call.calledElementTenantId
	                                       expression:call.calledElementTenantIdExpression
	                                               of:call.elementId own:own variables:variables] : nil;
	if (tenants == nil) {
		return nil;
	}
	NSError *error = nil;
	id called = nil;
	NSInteger version = call.binding == WFCalledElementBindingVersion ? call.calledElementVersion : 0;
	if (call.callsCase) {
		called = call.binding == WFCalledElementBindingDeployment
			? [repository wf_caseDefinitionForKey:key inDeployment:deploymentId error:&error]
			: [repository wf_caseDefinitionForKey:key version:version tenants:tenants error:&error];
	} else if (call.binding == WFCalledElementBindingDeployment) {
		WFDeployment *deployment = [repository deploymentWithId:deploymentId error:&error];
		for (WFProcessDefinition *candidate in deployment.definitions) {
			if ([candidate.processId isEqualToString:key]) {
				called = candidate;
			}
		}
		if (called == nil && deployment != nil) {
			error = WFCommandError(WFErrorInvalidDefinition,
				[NSString stringWithFormat:@"%@ is not in the deployment of its caller", key]);
		}
	} else {
		called = [repository wf_definitionForKey:key version:version
		                              versionTag:call.binding == WFCalledElementBindingVersionTag
		                                  ? (call.calledElementVersionTag ?: @"") : nil
		                                 tenants:tenants error:&error];
	}
	if (called == nil) {
		[self fail:WFCommandError(WFErrorInvalidDefinition,
			[NSString stringWithFormat:@"call activity %@: %@", call.elementId,
				[error localizedDescription] ?: @"nothing to call"])];
	}
	return called;
}

#pragma mark - Scopes

/* The part of the definition whose flow runs directly in this scope
 * execution: the process for an instance, a subprocess's inside for its
 * scope; nil for an activity's own scope, which has no flow of its own. */
- (WFProcessDefinition *)definitionScopeOf:(WFExecutionEntity *)execution
{
	/* A process's root -- or a called one's, kept for its compensation and
	 * running it under the caller's thrower. */
	if (execution.parent == nil || ![execution.definitionId isEqualToString:execution.parent.definitionId]) {
		return [self definitionForExecution:execution];
	}
	if (!execution.isScope || execution.isMultiInstanceBody || execution.parent.isMultiInstanceBody) {
		return nil;
	}
	WFFlowNode *owner = [[self definitionForExecution:execution] flowNodeWithId:execution.parent.activityId];
	return [owner isKindOfClass:[WFSubProcess class]] ? [(WFSubProcess *)owner innerDefinition] : nil;
}

/* What the scope execution waits for on its own account: its event
 * subprocesses' starts. */
- (NSSet *)scopeWaitsOf:(WFProcessDefinition *)scope
{
	NSMutableSet *starts = [NSMutableSet set];
	for (WFSubProcess *other in [scope wf_eventSubProcesses]) {
		[starts addObject:[other.innerDefinition startEvent].elementId];
	}
	for (WFEvent *event in [scope wf_freeCatches]) {
		[starts addObject:event.elementId];
	}
	return starts;
}

/* A process or subprocess starts in its scope execution: its data objects
 * become variables of it, null unless the start gave them, and its event
 * subprocesses' message, signal and conditional starts subscribe, and their
 * timers are set, for as long as it lasts. Error starts are found when an
 * error is thrown. */
- (void)beginScope:(WFProcessDefinition *)scope on:(WFExecutionEntity *)execution
{
	for (NSString *name in scope.dataObjects) {
		if ([execution localVariableNamed:name] == nil) {
			[self setLocal:name value:[NSNull null] on:execution];
		}
	}
	[self armEventSubProcessesOf:scope on:execution];
}

- (void)armEventSubProcessesOf:(WFProcessDefinition *)scope on:(WFExecutionEntity *)execution
{
	for (WFSubProcess *handler in [scope wf_eventSubProcesses]) {
		[self armEventSubProcessStart:[handler.innerDefinition startEvent] on:execution];
	}
}

- (void)armEventSubProcessStart:(WFEvent *)start on:(WFExecutionEntity *)execution
{
	if (start.trigger == WFEventTriggerMultiple) {
		[self arm:start on:execution];
	} else if (start.trigger == WFEventTriggerMessage) {
		[self subscribe:execution message:start.messageName activity:start.elementId];
	} else if (start.trigger == WFEventTriggerSignal) {
		[self subscribe:execution type:WFEventTypeSignal name:start.signalName activity:start.elementId];
	} else if (start.trigger == WFEventTriggerTimer) {
		[_jobs timerFor:start on:execution];
	} else if (start.trigger == WFEventTriggerConditional) {
		[_conditions waitFor:start on:execution];
	}
}

/* Cancels everything in the scope -- its paths, and what the scope
 * execution itself was doing or waiting for -- leaving the scope
 * execution to go on. */
- (void)interruptScope:(WFExecutionEntity *)scopeExecution
{
	[self cancelSubtree:scopeExecution];
	for (WFExecutionEntity *child in [scopeExecution.children allObjects]) {
		if (![child isDeleted]) {
			[self remove:child];
		}
	}
	NSArray *rows = [[[[[scopeExecution.tasks allObjects]
		arrayByAddingObjectsFromArray:[scopeExecution.externalTasks allObjects]]
		arrayByAddingObjectsFromArray:[scopeExecution.jobs allObjects]]
		arrayByAddingObjectsFromArray:[scopeExecution.eventSubscriptions allObjects]]
		arrayByAddingObjectsFromArray:[scopeExecution.incidents allObjects]];
	for (NSManagedObject *row in rows) {
		/* What the scope completed stays compensable: the event
		 * subprocess may throw compensation for it. */
		if (![row isDeleted] && !([row isKindOfClass:[WFEventSubscriptionEntity class]]
		      && [[(WFEventSubscriptionEntity *)row eventType] isEqualToString:WFEventTypeCompensate])) {
			[self remove:row];
		}
	}
	scopeExecution.activityId = nil;
	scopeExecution.activityInstanceId = nil;
	scopeExecution.isActive = YES;
	/* An ad-hoc subprocess ends with what interrupted it. */
	scopeExecution.isCompleting = YES;
}

/* A new concurrent path in the scope. When the scope execution is itself
 * the scope's one path, what that path is doing moves into a concurrent
 * child first -- everything but the scope's own waits: the event
 * subprocesses' starts, and the boundary events of its activity. */
- (WFExecutionEntity *)pathBeside:(WFExecutionEntity *)scopeExecution keeping:(NSSet *)scopeWaits
{
	/* The boundary events of the activity whose scope this is wait on the
	 * scope too. */
	WFExecutionEntity *host = scopeExecution.parent;
	if (host.activityId != nil) {
		NSMutableSet *waits = [scopeWaits mutableCopy] ?: [NSMutableSet set];
		for (WFEvent *boundary in [[self scopeOf:host.activityId execution:host]
		         boundaryEventsAttachedTo:host.activityId]) {
			[waits addObject:boundary.elementId];
		}
		scopeWaits = waits;
	}
	if ([[scopeExecution concurrentChildren] count] == 0
	    && (scopeExecution.activityId != nil || [scopeExecution.children count] > 0)) {
		NSArray *children = [scopeExecution.children allObjects];
		WFExecutionEntity *moved = [self newChildOf:scopeExecution concurrent:YES];
		moved.activityId = scopeExecution.activityId;
		moved.activityInstanceId = scopeExecution.activityInstanceId;
		moved.isActive = scopeExecution.isActive;
		for (WFExecutionEntity *child in children) {
			if (![child isDeleted]) {
				child.parent = moved;
			}
		}
		for (WFTaskEntity *task in [scopeExecution.tasks allObjects]) {
			task.execution = moved;
		}
		for (WFExternalTaskEntity *externalTask in [scopeExecution.externalTasks allObjects]) {
			externalTask.execution = moved;
		}
		for (WFIncidentEntity *incident in [scopeExecution.incidents allObjects]) {
			incident.execution = moved;
		}
		for (WFJobEntity *job in [scopeExecution.jobs allObjects]) {
			if (![scopeWaits containsObject:job.activityId]) {
				job.execution = moved;
			}
		}
		for (WFEventSubscriptionEntity *subscription in [scopeExecution.eventSubscriptions allObjects]) {
			/* Completed activities' handlers belong to the scope too. */
			if (![scopeWaits containsObject:subscription.activityId]
			    && ![subscription.eventType isEqualToString:WFEventTypeCompensate]) {
				subscription.execution = moved;
			}
		}
		WFExecutionEntity *called = scopeExecution.subProcessInstance;
		if (called != nil) {
			called.superExecution = moved;
		}
		scopeExecution.activityId = nil;
		scopeExecution.activityInstanceId = nil;
		scopeExecution.isActive = NO;
	}
	return [self newChildOf:scopeExecution concurrent:YES];
}

#pragma mark - Suspending and deleting

- (BOOL)isDefinitionSuspended:(NSString *)definitionId
{
	if (definitionId == nil) {
		return NO;
	}
	WFDefinitionRecordEntity *record = [[self fetch:WFDefinitionRecordName
	                                      predicate:[NSPredicate predicateWithFormat:@"definitionId == %@", definitionId]
	                                           sort:nil
	                                          limit:1] lastObject];
	return record.suspended;
}

/* The instance and the instances its call activities started, and theirs:
 * every execution, task, job and external task. */
- (void)setSuspended:(BOOL)suspended processInstance:(NSString *)processInstanceId
{
	NSPredicate *mine = [NSPredicate predicateWithFormat:@"processInstanceId == %@", processInstanceId];
	for (NSString *entity in @[ WFExecutionName, WFTaskName, WFJobName, WFExternalTaskName ]) {
		for (NSManagedObject *row in [self fetch:entity predicate:mine sort:nil limit:0]) {
			[row setValue:[NSNumber numberWithBool:suspended] forKey:@"suspended"];
		}
	}
	for (WFExecutionEntity *called in [self fetch:WFExecutionName
	                                    predicate:[NSPredicate predicateWithFormat:
	                                        @"superProcessInstanceId == %@ AND parent == nil", processInstanceId]
	                                         sort:nil
	                                        limit:0]) {
		[self setSuspended:suspended processInstance:called.processInstanceId];
	}
}

- (void)setSuspended:(BOOL)suspended definition:(NSString *)definitionId includeInstances:(BOOL)instances
{
	WFDefinitionRecordEntity *record = [[self fetch:WFDefinitionRecordName
	                                      predicate:[NSPredicate predicateWithFormat:@"definitionId == %@", definitionId]
	                                           sort:nil
	                                          limit:1] lastObject];
	if (record == nil) {
		[self fail:WFCommandError(WFErrorUnknownElement,
			[NSString stringWithFormat:@"no definition %@", definitionId])];
		return;
	}
	record.suspended = suspended;
	/* Its timer start event waits too. */
	for (WFJobEntity *job in [self fetch:WFJobName
	                           predicate:[NSPredicate predicateWithFormat:
	                               @"jobType == %@ AND definitionId == %@", WFJobTypeTimerStart, definitionId]
	                                sort:nil
	                               limit:0]) {
		job.suspended = suspended;
	}
	if (instances) {
		for (WFExecutionEntity *root in [self fetch:WFExecutionName
		                                  predicate:[NSPredicate predicateWithFormat:
		                                      @"definitionId == %@ AND parent == nil AND eventScopeParent == nil", definitionId]
		                                       sort:nil
		                                      limit:0]) {
			[self setSuspended:suspended processInstance:root.processInstanceId];
		}
	}
}

/* Everything in the instance is canceled -- its tasks deleted, the
 * instances it called terminated -- and its history ends as externally
 * terminated, with the reason. */
- (void)deleteProcessInstance:(WFExecutionEntity *)root reason:(NSString *)reason
{
	[self cancelSubtree:root];
	[self fire:[[self definitionForExecution:root] executionListeners] event:WFListenerEventEnd on:root
	  activity:nil canceled:YES];
	[_history processInstance:root.processInstanceId endedAs:WFHistoricStateExternallyTerminated reason:reason];
	NSString *caseCaller = root.superCaseExecutionId;
	[self remove:root];
	if (caseCaller != nil) {
		[_cases calledInstanceOfTerminated:caseCaller];
	}
}

#pragma mark - Modification

- (NSDictionary *)activityInstanceTreeOf:(WFExecutionEntity *)root
{
	NSMutableDictionary *top = [@{ @"activityInstanceId": root.processInstanceId,
		@"activityId": [[self definitionForExecution:root] processId] ?: @"",
		@"children": [NSMutableArray array] } mutableCopy];
	NSMutableSet *seen = [NSMutableSet set];
	[self addActivityInstancesOf:root to:top seen:seen];
	return top;
}

- (void)addActivityInstancesOf:(WFExecutionEntity *)execution
                            to:(NSMutableDictionary *)parent
                          seen:(NSMutableSet *)seen
{
	NSMutableDictionary *node = parent;
	NSString *activityInstanceId = execution.activityInstanceId;
	if (execution.activityId != nil && activityInstanceId != nil && ![seen containsObject:activityInstanceId]) {
		BOOL body = NO;
		for (WFExecutionEntity *child in execution.children) {
			body = body || child.isMultiInstanceBody;
		}
		node = [@{ @"activityInstanceId": activityInstanceId,
			@"activityId": body ? [execution.activityId stringByAppendingString:@"#multiInstanceBody"]
				: execution.activityId,
			@"parentActivityInstanceId": [parent objectForKey:@"activityInstanceId"],
			@"children": [NSMutableArray array] } mutableCopy];
		[[parent objectForKey:@"children"] addObject:node];
		[seen addObject:activityInstanceId];
	}
	NSArray *children = [[execution.children allObjects] sortedArrayUsingComparator:
		^NSComparisonResult(WFExecutionEntity *a, WFExecutionEntity *b) {
			return [a.executionId compare:b.executionId];
		}];
	for (WFExecutionEntity *child in children) {
		if (!WFGone(child)) {
			[self addActivityInstancesOf:child to:node seen:seen];
		}
	}
}

/* Everything the execution holds is canceled and removed; it stays,
 * doing nothing. */
- (void)clearExecution:(WFExecutionEntity *)execution
{
	[self cancelSubtree:execution];
	for (WFExecutionEntity *child in [execution.children allObjects]) {
		if (!WFGone(child)) {
			[self remove:child];
		}
	}
	NSArray *rows = [[[[[execution.tasks allObjects]
		arrayByAddingObjectsFromArray:[execution.externalTasks allObjects]]
		arrayByAddingObjectsFromArray:[execution.jobs allObjects]]
		arrayByAddingObjectsFromArray:[execution.eventSubscriptions allObjects]]
		arrayByAddingObjectsFromArray:[execution.incidents allObjects]];
	for (NSManagedObject *row in rows) {
		if (!WFGone(row)) {
			[self remove:row];
		}
	}
	execution.activityId = nil;
	execution.activityInstanceId = nil;
	execution.isActive = NO;
}

/* An execution left with nothing to do goes; a scope it empties is
 * canceled in turn, up to the process instance, which is only checked
 * once every instruction has run. */
- (void)detachEmpty:(WFExecutionEntity *)execution
{
	WFExecutionEntity *parent = execution.parent;
	if (parent == nil) {
		return;
	}
	if (execution.isConcurrent) {
		[self remove:execution];
		NSArray *paths = [parent concurrentChildren];
		if ([paths count] == 0 && [WFAdHocSubProcessBehaviour of:parent command:self] != nil) {
			/* An ad-hoc subprocess waits on with nothing running. */
		} else if ([paths count] == 0) {
			[self detachEmpty:parent];
		} else {
			if ([paths count] == 1 && [WFAdHocSubProcessBehaviour of:parent command:self] == nil) {
				[self compact:parent into:[paths objectAtIndex:0]];
			}
			[WFGatewayBehaviour retryJoinsAt:parent command:self];
		}
		return;
	}
	[self remove:execution];
	if (parent.isMultiInstanceBody) {
		/* One instance fewer; with none left, the activity is canceled. */
		[WFMultiInstanceBehaviour instanceRemovedFrom:parent command:self];
		if ([parent.children count] == 0 && parent.parent.activityInstanceId != nil) {
			[self cancelActivityInstance:parent.parent.activityInstanceId under:[parent processInstance]];
		}
		return;
	}
	if (parent.activityInstanceId != nil && parent.activityId != nil) {
		/* The inner scope of a subprocess or a scope activity: the activity
		 * instance around it is canceled. */
		[self cancelActivityInstance:parent.activityInstanceId under:[parent processInstance]];
		return;
	}
	[self clearExecution:parent];
	[self detachEmpty:parent];
}

- (BOOL)cancelActivityInstance:(NSString *)activityInstanceId under:(WFExecutionEntity *)root
{
	WFExecutionEntity *execution = [root executionOfActivityInstance:activityInstanceId];
	if (execution == nil) {
		[self fail:WFCommandError(WFErrorUnknownElement, [NSString stringWithFormat:
			@"process instance %@ has no activity instance %@", root.processInstanceId, activityInstanceId])];
		return NO;
	}
	[self clearExecution:execution];
	[self detachEmpty:execution];
	return YES;
}

/* A subprocess instance opened without its start event: its inputs
 * mapped, its boundary events and event subprocesses armed, and its inner
 * scope, empty, answered for work to start in. */
- (WFExecutionEntity *)openScope:(WFSubProcess *)container on:(WFExecutionEntity *)path
{
	WFProcessDefinition *scope = [self scopeOf:container.elementId execution:path];
	path.activityId = container.elementId;
	path.activityInstanceId = [WFCommandContext newId];
	[_history activityStarted:container execution:path];
	WFExecutionEntity *inner = [self newChildOf:path concurrent:NO];
	path.isActive = NO;
	if (![self mapInputsOf:container from:path into:inner]) {
		return nil;
	}
	[self armBoundaryEventsOf:container scope:scope on:inner];
	[[WFSubProcessBehaviour behaviourOf:container command:self] begin:inner];
	if (![self fire:container.executionListeners event:WFListenerEventStart on:inner activity:container.elementId
	      canceled:NO]) {
		return nil;
	}
	return inner;
}

/* Somewhere new to start in the scope: the scope execution itself when it
 * holds nothing, else a path beside what it holds. */
- (WFExecutionEntity *)newPathIn:(WFExecutionEntity *)scopeExecution
{
	/* An ad-hoc subprocess's paths are always beside its scope execution. */
	if (scopeExecution.activityId == nil && [scopeExecution.children count] == 0
	    && [WFAdHocSubProcessBehaviour of:scopeExecution command:self] == nil) {
		scopeExecution.isActive = YES;
		return scopeExecution;
	}
	return [self pathBeside:scopeExecution keeping:[self scopeWaitsOf:[self definitionScopeOf:scopeExecution]]];
}

#pragma mark - Migration

/* Boundary events and event subprocesses the target has and the source
 * did not: armed where their activity or scope is running. */
- (void)armWhatTheTargetAdds:(NSArray<WFExecutionEntity *> *)executions target:(WFProcessDefinition *)target
{
	for (WFExecutionEntity *execution in executions) {
		if (WFGone(execution)) {
			continue;
		}
		NSMutableSet *armed = [NSMutableSet set];
		for (WFEventSubscriptionEntity *subscription in execution.eventSubscriptions) {
			if (!WFGone(subscription) && subscription.activityId != nil) {
				[armed addObject:subscription.activityId];
			}
		}
		for (WFJobEntity *job in execution.jobs) {
			if (!WFGone(job) && job.activityId != nil) {
				[armed addObject:job.activityId];
			}
		}
		WFProcessDefinition *scope = [self definitionScopeOf:execution];
		if (scope != nil) {
			for (WFSubProcess *handler in [scope wf_eventSubProcesses]) {
				WFEvent *start = [handler.innerDefinition startEvent];
				if (![armed containsObject:start.elementId]) {
					[self armEventSubProcessStart:start on:execution];
				}
			}
		}
		/* The execution a scope activity's boundary events wait on: its
		 * host's inner scope, or a multi-instance body. */
		WFExecutionEntity *host = execution.parent;
		if (host == nil || !execution.isScope || execution.isConcurrent || host.activityId == nil
		    || execution.parent.isMultiInstanceBody) {
			continue;
		}
		WFFlowNode *node = [target flowNodeWithId:host.activityId];
		WFProcessDefinition *nodeScope = [target scopeOfFlowNode:host.activityId];
		if (node == nil || (node.multiInstance != nil && !execution.isMultiInstanceBody)
		    || (node.multiInstance == nil && ![nodeScope wf_isScopeActivity:node])) {
			continue;
		}
		for (WFEvent *boundary in [nodeScope boundaryEventsAttachedTo:node.elementId]) {
			if ([armed containsObject:boundary.elementId]) {
				continue;
			}
			if (boundary.trigger == WFEventTriggerMessage) {
				[self subscribe:execution message:boundary.messageName activity:boundary.elementId];
			} else if (boundary.trigger == WFEventTriggerSignal) {
				[self subscribe:execution type:WFEventTypeSignal name:boundary.signalName activity:boundary.elementId];
			} else if (boundary.trigger == WFEventTriggerTimer) {
				[_jobs timerFor:boundary on:execution];
			} else if (boundary.trigger == WFEventTriggerConditional) {
				[_conditions waitFor:boundary on:execution];
			}
		}
	}
}

#pragma mark - Signals and terminate

- (NSArray *)tenantsReachedFrom:(WFExecutionEntity *)execution
{
	NSString *tenantId = execution.tenantId;
	return tenantId != nil ? @[ tenantId, [NSNull null] ] : nil;
}

- (NSUInteger)broadcastSignal:(NSString *)signalName
                    variables:(NSDictionary *)variables
            processInstanceId:(NSString *)processInstanceId
                      tenants:(NSArray *)tenants
{
	/* Everyone waiting now, as the signal is thrown: a path that comes to
	 * wait for the same signal while it is delivered does not get it. */
	NSPredicate *named = [NSPredicate predicateWithFormat:@"eventType == %@ AND eventName == %@",
		WFEventTypeSignal, signalName];
	NSPredicate *tenant = WFTenantPredicate(@"tenantId", tenants);
	NSArray *subscriptions = [self fetch:WFSubscriptionName
	                           predicate:tenant != nil
	                               ? [NSCompoundPredicate andPredicateWithSubpredicates:@[ named, tenant ]] : named
	                                sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"createdAt"
	                                                                        ascending:YES] ]
	                               limit:0];
	/* Processes with an instance waiting at its parallel multiple start
	 * for the signal: it goes there, and starts no other. */
	NSMutableSet *waiting = [NSMutableSet set];
	for (WFEventSubscriptionEntity *subscription in subscriptions) {
		NSString *key = subscription.execution.suspended ? nil : [self processWaitingToStartOn:subscription];
		if (key != nil && (processInstanceId == nil
		                   || [subscription.processInstanceId isEqualToString:processInstanceId])) {
			[waiting addObject:key];
		}
	}
	NSUInteger delivered = 0;
	for (WFEventSubscriptionEntity *subscription in subscriptions) {
		if ([subscription isDeleted] || _failure != nil) {
			continue;
		}
		if (subscription.execution.suspended) {
			continue;
		}
		if (subscription.execution == nil) {
			if (processInstanceId != nil || [self isDefinitionSuspended:subscription.definitionId]
			    || [waiting containsObject:subscription.activityId]) {
				continue;
			}
			NSError *error = nil;
			WFProcessDefinition *definition =
				[self.engine.repositoryService definitionWithId:subscription.definitionId error:&error];
			WFEvent *start = [definition startEventTriggeredBy:WFEventTriggerSignal name:signalName];
			if (definition == nil || start == nil) {
				[self fail:error ?: WFCommandError(WFErrorInvalidDefinition, [NSString stringWithFormat:
					@"%@ has no start event for signal %@", definition.processId, signalName])];
				return delivered;
			}
			[self startProcessInstance:definition businessKey:nil variables:variables startEvent:start
			                      part:[self partOf:start trigger:WFEventTriggerSignal name:signalName]
			            superExecution:nil];
			delivered += 1;
			continue;
		}
		if (processInstanceId != nil
		    && ![subscription.processInstanceId isEqualToString:processInstanceId]) {
			continue;
		}
		[self deliverSubscription:subscription variables:variables];
		delivered += 1;
	}
	return delivered;
}

/* A terminate end event: its scope -- the process instance or the
 * subprocess it is in -- ends now, every other path in it canceled. */
- (void)terminate:(WFExecutionEntity *)execution
{
	[_history activityEnded:execution.activityInstanceId canceled:NO];
	WFExecutionEntity *scope = [execution scopeExecution];
	for (WFExecutionEntity *child in [scope.children allObjects]) {
		if (![child isDeleted]) {
			[self cancelSubtree:child];
			[self remove:child];
		}
	}
	for (NSManagedObject *leftover in [[scope.tasks setByAddingObjectsFromSet:scope.eventSubscriptions]
	         setByAddingObjectsFromSet:[scope.jobs setByAddingObjectsFromSet:scope.externalTasks]]) {
		if (![leftover isDeleted]) {
			[self remove:leftover];
		}
	}
	scope.isActive = NO;
	scope.activityId = nil;
	scope.activityInstanceId = nil;
	[self scopeEnded:scope];
}

#pragma mark - Ad-hoc subprocesses

/* The ad-hoc subprocess instance with that activity instance id, or nil
 * with the command failed; *scope is its scope execution. */
- (WFAdHocSubProcessBehaviour *)adHoc:(NSString *)activityInstanceId scope:(WFExecutionEntity **)scope
{
	NSArray *hosts = activityInstanceId == nil ? @[] : [self fetch:WFExecutionName
		predicate:[NSPredicate predicateWithFormat:@"activityInstanceId == %@", activityInstanceId]
		     sort:nil
		    limit:0];
	for (WFExecutionEntity *host in hosts) {
		for (WFExecutionEntity *child in host.children) {
			WFAdHocSubProcessBehaviour *adHoc = [child isDeleted] ? nil
				: [WFAdHocSubProcessBehaviour of:child command:self];
			if (adHoc != nil) {
				*scope = child;
				return adHoc;
			}
		}
	}
	[self fail:WFCommandError(WFErrorUnknownElement, [NSString stringWithFormat:
		@"%@ is not a running ad-hoc subprocess", activityInstanceId])];
	return nil;
}

/* NO, with the command failed, when the scope's process instance is
 * suspended. */
- (BOOL)isActiveInstance:(WFExecutionEntity *)scope
{
	WFExecutionEntity *root = scope;
	while (root.parent != nil) {
		root = root.parent;
	}
	if (root.suspended) {
		[self fail:WFCommandError(WFErrorSuspended, [NSString stringWithFormat:
			@"process instance %@ is suspended", root.processInstanceId])];
		return NO;
	}
	return YES;
}

- (NSArray<NSString *> *)enabledActivitiesInAdHocSubProcess:(NSString *)activityInstanceId
{
	WFExecutionEntity *scope = nil;
	WFAdHocSubProcessBehaviour *adHoc = [self adHoc:activityInstanceId scope:&scope];
	return adHoc != nil ? [adHoc enabledActivitiesIn:scope] : nil;
}

- (BOOL)startActivity:(NSString *)activityId
    inAdHocSubProcess:(NSString *)activityInstanceId
            variables:(NSDictionary *)variables
{
	WFExecutionEntity *scope = nil;
	WFAdHocSubProcessBehaviour *adHoc = [self adHoc:activityInstanceId scope:&scope];
	return adHoc != nil && [self isActiveInstance:scope]
		&& [adHoc startActivity:activityId in:scope variables:variables];
}

- (BOOL)completeAdHocSubProcess:(NSString *)activityInstanceId
{
	WFExecutionEntity *scope = nil;
	WFAdHocSubProcessBehaviour *adHoc = [self adHoc:activityInstanceId scope:&scope];
	if (adHoc == nil || ![self isActiveInstance:scope]) {
		return NO;
	}
	[adHoc complete:scope];
	return _failure == nil;
}

#pragma mark - Data stores

/* The data store of that name of the execution's tenant, made when first
 * used. */
- (WFDataStoreEntity *)dataStoreNamed:(NSString *)name of:(WFExecutionEntity *)execution
{
	NSString *tenantId = execution.tenantId;
	WFDataStoreEntity *store = [[self fetch:WFDataStoreName
	                              predicate:[NSCompoundPredicate andPredicateWithSubpredicates:@[
	                                  [NSPredicate predicateWithFormat:@"name == %@", name],
	                                  WFTenantPredicate(@"tenantId", WFTenantSelection(tenantId)) ]]
	                                   sort:nil
	                                  limit:1] lastObject];
	if (store == nil) {
		store = [self insert:WFDataStoreName];
		store.name = name;
		store.tenantId = tenantId;
		[store wf_setValue:[NSNull null]];
	}
	return store;
}

/* What the node's parameters see: the variables where it is, and the
 * value of each data store it reads or writes, under the store's name. */
- (NSDictionary *)variablesOf:(WFFlowNode *)node seenFrom:(WFExecutionEntity *)execution
{
	NSDictionary *visible = [self visibleVariables:execution];
	if ([node.dataStores count] == 0) {
		return visible;
	}
	NSMutableDictionary *variables = [visible mutableCopy];
	for (NSString *name in node.dataStores) {
		[variables setObject:[[self dataStoreNamed:name of:execution] wf_value] ?: [NSNull null] forKey:name];
	}
	return variables;
}

/* The node's outputs set: those named for a data store it writes into the
 * store, the others where the execution is. */
- (BOOL)setOutputs:(NSDictionary *)outputs of:(WFFlowNode *)node from:(WFExecutionEntity *)execution
{
	NSMutableDictionary *variables = [outputs mutableCopy];
	for (NSString *name in node.dataStores) {
		id value = [outputs objectForKey:name];
		if (value == nil) {
			continue;
		}
		[variables removeObjectForKey:name];
		WFDataStoreEntity *store = [self dataStoreNamed:name of:execution];
		if (![store wf_setValue:value]) {
			[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:
				@"%@: data store %@ cannot hold %@", node.elementId, name, value])];
			return NO;
		}
		store.updatedAt = [NSDate date];
	}
	return [variables count] == 0 || [self setVariables:variables from:execution];
}

#pragma mark - Input and output parameters

/* The activity's inputs, evaluated where the path arrives, become local
 * variables of its scope. */
- (BOOL)mapInputsOf:(WFFlowNode *)node from:(WFExecutionEntity *)outer into:(WFExecutionEntity *)scope
{
	if ([node.inputParameters count] == 0) {
		return YES;
	}
	NSDictionary *variables = [self variablesOf:node seenFrom:outer];
	for (WFParameter *parameter in node.inputParameters) {
		id value = parameter.expression != nil ? [parameter.expression valueWithVariables:variables]
			: [NSNull null];
		if (![self setLocal:parameter.name value:value on:scope]) {
			return NO;
		}
	}
	return YES;
}

/* The activity's outputs, evaluated in its scope as it completes, are set
 * where it is. */
- (BOOL)mapOutputsOf:(WFFlowNode *)node from:(WFExecutionEntity *)scope to:(WFExecutionEntity *)outer
{
	if ([node.outputParameters count] == 0) {
		return YES;
	}
	NSDictionary *variables = [self variablesOf:node seenFrom:scope];
	NSMutableDictionary *outputs = [NSMutableDictionary dictionary];
	for (WFParameter *parameter in node.outputParameters) {
		[outputs setObject:parameter.expression != nil ? [parameter.expression valueWithVariables:variables]
			: [NSNull null] forKey:parameter.name];
	}
	return [self setOutputs:outputs of:node from:outer];
}

#pragma mark - Tasks

/* One of a user task's assignment attributes evaluated, or nil with the
 * command failed when its value is not what the attribute takes. */
- (id)evaluate:(WFFeelExpression *)expression
      variables:(NSDictionary *)variables
           task:(WFTask *)task
      attribute:(NSString *)attribute
          check:(id (^)(id value))check
{
	id value = [expression valueWithVariables:variables];
	if (value == [NSNull null]) {
		return [NSNull null];
	}
	id checked = check(value);
	if (checked == nil) {
		[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:@"%@: %@ %@ is %@",
			task.elementId, attribute, [expression expressionString], value])];
	}
	return checked;
}

- (NSArray *)names:(id)value
{
	if ([value isKindOfClass:[NSString class]]) {
		NSMutableArray *names = [NSMutableArray array];
		for (NSString *part in [value componentsSeparatedByString:@","]) {
			NSString *name = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
			if ([name length] > 0) {
				[names addObject:name];
			}
		}
		return names;
	}
	if ([value isKindOfClass:[NSArray class]]) {
		for (id item in value) {
			if (![item isKindOfClass:[NSString class]]) {
				return nil;
			}
		}
		return value;
	}
	return nil;
}

/* A user task's assignee, candidates, dates and priority, worked out over
 * the variables visible where it is created. */
- (BOOL)assign:(WFTask *)task to:(WFTaskEntity *)row
{
	NSDictionary *variables = row.execution != nil ? [self visibleVariables:row.execution]
		: [_cases caseVariablesOfInstance:row.caseInstanceId];
	id (^date)(id) = ^id(id value) {
		if ([value isKindOfClass:[NSDate class]]) {
			return value;
		}
		return [value isKindOfClass:[NSString class]] ? WFFeelParseDateTime(value) : nil;
	};
	if (task.assigneeExpression != nil) {
		id assignee = [self evaluate:task.assigneeExpression variables:variables task:task attribute:@"assignee"
		                       check:^id(id value) {
			return [value isKindOfClass:[NSString class]] ? value : nil;
		}];
		if (assignee == nil) {
			return NO;
		}
		row.assignee = assignee == [NSNull null] ? nil : assignee;
	}
	NSArray *kinds = @[ @[ @"candidateUsers", task.candidateUsers ?: [NSNull null], @"userId" ],
	                    @[ @"candidateGroups", task.candidateGroups ?: [NSNull null], @"groupId" ] ];
	for (NSArray *kind in kinds) {
		if ([kind objectAtIndex:1] == [NSNull null]) {
			continue;
		}
		id names = [self evaluate:[kind objectAtIndex:1] variables:variables task:task
		                attribute:[kind objectAtIndex:0] check:^id(id value) { return [self names:value]; }];
		if (names == nil) {
			return NO;
		}
		BOOL users = [[kind objectAtIndex:0] isEqualToString:@"candidateUsers"];
		for (NSString *name in names == [NSNull null] ? @[] : names) {
			WFIdentityLinkEntity *link = [self insert:WFIdentityLinkName];
			link.type = WFIdentityLinkCandidate;
			if (users) {
				link.userId = name;
			} else {
				/* A group, or name:value, a claim. */
				NSString *groupId = nil, *claimName = nil, *claimValue = nil;
				WFSplitCandidate(name, &groupId, &claimName, &claimValue);
				link.groupId = groupId;
				link.claimName = claimName;
				link.claimValue = claimValue;
			}
			link.processInstanceId = row.processInstanceId;
			link.task = row;
		}
	}
	if (task.dueDate != nil) {
		id due = [self evaluate:task.dueDate variables:variables task:task attribute:@"dueDate" check:date];
		if (due == nil) {
			return NO;
		}
		row.dueDate = due == [NSNull null] ? nil : due;
	}
	if (task.followUpDate != nil) {
		id followUp = [self evaluate:task.followUpDate variables:variables task:task attribute:@"followUpDate"
		                       check:date];
		if (followUp == nil) {
			return NO;
		}
		row.followUpDate = followUp == [NSNull null] ? nil : followUp;
	}
	if (task.priority != nil) {
		id priority = [self evaluate:task.priority variables:variables task:task attribute:@"priority"
		                       check:^id(id value) {
			return [value isKindOfClass:[NSNumber class]] && [value doubleValue] == floor([value doubleValue])
				? value : nil;
		}];
		if (priority == nil) {
			return NO;
		}
		row.priority = priority == [NSNull null] ? 50 : (int32_t)[priority intValue];
	}
	return YES;
}

#pragma mark - Decisions

- (WFDecisionResult *)evaluateDecision:(WFDecisionDefinition *)decision
                             variables:(NSDictionary *)variables
                             execution:(WFExecutionEntity *)execution
{
	NSMutableDictionary *inputs = [NSMutableDictionary dictionary];
	NSError *error = nil;
	WFDecisionResult *result = [decision evaluateWithVariables:variables inputs:inputs error:&error];
	if (result == nil) {
		[self fail:error];
		return nil;
	}
	[_history decision:decision evaluated:inputs result:result execution:execution];
	return result;
}

/* The version of the task's decision its binding picks. */
/* The same from wherever it is evaluated: the variables there, its tenant
 * and the deployment it came in. */
- (WFDecisionDefinition *)decisionOf:(WFTask *)task
                           variables:(NSDictionary *)variables
                              tenant:(NSString *)own
                        deploymentId:(NSString *)deploymentId
{
	NSString *key = [self keyFrom:task.decisionRef expression:task.decisionRefExpression
	                           of:task.elementId what:@"decision" variables:variables];
	NSArray *tenants = key != nil ? [self tenantsFrom:task.decisionRefTenantId
	                                       expression:task.decisionRefTenantIdExpression
	                                               of:task.elementId own:own variables:variables] : nil;
	if (tenants == nil) {
		return nil;
	}
	NSError *error = nil;
	WFRepositoryService *repository = self.engine.repositoryService;
	WFDecisionDefinition *decision = nil;
	switch (task.decisionBinding) {
	case WFCalledElementBindingLatest:
		decision = [repository wf_decisionForKey:key version:0 versionTag:nil tenants:tenants error:&error];
		break;
	case WFCalledElementBindingDeployment:
		decision = [repository decisionForKey:key inDeployment:deploymentId error:&error];
		break;
	case WFCalledElementBindingVersion:
		decision = [repository wf_decisionForKey:key version:task.decisionVersion versionTag:nil tenants:tenants
		                                   error:&error];
		break;
	case WFCalledElementBindingVersionTag:
		decision = [repository wf_decisionForKey:key version:0 versionTag:task.decisionVersionTag ?: @""
		                                 tenants:tenants error:&error];
		break;
	}
	if (decision == nil) {
		[self fail:WFCommandError(WFErrorInvalidDefinition, [NSString stringWithFormat:@"%@: %@",
			task.elementId, [error localizedDescription]])];
	}
	return decision;
}

/* A business rule task with a decision: evaluated now, its result kept as
 * the task maps it, and the task done. */
/* What of the result the task keeps, as its mapDecisionResult says:
 * NSNull for nothing, nil, with the command failed, for a result the
 * mapping cannot take. */
- (void)completeActivity:(WFExecutionEntity *)execution
{
	WFFlowNode *node = [self node:execution.activityId of:execution];
	if (node == nil) {
		return;
	}
	/* A send task sends its message as its work is done. */
	if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node kind] == WFTaskKindSend
	    && [(WFTask *)node messageName] != nil) {
		[_messages send:[(WFTask *)node messageName] from:node payload:[self visibleVariables:execution]
		      execution:execution];
		if ([self failed]) {
			return;
		}
	}
	if ([self isActivityScope:execution node:node]) {
		WFExecutionEntity *host = execution.parent;
		if (![self mapOutputsOf:node from:execution to:host]) {
			return;
		}
		[self remove:execution];
		host.isActive = YES;
		[self leave:node execution:host];
		return;
	}
	[self leave:node execution:execution];
}

#pragma mark - Leaving and ending

- (BOOL)condition:(WFSequenceFlow *)flow holdsFor:(WFExecutionEntity *)execution
             error:(NSError **)error
{
	id condition = flow.condition;
	if (condition == nil) {
		return YES;
	}
	NSError *conditionError = nil;
	BOOL holds = [condition evaluateWithVariables:[self visibleVariables:execution]
	                                        error:&conditionError];
	if (conditionError != nil && error != NULL) {
		*error = conditionError;
	}
	return holds;
}

/* Leaves an activity or event along every outgoing flow whose condition
 * holds; several flows are an implicit parallel split. */
- (void)leave:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	if (![self fire:node.executionListeners event:WFListenerEventEnd on:execution activity:node.elementId
	      canceled:NO]) {
		return;
	}
	[_compensation activityCompleted:node execution:execution];
	/* The activity is done, even when an async continuation holds back
	 * the flows out of it. */
	[_history activityEnded:execution.activityInstanceId canceled:NO];
	if (node.isAsyncAfter && ![node isKindOfClass:[WFGateway class]]) {
		/* The command stops here; a job takes the outgoing flows. */
		[_jobs job:WFJobTypeAsyncAfter execution:execution node:node due:[NSDate date]];
		return;
	}
	[self leaveNow:node execution:execution];
}

- (void)leaveNow:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	if ([execution isInstanceOf:node.elementId]) {
		/* An instance does not take the flows: its body counts it. */
		[[WFMultiInstanceBehaviour behaviourOf:node command:self] instanceCompleted:execution];
		return;
	}
	WFProcessDefinition *scope = [self scopeOf:node.elementId execution:execution];
	if (scope.isAdHoc && ![node isKindOfClass:[WFEvent class]] && ![node isKindOfClass:[WFGateway class]]
	    && [[WFAdHocSubProcessBehaviour of:(execution.isConcurrent ? execution.parent : execution) command:self]
	           completesAfter:execution]) {
		/* No further activity runs: the path ends here. */
		[self take:@[] scope:scope execution:execution];
		return;
	}
	NSMutableArray *flows = [NSMutableArray array];
	for (WFSequenceFlow *flow in [scope outgoingFlowsFrom:node.elementId]) {
		NSError *error = nil;
		BOOL holds = [self condition:flow holdsFor:execution error:&error];
		if (error != nil) {
			[self fail:error];
			return;
		}
		if (holds) {
			[flows addObject:flow];
		}
	}
	[self take:flows scope:scope execution:execution];
}

- (void)take:(NSArray<WFSequenceFlow *> *)flows
       scope:(WFProcessDefinition *)scope
   execution:(WFExecutionEntity *)execution
{
	/* Gateways leave through here directly. */
	[_history activityEnded:execution.activityInstanceId canceled:NO];
	if ([flows count] == 0) {
		[self endPath:execution];
		return;
	}
	NSMutableArray *paths = [NSMutableArray array];
	if ([flows count] == 1) {
		[paths addObject:execution];
	} else if (execution.isConcurrent) {
		[paths addObject:execution];
		for (NSUInteger i = 1; i < [flows count]; i++) {
			[paths addObject:[self newChildOf:execution.parent concurrent:YES]];
		}
	} else {
		/* The scope's single path splits: the scope execution steps back
		 * and holds one concurrent child per path. */
		execution.isActive = NO;
		execution.activityId = nil;
		execution.activityInstanceId = nil;
		for (NSUInteger i = 0; i < [flows count]; i++) {
			[paths addObject:[self newChildOf:execution concurrent:YES]];
		}
	}
	for (NSUInteger i = 0; i < [flows count]; i++) {
		WFSequenceFlow *flow = [flows objectAtIndex:i];
		WFFlowNode *target = [scope nodeWithId:flow.targetId];
		WFExecutionEntity *path = [paths objectAtIndex:i];
		if ([target isKindOfClass:[WFGateway class]] && [(WFGateway *)target kind] == WFGatewayKindComplex) {
			/* Its gateway counts tokens by the flow they came by. */
			path.transitionId = flow.elementId;
		}
		if (![self fire:flow.listeners event:WFListenerEventTake on:path activity:flow.elementId canceled:NO]) {
			return;
		}
		[self schedule:^{
			if (!WFGone(path)) {
				[self enter:target execution:path];
			}
		}];
	}
}

- (void)endPath:(WFExecutionEntity *)execution
{
	if (!execution.isConcurrent) {
		[self scopeEnded:execution];
		return;
	}
	WFExecutionEntity *level = execution.parent;
	[self remove:execution];
	NSArray *paths = [level concurrentChildren];
	WFAdHocSubProcessBehaviour *adHoc = [WFAdHocSubProcessBehaviour of:level command:self];
	if (adHoc != nil) {
		/* An ad-hoc subprocess does not end with its paths. */
		if ([adHoc completes:level]) {
			[self scopeEnded:level];
		} else if (_failure == nil) {
			[WFGatewayBehaviour retryJoinsAt:level command:self];
		}
		return;
	}
	if ([paths count] == 0) {
		[self scopeEnded:level];
		return;
	}
	if ([paths count] == 1 && ![[paths objectAtIndex:0] hasJoined]) {
		[self compact:level into:[paths objectAtIndex:0]];
	}
	/* A path fewer may be what an inclusive join was waiting for. */
	[WFGatewayBehaviour retryJoinsAt:level command:self];
}

/* The scope has one path left: the scope execution takes it over again. */
- (void)compact:(WFExecutionEntity *)level into:(WFExecutionEntity *)path
{
	level.activityId = path.activityId;
	level.activityInstanceId = path.activityInstanceId;
	level.isActive = path.isActive;
	level.transitionId = path.transitionId;
	for (WFExecutionEntity *child in [path.children allObjects]) {
		child.parent = level;
	}
	for (WFTaskEntity *task in [path.tasks allObjects]) {
		task.execution = level;
	}
	for (WFEventSubscriptionEntity *subscription in [path.eventSubscriptions allObjects]) {
		subscription.execution = level;
	}
	for (WFJobEntity *job in [path.jobs allObjects]) {
		job.execution = level;
	}
	for (WFExternalTaskEntity *externalTask in [path.externalTasks allObjects]) {
		externalTask.execution = level;
	}
	for (WFIncidentEntity *incident in [path.incidents allObjects]) {
		incident.execution = level;
	}
	/* Before the path goes: removing it would take the called instance
	 * with it. */
	WFExecutionEntity *called = path.subProcessInstance;
	if (called != nil) {
		called.superExecution = level;
	}
	[self remove:path];
}

- (void)scopeEnded:(WFExecutionEntity *)scopeExecution
{
	if (scopeExecution.parent == nil) {
		[self processInstanceEnded:scopeExecution];
		return;
	}
	if (scopeExecution.isCompensation) {
		/* One handler has run: the thrower goes on to the next. */
		[_compensation handlerEnded:scopeExecution];
		return;
	}
	WFAdHocSubProcessBehaviour *adHoc = [WFAdHocSubProcessBehaviour of:scopeExecution command:self];
	if (adHoc != nil) {
		/* The path the scope execution itself held -- an interrupting event
		 * subprocess's -- has ended. */
		scopeExecution.activityId = nil;
		scopeExecution.activityInstanceId = nil;
		scopeExecution.isActive = NO;
		if (![adHoc completes:scopeExecution]) {
			return;
		}
	}
	if (scopeExecution.parent.isMultiInstanceBody) {
		/* An instance whose path ended without leaving the activity -- an
		 * uncaught error -- is done all the same. */
		WFFlowNode *node = [self node:scopeExecution.parent.activityId of:scopeExecution];
		if (node != nil) {
			[[WFMultiInstanceBehaviour behaviourOf:node command:self] instanceCompleted:scopeExecution];
		}
		return;
	}
	/* An embedded subprocess has run to its end: its host path leaves it. */
	WFExecutionEntity *host = scopeExecution.parent;
	WFFlowNode *node = [self node:host.activityId of:host];
	if (node != nil) {
		if (![self mapOutputsOf:node from:scopeExecution to:host]) {
			return;
		}
		if ([_compensation subProcess:node completed:scopeExecution host:host]) {
			host.isActive = YES;
			[self leave:node execution:host];
			return;
		}
	}
	[self remove:scopeExecution];
	host.isActive = YES;
	if (node != nil) {
		[self leave:node execution:host];
	}
}

- (void)processInstanceEnded:(WFExecutionEntity *)root
{
	if (![self fire:[[self definitionForExecution:root] executionListeners] event:WFListenerEventEnd on:root
	      activity:nil canceled:NO]) {
		return;
	}
	[_history processInstance:root.processInstanceId endedAs:WFHistoricStateCompleted reason:nil];
	WFProcessInstance *value = [WFProcessInstance wf_instanceWithExecution:root
		definition:[self definitionForExecution:root]
		ended:YES];
	WFExecutionEntity *caller = root.superExecution;
	NSString *caseCaller = root.superCaseExecutionId;
	NSDictionary *calledVariables = caller != nil || caseCaller != nil ? [self visibleVariables:root] : nil;
	if (caller == nil || ![_compensation keepCalledInstance:root for:caller]) {
		[self remove:root];
	}
	if (caller != nil) {
		[WFCallActivityBehaviour returnFrom:calledVariables to:caller command:self];
	}
	if (caseCaller != nil) {
		[_cases calledInstanceOf:caseCaller completedWith:calledVariables];
	}
	WFProcessEngine *engine = self.engine;
	[self afterCommit:^{
		[engine wf_processInstanceEnded:value];
	}];
}

#pragma mark - History

/* Everything in the subtree is about to be removed by an interruption:
 * its activity instances are canceled, its tasks deleted, its incidents
 * and jobs gone. */
- (void)cancelSubtree:(WFExecutionEntity *)root
{
	NSMutableArray *pending = [NSMutableArray arrayWithObject:root];
	/* The executions of instances that call activities in the subtree
	 * started. The caller removes only the subtree; these go explicitly, so
	 * that nothing still scheduled for them runs. */
	NSMutableSet *called = [NSMutableSet set];
	/* Canceled activities end innermost first, once what they held is. */
	NSMutableArray *ending = [NSMutableArray array];
	while ([pending count] > 0) {
		WFExecutionEntity *execution = [pending lastObject];
		[pending removeLastObject];
		/* What this command already removed (a timer that just fired, a
		 * task just completed) stays in the sets until pending changes are
		 * processed. */
		for (WFTaskEntity *task in execution.tasks) {
			if (![task isDeleted]) {
				[self fireTaskListeners:WFListenerEventDelete task:task];
				[_history task:task.taskId endedBecause:WFTaskDeleteReasonDeleted];
			}
		}
		[ending addObject:execution];
		[_history activityEnded:execution.activityInstanceId canceled:YES];
		for (WFIncidentEntity *incident in execution.incidents) {
			if (![incident isDeleted]) {
				[_history incident:incident.incidentId endedAs:WFIncidentStateDeleted];
			}
		}
		for (WFJobEntity *job in execution.jobs) {
			if (![job isDeleted]) {
				[_history job:job loggedAs:WFJobLogStateDeleted];
			}
		}
		BOOL inCalled = [called containsObject:execution];
		for (WFExecutionEntity *child in execution.children) {
			if (![child isDeleted]) {
				[pending addObject:child];
				if (inCalled) {
					[called addObject:child];
				}
			}
		}
		WFCallActivity *call = execution.activityId != nil
			? (WFCallActivity *)[[self definitionForExecution:execution] flowNodeWithId:execution.activityId] : nil;
		if ([call isKindOfClass:[WFCallActivity class]] && call.callsCase) {
			[_cases terminateCasesCalledBy:execution];
		}
		WFExecutionEntity *calledInstance = execution.subProcessInstance;
		if (calledInstance != nil && ![calledInstance isDeleted]) {
			[self processInstanceTerminated:calledInstance];
			[pending addObject:calledInstance];
			[called addObject:calledInstance];
		}
	}
	for (WFExecutionEntity *execution in [ending reverseObjectEnumerator]) {
		[self fireCanceledEndOf:execution];
	}
	for (WFExecutionEntity *execution in called) {
		[self remove:execution];
	}
}

/* A called instance canceled with its call activity. */
- (void)processInstanceTerminated:(WFExecutionEntity *)instance
{
	[self fire:[[self definitionForExecution:instance] executionListeners] event:WFListenerEventEnd on:instance
	  activity:nil canceled:YES];
	[_history processInstance:instance.processInstanceId endedAs:WFHistoricStateInternallyTerminated reason:nil];
}

#pragma mark - Variables

- (NSDictionary *)visibleVariables:(WFExecutionEntity *)execution
{
	NSMutableDictionary *variables = [NSMutableDictionary dictionary];
	for (WFExecutionEntity *scope = execution; scope != nil; scope = scope.parent) {
		for (WFVariableEntity *variable in scope.variables) {
			if (![variable isDeleted] && [variables objectForKey:variable.name] == nil) {
				id value = [variable wf_value];
				[variables setObject:value ?: [NSNull null] forKey:variable.name];
			}
		}
	}
	return variables;
}

/* A variable of that execution's own, whatever its parents have. */
- (BOOL)setLocal:(NSString *)name value:(id)value on:(WFExecutionEntity *)execution
{
	WFVariableEntity *variable = [execution localVariableNamed:name];
	NSString *change = variable == nil ? @"create" : @"update";
	if (variable == nil) {
		variable = [self insert:WFVariableName];
		variable.variableId = [WFCommandContext newId];
		variable.name = name;
		variable.processInstanceId = execution.processInstanceId;
		variable.execution = execution;
	}
	if (![variable wf_setValue:value]) {
		[self fail:WFCommandError(WFErrorInvalidState,
			[NSString stringWithFormat:@"variable %@ is not a value the engine stores", name])];
		return NO;
	}
	[_history variableChanged:variable];
	[_conditions variable:variable changedBy:change];
	return YES;
}

- (BOOL)setVariables:(NSDictionary *)variables from:(WFExecutionEntity *)execution
{
	for (NSString *name in variables) {
		id value = [variables objectForKey:name];
		WFVariableEntity *variable = nil;
		for (WFExecutionEntity *scope = execution; scope != nil && variable == nil;
		     scope = scope.parent) {
			variable = [scope localVariableNamed:name];
		}
		NSString *change = variable == nil ? @"create" : @"update";
		if (variable == nil) {
			WFExecutionEntity *root = [execution processInstance];
			variable = [self insert:WFVariableName];
			variable.variableId = [WFCommandContext newId];
			variable.name = name;
			variable.processInstanceId = root.processInstanceId;
			variable.execution = root;
		}
		if (![variable wf_setValue:value]) {
			[self fail:WFCommandError(WFErrorInvalidState,
				[NSString stringWithFormat:@"variable %@ is not a value the engine stores",
					name])];
			return NO;
		}
		[_history variableChanged:variable];
		[_conditions variable:variable changedBy:change];
	}
	return YES;
}

- (void)removeVariables:(NSArray<NSString *> *)names from:(WFExecutionEntity *)execution
{
	for (NSString *name in names) {
		WFVariableEntity *variable = [execution localVariableNamed:name];
		if (variable != nil) {
			/* History keeps the last value it had. */
			[_conditions variable:variable changedBy:@"delete"];
			[self remove:variable];
		}
	}
}

@end
