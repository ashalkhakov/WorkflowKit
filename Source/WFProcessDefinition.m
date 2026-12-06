#import "WFProcessDefinition.h"
#import "WFProcessDefinition+Repository.h"
#import "WFFlowElements.h"
#import "WFDuration.h"
#import "WFFeelInternal.h"
#import "WFIdentity+Internal.h"

@interface WFFlowNode (WFBuilderAccess)
- (void)addIncomingFlowId:(NSString *)flowId;
- (void)addOutgoingFlowId:(NSString *)flowId;
- (void)setName:(NSString *)name;
- (void)setAsyncBefore:(BOOL)asyncBefore;
- (void)setAsyncAfter:(BOOL)asyncAfter;
- (void)setExclusive:(BOOL)exclusive;
- (void)setRetryTimeCycle:(NSString *)cycle;
- (void)setTaskPriority:(NSNumber *)priority;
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
@property (nonatomic, readwrite, strong) NSNumber *historyTimeToLive;
@property (nonatomic, readwrite, copy) NSString *versionTag;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *dataObjects;
@property (nonatomic, readwrite, getter=isAdHoc) BOOL adHoc;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *candidateStarterUsers;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *candidateStarterGroups;
@property (nonatomic, readwrite, copy) NSArray<WFListener *> *executionListeners;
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
	copy.historyTimeToLive = self.historyTimeToLive;
	copy.versionTag = self.versionTag;
	copy.dataObjects = self.dataObjects;
	copy.candidateStarterUsers = self.candidateStarterUsers;
	copy.candidateStarterGroups = self.candidateStarterGroups;
	copy.executionListeners = self.executionListeners;
	return copy;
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
		NSString *groupId = nil, *claimName = nil, *claimValue = nil;
		WFSplitCandidate(entry, &groupId, &claimName, &claimValue);
		if (groupId != nil ? [identity.groups containsObject:groupId]
		                   : [[identity valuesOfClaim:claimName] containsObject:claimValue]) {
			return YES;
		}
	}
	return NO;
}

- (WFEvent *)startEvent
{
	for (WFFlowNode *node in [self.nodes allValues]) {
		if ([node isKindOfClass:[WFEvent class]]
		    && [(WFEvent *)node kind] == WFEventKindStart) {
			return (WFEvent *)node;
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
@property (nonatomic, strong) NSNumber *processTimeToLive;
@property (nonatomic, copy) NSString *tagOfProcess;
@property (nonatomic, strong) NSMutableArray<NSString *> *scopeDataObjects;
@property (nonatomic, copy) NSArray<NSString *> *starterUsers;
@property (nonatomic, copy) NSArray<NSString *> *starterGroups;
@property (nonatomic, strong) NSMutableArray<WFListener *> *processListeners;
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

- (BOOL)fail:(NSError **)error message:(NSString *)message
{
	NSError *problem = [NSError errorWithDomain:WFErrorDomain
	                                       code:WFErrorInvalidDefinition
	                                   userInfo:@{ NSLocalizedDescriptionKey: message }];
	[self.problems addObject:problem];
	if (error != NULL) {
		*error = problem;
	}
	return NO;
}

- (BOOL)validateCall:(WFCallActivity *)call error:(NSError **)error
{
	if ([call.calledElement length] == 0 && call.calledElementExpression == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a call activity needs the key of the %@ it calls", call.elementId,
			call.callsCase ? @"case" : @"process"]];
	}
	if (call.callsCase && call.binding == WFCalledElementBindingVersionTag) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a case has no version tag to bind to", call.elementId]];
	}
	if (call.callsCase && call.variableMapping != nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a call activity calling a case has no variable mapping delegate", call.elementId]];
	}
	if (call.binding == WFCalledElementBindingVersionTag && [call.calledElementVersionTag length] == 0) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: the versionTag binding needs a version tag", call.elementId]];
	}
	if (call.binding == WFCalledElementBindingVersion && call.calledElementVersion < 1) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: the version binding needs a version of 1 or more", call.elementId]];
	}
	NSArray *groups = @[ call.inputs, call.outputs ];
	for (NSUInteger i = 0; i < [groups count]; i++) {
		for (WFVariableMapping *mapping in [groups objectAtIndex:i]) {
			if (mapping.isBusinessKey && i == 1) {
				return [self fail:error message:[NSString stringWithFormat:
					@"%@: the business key can only be passed in", call.elementId]];
			}
			if (!mapping.isBusinessKey && !mapping.isAllVariables
			    && (([mapping.source length] == 0 && mapping.sourceExpression == nil)
			        || [mapping.target length] == 0)) {
				return [self fail:error message:[NSString stringWithFormat:
					@"%@: a variable mapping needs a source and a target", call.elementId]];
			}
		}
	}
	return YES;
}

/* An embedded subprocess starts from a none start event; an event
 * subprocess from a message, timer, signal or error start, and takes no
 * sequence flows. */
- (BOOL)validateSubProcess:(WFSubProcess *)node error:(NSError **)error
{
	WFEvent *start = [node.innerDefinition startEvent];
	BOOL cancels = NO;
	for (WFFlowNode *inner in [node.innerDefinition.nodes allValues]) {
		if ([inner isKindOfClass:[WFEvent class]] && [(WFEvent *)inner kind] == WFEventKindEnd
		    && [(WFEvent *)inner trigger] == WFEventTriggerCancel) {
			cancels = YES;
		}
	}
	if (cancels && !node.isTransaction) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a cancel end event can only be in a transaction", node.elementId]];
	}
	if (cancels && [[self cancelBoundariesOn:node.elementId] count] == 0) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a transaction with a cancel end event needs a cancel boundary event", node.elementId]];
	}
	if (!node.isTriggeredByEvent) {
		if (!node.isAdHoc && (start == nil || start.trigger != WFEventTriggerNone)) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: an embedded subprocess starts from a none start event", node.elementId]];
		}
		NSUInteger handlers = 0;
		for (WFFlowNode *inner in [node.innerDefinition.nodes allValues]) {
			if ([inner isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)inner isTriggeredByEvent]
			    && [[(WFSubProcess *)inner innerDefinition] startEvent].trigger == WFEventTriggerCompensation) {
				handlers += 1;
			}
		}
		if (handlers > 1) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a subprocess has at most one compensation event subprocess", node.elementId]];
		}
		if (handlers == 1) {
			for (WFFlowNode *other in [self.nodes allValues]) {
				WFEvent *event = [other isKindOfClass:[WFEvent class]] ? (WFEvent *)other : nil;
				if (event.kind == WFEventKindBoundary && event.trigger == WFEventTriggerCompensation
				    && [event.attachedToId isEqualToString:node.elementId]) {
					return [self fail:error message:[NSString stringWithFormat:
						@"%@: a subprocess is compensated by its compensation event subprocess or by a compensation boundary event, not both",
						node.elementId]];
				}
			}
		}
		return YES;
	}
	/* Its compensation throws compensate this scope's activities, or its
	 * own. */
	for (WFFlowNode *inner in [node.innerDefinition.nodes allValues]) {
		NSString *target = [inner isKindOfClass:[WFEvent class]]
			&& [(WFEvent *)inner trigger] == WFEventTriggerCompensation ? [(WFEvent *)inner activityRef] : nil;
		if (target != nil && [node.innerDefinition nodeWithId:target] == nil && [self.nodes objectForKey:target] == nil) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@ compensates %@, which is not in its scope", inner.elementId, target]];
		}
	}
	if ([node.incomingFlowIds count] > 0 || [node.outgoingFlowIds count] > 0) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: an event subprocess has no sequence flows in or out", node.elementId]];
	}
	if (node.multiInstance != nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: an event subprocess cannot be multi-instance", node.elementId]];
	}
	if (start.trigger != WFEventTriggerMessage && start.trigger != WFEventTriggerTimer
	    && start.trigger != WFEventTriggerSignal && start.trigger != WFEventTriggerError
	    && start.trigger != WFEventTriggerEscalation && start.trigger != WFEventTriggerConditional
	    && start.trigger != WFEventTriggerCompensation && start.trigger != WFEventTriggerMultiple) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: an event subprocess starts from a message, timer, signal, error, escalation, conditional, compensation or multiple start event",
			node.elementId]];
	}
	if (start.trigger == WFEventTriggerCompensation && !start.isInterrupting) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a compensation start event always interrupts", node.elementId]];
	}
	if (start.trigger == WFEventTriggerError && !start.isInterrupting) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: an error start event always interrupts", node.elementId]];
	}
	return YES;
}

- (NSArray<WFEvent *> *)cancelBoundariesOn:(NSString *)activityId
{
	NSMutableArray *found = [NSMutableArray array];
	for (WFFlowNode *node in [self.nodes allValues]) {
		WFEvent *event = [node isKindOfClass:[WFEvent class]] ? (WFEvent *)node : nil;
		if (event.kind == WFEventKindBoundary && event.trigger == WFEventTriggerCancel
		    && [event.attachedToId isEqualToString:activityId]) {
			[found addObject:event];
		}
	}
	return found;
}

- (BOOL)validateMultiInstance:(WFFlowNode *)node error:(NSError **)error
{
	WFMultiInstance *loop = node.multiInstance;
	if (![node isKindOfClass:[WFTask class]] && ![node isKindOfClass:[WFSubProcess class]]
	    && ![node isKindOfClass:[WFCallActivity class]]) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: only tasks, subprocesses and call activities can be multi-instance",
			node.elementId]];
	}
	if ([loop isKindOfClass:[WFStandardLoop class]]) {
		WFStandardLoop *standard = (WFStandardLoop *)loop;
		if (standard.loopCondition == nil && standard.loopMaximum == nil) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a standard loop needs a loop condition or a loop maximum, or it never ends", node.elementId]];
		}
		if (standard.loopMaximum != nil && [standard.loopMaximum integerValue] < 0) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a loop maximum is a whole number of zero or more", node.elementId]];
		}
		return YES;
	}
	if ((loop.loopCardinality == nil) == (loop.collection == nil)) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a multi-instance activity needs a loop cardinality or a collection, not both",
			node.elementId]];
	}
	if (loop.elementVariable != nil && loop.collection == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: an element variable needs a collection", node.elementId]];
	}
	if ((loop.outputCollection == nil) != (loop.outputElement == nil)) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: an output collection and an output element go together", node.elementId]];
	}
	if (loop.behaviorEvent != nil && loop.behavior != WFMultiInstanceBehaviorNone
	    && loop.behavior != WFMultiInstanceBehaviorOne) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a behavior event is the none or one behavior's", node.elementId]];
	}
	if ([loop.complexBehaviors count] > 0 && loop.behavior != WFMultiInstanceBehaviorComplex) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: complex behavior definitions are the complex behavior's", node.elementId]];
	}
	NSMutableArray *events = [NSMutableArray arrayWithArray:[loop.complexBehaviors valueForKey:@"event"]];
	if (loop.behaviorEvent != nil) {
		[events addObject:loop.behaviorEvent];
	}
	for (WFEvent *event in events) {
		if (event.kind != WFEventKindIntermediateThrow
		    || (event.trigger != WFEventTriggerSignal && event.trigger != WFEventTriggerMessage
		        && event.trigger != WFEventTriggerEscalation)) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a multi-instance activity's behavior throws a signal, message or escalation", node.elementId]];
		}
	}
	return YES;
}

- (BOOL)validate:(NSError **)error
{
	NSUInteger starts = 0;
	NSUInteger ends = 0;

	for (WFFlowNode *node in [self.nodes allValues]) {
		if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node isInstantiate]) {
			starts += 1;
		}
		if ([node isKindOfClass:[WFEvent class]]) {
			WFEvent *event = (WFEvent *)node;
			if (event.kind == WFEventKindStart) {
				starts += 1;
			} else if (event.kind == WFEventKindEnd) {
				ends += 1;
			}
		}
	}
	BOOL valid = YES;
	NSUInteger handlers = 0;
	for (WFFlowNode *node in [self.nodes allValues]) {
		if ([node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTriggeredByEvent]
		    && [[(WFSubProcess *)node innerDefinition] startEvent].trigger == WFEventTriggerCompensation) {
			handlers += 1;
		}
	}
	if (handlers > 1) {
		valid = [self fail:error message:@"a process or subprocess has at most one compensation event subprocess"];
	}
	BOOL activities = NO;
	for (WFFlowNode *node in [self.nodes allValues]) {
		activities = activities || (![node isKindOfClass:[WFEvent class]] && ![node isKindOfClass:[WFGateway class]]);
	}
	if (self.adHoc && (starts > 0 || ends > 0)) {
		valid = [self fail:error message:@"an ad-hoc subprocess has no start or end events"];
	} else if (self.adHoc && !activities && [self.unread count] == 0) {
		valid = [self fail:error message:@"an ad-hoc subprocess has an activity at least"];
	} else if (self.adHoc) {
		/* Its activities start when they are started. */
	} else if ([self.unread count] == 0) {
		/* With elements unread, how many starts and ends there are is not known. */
		if (starts != 1) {
			valid = [self fail:error message:
				@"definition needs exactly one start event, or one receive task that instantiates it in its place"];
		}
		if (ends < 1) {
			valid = [self fail:error message:@"definition needs at least one end event"];
		}
	}
	if (!valid && self.problems == nil) {
		return NO;
	}

	for (WFSequenceFlow *flow in [self.flows allValues]) {
		if ([self.unread containsObject:flow.sourceId] || [self.unread containsObject:flow.targetId]) {
			continue;
		}
		if ([self.nodes objectForKey:flow.sourceId] == nil) {
			valid = [self fail:error message:[NSString stringWithFormat:
				@"%@: its source %@ is missing", flow.elementId, flow.sourceId]];
		} else if ([self.nodes objectForKey:flow.targetId] == nil) {
			valid = [self fail:error message:[NSString stringWithFormat:
				@"%@: its target %@ is missing", flow.elementId, flow.targetId]];
		}
		if (!valid && self.problems == nil) {
			return NO;
		}
	}

	/* Link catch events by name: each throw needs one. */
	NSMutableDictionary *linkCatches = [NSMutableDictionary dictionary];
	for (WFFlowNode *node in [self.nodes allValues]) {
		WFEvent *event = [node isKindOfClass:[WFEvent class]] ? (WFEvent *)node : nil;
		if (event.trigger == WFEventTriggerLink && event.kind == WFEventKindIntermediateCatch) {
			if ([event.linkName length] == 0 || [linkCatches objectForKey:event.linkName] != nil) {
				valid = [self fail:error message:[NSString stringWithFormat:
					@"%@: a link catch event needs a name no other one in its scope has", node.elementId]];
				if (self.problems == nil) {
					return NO;
				}
				continue;
			}
			[linkCatches setObject:event forKey:event.linkName];
		}
	}

	/* Each node's first problem, and on to the next when collecting. */
	for (WFFlowNode *node in [self.nodes allValues]) {
		if ([self.unread containsObject:node.elementId]) {
			continue;
		}
		if (![self validateNode:node linkCatches:linkCatches error:error]) {
			valid = NO;
			if (self.problems == nil) {
				return NO;
			}
		}
	}
	return valid;
}

/* A multiple event: catching or starting, of message, signal and timer
 * parts -- parallel ones on a start, an intermediate catch or an
 * interrupting boundary; throwing, of message and signal parts. */
- (BOOL)validateMultiple:(WFEvent *)event error:(NSError **)error
{
	BOOL catching = event.kind == WFEventKindIntermediateCatch || event.kind == WFEventKindBoundary
		|| event.kind == WFEventKindStart;
	BOOL throwing = event.kind == WFEventKindIntermediateThrow || event.kind == WFEventKindEnd;
	if ([event.parts count] < 2) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a multiple event has two event definitions or more", event.elementId]];
	}
	if (event.isParallelMultiple && (throwing || (event.kind == WFEventKindBoundary && !event.isInterrupting))) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: parallel multiple is for a catch event or an interrupting boundary event", event.elementId]];
	}
	for (WFEvent *part in event.parts) {
		BOOL allowed = part.trigger == WFEventTriggerMessage || part.trigger == WFEventTriggerSignal
			|| (catching && part.trigger == WFEventTriggerTimer);
		if (!allowed || part.kind != event.kind
		    || (event.kind == WFEventKindBoundary && (![part.attachedToId isEqualToString:event.attachedToId]
		                                              || part.isInterrupting != event.isInterrupting))) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a multiple event %@ messages, signals%@", event.elementId,
				catching ? @"catches" : @"throws", catching ? @" and timers" : @""]];
		}
	}
	if (event.kind == WFEventKindStart && event.isParallelMultiple) {
		/* Which part has come is told by its name: one timer, and no
		 * message or signal twice. */
		NSMutableSet *seen = [NSMutableSet set];
		for (WFEvent *part in event.parts) {
			NSString *what = part.trigger == WFEventTriggerTimer ? @"timer"
				: [NSString stringWithFormat:@"%@ %@", part.trigger == WFEventTriggerMessage ? @"message" : @"signal",
					part.trigger == WFEventTriggerMessage ? part.messageName : part.signalName];
			if ([seen containsObject:what]) {
				return [self fail:error message:[NSString stringWithFormat:
					@"%@: a parallel multiple start event has one timer at most, and each message and signal once",
					event.elementId]];
			}
			[seen addObject:what];
		}
	}
	return YES;
}

- (BOOL)validateNode:(WFFlowNode *)node linkCatches:(NSDictionary *)linkCatches error:(NSError **)error
{
	WFEvent *event = [node isKindOfClass:[WFEvent class]] ? (WFEvent *)node : nil;
	BOOL isLinkCatch = event.trigger == WFEventTriggerLink && event.kind == WFEventKindIntermediateCatch;
	BOOL isLinkThrow = event.trigger == WFEventTriggerLink && event.kind == WFEventKindIntermediateThrow;
	if (isLinkThrow && [linkCatches objectForKey:event.linkName ?: @""] == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: no link catch event in its scope is named \"%@\"", node.elementId, event.linkName]];
	}
	if ((isLinkThrow && [node.outgoingFlowIds count] > 0) || (isLinkCatch && [node.incomingFlowIds count] > 0)) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a link throw event has no outgoing flow, and a link catch event no incoming one",
			node.elementId]];
	}
	if (event.trigger == WFEventTriggerConditional && event.condition == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a conditional event needs its condition", node.elementId]];
	}
	if (event.trigger == WFEventTriggerMultiple && ![self validateMultiple:event error:error]) {
		return NO;
	}
	if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node delegate] != nil
	    && [(WFTask *)node kind] != WFTaskKindService && [(WFTask *)node kind] != WFTaskKindSend
	    && [(WFTask *)node kind] != WFTaskKindBusinessRule) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: only service, send and business rule tasks run a delegate", node.elementId]];
	}
	if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node kind] == WFTaskKindBusinessRule
	    && [[(WFTask *)node decisionRef] length] == 0 && [(WFTask *)node decisionRefExpression] == nil
	    && [[(WFTask *)node actionKey] length] == 0
	    && [(WFTask *)node delegate] == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a business rule task needs a decision or an external task's topic", node.elementId]];
	}
	if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node decisionBinding] == WFCalledElementBindingVersion
	    && [(WFTask *)node decisionVersion] < 1) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a decision bound by version needs the version", node.elementId]];
	}
	if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node decisionBinding] == WFCalledElementBindingVersionTag
	    && [[(WFTask *)node decisionVersionTag] length] == 0) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a decision bound by versionTag needs the version tag", node.elementId]];
	}
	if ([node isKindOfClass:[WFTask class]]
	    && ([(WFTask *)node decisionRefTenantId] != nil || [(WFTask *)node decisionRefTenantIdExpression] != nil)
	    && [[(WFTask *)node decisionRef] length] == 0 && [(WFTask *)node decisionRefExpression] == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a decision's tenant needs a decision", node.elementId]];
	}
	if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node kind] == WFTaskKindReceive
	    && [[(WFTask *)node messageName] length] == 0) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a receive task needs its message", node.elementId]];
	}
	BOOL instantiates = [node isKindOfClass:[WFTask class]] && [(WFTask *)node isInstantiate];
	if (instantiates && ([(WFTask *)node kind] != WFTaskKindReceive || [node.incomingFlowIds count] > 0
	                     || node.multiInstance != nil || node.isForCompensation || node.isAsyncBefore)) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a receive task that instantiates its process has no incoming flow, loop, asyncBefore or compensation",
			node.elementId]];
	}
	BOOL isStart = ([node isKindOfClass:[WFEvent class]]
		&& [(WFEvent *)node kind] == WFEventKindStart) || instantiates;
	BOOL isEnd = [node isKindOfClass:[WFEvent class]]
		&& [(WFEvent *)node kind] == WFEventKindEnd;
	BOOL isBoundary = [node isKindOfClass:[WFEvent class]]
		&& [(WFEvent *)node kind] == WFEventKindBoundary;

	if ([node isKindOfClass:[WFGateway class]] && [(WFGateway *)node kind] == WFGatewayKindComplex) {
		if (node.isAsyncAfter) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a complex gateway chooses its flows as it activates or resets; asyncAfter cannot defer that",
				node.elementId]];
		}
		if ([node.incomingFlowIds count] > 1 && [(WFGateway *)node activationCondition] == nil) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a complex gateway joining flows needs its activation condition", node.elementId]];
		}
	}
	if ([node isKindOfClass:[WFGateway class]] && node.isAsyncAfter
	    && [(WFGateway *)node kind] == WFGatewayKindEventBased) {
		return [self fail:error
		          message:[NSString stringWithFormat:
				@"%@: an event-based gateway waits for its events; asyncAfter has nothing to defer",
				node.elementId]];
	}

	if ([node isKindOfClass:[WFCallActivity class]]
	    && ![self validateCall:(WFCallActivity *)node error:error]) {
		return NO;
	}
	if (node.multiInstance != nil && ![self validateMultiInstance:node error:error]) {
		return NO;
	}
	if (([node.inputParameters count] > 0 || [node.outputParameters count] > 0)
	    && ![node isKindOfClass:[WFTask class]] && ![node isKindOfClass:[WFSubProcess class]]
	    && ![node isKindOfClass:[WFCallActivity class]]) {
		/* An event's data: a message, signal, timer or conditional catch
		 * event's outputs, from what fired it; a message or signal throw
		 * event's inputs, what it carries. */
		WFEvent *event = [node isKindOfClass:[WFEvent class]] ? (WFEvent *)node : nil;
		BOOL fired = event.trigger == WFEventTriggerMessage || event.trigger == WFEventTriggerSignal
			|| event.trigger == WFEventTriggerMultiple;
		BOOL catching = (event.kind == WFEventKindStart || event.kind == WFEventKindIntermediateCatch
		                 || event.kind == WFEventKindBoundary)
			&& (fired || event.trigger == WFEventTriggerTimer || event.trigger == WFEventTriggerConditional);
		BOOL carrying = (event.kind == WFEventKindIntermediateThrow || event.kind == WFEventKindEnd) && fired;
		if (!(catching && [node.inputParameters count] == 0) && !(carrying && [node.outputParameters count] == 0)) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: only tasks, subprocesses and call activities map inputs and outputs; of events, a message, signal, timer or conditional catch event its outputs, and a message or signal throw event its inputs",
				node.elementId]];
		}
	}
	if ([node isKindOfClass:[WFSubProcess class]] && ![self validateSubProcess:(WFSubProcess *)node error:error]) {
		return NO;
	}
	if ([node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTriggeredByEvent]) {
		/* Checked above; it has no flows to check. */
		return YES;
	}

	if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node trigger] == WFEventTriggerTimer
	    && [(WFEvent *)node timer] == nil) {
		return [self fail:error message:[NSString stringWithFormat:@"%@: a timer event needs its timer",
			node.elementId]];
	}

	if (node.retryTimeCycle != nil) {
		NSInteger attempts = 0;
		NSArray *delays = nil;
		if (!WFParseRetryCycle(node.retryTimeCycle, &attempts, &delays)) {
			return [self fail:error
			          message:[NSString stringWithFormat:
					@"%@: retry time cycle \"%@\" is neither R<n>/<duration> nor a list of durations",
					node.elementId, node.retryTimeCycle]];
		}
	}

	if (isBoundary) {
		WFEvent *boundary = (WFEvent *)node;
		WFFlowNode *host = [self.nodes objectForKey:boundary.attachedToId];
		if (![host isKindOfClass:[WFTask class]] && ![host isKindOfClass:[WFSubProcess class]]
		    && ![host isKindOfClass:[WFCallActivity class]]) {
			return [self fail:error
			          message:[NSString stringWithFormat:
					@"%@: a boundary event needs a task, subprocess or call activity host",
					node.elementId]];
		}
		if (boundary.trigger == WFEventTriggerCancel
		    && (![host isKindOfClass:[WFSubProcess class]] || ![(WFSubProcess *)host isTransaction])) {
			return [self fail:error message:[NSString stringWithFormat:
				@"cancel boundary %@ can only be on a transaction", node.elementId]];
		}
		if (boundary.trigger == WFEventTriggerCancel
		    && (!boundary.isInterrupting || [[self cancelBoundariesOn:host.elementId] count] > 1)) {
			return [self fail:error message:[NSString stringWithFormat:
				@"cancel boundary %@ always interrupts, and is the only one on %@", node.elementId,
				host.elementId]];
		}
		if (boundary.trigger == WFEventTriggerCompensation) {
			/* Its handler hangs off an association, not a flow. */
			WFFlowNode *handler = [self.nodes objectForKey:boundary.compensationHandlerId];
			if (handler == nil || [node.outgoingFlowIds count] > 0) {
				return [self fail:error message:[NSString stringWithFormat:
					@"%@: a compensation boundary event needs a handler in its scope, and no outgoing flow",
					node.elementId]];
			}
			return YES;
		}
		if ([node.outgoingFlowIds count] == 0) {
			return [self fail:error
			          message:[NSString stringWithFormat:
					@"%@: a boundary event needs an outgoing flow", node.elementId]];
		}
		return YES;
	}

	if (node.isForCompensation) {
		if ([node.incomingFlowIds count] > 0 || [node.outgoingFlowIds count] > 0) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a compensation handler has no sequence flows", node.elementId]];
		}
		return YES;
	}

	if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node trigger] == WFEventTriggerCompensation) {
		NSString *target = [(WFEvent *)node activityRef];
		if (target != nil && [self.nodes objectForKey:target] == nil
		    /* an event subprocess's may name its parent's: validateSubProcess: */
		    && !self.eventSubProcess) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: it compensates %@, which is not in its scope", node.elementId, target]];
		}
	}

	/* In an ad-hoc subprocess, an activity starts when it is started, and
	 * a catch event fires while the subprocess is active; a path ends
	 * after an activity or throw event with nowhere to go. */
	BOOL activity = ![node isKindOfClass:[WFEvent class]] && ![node isKindOfClass:[WFGateway class]];
	BOOL catching = event.kind == WFEventKindIntermediateCatch;
	if (self.adHoc && catching && [node.incomingFlowIds count] == 0 && event.isParallelMultiple) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a parallel multiple catch event in an ad-hoc subprocess has an incoming flow", node.elementId]];
	}
	if (!isStart && !isLinkCatch && [node.incomingFlowIds count] == 0 && !(self.adHoc && (activity || catching))) {
		return [self fail:error
		          message:[NSString stringWithFormat:
				@"%@: no incoming flow", node.elementId]];
	}
	if (self.adHoc && (activity || event.kind == WFEventKindIntermediateThrow)) {
		return YES;
	}
	if (!isEnd && !isLinkThrow && [node.outgoingFlowIds count] == 0) {
		return [self fail:error
		          message:[NSString stringWithFormat:
				@"%@: no outgoing flow", node.elementId]];
	}
	return YES;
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
	[self validate:NULL];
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
	if (![self validate:error]) {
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
	definition.historyTimeToLive = self.processTimeToLive;
	definition.versionTag = self.tagOfProcess;
	definition.dataObjects = self.scopeDataObjects ?: @[];
	definition.adHoc = self.adHoc;
	definition.candidateStarterUsers = self.starterUsers ?: @[];
	definition.candidateStarterGroups = self.starterGroups ?: @[];
	definition.executionListeners = self.processListeners ?: @[];
	return definition;
}

@end
