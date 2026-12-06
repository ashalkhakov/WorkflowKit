#import "WFCommandContext.h"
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
static NSString * const WFHistoricInstanceName = @"WFHistoricProcessInstance";
static NSString * const WFHistoricVariableName = @"WFHistoricVariable";
static NSString * const WFHistoricActivityName = @"WFHistoricActivityInstance";
static NSString * const WFHistoricTaskName = @"WFHistoricTaskInstance";
static NSString * const WFHistoricUpdateName = @"WFHistoricVariableUpdate";
static NSString * const WFHistoricIncidentName = @"WFHistoricIncident";
static NSString * const WFHistoricJobLogName = @"WFHistoricJobLog";
static NSString * const WFDefinitionRecordName = @"WFDefinitionRecord";
static NSString * const WFIdentityLinkName = @"WFIdentityLink";

/* The BPMN element a node is, as history names activity types. */
static NSString *
WFActivityType(WFFlowNode *node)
{
	if ([node isKindOfClass:[WFEvent class]]) {
		switch ([(WFEvent *)node kind]) {
		case WFEventKindStart: return @"startEvent";
		case WFEventKindEnd: return @"endEvent";
		case WFEventKindIntermediateCatch: return @"intermediateCatchEvent";
		case WFEventKindIntermediateThrow: return @"intermediateThrowEvent";
		case WFEventKindBoundary: return @"boundaryEvent";
		}
	}
	if ([node isKindOfClass:[WFTask class]]) {
		switch ([(WFTask *)node kind]) {
		case WFTaskKindUser: return @"userTask";
		case WFTaskKindService: return @"serviceTask";
		case WFTaskKindScript: return @"scriptTask";
		case WFTaskKindSend: return @"sendTask";
		case WFTaskKindBusinessRule: return @"businessRuleTask";
		case WFTaskKindReceive: return @"receiveTask";
		case WFTaskKindManual: return @"manualTask";
		case WFTaskKindNone: return @"task";
		}
	}
	if ([node isKindOfClass:[WFGateway class]]) {
		switch ([(WFGateway *)node kind]) {
		case WFGatewayKindExclusive: return @"exclusiveGateway";
		case WFGatewayKindParallel: return @"parallelGateway";
		case WFGatewayKindInclusive: return @"inclusiveGateway";
		case WFGatewayKindEventBased: return @"eventBasedGateway";
		case WFGatewayKindComplex: return @"complexGateway";
		}
	}
	if ([node isKindOfClass:[WFCallActivity class]]) {
		return @"callActivity";
	}
	if ([node isKindOfClass:[WFSubProcess class]]) {
		return [(WFSubProcess *)node isTriggeredByEvent] ? @"eventSubProcess"
			: [(WFSubProcess *)node isTransaction] ? @"transaction"
			: [(WFSubProcess *)node isAdHoc] ? @"adHocSubProcess" : @"subProcess";
	}
	return @"activity";
}

static NSError *
WFCommandError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain
	                           code:code
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@interface WFDelegateExecution ()
@property (nonatomic, weak) WFCommandContext *command;
@property (nonatomic, strong) WFExecutionEntity *execution;
@property (nonatomic, readwrite, copy) NSString *processInstanceId;
@property (nonatomic, readwrite, copy) NSString *businessKey;
@property (nonatomic, readwrite, copy) NSString *processDefinitionId;
@property (nonatomic, readwrite, copy) NSString *activityId;
@property (nonatomic, readwrite, copy) NSString *activityInstanceId;
@property (nonatomic, readwrite, copy) NSString *eventName;
@property (nonatomic, readwrite, getter=isCanceled) BOOL canceled;
@property (nonatomic, readwrite, copy) NSDictionary *fields;
- (instancetype)initWithCommand:(WFCommandContext *)command execution:(WFExecutionEntity *)execution;
@end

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

- (NSDictionary *)variables
{
	return [self.command visibleVariables:self.execution];
}

- (id)variableNamed:(NSString *)name
{
	return [[self variables] objectForKey:name];
}

- (NSDictionary *)localVariables
{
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
	return [self storable:value named:name error:error]
		&& [self.command setVariables:@{ name: value ?: [NSNull null] } from:self.execution];
}

- (BOOL)setLocalVariable:(NSString *)name value:(id)value error:(NSError **)error
{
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
	[self.command historyTask:self.row.taskId assignee:assignee];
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
	NSMutableDictionary *_historicVariables;
	NSMutableDictionary *_openActivities;
	/* Variable changes conditional events have yet to see: @[owner
	 * execution, name, "create" or "update"]. */
	NSMutableArray *_variableChanges;
	/* Definition id to whether it has conditional events. */
	NSMutableDictionary *_watchedDefinitions;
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
		_historicVariables = [NSMutableDictionary dictionary];
		_openActivities = [NSMutableDictionary dictionary];
		_watchedDefinitions = [NSMutableDictionary dictionary];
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
	WFHistoricProcessInstanceEntity *history = [[self fetch:WFHistoricInstanceName
	                                              predicate:[NSPredicate predicateWithFormat:@"processInstanceId == %@",
	                                                  processInstanceId]
	                                                   sort:nil
	                                                  limit:1] lastObject];
	return history.tenantId;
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
		[self fail:WFCommandError(WFErrorInvalidDefinition,
			@"the definition has no start event")];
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

	WFHistoricProcessInstanceEntity *history =
		[self records:WFHistoryLevelActivity] ? [self insert:WFHistoricInstanceName] : nil;
	history.processInstanceId = root.processInstanceId;
	history.businessKey = businessKey;
	history.definitionId = definition.definitionId;
	history.definitionKey = definition.processId;
	history.tenantId = definition.tenantId;
	history.startTime = [NSDate date];
	history.state = WFHistoricStateActive;
	history.superProcessInstanceId = root.superProcessInstanceId;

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
	WFEvent *start = [definition startEvent];
	if (!start.isParallelMultiple || ![root.activityId isEqualToString:start.elementId]
	    || ![subscription.activityId isEqualToString:start.elementId]) {
		return nil;
	}
	return definition.processId;
}

- (WFExecutionEntity *)startProcessInstance:(WFProcessDefinition *)definition
                                businessKey:(NSString *)businessKey
                                  onMessage:(NSString *)messageName
                                  variables:(NSDictionary *)variables
{
	WFEvent *start = [definition startEvent];
	WFExecutionEntity *root = [self startProcessInstance:definition businessKey:businessKey variables:variables
	                                          startEvent:start
	                                                part:[self partOf:start trigger:WFEventTriggerMessage
	                                                             name:messageName]
	                                      superExecution:nil];
	if (root != nil && [definition startEvent] == nil) {
		[_messageStarts addObject:root.processInstanceId];
	}
	return root;
}

- (BOOL)isScopeActivity:(WFFlowNode *)node scope:(WFProcessDefinition *)scope
{
	if ([node isKindOfClass:[WFSubProcess class]]) {
		return YES;
	}
	if (![node isKindOfClass:[WFTask class]] && ![node isKindOfClass:[WFCallActivity class]]) {
		return NO;
	}
	/* Boundary events wait on the activity's own scope, and its mapped
	 * inputs are variables of it. */
	return [[scope boundaryEventsAttachedTo:node.elementId] count] > 0
		|| [node.inputParameters count] > 0 || [node.outputParameters count] > 0;
}

/* Is this the scope execution created for a task with boundary events? */
- (BOOL)isActivityScope:(WFExecutionEntity *)execution node:(WFFlowNode *)node
{
	return execution.isScope && execution.parent != nil
		&& ![node isKindOfClass:[WFSubProcess class]]
		&& !execution.parent.isMultiInstanceBody
		&& [execution.parent.activityId isEqualToString:node.elementId];
}

/* Is this one instance of the multi-instance activity? */
- (BOOL)isInstance:(WFExecutionEntity *)execution of:(WFFlowNode *)node
{
	return execution.isScope && execution.parent.isMultiInstanceBody
		&& [execution.parent.activityId isEqualToString:node.elementId];
}

- (void)enter:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	/* A multi-instance activity's asyncBefore is each instance's; the
	 * loop characteristics' is its body's. */
	BOOL body = node.multiInstance != nil && ![self isInstance:execution of:node];
	if (body ? node.multiInstance.isAsyncBefore : node.isAsyncBefore) {
		/* The command stops here; a job enters the node. */
		execution.activityId = node.elementId;
		execution.activityInstanceId = [WFCommandContext newId];
		execution.isActive = YES;
		[self job:WFJobTypeAsyncBefore execution:execution node:node due:[NSDate date]
		    exclusive:body ? node.multiInstance.isExclusive : node.isExclusive];
		return;
	}
	[self enterNow:node execution:execution];
}

- (void)enterNow:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	if ([self isInstance:execution of:node]) {
		[self startInstance:node execution:execution];
		return;
	}
	if (node.multiInstance != nil) {
		[self enterMultiInstance:node execution:execution];
		return;
	}
	WFProcessDefinition *scope = [self scopeOf:node.elementId execution:execution];
	execution.activityId = node.elementId;
	execution.activityInstanceId = [WFCommandContext newId];
	execution.isActive = YES;
	[self activityStarted:node execution:execution];
	if (![self isScopeActivity:node scope:scope]) {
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
		[self startInside:(WFSubProcess *)node on:inner];
		return;
	}
	inner.activityId = node.elementId;
	inner.activityInstanceId = execution.activityInstanceId;
	[self execute:node scope:scope execution:inner];
}

/* The subprocess begins in its scope execution, from its start event --
 * or, ad-hoc, waits for its activities to be started and its free catch
 * events to fire. */
- (void)startInside:(WFSubProcess *)node on:(WFExecutionEntity *)inner
{
	WFProcessDefinition *innerDefinition = node.innerDefinition;
	[self beginScope:innerDefinition on:inner];
	if (node.isAdHoc) {
		inner.isActive = NO;
		for (WFEvent *event in [self freeCatchesIn:innerDefinition]) {
			[self arm:event on:inner];
		}
		return;
	}
	WFEvent *start = [innerDefinition startEvent];
	[self schedule:^{
		if (!WFGone(inner)) {
			[self enter:start execution:inner];
		}
	}];
}

/* An ad-hoc subprocess's intermediate catch events with no incoming
 * flow, which wait on its scope execution while it is active. */
- (NSArray<WFEvent *> *)freeCatchesIn:(WFProcessDefinition *)scope
{
	NSMutableArray *found = [NSMutableArray array];
	for (WFFlowNode *node in [scope.nodes allValues]) {
		if ([self isFreeCatch:node]) {
			[found addObject:node];
		}
	}
	return found;
}

- (BOOL)isFreeCatch:(WFFlowNode *)node
{
	return [node isKindOfClass:[WFEvent class]] && [(WFEvent *)node kind] == WFEventKindIntermediateCatch
		&& [(WFEvent *)node trigger] != WFEventTriggerLink && [node.incomingFlowIds count] == 0;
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
		[self timer:execution event:event];
	} else if (event.trigger == WFEventTriggerConditional) {
		[self waitForCondition:event on:execution];
	}
}

/* Whether the event still waits on the execution: a subscription or a
 * timer of its. */
- (BOOL)isArmed:(NSString *)activityId on:(WFExecutionEntity *)execution
{
	for (WFEventSubscriptionEntity *subscription in execution.eventSubscriptions) {
		if (![subscription isDeleted] && [subscription.activityId isEqualToString:activityId]) {
			return YES;
		}
	}
	for (WFJobEntity *job in execution.jobs) {
		if (![job isDeleted] && [job.jobType isEqualToString:WFJobTypeTimer]
		    && [job.activityId isEqualToString:activityId]) {
			return YES;
		}
	}
	return NO;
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
			[self historyJob:job state:WFJobLogStateDeleted];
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
			[self throwMessage:part payload:inputs ?: [self visibleVariables:execution] execution:execution];
		} else if (part.trigger == WFEventTriggerSignal) {
			[self broadcastSignal:part.signalName variables:inputs processInstanceId:nil
			              tenants:[self tenantsReachedFrom:execution]];
		}
	}
}

- (void)execute:(WFFlowNode *)node
          scope:(WFProcessDefinition *)scope
      execution:(WFExecutionEntity *)execution
{
	if ([node isKindOfClass:[WFEvent class]]) {
		[self executeEvent:(WFEvent *)node execution:execution];
	} else if ([node isKindOfClass:[WFTask class]]) {
		[self executeTask:(WFTask *)node execution:execution];
	} else if ([node isKindOfClass:[WFGateway class]]) {
		[self executeGateway:(WFGateway *)node scope:scope execution:execution];
	} else if ([node isKindOfClass:[WFCallActivity class]]) {
		[self executeCall:(WFCallActivity *)node execution:execution];
	} else {
		[self fail:WFCommandError(WFErrorUnknownElement,
			[NSString stringWithFormat:@"%@ cannot be executed", node.elementId])];
	}
}

#pragma mark - Events

- (void)executeEvent:(WFEvent *)event execution:(WFExecutionEntity *)execution
{
	switch (event.kind) {
	case WFEventKindStart:
		/* However the instance was started, it has been -- once every
		 * part of a parallel multiple start that started it has come. */
		if (event.isParallelMultiple && [self isArmed:event.elementId on:execution]) {
			return;
		}
		[self leave:event execution:execution];
		return;
	case WFEventKindIntermediateThrow:
		if (event.trigger == WFEventTriggerEscalation) {
			[self throwEscalation:event execution:execution];
			return;
		}
		if (event.trigger == WFEventTriggerCompensation) {
			[self throwCompensation:event execution:execution];
			return;
		}
		if (event.trigger == WFEventTriggerLink) {
			[self jump:event execution:execution];
			return;
		}
		[self throwParts:event execution:execution];
		[self leave:event execution:execution];
		return;
	case WFEventKindEnd:
		if (![self fire:event.executionListeners event:WFListenerEventEnd on:execution activity:event.elementId
		      canceled:NO]) {
			return;
		}
		if (event.trigger == WFEventTriggerTerminate) {
			[self terminate:execution];
			return;
		}
		if (event.trigger == WFEventTriggerEscalation) {
			[self throwEscalation:event execution:execution];
			return;
		}
		if (event.trigger == WFEventTriggerCompensation) {
			[self throwCompensation:event execution:execution];
			return;
		}
		if (event.trigger == WFEventTriggerCancel) {
			[self cancelTransaction:event execution:execution];
			return;
		}
		if (event.trigger == WFEventTriggerError) {
			[self activityEnded:execution.activityInstanceId canceled:NO];
			if (![self propagate:WFEventTriggerError code:event.errorRef from:execution]) {
				/* Uncaught, as an end event its path ends all the same. */
				[self endPath:execution];
			}
			return;
		}
		[self throwParts:event execution:execution];
		[self activityEnded:execution.activityInstanceId canceled:NO];
		[self endPath:execution];
		return;
	case WFEventKindIntermediateCatch:
		if (event.trigger == WFEventTriggerMessage || event.trigger == WFEventTriggerSignal
		    || event.trigger == WFEventTriggerTimer || event.trigger == WFEventTriggerMultiple) {
			[self arm:event on:execution];
		} else if (event.trigger == WFEventTriggerConditional) {
			/* Holding already, it does not wait. */
			if ([self conditionOf:event holdsOn:execution]) {
				if ([self setPayload:nil of:event on:execution]) {
					[self leave:event execution:execution];
				}
			} else if (_failure == nil) {
				[self subscribe:execution type:WFEventTypeConditional name:event.elementId
				       activity:event.elementId];
			}
		} else {
			/* A link catch event: the path has jumped here. */
			[self leave:event execution:execution];
		}
		return;
	case WFEventKindBoundary:
		[self fail:WFCommandError(WFErrorInvalidDefinition,
			[NSString stringWithFormat:@"boundary event %@ has an incoming flow",
				event.elementId])];
		return;
	}
}

- (void)throwMessage:(WFEvent *)event payload:(NSDictionary *)variables execution:(WFExecutionEntity *)execution
{
	NSString *name = event.messageName;
	NSString *processInstanceId = execution.processInstanceId;
	WFProcessEngine *engine = self.engine;
	[self afterCommit:^{
		[engine wf_messageThrown:name variables:variables processInstanceId:processInstanceId];
	}];
}

/* A link throw event: the path goes on at the catch event of the same
 * name in its scope. */
- (void)jump:(WFEvent *)event execution:(WFExecutionEntity *)execution
{
	WFProcessDefinition *scope = [self scopeOf:event.elementId execution:execution];
	WFFlowNode *target = nil;
	for (WFFlowNode *node in [scope.nodes allValues]) {
		if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node trigger] == WFEventTriggerLink
		    && [(WFEvent *)node kind] == WFEventKindIntermediateCatch
		    && [[(WFEvent *)node linkName] isEqualToString:event.linkName]) {
			target = node;
		}
	}
	if (![self fire:event.executionListeners event:WFListenerEventEnd on:execution activity:event.elementId
	      canceled:NO]) {
		return;
	}
	[self activityEnded:execution.activityInstanceId canceled:NO];
	[self schedule:^{
		if (!WFGone(execution)) {
			[self enter:target execution:execution];
		}
	}];
}

#pragma mark - Delegates and listeners

/* The reference's fields, evaluated over the variables on the path. */
- (NSDictionary *)fieldsOf:(WFDelegateReference *)reference execution:(WFExecutionEntity *)execution
{
	if ([reference.fields count] == 0) {
		return @{};
	}
	NSDictionary *variables = [self visibleVariables:execution];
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
	/* A case's human task has no listeners. */
	WFFlowNode *node = execution != nil ? [self node:row.taskDefinitionKey of:execution] : nil;
	if (![node isKindOfClass:[WFTask class]]) {
		return YES;
	}
	for (WFListener *listener in [(WFTask *)node taskListeners]) {
		if (listener.event != event || _failure != nil) {
			continue;
		}
		WFDelegateTask *context = [[WFDelegateTask alloc] initWithCommand:self execution:execution];
		context.row = row;
		context.activityId = row.taskDefinitionKey;
		context.eventName = [WFListener nameOfEvent:event];
		context.fields = [self fieldsOf:listener.delegate execution:execution];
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
- (void)runDelegateOf:(WFTask *)task execution:(WFExecutionEntity *)execution
{
	WFDelegateExecution *context = [[WFDelegateExecution alloc] initWithCommand:self execution:execution];
	context.activityId = task.elementId;
	context.fields = [self fieldsOf:task.delegate execution:execution];
	NSError *error = nil;
	BOOL ok = [self call:task.delegate protocol:@protocol(WFActivityDelegate) fields:context.fields error:&error
	              invoke:^BOOL(id delegate, NSError **callError) {
		return [delegate executeWithExecution:context error:callError];
	}];
	if (_failure != nil) {
		return;
	}
	if (ok) {
		[self completeActivity:execution];
		return;
	}
	NSString *code = [[error userInfo] objectForKey:WFErrorRefKey];
	if (code != nil) {
		[self throwBpmnError:code fromExecution:execution];
		return;
	}
	[self fail:WFCommandError(WFErrorHandler, [NSString stringWithFormat:@"%@: %@", task.elementId,
		[error localizedDescription]])];
}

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
	if (node == nil || (node.multiInstance != nil && ![self isInstance:execution of:node])) {
		return;
	}
	[self fire:node.executionListeners event:WFListenerEventEnd on:execution activity:node.elementId canceled:YES];
}

#pragma mark - Conditional events

/* Whether the event's condition holds over the variables visible there.
 * A condition that cannot be evaluated fails the command. */
- (BOOL)conditionOf:(WFEvent *)event holdsOn:(WFExecutionEntity *)execution
{
	NSError *error = nil;
	BOOL holds = [event.condition.expression evaluateWithVariables:[self visibleVariables:execution]
	                                                          error:&error];
	if (error != nil) {
		[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:@"%@: %@",
			event.elementId, [error localizedDescription]])];
		return NO;
	}
	return holds;
}

/* A boundary event, an event subprocess's start or an event after an
 * event-based gateway starts waiting for its condition: it may hold
 * already, which is seen once what armed it is done. */
- (void)waitForCondition:(WFEvent *)event on:(WFExecutionEntity *)execution
{
	WFEventSubscriptionEntity *subscription =
		[self subscribe:execution type:WFEventTypeConditional name:event.elementId activity:event.elementId];
	[self schedule:^{
		if (!WFGone(subscription) && !WFGone(execution) && [self conditionOf:event holdsOn:execution]) {
			[self event:event triggeredOn:execution subscription:subscription];
		}
	}];
}

/* Whether any event in the definition, or in its subprocesses, waits for
 * a condition: most do not, and their variables need no watching. */
static BOOL
WFHasConditionalEvents(WFProcessDefinition *definition)
{
	for (WFFlowNode *node in [definition.nodes allValues]) {
		if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node trigger] == WFEventTriggerConditional) {
			return YES;
		}
		if ([node isKindOfClass:[WFSubProcess class]]
		    && WFHasConditionalEvents([(WFSubProcess *)node innerDefinition])) {
			return YES;
		}
	}
	return NO;
}

/* A variable was set: conditional events that see it look again, once
 * the operation that set it is done. */
- (void)variable:(WFVariableEntity *)variable changedBy:(NSString *)change
{
	if (variable.execution == nil) {
		return;
	}
	WFProcessDefinition *definition = [self definitionForExecution:variable.execution];
	NSNumber *watched = definition.definitionId != nil ? [_watchedDefinitions objectForKey:definition.definitionId] : nil;
	if (watched == nil) {
		watched = [NSNumber numberWithBool:WFHasConditionalEvents(definition)];
		if (definition.definitionId != nil) {
			[_watchedDefinitions setObject:watched forKey:definition.definitionId];
		}
	}
	if (![watched boolValue]) {
		return;
	}
	if (_variableChanges == nil) {
		_variableChanges = [NSMutableArray array];
		[self schedule:^{
			[self dispatchVariableChanges];
		}];
	}
	[_variableChanges addObject:@[ variable.execution, variable.name, change ]];
}

- (BOOL)change:(NSArray *)change concerns:(WFEvent *)event on:(WFExecutionEntity *)execution
{
	WFEventCondition *condition = event.condition;
	if ((condition.variableName != nil && ![condition.variableName isEqualToString:[change objectAtIndex:1]])
	    || (condition.variableEvents != nil && ![condition.variableEvents containsObject:[change objectAtIndex:2]])) {
		return NO;
	}
	/* Only where the variable is visible: in the subtree of the execution
	 * it belongs to. */
	WFExecutionEntity *owner = [change objectAtIndex:0];
	for (WFExecutionEntity *scope = execution; scope != nil; scope = scope.parent) {
		if (scope == owner) {
			return YES;
		}
	}
	return NO;
}

/* Each conditional event waiting where a changed variable is visible is
 * evaluated, oldest first; each whose condition holds fires. */
- (void)dispatchVariableChanges
{
	NSArray *changes = _variableChanges;
	_variableChanges = nil;
	NSMutableSet *instances = [NSMutableSet set];
	for (NSArray *change in changes) {
		WFExecutionEntity *owner = [change objectAtIndex:0];
		if (!WFGone(owner) && owner.processInstanceId != nil) {
			[instances addObject:owner.processInstanceId];
		}
	}
	for (NSString *processInstanceId in instances) {
		NSArray *waiting = [self fetch:WFSubscriptionName
		                     predicate:[NSPredicate predicateWithFormat:
		                         @"eventType == %@ AND processInstanceId == %@",
		                         WFEventTypeConditional, processInstanceId]
		                          sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"sequence" ascending:YES] ]
		                         limit:0];
		for (WFEventSubscriptionEntity *subscription in waiting) {
			WFExecutionEntity *execution = subscription.execution;
			if (_failure != nil) {
				return;
			}
			if (WFGone(subscription) || execution == nil || WFGone(execution) || execution.suspended) {
				continue;
			}
			WFFlowNode *node = [self node:subscription.activityId of:execution];
			if (![node isKindOfClass:[WFEvent class]]) {
				continue;
			}
			WFEvent *event = (WFEvent *)node;
			BOOL concerned = NO;
			for (NSArray *change in changes) {
				concerned = concerned || [self change:change concerns:event on:execution];
			}
			if (concerned && [self conditionOf:event holdsOn:execution]) {
				[self event:event triggeredOn:execution subscription:subscription];
			}
		}
	}
}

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

/* Arms the event's timer on the execution: its expression is evaluated
 * now, over the variables visible there. */
- (void)timer:(WFExecutionEntity *)execution event:(WFEvent *)event
{
	NSDate *due = nil;
	NSString *repeat = nil;
	NSError *error = nil;
	if (!WFTimerSchedule(event.timer, [self visibleVariables:execution], [NSDate date], &due, &repeat, &error)) {
		[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:@"%@: %@",
			event.elementId, [error localizedDescription]])];
		return;
	}
	WFJobEntity *job = [self job:WFJobTypeTimer execution:execution node:event due:due];
	job.repeat = repeat;
}

/* Whether a firing timer's cycle goes on: on a non-interrupting boundary
 * event, or a non-interrupting event subprocess's start. */
- (BOOL)timerRepeats:(WFFlowNode *)node
{
	if (![node isKindOfClass:[WFEvent class]]) {
		return NO;
	}
	WFEvent *event = (WFEvent *)node;
	/* A parallel multiple start waits for each part anew instead. */
	return [self isFreeCatch:event] || (!event.isInterrupting && !event.isParallelMultiple
		&& (event.kind == WFEventKindBoundary || event.kind == WFEventKindStart));
}

/* A job on the node for the execution. Its attempts come from the node's
 * retry cycle; the engine is told once the command commits. */
- (WFJobEntity *)job:(NSString *)type
          execution:(WFExecutionEntity *)execution
               node:(WFFlowNode *)node
                due:(NSDate *)due
{
	return [self job:type execution:execution node:node due:due exclusive:node.isExclusive];
}

- (WFJobEntity *)job:(NSString *)type
          execution:(WFExecutionEntity *)execution
               node:(WFFlowNode *)node
                due:(NSDate *)due
          exclusive:(BOOL)exclusive
{
	NSInteger attempts = WF_DEFAULT_ATTEMPTS;
	NSArray *delays = nil;
	WFParseRetryCycle(node.retryTimeCycle, &attempts, &delays);
	WFJobEntity *job = [self insert:WFJobName];
	job.jobId = [WFCommandContext newId];
	job.jobType = type;
	job.activityId = node.elementId;
	job.processInstanceId = execution.processInstanceId;
	job.tenantId = execution.tenantId;
	job.dueDate = due;
	job.createdAt = [NSDate date];
	job.retries = (int32_t)attempts;
	job.exclusive = exclusive;
	job.execution = execution;
	[self historyJob:job state:WFJobLogStateCreated];
	NSString *jobId = job.jobId;
	NSString *processInstanceId = job.processInstanceId;
	WFProcessEngine *engine = self.engine;
	[self afterCommit:^{
		[engine wf_jobCreated:jobId
		    processInstanceId:processInstanceId
		              dueDate:due
		            exclusive:exclusive];
	}];
	return job;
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

- (void)runJob:(WFJobEntity *)job
{
	[_span setAttribute:job.jobType forKey:@"workflow.job.type"];
	[_span setAttribute:job.activityId forKey:@"workflow.activity.id"];
	[_span setAttribute:job.processInstanceId forKey:@"workflow.process_instance.id"];
	[self historyJob:job state:WFJobLogStateSuccessful];
	NSString *type = job.jobType;
	NSString *repeat = job.repeat;
	NSDate *last = job.dueDate ?: [NSDate date];
	if ([type isEqualToString:WFJobTypeTimerStart]) {
		NSError *error = nil;
		WFProcessDefinition *definition =
			[self.engine.repositoryService definitionWithId:job.definitionId error:&error];
		WFFlowNode *start = [definition flowNodeWithId:job.activityId];
		[self remove:job];
		if (definition == nil || ![start isKindOfClass:[WFEvent class]]) {
			[self fail:error ?: WFCommandError(WFErrorInvalidDefinition,
				@"the timer start event is gone from its definition")];
			return;
		}
		if (repeat != nil) {
			[self repeatTimerStart:start definition:definition after:last repeat:repeat];
		}
		if ([(WFEvent *)start isParallelMultiple]) {
			/* The instances waiting at the start for its timer get it;
			 * only with none waiting does it start another. */
			NSUInteger delivered = 0;
			for (WFEventSubscriptionEntity *subscription in [self fetch:WFSubscriptionName
			         predicate:[NSPredicate predicateWithFormat:@"eventType == %@ AND eventName == %@",
			             WFEventTypeTimerStart, start.elementId]
			              sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"createdAt" ascending:YES] ]
			             limit:0]) {
				if (![subscription isDeleted] && !subscription.execution.suspended
				    && [[self processWaitingToStartOn:subscription] isEqualToString:definition.processId]) {
					[self deliverSubscription:subscription variables:nil];
					delivered += 1;
				}
			}
			if (delivered > 0) {
				return;
			}
		}
		[self startProcessInstance:definition businessKey:nil variables:nil startEvent:(WFEvent *)start
		                      part:[self partOf:(WFEvent *)start trigger:WFEventTriggerTimer name:nil]
		            superExecution:nil];
		return;
	}
	WFExecutionEntity *execution = job.execution;
	WFFlowNode *node = [self node:job.activityId of:execution];
	[self remove:job];
	if (node == nil) {
		return;
	}
	if ([type isEqualToString:WFJobTypeTimer] && repeat != nil && [self timerRepeats:node]) {
		/* The cycle's next firing waits on the same execution. */
		NSDate *due = nil;
		NSString *remaining = nil;
		if (WFTimerNextDue(repeat, last, &due, &remaining)) {
			WFJobEntity *next = [self job:WFJobTypeTimer execution:execution node:node due:due];
			next.repeat = remaining;
		}
	}
	BOOL boundary = [node isKindOfClass:[WFEvent class]]
		&& [(WFEvent *)node kind] == WFEventKindBoundary;
	if ([type isEqualToString:WFJobTypeAsyncBefore] && boundary
	    && [(WFEvent *)node trigger] == WFEventTriggerCancel) {
		/* The transaction was canceled in an earlier command; its
		 * compensation runs now. */
		[self compensateTransaction:(WFEvent *)node on:execution];
	} else if ([type isEqualToString:WFJobTypeAsyncBefore] && boundary) {
		/* The boundary fired in an earlier command; its path now passes
		 * the event. */
		execution.activityInstanceId = [WFCommandContext newId];
		[self activityStarted:node execution:execution];
		[self leave:node execution:execution];
	} else if ([type isEqualToString:WFJobTypeAsyncBefore]) {
		[self enterNow:node execution:execution];
	} else if ([type isEqualToString:WFJobTypeAsyncAfter] && [node isKindOfClass:[WFGateway class]]) {
		[self departNow:(WFGateway *)node
		          scope:[self scopeOf:node.elementId execution:execution]
		      execution:execution];
	} else if ([type isEqualToString:WFJobTypeAsyncAfter]) {
		[self leaveNow:node execution:execution];
	} else {
		[self event:(WFEvent *)node triggeredOn:execution subscription:nil];
	}
}

/* A timer start event's cycle: the next job that starts an instance. */
- (void)repeatTimerStart:(WFFlowNode *)start
              definition:(WFProcessDefinition *)definition
                   after:(NSDate *)last
                  repeat:(NSString *)repeat
{
	NSDate *due = nil;
	NSString *remaining = nil;
	if (!WFTimerNextDue(repeat, last, &due, &remaining)) {
		return;
	}
	NSInteger attempts = WF_DEFAULT_ATTEMPTS;
	NSArray *delays = nil;
	WFParseRetryCycle(start.retryTimeCycle, &attempts, &delays);
	WFJobEntity *job = [self insert:WFJobName];
	job.jobId = [WFCommandContext newId];
	job.jobType = WFJobTypeTimerStart;
	job.activityId = start.elementId;
	job.definitionId = definition.definitionId;
	job.tenantId = definition.tenantId;
	job.dueDate = due;
	job.createdAt = [NSDate date];
	job.retries = (int32_t)attempts;
	job.exclusive = YES;
	job.repeat = remaining;
	[self historyJob:job state:WFJobLogStateCreated];
	NSString *jobId = job.jobId;
	WFProcessEngine *engine = self.engine;
	[self afterCommit:^{
		[engine wf_jobCreated:jobId processInstanceId:nil dueDate:due exclusive:YES];
	}];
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
	if ([self records:WFHistoryLevelFull]) {
		WFHistoricIncidentEntity *row = [self insert:WFHistoricIncidentName];
		row.incidentId = incident.incidentId;
		row.incidentType = type;
		row.configuration = configuration;
		row.message = message;
		row.activityId = activityId;
		row.processInstanceId = processInstanceId;
		row.tenantId = incident.tenantId;
		row.createdAt = incident.createdAt;
		row.state = WFIncidentStateOpen;
	}
}

- (void)resolveIncidentsFor:(NSString *)configuration
{
	for (WFIncidentEntity *incident in [self fetch:WFIncidentName
	                                     predicate:[NSPredicate predicateWithFormat:
	                                         @"configuration == %@", configuration]
	                                          sort:nil
	                                         limit:0]) {
		[self incident:incident.incidentId endedAs:WFIncidentStateResolved];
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
	WFEvent *event = [node isKindOfClass:[WFEvent class]] ? (WFEvent *)node : nil;
	if (event != nil && event.kind == WFEventKindStart && execution.parent == nil
	    && [execution.activityId isEqualToString:event.elementId]) {
		/* A part of the parallel multiple start the instance waits at. */
		if (subscription != nil) {
			[self remove:subscription];
		}
		if ([self isArmed:event.elementId on:execution]) {
			return;
		}
		for (WFJobEntity *job in execution.jobs) {
			if (![job isDeleted] && [job.jobType isEqualToString:WFJobTypeAsyncBefore]
			    && [job.activityId isEqualToString:event.elementId]) {
				/* Its job passes the start. */
				return;
			}
		}
		[self leave:event execution:execution];
		return;
	}
	if (event != nil && event.kind == WFEventKindStart) {
		if (event.isParallelMultiple) {
			/* Each part once; the event subprocess starts with the last,
			 * and a non-interrupting one waits for every part again. */
			if (subscription != nil) {
				[self remove:subscription];
			}
			if ([self isArmed:event.elementId on:execution]) {
				return;
			}
			if (!event.isInterrupting) {
				[self arm:event on:execution];
			}
		}
		[self eventSubProcessStarted:event on:execution];
		return;
	}
	if ([self isFreeCatch:event]) {
		/* An ad-hoc subprocess's catch event with no incoming flow: a path
		 * goes on from it, and it waits again -- a timer only when it
		 * repeats. */
		WFExecutionEntity *path = [self pathBeside:execution
		                                   keeping:[self scopeWaitsOf:[self definitionScopeOf:execution]]];
		path.activityId = event.elementId;
		path.activityInstanceId = [WFCommandContext newId];
		[self activityStarted:event execution:path];
		[self leave:event execution:path];
		return;
	}
	if (event != nil && event.kind == WFEventKindBoundary) {
		if (event.isParallelMultiple) {
			/* Each part once; the event fires with the last. */
			if (subscription != nil) {
				[self remove:subscription];
			}
			if ([self isArmed:event.elementId on:execution]) {
				return;
			}
		}
		[self boundary:event firedOn:execution subscription:subscription];
		return;
	}
	WFFlowNode *at = [self node:execution.activityId of:execution];
	if ([at isKindOfClass:[WFGateway class]]
	    && [(WFGateway *)at kind] == WFGatewayKindEventBased) {
		/* The first event behind an event-based gateway wins; the others
		 * stop waiting. Only the gateway's: an event subprocess of the
		 * scope may be waiting on the same execution. */
		NSMutableSet *targets = [NSMutableSet set];
		WFProcessDefinition *scope = [self scopeOf:at.elementId execution:execution];
		for (WFSequenceFlow *flow in [scope outgoingFlowsFrom:at.elementId]) {
			[targets addObject:flow.targetId];
		}
		for (WFEventSubscriptionEntity *other in [execution.eventSubscriptions allObjects]) {
			if ([targets containsObject:other.activityId]) {
				[self remove:other];
			}
		}
		for (WFJobEntity *other in [execution.jobs allObjects]) {
			if ([targets containsObject:other.activityId]) {
				[self historyJob:other state:WFJobLogStateDeleted];
				[self remove:other];
			}
		}
		if (![self fire:at.executionListeners event:WFListenerEventEnd on:execution activity:at.elementId
		      canceled:NO]) {
			return;
		}
		[self activityEnded:execution.activityInstanceId canceled:NO];
		execution.activityId = node.elementId;
		execution.activityInstanceId = [WFCommandContext newId];
		[self activityStarted:node execution:execution];
	} else {
		if (subscription != nil) {
			[self remove:subscription];
		}
		if (event.trigger == WFEventTriggerMultiple) {
			if (event.isParallelMultiple && [self isArmed:event.elementId on:execution]) {
				/* Not every part has fired yet. */
				return;
			}
			/* The first part to fire is the event's; the others stop. */
			[self disarm:event.elementId on:execution];
		}
		if (event == nil) {
			/* A receive task, which may be a scope of its own. */
			[self completeActivity:execution];
			return;
		}
	}
	[self leave:node execution:execution];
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
		[self activityEnded:host.activityInstanceId canceled:YES];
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
		[self job:WFJobTypeAsyncBefore execution:path node:boundary due:[NSDate date]];
		return;
	}
	path.activityInstanceId = [WFCommandContext newId];
	[self activityStarted:boundary execution:path];
	[self leave:boundary execution:path];
}

/* The boundary on the node that catches a thrown error or escalation
 * with the code: one for that code, else a catch-all. */
- (WFEvent *)catcherOn:(WFFlowNode *)node
                 scope:(WFProcessDefinition *)scope
               trigger:(WFEventTrigger)trigger
                  code:(NSString *)code
{
	WFEvent *catchAll = nil;
	for (WFEvent *boundary in [scope boundaryEventsAttachedTo:node.elementId]) {
		if (boundary.trigger != trigger) {
			continue;
		}
		NSString *ref = boundary.errorRef;
		if (ref == nil || [ref length] == 0 || [ref isEqualToString:@"*"]) {
			catchAll = catchAll ?: boundary;
		} else if ([ref isEqualToString:code]) {
			return boundary;
		}
	}
	return catchAll;
}

/* The catching event's code variable gets the code it caught. */
- (BOOL)caught:(NSString *)code by:(WFEvent *)catcher on:(WFExecutionEntity *)execution
{
	if (catcher.codeVariable == nil) {
		return YES;
	}
	return [self setVariables:@{ catcher.codeVariable: code ?: [NSNull null] } from:execution];
}

/* A thrown error or escalation travels outward through the scopes around
 * the thrower -- the activity's own, if it has boundary events, then each
 * enclosing subprocess, then, out of a called instance, the call activity
 * and the scopes around it. At each scope its event subprocesses catch it
 * first, inside the boundary events of the activity around the scope --
 * unless it comes out of one of them. NO when nothing caught it. */
- (BOOL)propagate:(WFEventTrigger)trigger code:(NSString *)code from:(WFExecutionEntity *)execution
{
	WFProcessDefinition *definition = [self definitionForExecution:execution];
	WFExecutionEntity *scopeExecution = execution;
	/* The execution it came up through, just below this one. */
	WFExecutionEntity *below = nil;
	while (scopeExecution != nil) {
		WFProcessDefinition *inner = scopeExecution.isScope ? [self definitionScopeOf:scopeExecution] : nil;
		if (inner != nil && ![self isEventSubProcess:scopeExecution.activityId in:inner]
		    && ![self isEventSubProcess:below.activityId in:inner]) {
			WFSubProcess *handler = [self eventSubProcessIn:inner catching:trigger code:code];
			if (handler != nil) {
				WFEvent *start = [handler.innerDefinition startEvent];
				if (![self caught:code by:start on:scopeExecution]) {
					return YES;
				}
				if (start.isInterrupting) {
					[self interruptScope:scopeExecution];
					[self enterNow:handler execution:scopeExecution];
				} else {
					WFExecutionEntity *path = [self pathBeside:scopeExecution
					                                   keeping:[self scopeWaitsOf:inner]];
					[self enterNow:handler execution:path];
				}
				return YES;
			}
		}
		if (scopeExecution.parent == nil) {
			WFExecutionEntity *caller = scopeExecution.superExecution;
			if (caller == nil) {
				return NO;
			}
			definition = [self definitionForExecution:caller];
			WFFlowNode *call = [definition flowNodeWithId:caller.activityId];
			WFEvent *catcher = [call isKindOfClass:[WFCallActivity class]]
				? [self catcherOn:call scope:[definition scopeOfFlowNode:call.elementId]
				          trigger:trigger code:code]
				: nil;
			if (catcher != nil) {
				/* A call activity with boundary events is a scope: the
				 * caller is its scope execution, or, for one instance of a
				 * multi-instance call activity, the instance under the
				 * body that has them. The outputs are passed back as on a
				 * normal end. */
				NSDictionary *outputs = [self outputsOf:(WFCallActivity *)call
				                                   from:[self visibleVariables:scopeExecution]];
				WFExecutionEntity *scopeOfCall = [self isInstance:caller of:call]
					? caller.parent : caller;
				if ([self setVariables:outputs from:caller] && [self caught:code by:catcher on:caller]) {
					[self boundary:catcher firedOn:scopeOfCall subscription:nil];
				}
				return YES;
			}
			below = nil;
			scopeExecution = caller;
			continue;
		}
		if (scopeExecution.isScope && !scopeExecution.parent.isMultiInstanceBody) {
			/* An instance's boundary events are its body's, which is next. */
			NSString *ownerId = scopeExecution.parent.activityId;
			WFFlowNode *owner = [definition flowNodeWithId:ownerId];
			WFEvent *catcher = nil;
			if ([owner isKindOfClass:[WFTask class]] || [owner isKindOfClass:[WFSubProcess class]]) {
				catcher = [self catcherOn:owner scope:[definition scopeOfFlowNode:ownerId]
				                  trigger:trigger code:code];
			}
			if (catcher != nil) {
				if ([self caught:code by:catcher on:scopeExecution]) {
					[self boundary:catcher firedOn:scopeExecution subscription:nil];
				}
				return YES;
			}
		}
		below = scopeExecution;
		scopeExecution = scopeExecution.parent;
	}
	return NO;
}

- (void)throwBpmnError:(NSString *)errorCode fromExecution:(WFExecutionEntity *)execution
{
	if ([self propagate:WFEventTriggerError code:errorCode from:execution]) {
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
		[self activityEnded:execution.activityInstanceId canceled:YES];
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
	[self propagate:WFEventTriggerEscalation code:event.escalationCode from:execution];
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
		[self activityEnded:thrower.activityInstanceId canceled:NO];
		[self endPath:thrower];
	} else {
		[self leave:event execution:thrower];
	}
}

#pragma mark - Compensation

/* The activity's compensation boundary event, if it has one. */
- (WFEvent *)compensationBoundaryOf:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	WFProcessDefinition *scope = [self scopeOf:node.elementId execution:execution];
	for (WFEvent *boundary in [scope boundaryEventsAttachedTo:node.elementId]) {
		if (boundary.trigger == WFEventTriggerCompensation) {
			return boundary;
		}
	}
	return nil;
}

/* The scope execution in which the node's flow runs, from an execution
 * at or under it. */
- (WFExecutionEntity *)scopeExecutionFor:(WFFlowNode *)node from:(WFExecutionEntity *)execution
{
	WFProcessDefinition *scope = [self scopeOf:node.elementId execution:execution];
	for (WFExecutionEntity *at = execution; at != nil; at = at.parent) {
		if ([self definitionScopeOf:at] == scope) {
			return at;
		}
	}
	return nil;
}

- (void)compensation:(NSString *)activityId
                 via:(NSString *)subProcessId
                  on:(WFExecutionEntity *)scopeExecution
{
	[self subscribe:scopeExecution type:WFEventTypeCompensate name:subProcessId ?: @"" activity:activityId];
}

/* An activity with a compensation handler completed: the handler waits on
 * its scope until compensation is thrown there, or the scope ends. */
- (void)recordCompensationFor:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	if (![node isKindOfClass:[WFTask class]] && ![node isKindOfClass:[WFSubProcess class]]
	    && ![node isKindOfClass:[WFCallActivity class]]) {
		return;
	}
	if ([self compensationBoundaryOf:node execution:execution] == nil) {
		return;
	}
	WFExecutionEntity *scopeExecution = [self scopeExecutionFor:node from:execution];
	if (scopeExecution != nil) {
		[self compensation:node.elementId via:nil on:scopeExecution];
	}
}

- (NSArray<WFEventSubscriptionEntity *> *)compensationsOn:(WFExecutionEntity *)execution
{
	return [self subscriptions:WFEventTypeCompensate on:execution];
}

- (NSArray<WFEventSubscriptionEntity *> *)subscriptions:(NSString *)type on:(WFExecutionEntity *)execution
{
	NSMutableArray *found = [NSMutableArray array];
	for (WFEventSubscriptionEntity *subscription in execution.eventSubscriptions) {
		if (![subscription isDeleted] && [subscription.eventType isEqualToString:type]) {
			[found addObject:subscription];
		}
	}
	/* Newest first: compensation undoes in reverse. */
	return [found sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"sequence"
	                                                                            ascending:NO] ]];
}

/* A subprocess completed: the handlers waiting in it move up to the
 * scope around it -- unless it has a handler of its own, which stands for
 * them. */
- (void)carryCompensationsOutOf:(WFExecutionEntity *)inner node:(WFFlowNode *)node host:(WFExecutionEntity *)host
{
	NSArray *waiting = [self compensationsOn:inner];
	if ([waiting count] == 0) {
		return;
	}
	WFExecutionEntity *outer = [self compensationBoundaryOf:node execution:host] == nil
		? [self scopeExecutionFor:node from:host] : nil;
	/* The event scopes of completed subprocesses in it go along with
	 * their compensations, or with it. */
	for (WFExecutionEntity *eventScope in [inner.eventScopes allObjects]) {
		if (outer != nil && ![eventScope isDeleted]) {
			eventScope.eventScopeParent = outer;
		}
	}
	/* Oldest first, keeping their order. */
	for (WFEventSubscriptionEntity *subscription in [[waiting reverseObjectEnumerator] allObjects]) {
		if (outer != nil) {
			subscription.execution = outer;
			subscription.eventName = node.elementId;
			subscription.sequence = [self.engine wf_nextSequence];
		} else {
			[self remove:subscription];
		}
	}
}

/* A compensation throw or end event: the handlers of the completed
 * activities in its scope -- the one named, or all -- run one after
 * another, newest first, and the thrower waits for them. */
- (void)throwCompensation:(WFEvent *)event execution:(WFExecutionEntity *)execution
{
	WFExecutionEntity *scopeExecution = [self scopeExecutionFor:event from:execution];
	/* In an event subprocess it compensates the scope around it: for a
	 * compensation event subprocess, the completed subprocess's, kept in
	 * its event scope. */
	WFExecutionEntity *host = scopeExecution.parent;
	WFFlowNode *owner = host.activityId != nil
		? [[self definitionForExecution:host] flowNodeWithId:host.activityId] : nil;
	if ([owner isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)owner isTriggeredByEvent]) {
		scopeExecution = host.isCompensation ? host : [self scopeExecutionFor:owner from:host];
	}
	NSString *target = event.activityRef;
	NSMutableArray *queued = [NSMutableArray array];
	for (WFEventSubscriptionEntity *subscription in [self compensationsOn:scopeExecution]) {
		if (target == nil || [subscription.activityId isEqualToString:target]
		    || [subscription.eventName isEqualToString:target]) {
			[queued addObject:subscription];
		}
	}
	/* Queued on the thrower, which works through them; or, when it does
	 * not wait for them, on a path of their own beside it, which ends with
	 * the last. */
	WFExecutionEntity *runner = execution;
	if (!event.waitsForCompletion && [queued count] > 0) {
		WFExecutionEntity *level = [self scopeExecutionFor:event from:execution];
		BOOL alone = execution == level;
		runner = [self pathBeside:level keeping:[self scopeWaitsOf:[self definitionScopeOf:level]]];
		runner.activityId = nil;
		runner.isActive = NO;
		if (alone) {
			for (WFExecutionEntity *path in [level concurrentChildren]) {
				if (path != runner) {
					execution = path;
				}
			}
		}
	}
	for (WFEventSubscriptionEntity *subscription in queued) {
		subscription.eventType = WFEventTypeCompensating;
		subscription.execution = runner;
	}
	execution.isActive = NO;
	if (runner != execution) {
		WFExecutionEntity *thrower = execution;
		[self schedule:^{
			if (!WFGone(runner)) {
				[self compensateNext:runner];
			}
		}];
		[self compensateNext:thrower];
		return;
	}
	[self compensateNext:execution];
}

- (void)compensateNext:(WFExecutionEntity *)thrower
{
	WFEventSubscriptionEntity *next = [[self subscriptions:WFEventTypeCompensating on:thrower] firstObject];
	if (next == nil && thrower.activityId == nil) {
		/* Done, where no event threw: a called instance's handlers have
		 * run, or those a throw that did not wait for set going. */
		if (thrower.isCompensation) {
			[self scopeEnded:thrower];
		} else {
			[self endPath:thrower];
		}
		return;
	}
	if (next == nil) {
		/* Done: the thrower goes on, or its path ends. */
		thrower.isActive = YES;
		WFFlowNode *event = [self node:thrower.activityId of:thrower];
		if (event == nil) {
			return;
		}
		if ([(WFEvent *)event kind] == WFEventKindEnd) {
			[self activityEnded:thrower.activityInstanceId canceled:NO];
			[self endPath:thrower];
		} else {
			[self leave:event execution:thrower];
		}
		return;
	}
	WFFlowNode *activity = [self node:next.activityId of:thrower];
	if (next.configuration != nil) {
		/* A subprocess compensated by its compensation event subprocess,
		 * which runs in the event scope the subprocess left; a call
		 * activity by its called process's, in the instance it kept, or
		 * without one by the handlers of what that instance completed. */
		WFExecutionEntity *eventScope = [self eventScope:next.configuration above:thrower];
		BOOL called = [activity isKindOfClass:[WFCallActivity class]];
		WFSubProcess *handler = called && eventScope != nil
			? [self compensationEventSubProcessIn:[self definitionForExecution:eventScope]]
			: [self compensationEventSubProcessOf:activity];
		[self remove:next];
		if (eventScope == nil || (handler == nil && !called)) {
			[self compensateNext:thrower];
			return;
		}
		eventScope.eventScopeParent = nil;
		eventScope.parent = thrower;
		eventScope.isCompensation = YES;
		eventScope.isActive = YES;
		if (handler == nil) {
			eventScope.activityId = nil;
			eventScope.isActive = NO;
			for (WFEventSubscriptionEntity *waiting in [self compensationsOn:eventScope]) {
				waiting.eventType = WFEventTypeCompensating;
			}
			[self schedule:^{
				if (!WFGone(eventScope)) {
					[self compensateNext:eventScope];
				}
			}];
			return;
		}
		[self schedule:^{
			if (!WFGone(eventScope)) {
				[self enter:handler execution:eventScope];
			}
		}];
		return;
	}
	WFEvent *boundary = activity != nil ? [self compensationBoundaryOf:activity execution:thrower] : nil;
	WFFlowNode *handler = boundary != nil ? [self node:boundary.compensationHandlerId of:thrower] : nil;
	[self remove:next];
	if (handler == nil) {
		[self compensateNext:thrower];
		return;
	}
	WFExecutionEntity *compensating = [self newChildOf:thrower concurrent:NO];
	compensating.isCompensation = YES;
	[self schedule:^{
		if (!WFGone(compensating)) {
			[self enter:handler execution:compensating];
		}
	}];
}

/* The subprocess's compensation event subprocess; nil when it has none. */
- (WFSubProcess *)compensationEventSubProcessOf:(WFFlowNode *)node
{
	if (![node isKindOfClass:[WFSubProcess class]] || [(WFSubProcess *)node isTriggeredByEvent]) {
		return nil;
	}
	return [self compensationEventSubProcessIn:[(WFSubProcess *)node innerDefinition]];
}

/* The compensation event subprocess of a process or subprocess. */
- (WFSubProcess *)compensationEventSubProcessIn:(WFProcessDefinition *)scope
{
	for (WFSubProcess *handler in [self eventSubProcessesIn:scope]) {
		if ([handler.innerDefinition startEvent].trigger == WFEventTriggerCompensation) {
			return handler;
		}
	}
	return nil;
}

/* A called instance completed: when it can be compensated -- by its
 * process's compensation event subprocess, or by the handlers of what it
 * completed -- and its call activity has no compensation handler of its
 * own, its root stays, out of the tree, as an event scope of the call
 * activity in the calling instance: its variables as they are now, the
 * compensations waiting in it. It is the caller's from now on, with an id
 * of its own: the called instance has ended. NO when it is not kept. */
- (BOOL)keepCalledInstance:(WFExecutionEntity *)root for:(WFExecutionEntity *)caller
{
	WFFlowNode *call = [self node:caller.activityId of:caller];
	if (![call isKindOfClass:[WFCallActivity class]] || [self compensationBoundaryOf:call execution:caller] != nil) {
		return NO;
	}
	if ([self compensationEventSubProcessIn:[self definitionForExecution:root]] == nil
	    && [[self compensationsOn:root] count] == 0) {
		return NO;
	}
	WFExecutionEntity *outer = [self scopeExecutionFor:call from:caller];
	if (outer == nil) {
		return NO;
	}
	/* What it still waited for, its event subprocesses' starts, goes. */
	for (WFEventSubscriptionEntity *subscription in [root.eventSubscriptions allObjects]) {
		if (![subscription isDeleted] && ![subscription.eventType isEqualToString:WFEventTypeCompensate]) {
			[self remove:subscription];
		}
	}
	for (WFJobEntity *job in [root.jobs allObjects]) {
		if (![job isDeleted]) {
			[self historyJob:job state:WFJobLogStateDeleted];
			[self remove:job];
		}
	}
	NSString *processInstanceId = caller.processInstanceId;
	NSMutableArray *kept = [NSMutableArray arrayWithObject:root];
	for (NSUInteger i = 0; i < [kept count]; i++) {
		WFExecutionEntity *at = [kept objectAtIndex:i];
		at.processInstanceId = processInstanceId;
		for (WFVariableEntity *variable in at.variables) {
			variable.processInstanceId = processInstanceId;
		}
		for (WFEventSubscriptionEntity *subscription in at.eventSubscriptions) {
			subscription.processInstanceId = processInstanceId;
		}
		[kept addObjectsFromArray:[at.eventScopes allObjects]];
		[kept addObjectsFromArray:[at.children allObjects]];
	}
	root.executionId = [WFCommandContext newId];
	root.superExecution = nil;
	root.eventScopeParent = outer;
	root.isActive = NO;
	root.activityId = call.elementId;
	root.activityInstanceId = nil;
	WFEventSubscriptionEntity *subscription = [self subscribe:outer type:WFEventTypeCompensate name:@""
	                                                 activity:call.elementId];
	subscription.configuration = root.executionId;
	return YES;
}

/* A subprocess with a compensation event subprocess completed: its scope
 * execution stays, out of the tree, as an event scope -- its variables as
 * they are now, the compensations waiting in it -- on the scope execution
 * where the subprocess's own compensation waits. NO when it has none. */
- (BOOL)keepEventScope:(WFExecutionEntity *)scopeExecution
                    of:(WFFlowNode *)node
                  host:(WFExecutionEntity *)host
{
	if ([self compensationEventSubProcessOf:node] == nil) {
		return NO;
	}
	WFExecutionEntity *outer = [self scopeExecutionFor:node from:host];
	if (outer == nil) {
		return NO;
	}
	/* What it still waited for, its event subprocesses' starts, goes. */
	for (WFEventSubscriptionEntity *subscription in [scopeExecution.eventSubscriptions allObjects]) {
		if (![subscription isDeleted] && ![subscription.eventType isEqualToString:WFEventTypeCompensate]) {
			[self remove:subscription];
		}
	}
	for (WFJobEntity *job in [scopeExecution.jobs allObjects]) {
		if (![job isDeleted]) {
			[self historyJob:job state:WFJobLogStateDeleted];
			[self remove:job];
		}
	}
	/* One instance of a multi-instance subprocess: what is the
	 * instance's own -- its loop counter, element variable and inputs --
	 * is the subprocess's too. */
	if ([self isInstance:host of:node]) {
		for (WFVariableEntity *variable in [host.variables allObjects]) {
			if (![variable isDeleted] && [scopeExecution localVariableNamed:variable.name] == nil
			    && ![self setLocal:variable.name value:[variable wf_value] on:scopeExecution]) {
				return NO;
			}
		}
	}
	scopeExecution.parent = nil;
	scopeExecution.eventScopeParent = outer;
	scopeExecution.isActive = NO;
	scopeExecution.activityId = node.elementId;
	scopeExecution.activityInstanceId = nil;
	WFEventSubscriptionEntity *subscription = [self subscribe:outer type:WFEventTypeCompensate name:@""
	                                                 activity:node.elementId];
	subscription.configuration = scopeExecution.executionId;
	return YES;
}

/* The event scope with that id, kept on the execution or above it. */
- (WFExecutionEntity *)eventScope:(NSString *)executionId above:(WFExecutionEntity *)execution
{
	for (WFExecutionEntity *at = execution; at != nil; at = at.parent) {
		for (WFExecutionEntity *eventScope in at.eventScopes) {
			if (![eventScope isDeleted] && [eventScope.executionId isEqualToString:executionId]) {
				return eventScope;
			}
		}
	}
	return nil;
}

#pragma mark - Transactions

/* A cancel end event cancels the transaction it is in, through the cancel
 * boundary event on it: whatever runs in the transaction -- every instance
 * of a multi-instance one -- is interrupted, the activities it completed
 * are compensated, newest first, and then the path leaves through the
 * boundary. Subprocesses in it that had not completed are not
 * compensated. */
- (void)cancelTransaction:(WFEvent *)event execution:(WFExecutionEntity *)execution
{
	[self activityEnded:execution.activityInstanceId canceled:NO];
	/* Ended: canceling the transaction does not end it again. */
	execution.activityInstanceId = nil;
	WFExecutionEntity *scopeExecution = [self scopeExecutionFor:event from:execution];
	/* The boundary events wait on the transaction's scope execution, or
	 * for a multi-instance one on its body, above the instance. */
	WFExecutionEntity *inner = scopeExecution.parent.parent.isMultiInstanceBody
		? scopeExecution.parent.parent : scopeExecution;
	WFExecutionEntity *host = inner.parent;
	WFFlowNode *node = host != nil ? [self node:host.activityId of:host] : nil;
	WFEvent *boundary = nil;
	if ([node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTransaction]) {
		for (WFEvent *candidate in [[self scopeOf:node.elementId execution:host]
		                               boundaryEventsAttachedTo:node.elementId]) {
			if (candidate.trigger == WFEventTriggerCancel) {
				boundary = candidate;
			}
		}
	}
	if (boundary == nil) {
		[self fail:WFCommandError(WFErrorInvalidDefinition, [NSString stringWithFormat:
			@"cancel end event %@ is not in a transaction with a cancel boundary event", event.elementId])];
		return;
	}
	/* What the transaction completed, in each instance of it. */
	WFProcessDefinition *transaction = [(WFSubProcess *)node innerDefinition];
	NSMutableArray *completed = [NSMutableArray array];
	for (WFExecutionEntity *under in [self executionsUnder:inner]) {
		if ([self definitionScopeOf:under] == transaction) {
			[completed addObjectsFromArray:[self compensationsOn:under]];
			for (WFExecutionEntity *eventScope in [under.eventScopes allObjects]) {
				eventScope.eventScopeParent = host;
			}
		}
	}
	[self cancelSubtree:inner];
	[self fireCanceledEndOf:host];
	[self activityEnded:host.activityInstanceId canceled:YES];
	/* Queued on the boundary's path, which works through them. */
	for (WFEventSubscriptionEntity *subscription in completed) {
		subscription.eventType = WFEventTypeCompensating;
		subscription.execution = host;
	}
	[self remove:inner];
	host.activityId = boundary.elementId;
	host.isActive = NO;
	if (boundary.isAsyncBefore) {
		host.activityInstanceId = nil;
		[self job:WFJobTypeAsyncBefore execution:host node:boundary due:[NSDate date]];
		return;
	}
	[self compensateTransaction:boundary on:host];
}

/* The path at the cancel boundary event runs the compensation queued on
 * it, and then leaves through the boundary. */
- (void)compensateTransaction:(WFEvent *)boundary on:(WFExecutionEntity *)path
{
	path.activityInstanceId = [WFCommandContext newId];
	[self activityStarted:boundary execution:path];
	path.isActive = NO;
	[self compensateNext:path];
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

/* The version of the called process the activity's binding picks. */
- (WFProcessDefinition *)calledDefinition:(WFCallActivity *)call
                                execution:(WFExecutionEntity *)execution
{
	return [self calledDefinition:call variables:[self visibleVariables:execution] tenant:execution.tenantId
	                 deploymentId:[[self definitionForExecution:execution] deploymentId]];
}

/* The same from wherever it is called: the variables there, its tenant,
 * and the deployment the caller came in. A process for a call activity,
 * a case for one calling a case. nil, with the command failed, when there
 * is none. */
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

/* One mapping applied to the variables it reads. */
static void
WFApplyMapping(WFVariableMapping *mapping, NSDictionary *variables, NSMutableDictionary *result)
{
	if (mapping.isAllVariables) {
		[result addEntriesFromDictionary:variables];
	} else if (mapping.sourceExpression != nil) {
		[result setObject:[mapping.sourceExpression valueWithVariables:variables] forKey:mapping.target];
	} else if (!mapping.isBusinessKey) {
		/* A source that does not exist passes null, as the reference
		 * does. */
		[result setObject:[variables objectForKey:mapping.source] ?: [NSNull null]
		           forKey:mapping.target];
	}
}

/* What the inputs pass to the called instance: a local one reads the
 * activity's own variables, the others every variable visible there. */
- (NSDictionary *)inputsOf:(WFCallActivity *)call execution:(WFExecutionEntity *)execution
{
	NSMutableDictionary *local = [NSMutableDictionary dictionary];
	for (WFVariableEntity *variable in execution.variables) {
		if (![variable isDeleted]) {
			[local setObject:[variable wf_value] ?: [NSNull null] forKey:variable.name];
		}
	}
	return [self inputsOf:call visible:[self visibleVariables:execution] local:local];
}

- (NSDictionary *)inputsOf:(WFCallActivity *)call visible:(NSDictionary *)visible local:(NSDictionary *)local
{
	NSMutableDictionary *result = [NSMutableDictionary dictionary];
	for (WFVariableMapping *mapping in call.inputs) {
		WFApplyMapping(mapping, mapping.isLocal ? local : visible, result);
	}
	return result;
}

/* What the outputs bring back from the called instance's variables: the
 * local ones' and the others', set as their mappings say. */
- (NSDictionary *)outputsOf:(WFCallActivity *)call from:(NSDictionary *)calledVariables local:(BOOL)local
{
	NSMutableDictionary *result = [NSMutableDictionary dictionary];
	for (WFVariableMapping *mapping in call.outputs) {
		if (mapping.isLocal == local) {
			WFApplyMapping(mapping, calledVariables, result);
		}
	}
	return result;
}

- (NSDictionary *)outputsOf:(WFCallActivity *)call from:(NSDictionary *)calledVariables
{
	return [self outputsOf:call from:calledVariables local:NO];
}

/* The call's variable mapping delegate, called with the calling path; NO,
 * with the command failed, when it fails. */
- (BOOL)mapVariablesOf:(WFCallActivity *)call
             execution:(WFExecutionEntity *)execution
                invoke:(BOOL (^)(id<WFVariableMappingDelegate> delegate, WFDelegateExecution *context,
                                 NSError **error))invoke
{
	WFDelegateExecution *context = [[WFDelegateExecution alloc] initWithCommand:self execution:execution];
	context.activityId = call.elementId;
	context.fields = @{};
	NSError *error = nil;
	if (![self call:call.variableMapping protocol:@protocol(WFVariableMappingDelegate) fields:context.fields
	          error:&error invoke:^BOOL(id delegate, NSError **callError) {
		return invoke(delegate, context, callError);
	}]) {
		[self fail:WFCommandError(WFErrorHandler, [NSString stringWithFormat:@"the variable mapping of %@: %@",
			call.elementId, [error localizedDescription]])];
		return NO;
	}
	return _failure == nil;
}

/* The activity starts an instance of the called process, in this command,
 * and waits for it. */
- (void)executeCall:(WFCallActivity *)call execution:(WFExecutionEntity *)execution
{
	if (call.callsCase) {
		[self callCase:call execution:execution];
		return;
	}
	WFProcessDefinition *called = [self calledDefinition:call execution:execution];
	if (called == nil) {
		return;
	}
	NSString *businessKey = nil;
	for (WFVariableMapping *mapping in call.inputs) {
		if (mapping.isBusinessKey) {
			businessKey = [execution processInstance].businessKey;
		}
	}
	__block NSDictionary *inputs = [self inputsOf:call execution:execution];
	if (call.variableMapping != nil
	    && ![self mapVariablesOf:call execution:execution
	                      invoke:^BOOL(id<WFVariableMappingDelegate> delegate, WFDelegateExecution *context,
	                                   NSError **error) {
		NSDictionary *mapped = [delegate inputVariables:inputs fromCalling:context error:error];
		inputs = mapped;
		return mapped != nil;
	}]) {
		return;
	}
	WFExecutionEntity *child =
		[self startProcessInstance:called
		               businessKey:businessKey
		                 variables:inputs
		                startEvent:nil
		            superExecution:execution];
	WFHistoricActivityInstanceEntity *row =
		[_openActivities objectForKey:execution.activityInstanceId ?: @""];
	row.calledProcessInstanceId = child.processInstanceId;
}

/* The called instance has ended: its outputs go to the calling process,
 * and the call activity is left. */
- (void)returnFrom:(NSDictionary *)calledVariables to:(WFExecutionEntity *)caller
{
	WFFlowNode *node = [self node:caller.activityId of:caller];
	if (![node isKindOfClass:[WFCallActivity class]]) {
		[self fail:WFCommandError(WFErrorInvalidState,
			[NSString stringWithFormat:@"the calling execution is at %@, not a call activity",
				caller.activityId])];
		return;
	}
	WFCallActivity *call = (WFCallActivity *)node;
	if (![self setVariables:[self outputsOf:call from:calledVariables local:NO] from:caller]) {
		return;
	}
	NSDictionary *local = [self outputsOf:call from:calledVariables local:YES];
	for (NSString *name in local) {
		if (![self setLocal:name value:[local objectForKey:name] on:caller]) {
			return;
		}
	}
	if (call.variableMapping != nil
	    && ![self mapVariablesOf:call execution:caller
	                      invoke:^BOOL(id<WFVariableMappingDelegate> delegate, WFDelegateExecution *context,
	                                   NSError **error) {
		return [delegate outputVariables:calledVariables toCalling:context error:error];
	}]) {
		return;
	}
	[self completeActivity:caller];
}

#pragma mark - Multi-instance

static NSString * const WFNrOfInstances = @"nrOfInstances";
static NSString * const WFNrOfActiveInstances = @"nrOfActiveInstances";
static NSString * const WFNrOfCompletedInstances = @"nrOfCompletedInstances";
static NSString * const WFLoopCounter = @"loopCounter";

/* The instances' items, for a collection, or as many NSNulls as the
 * cardinality says; nil, with the command failed, for a value that is
 * neither a list nor a whole number of zero or more. */
- (NSArray *)itemsOf:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	WFMultiInstance *loop = node.multiInstance;
	NSDictionary *variables = [self visibleVariables:execution];
	if (loop.collection != nil) {
		id items = [loop.collection valueWithVariables:variables];
		if (![items isKindOfClass:[NSArray class]]) {
			[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:
				@"%@: the collection %@ is not a list", node.elementId,
				[loop.collection expressionString]])];
			return nil;
		}
		return items;
	}
	id count = [loop.loopCardinality valueWithVariables:variables];
	NSInteger whole = [count isKindOfClass:[NSNumber class]] ? [count integerValue] : -1;
	if (whole < 0 || whole > 100000 || [count doubleValue] != (double)whole) {
		[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:
			@"%@: the loop cardinality %@ is not a whole number of instances", node.elementId,
			[loop.loopCardinality expressionString]])];
		return nil;
	}
	NSMutableArray *items = [NSMutableArray array];
	for (NSInteger i = 0; i < whole; i++) {
		[items addObject:[NSNull null]];
	}
	return items;
}

- (NSInteger)count:(NSString *)name of:(WFExecutionEntity *)body
{
	return [[[body localVariableNamed:name] wf_value] integerValue];
}

- (void)setCount:(NSString *)name to:(NSInteger)value on:(WFExecutionEntity *)body
{
	[self setLocal:name value:[NSNumber numberWithInteger:value] on:body];
}

/* The path arrives at a multi-instance activity: the body starts, with
 * the activity's boundary events on it, and its first instances. */
- (void)enterMultiInstance:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	WFProcessDefinition *scope = [self scopeOf:node.elementId execution:execution];
	execution.activityId = node.elementId;
	execution.activityInstanceId = [WFCommandContext newId];
	[self bodyStarted:node execution:execution];
	NSArray *items = [node.multiInstance isKindOfClass:[WFStandardLoop class]] ? @[]
		: [self itemsOf:node execution:execution];
	if (items == nil) {
		return;
	}
	WFExecutionEntity *body = [self newChildOf:execution concurrent:NO];
	body.isMultiInstanceBody = YES;
	body.activityId = node.elementId;
	body.isActive = NO;
	execution.isActive = NO;
	[self armBoundaryEventsOf:node scope:scope on:body];
	if ([node.multiInstance isKindOfClass:[WFStandardLoop class]]) {
		[self setCount:WFNrOfActiveInstances to:0 on:body];
		[self setCount:WFNrOfCompletedInstances to:0 on:body];
		[self loop:node body:body runs:0 test:[(WFStandardLoop *)node.multiInstance isTestBefore]];
		return;
	}
	NSUInteger count = [items count];
	BOOL sequential = node.multiInstance.isSequential;
	NSUInteger first = sequential ? MIN(count, (NSUInteger)1) : count;
	[self setCount:WFNrOfInstances to:(NSInteger)count on:body];
	[self setCount:WFNrOfActiveInstances to:(NSInteger)first on:body];
	[self setCount:WFNrOfCompletedInstances to:0 on:body];
	NSString *output = node.multiInstance.outputCollection;
	if (output != nil) {
		/* A slot for each instance, which it fills as it completes. */
		NSMutableArray *slots = [NSMutableArray arrayWithCapacity:count];
		for (NSUInteger i = 0; i < count; i++) {
			[slots addObject:[NSNull null]];
		}
		[self setLocal:output value:slots on:body];
	}
	if (count == 0) {
		[self completeBody:body node:node];
		return;
	}
	for (NSUInteger i = 0; i < first; i++) {
		[self newInstance:i of:node body:body item:[items objectAtIndex:i]];
	}
}

- (void)newInstance:(NSUInteger)index
                 of:(WFFlowNode *)node
               body:(WFExecutionEntity *)body
               item:(id)item
{
	WFExecutionEntity *instance = [self newChildOf:body concurrent:NO];
	instance.activityId = node.elementId;
	[self setLocal:WFLoopCounter value:[NSNumber numberWithUnsignedInteger:index] on:instance];
	NSString *elementVariable = node.multiInstance.elementVariable;
	if (elementVariable != nil) {
		[self setLocal:elementVariable value:item on:instance];
	}
	/* The instance's own, so what completes it sets it there rather than
	 * where every instance would. */
	NSString *outputElement = node.multiInstance.outputElement;
	if (outputElement != nil) {
		[self setLocal:outputElement value:[NSNull null] on:instance];
	}
	[self schedule:^{
		if (!WFGone(instance)) {
			[self enter:node execution:instance];
		}
	}];
}

/* One instance runs the activity as it would run once, less the boundary
 * events, which are its body's. */
- (void)startInstance:(WFFlowNode *)node execution:(WFExecutionEntity *)instance
{
	instance.activityId = node.elementId;
	instance.activityInstanceId = [WFCommandContext newId];
	instance.isActive = YES;
	[self activityStarted:node execution:instance];
	if (![self mapInputsOf:node from:instance into:instance]
	    || ![self fire:node.executionListeners event:WFListenerEventStart on:instance activity:node.elementId
	           canceled:NO]) {
		return;
	}
	if ([node isKindOfClass:[WFSubProcess class]]) {
		WFExecutionEntity *inner = [self newChildOf:instance concurrent:NO];
		instance.isActive = NO;
		[self startInside:(WFSubProcess *)node on:inner];
		return;
	}
	[self execute:node scope:[self scopeOf:node.elementId execution:instance] execution:instance];
}

/* An instance has finished: the body counts it, and either starts the
 * next (sequential), or, when the completion condition holds or no
 * instance is left, ends. */
- (void)instanceCompleted:(WFExecutionEntity *)instance node:(WFFlowNode *)node
{
	WFExecutionEntity *body = instance.parent;
	[self activityEnded:instance.activityInstanceId canceled:NO];
	if (![self mapOutputsOf:node from:instance to:body]) {
		return;
	}
	NSString *output = node.multiInstance.outputCollection;
	if (output != nil) {
		/* Its slot in the output collection: two instances finishing at
		 * once both update the list, and conflict. */
		id value = [[self visibleVariables:instance] objectForKey:node.multiInstance.outputElement];
		NSUInteger index = [[[instance localVariableNamed:WFLoopCounter] wf_value] unsignedIntegerValue];
		NSMutableArray *slots = [[[body localVariableNamed:output] wf_value] mutableCopy];
		if (index < [slots count]) {
			[slots replaceObjectAtIndex:index withObject:value ?: [NSNull null]];
			[self setLocal:output value:slots on:body];
		}
	}
	id loopCounter = [[instance localVariableNamed:WFLoopCounter] wf_value];
	[self remove:instance];
	/* Two instances finishing at once both update the body's counts, so
	 * their commands conflict rather than each missing the other. */
	body.lockRevision += 1;
	NSInteger completed = [self count:WFNrOfCompletedInstances of:body] + 1;
	NSInteger active = [self count:WFNrOfActiveInstances of:body] - 1;
	NSInteger total = [self count:WFNrOfInstances of:body];
	[self setCount:WFNrOfCompletedInstances to:completed on:body];
	[self setCount:WFNrOfActiveInstances to:active on:body];
	if (![self throwBehaviorOf:node body:body loopCounter:loopCounter first:completed == 1]) {
		return;
	}
	if ([node.multiInstance isKindOfClass:[WFStandardLoop class]]) {
		[self loop:node body:body runs:completed test:YES];
		return;
	}

	WFFeelExpression *condition = node.multiInstance.completionCondition;
	if (condition != nil) {
		NSError *error = nil;
		BOOL done = [condition evaluateWithVariables:[self visibleVariables:body] error:&error];
		if (error != nil) {
			[self fail:error];
			return;
		}
		if (done) {
			/* Enough have finished: the others are canceled. */
			for (WFExecutionEntity *other in [body.children allObjects]) {
				if (![other isDeleted]) {
					[self cancelSubtree:other];
					[self remove:other];
				}
			}
			[self setCount:WFNrOfActiveInstances to:0 on:body];
			[self completeBody:body node:node];
			return;
		}
	}
	if (node.multiInstance.isSequential && completed < total) {
		/* The collection is read again, as it is now. */
		NSArray *items = [self itemsOf:node execution:body.parent];
		if (items == nil) {
			return;
		}
		id item = (NSUInteger)completed < [items count] ? [items objectAtIndex:(NSUInteger)completed]
			: [NSNull null];
		[self setCount:WFNrOfActiveInstances to:1 on:body];
		[self newInstance:(NSUInteger)completed of:node body:body item:item];
		return;
	}
	if (active <= 0) {
		[self completeBody:body node:node];
	}
}

/* An instance has completed: the events the activity's behavior says
 * are thrown from its body. NO when that failed or a boundary event
 * caught one and interrupted the activity. */
- (BOOL)throwBehaviorOf:(WFFlowNode *)node
                   body:(WFExecutionEntity *)body
            loopCounter:(id)loopCounter
                  first:(BOOL)first
{
	WFMultiInstance *loop = node.multiInstance;
	if (loop.behavior == WFMultiInstanceBehaviorAll) {
		return YES;
	}
	NSMutableDictionary *variables = [[self visibleVariables:body] mutableCopy];
	[variables setObject:loopCounter ?: [NSNull null] forKey:WFLoopCounter];
	NSMutableArray *events = [NSMutableArray array];
	if (loop.behaviorEvent != nil && (loop.behavior == WFMultiInstanceBehaviorNone
	                                  || (loop.behavior == WFMultiInstanceBehaviorOne && first))) {
		[events addObject:loop.behaviorEvent];
	}
	if (loop.behavior == WFMultiInstanceBehaviorComplex) {
		for (WFComplexBehavior *complex in loop.complexBehaviors) {
			NSError *error = nil;
			BOOL holds = [complex.condition evaluateWithVariables:variables error:&error];
			if (error != nil) {
				[self fail:error];
				return NO;
			}
			if (holds) {
				[events addObject:complex.event];
			}
		}
	}
	for (WFEvent *event in events) {
		/* What a signal or message carries: the event's inputs, else the
		 * body's counts and the instance's loop counter. */
		NSDictionary *payload = @{
			WFNrOfInstances: [variables objectForKey:WFNrOfInstances] ?: [NSNull null],
			WFNrOfActiveInstances: [variables objectForKey:WFNrOfActiveInstances] ?: [NSNull null],
			WFNrOfCompletedInstances: [variables objectForKey:WFNrOfCompletedInstances] ?: [NSNull null],
			WFLoopCounter: loopCounter ?: [NSNull null],
		};
		if ([event.inputParameters count] > 0) {
			NSMutableDictionary *seen = [[self variablesOf:event seenFrom:body] mutableCopy];
			[seen setObject:loopCounter ?: [NSNull null] forKey:WFLoopCounter];
			NSMutableDictionary *inputs = [NSMutableDictionary dictionary];
			for (WFParameter *parameter in event.inputParameters) {
				[inputs setObject:parameter.expression != nil ? [parameter.expression valueWithVariables:seen]
					: [NSNull null] forKey:parameter.name];
			}
			payload = inputs;
		}
		if (event.trigger == WFEventTriggerSignal) {
			[self broadcastSignal:event.signalName variables:payload processInstanceId:nil
			              tenants:[self tenantsReachedFrom:body]];
		} else if (event.trigger == WFEventTriggerMessage) {
			[self throwMessage:event payload:payload execution:body];
		} else if (event.trigger == WFEventTriggerEscalation) {
			/* Caught by the activity's boundary event, else further up. */
			WFProcessDefinition *definition = [self definitionForExecution:body];
			WFEvent *catcher = [self catcherOn:node scope:[definition scopeOfFlowNode:node.elementId]
			                           trigger:WFEventTriggerEscalation code:event.escalationCode];
			if (catcher == nil) {
				[self propagate:WFEventTriggerEscalation code:event.escalationCode from:body.parent];
			} else if ([self caught:event.escalationCode by:catcher on:body]) {
				[self boundary:catcher firedOn:body subscription:nil];
			}
		}
		if (_failure != nil || WFGone(body)) {
			return NO;
		}
	}
	return YES;
}

/* A standard loop has run runs times: it runs again unless that is its
 * maximum or, when test says to ask, its condition does not hold. */
- (void)loop:(WFFlowNode *)node body:(WFExecutionEntity *)body runs:(NSInteger)runs test:(BOOL)test
{
	WFStandardLoop *loop = (WFStandardLoop *)node.multiInstance;
	BOOL again = loop.loopMaximum == nil || runs < [loop.loopMaximum integerValue];
	if (again && test && loop.loopCondition != nil) {
		NSError *error = nil;
		again = [loop.loopCondition evaluateWithVariables:[self visibleVariables:body] error:&error];
		if (error != nil) {
			[self fail:error];
			return;
		}
	}
	if (!again) {
		[self completeBody:body node:node];
		return;
	}
	[self setCount:WFNrOfActiveInstances to:1 on:body];
	[self newInstance:(NSUInteger)runs of:node body:body item:nil];
}

/* Every instance is done: the path that arrived leaves the activity. */
- (void)completeBody:(WFExecutionEntity *)body node:(WFFlowNode *)node
{
	WFExecutionEntity *path = body.parent;
	NSString *output = node.multiInstance.outputCollection;
	id outputs = output != nil ? [[body localVariableNamed:output] wf_value] : nil;
	[self remove:body];
	path.isActive = YES;
	[self activityEnded:path.activityInstanceId canceled:NO];
	if (output != nil && ![self setVariables:@{ output: outputs ?: @[] } from:path]) {
		return;
	}
	if (node.multiInstance.isAsyncAfter) {
		/* The command stops here; a job takes the outgoing flows. */
		[self job:WFJobTypeAsyncAfter execution:path node:node due:[NSDate date]
		    exclusive:node.multiInstance.isExclusive];
		return;
	}
	[self leaveNow:node execution:path];
}

#pragma mark - Event subprocesses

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

- (NSArray<WFSubProcess *> *)eventSubProcessesIn:(WFProcessDefinition *)scope
{
	NSMutableArray *found = [NSMutableArray array];
	for (WFFlowNode *node in [scope.nodes allValues]) {
		if ([node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTriggeredByEvent]) {
			[found addObject:node];
		}
	}
	/* A stable order, for the error catch-all below. */
	return [found sortedArrayUsingComparator:^NSComparisonResult(WFFlowNode *a, WFFlowNode *b) {
		return [a.elementId compare:b.elementId];
	}];
}

- (BOOL)isEventSubProcess:(NSString *)activityId in:(WFProcessDefinition *)scope
{
	WFFlowNode *node = activityId != nil ? [scope nodeWithId:activityId] : nil;
	return [node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTriggeredByEvent];
}

/* The scope's event subprocess whose error or escalation start catches
 * the code: one for that code, else a catch-all. */
- (WFSubProcess *)eventSubProcessIn:(WFProcessDefinition *)scope
                           catching:(WFEventTrigger)trigger
                               code:(NSString *)code
{
	WFSubProcess *catchAll = nil;
	for (WFSubProcess *handler in [self eventSubProcessesIn:scope]) {
		WFEvent *start = [handler.innerDefinition startEvent];
		if (start.trigger != trigger) {
			continue;
		}
		NSString *ref = start.errorRef;
		if (ref == nil || [ref length] == 0 || [ref isEqualToString:@"*"]) {
			catchAll = catchAll ?: handler;
		} else if ([ref isEqualToString:code]) {
			return handler;
		}
	}
	return catchAll;
}

/* What the scope execution waits for on its own account: its event
 * subprocesses' starts. */
- (NSSet *)scopeWaitsOf:(WFProcessDefinition *)scope
{
	NSMutableSet *starts = [NSMutableSet set];
	for (WFSubProcess *other in [self eventSubProcessesIn:scope]) {
		[starts addObject:[other.innerDefinition startEvent].elementId];
	}
	for (WFEvent *event in [self freeCatchesIn:scope]) {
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
	for (WFSubProcess *handler in [self eventSubProcessesIn:scope]) {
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
		[self timer:execution event:start];
	} else if (start.trigger == WFEventTriggerConditional) {
		[self waitForCondition:start on:execution];
	}
}

/* An event subprocess's start event has fired on its scope execution. */
- (void)eventSubProcessStarted:(WFEvent *)start on:(WFExecutionEntity *)scopeExecution
{
	WFProcessDefinition *scope = [self definitionScopeOf:scopeExecution];
	WFSubProcess *handler = nil;
	for (WFSubProcess *candidate in [self eventSubProcessesIn:scope]) {
		if ([[candidate.innerDefinition startEvent].elementId isEqualToString:start.elementId]) {
			handler = candidate;
		}
	}
	if (handler == nil) {
		[self fail:WFCommandError(WFErrorUnknownElement, [NSString stringWithFormat:
			@"%@ starts no event subprocess of its scope", start.elementId])];
		return;
	}
	if (start.isInterrupting) {
		/* Everything else in the scope stops; the scope goes on in the
		 * event subprocess and ends with it. */
		[self interruptScope:scopeExecution];
		[self enterNow:handler execution:scopeExecution];
		return;
	}
	/* Beside the scope's other paths; a message or signal start stays
	 * armed for the next one. */
	WFExecutionEntity *path = [self pathBeside:scopeExecution keeping:[self scopeWaitsOf:scope]];
	[self enterNow:handler execution:path];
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
	WFHistoricProcessInstanceEntity *history = [[self fetch:WFHistoricInstanceName
	                                              predicate:[NSPredicate predicateWithFormat:
	                                                  @"processInstanceId == %@", root.processInstanceId]
	                                                   sort:nil
	                                                  limit:1] lastObject];
	history.endTime = [NSDate date];
	history.state = WFHistoricStateExternallyTerminated;
	history.deleteReason = reason;
	NSString *caseCaller = root.superCaseExecutionId;
	[self remove:root];
	if (caseCaller != nil) {
		[self calledInstanceOfTerminated:caseCaller];
	}
}

#pragma mark - Modification

/* The root and every execution under it. */
- (NSArray<WFExecutionEntity *> *)executionsUnder:(WFExecutionEntity *)root
{
	NSMutableArray *all = [NSMutableArray array];
	NSMutableArray *pending = [NSMutableArray arrayWithObject:root];
	while ([pending count] > 0) {
		WFExecutionEntity *execution = [pending lastObject];
		[pending removeLastObject];
		if (WFGone(execution)) {
			continue;
		}
		[all addObject:execution];
		[pending addObjectsFromArray:[execution.children allObjects]];
	}
	return all;
}

/* The execution that holds an activity instance: the topmost of those
 * that carry its id -- a scope activity's host, not its inner scope. */
- (WFExecutionEntity *)executionOfActivityInstance:(NSString *)activityInstanceId under:(WFExecutionEntity *)root
{
	for (WFExecutionEntity *execution in [self executionsUnder:root]) {
		if (execution.activityId != nil && [execution.activityInstanceId isEqualToString:activityInstanceId]
		    && ![execution.parent.activityInstanceId isEqualToString:activityInstanceId]) {
			return execution;
		}
	}
	return nil;
}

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
		if ([paths count] == 0 && [self adHocOf:parent] != nil) {
			/* An ad-hoc subprocess waits on with nothing running. */
		} else if ([paths count] == 0) {
			[self detachEmpty:parent];
		} else {
			if ([paths count] == 1 && [self adHocOf:parent] == nil) {
				[self compact:parent into:[paths objectAtIndex:0]];
			}
			[self retryInclusiveJoinsAt:parent];
		}
		return;
	}
	[self remove:execution];
	if (parent.isMultiInstanceBody) {
		/* One instance fewer; with none left, the activity is canceled. */
		[self setCount:WFNrOfActiveInstances to:MAX(0, [self count:WFNrOfActiveInstances of:parent] - 1) on:parent];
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
	WFExecutionEntity *execution = [self executionOfActivityInstance:activityInstanceId under:root];
	if (execution == nil) {
		[self fail:WFCommandError(WFErrorUnknownElement, [NSString stringWithFormat:
			@"process instance %@ has no activity instance %@", root.processInstanceId, activityInstanceId])];
		return NO;
	}
	[self clearExecution:execution];
	[self detachEmpty:execution];
	return YES;
}

/* The subprocess whose inside the scope is. */
- (WFSubProcess *)containerOf:(WFProcessDefinition *)scope in:(WFProcessDefinition *)definition
{
	for (WFFlowNode *node in [definition.nodes allValues]) {
		if (![node isKindOfClass:[WFSubProcess class]]) {
			continue;
		}
		WFProcessDefinition *inner = [(WFSubProcess *)node innerDefinition];
		if (inner == scope) {
			return (WFSubProcess *)node;
		}
		WFSubProcess *nested = [self containerOf:scope in:inner];
		if (nested != nil) {
			return nested;
		}
	}
	return nil;
}

/* A subprocess instance opened without its start event: its inputs
 * mapped, its boundary events and event subprocesses armed, and its inner
 * scope, empty, answered for work to start in. */
- (WFExecutionEntity *)openScope:(WFSubProcess *)container on:(WFExecutionEntity *)path
{
	WFProcessDefinition *scope = [self scopeOf:container.elementId execution:path];
	path.activityId = container.elementId;
	path.activityInstanceId = [WFCommandContext newId];
	[self activityStarted:container execution:path];
	WFExecutionEntity *inner = [self newChildOf:path concurrent:NO];
	path.isActive = NO;
	if (![self mapInputsOf:container from:path into:inner]) {
		return nil;
	}
	[self armBoundaryEventsOf:container scope:scope on:inner];
	[self beginScope:container.innerDefinition on:inner];
	if (container.isAdHoc) {
		inner.isActive = NO;
		for (WFEvent *event in [self freeCatchesIn:container.innerDefinition]) {
			[self arm:event on:inner];
		}
	}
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
	    && [self adHocOf:scopeExecution] == nil) {
		scopeExecution.isActive = YES;
		return scopeExecution;
	}
	return [self pathBeside:scopeExecution keeping:[self scopeWaitsOf:[self definitionScopeOf:scopeExecution]]];
}

- (BOOL)execution:(WFExecutionEntity *)execution isUnder:(NSString *)activityInstanceId
{
	for (WFExecutionEntity *scope = execution; scope != nil; scope = scope.parent) {
		if ([scope.activityInstanceId isEqualToString:activityInstanceId]) {
			return YES;
		}
	}
	return NO;
}

/* The scope execution the node's flow runs in: the subprocess instances
 * around it, found or opened, the ancestor saying which when there are
 * several. nil, with the command failed, when that cannot be. */
- (WFExecutionEntity *)scopeExecutionFor:(WFFlowNode *)node
                                    root:(WFExecutionEntity *)root
                                ancestor:(NSString *)ancestor
{
	WFProcessDefinition *definition = [self definitionForExecution:root];
	NSMutableArray *chain = [NSMutableArray array];
	for (WFProcessDefinition *scope = [definition scopeOfFlowNode:node.elementId];
	     scope != nil && scope != definition; ) {
		WFSubProcess *container = [self containerOf:scope in:definition];
		if (container == nil) {
			break;
		}
		[chain insertObject:container atIndex:0];
		scope = [definition scopeOfFlowNode:container.elementId];
	}
	WFExecutionEntity *current = root;
	for (WFSubProcess *container in chain) {
		if (container.multiInstance != nil || container.isTriggeredByEvent) {
			[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:
				@"%@ is inside %@, and instances cannot be started inside a %@ subprocess",
				node.elementId, container.elementId, container.multiInstance != nil ? @"multi-instance" : @"event"])];
			return nil;
		}
		NSMutableArray *hosts = [NSMutableArray array];
		for (WFExecutionEntity *execution in [self executionsUnder:current]) {
			if ([execution.activityId isEqualToString:container.elementId] && execution.activityInstanceId != nil
			    && ![execution.parent.activityInstanceId isEqualToString:execution.activityInstanceId]
			    && (ancestor == nil || [self execution:execution isUnder:ancestor]
			        || [self executionOfActivityInstance:ancestor under:execution] != nil)) {
				[hosts addObject:execution];
			}
		}
		if ([hosts count] > 1) {
			[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:
				@"%@ has %lu instances; name the ancestor activity instance to start %@ in",
				container.elementId, (unsigned long)[hosts count], node.elementId])];
			return nil;
		}
		if ([hosts count] == 1) {
			WFExecutionEntity *inner = nil;
			for (WFExecutionEntity *child in [[hosts firstObject] children]) {
				if (child.isScope && !child.isConcurrent && !WFGone(child)) {
					inner = child;
				}
			}
			current = inner ?: current;
			continue;
		}
		current = [self openScope:container on:[self newPathIn:current]];
		if (current == nil) {
			return nil;
		}
	}
	return current;
}

- (WFSequenceFlow *)flowWithId:(NSString *)flowId in:(WFProcessDefinition *)definition
{
	WFSequenceFlow *flow = [definition flowWithId:flowId];
	for (WFFlowNode *node in [definition.nodes allValues]) {
		if (flow == nil && [node isKindOfClass:[WFSubProcess class]]) {
			flow = [self flowWithId:flowId in:[(WFSubProcess *)node innerDefinition]];
		}
	}
	return flow;
}

- (void)startBefore:(NSString *)activityId
           ancestor:(NSString *)ancestor
          variables:(NSDictionary *)variables
               root:(WFExecutionEntity *)root
{
	WFFlowNode *node = [[self definitionForExecution:root] flowNodeWithId:activityId];
	if (node == nil || ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node kind] == WFEventKindBoundary)) {
		[self fail:WFCommandError(WFErrorUnknownElement, [NSString stringWithFormat:node == nil
			? @"the process has no activity %@" : @"%@ is a boundary event; start after it instead", activityId])];
		return;
	}
	WFExecutionEntity *scopeExecution = [self scopeExecutionFor:node root:root ancestor:ancestor];
	if (scopeExecution == nil) {
		return;
	}
	WFExecutionEntity *path = [self newPathIn:scopeExecution];
	for (NSString *name in variables) {
		if (![self setLocal:name value:[variables objectForKey:name] on:path]) {
			return;
		}
	}
	[self schedule:^{
		if (!WFGone(path)) {
			[self enter:node execution:path];
		}
	}];
}

- (void)startTransition:(NSString *)flowId root:(WFExecutionEntity *)root
{
	WFProcessDefinition *definition = [self definitionForExecution:root];
	WFSequenceFlow *flow = [self flowWithId:flowId in:definition];
	WFFlowNode *source = [definition flowNodeWithId:flow.sourceId];
	if (flow == nil || source == nil) {
		[self fail:WFCommandError(WFErrorUnknownElement, [NSString stringWithFormat:
			@"the process has no sequence flow %@", flowId])];
		return;
	}
	WFExecutionEntity *scopeExecution = [self scopeExecutionFor:source root:root ancestor:nil];
	if (scopeExecution == nil) {
		return;
	}
	[self take:@[ flow ] scope:[definition scopeOfFlowNode:source.elementId] execution:[self newPathIn:scopeExecution]];
}

- (void)modifyProcessInstance:(WFExecutionEntity *)root instructions:(NSArray<NSDictionary *> *)instructions
{
	if (root.suspended) {
		[self fail:WFCommandError(WFErrorSuspended, [NSString stringWithFormat:
			@"process instance %@ is suspended", root.processInstanceId])];
		return;
	}
	WFProcessDefinition *definition = [self definitionForExecution:root];
	for (NSDictionary *instruction in instructions) {
		if (_failure != nil) {
			return;
		}
		NSString *type = [instruction objectForKey:@"type"];
		NSString *target = [instruction objectForKey:@"target"];
		if ([type isEqualToString:@"startBefore"]) {
			[self startBefore:target ancestor:[instruction objectForKey:@"ancestor"]
			        variables:[instruction objectForKey:@"variables"] root:root];
		} else if ([type isEqualToString:@"startAfter"]) {
			WFFlowNode *node = [definition flowNodeWithId:target];
			NSArray *outgoing = [[definition scopeOfFlowNode:target] outgoingFlowsFrom:target];
			if (node == nil || [outgoing count] != 1) {
				[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:node == nil
					? @"the process has no activity %@" : @"%@ has %lu outgoing flows; start after an activity with one",
					target, (unsigned long)[outgoing count]])];
				return;
			}
			[self startTransition:[[outgoing firstObject] elementId] root:root];
		} else if ([type isEqualToString:@"startTransition"]) {
			[self startTransition:target root:root];
		} else if ([type isEqualToString:@"cancel"]) {
			[self cancelActivityInstance:target under:root];
		} else if ([type isEqualToString:@"cancelAll"]) {
			NSMutableArray *instances = [NSMutableArray array];
			for (WFExecutionEntity *execution in [self executionsUnder:root]) {
				if ([execution.activityId isEqualToString:target] && execution.activityInstanceId != nil
				    && ![instances containsObject:execution.activityInstanceId]) {
					[instances addObject:execution.activityInstanceId];
				}
			}
			for (NSString *activityInstanceId in instances) {
				/* An instance inside one canceled before it is gone already. */
				if ([self executionOfActivityInstance:activityInstanceId under:root] != nil) {
					[self cancelActivityInstance:activityInstanceId under:root];
				}
			}
		}
		/* Each instruction's work is done before the next looks. */
		[self runAgenda];
	}
	if (_failure == nil && !WFGone(root) && root.activityId == nil && [root.children count] == 0) {
		[self deleteProcessInstance:root reason:@"all activity instances were canceled"];
	}
}

#pragma mark - Migration

/* Whether two nodes are of one kind, as migration needs them to be. */
static BOOL
WFSameKind(WFFlowNode *a, WFFlowNode *b)
{
	if ([a class] != [b class] || (a.multiInstance == nil) != (b.multiInstance == nil)) {
		return NO;
	}
	if ([a isKindOfClass:[WFTask class]]) {
		return [(WFTask *)a kind] == [(WFTask *)b kind];
	}
	if ([a isKindOfClass:[WFEvent class]]) {
		return [(WFEvent *)a kind] == [(WFEvent *)b kind] && [(WFEvent *)a trigger] == [(WFEvent *)b trigger];
	}
	if ([a isKindOfClass:[WFGateway class]]) {
		return [(WFGateway *)a kind] == [(WFGateway *)b kind];
	}
	if ([a isKindOfClass:[WFSubProcess class]]) {
		return [(WFSubProcess *)a isTriggeredByEvent] == [(WFSubProcess *)b isTriggeredByEvent]
			&& [(WFSubProcess *)a isTransaction] == [(WFSubProcess *)b isTransaction];
	}
	return YES;
}

/* The id of the subprocess a node is in; nil at the process's level. */
- (NSString *)containerIdOf:(NSString *)nodeId in:(WFProcessDefinition *)definition
{
	WFProcessDefinition *scope = [definition scopeOfFlowNode:nodeId];
	return scope == definition ? nil : [[self containerOf:scope in:definition] elementId];
}

- (void)collectNodesOf:(WFProcessDefinition *)definition into:(NSMutableArray *)nodes
{
	for (WFFlowNode *node in [definition.nodes allValues]) {
		[nodes addObject:node];
		if ([node isKindOfClass:[WFSubProcess class]]) {
			[self collectNodesOf:[(WFSubProcess *)node innerDefinition] into:nodes];
		}
	}
}

- (NSDictionary<NSString *, NSDictionary *> *)migrationFrom:(WFProcessDefinition *)source
                                                          to:(WFProcessDefinition *)target
                                                    mappings:(NSArray<NSDictionary *> *)mappings
                                                    mapEqual:(BOOL)mapEqual
{
	NSMutableDictionary *resolved = [NSMutableDictionary dictionary];
	NSMutableArray *problems = [NSMutableArray array];
	for (NSDictionary *mapping in mappings) {
		NSString *from = [mapping objectForKey:@"source"];
		NSString *to = [mapping objectForKey:@"target"];
		WFFlowNode *a = [source flowNodeWithId:from];
		WFFlowNode *b = [target flowNodeWithId:to];
		if (a == nil || b == nil) {
			[problems addObject:[NSString stringWithFormat:@"%@ -> %@: %@ is not in the %@ definition",
				from, to, a == nil ? from : to, a == nil ? @"source" : @"target"]];
		} else if ([resolved objectForKey:from] != nil) {
			[problems addObject:[NSString stringWithFormat:@"%@ is mapped twice", from]];
		} else if (!WFSameKind(a, b)) {
			[problems addObject:[NSString stringWithFormat:@"%@ -> %@: they are not the same kind of activity", from, to]];
		} else {
			[resolved setObject:@{ @"target": b,
				@"updateEventTrigger": [mapping objectForKey:@"updateEventTrigger"] ?: @NO } forKey:from];
		}
	}
	if (mapEqual) {
		NSMutableArray *nodes = [NSMutableArray array];
		[self collectNodesOf:source into:nodes];
		for (WFFlowNode *a in nodes) {
			WFFlowNode *b = [target flowNodeWithId:a.elementId];
			NSString *containerA = [self containerIdOf:a.elementId in:source];
			NSString *containerB = b != nil ? [self containerIdOf:b.elementId in:target] : nil;
			if ([resolved objectForKey:a.elementId] == nil && b != nil && WFSameKind(a, b)
			    && (containerA == containerB || [containerA isEqualToString:containerB])) {
				[resolved setObject:@{ @"target": b, @"updateEventTrigger": @NO } forKey:a.elementId];
			}
		}
	}
	/* Each mapping stays in corresponding scopes, and a boundary event
	 * with its activity. */
	for (NSString *from in resolved) {
		WFFlowNode *b = [[resolved objectForKey:from] objectForKey:@"target"];
		NSString *containerA = [self containerIdOf:from in:source];
		NSString *containerB = [self containerIdOf:b.elementId in:target];
		NSString *mappedContainer = containerA != nil
			? [[[resolved objectForKey:containerA] objectForKey:@"target"] elementId] : nil;
		if (!(containerA == nil && containerB == nil) && ![mappedContainer isEqualToString:containerB]) {
			[problems addObject:[NSString stringWithFormat:
				@"%@ -> %@: the subprocess around %@ must be mapped to the one around %@", from, b.elementId,
				from, b.elementId]];
		}
		WFFlowNode *a = [source flowNodeWithId:from];
		if ([a isKindOfClass:[WFEvent class]] && [(WFEvent *)a kind] == WFEventKindBoundary) {
			NSString *host = [[[resolved objectForKey:[(WFEvent *)a attachedToId]] objectForKey:@"target"] elementId];
			if (![host isEqualToString:[(WFEvent *)b attachedToId]]) {
				[problems addObject:[NSString stringWithFormat:
					@"%@ -> %@: a boundary event's activity must be mapped to the target's", from, b.elementId]];
			}
		}
	}
	if ([problems count] > 0) {
		[self fail:WFCommandError(WFErrorInvalidDefinition, [NSString stringWithFormat:@"migration plan from %@ to %@: %@",
			source.definitionId, target.definitionId,
			[[problems sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"; "]])];
		return nil;
	}
	return resolved;
}

- (BOOL)migrate:(WFExecutionEntity *)root
      mappings:(NSDictionary<NSString *, NSDictionary *> *)mappings
        source:(WFProcessDefinition *)source
        target:(WFProcessDefinition *)target
{
	if (![root.definitionId isEqualToString:source.definitionId]) {
		[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:
			@"process instance %@ runs on %@, not on the plan's %@", root.processInstanceId,
			root.definitionId, source.definitionId])];
		return NO;
	}
	NSArray *executions = [self executionsUnder:root];
	NSMutableArray *problems = [NSMutableArray array];
	for (WFExecutionEntity *execution in executions) {
		NSString *activityId = execution.activityId;
		if (activityId == nil) {
			continue;
		}
		WFFlowNode *b = [[mappings objectForKey:activityId] objectForKey:@"target"];
		if (b == nil) {
			[problems addObject:[NSString stringWithFormat:@"%@ is not mapped", activityId]];
			continue;
		}
		WFFlowNode *a = [source flowNodeWithId:activityId];
		if ([self isScopeActivity:a scope:[source scopeOfFlowNode:activityId]]
		    != [self isScopeActivity:b scope:[target scopeOfFlowNode:b.elementId]]) {
			[problems addObject:[NSString stringWithFormat:
				@"%@ -> %@: one has boundary events or parameters and the other not", activityId, b.elementId]];
		}
	}
	if ([problems count] > 0) {
		NSArray *distinct = [[[NSSet setWithArray:problems] allObjects] sortedArrayUsingSelector:@selector(compare:)];
		[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:
			@"process instance %@ cannot be migrated: %@", root.processInstanceId,
			[distinct componentsJoinedByString:@"; "]])];
		return NO;
	}
	NSString *(^mapped)(NSString *) = ^NSString *(NSString *activityId) {
		return activityId == nil ? nil : [[[mappings objectForKey:activityId] objectForKey:@"target"] elementId];
	};
	NSPredicate *mine = [NSPredicate predicateWithFormat:@"processInstanceId == %@", root.processInstanceId];
	for (WFExecutionEntity *execution in executions) {
		execution.definitionId = target.definitionId;
		execution.activityId = mapped(execution.activityId) ?: execution.activityId;
	}
	for (WFTaskEntity *task in [self fetch:WFTaskName predicate:mine sort:nil limit:0]) {
		task.taskDefinitionKey = mapped(task.taskDefinitionKey) ?: task.taskDefinitionKey;
		task.definitionId = target.definitionId;
	}
	for (WFExternalTaskEntity *externalTask in [self fetch:WFExternalTaskName predicate:mine sort:nil limit:0]) {
		externalTask.activityId = mapped(externalTask.activityId) ?: externalTask.activityId;
	}
	for (WFIncidentEntity *incident in [self fetch:WFIncidentName predicate:mine sort:nil limit:0]) {
		incident.activityId = mapped(incident.activityId) ?: incident.activityId;
	}
	/* Waits for events that were not mapped go; those mapped keep their
	 * trigger unless the mapping updates it. */
	for (WFJobEntity *job in [self fetch:WFJobName predicate:mine sort:nil limit:0]) {
		NSDictionary *mapping = [mappings objectForKey:job.activityId];
		WFFlowNode *b = [mapping objectForKey:@"target"];
		if (b == nil) {
			[self historyJob:job state:WFJobLogStateDeleted];
			[self remove:job];
			continue;
		}
		job.activityId = b.elementId;
		if ([[mapping objectForKey:@"updateEventTrigger"] boolValue] && [job.jobType isEqualToString:WFJobTypeTimer]
		    && [b isKindOfClass:[WFEvent class]] && [(WFEvent *)b timer] != nil) {
			WFExecutionEntity *execution = job.execution;
			[self historyJob:job state:WFJobLogStateDeleted];
			[self remove:job];
			[self timer:execution event:(WFEvent *)b];
		}
	}
	for (WFEventSubscriptionEntity *subscription in [self fetch:WFSubscriptionName predicate:mine sort:nil limit:0]) {
		NSDictionary *mapping = [mappings objectForKey:subscription.activityId];
		WFFlowNode *b = [mapping objectForKey:@"target"];
		if (b == nil) {
			[self remove:subscription];
			continue;
		}
		subscription.activityId = b.elementId;
		if ([subscription.eventType isEqualToString:WFEventTypeCompensate]
		    || [subscription.eventType isEqualToString:WFEventTypeCompensating]) {
			subscription.eventName = mapped(subscription.eventName) ?: subscription.eventName;
		} else if ([subscription.eventType isEqualToString:WFEventTypeConditional]) {
			subscription.eventName = b.elementId;
		} else if ([[mapping objectForKey:@"updateEventTrigger"] boolValue]) {
			NSString *name = [b isKindOfClass:[WFTask class]] ? [(WFTask *)b messageName]
				: [subscription.eventType isEqualToString:WFEventTypeSignal] ? [(WFEvent *)b signalName]
				: [(WFEvent *)b messageName];
			subscription.eventName = name ?: subscription.eventName;
		}
	}
	/* Event scopes follow their subprocess, or go when it is not mapped. */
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
		NSString *moved = mapped(eventScope.activityId);
		if (moved == nil) {
			if (![eventScope isDeleted]) {
				[self remove:eventScope];
			}
			continue;
		}
		eventScope.definitionId = target.definitionId;
		eventScope.activityId = moved;
	}
	[self armWhatTheTargetAdds:executions target:target];
	if ([self records:WFHistoryLevelActivity]) {
		WFHistoricProcessInstanceEntity *history = [[self fetch:WFHistoricInstanceName predicate:mine sort:nil limit:1]
			lastObject];
		history.definitionId = target.definitionId;
		history.definitionKey = target.processId;
		for (WFHistoricActivityInstanceEntity *activity in [self fetch:WFHistoricActivityName
		         predicate:[NSPredicate predicateWithFormat:@"processInstanceId == %@ AND endTime == nil",
		             root.processInstanceId]
		              sort:nil
		             limit:0]) {
			NSString *activityId = activity.activityId;
			BOOL body = [activityId hasSuffix:@"#multiInstanceBody"];
			NSString *plain = body ? [activityId substringToIndex:[activityId length] - 18] : activityId;
			NSString *moved = mapped(plain);
			if (moved != nil) {
				activity.activityId = body ? [moved stringByAppendingString:@"#multiInstanceBody"] : moved;
			}
		}
	}
	return _failure == nil;
}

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
			for (WFSubProcess *handler in [self eventSubProcessesIn:scope]) {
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
		    || (node.multiInstance == nil && ![self isScopeActivity:node scope:nodeScope])) {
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
				[self timer:execution event:boundary];
			} else if (boundary.trigger == WFEventTriggerConditional) {
				[self waitForCondition:boundary on:execution];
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
			WFFlowNode *start = [definition flowNodeWithId:
				[[definition startEvent] elementId]];
			if (definition == nil || ![start isKindOfClass:[WFEvent class]]) {
				[self fail:error];
				return delivered;
			}
			[self startProcessInstance:definition businessKey:nil variables:variables startEvent:(WFEvent *)start
			                      part:[self partOf:(WFEvent *)start trigger:WFEventTriggerSignal name:signalName]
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
	[self activityEnded:execution.activityInstanceId canceled:NO];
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

/* The ad-hoc subprocess whose scope execution (or one instance's) this
 * is; nil for any other execution. */
- (WFSubProcess *)adHocOf:(WFExecutionEntity *)execution
{
	if (!execution.isScope || execution.isConcurrent || execution.isMultiInstanceBody || execution.parent == nil
	    || execution.parent.isMultiInstanceBody) {
		return nil;
	}
	WFExecutionEntity *host = execution.parent;
	WFFlowNode *node = [self node:host.activityId of:host];
	return [node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isAdHoc] ? (WFSubProcess *)node : nil;
}

/* Whether the ad-hoc subprocess completes now: it was told to, its
 * condition holds over its variables, or something interrupted it. Then
 * the paths still in it are canceled, if it says so; else it completes
 * once they have ended. */
- (BOOL)adHocCompletes:(WFExecutionEntity *)scope node:(WFSubProcess *)adHoc
{
	if (_failure != nil) {
		return NO;
	}
	if (!scope.isCompleting && adHoc.completionCondition != nil) {
		NSError *error = nil;
		BOOL holds = [adHoc.completionCondition evaluateWithVariables:[self visibleVariables:scope] error:&error];
		if (error != nil) {
			[self fail:error];
			return NO;
		}
		scope.isCompleting = holds;
	}
	if (!scope.isCompleting) {
		return NO;
	}
	NSArray *paths = [scope concurrentChildren];
	if ([paths count] == 0) {
		return YES;
	}
	if (!adHoc.cancelRemainingInstances) {
		return NO;
	}
	for (WFExecutionEntity *path in paths) {
		[self cancelSubtree:path];
		[self remove:path];
	}
	return YES;
}

/* An activity in an ad-hoc subprocess has completed on the path: whether
 * the subprocess completes, so that the path goes no further. */
- (BOOL)adHocCompletesAfter:(WFExecutionEntity *)path
{
	WFExecutionEntity *scope = path.isConcurrent ? path.parent : path;
	WFSubProcess *adHoc = [self adHocOf:scope];
	if (adHoc == nil || _failure != nil) {
		return NO;
	}
	if (!scope.isCompleting && adHoc.completionCondition != nil) {
		NSError *error = nil;
		BOOL holds = [adHoc.completionCondition evaluateWithVariables:[self visibleVariables:path] error:&error];
		if (error != nil) {
			[self fail:error];
			return NO;
		}
		scope.isCompleting = holds;
	}
	return scope.isCompleting;
}

/* The scope execution of the ad-hoc subprocess instance with that
 * activity instance id, or nil with the command failed. */
- (WFExecutionEntity *)adHocScope:(NSString *)activityInstanceId node:(WFSubProcess **)node
{
	NSArray *hosts = activityInstanceId == nil ? @[] : [self fetch:WFExecutionName
		predicate:[NSPredicate predicateWithFormat:@"activityInstanceId == %@", activityInstanceId]
		     sort:nil
		    limit:0];
	for (WFExecutionEntity *host in hosts) {
		for (WFExecutionEntity *child in host.children) {
			WFSubProcess *adHoc = [child isDeleted] ? nil : [self adHocOf:child];
			if (adHoc != nil) {
				*node = adHoc;
				return child;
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

- (NSArray<NSString *> *)enabledActivitiesIn:(WFExecutionEntity *)scope node:(WFSubProcess *)adHoc
{
	if (scope.isCompleting || (adHoc.isSequential && [[scope concurrentChildren] count] > 0)) {
		return @[];
	}
	NSMutableArray *enabled = [NSMutableArray array];
	for (WFFlowNode *node in [adHoc.innerDefinition.nodes allValues]) {
		if (![node isKindOfClass:[WFEvent class]] && ![node isKindOfClass:[WFGateway class]]
		    && [node.incomingFlowIds count] == 0 && !node.isForCompensation
		    && !([node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTriggeredByEvent])) {
			[enabled addObject:node.elementId];
		}
	}
	return [enabled sortedArrayUsingSelector:@selector(compare:)];
}

- (NSArray<NSString *> *)enabledActivitiesInAdHocSubProcess:(NSString *)activityInstanceId
{
	WFSubProcess *adHoc = nil;
	WFExecutionEntity *scope = [self adHocScope:activityInstanceId node:&adHoc];
	return scope != nil ? [self enabledActivitiesIn:scope node:adHoc] : nil;
}

- (BOOL)startActivity:(NSString *)activityId
    inAdHocSubProcess:(NSString *)activityInstanceId
            variables:(NSDictionary *)variables
{
	WFSubProcess *adHoc = nil;
	WFExecutionEntity *scope = [self adHocScope:activityInstanceId node:&adHoc];
	if (scope == nil || ![self isActiveInstance:scope]) {
		return NO;
	}
	if (![[self enabledActivitiesIn:scope node:adHoc] containsObject:activityId ?: @""]) {
		[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:
			@"%@ cannot start in %@: it is not one of its activities with no incoming flow, or the subprocess is completing%@",
			activityId, adHoc.elementId, adHoc.isSequential ? @" or running another" : @""])];
		return NO;
	}
	WFExecutionEntity *path = [self pathBeside:scope keeping:[self scopeWaitsOf:adHoc.innerDefinition]];
	for (NSString *name in variables) {
		if (![self setLocal:name value:[variables objectForKey:name] on:path]) {
			return NO;
		}
	}
	WFFlowNode *target = [adHoc.innerDefinition nodeWithId:activityId];
	[self schedule:^{
		if (!WFGone(path)) {
			[self enter:target execution:path];
		}
	}];
	return YES;
}

- (BOOL)completeAdHocSubProcess:(NSString *)activityInstanceId
{
	WFSubProcess *adHoc = nil;
	WFExecutionEntity *scope = [self adHocScope:activityInstanceId node:&adHoc];
	if (scope == nil || ![self isActiveInstance:scope]) {
		return NO;
	}
	scope.isCompleting = YES;
	if ([self adHocCompletes:scope node:adHoc]) {
		[self scopeEnded:scope];
	}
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
		: [self caseVariablesOfInstance:row.caseInstanceId];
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

- (void)executeTask:(WFTask *)task execution:(WFExecutionEntity *)execution
{
	if (task.kind == WFTaskKindManual || task.kind == WFTaskKindNone) {
		[self completeActivity:execution];
		return;
	}
	if (task.kind == WFTaskKindReceive) {
		if (task.isInstantiate && [_messageStarts containsObject:execution.processInstanceId]) {
			/* Its message started the instance: it has come. */
			[_messageStarts removeObject:execution.processInstanceId];
			[self completeActivity:execution];
			return;
		}
		[self subscribe:execution message:task.messageName activity:task.elementId];
		return;
	}
	if (task.kind == WFTaskKindBusinessRule && (task.decisionRef != nil || task.decisionRefExpression != nil)) {
		[self evaluateDecisionOf:task execution:execution];
		return;
	}
	if (task.delegate != nil) {
		[self runDelegateOf:task execution:execution];
		return;
	}
	if (task.kind == WFTaskKindUser) {
		WFTaskEntity *row = [self insert:WFTaskName];
		row.taskId = [WFCommandContext newId];
		row.name = task.name;
		row.taskDefinitionKey = task.elementId;
		row.assignee = task.assignee;
		row.processInstanceId = execution.processInstanceId;
		row.definitionId = execution.definitionId;
		row.tenantId = execution.tenantId;
		row.activityInstanceId = execution.activityInstanceId;
		row.createdAt = [NSDate date];
		row.priority = 50;
		row.execution = execution;
		row.processInstance = [execution processInstance];
		if (task.form != nil) {
			row.form = [[self fetch:@"WFFormRecord"
			              predicate:[NSPredicate predicateWithFormat:@"formId == %@",
			                  [NSString stringWithFormat:@"%@:%@", execution.definitionId, task.elementId]]
			                   sort:nil
			                  limit:1] lastObject];
		}
		if (![self assign:task to:row]) {
			return;
		}
		[self taskStarted:row];
		if (![self fireTaskListeners:WFListenerEventCreate task:row]
		    || (row.assignee != nil && ![self fireTaskListeners:WFListenerEventAssignment task:row])) {
			return;
		}
		WFWorkItem *value = [WFWorkItem wf_workItemWithEntity:row];
		WFProcessEngine *engine = self.engine;
		[self afterCommit:^{
			[engine wf_taskCreated:value];
		}];
		return;
	}
	/* Service, send, business rule and script tasks are external tasks
	 * under the action's topic. */
	WFExternalTaskEntity *row = [self insert:WFExternalTaskName];
	row.externalTaskId = [WFCommandContext newId];
	row.topic = task.actionKey ?: task.elementId;
	row.activityId = task.elementId;
	row.activityInstanceId = execution.activityInstanceId;
	row.processInstanceId = execution.processInstanceId;
	row.tenantId = execution.tenantId;
	row.createdAt = [NSDate date];
	row.execution = execution;
	/* The task's own priority, else the process's, else 0. */
	NSNumber *priority = task.taskPriority
		?: [[self definitionForExecution:execution] defaultTaskPriority];
	row.priority = [priority longLongValue];
	NSString *externalTaskId = row.externalTaskId;
	NSString *processInstanceId = row.processInstanceId;
	WFProcessEngine *engine = self.engine;
	[self afterCommit:^{
		[engine wf_externalTaskCreated:externalTaskId processInstanceId:processInstanceId];
	}];
}

#pragma mark - Decisions

/* A value history can keep as JSON: dates as ISO-8601 text. */
static id
WFJSONValue(id value)
{
	if ([value isKindOfClass:[NSDate class]]) {
		NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
		[formatter setLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
		[formatter setTimeZone:[NSTimeZone timeZoneWithName:@"UTC"]];
		[formatter setDateFormat:@"yyyy-MM-dd'T'HH:mm:ss'Z'"];
		return [formatter stringFromDate:value];
	}
	if ([value isKindOfClass:[NSArray class]]) {
		NSMutableArray *items = [NSMutableArray array];
		for (id item in value) {
			[items addObject:WFJSONValue(item)];
		}
		return items;
	}
	if ([value isKindOfClass:[NSDictionary class]]) {
		NSMutableDictionary *entries = [NSMutableDictionary dictionary];
		for (id key in value) {
			[entries setObject:WFJSONValue([value objectForKey:key]) forKey:[key description]];
		}
		return entries;
	}
	if (value == nil || [value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]]
	    || value == [NSNull null]) {
		return value ?: [NSNull null];
	}
	return [value description];
}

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
	if ([self records:WFHistoryLevelFull]) {
		WFHistoricDecisionInstanceEntity *row = [self insert:@"WFHistoricDecisionInstance"];
		row.decisionInstanceId = [WFCommandContext newId];
		row.decisionDefinitionId = decision.definitionId;
		row.decisionKey = decision.key;
		row.processInstanceId = execution.processInstanceId;
		row.tenantId = decision.tenantId;
		row.activityId = execution.activityId;
		row.activityInstanceId = execution.activityInstanceId;
		row.evaluationTime = [NSDate date];
		row.sequence = [self.engine wf_nextSequence];
		row.inputs = [NSJSONSerialization dataWithJSONObject:WFJSONValue(inputs) options:0 error:NULL];
		row.outputs = [NSJSONSerialization dataWithJSONObject:WFJSONValue(result.resultList) options:0 error:NULL];
	}
	return result;
}

/* The version of the task's decision its binding picks. */
- (WFDecisionDefinition *)decisionOf:(WFTask *)task execution:(WFExecutionEntity *)execution
{
	return [self decisionOf:task variables:[self visibleVariables:execution] tenant:execution.tenantId
	           deploymentId:[[self definitionForExecution:execution] deploymentId]];
}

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
- (void)evaluateDecisionOf:(WFTask *)task execution:(WFExecutionEntity *)execution
{
	WFDecisionDefinition *decision = [self decisionOf:task execution:execution];
	WFDecisionResult *result = decision != nil
		? [self evaluateDecision:decision variables:[self visibleVariables:execution] execution:execution] : nil;
	if (result == nil) {
		return;
	}
	if (task.resultVariable != nil) {
		id value = [self valueOf:result mappedBy:task];
		if (value == nil || ![self setVariables:@{ task.resultVariable: value } from:execution]) {
			return;
		}
	}
	[self completeActivity:execution];
}

/* What of the result the task keeps, as its mapDecisionResult says:
 * NSNull for nothing, nil, with the command failed, for a result the
 * mapping cannot take. */
- (id)valueOf:(WFDecisionResult *)result mappedBy:(WFTask *)task
{
	NSError *error = nil;
	id value = nil;
	switch (task.mapDecisionResult) {
	case WFDecisionResultMappingResultList:
		value = result.resultList;
		break;
	case WFDecisionResultMappingSingleResult:
		value = [result singleResult:&error];
		break;
	case WFDecisionResultMappingSingleEntry:
		value = [result singleEntry:&error];
		break;
	case WFDecisionResultMappingCollectEntries: {
		NSMutableSet *names = [NSMutableSet set];
		for (NSDictionary *each in result.resultList) {
			[names addObjectsFromArray:[each allKeys]];
		}
		if ([names count] > 1) {
			error = WFCommandError(WFErrorDecision, [NSString stringWithFormat:
				@"collectEntries needs a single output, and the result has %@",
				[[[names allObjects] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "]]);
		}
		value = [result collectEntries:[names anyObject]];
		break;
	}
	}
	if (error != nil) {
		[self fail:WFCommandError(WFErrorDecision, [NSString stringWithFormat:@"%@: %@",
			task.elementId, [error localizedDescription]])];
		return nil;
	}
	return value ?: [NSNull null];
}

- (void)completeActivity:(WFExecutionEntity *)execution
{
	WFFlowNode *node = [self node:execution.activityId of:execution];
	if (node == nil) {
		return;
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
	[self recordCompensationFor:node execution:execution];
	/* The activity is done, even when an async continuation holds back
	 * the flows out of it. */
	[self activityEnded:execution.activityInstanceId canceled:NO];
	if (node.isAsyncAfter && ![node isKindOfClass:[WFGateway class]]) {
		/* The command stops here; a job takes the outgoing flows. */
		[self job:WFJobTypeAsyncAfter execution:execution node:node due:[NSDate date]];
		return;
	}
	[self leaveNow:node execution:execution];
}

- (void)leaveNow:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	if ([self isInstance:execution of:node]) {
		/* An instance does not take the flows: its body counts it. */
		[self instanceCompleted:execution node:node];
		return;
	}
	WFProcessDefinition *scope = [self scopeOf:node.elementId execution:execution];
	if (scope.isAdHoc && ![node isKindOfClass:[WFEvent class]] && ![node isKindOfClass:[WFGateway class]]
	    && [self adHocCompletesAfter:execution]) {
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
	[self activityEnded:execution.activityInstanceId canceled:NO];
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
	WFSubProcess *adHoc = [self adHocOf:level];
	if (adHoc != nil) {
		/* An ad-hoc subprocess does not end with its paths. */
		if ([self adHocCompletes:level node:adHoc]) {
			[self scopeEnded:level];
		} else if (_failure == nil) {
			[self retryInclusiveJoinsAt:level];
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
	[self retryInclusiveJoinsAt:level];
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
		WFExecutionEntity *thrower = scopeExecution.parent;
		[self remove:scopeExecution];
		[self compensateNext:thrower];
		return;
	}
	WFSubProcess *adHoc = [self adHocOf:scopeExecution];
	if (adHoc != nil) {
		/* The path the scope execution itself held -- an interrupting event
		 * subprocess's -- has ended. */
		scopeExecution.activityId = nil;
		scopeExecution.activityInstanceId = nil;
		scopeExecution.isActive = NO;
		if (![self adHocCompletes:scopeExecution node:adHoc]) {
			return;
		}
	}
	if (scopeExecution.parent.isMultiInstanceBody) {
		/* An instance whose path ended without leaving the activity -- an
		 * uncaught error -- is done all the same. */
		WFFlowNode *node = [self node:scopeExecution.parent.activityId of:scopeExecution];
		if (node != nil) {
			[self instanceCompleted:scopeExecution node:node];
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
		if ([self keepEventScope:scopeExecution of:node host:host]) {
			host.isActive = YES;
			[self leave:node execution:host];
			return;
		}
		[self carryCompensationsOutOf:scopeExecution node:node host:host];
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
	WFHistoricProcessInstanceEntity *history = [[self fetch:WFHistoricInstanceName
	                                              predicate:[NSPredicate predicateWithFormat:
	                                                  @"processInstanceId == %@",
	                                                  root.processInstanceId]
	                                                   sort:nil
	                                                  limit:1] lastObject];
	history.endTime = [NSDate date];
	history.state = WFHistoricStateCompleted;
	WFProcessInstance *value = [WFProcessInstance wf_instanceWithExecution:root
		definition:[self definitionForExecution:root]
		ended:YES];
	WFExecutionEntity *caller = root.superExecution;
	NSString *caseCaller = root.superCaseExecutionId;
	NSDictionary *calledVariables = caller != nil || caseCaller != nil ? [self visibleVariables:root] : nil;
	if (caller == nil || ![self keepCalledInstance:root for:caller]) {
		[self remove:root];
	}
	if (caller != nil) {
		[self returnFrom:calledVariables to:caller];
	}
	if (caseCaller != nil) {
		[self calledInstanceOf:caseCaller completedWith:calledVariables];
	}
	WFProcessEngine *engine = self.engine;
	[self afterCommit:^{
		[engine wf_processInstanceEnded:value];
	}];
}

#pragma mark - Gateways

- (WFSequenceFlow *)chooseExclusive:(WFGateway *)gateway
                              scope:(WFProcessDefinition *)scope
                          execution:(WFExecutionEntity *)execution
{
	WFSequenceFlow *fallback = nil;
	for (WFSequenceFlow *flow in [self ordered:[scope outgoingFlowsFrom:gateway.elementId] scope:scope]) {
		if (flow.isDefaultFlow || [flow.elementId isEqualToString:gateway.defaultFlowId]) {
			fallback = flow;
			continue;
		}
		NSError *error = nil;
		BOOL holds = [self condition:flow holdsFor:execution error:&error];
		if (error != nil) {
			[self fail:error];
			return nil;
		}
		if (holds) {
			return flow;
		}
	}
	if (fallback == nil) {
		[self fail:WFCommandError(WFErrorNoPath,
			[NSString stringWithFormat:@"exclusive gateway %@ matched no outgoing flow",
				gateway.elementId])];
	}
	return fallback;
}

- (NSArray *)chooseInclusive:(WFGateway *)gateway
                       scope:(WFProcessDefinition *)scope
                   execution:(WFExecutionEntity *)execution
{
	NSMutableArray *taken = [NSMutableArray array];
	WFSequenceFlow *fallback = nil;
	for (WFSequenceFlow *flow in [self ordered:[scope outgoingFlowsFrom:gateway.elementId] scope:scope]) {
		if (flow.isDefaultFlow || [flow.elementId isEqualToString:gateway.defaultFlowId]) {
			fallback = flow;
			continue;
		}
		NSError *error = nil;
		BOOL holds = [self condition:flow holdsFor:execution error:&error];
		if (error != nil) {
			[self fail:error];
			return nil;
		}
		if (holds) {
			[taken addObject:flow];
		}
	}
	if ([taken count] == 0 && fallback != nil) {
		[taken addObject:fallback];
	}
	if ([taken count] == 0) {
		[self fail:WFCommandError(WFErrorNoPath,
			[NSString stringWithFormat:@"inclusive gateway %@ matched no outgoing flow",
				gateway.elementId])];
		return nil;
	}
	return taken;
}

/* Outgoing flows in document order, so the first matching condition of an
 * exclusive gateway is well defined. */
- (NSArray *)ordered:(NSArray<WFSequenceFlow *> *)flows scope:(WFProcessDefinition *)scope
{
	return [flows sortedArrayUsingComparator:^NSComparisonResult(WFSequenceFlow *a, WFSequenceFlow *b) {
		NSUInteger ia = [scope.flowOrder indexOfObject:a.elementId];
		NSUInteger ib = [scope.flowOrder indexOfObject:b.elementId];
		return ia < ib ? NSOrderedAscending : ia > ib ? NSOrderedDescending : NSOrderedSame;
	}];
}

- (void)executeGateway:(WFGateway *)gateway
                 scope:(WFProcessDefinition *)scope
             execution:(WFExecutionEntity *)execution
{
	NSArray *incoming = [scope incomingFlowsTo:gateway.elementId];
	NSArray *outgoing = [scope outgoingFlowsFrom:gateway.elementId];
	switch (gateway.kind) {
	case WFGatewayKindExclusive:
		[self depart:gateway scope:scope execution:execution];
		return;
	case WFGatewayKindParallel:
		if ([incoming count] > 1) {
			[self joinParallel:gateway incoming:[incoming count] scope:scope execution:execution];
		} else {
			[self depart:gateway scope:scope execution:execution];
		}
		return;
	case WFGatewayKindInclusive:
		if ([incoming count] > 1) {
			execution.isActive = NO;
			WFExecutionEntity *level = [self levelOf:execution];
			[self arriveAtJoin:level];
			[self tryInclusiveJoin:gateway scope:scope level:level];
		} else {
			[self depart:gateway scope:scope execution:execution];
		}
		return;
	case WFGatewayKindComplex: {
		execution.isActive = NO;
		WFExecutionEntity *level = [self levelOf:execution];
		[self arriveAtJoin:level];
		[self tryComplex:gateway scope:scope level:level];
		return;
	}
	case WFGatewayKindEventBased:
		for (WFSequenceFlow *flow in outgoing) {
			WFFlowNode *target = [scope nodeWithId:flow.targetId];
			WFEvent *event = [target isKindOfClass:[WFEvent class]] ? (WFEvent *)target : nil;
			if (event.kind == WFEventKindIntermediateCatch
			    && (event.trigger == WFEventTriggerMessage || event.trigger == WFEventTriggerTimer
			        || event.trigger == WFEventTriggerSignal || event.trigger == WFEventTriggerConditional
			        || (event.trigger == WFEventTriggerMultiple && !event.isParallelMultiple))) {
				/* A multiple event's first part wins, as any event does. */
				[self arm:event on:execution];
			} else if ([self isPlainReceiveTask:target scope:scope]) {
				[self subscribe:execution message:[(WFTask *)target messageName] activity:target.elementId];
			} else {
				[self fail:WFCommandError(WFErrorInvalidDefinition,
					[NSString stringWithFormat:
						@"event-based gateway %@ may only be followed by message, timer, signal or conditional "
						@"catch events, and receive tasks without boundary events, loops or parameters",
						gateway.elementId])];
				return;
			}
		}
		return;
	}
}

/* A receive task an event-based gateway can wait for: one that is not a
 * scope of its own, since the gateway's path passes it without entering. */
- (BOOL)isPlainReceiveTask:(WFFlowNode *)node scope:(WFProcessDefinition *)scope
{
	return [node isKindOfClass:[WFTask class]] && [(WFTask *)node kind] == WFTaskKindReceive
		&& ![self isScopeActivity:node scope:scope] && node.multiInstance == nil && !node.isAsyncBefore;
}

/* The path leaves the gateway, after any join: by its choice of flows, or,
 * with asyncAfter, by a job that makes that choice. */
- (void)depart:(WFGateway *)gateway
         scope:(WFProcessDefinition *)scope
     execution:(WFExecutionEntity *)execution
{
	if (![self fire:gateway.executionListeners event:WFListenerEventEnd on:execution activity:gateway.elementId
	      canceled:NO]) {
		return;
	}
	if (gateway.isAsyncAfter) {
		[self activityEnded:execution.activityInstanceId canceled:NO];
		[self job:WFJobTypeAsyncAfter execution:execution node:gateway due:[NSDate date]];
		return;
	}
	[self departNow:gateway scope:scope execution:execution];
}

- (void)departNow:(WFGateway *)gateway
            scope:(WFProcessDefinition *)scope
        execution:(WFExecutionEntity *)execution
{
	switch (gateway.kind) {
	case WFGatewayKindExclusive: {
		WFSequenceFlow *flow = [self chooseExclusive:gateway scope:scope execution:execution];
		if (flow != nil) {
			[self take:@[ flow ] scope:scope execution:execution];
		}
		return;
	}
	case WFGatewayKindParallel:
		/* Conditions on a parallel gateway's flows are ignored. */
		[self take:[scope outgoingFlowsFrom:gateway.elementId] scope:scope execution:execution];
		return;
	case WFGatewayKindInclusive: {
		NSArray *flows = [self chooseInclusive:gateway scope:scope execution:execution];
		if (flows != nil) {
			[self take:flows scope:scope execution:execution];
		}
		return;
	}
	case WFGatewayKindEventBased:
	case WFGatewayKindComplex:
		/* A complex gateway chooses its flows as it activates or resets. */
		return;
	}
}

/* A path arrives at a join, which reads the other paths and writes none
 * of them. Every arrival updates the scope execution, so of two commands
 * arriving at once the second to commit conflicts instead of each missing
 * the other -- provided what a command saw of the other paths is no older
 * than its snapshot of the scope execution. A path this context loaded
 * earlier in the command keeps the values it had then, so the scope
 * execution is read first and the other paths again after it. */
- (void)arriveAtJoin:(WFExecutionEntity *)level
{
	level.lockRevision += 1;
	/* Each path is made a fault again and read at once, with no staleness
	 * allowed: Core Data otherwise fulfils a fault from a row it cached. */
	NSTimeInterval staleness = [_context stalenessInterval];
	[_context setStalenessInterval:0.0];
	for (WFExecutionEntity *path in [level.children allObjects]) {
		if (![path isInserted] && ![path isDeleted] && ![path hasChanges]) {
			[_context refreshObject:path mergeChanges:NO];
			(void)path.activityId;
		}
	}
	[_context setStalenessInterval:staleness];
}

- (NSArray<WFExecutionEntity *> *)waitingAt:(WFGateway *)gateway level:(WFExecutionEntity *)level
{
	NSMutableArray *waiting = [NSMutableArray array];
	for (WFExecutionEntity *path in [self pathsAt:level]) {
		if (!path.isActive && [path.activityId isEqualToString:gateway.elementId]) {
			[waiting addObject:path];
		}
	}
	return waiting;
}

/* After a join removed the other arrivals: one path left folds back into
 * its scope execution, which carries on. */
- (WFExecutionEntity *)continueAfterJoin:(WFExecutionEntity *)survivor
                                   level:(WFExecutionEntity *)level
{
	survivor.isActive = YES;
	if (survivor.isConcurrent && [[level concurrentChildren] count] == 1 && [self adHocOf:level] == nil) {
		[self compact:level into:survivor];
		return level;
	}
	return survivor;
}

- (void)joinParallel:(WFGateway *)gateway
            incoming:(NSUInteger)incoming
               scope:(WFProcessDefinition *)scope
           execution:(WFExecutionEntity *)execution
{
	execution.isActive = NO;
	WFExecutionEntity *level = [self levelOf:execution];
	[self arriveAtJoin:level];
	NSArray *waiting = [self waitingAt:gateway level:level];
	if ([waiting count] < incoming) {
		return;
	}
	NSUInteger joined = 1;
	for (WFExecutionEntity *other in waiting) {
		if (other != execution && joined < incoming) {
			[self activityEnded:other.activityInstanceId canceled:NO];
			[self remove:other];
			joined += 1;
		}
	}
	WFExecutionEntity *path = [self continueAfterJoin:execution level:level];
	[self depart:gateway scope:scope execution:path];
}

/* Can a path at from still arrive at the gateway? Follows sequence flows
 * and the flows of boundary events on the way. */
- (BOOL)canReach:(NSString *)target from:(NSString *)from scope:(WFProcessDefinition *)scope
{
	if (from == nil) {
		return NO;
	}
	NSMutableSet *seen = [NSMutableSet setWithObject:from];
	NSMutableArray *queue = [NSMutableArray arrayWithObject:from];
	while ([queue count] > 0) {
		NSString *current = [queue objectAtIndex:0];
		[queue removeObjectAtIndex:0];
		NSMutableArray *sources = [NSMutableArray arrayWithObject:current];
		for (WFEvent *boundary in [scope boundaryEventsAttachedTo:current]) {
			[sources addObject:boundary.elementId];
		}
		for (NSString *source in sources) {
			for (WFSequenceFlow *flow in [scope outgoingFlowsFrom:source]) {
				if ([flow.targetId isEqualToString:target]) {
					return YES;
				}
				if (![seen containsObject:flow.targetId]) {
					[seen addObject:flow.targetId];
					[queue addObject:flow.targetId];
				}
			}
		}
	}
	return NO;
}

- (void)tryInclusiveJoin:(WFGateway *)gateway
                   scope:(WFProcessDefinition *)scope
                   level:(WFExecutionEntity *)level
{
	NSArray *waiting = [self waitingAt:gateway level:level];
	if ([waiting count] == 0) {
		return;
	}
	for (WFExecutionEntity *path in [self pathsAt:level]) {
		if (![waiting containsObject:path]
		    && [self canReach:gateway.elementId from:path.activityId scope:scope]) {
			return;
		}
	}
	WFExecutionEntity *survivor = [waiting objectAtIndex:0];
	for (WFExecutionEntity *other in waiting) {
		if (other != survivor) {
			[self activityEnded:other.activityInstanceId canceled:NO];
			[self remove:other];
		}
	}
	WFExecutionEntity *path = [self continueAfterJoin:survivor level:level];
	[self depart:gateway scope:scope execution:path];
}

/* Does the process join paths at an inclusive gateway anywhere? */
static BOOL
WFHasInclusiveJoin(WFProcessDefinition *definition)
{
	for (WFFlowNode *node in [definition.nodes allValues]) {
		if ([node isKindOfClass:[WFGateway class]]
		    && (([(WFGateway *)node kind] == WFGatewayKindInclusive
		         && [[definition incomingFlowsTo:node.elementId] count] > 1)
		        || [(WFGateway *)node kind] == WFGatewayKindComplex)) {
			return YES;
		}
		if ([node isKindOfClass:[WFSubProcess class]]
		    && WFHasInclusiveJoin([(WFSubProcess *)node innerDefinition])) {
			return YES;
		}
	}
	return NO;
}

- (void)retryInclusiveJoinsAt:(WFExecutionEntity *)level
{
	/* A path fewer may be what a path waiting at an inclusive join waits
	 * for, so the paths are read as an arrival reads them, and the scope
	 * execution updated: a path ending as another arrives conflicts. */
	WFProcessDefinition *definition = [self definitionForExecution:level];
	if (definition == nil || !WFHasInclusiveJoin(definition)) {
		return;
	}
	[self arriveAtJoin:level];
	NSMutableSet *gateways = [NSMutableSet set];
	for (WFExecutionEntity *path in [self pathsAt:level]) {
		if (path.isActive || path.activityId == nil) {
			continue;
		}
		WFFlowNode *node = [self node:path.activityId of:path];
		if ([node isKindOfClass:[WFGateway class]]
		    && ([(WFGateway *)node kind] == WFGatewayKindInclusive
		        || [(WFGateway *)node kind] == WFGatewayKindComplex)) {
			[gateways addObject:node.elementId];
		}
	}
	for (NSString *gatewayId in gateways) {
		WFGateway *gateway = (WFGateway *)[self node:gatewayId of:level];
		WFProcessDefinition *scope = [self scopeOf:gatewayId execution:level];
		[self schedule:^{
			if (WFGone(level)) {
				return;
			}
			if (gateway.kind == WFGatewayKindComplex) {
				[self tryComplex:gateway scope:scope level:level];
			} else {
				[self tryInclusiveJoin:gateway scope:scope level:level];
			}
		}];
	}
}

#pragma mark - Complex gateways

/* The incoming flows of the gateway a path at from could still take,
 * without passing the gateway: the inclusive join's reach, flow by flow. */
- (NSSet<NSString *> *)flowsInto:(WFGateway *)gateway from:(NSString *)from scope:(WFProcessDefinition *)scope
{
	NSMutableSet *found = [NSMutableSet set];
	if (from == nil || [from isEqualToString:gateway.elementId]) {
		return found;
	}
	NSMutableSet *seen = [NSMutableSet setWithObject:from];
	NSMutableArray *queue = [NSMutableArray arrayWithObject:from];
	while ([queue count] > 0) {
		NSString *current = [queue objectAtIndex:0];
		[queue removeObjectAtIndex:0];
		NSMutableArray *sources = [NSMutableArray arrayWithObject:current];
		for (WFEvent *boundary in [scope boundaryEventsAttachedTo:current]) {
			[sources addObject:boundary.elementId];
		}
		for (NSString *source in sources) {
			for (WFSequenceFlow *flow in [scope outgoingFlowsFrom:source]) {
				if ([flow.targetId isEqualToString:gateway.elementId]) {
					[found addObject:flow.elementId];
				} else if (![seen containsObject:flow.targetId]) {
					[seen addObject:flow.targetId];
					[queue addObject:flow.targetId];
				}
			}
		}
	}
	return found;
}

/* The flows a complex gateway sends tokens on: every one whose condition
 * holds, seeing waitingForStart; a flow without one only as it activates;
 * else the default. nil, the command failed, when it activates and none
 * is taken. */
- (NSArray<WFSequenceFlow *> *)chooseComplex:(WFGateway *)gateway
                                       scope:(WFProcessDefinition *)scope
                                   execution:(WFExecutionEntity *)execution
                                    starting:(BOOL)starting
{
	NSMutableDictionary *variables = [[self visibleVariables:execution] mutableCopy];
	[variables setObject:starting ? @YES : @NO forKey:@"waitingForStart"];
	NSMutableArray *taken = [NSMutableArray array];
	WFSequenceFlow *fallback = nil;
	for (WFSequenceFlow *flow in [self ordered:[scope outgoingFlowsFrom:gateway.elementId] scope:scope]) {
		if (flow.isDefaultFlow || [flow.elementId isEqualToString:gateway.defaultFlowId]) {
			fallback = flow;
			continue;
		}
		BOOL holds = starting;
		if (flow.condition != nil) {
			NSError *error = nil;
			holds = [flow.condition evaluateWithVariables:variables error:&error];
			if (error != nil) {
				[self fail:error];
				return nil;
			}
		}
		if (holds) {
			[taken addObject:flow];
		}
	}
	if ([taken count] == 0 && fallback != nil) {
		[taken addObject:fallback];
	}
	if ([taken count] == 0 && starting) {
		[self fail:WFCommandError(WFErrorNoPath,
			[NSString stringWithFormat:@"complex gateway %@ matched no outgoing flow", gateway.elementId])];
		return nil;
	}
	return taken;
}

/* A path arrived at the complex gateway, or one fewer may now come: it
 * activates, while waiting for start, or resets. */
- (void)tryComplex:(WFGateway *)gateway scope:(WFProcessDefinition *)scope level:(WFExecutionEntity *)level
{
	NSMutableArray *tokens = [NSMutableArray array];
	NSMutableArray *record = [NSMutableArray array];
	for (WFExecutionEntity *path in [self waitingAt:gateway level:level]) {
		[path.hasJoined ? record : tokens addObject:path];
	}
	if ([record count] == 0) {
		[self activateComplex:gateway scope:scope level:level tokens:tokens];
	} else {
		[self resetComplex:gateway scope:scope level:level tokens:tokens record:record];
	}
}

- (void)activateComplex:(WFGateway *)gateway
                  scope:(WFProcessDefinition *)scope
                  level:(WFExecutionEntity *)level
                 tokens:(NSArray<WFExecutionEntity *> *)tokens
{
	if ([tokens count] == 0) {
		return;
	}
	/* One token from each flow that has one, the first to arrive. */
	NSMutableDictionary *counts = [NSMutableDictionary dictionary];
	for (WFSequenceFlow *flow in [scope incomingFlowsTo:gateway.elementId]) {
		[counts setObject:@0 forKey:flow.elementId];
	}
	NSMutableDictionary *firsts = [NSMutableDictionary dictionary];
	for (WFExecutionEntity *token in tokens) {
		NSString *flowId = token.transitionId ?: @"";
		[counts setObject:@([[counts objectForKey:flowId] integerValue] + 1) forKey:flowId];
		if ([firsts objectForKey:flowId] == nil) {
			[firsts setObject:token forKey:flowId];
		}
	}
	if (gateway.activationCondition != nil) {
		NSMutableDictionary *variables = [[self visibleVariables:level] mutableCopy];
		[variables setObject:@([tokens count]) forKey:@"activationCount"];
		[variables setObject:counts forKey:@"activationCounts"];
		NSError *error = nil;
		BOOL holds = [gateway.activationCondition evaluateWithVariables:variables error:&error];
		if (error != nil) {
			[self fail:WFCommandError(WFErrorInvalidState, [NSString stringWithFormat:@"%@: %@", gateway.elementId,
				[error localizedDescription]])];
			return;
		}
		if (!holds) {
			return;
		}
	}
	NSArray *taken = [[firsts allValues] sortedArrayUsingComparator:^NSComparisonResult(WFExecutionEntity *a,
	                                                                                    WFExecutionEntity *b) {
		return [a.transitionId ?: @"" compare:b.transitionId ?: @""];
	}];
	WFExecutionEntity *leaving = [taken firstObject];
	NSArray *flows = [self chooseComplex:gateway scope:scope execution:leaving starting:YES];
	if (flows == nil) {
		return;
	}
	if (!leaving.isConcurrent) {
		/* The scope's one path: it steps back for two, the one that leaves
		 * and the gateway's record of the flow it came by. */
		WFExecutionEntity *path = [self newChildOf:level concurrent:YES];
		path.activityId = level.activityId;
		path.activityInstanceId = level.activityInstanceId;
		path.transitionId = level.transitionId;
		level.isActive = NO;
		level.activityId = nil;
		level.activityInstanceId = nil;
		level.transitionId = nil;
		leaving = path;
	}
	/* The gateway remembers the flows it took tokens from. */
	WFExecutionEntity *kept = [self newChildOf:level concurrent:YES];
	kept.activityId = gateway.elementId;
	kept.transitionId = leaving.transitionId;
	kept.isActive = NO;
	kept.hasJoined = YES;
	for (WFExecutionEntity *token in taken) {
		if (token != [taken firstObject]) {
			[self activityEnded:token.activityInstanceId canceled:NO];
			token.activityInstanceId = nil;
			token.hasJoined = YES;
		}
	}
	leaving.isActive = YES;
	leaving.transitionId = nil;
	[self leaveComplex:gateway flows:flows scope:scope execution:leaving];
	/* Every flow may have given its token: then it resets at once. */
	[self schedule:^{
		if (!WFGone(level)) {
			[self tryComplex:gateway scope:scope level:level];
		}
	}];
}

- (void)resetComplex:(WFGateway *)gateway
               scope:(WFProcessDefinition *)scope
               level:(WFExecutionEntity *)level
              tokens:(NSArray<WFExecutionEntity *> *)tokens
              record:(NSArray<WFExecutionEntity *> *)record
{
	NSMutableSet *given = [NSMutableSet set];
	for (WFExecutionEntity *kept in record) {
		[given addObject:kept.transitionId ?: @""];
	}
	NSMutableSet *arrived = [NSMutableSet set];
	for (WFExecutionEntity *token in tokens) {
		[arrived addObject:token.transitionId ?: @""];
	}
	NSMutableSet *pending = [NSMutableSet set];
	for (WFSequenceFlow *flow in [scope incomingFlowsTo:gateway.elementId]) {
		if (![given containsObject:flow.elementId] && ![arrived containsObject:flow.elementId]) {
			[pending addObject:flow.elementId];
		}
	}
	if ([pending count] > 0) {
		/* It waits for a path that can still bring a token on a pending
		 * flow, unless that path could as well arrive by another. */
		NSMutableSet *done = [given mutableCopy];
		[done unionSet:arrived];
		for (WFExecutionEntity *path in [self pathsAt:level]) {
			if ([tokens containsObject:path] || [record containsObject:path]) {
				continue;
			}
			NSSet *reach = [self flowsInto:gateway from:path.activityId scope:scope];
			if ([reach intersectsSet:pending] && ![reach intersectsSet:done]) {
				return;
			}
		}
	}
	/* It resets: one token from each flow that had given none. */
	NSMutableSet *consumed = [NSMutableSet set];
	for (WFExecutionEntity *token in tokens) {
		NSString *flowId = token.transitionId ?: @"";
		if (![given containsObject:flowId] && ![consumed containsObject:flowId]) {
			[consumed addObject:flowId];
			[self activityEnded:token.activityInstanceId canceled:NO];
			[self remove:token];
		}
	}
	WFExecutionEntity *leaving = [record firstObject];
	for (WFExecutionEntity *kept in record) {
		if (kept != leaving) {
			[self remove:kept];
		}
	}
	leaving.hasJoined = NO;
	leaving.transitionId = nil;
	leaving.isActive = YES;
	NSArray *flows = [self chooseComplex:gateway scope:scope execution:leaving starting:NO];
	if (flows == nil) {
		return;
	}
	if ([flows count] == 0) {
		/* Nothing to send: the record goes, as a path that ends. */
		[self endPath:leaving];
	} else {
		leaving.activityInstanceId = [WFCommandContext newId];
		[self activityStarted:gateway execution:leaving];
		[self leaveComplex:gateway flows:flows scope:scope execution:leaving];
	}
	/* Tokens on flows that had given one wait for its next activation. */
	[self schedule:^{
		if (!WFGone(level)) {
			[self tryComplex:gateway scope:scope level:level];
		}
	}];
}

- (void)leaveComplex:(WFGateway *)gateway
               flows:(NSArray<WFSequenceFlow *> *)flows
               scope:(WFProcessDefinition *)scope
           execution:(WFExecutionEntity *)execution
{
	if (![self fire:gateway.executionListeners event:WFListenerEventEnd on:execution activity:gateway.elementId
	      canceled:NO]) {
		return;
	}
	[self take:flows scope:scope execution:execution];
}

#pragma mark - History

- (BOOL)records:(WFHistoryLevel)level
{
	return self.engine.historyLevel >= level;
}

- (void)activityStarted:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	[self activityStarted:node execution:execution body:NO];
}

/* A multi-instance activity's body is an activity instance of its own,
 * as the reference records it: id#multiInstanceBody. */
- (void)bodyStarted:(WFFlowNode *)node execution:(WFExecutionEntity *)execution
{
	[self activityStarted:node execution:execution body:YES];
}

- (void)activityStarted:(WFFlowNode *)node execution:(WFExecutionEntity *)execution body:(BOOL)body
{
	if (![self records:WFHistoryLevelActivity] || execution.activityInstanceId == nil) {
		return;
	}
	WFHistoricActivityInstanceEntity *row = [self insert:WFHistoricActivityName];
	row.activityInstanceId = execution.activityInstanceId;
	row.activityId = body ? [node.elementId stringByAppendingString:@"#multiInstanceBody"]
		: node.elementId;
	row.activityName = [node.name isEqualToString:node.elementId] ? nil : node.name;
	row.activityType = body ? @"multiInstanceBody" : WFActivityType(node);
	row.processInstanceId = execution.processInstanceId;
	row.tenantId = execution.tenantId;
	row.startTime = [NSDate date];
	row.sequence = [self.engine wf_nextSequence];
	[_openActivities setObject:row forKey:row.activityInstanceId];
}

/* Ends the activity instance, if it is still open: several ways out of an
 * activity pass here, and only the first counts. */
- (void)activityEnded:(NSString *)activityInstanceId canceled:(BOOL)canceled
{
	if (![self records:WFHistoryLevelActivity] || activityInstanceId == nil) {
		return;
	}
	WFHistoricActivityInstanceEntity *row = [_openActivities objectForKey:activityInstanceId];
	if (row == nil) {
		row = [[self fetch:WFHistoricActivityName
		         predicate:[NSPredicate predicateWithFormat:
		             @"activityInstanceId == %@ AND endTime == nil", activityInstanceId]
		              sort:nil
		             limit:1] lastObject];
	}
	if (row == nil || row.endTime != nil) {
		return;
	}
	row.endTime = [NSDate date];
	row.canceled = canceled;
	[_openActivities removeObjectForKey:activityInstanceId];
}

- (WFHistoricTaskInstanceEntity *)historicTask:(NSString *)taskId
{
	return [[self fetch:WFHistoricTaskName
	          predicate:[NSPredicate predicateWithFormat:@"taskId == %@", taskId]
	               sort:nil
	              limit:1] lastObject];
}

- (void)taskStarted:(WFTaskEntity *)task
{
	if (![self records:WFHistoryLevelActivity]) {
		return;
	}
	WFHistoricTaskInstanceEntity *row = [self insert:WFHistoricTaskName];
	row.taskId = task.taskId;
	row.name = task.name;
	row.taskDefinitionKey = task.taskDefinitionKey;
	row.assignee = task.assignee;
	row.processInstanceId = task.processInstanceId;
	row.caseInstanceId = task.caseInstanceId;
	row.tenantId = task.tenantId;
	row.startTime = task.createdAt;
}

- (void)task:(NSString *)taskId endedBecause:(NSString *)reason
{
	if (![self records:WFHistoryLevelActivity]) {
		return;
	}
	WFHistoricTaskInstanceEntity *row = [self historicTask:taskId];
	if (row != nil && row.endTime == nil) {
		row.endTime = [NSDate date];
		row.deleteReason = reason;
	}
}

- (void)historyTask:(NSString *)taskId assignee:(NSString *)assignee
{
	if ([self records:WFHistoryLevelActivity]) {
		[self historicTask:taskId].assignee = assignee;
	}
}

- (void)historyTaskCompleted:(NSString *)taskId
{
	[self task:taskId endedBecause:WFTaskDeleteReasonCompleted];
}

- (void)historyJob:(WFJobEntity *)job state:(NSString *)state
{
	if (![self records:WFHistoryLevelFull]) {
		return;
	}
	WFHistoricJobLogEntity *row = [self insert:WFHistoricJobLogName];
	row.logId = [WFCommandContext newId];
	row.jobId = job.jobId;
	row.jobType = job.jobType;
	row.activityId = job.activityId;
	row.processInstanceId = job.processInstanceId;
	row.tenantId = job.tenantId;
	row.timestamp = [NSDate date];
	row.state = state;
	row.exceptionMessage = [state isEqualToString:WFJobLogStateFailed] ? job.exceptionMessage : nil;
	row.retries = job.retries;
	row.sequence = [self.engine wf_nextSequence];
}

- (void)incident:(NSString *)incidentId endedAs:(NSString *)state
{
	if (![self records:WFHistoryLevelFull]) {
		return;
	}
	WFHistoricIncidentEntity *row = [[self fetch:WFHistoricIncidentName
	                                   predicate:[NSPredicate predicateWithFormat:
	                                       @"incidentId == %@", incidentId]
	                                        sort:nil
	                                       limit:1] lastObject];
	if (row != nil && row.endTime == nil) {
		row.endTime = [NSDate date];
		row.state = state;
	}
}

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
				[self task:task.taskId endedBecause:WFTaskDeleteReasonDeleted];
			}
		}
		[ending addObject:execution];
		[self activityEnded:execution.activityInstanceId canceled:YES];
		for (WFIncidentEntity *incident in execution.incidents) {
			if (![incident isDeleted]) {
				[self incident:incident.incidentId endedAs:WFIncidentStateDeleted];
			}
		}
		for (WFJobEntity *job in execution.jobs) {
			if (![job isDeleted]) {
				[self historyJob:job state:WFJobLogStateDeleted];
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
			[self terminateCasesCalledBy:execution];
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
	if (![self records:WFHistoryLevelActivity]) {
		return;
	}
	WFHistoricProcessInstanceEntity *history = [[self fetch:WFHistoricInstanceName
	                                              predicate:[NSPredicate predicateWithFormat:
	                                                  @"processInstanceId == %@",
	                                                  instance.processInstanceId]
	                                                   sort:nil
	                                                  limit:1] lastObject];
	history.endTime = [NSDate date];
	history.state = WFHistoricStateInternallyTerminated;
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

- (void)recordHistoryOf:(WFVariableEntity *)variable
{
	if ([self records:WFHistoryLevelFull]) {
		WFHistoricVariableUpdateEntity *update = [self insert:WFHistoricUpdateName];
		update.updateId = [WFCommandContext newId];
		update.variableId = variable.variableId;
		update.name = variable.name;
		update.processInstanceId = variable.processInstanceId;
		update.caseInstanceId = variable.caseInstanceId;
		update.tenantId = variable.execution != nil ? variable.execution.tenantId
			: variable.caseExecution != nil ? variable.caseExecution.tenantId
			: [self tenantOfInstance:variable.processInstanceId];
		update.time = [NSDate date];
		update.sequence = [self.engine wf_nextSequence];
		[update wf_setValue:[variable wf_value]];
	}
	if (![self records:WFHistoryLevelAudit]) {
		return;
	}
	WFHistoricVariableEntity *history = [_historicVariables objectForKey:variable.variableId];
	if (history == nil) {
		history = [[self fetch:WFHistoricVariableName
		             predicate:[NSPredicate predicateWithFormat:@"variableId == %@",
		                 variable.variableId]
		                  sort:nil
		                 limit:1] lastObject];
	}
	if (history == nil) {
		history = [self insert:WFHistoricVariableName];
		history.variableId = variable.variableId;
		history.name = variable.name;
		history.processInstanceId = variable.processInstanceId;
		history.caseInstanceId = variable.caseInstanceId;
		history.scopeIsProcessInstance = variable.execution.parent == nil;
	}
	[_historicVariables setObject:history forKey:variable.variableId];
	[history wf_setValue:[variable wf_value]];
	history.updatedAt = [NSDate date];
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
	[self recordHistoryOf:variable];
	[self variable:variable changedBy:change];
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
		[self recordHistoryOf:variable];
		[self variable:variable changedBy:change];
	}
	return YES;
}

- (void)removeVariables:(NSArray<NSString *> *)names from:(WFExecutionEntity *)execution
{
	for (NSString *name in names) {
		WFVariableEntity *variable = [execution localVariableNamed:name];
		if (variable != nil) {
			/* History keeps the last value it had. */
			[self variable:variable changedBy:@"delete"];
			[self remove:variable];
		}
	}
}

@end
