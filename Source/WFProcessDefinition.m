#import "WFProcessDefinition.h"
#import "WFProcessDefinition+Repository.h"
#import "WFFlowElements.h"
#import "WFDuration.h"
#import "WFFeelInternal.h"
#import "WFIdentity+Internal.h"
#import "WFDefinitionValidator.h"

@interface WFFlowNode (WFBuilderAccess)
- (void)addIncomingFlowId:(NSString *)flowId;
- (void)addOutgoingFlowId:(NSString *)flowId;
- (void)setName:(NSString *)name;
- (void)setAsyncBefore:(BOOL)asyncBefore;
- (void)setAsyncAfter:(BOOL)asyncAfter;
- (void)setExclusive:(BOOL)exclusive;
- (void)setRetryTimeCycle:(NSString *)cycle;
- (void)setTaskPriority:(NSNumber *)priority;
- (void)setJobPriority:(NSNumber *)priority;
- (void)setMultiInstance:(WFMultiInstance *)multiInstance;
- (void)setForCompensation:(BOOL)forCompensation;
- (void)setForm:(WFFormDefinition *)form;
- (void)addInputParameter:(WFParameter *)parameter;
- (void)addOutputParameter:(WFParameter *)parameter;
- (void)addDataStore:(NSString *)name;
- (void)addExecutionListener:(WFListener *)listener;
@end

@interface WFMultiInstance (WFBuilderAccess)
- (void)setBehavior:(WFMultiInstanceBehavior)behavior event:(WFEvent *)event;
- (void)addComplexBehavior:(WFComplexBehavior *)complexBehavior;
@end

@interface WFSequenceFlow (WFBuilderAccess)
- (void)addListener:(WFListener *)listener;
- (void)setName:(NSString *)name;
- (void)setWaypoints:(NSArray<NSValue *> *)waypoints;
@end

@interface WFTask (WFBuilderAccess)
- (void)setInstantiate:(BOOL)instantiate;
- (void)setDelegate:(WFDelegateReference *)delegate;
- (void)addTaskListener:(WFListener *)listener;
- (void)setDecisionRef:(NSString *)decisionRef;
- (void)setDecisionBinding:(WFCalledElementBinding)binding;
- (void)setDecisionVersion:(NSInteger)version;
- (void)setDecisionRefExpression:(WFFeelExpression *)expression;
- (void)setDecisionVersionTag:(NSString *)versionTag;
- (void)setDecisionRefTenantId:(NSString *)tenantId;
- (void)setDecisionRefTenantIdExpression:(WFFeelExpression *)expression;
- (void)setResultVariable:(NSString *)resultVariable;
- (void)setMapDecisionResult:(WFDecisionResultMapping)mapping;
- (void)setSentMessage:(NSString *)messageName;
- (void)setAssigneeExpression:(WFFeelExpression *)expression;
- (void)setCandidateUsers:(WFFeelExpression *)expression;
- (void)setCandidateGroups:(WFFeelExpression *)expression;
- (void)setDueDate:(WFFeelExpression *)expression;
- (void)setFollowUpDate:(WFFeelExpression *)expression;
- (void)setPriority:(WFFeelExpression *)expression;
@end

@interface WFEvent (WFBuilderAccess)
- (void)setElementId:(NSString *)elementId;
- (void)wf_setParts:(NSArray<WFEvent *> *)parts parallel:(BOOL)parallel;
- (void)setInterrupting:(BOOL)interrupting;
- (void)setTimer:(WFTimer *)timer;
- (void)setCodeVariable:(NSString *)name;
- (void)setInitiatorVariable:(NSString *)name;
- (void)wf_setMessageName:(NSString *)name;
- (void)wf_setCondition:(WFEventCondition *)condition;
- (void)wf_setWaitsForCompletion:(BOOL)waits;
@end

@interface WFGateway (WFBuilderAccess)
- (void)wf_setActivationCondition:(WFFeelExpression *)condition;
@end

@interface WFSubProcess (WFBuilderAccess)
- (void)setTriggeredByEvent:(BOOL)triggeredByEvent;
- (void)setTransaction:(BOOL)transaction;
- (void)setAdHoc:(BOOL)adHoc;
- (void)setSequential:(BOOL)sequential;
- (void)setCancelRemainingInstances:(BOOL)cancelRemainingInstances;
- (void)setCompletionCondition:(WFFeelExpression *)completionCondition;
@end

@interface WFCallActivity (WFBuilderAccess)
- (void)setBinding:(WFCalledElementBinding)binding;
- (void)setCalledElementVersion:(NSInteger)version;
- (void)setCalledElementVersionTag:(NSString *)versionTag;
- (void)setCalledElementExpression:(WFFeelExpression *)expression;
- (void)setCallsCase:(BOOL)callsCase;
- (void)setCalledElementTenantId:(NSString *)tenantId;
- (void)setCalledElementTenantIdExpression:(WFFeelExpression *)expression;
- (void)setVariableMapping:(WFDelegateReference *)delegate;
- (void)addInput:(WFVariableMapping *)mapping;
- (void)addOutput:(WFVariableMapping *)mapping;
@end

@interface WFProcessDefinition ()
@property (nonatomic, readwrite) NSInteger version;
@property (nonatomic, readwrite, copy) NSString *definitionId;
@property (nonatomic, readwrite, copy) NSString *deploymentId;
@property (nonatomic, readwrite, copy) NSString *resourceName;
@property (nonatomic, readwrite, copy) NSString *tenantId;
@property (nonatomic, readwrite, strong) NSNumber *defaultTaskPriority;
@property (nonatomic, readwrite, strong) NSNumber *defaultJobPriority;
@property (nonatomic, readwrite, strong) NSNumber *historyTimeToLive;
@property (nonatomic, readwrite, copy) NSString *versionTag;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *dataObjects;
@property (nonatomic, readwrite, getter=isAdHoc) BOOL adHoc;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *candidateStarterUsers;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *candidateStarterGroups;
@property (nonatomic, readwrite, copy) NSArray<WFListener *> *executionListeners;
@property (nonatomic, readwrite, copy) NSArray<WFMessageFlow *> *messageFlows;
@property (nonatomic, readwrite, copy) NSArray<WFCorrelationProperty *> *correlationProperties;
/* Node id to @[node, scope definition], for the whole tree. */
@property (nonatomic, strong) NSDictionary *nodeIndex;
- (instancetype)initWithProcessId:(NSString *)processId
                             name:(NSString *)name
                          version:(NSInteger)version
                            nodes:(NSDictionary *)nodes
                            flows:(NSDictionary *)flows
                        flowOrder:(NSArray *)flowOrder;
@end

@implementation WFProcessDefinition

- (instancetype)initWithProcessId:(NSString *)processId
                             name:(NSString *)name
                          version:(NSInteger)version
                            nodes:(NSDictionary *)nodes
                            flows:(NSDictionary *)flows
                        flowOrder:(NSArray *)flowOrder
{
	self = [super init];
	if (self) {
		_processId = [processId copy];
		_name = [name copy];
		_version = version;
		_nodes = [nodes copy];
		_flows = [flows copy];
		_flowOrder = [flowOrder copy];
		NSMutableDictionary *index = [NSMutableDictionary dictionary];
		for (WFFlowNode *node in [_nodes allValues]) {
			/* The scope is held unretained: this definition owns the index,
			 * and each subprocess node owns its inner definition. */
			[index setObject:@[ node, [NSValue valueWithNonretainedObject:self] ]
			          forKey:node.elementId];
			if ([node isKindOfClass:[WFSubProcess class]]) {
				[index addEntriesFromDictionary:
					[[(WFSubProcess *)node innerDefinition] nodeIndex]];
			}
		}
		_nodeIndex = index;
	}
	return self;
}

- (WFFlowNode *)flowNodeWithId:(NSString *)elementId
{
	return elementId == nil ? nil : [[self.nodeIndex objectForKey:elementId] objectAtIndex:0];
}

- (WFProcessDefinition *)scopeOfFlowNode:(NSString *)elementId
{
	return elementId == nil ? nil
		: [[[self.nodeIndex objectForKey:elementId] objectAtIndex:1] nonretainedObjectValue];
}

- (WFProcessDefinition *)wf_deployedCopyWithVersion:(NSInteger)version
                                        definitionId:(NSString *)definitionId
                                        deploymentId:(NSString *)deploymentId
                                        resourceName:(NSString *)resourceName
                                            tenantId:(NSString *)tenantId
{
	/* Nodes and flows are immutable once built, so the copy shares them. */
	WFProcessDefinition *copy =
		[[WFProcessDefinition alloc] initWithProcessId:self.processId
		                                          name:self.name
		                                       version:version
		                                         nodes:self.nodes
		                                         flows:self.flows
		                                     flowOrder:self.flowOrder];
	copy.definitionId = definitionId;
	copy.deploymentId = deploymentId;
	copy.resourceName = resourceName;
	copy.tenantId = tenantId;
	copy.defaultTaskPriority = self.defaultTaskPriority;
	copy.defaultJobPriority = self.defaultJobPriority;
	copy.historyTimeToLive = self.historyTimeToLive;
	copy.versionTag = self.versionTag;
	copy.dataObjects = self.dataObjects;
	copy.candidateStarterUsers = self.candidateStarterUsers;
	copy.candidateStarterGroups = self.candidateStarterGroups;
	copy.executionListeners = self.executionListeners;
	copy.messageFlows = self.messageFlows;
	copy.correlationProperties = self.correlationProperties;
	return copy;
}

- (NSArray<WFMessageFlow *> *)messageFlowsFrom:(NSString *)elementId
{
	NSMutableArray *flows = [NSMutableArray array];
	for (WFMessageFlow *flow in self.messageFlows) {
		if ([flow.sourceId isEqualToString:elementId]) {
			[flows addObject:flow];
		}
	}
	return flows;
}

- (NSDictionary<NSString *, id> *)correlationKeysOfMessage:(NSString *)messageName payload:(NSDictionary *)payload
{
	NSMutableDictionary *keys = [NSMutableDictionary dictionary];
	for (WFCorrelationProperty *property in self.correlationProperties) {
		id value = [property valueOfMessage:messageName payload:payload];
		if (value != nil) {
			[keys setObject:value forKey:property.name];
		}
	}
	return keys;
}

- (BOOL)isStartableBy:(WFIdentity *)identity
{
	if ([self.candidateStarterUsers count] == 0 && [self.candidateStarterGroups count] == 0) {
		return YES;
	}
	if (identity.userId != nil && [self.candidateStarterUsers containsObject:identity.userId]) {
		return YES;
	}
	for (NSString *entry in self.candidateStarterGroups) {
		if ([identity isInGroup:entry]) {
			return YES;
		}
	}
	return NO;
}

- (NSArray<WFEvent *> *)startEvents
{
	NSMutableArray *starts = [NSMutableArray array];
	for (NSString *nodeId in [[self.nodes allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		WFFlowNode *node = [self.nodes objectForKey:nodeId];
		if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node kind] == WFEventKindStart) {
			[starts addObject:node];
		}
	}
	return starts;
}

- (WFEvent *)startEvent
{
	NSArray *starts = [self startEvents];
	if ([starts count] <= 1) {
		return [starts firstObject];
	}
	for (WFEvent *start in starts) {
		if (start.trigger == WFEventTriggerNone) {
			return start;
		}
	}
	return nil;
}

- (WFEvent *)startEventTriggeredBy:(WFEventTrigger)trigger name:(NSString *)name
{
	for (WFEvent *start in [self startEvents]) {
		for (WFEvent *part in start.trigger == WFEventTriggerMultiple ? start.parts : @[ start ]) {
			NSString *partName = trigger == WFEventTriggerMessage ? part.messageName
				: trigger == WFEventTriggerSignal ? part.signalName : nil;
			if (part.trigger == trigger && (name == nil || [partName isEqualToString:name])) {
				return start;
			}
		}
	}
	return nil;
}

- (WFTask *)instantiatingTask
{
	for (WFFlowNode *node in [self.nodes allValues]) {
		if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node isInstantiate]) {
			return (WFTask *)node;
		}
	}
	return nil;
}

- (WFFlowNode *)nodeWithId:(NSString *)elementId
{
	return [self.nodes objectForKey:elementId];
}

- (WFSequenceFlow *)flowWithId:(NSString *)flowId
{
	return [self.flows objectForKey:flowId];
}

- (NSArray<WFSequenceFlow *> *)outgoingFlowsFrom:(NSString *)nodeId
{
	NSMutableArray *result = [NSMutableArray array];
	WFFlowNode *node = [self nodeWithId:nodeId];
	for (NSString *flowId in node.outgoingFlowIds) {
		WFSequenceFlow *flow = [self flowWithId:flowId];
		if (flow != nil) {
			[result addObject:flow];
		}
	}
	return result;
}

- (NSArray<WFSequenceFlow *> *)incomingFlowsTo:(NSString *)nodeId
{
	NSMutableArray *result = [NSMutableArray array];
	WFFlowNode *node = [self nodeWithId:nodeId];
	for (NSString *flowId in node.incomingFlowIds) {
		WFSequenceFlow *flow = [self flowWithId:flowId];
		if (flow != nil) {
			[result addObject:flow];
		}
	}
	return result;
}

- (NSArray *)boundaryEventsAttachedTo:(NSString *)taskId
{
	NSMutableArray *result = [NSMutableArray array];
	for (WFFlowNode *node in [self.nodes allValues]) {
		if (![node isKindOfClass:[WFEvent class]]) {
			continue;
		}
		WFEvent *event = (WFEvent *)node;
		if (event.kind == WFEventKindBoundary
		    && [event.attachedToId isEqualToString:taskId]) {
			[result addObject:event];
		}
	}
	return result;
}

@end

@interface WFDefinitionBuilder ()
@property (nonatomic, copy) NSString *processId;
@property (nonatomic, copy) NSString *processName;
@property (nonatomic, strong) NSNumber *processTaskPriority;
@property (nonatomic, strong) NSNumber *processJobPriority;
@property (nonatomic, strong) NSNumber *processTimeToLive;
@property (nonatomic, copy) NSString *tagOfProcess;
@property (nonatomic, strong) NSMutableArray<NSString *> *scopeDataObjects;
@property (nonatomic, copy) NSArray<NSString *> *starterUsers;
@property (nonatomic, copy) NSArray<NSString *> *starterGroups;
@property (nonatomic, strong) NSMutableArray<WFListener *> *processListeners;
@property (nonatomic, strong) NSMutableArray<WFMessageFlow *> *outgoingMessageFlows;
@property (nonatomic, strong) NSMutableArray<WFCorrelationProperty *> *conversationProperties;
@property (nonatomic, strong) NSMutableDictionary<NSString *, WFFlowNode *> *nodes;
@property (nonatomic, strong) NSMutableDictionary<NSString *, WFSequenceFlow *> *flows;
@property (nonatomic, strong) NSMutableArray<NSString *> *flowOrder;
@property (nonatomic) NSUInteger flowSerial;
/* The first thing added wrongly, which -build: reports, and every one. */
@property (nonatomic, strong) NSError *firstError;
@property (nonatomic, strong) NSMutableArray<NSError *> *addedErrors;
/* While a build collects every problem: where they go, and the elements
 * the reader could not read, whose consequences are not problems too. */
@property (nonatomic, strong) NSMutableArray<NSError *> *problems;
@property (nonatomic, copy) NSSet<NSString *> *unread;
@property (nonatomic) BOOL flowsLinked;
/* Activities compensation boundary events name, made handlers at -build:. */
@property (nonatomic, strong) NSMutableSet<NSString *> *compensationHandlers;
@end

@implementation WFDefinitionBuilder

+ (instancetype)process:(NSString *)processId
{
	return [self process:processId name:processId];
}

+ (instancetype)process:(NSString *)processId name:(NSString *)name
{
	WFDefinitionBuilder *builder = [[self alloc] init];
	builder.processId = processId;
	builder.processName = name;
	builder.nodes = [NSMutableDictionary dictionary];
	builder.flows = [NSMutableDictionary dictionary];
	builder.flowOrder = [NSMutableArray array];
	builder.compensationHandlers = [NSMutableSet set];
	builder.flowSerial = 0;
	return builder;
}

- (instancetype)addNode:(WFFlowNode *)node
{
	if (node.elementId != nil) {
		[self.nodes setObject:node forKey:node.elementId];
	}
	return self;
}

- (instancetype)addEvent:(NSString *)elementId
                    kind:(WFEventKind)kind
                 trigger:(WFEventTrigger)trigger
             messageName:(NSString *)messageName
                   timer:(WFTimer *)timer
            attachedToId:(NSString *)attachedToId
                errorRef:(NSString *)errorRef
            interrupting:(BOOL)interrupting
{
	WFEvent *event = [[WFEvent alloc] initWithElementId:elementId
	                                               name:elementId
	                                               kind:kind
	                                            trigger:trigger
	                                        messageName:messageName
	                                              timer:timer
	                                       attachedToId:attachedToId
	                                           errorRef:errorRef
	                                       interrupting:interrupting];
	return [self addNode:event];
}

- (instancetype)addStart:(NSString *)elementId
{
	return [self addEvent:elementId kind:WFEventKindStart trigger:WFEventTriggerNone
	          messageName:nil timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addMessageStart:(NSString *)elementId message:(NSString *)messageName
{
	return [self addEvent:elementId kind:WFEventKindStart trigger:WFEventTriggerMessage
	          messageName:messageName timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addTimerStart:(NSString *)elementId duration:(NSTimeInterval)duration
{
	return [self addEvent:elementId kind:WFEventKindStart trigger:WFEventTriggerTimer
	          messageName:nil timer:[WFTimer duration:duration] attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addEnd:(NSString *)elementId
{
	return [self addEvent:elementId kind:WFEventKindEnd trigger:WFEventTriggerNone
	          messageName:nil timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addMessageEnd:(NSString *)elementId message:(NSString *)messageName
{
	return [self addEvent:elementId kind:WFEventKindEnd trigger:WFEventTriggerMessage
	          messageName:messageName timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addMessageCatch:(NSString *)elementId message:(NSString *)messageName
{
	return [self addEvent:elementId kind:WFEventKindIntermediateCatch
	              trigger:WFEventTriggerMessage messageName:messageName
	        timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addTimerCatch:(NSString *)elementId duration:(NSTimeInterval)duration
{
	return [self addEvent:elementId kind:WFEventKindIntermediateCatch
	              trigger:WFEventTriggerTimer messageName:nil
	        timer:[WFTimer duration:duration] attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addMessageThrow:(NSString *)elementId message:(NSString *)messageName
{
	return [self addEvent:elementId kind:WFEventKindIntermediateThrow
	              trigger:WFEventTriggerMessage messageName:messageName
	        timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addSignalStart:(NSString *)elementId signal:(NSString *)signalName
{
	return [self addEvent:elementId kind:WFEventKindStart trigger:WFEventTriggerSignal
	          messageName:signalName timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addSignalCatch:(NSString *)elementId signal:(NSString *)signalName
{
	return [self addEvent:elementId kind:WFEventKindIntermediateCatch trigger:WFEventTriggerSignal
	          messageName:signalName timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addSignalThrow:(NSString *)elementId signal:(NSString *)signalName
{
	return [self addEvent:elementId kind:WFEventKindIntermediateThrow trigger:WFEventTriggerSignal
	          messageName:signalName timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addSignalEnd:(NSString *)elementId signal:(NSString *)signalName
{
	return [self addEvent:elementId kind:WFEventKindEnd trigger:WFEventTriggerSignal
	          messageName:signalName timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addBoundarySignal:(NSString *)elementId
                           onTask:(NSString *)taskId
                           signal:(NSString *)signalName
                     interrupting:(BOOL)interrupting
{
	return [self addEvent:elementId kind:WFEventKindBoundary trigger:WFEventTriggerSignal
	          messageName:signalName timer:nil attachedToId:taskId errorRef:nil
	         interrupting:interrupting];
}

- (instancetype)addTerminateEnd:(NSString *)elementId
{
	return [self addEvent:elementId kind:WFEventKindEnd trigger:WFEventTriggerTerminate
	          messageName:nil timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addIntermediateThrow:(NSString *)elementId
{
	return [self addEvent:elementId kind:WFEventKindIntermediateThrow
	              trigger:WFEventTriggerNone messageName:nil
	        timer:nil attachedToId:nil errorRef:nil
	         interrupting:NO];
}

- (instancetype)addBoundaryMessage:(NSString *)elementId
                            onTask:(NSString *)taskId
                           message:(NSString *)messageName
                      interrupting:(BOOL)interrupting
{
	return [self addEvent:elementId kind:WFEventKindBoundary
	              trigger:WFEventTriggerMessage messageName:messageName
	        timer:nil attachedToId:taskId errorRef:nil interrupting:interrupting];
}

- (instancetype)addBoundaryTimer:(NSString *)elementId
                          onTask:(NSString *)taskId
                        duration:(NSTimeInterval)duration
                    interrupting:(BOOL)interrupting
{
	return [self addEvent:elementId kind:WFEventKindBoundary
	              trigger:WFEventTriggerTimer messageName:nil
	        timer:[WFTimer duration:duration] attachedToId:taskId errorRef:nil interrupting:interrupting];
}

- (instancetype)addUserTask:(NSString *)elementId
                       name:(NSString *)name
                   assignee:(NSString *)assignee
{
	WFTask *task = [[WFTask alloc] initWithElementId:elementId
	                                            name:name
	                                            kind:WFTaskKindUser
	                                       actionKey:nil
	                                        assignee:assignee];
	return [self addNode:task];
}

- (instancetype)addServiceTask:(NSString *)elementId
                        action:(NSString *)actionKey
{
	WFTask *task = [[WFTask alloc] initWithElementId:elementId
	                                            name:elementId
	                                            kind:WFTaskKindService
	                                       actionKey:actionKey
	                                        assignee:nil];
	return [self addNode:task];
}

- (instancetype)addScriptTask:(NSString *)elementId
                       action:(NSString *)actionKey
{
	WFTask *task = [[WFTask alloc] initWithElementId:elementId
	                                            name:elementId
	                                            kind:WFTaskKindScript
	                                       actionKey:actionKey
	                                        assignee:nil];
	return [self addNode:task];
}

- (instancetype)addServiceTask:(NSString *)elementId delegate:(WFDelegateReference *)delegate
{
	[self addTask:elementId kind:WFTaskKindService actionKey:nil];
	return [self setDelegate:delegate forElement:elementId];
}

- (instancetype)setDelegate:(WFDelegateReference *)delegate forElement:(NSString *)elementId
{
	WFTask *task = (WFTask *)[self.nodes objectForKey:elementId];
	if ([task isKindOfClass:[WFTask class]]) {
		[task setDelegate:delegate];
	}
	return self;
}

- (instancetype)addListener:(WFListener *)listener forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	WFSequenceFlow *flow = [self.flows objectForKey:elementId];
	BOOL taskEvent = listener.event >= WFListenerEventCreate;
	NSString *problem = nil;
	if ([elementId isEqualToString:self.processId] && node == nil) {
		if (listener.event != WFListenerEventStart && listener.event != WFListenerEventEnd) {
			problem = @"a process has start and end listeners";
		} else {
			self.processListeners = self.processListeners ?: [NSMutableArray array];
			[self.processListeners addObject:listener];
		}
	} else if (flow != nil) {
		if (listener.event != WFListenerEventTake) {
			problem = @"a sequence flow has take listeners";
		} else {
			[flow addListener:listener];
		}
	} else if (node == nil) {
		problem = @"there is no such element";
	} else if (taskEvent) {
		if (![node isKindOfClass:[WFTask class]] || [(WFTask *)node kind] != WFTaskKindUser) {
			problem = @"only a user task has task listeners";
		} else {
			[(WFTask *)node addTaskListener:listener];
		}
	} else if (listener.event == WFListenerEventTake) {
		problem = @"take listeners are on sequence flows";
	} else {
		[node addExecutionListener:listener];
	}
	if (problem != nil) {
		[self noteError:[NSError errorWithDomain:WFErrorDomain code:WFErrorInvalidDefinition
			userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%@: a %@ listener: %@",
				elementId, [WFListener nameOfEvent:listener.event], problem] }]];
	}
	return self;
}

- (instancetype)addTask:(NSString *)elementId kind:(WFTaskKind)kind actionKey:(NSString *)actionKey
{
	return [self addNode:[[WFTask alloc] initWithElementId:elementId
	                                                  name:elementId
	                                                  kind:kind
	                                             actionKey:actionKey
	                                              assignee:nil]];
}

- (instancetype)addSendTask:(NSString *)elementId action:(NSString *)topic
{
	return [self addTask:elementId kind:WFTaskKindSend actionKey:topic];
}

- (instancetype)setMessage:(NSString *)messageName forSendTask:(NSString *)elementId
{
	WFTask *task = (WFTask *)[self.nodes objectForKey:elementId];
	if (![task isKindOfClass:[WFTask class]] || task.kind != WFTaskKindSend) {
		[self noteError:[NSError errorWithDomain:WFErrorDomain code:WFErrorInvalidDefinition
			userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%@ is not a send task", elementId] }]];
		return self;
	}
	[task setSentMessage:messageName];
	return self;
}

- (instancetype)addBusinessRuleTask:(NSString *)elementId action:(NSString *)topic
{
	return [self addTask:elementId kind:WFTaskKindBusinessRule actionKey:topic];
}

- (instancetype)addBusinessRuleTask:(NSString *)elementId
                           decision:(NSString *)decisionRef
                     resultVariable:(NSString *)resultVariable
                            mapping:(WFDecisionResultMapping)mapping
{
	[self addTask:elementId kind:WFTaskKindBusinessRule actionKey:nil];
	WFTask *task = (WFTask *)[self.nodes objectForKey:elementId];
	[task setDecisionRef:decisionRef];
	[task setResultVariable:resultVariable];
	[task setMapDecisionResult:mapping];
	return self;
}

- (instancetype)setDecisionBinding:(WFCalledElementBinding)binding
                           version:(NSInteger)version
                        forElement:(NSString *)elementId
{
	WFTask *task = (WFTask *)[self.nodes objectForKey:elementId];
	if ([task isKindOfClass:[WFTask class]]) {
		[task setDecisionBinding:binding];
		[task setDecisionVersion:binding == WFCalledElementBindingVersion ? version : 0];
		[task setDecisionVersionTag:nil];
	}
	return self;
}

- (instancetype)setDecisionVersionTag:(NSString *)versionTag forElement:(NSString *)elementId
{
	WFTask *task = (WFTask *)[self.nodes objectForKey:elementId];
	if ([task isKindOfClass:[WFTask class]]) {
		[task setDecisionBinding:WFCalledElementBindingVersionTag];
		[task setDecisionVersion:0];
		[task setDecisionVersionTag:versionTag];
	}
	return self;
}

- (instancetype)addBusinessRuleTask:(NSString *)elementId
                 decisionExpression:(WFFeelExpression *)decisionRef
                     resultVariable:(NSString *)resultVariable
                            mapping:(WFDecisionResultMapping)mapping
{
	[self addBusinessRuleTask:elementId decision:nil resultVariable:resultVariable mapping:mapping];
	[(WFTask *)[self.nodes objectForKey:elementId] setDecisionRefExpression:decisionRef];
	return self;
}

- (instancetype)addReceiveTask:(NSString *)elementId message:(NSString *)messageName
{
	return [self addTask:elementId kind:WFTaskKindReceive actionKey:messageName];
}

- (instancetype)combineEvents:(NSArray<NSString *> *)partIds
                      asEvent:(NSString *)elementId
                     parallel:(BOOL)parallel
{
	NSMutableArray *parts = [NSMutableArray array];
	for (NSString *partId in partIds) {
		WFFlowNode *part = [self.nodes objectForKey:partId];
		if ([part isKindOfClass:[WFEvent class]]) {
			[parts addObject:part];
			[self.nodes removeObjectForKey:partId];
		}
	}
	WFEvent *first = [parts firstObject];
	WFEvent *event = [[WFEvent alloc] initWithElementId:elementId
	                                               name:elementId
	                                               kind:first.kind
	                                            trigger:WFEventTriggerMultiple
	                                        messageName:nil
	                                              timer:nil
	                                       attachedToId:first.attachedToId
	                                           errorRef:nil
	                                       interrupting:first == nil || first.isInterrupting];
	for (WFEvent *part in parts) {
		/* Its subscriptions and jobs are the event's. */
		[part setElementId:elementId];
	}
	[event wf_setParts:parts parallel:parallel];
	return [self addNode:event];
}

- (instancetype)setInstantiate:(BOOL)instantiate forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	if ([node isKindOfClass:[WFTask class]]) {
		[(WFTask *)node setInstantiate:instantiate];
	}
	return self;
}

- (instancetype)addManualTask:(NSString *)elementId
{
	return [self addTask:elementId kind:WFTaskKindManual actionKey:nil];
}

- (instancetype)addTask:(NSString *)elementId
{
	return [self addTask:elementId kind:WFTaskKindNone actionKey:nil];
}

- (instancetype)addLinkThrow:(NSString *)elementId link:(NSString *)linkName
{
	return [self addEvent:elementId kind:WFEventKindIntermediateThrow trigger:WFEventTriggerLink
	          messageName:linkName timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addLinkCatch:(NSString *)elementId link:(NSString *)linkName
{
	return [self addEvent:elementId kind:WFEventKindIntermediateCatch trigger:WFEventTriggerLink
	          messageName:linkName timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addConditional:(NSString *)elementId
                          kind:(WFEventKind)kind
                        onTask:(NSString *)taskId
                     condition:(NSString *)condition
                  interrupting:(BOOL)interrupting
{
	[self addEvent:elementId kind:kind trigger:WFEventTriggerConditional messageName:nil timer:nil
	  attachedToId:taskId errorRef:nil interrupting:interrupting];
	WFFeelExpression *expression = [self feel:condition];
	if (expression == nil) {
		return self;
	}
	return [self setCondition:[[WFEventCondition alloc] initWithExpression:expression
	                                                         variableName:nil
	                                                       variableEvents:nil]
	               forElement:elementId];
}

- (instancetype)addConditionalStart:(NSString *)elementId condition:(NSString *)condition
{
	return [self addConditional:elementId kind:WFEventKindStart onTask:nil condition:condition
	               interrupting:YES];
}

- (instancetype)addConditionalCatch:(NSString *)elementId condition:(NSString *)condition
{
	return [self addConditional:elementId kind:WFEventKindIntermediateCatch onTask:nil
	                  condition:condition interrupting:YES];
}

- (instancetype)addBoundaryConditional:(NSString *)elementId
                                onTask:(NSString *)taskId
                             condition:(NSString *)condition
                          interrupting:(BOOL)interrupting
{
	return [self addConditional:elementId kind:WFEventKindBoundary onTask:taskId condition:condition
	               interrupting:interrupting];
}

- (instancetype)setCondition:(WFEventCondition *)condition forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	if ([node isKindOfClass:[WFEvent class]]) {
		[(WFEvent *)node wf_setCondition:condition];
	}
	return self;
}

- (instancetype)addExclusive:(NSString *)elementId
                 defaultFlow:(NSString *)defaultFlowId
{
	WFGateway *gw = [[WFGateway alloc] initWithElementId:elementId
	                                                name:elementId
	                                                kind:WFGatewayKindExclusive
	                                       defaultFlowId:defaultFlowId];
	return [self addNode:gw];
}

- (instancetype)addParallel:(NSString *)elementId
{
	WFGateway *gw = [[WFGateway alloc] initWithElementId:elementId
	                                                name:elementId
	                                                kind:WFGatewayKindParallel
	                                       defaultFlowId:nil];
	return [self addNode:gw];
}

- (instancetype)addInclusive:(NSString *)elementId
                 defaultFlow:(NSString *)defaultFlowId
{
	WFGateway *gw = [[WFGateway alloc] initWithElementId:elementId
	                                                name:elementId
	                                                kind:WFGatewayKindInclusive
	                                       defaultFlowId:defaultFlowId];
	return [self addNode:gw];
}

- (instancetype)addComplex:(NSString *)elementId
       activationCondition:(WFFeelExpression *)activationCondition
               defaultFlow:(NSString *)defaultFlowId
{
	WFGateway *gateway = [[WFGateway alloc] initWithElementId:elementId
	                                                     name:elementId
	                                                     kind:WFGatewayKindComplex
	                                            defaultFlowId:defaultFlowId];
	[gateway wf_setActivationCondition:activationCondition];
	return [self addNode:gateway];
}

- (instancetype)addEventBased:(NSString *)elementId
{
	WFGateway *gw = [[WFGateway alloc] initWithElementId:elementId
	                                                name:elementId
	                                                kind:WFGatewayKindEventBased
	                                       defaultFlowId:nil];
	return [self addNode:gw];
}

- (instancetype)addSubProcess:(NSString *)elementId
                         name:(NSString *)name
                        inner:(WFProcessDefinition *)inner
{
	WFSubProcess *node = [[WFSubProcess alloc] initWithElementId:elementId
	                                                        name:name
	                                            innerDefinition:inner];
	return [self addNode:node];
}

- (instancetype)addTransaction:(NSString *)elementId
                          name:(NSString *)name
                         inner:(WFProcessDefinition *)inner
{
	WFSubProcess *node = [[WFSubProcess alloc] initWithElementId:elementId
	                                                        name:name
	                                            innerDefinition:inner];
	[node setTransaction:YES];
	return [self addNode:node];
}

- (instancetype)addAdHocSubProcess:(NSString *)elementId
                              name:(NSString *)name
                             inner:(WFProcessDefinition *)inner
                        sequential:(BOOL)sequential
          cancelRemainingInstances:(BOOL)cancelRemainingInstances
               completionCondition:(WFFeelExpression *)completionCondition
{
	WFSubProcess *node = [[WFSubProcess alloc] initWithElementId:elementId
	                                                        name:name
	                                            innerDefinition:inner];
	[node setAdHoc:YES];
	[node setSequential:sequential];
	[node setCancelRemainingInstances:cancelRemainingInstances];
	[node setCompletionCondition:completionCondition];
	return [self addNode:node];
}

- (instancetype)addCancelEnd:(NSString *)elementId
{
	return [self addEvent:elementId kind:WFEventKindEnd trigger:WFEventTriggerCancel
	          messageName:nil timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addBoundaryCancel:(NSString *)elementId onTask:(NSString *)transactionId
{
	return [self addEvent:elementId kind:WFEventKindBoundary trigger:WFEventTriggerCancel
	          messageName:nil timer:nil attachedToId:transactionId errorRef:nil interrupting:YES];
}

- (instancetype)addCallActivity:(NSString *)elementId
                  calledElement:(NSString *)processKey
{
	WFCallActivity *node = [[WFCallActivity alloc] initWithElementId:elementId
	                                                            name:elementId
	                                                   calledElement:processKey];
	return [self addNode:node];
}

- (WFCallActivity *)callActivity:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	return [node isKindOfClass:[WFCallActivity class]] ? (WFCallActivity *)node : nil;
}

- (instancetype)setBinding:(WFCalledElementBinding)binding
                   version:(NSInteger)version
                forElement:(NSString *)elementId
{
	WFCallActivity *node = [self callActivity:elementId];
	[node setBinding:binding];
	[node setCalledElementVersion:binding == WFCalledElementBindingVersion ? version : 0];
	[node setCalledElementVersionTag:nil];
	return self;
}

- (instancetype)addCallActivity:(NSString *)elementId
        calledElementExpression:(WFFeelExpression *)processKey
{
	[self addCallActivity:elementId calledElement:nil];
	[[self callActivity:elementId] setCalledElementExpression:processKey];
	return self;
}

- (instancetype)setCallsCase:(BOOL)callsCase forElement:(NSString *)elementId
{
	[[self callActivity:elementId] setCallsCase:callsCase];
	return self;
}

- (instancetype)setVersionTag:(NSString *)versionTag forElement:(NSString *)elementId
{
	WFCallActivity *node = [self callActivity:elementId];
	[node setBinding:WFCalledElementBindingVersionTag];
	[node setCalledElementVersion:0];
	[node setCalledElementVersionTag:versionTag];
	return self;
}

- (instancetype)setTenantId:(NSString *)tenantId
                 expression:(WFFeelExpression *)expression
                 forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	if ([node isKindOfClass:[WFCallActivity class]]) {
		[(WFCallActivity *)node setCalledElementTenantId:expression != nil ? nil : tenantId];
		[(WFCallActivity *)node setCalledElementTenantIdExpression:expression];
	} else if ([node isKindOfClass:[WFTask class]]) {
		[(WFTask *)node setDecisionRefTenantId:expression != nil ? nil : tenantId];
		[(WFTask *)node setDecisionRefTenantIdExpression:expression];
	}
	return self;
}

- (instancetype)setVariableMapping:(WFDelegateReference *)delegate forElement:(NSString *)elementId
{
	[[self callActivity:elementId] setVariableMapping:delegate];
	return self;
}

- (instancetype)addInput:(WFVariableMapping *)mapping forElement:(NSString *)elementId
{
	[[self callActivity:elementId] addInput:mapping];
	return self;
}

- (instancetype)addOutput:(WFVariableMapping *)mapping forElement:(NSString *)elementId
{
	[[self callActivity:elementId] addOutput:mapping];
	return self;
}

- (instancetype)addEventSubProcess:(NSString *)elementId
                              name:(NSString *)name
                             inner:(WFProcessDefinition *)inner
{
	WFSubProcess *node = [[WFSubProcess alloc] initWithElementId:elementId
	                                                        name:name
	                                            innerDefinition:inner];
	[node setTriggeredByEvent:YES];
	return [self addNode:node];
}

- (instancetype)addErrorStart:(NSString *)elementId errorRef:(NSString *)errorRef
{
	return [self addEvent:elementId kind:WFEventKindStart trigger:WFEventTriggerError
	          messageName:errorRef timer:nil attachedToId:nil errorRef:errorRef interrupting:YES];
}

- (instancetype)addErrorEnd:(NSString *)elementId errorRef:(NSString *)errorRef
{
	return [self addEvent:elementId kind:WFEventKindEnd trigger:WFEventTriggerError
	          messageName:nil timer:nil attachedToId:nil errorRef:errorRef interrupting:YES];
}

- (instancetype)setAssignment:(NSDictionary<NSString *, NSString *> *)attributes
                   forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	if (![node isKindOfClass:[WFTask class]] || [(WFTask *)node kind] != WFTaskKindUser) {
		[self noteError:[NSError errorWithDomain:WFErrorDomain
			code:WFErrorInvalidDefinition userInfo:@{ NSLocalizedDescriptionKey:
				[NSString stringWithFormat:@"%@: only a user task has an assignment", elementId] }]];
		return self;
	}
	WFTask *task = (WFTask *)node;
	NSDictionary *kinds = @{ @"assignee": @(WFAttributeKindString), @"candidateUsers": @(WFAttributeKindList),
		@"candidateGroups": @(WFAttributeKindList), @"dueDate": @(WFAttributeKindDate),
		@"followUpDate": @(WFAttributeKindDate), @"priority": @(WFAttributeKindNumber) };
	for (NSString *key in attributes) {
		NSNumber *kind = [kinds objectForKey:key];
		NSError *error = nil;
		WFFeelExpression *expression = kind != nil
			? WFAttributeExpression([attributes objectForKey:key], (WFAttributeKind)[kind integerValue], &error)
			: nil;
		if (expression == nil) {
			[self noteError:[NSError errorWithDomain:WFErrorDomain
				code:WFErrorInvalidDefinition userInfo:@{ NSLocalizedDescriptionKey:
					[NSString stringWithFormat:@"%@: %@: %@", elementId, key,
						kind == nil ? @"not an assignment attribute" : [error localizedDescription]] }]];
			continue;
		}
		[task setValue:expression forKey:[key isEqualToString:@"assignee"] ? @"assigneeExpression" : key];
	}
	return self;
}

- (WFFeelExpression *)parameterValue:(NSString *)value name:(NSString *)name element:(NSString *)elementId
{
	NSError *error = nil;
	WFFeelExpression *expression = WFAttributeExpression(value, WFAttributeKindString, &error);
	if (expression == nil && value != nil) {
		[self noteError:[NSError errorWithDomain:WFErrorDomain
			code:WFErrorInvalidDefinition userInfo:@{ NSLocalizedDescriptionKey:
				[NSString stringWithFormat:@"%@: parameter %@: %@", elementId, name,
					[error localizedDescription]] }]];
	}
	return expression;
}

- (instancetype)addInputParameter:(NSString *)name value:(NSString *)value forElement:(NSString *)elementId
{
	return [self addInputParameter:name expression:[self parameterValue:value name:name element:elementId]
	                    forElement:elementId];
}

- (instancetype)addOutputParameter:(NSString *)name value:(NSString *)value forElement:(NSString *)elementId
{
	return [self addOutputParameter:name expression:[self parameterValue:value name:name element:elementId]
	                     forElement:elementId];
}

- (instancetype)addDataStore:(NSString *)name forElement:(NSString *)elementId
{
	[[self.nodes objectForKey:elementId] addDataStore:name];
	return self;
}

- (instancetype)addInputParameter:(NSString *)name
                       expression:(WFFeelExpression *)expression
                       forElement:(NSString *)elementId
{
	[[self.nodes objectForKey:elementId] addInputParameter:[WFParameter parameter:name expression:expression]];
	return self;
}

- (instancetype)addOutputParameter:(NSString *)name
                        expression:(WFFeelExpression *)expression
                        forElement:(NSString *)elementId
{
	[[self.nodes objectForKey:elementId] addOutputParameter:[WFParameter parameter:name expression:expression]];
	return self;
}

- (instancetype)setTimer:(WFTimer *)timer forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	if ([node isKindOfClass:[WFEvent class]]) {
		[(WFEvent *)node setTimer:timer];
	}
	return self;
}

- (instancetype)setTimer:(WFTimerKind)kind expression:(NSString *)expression forElement:(NSString *)elementId
{
	WFFeelExpression *feel = [self feel:expression];
	return feel != nil ? [self setTimer:[[WFTimer alloc] initWithKind:kind expression:feel] forElement:elementId]
		: self;
}

- (instancetype)addEscalationThrow:(NSString *)elementId code:(NSString *)code
{
	return [self addEvent:elementId kind:WFEventKindIntermediateThrow trigger:WFEventTriggerEscalation
	          messageName:nil timer:nil attachedToId:nil errorRef:code interrupting:YES];
}

- (instancetype)addEscalationEnd:(NSString *)elementId code:(NSString *)code
{
	return [self addEvent:elementId kind:WFEventKindEnd trigger:WFEventTriggerEscalation
	          messageName:nil timer:nil attachedToId:nil errorRef:code interrupting:YES];
}

- (instancetype)addEscalationStart:(NSString *)elementId code:(NSString *)code
{
	return [self addEvent:elementId kind:WFEventKindStart trigger:WFEventTriggerEscalation
	          messageName:nil timer:nil attachedToId:nil errorRef:code interrupting:YES];
}

- (instancetype)addBoundaryEscalation:(NSString *)elementId
                               onTask:(NSString *)taskId
                                 code:(NSString *)code
                         interrupting:(BOOL)interrupting
{
	return [self addEvent:elementId kind:WFEventKindBoundary trigger:WFEventTriggerEscalation
	          messageName:nil timer:nil attachedToId:taskId errorRef:code interrupting:interrupting];
}

- (instancetype)addBoundaryCompensation:(NSString *)elementId
                                 onTask:(NSString *)taskId
                                handler:(NSString *)handlerId
{
	[self addEvent:elementId kind:WFEventKindBoundary trigger:WFEventTriggerCompensation
	   messageName:handlerId timer:nil attachedToId:taskId errorRef:nil interrupting:NO];
	if (handlerId != nil) {
		[self.compensationHandlers addObject:handlerId];
	}
	return self;
}

- (instancetype)addCompensationThrow:(NSString *)elementId activity:(NSString *)activityId
{
	return [self addEvent:elementId kind:WFEventKindIntermediateThrow trigger:WFEventTriggerCompensation
	          messageName:activityId timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addCompensationStart:(NSString *)elementId
{
	return [self addEvent:elementId kind:WFEventKindStart trigger:WFEventTriggerCompensation
	          messageName:nil timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)addCompensationEnd:(NSString *)elementId activity:(NSString *)activityId
{
	return [self addEvent:elementId kind:WFEventKindEnd trigger:WFEventTriggerCompensation
	          messageName:activityId timer:nil attachedToId:nil errorRef:nil interrupting:YES];
}

- (instancetype)setWaitForCompletion:(BOOL)waits forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	if ([node isKindOfClass:[WFEvent class]]) {
		[(WFEvent *)node wf_setWaitsForCompletion:waits];
	}
	return self;
}

- (instancetype)setCodeVariable:(NSString *)name forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	if ([node isKindOfClass:[WFEvent class]]) {
		[(WFEvent *)node setCodeVariable:name];
	}
	return self;
}

- (instancetype)setInitiatorVariable:(NSString *)name forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	if ([node isKindOfClass:[WFEvent class]]) {
		[(WFEvent *)node setInitiatorVariable:name];
	}
	return self;
}

- (instancetype)setForCompensation:(BOOL)forCompensation forElement:(NSString *)elementId
{
	[[self.nodes objectForKey:elementId] setForCompensation:forCompensation];
	return self;
}

- (instancetype)setCompensationHandler:(NSString *)handlerId forBoundary:(NSString *)boundaryId
{
	WFFlowNode *node = [self.nodes objectForKey:boundaryId];
	if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node trigger] == WFEventTriggerCompensation) {
		[(WFEvent *)node wf_setMessageName:handlerId];
		[self.compensationHandlers addObject:handlerId];
	}
	return self;
}

- (instancetype)setInterrupting:(BOOL)interrupting forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	if ([node isKindOfClass:[WFEvent class]]) {
		[(WFEvent *)node setInterrupting:interrupting];
		/* A multiple event's parts with it. */
		for (WFEvent *part in [(WFEvent *)node parts]) {
			[part setInterrupting:interrupting];
		}
	}
	return self;
}

- (instancetype)addBoundaryError:(NSString *)elementId
                          onTask:(NSString *)taskId
                        errorRef:(NSString *)errorRef
                    interrupting:(BOOL)interrupting
{
	return [self addEvent:elementId kind:WFEventKindBoundary
	              trigger:WFEventTriggerError messageName:errorRef
	        timer:nil attachedToId:taskId errorRef:errorRef
	         interrupting:interrupting];
}

- (instancetype)setAsyncBefore:(BOOL)asyncBefore
                    asyncAfter:(BOOL)asyncAfter
                     exclusive:(BOOL)exclusive
                    forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	[node setAsyncBefore:asyncBefore];
	[node setAsyncAfter:asyncAfter];
	[node setExclusive:exclusive];
	return self;
}

- (instancetype)setRetryTimeCycle:(NSString *)cycle forElement:(NSString *)elementId
{
	[[self.nodes objectForKey:elementId] setRetryTimeCycle:cycle];
	return self;
}

- (instancetype)setForm:(WFFormDefinition *)form forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	BOOL userTask = [node isKindOfClass:[WFTask class]] && [(WFTask *)node kind] == WFTaskKindUser;
	BOOL start = [node isKindOfClass:[WFEvent class]] && [(WFEvent *)node kind] == WFEventKindStart;
	NSString *problem = !userTask && !start ? @"only a user task or a start event has a form"
		: !start && form.businessKeyFieldId != nil ? @"only a start form sets the business key"
		: [form problem];
	if (problem != nil) {
		[self noteError:[NSError errorWithDomain:WFErrorDomain
			code:WFErrorInvalidDefinition userInfo:@{ NSLocalizedDescriptionKey:
				[NSString stringWithFormat:@"%@: %@", elementId, problem] }]];
		return self;
	}
	[node setForm:form];
	return self;
}

- (instancetype)setTaskPriority:(NSInteger)priority forElement:(NSString *)elementId
{
	[[self.nodes objectForKey:elementId] setTaskPriority:[NSNumber numberWithInteger:priority]];
	return self;
}

- (instancetype)setJobPriority:(NSInteger)priority forElement:(NSString *)elementId
{
	[[self.nodes objectForKey:elementId] setJobPriority:[NSNumber numberWithInteger:priority]];
	return self;
}

- (instancetype)setMultiInstance:(WFMultiInstance *)multiInstance forElement:(NSString *)elementId
{
	[[self.nodes objectForKey:elementId] setMultiInstance:multiInstance];
	return self;
}

/* The throw event, taken out of the nodes. */
- (WFEvent *)takeEvent:(NSString *)eventId
{
	WFFlowNode *event = eventId != nil ? [self.nodes objectForKey:eventId] : nil;
	if (![event isKindOfClass:[WFEvent class]]) {
		return nil;
	}
	[self.nodes removeObjectForKey:eventId];
	return (WFEvent *)event;
}

- (instancetype)setMultiInstanceBehavior:(WFMultiInstanceBehavior)behavior
                                   event:(NSString *)eventId
                              forElement:(NSString *)elementId
{
	[[[self.nodes objectForKey:elementId] multiInstance] setBehavior:behavior event:[self takeEvent:eventId]];
	return self;
}

- (instancetype)addComplexBehavior:(WFFeelExpression *)condition
                             event:(NSString *)eventId
                        forElement:(NSString *)elementId
{
	WFMultiInstance *loop = [[self.nodes objectForKey:elementId] multiInstance];
	WFEvent *event = [self takeEvent:eventId];
	if (loop != nil && condition != nil && event != nil) {
		[loop addComplexBehavior:[[WFComplexBehavior alloc] initWithCondition:condition event:event]];
	}
	return self;
}

/* FEEL text as an expression, or nil with the builder's first error set. */
- (WFFeelExpression *)feel:(NSString *)text
{
	if (text == nil) {
		return nil;
	}
	NSError *error = nil;
	WFFeelExpression *expression = [WFFeelExpression expressionWithString:text error:&error];
	if (expression == nil) {
		[self noteError:error];
	}
	return expression;
}

- (instancetype)setMultiInstanceSequential:(BOOL)sequential
                           loopCardinality:(NSString *)loopCardinality
                                collection:(NSString *)collection
                           elementVariable:(NSString *)elementVariable
                       completionCondition:(NSString *)completionCondition
                                forElement:(NSString *)elementId
{
	WFMultiInstance *multiInstance =
		[[WFMultiInstance alloc] initSequential:sequential
		                        loopCardinality:[self feel:loopCardinality]
		                             collection:[self feel:collection]
		                        elementVariable:elementVariable
		                    completionCondition:[self feel:completionCondition]];
	return [self setMultiInstance:multiInstance forElement:elementId];
}

- (instancetype)setDefaultTaskPriority:(NSInteger)priority
{
	self.processTaskPriority = [NSNumber numberWithInteger:priority];
	return self;
}

- (instancetype)setDefaultJobPriority:(NSInteger)priority
{
	self.processJobPriority = [NSNumber numberWithInteger:priority];
	return self;
}

- (instancetype)setHistoryTimeToLive:(NSInteger)days
{
	self.processTimeToLive = [NSNumber numberWithInteger:days];
	return self;
}

- (instancetype)addDataObject:(NSString *)name
{
	if (self.scopeDataObjects == nil) {
		self.scopeDataObjects = [NSMutableArray array];
	}
	if (name != nil && ![self.scopeDataObjects containsObject:name]) {
		[self.scopeDataObjects addObject:name];
	}
	return self;
}

- (instancetype)addMessageFlow:(WFMessageFlow *)flow
{
	if (self.outgoingMessageFlows == nil) {
		self.outgoingMessageFlows = [NSMutableArray array];
	}
	[self.outgoingMessageFlows addObject:flow];
	return self;
}

- (instancetype)addCorrelationProperty:(WFCorrelationProperty *)property
{
	if (self.conversationProperties == nil) {
		self.conversationProperties = [NSMutableArray array];
	}
	[self.conversationProperties addObject:property];
	return self;
}

- (instancetype)setProcessVersionTag:(NSString *)versionTag
{
	self.tagOfProcess = versionTag;
	return self;
}

- (instancetype)setCandidateStarterUsers:(NSArray<NSString *> *)users groups:(NSArray<NSString *> *)groups
{
	self.starterUsers = users;
	self.starterGroups = groups;
	return self;
}

- (instancetype)setName:(NSString *)name forElement:(NSString *)elementId
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	if (node != nil) {
		[node setName:name];
		return self;
	}
	/* In place: the flow keeps the listeners it was given. */
	[[self.flows objectForKey:elementId] setName:name];
	return self;
}

- (instancetype)setBoundsFor:(NSString *)elementId
                           x:(double)x
                           y:(double)y
                       width:(double)width
                      height:(double)height
{
	WFFlowNode *node = [self.nodes objectForKey:elementId];
	node.boundsX = x;
	node.boundsY = y;
	node.boundsWidth = width;
	node.boundsHeight = height;
	return self;
}

- (instancetype)setWaypoints:(NSArray<NSValue *> *)waypoints forFlow:(NSString *)flowId
{
	[[self.flows objectForKey:flowId] setWaypoints:waypoints];
	return self;
}

- (NSString *)nextFlowId
{
	self.flowSerial += 1;
	return [NSString stringWithFormat:@"flow_%lu",
		(unsigned long)self.flowSerial];
}

- (instancetype)connect:(NSString *)sourceId to:(NSString *)targetId
{
	return [self connect:sourceId to:targetId flowId:nil condition:nil];
}

- (instancetype)connect:(NSString *)sourceId
                     to:(NSString *)targetId
                 flowId:(NSString *)flowId
{
	return [self connect:sourceId to:targetId flowId:flowId condition:nil];
}

- (instancetype)connect:(NSString *)sourceId
                     to:(NSString *)targetId
              condition:(id<WFCondition>)condition
{
	return [self connect:sourceId to:targetId flowId:nil condition:condition];
}

- (instancetype)connect:(NSString *)sourceId
                     to:(NSString *)targetId
                   when:(NSString *)condition
{
	NSError *error = nil;
	WFFeelExpression *expression = [WFFeelExpression expressionWithString:condition error:&error];
	if (expression == nil) {
		[self noteError:error];
		return self;
	}
	return [self connect:sourceId to:targetId flowId:nil condition:expression];
}

- (instancetype)connect:(NSString *)sourceId
                     to:(NSString *)targetId
                 flowId:(NSString *)flowId
              condition:(id<WFCondition>)condition
{
	if (flowId == nil || [flowId length] == 0) {
		flowId = [self nextFlowId];
	}

	BOOL isDefault = NO;
	WFFlowNode *source = [self.nodes objectForKey:sourceId];
	if ([source isKindOfClass:[WFGateway class]]) {
		WFGateway *gw = (WFGateway *)source;
		if (gw.defaultFlowId != nil
		    && [gw.defaultFlowId isEqualToString:flowId]) {
			isDefault = YES;
		}
	}

	WFSequenceFlow *flow =
		[[WFSequenceFlow alloc] initWithElementId:flowId
		                                     name:flowId
		                                 sourceId:sourceId
		                                 targetId:targetId
		                                condition:condition
		                              defaultFlow:isDefault];
	[self.flows setObject:flow forKey:flowId];
	[self.flowOrder addObject:flowId];
	return self;
}

- (void)noteError:(NSError *)error
{
	if (error == nil) {
		return;
	}
	if (self.addedErrors == nil) {
		self.addedErrors = [NSMutableArray array];
	}
	[self.addedErrors addObject:error];
	self.firstError = self.firstError ?: error;
}

/* The checks of what was built, collecting into the problems while a
 * build collects them. */
- (WFDefinitionValidator *)validator
{
	return [[WFDefinitionValidator alloc] initWithNodes:self.nodes
	                                              flows:self.flows
	                                              adHoc:self.adHoc
	                                    eventSubProcess:self.eventSubProcess
	                                             unread:self.unread
	                                           problems:self.problems];
}

- (WFProcessDefinition *)buildCollecting:(NSMutableArray<NSError *> *)problems unread:(NSSet<NSString *> *)unread
{
	NSUInteger before = [problems count];
	self.problems = problems;
	self.unread = unread;
	for (WFSequenceFlow *flow in [self.flows allValues]) {
		[[self.nodes objectForKey:flow.sourceId] addOutgoingFlowId:flow.elementId];
		[[self.nodes objectForKey:flow.targetId] addIncomingFlowId:flow.elementId];
	}
	[problems addObjectsFromArray:self.addedErrors ?: @[]];
	for (NSString *handlerId in self.compensationHandlers) {
		[[self.nodes objectForKey:handlerId] setForCompensation:YES];
	}
	[[self validator] validate:NULL];
	self.problems = nil;
	self.unread = nil;
	if ([problems count] > before) {
		return nil;
	}
	/* Built as -build: does, from here on: the flows are linked already. */
	self.flowsLinked = YES;
	return [self build:NULL];
}

- (WFProcessDefinition *)build:(NSError **)error
{
	for (WFSequenceFlow *flow in self.flowsLinked ? @[] : [self.flows allValues]) {
		WFFlowNode *source = [self.nodes objectForKey:flow.sourceId];
		WFFlowNode *target = [self.nodes objectForKey:flow.targetId];
		[source addOutgoingFlowId:flow.elementId];
		[target addIncomingFlowId:flow.elementId];
	}

	if (self.firstError != nil) {
		if (error != NULL) {
			*error = self.firstError;
		}
		return nil;
	}
	for (NSString *handlerId in self.compensationHandlers) {
		[[self.nodes objectForKey:handlerId] setForCompensation:YES];
	}
	if (![[self validator] validate:error]) {
		return nil;
	}

	WFProcessDefinition *definition =
		[[WFProcessDefinition alloc] initWithProcessId:self.processId
		                                          name:self.processName
		                                       version:0
		                                         nodes:self.nodes
		                                         flows:self.flows
		                                     flowOrder:self.flowOrder];
	definition.defaultTaskPriority = self.processTaskPriority;
	definition.defaultJobPriority = self.processJobPriority;
	definition.historyTimeToLive = self.processTimeToLive;
	definition.versionTag = self.tagOfProcess;
	definition.messageFlows = self.outgoingMessageFlows ?: @[];
	definition.correlationProperties = self.conversationProperties ?: @[];
	definition.dataObjects = self.scopeDataObjects ?: @[];
	definition.adHoc = self.adHoc;
	definition.candidateStarterUsers = self.starterUsers ?: @[];
	definition.candidateStarterGroups = self.starterGroups ?: @[];
	definition.executionListeners = self.processListeners ?: @[];
	return definition;
}

@end
