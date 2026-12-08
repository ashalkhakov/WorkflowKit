#import "WFFlowElements.h"
#import "WFFeel.h"

@class WFIdentity;

@interface WFProcessDefinition : NSObject

/* The BPMN process id: the key versions are counted under. */
@property (nonatomic, readonly, copy) NSString *processId;
@property (nonatomic, readonly, copy) NSString *name;
/* Assigned by the repository when the definition is deployed: 0, and nil
 * ids, for a definition that was only built or parsed. */
@property (nonatomic, readonly) NSInteger version;
@property (nonatomic, readonly, copy) NSString *definitionId;
@property (nonatomic, readonly, copy) NSString *deploymentId;
@property (nonatomic, readonly, copy) NSString *resourceName;
/* Its deployment's tenant; nil for none. */
@property (nonatomic, readonly, copy) NSString *tenantId;
/* camunda:taskPriority on the process: the external tasks' priority where
 * a task sets none. nil when not set; 0 then. */
@property (nonatomic, readonly, strong) NSNumber *defaultTaskPriority;
/* camunda:jobPriority on the process: its jobs' priority where an
 * activity sets none. nil when not set; 0 then. */
@property (nonatomic, readonly, strong) NSNumber *defaultJobPriority;
/* camunda:historyTimeToLive, in days: how long history of an ended
 * instance is kept. nil keeps it. */
@property (nonatomic, readonly, strong) NSNumber *historyTimeToLive;
/* camunda:versionTag on the process: a release's name for this version,
 * which a call activity's versionTag binding picks it by. nil when not
 * set. */
@property (nonatomic, readonly, copy) NSString *versionTag;
/* The data objects and properties of the process, or of the subprocess
 * whose inside this is: variables of its scope, null as it starts, so
 * what runs inside sets them there. */
@property (nonatomic, readonly, copy) NSArray<NSString *> *dataObjects;
/* The inside of an ad-hoc subprocess. */
@property (nonatomic, readonly, getter=isAdHoc) BOOL adHoc;
/* Who may start it: camunda:candidateStarterUsers and
 * camunda:candidateStarterGroups (a group, or name:value, a claim: see
 * WFIdentity.h). Anyone, when it names none. */
@property (nonatomic, readonly, copy) NSArray<NSString *> *candidateStarterUsers;
@property (nonatomic, readonly, copy) NSArray<NSString *> *candidateStarterGroups;
- (BOOL)isStartableBy:(WFIdentity *)identity;
/* The process's start and end listeners. */
@property (nonatomic, readonly, copy) NSArray<WFListener *> *executionListeners;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, WFFlowNode *> *nodes;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, WFSequenceFlow *> *flows;
@property (nonatomic, readonly, copy) NSArray<NSString *> *flowOrder;
/* The message flows from its elements to the other processes of its
 * collaboration, and the correlation properties of its conversations. */
@property (nonatomic, readonly, copy) NSArray<WFMessageFlow *> *messageFlows;
@property (nonatomic, readonly, copy) NSArray<WFCorrelationProperty *> *correlationProperties;

- (instancetype)init NS_UNAVAILABLE;
/* Where an instance started by key or by a call activity starts: the
 * start event, or, of several, the none start event. nil for a process
 * that starts at its instantiating receive task, or that has several
 * start events and no none start: its messages, signals, timers and
 * conditions start it. */
- (WFEvent *)startEvent;
/* Every start event of the process (not its subprocesses'), by id. A
 * process has one, or several: at most one none start, beside message,
 * signal, timer, conditional and multiple ones. */
- (NSArray<WFEvent *> *)startEvents;
/* The start event a message or signal of that name starts the process
 * at -- one of that trigger, or a multiple one with such a part -- or the
 * first conditional one (name nil); nil when none does. */
- (WFEvent *)startEventTriggeredBy:(WFEventTrigger)trigger name:(NSString *)name;
/* The receive task with instantiate="true" the process starts at; nil
 * for one with a start event. */
- (WFTask *)instantiatingTask;
- (WFFlowNode *)nodeWithId:(NSString *)elementId;
- (WFSequenceFlow *)flowWithId:(NSString *)flowId;
- (NSArray<WFSequenceFlow *> *)outgoingFlowsFrom:(NSString *)nodeId;
- (NSArray<WFSequenceFlow *> *)incomingFlowsTo:(NSString *)nodeId;
- (NSArray *)boundaryEventsAttachedTo:(NSString *)taskId;
/* Any node in the process, embedded subprocesses included: BPMN ids are
 * unique across the whole document. */
- (WFFlowNode *)flowNodeWithId:(NSString *)elementId;
/* The definition, this one or a subprocess's, whose nodes include it. */
- (WFProcessDefinition *)scopeOfFlowNode:(NSString *)elementId;
- (NSArray<WFMessageFlow *> *)messageFlowsFrom:(NSString *)elementId;
/* What the message gives the correlation properties, by name: empty when
 * it gives none. */
- (NSDictionary<NSString *, id> *)correlationKeysOfMessage:(NSString *)messageName payload:(NSDictionary *)payload;

@end

@interface WFDefinitionBuilder : NSObject

+ (instancetype)process:(NSString *)processId;
+ (instancetype)process:(NSString *)processId name:(NSString *)name;

/* Building the inside of an event subprocess, whose compensation throws
 * compensate the scope around it and so may name its activities: they
 * are checked when the event subprocess is added there. */
@property (nonatomic) BOOL eventSubProcess;
/* Building the inside of an ad-hoc subprocess: no start or end events,
 * and activities and catch events need no incoming flow, activities and
 * throw events no outgoing one. */
@property (nonatomic) BOOL adHoc;

- (instancetype)addStart:(NSString *)elementId;
- (instancetype)addMessageStart:(NSString *)elementId message:(NSString *)messageName;
- (instancetype)addTimerStart:(NSString *)elementId duration:(NSTimeInterval)duration;
- (instancetype)addEnd:(NSString *)elementId;
- (instancetype)addMessageEnd:(NSString *)elementId message:(NSString *)messageName;
- (instancetype)addMessageCatch:(NSString *)elementId message:(NSString *)messageName;
- (instancetype)addTimerCatch:(NSString *)elementId duration:(NSTimeInterval)duration;
- (instancetype)addMessageThrow:(NSString *)elementId message:(NSString *)messageName;
- (instancetype)addSignalStart:(NSString *)elementId signal:(NSString *)signalName;
- (instancetype)addSignalCatch:(NSString *)elementId signal:(NSString *)signalName;
- (instancetype)addSignalThrow:(NSString *)elementId signal:(NSString *)signalName;
- (instancetype)addSignalEnd:(NSString *)elementId signal:(NSString *)signalName;
- (instancetype)addBoundarySignal:(NSString *)elementId
                           onTask:(NSString *)taskId
                           signal:(NSString *)signalName
                     interrupting:(BOOL)interrupting;
/* Ends its scope -- the process instance, or the subprocess it is in --
 * with every path in it. */
- (instancetype)addTerminateEnd:(NSString *)elementId;
/* A none intermediate throw event: a milestone the token passes. */
- (instancetype)addIntermediateThrow:(NSString *)elementId;
- (instancetype)addBoundaryMessage:(NSString *)elementId
                            onTask:(NSString *)taskId
                           message:(NSString *)messageName
                      interrupting:(BOOL)interrupting;
- (instancetype)addBoundaryTimer:(NSString *)elementId
                          onTask:(NSString *)taskId
                        duration:(NSTimeInterval)duration
                    interrupting:(BOOL)interrupting;

- (instancetype)addUserTask:(NSString *)elementId
                       name:(NSString *)name
                   assignee:(NSString *)assignee;
- (instancetype)addServiceTask:(NSString *)elementId
                        action:(NSString *)actionKey;
- (instancetype)addScriptTask:(NSString *)elementId
                       action:(NSString *)actionKey;
/* A send or business rule task: an external task under the topic, as a
 * service task is. */
- (instancetype)addSendTask:(NSString *)elementId action:(NSString *)topic;
- (instancetype)addBusinessRuleTask:(NSString *)elementId action:(NSString *)topic;
/* A send task's messageRef: the message it sends as it completes -- at
 * once with neither a topic nor a delegate, else once its work is done. */
- (instancetype)setMessage:(NSString *)messageName forSendTask:(NSString *)elementId;
/* A business rule task evaluating the latest version of the decision,
 * its result kept in the variable as the mapping says (none when
 * resultVariable is nil); the binding picks another version. */
- (instancetype)addBusinessRuleTask:(NSString *)elementId
                           decision:(NSString *)decisionRef
                     resultVariable:(NSString *)resultVariable
                            mapping:(WFDecisionResultMapping)mapping;
- (instancetype)setDecisionBinding:(WFCalledElementBinding)binding
                           version:(NSInteger)version
                        forElement:(NSString *)elementId;
/* The versionTag binding: the latest version of the decision carrying the
 * tag. */
- (instancetype)setDecisionVersionTag:(NSString *)versionTag forElement:(NSString *)elementId;
/* A business rule task whose decision's key is an expression's value,
 * evaluated as the task is entered. */
- (instancetype)addBusinessRuleTask:(NSString *)elementId
                 decisionExpression:(WFFeelExpression *)decisionRef
                     resultVariable:(NSString *)resultVariable
                            mapping:(WFDecisionResultMapping)mapping;
/* A service task running code the host brings: see WFDelegation.h. */
- (instancetype)addServiceTask:(NSString *)elementId delegate:(WFDelegateReference *)delegate;
/* The code a service, send or business rule task runs instead of being an
 * external task. */
- (instancetype)setDelegate:(WFDelegateReference *)delegate forElement:(NSString *)elementId;
/* A listener: an execution listener on a node (start, end), a sequence
 * flow (take) or, given the process's id, the process (start, end); a
 * task listener on a user task (create, assignment, complete, delete). */
- (instancetype)addListener:(WFListener *)listener forElement:(NSString *)elementId;
/* Waits for the message, as a message catch event does. */
- (instancetype)addReceiveTask:(NSString *)elementId message:(NSString *)messageName;
/* A multiple event made of events already added, each of one trigger --
 * message, signal or timer catches of one kind (boundary events on one
 * host, interrupting alike), or message and signal throws: they become
 * its parts, under its id, and are no longer nodes of their own. Connect
 * the multiple event, not its parts. parallel for parallelMultiple. */
- (instancetype)combineEvents:(NSArray<NSString *> *)partIds
                      asEvent:(NSString *)elementId
                     parallel:(BOOL)parallel;
/* instantiate="true": the receive task is where the process starts. */
- (instancetype)setInstantiate:(BOOL)instantiate forElement:(NSString *)elementId;
/* A manual task, or a plain task: the path passes through. */
- (instancetype)addManualTask:(NSString *)elementId;
- (instancetype)addTask:(NSString *)elementId;
/* Link events: a throw goes on at the catch of the same name in its
 * scope. A throw has no outgoing flow, a catch no incoming one. */
- (instancetype)addLinkThrow:(NSString *)elementId link:(NSString *)linkName;
- (instancetype)addLinkCatch:(NSString *)elementId link:(NSString *)linkName;
/* Conditional events, on a FEEL condition such as "amount > 1000". A
 * process's conditional start event starts it from
 * -[WFRuntimeService evaluateStartConditions:error:]; an event
 * subprocess's starts it while its scope is active. */
- (instancetype)addConditionalStart:(NSString *)elementId condition:(NSString *)condition;
- (instancetype)addConditionalCatch:(NSString *)elementId condition:(NSString *)condition;
- (instancetype)addBoundaryConditional:(NSString *)elementId
                                onTask:(NSString *)taskId
                             condition:(NSString *)condition
                          interrupting:(BOOL)interrupting;
/* A conditional event's condition, replacing the one it was added with. */
- (instancetype)setCondition:(WFEventCondition *)condition forElement:(NSString *)elementId;

- (instancetype)addExclusive:(NSString *)elementId
                 defaultFlow:(NSString *)defaultFlowId;
- (instancetype)addParallel:(NSString *)elementId;
- (instancetype)addInclusive:(NSString *)elementId
                 defaultFlow:(NSString *)defaultFlowId;
- (instancetype)addEventBased:(NSString *)elementId;
/* A complex gateway: see WFGateway.activationCondition. */
- (instancetype)addComplex:(NSString *)elementId
       activationCondition:(WFFeelExpression *)activationCondition
               defaultFlow:(NSString *)defaultFlowId;
- (instancetype)addSubProcess:(NSString *)elementId
                         name:(NSString *)name
                        inner:(WFProcessDefinition *)inner;
/* A transaction subprocess. A cancel end event inside it (and only there)
 * cancels it: what runs in it is interrupted, the activities it completed
 * are compensated, newest first, and the path leaves through its cancel
 * boundary event, which it must then have. */
- (instancetype)addTransaction:(NSString *)elementId
                          name:(NSString *)name
                         inner:(WFProcessDefinition *)inner;
- (instancetype)addCancelEnd:(NSString *)elementId;
/* An ad-hoc subprocess (WFSubProcess.adHoc), inner built with adHoc. */
- (instancetype)addAdHocSubProcess:(NSString *)elementId
                              name:(NSString *)name
                             inner:(WFProcessDefinition *)inner
                        sequential:(BOOL)sequential
          cancelRemainingInstances:(BOOL)cancelRemainingInstances
               completionCondition:(WFFeelExpression *)completionCondition;
/* Always interrupting; at most one on a transaction. */
- (instancetype)addBoundaryCancel:(NSString *)elementId onTask:(NSString *)transactionId;
/* Calls the latest version of the process with that key; the binding,
 * inputs and outputs are set afterwards. */
- (instancetype)addCallActivity:(NSString *)elementId
                  calledElement:(NSString *)processKey;
/* version is only read for WFCalledElementBindingVersion. */
- (instancetype)setBinding:(WFCalledElementBinding)binding
                   version:(NSInteger)version
                forElement:(NSString *)elementId;
/* A call activity whose process key is an expression's value, evaluated
 * as the activity is entered. */
- (instancetype)addCallActivity:(NSString *)elementId
        calledElementExpression:(WFFeelExpression *)processKey;
/* The versionTag binding: the latest version of the called process
 * carrying the tag. */
- (instancetype)setVersionTag:(NSString *)versionTag forElement:(NSString *)elementId;
/* The call activity calls a case: its called element is a case's key
 * (camunda:caseRef). */
- (instancetype)setCallsCase:(BOOL)callsCase forElement:(NSString *)elementId;
- (instancetype)addInput:(WFVariableMapping *)mapping forElement:(NSString *)elementId;
- (instancetype)addOutput:(WFVariableMapping *)mapping forElement:(NSString *)elementId;
/* The tenant a call activity's process, or a business rule task's
 * decision, is looked up in: the literal tenant id, or the expression's
 * value, a tenant id or null for none. Both nil: the calling process's
 * tenant, then the shared definitions. */
- (instancetype)setTenantId:(NSString *)tenantId
                 expression:(WFFeelExpression *)expression
                 forElement:(NSString *)elementId;
/* A WFVariableMappingDelegate for the call activity (WFDelegation.h). */
- (instancetype)setVariableMapping:(WFDelegateReference *)delegate forElement:(NSString *)elementId;
/* An event subprocess: inner's start event is its trigger. It takes no
 * sequence flows. */
- (instancetype)addEventSubProcess:(NSString *)elementId
                              name:(NSString *)name
                             inner:(WFProcessDefinition *)inner;
/* An event subprocess's start on a BPMN error with that code; nil (or
 * "*") catches any. Always interrupting. */
- (instancetype)addErrorStart:(NSString *)elementId errorRef:(NSString *)errorRef;
/* Throws a BPMN error with that code, caught as a service task's is;
 * uncaught, its path ends. */
- (instancetype)addErrorEnd:(NSString *)elementId errorRef:(NSString *)errorRef;
/* A user task's assignment, as Camunda's attributes have it: keys
 * assignee, candidateUsers, candidateGroups, dueDate, followUpDate and
 * priority, each literal text (ann; ann,bob; 2030-01-01T09:00:00Z; 70) or
 * an expression (${reviewer}, =owner.manager). Text that is neither
 * fails -build:. */
- (instancetype)setAssignment:(NSDictionary<NSString *, NSString *> *)attributes
                   forElement:(NSString *)elementId;
/* An activity's input or output parameter: the value as Camunda writes it
 * -- text, ${...} or =FEEL; nil for null -- or as an expression. Text
 * that is neither fails -build:. */
- (instancetype)addInputParameter:(NSString *)name value:(NSString *)value forElement:(NSString *)elementId;
- (instancetype)addOutputParameter:(NSString *)name value:(NSString *)value forElement:(NSString *)elementId;
- (instancetype)addInputParameter:(NSString *)name
                       expression:(WFFeelExpression *)expression
                       forElement:(NSString *)elementId;
- (instancetype)addOutputParameter:(NSString *)name
                        expression:(WFFeelExpression *)expression
                        forElement:(NSString *)elementId;
/* The element reads or writes the data store of that name: its
 * parameters see the store's value under the name, and an output of that
 * name sets the store. */
- (instancetype)addDataStore:(NSString *)name forElement:(NSString *)elementId;
/* A timer event's timer, replacing the duration it was added with. */
- (instancetype)setTimer:(WFTimer *)timer forElement:(NSString *)elementId;
/* The same from FEEL: "due", "@\"R3/PT10M\"", "now() + duration(wait)".
 * Text that is not FEEL fails -build:. */
- (instancetype)setTimer:(WFTimerKind)kind expression:(NSString *)expression forElement:(NSString *)elementId;
/* Escalation: thrown by an intermediate throw or end event, caught by a
 * boundary event or an event subprocess's start. A catch's nil code (or
 * "*") catches any. */
- (instancetype)addEscalationThrow:(NSString *)elementId code:(NSString *)code;
- (instancetype)addEscalationEnd:(NSString *)elementId code:(NSString *)code;
- (instancetype)addEscalationStart:(NSString *)elementId code:(NSString *)code;
- (instancetype)addBoundaryEscalation:(NSString *)elementId
                               onTask:(NSString *)taskId
                                 code:(NSString *)code
                         interrupting:(BOOL)interrupting;
/* Compensation: a boundary event on an activity names its handler, an
 * activity (added before or after) that then has no sequence flows; a
 * throw or end event compensates the activity named, or with nil every
 * completed one in its scope, newest first, and waits for them. */
- (instancetype)addBoundaryCompensation:(NSString *)elementId
                                 onTask:(NSString *)taskId
                                handler:(NSString *)handlerId;
- (instancetype)addCompensationThrow:(NSString *)elementId activity:(NSString *)activityId;
/* A compensation event subprocess's start, always interrupting. One in a
 * subprocess (only there, and not beside a compensation boundary event on
 * it) is its handler: compensating the completed subprocess runs it, in
 * place of its activities' handlers, over the subprocess's variables as
 * they were when it completed. A compensation throw in it compensates
 * those activities. */
- (instancetype)addCompensationStart:(NSString *)elementId;
- (instancetype)addCompensationEnd:(NSString *)elementId activity:(NSString *)activityId;
/* camunda:errorCodeVariable or escalationCodeVariable on a catch. */
- (instancetype)setCodeVariable:(NSString *)name forElement:(NSString *)elementId;
/* camunda:initiator on a process's start event. */
- (instancetype)setInitiatorVariable:(NSString *)name forElement:(NSString *)elementId;
/* waitForCompletion="false" on a compensation throw or end event: it goes
 * on as the handlers run. */
- (instancetype)setWaitForCompletion:(BOOL)waits forElement:(NSString *)elementId;
/* isForCompensation, as a file says it; -addBoundaryCompensation:... sets
 * it on its handler. */
- (instancetype)setForCompensation:(BOOL)forCompensation forElement:(NSString *)elementId;
/* The association from a compensation boundary event to its handler. */
- (instancetype)setCompensationHandler:(NSString *)handlerId forBoundary:(NSString *)boundaryId;
/* An event subprocess's start event: whether it interrupts the scope. */
- (instancetype)setInterrupting:(BOOL)interrupting forElement:(NSString *)elementId;
- (instancetype)addBoundaryError:(NSString *)elementId
                          onTask:(NSString *)taskId
                        errorRef:(NSString *)errorRef
                    interrupting:(BOOL)interrupting;
/* Transaction boundaries and job settings of a node already added. */
- (instancetype)setAsyncBefore:(BOOL)asyncBefore
                    asyncAfter:(BOOL)asyncAfter
                     exclusive:(BOOL)exclusive
                    forElement:(NSString *)elementId;
- (instancetype)setRetryTimeCycle:(NSString *)cycle forElement:(NSString *)elementId;
- (instancetype)setTaskPriority:(NSInteger)priority forElement:(NSString *)elementId;
- (instancetype)setJobPriority:(NSInteger)priority forElement:(NSString *)elementId;
/* A user task's or a start event's form. One that is not whole -- see
 * -[WFFormDefinition problem] -- fails -build:. */
- (instancetype)setForm:(WFFormDefinition *)form forElement:(NSString *)elementId;
/* Makes an activity already added -- a task, subprocess or call activity
 * -- multi-instance. */
- (instancetype)setMultiInstance:(WFMultiInstance *)multiInstance forElement:(NSString *)elementId;
/* A multi-instance activity's behavior, and the none or one behavior's
 * event: a throw event already added (nil for none), which becomes the
 * behavior's and is no longer a node of its own. */
- (instancetype)setMultiInstanceBehavior:(WFMultiInstanceBehavior)behavior
                                   event:(NSString *)eventId
                              forElement:(NSString *)elementId;
/* A complex behavior: when the condition holds, the throw event, already
 * added and then the behavior's alone, is thrown. */
- (instancetype)addComplexBehavior:(WFFeelExpression *)condition
                             event:(NSString *)eventId
                        forElement:(NSString *)elementId;
/* The same from FEEL text: cardinality or collection (the other nil),
 * and optionally the element variable and completion condition. Text
 * that is not FEEL fails -build:. */
- (instancetype)setMultiInstanceSequential:(BOOL)sequential
                           loopCardinality:(NSString *)loopCardinality
                                collection:(NSString *)collection
                           elementVariable:(NSString *)elementVariable
                       completionCondition:(NSString *)completionCondition
                                forElement:(NSString *)elementId;
/* Process-level settings. */
- (instancetype)setDefaultTaskPriority:(NSInteger)priority;
- (instancetype)setDefaultJobPriority:(NSInteger)priority;
- (instancetype)setHistoryTimeToLive:(NSInteger)days;
/* camunda:versionTag on the process. */
- (instancetype)setProcessVersionTag:(NSString *)versionTag;
/* What the process's collaboration says of it: the message flows from
 * its elements, and its conversations' correlation properties. */
- (instancetype)addMessageFlow:(WFMessageFlow *)flow;
- (instancetype)addCorrelationProperty:(WFCorrelationProperty *)property;
/* A data object (or property) of the process or subprocess being built. */
- (instancetype)addDataObject:(NSString *)name;
- (instancetype)setCandidateStarterUsers:(NSArray<NSString *> *)users groups:(NSArray<NSString *> *)groups;
/* Names a node or a sequence flow already added. */
- (instancetype)setName:(NSString *)name forElement:(NSString *)elementId;
- (instancetype)setBoundsFor:(NSString *)elementId
                           x:(double)x
                           y:(double)y
                       width:(double)width
                      height:(double)height;
/* A flow's edge in the diagram, as NSPoint values. Without them the
 * writer draws a straight edge between its nodes' centres. */
- (instancetype)setWaypoints:(NSArray<NSValue *> *)waypoints forFlow:(NSString *)flowId;

- (instancetype)connect:(NSString *)sourceId to:(NSString *)targetId;
- (instancetype)connect:(NSString *)sourceId
                     to:(NSString *)targetId
                 flowId:(NSString *)flowId;
- (instancetype)connect:(NSString *)sourceId
                     to:(NSString *)targetId
              condition:(id<WFCondition>)condition;
- (instancetype)connect:(NSString *)sourceId
                     to:(NSString *)targetId
                 flowId:(NSString *)flowId
              condition:(id<WFCondition>)condition;
/* A flow taken when the FEEL condition holds: "amount > 1000". A
 * condition that is not FEEL fails -build:. */
- (instancetype)connect:(NSString *)sourceId
                     to:(NSString *)targetId
                   when:(NSString *)condition;

- (WFProcessDefinition *)build:(NSError **)error;

@end
