#import "WFTypes.h"
#import "WFDelegation.h"
#import "WFForm.h"

@class WFFeelExpression;
@class WFEvent;
@class WFMultiInstance;
@class WFParameter;

@protocol WFFlowElement <NSObject>
@property (nonatomic, readonly, copy) NSString *elementId;
@property (nonatomic, readonly, copy) NSString *name;
@end

@interface WFFlowNode : NSObject <WFFlowElement>

@property (nonatomic, readonly, copy) NSString *elementId;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSArray<NSString *> *incomingFlowIds;
@property (nonatomic, readonly, copy) NSArray<NSString *> *outgoingFlowIds;
@property (nonatomic) double boundsX;
@property (nonatomic) double boundsY;
@property (nonatomic) double boundsWidth;
@property (nonatomic) double boundsHeight;
/* Transaction boundaries, as camunda:asyncBefore and camunda:asyncAfter:
 * the command stops before entering, or after leaving, the node, and a job
 * carries on from there. */
@property (nonatomic, readonly, getter=isAsyncBefore) BOOL asyncBefore;
@property (nonatomic, readonly, getter=isAsyncAfter) BOOL asyncAfter;
/* camunda:exclusive: whether the node's jobs run one after another with the
 * instance's other work. YES unless set otherwise. */
@property (nonatomic, readonly, getter=isExclusive) BOOL exclusive;
/* camunda:failedJobRetryTimeCycle: "R5/PT5M", or a list of ISO-8601
 * durations, one per retry. nil for the default of three attempts. */
@property (nonatomic, readonly, copy) NSString *retryTimeCycle;
/* camunda:taskPriority: an external task's priority, over the process's.
 * nil when not set. */
@property (nonatomic, readonly, strong) NSNumber *taskPriority;
/* camunda:jobPriority: the priority of its jobs (async continuations,
 * timers), over the process's. Due jobs run highest first. nil when not
 * set. */
@property (nonatomic, readonly, strong) NSNumber *jobPriority;
/* multiInstanceLoopCharacteristics: nil for an activity that runs once. */
@property (nonatomic, readonly, strong) WFMultiInstance *multiInstance;
/* isForCompensation: a compensation handler, run only when compensation
 * is thrown for the activity whose compensation boundary event names it.
 * It has no sequence flows. */
@property (nonatomic, readonly, getter=isForCompensation) BOOL forCompensation;
/* camunda:inputOutput on an activity. Inputs are evaluated where the path
 * arrives, before the activity starts, and become its local variables;
 * outputs are evaluated in the activity when it completes and set where
 * it is -- where each variable exists, else on the process instance. An
 * activity interrupted by a boundary event maps no outputs. */
@property (nonatomic, readonly, copy) NSArray<WFParameter *> *inputParameters;
@property (nonatomic, readonly, copy) NSArray<WFParameter *> *outputParameters;
/* The data stores it reads or writes, by name: BPMN's data store
 * references in its data associations. Its parameters' expressions see
 * each store's value under the store's name, and an output named for one
 * sets the store, which every instance shares and which outlives them. */
@property (nonatomic, readonly, copy) NSArray<NSString *> *dataStores;
/* camunda:executionListener: start and end listeners. */
@property (nonatomic, readonly, copy) NSArray<WFListener *> *executionListeners;
/* A user task's or a start event's form: camunda:formKey and
 * camunda:formData. nil for none. */
@property (nonatomic, readonly, strong) WFFormDefinition *form;

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name NS_DESIGNATED_INITIALIZER;

@end

/*
 * A multi-instance activity's loop: how many instances, one after
 * another or side by side, and when enough of them have finished.
 *
 * The instances run under a body that holds nrOfInstances,
 * nrOfActiveInstances and nrOfCompletedInstances; each instance has its
 * own loopCounter (from 0) and, over a collection, the element variable.
 * The completion condition is evaluated each time an instance finishes;
 * when it holds, the instances still running are canceled and the
 * activity is left. Boundary events on the activity are on the body.
 *
 * Its behavior says which events the body throws as an instance
 * completes, before the completion condition is asked: none, the
 * behavior event each time; one, the behavior event the first time;
 * complex, the event of each complex behavior whose condition holds
 * there; all (the default), none. An event is a signal, broadcast, a
 * message, thrown as a message throw event's, or an escalation, which
 * the activity's boundary events catch first. A signal or message
 * carries the event's inputs, else nrOfInstances, nrOfActiveInstances,
 * nrOfCompletedInstances and the completed instance's loopCounter.
 */
typedef NS_ENUM(NSInteger, WFMultiInstanceBehavior) {
	WFMultiInstanceBehaviorAll,
	WFMultiInstanceBehaviorNone,
	WFMultiInstanceBehaviorOne,
	WFMultiInstanceBehaviorComplex
};

/* complexBehaviorDefinition: the condition, over the body's variables
 * and the completed instance's loopCounter, and the event thrown when it
 * holds. */
@interface WFComplexBehavior : NSObject
@property (nonatomic, readonly, strong) WFFeelExpression *condition;
@property (nonatomic, readonly, strong) WFEvent *event;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithCondition:(WFFeelExpression *)condition event:(WFEvent *)event NS_DESIGNATED_INITIALIZER;
@end

@interface WFMultiInstance : NSObject
@property (nonatomic, readonly, getter=isSequential) BOOL sequential;
/* A whole number of instances; nil over a collection. */
@property (nonatomic, readonly, strong) WFFeelExpression *loopCardinality;
/* A list, one instance per item; nil for a cardinality. */
@property (nonatomic, readonly, strong) WFFeelExpression *collection;
/* The name each instance sees its item under; nil for none. */
@property (nonatomic, readonly, copy) NSString *elementVariable;
@property (nonatomic, readonly, strong) WFFeelExpression *completionCondition;
/* loopDataOutputRef and outputDataItem: each instance's value of the
 * output element goes into the list at its index, which is set where the
 * activity is as it completes; an instance that did not finish leaves
 * null. Both nil for none. */
@property (nonatomic, readonly, copy) NSString *outputCollection;
@property (nonatomic, readonly, copy) NSString *outputElement;
/* camunda:asyncBefore, asyncAfter and exclusive on the loop
 * characteristics: the body's, before it starts its instances and after
 * the last; the activity's own are each instance's. */
@property (nonatomic, readonly, getter=isAsyncBefore) BOOL asyncBefore;
@property (nonatomic, readonly, getter=isAsyncAfter) BOOL asyncAfter;
@property (nonatomic, readonly, getter=isExclusive) BOOL exclusive;
@property (nonatomic, readonly) WFMultiInstanceBehavior behavior;
/* The none or one behavior's event (noneBehaviorEventRef or
 * oneBehaviorEventRef); nil for none. */
@property (nonatomic, readonly, strong) WFEvent *behaviorEvent;
@property (nonatomic, readonly, copy) NSArray<WFComplexBehavior *> *complexBehaviors;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initSequential:(BOOL)sequential
               loopCardinality:(WFFeelExpression *)loopCardinality
                    collection:(WFFeelExpression *)collection
               elementVariable:(NSString *)elementVariable
           completionCondition:(WFFeelExpression *)completionCondition;
- (instancetype)initSequential:(BOOL)sequential
               loopCardinality:(WFFeelExpression *)loopCardinality
                    collection:(WFFeelExpression *)collection
               elementVariable:(NSString *)elementVariable
           completionCondition:(WFFeelExpression *)completionCondition
              outputCollection:(NSString *)outputCollection
                 outputElement:(NSString *)outputElement
                   asyncBefore:(BOOL)asyncBefore
                    asyncAfter:(BOOL)asyncAfter
                     exclusive:(BOOL)exclusive NS_DESIGNATED_INITIALIZER;
@end

/*
 * standardLoopCharacteristics: the activity runs again, one run after
 * another, while the loop condition holds -- tested after each run, and
 * before the first too when testBefore -- and at most loopMaximum times.
 * It runs as a sequential multi-instance activity does, under a body that
 * holds nrOfCompletedInstances and nrOfActiveInstances and carries the
 * boundary events, each run with its loopCounter; it has no cardinality,
 * collection or completion condition of its own.
 */
@interface WFStandardLoop : WFMultiInstance
/* Whether to run again; nil to run loopMaximum times. Evaluated where
 * the body is, which sees what the runs set outside themselves. */
@property (nonatomic, readonly, strong) WFFeelExpression *loopCondition;
@property (nonatomic, readonly, getter=isTestBefore) BOOL testBefore;
/* The most runs; nil for no limit but the condition. */
@property (nonatomic, readonly, strong) NSNumber *loopMaximum;
- (instancetype)initSequential:(BOOL)sequential
               loopCardinality:(WFFeelExpression *)loopCardinality
                    collection:(WFFeelExpression *)collection
               elementVariable:(NSString *)elementVariable
           completionCondition:(WFFeelExpression *)completionCondition
              outputCollection:(NSString *)outputCollection
                 outputElement:(NSString *)outputElement
                   asyncBefore:(BOOL)asyncBefore
                    asyncAfter:(BOOL)asyncAfter
                     exclusive:(BOOL)exclusive NS_UNAVAILABLE;
- (instancetype)initWithCondition:(WFFeelExpression *)loopCondition
                       testBefore:(BOOL)testBefore
                          maximum:(NSNumber *)loopMaximum NS_DESIGNATED_INITIALIZER;
@end

typedef NS_ENUM(NSInteger, WFTimerKind) {
	/* timeDate: at a date and time. */
	WFTimerKindDate = 0,
	/* timeDuration: that long after the timer is armed. */
	WFTimerKindDuration,
	/* timeCycle: R3/PT10M, R/PT1H (forever), R2/2024-01-01T09:00:00Z/P1D. */
	WFTimerKindCycle
};

/*
 * When a timer event fires: a date, a duration or a cycle, as an
 * expression evaluated over the variables when the timer is armed -- often
 * a literal, @"PT5M" or "R3/PT10M". A date and time is an NSDate or its
 * ISO-8601 text, a duration a FEEL duration or its text, a cycle its text.
 * A cycle repeats on a timer start event, a non-interrupting boundary
 * event and a non-interrupting event subprocess; elsewhere a timer fires
 * once.
 */
@interface WFTimer : NSObject
@property (nonatomic, readonly) WFTimerKind kind;
@property (nonatomic, readonly, strong) WFFeelExpression *expression;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithKind:(WFTimerKind)kind
                  expression:(WFFeelExpression *)expression NS_DESIGNATED_INITIALIZER;
/* A fixed duration. */
+ (instancetype)duration:(NSTimeInterval)seconds;
/* ISO-8601 text of that kind -- a date and time, a duration (weeks
 * included), or a cycle -- as a literal; nil when it is not one. */
+ (instancetype)timerWithKind:(WFTimerKind)kind text:(NSString *)text;
@end

/*
 * When a conditional event fires: when its condition holds over the
 * variables visible where it waits. It is evaluated as the event starts to
 * wait and again after each change to a variable it sees -- only to that
 * variable, and only on those kinds of change, when they are given.
 */
@interface WFEventCondition : NSObject
@property (nonatomic, readonly, strong) WFFeelExpression *expression;
/* camunda:variableName: nil for any variable. */
@property (nonatomic, readonly, copy) NSString *variableName;
/* camunda:variableEvents: "create", "update" or "delete"; nil for any
 * change. */
@property (nonatomic, readonly, copy) NSArray<NSString *> *variableEvents;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithExpression:(WFFeelExpression *)expression
                      variableName:(NSString *)variableName
                    variableEvents:(NSArray<NSString *> *)variableEvents NS_DESIGNATED_INITIALIZER;
@end

@interface WFEvent : WFFlowNode
@property (nonatomic, readonly) WFEventKind kind;
@property (nonatomic, readonly) WFEventTrigger trigger;
/* The message's name for a message event, the signal's for a signal
 * event. */
@property (nonatomic, readonly, copy) NSString *messageName;
@property (nonatomic, readonly, copy) NSString *signalName;
/* A timer event's timer; nil for other events. */
@property (nonatomic, readonly, strong) WFTimer *timer;
/* A link event's name: a throw goes on at the catch of that name. */
@property (nonatomic, readonly, copy) NSString *linkName;
/* A conditional event's condition; nil for other events. */
@property (nonatomic, readonly, strong) WFEventCondition *condition;
/* An escalation event's escalationCode; nil (or "*") on a catch catches
 * any. */
@property (nonatomic, readonly, copy) NSString *escalationCode;
/* A compensation throw's activityRef: the activity to compensate; nil
 * for every completed one in the scope. */
@property (nonatomic, readonly, copy) NSString *activityRef;
/* A compensation throw's waitForCompletion: whether it waits for the
 * handlers it runs (the default), or goes on as they run beside it. */
@property (nonatomic, readonly) BOOL waitsForCompletion;
/* A compensation boundary event's handler, the activity its association
 * points at. */
@property (nonatomic, readonly, copy) NSString *compensationHandlerId;
/* camunda:errorCodeVariable, camunda:escalationCodeVariable: where a
 * catching error or escalation event puts the code it caught. */
@property (nonatomic, readonly, copy) NSString *codeVariable;
/* camunda:initiator on a process's start event: the variable that holds
 * the user id of who started the instance, when it was started with an
 * identity (-[WFRuntimeService startProcessInstanceByKey:...identity:...]). */
@property (nonatomic, readonly, copy) NSString *initiatorVariable;
@property (nonatomic, readonly, copy) NSString *attachedToId;
@property (nonatomic, readonly, copy) NSString *errorRef;
/* A boundary event's cancelActivity, or an event subprocess's start
 * event's isInterrupting. */
@property (nonatomic, readonly, getter=isInterrupting) BOOL interrupting;
/* A multiple event's definitions, each an event of one trigger with the
 * event's id, kind and host; nil for an event of one trigger. */
@property (nonatomic, readonly, copy) NSArray<WFEvent *> *parts;
/* parallelMultiple="true": a multiple catch event fires once every part
 * has. */
@property (nonatomic, readonly, getter=isParallelMultiple) BOOL parallelMultiple;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name
                             kind:(WFEventKind)kind
                          trigger:(WFEventTrigger)trigger
                      messageName:(NSString *)messageName
                            timer:(WFTimer *)timer
                     attachedToId:(NSString *)attachedToId
                         errorRef:(NSString *)errorRef
                     interrupting:(BOOL)interrupting NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name
                             kind:(WFEventKind)kind;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name NS_UNAVAILABLE;
@end

/* Which version of the called process a call activity starts, as
 * camunda:calledElementBinding, and of the decision a business rule task
 * evaluates, as camunda:decisionRefBinding. */
typedef NS_ENUM(NSInteger, WFCalledElementBinding) {
	/* The latest version deployed when the activity is entered. */
	WFCalledElementBindingLatest = 0,
	/* The version deployed together with the calling process. */
	WFCalledElementBindingDeployment,
	/* The version camunda:calledElementVersion names. */
	WFCalledElementBindingVersion,
	/* The latest version carrying the version tag
	 * camunda:calledElementVersionTag (camunda:decisionRefVersionTag)
	 * names: camunda:versionTag on the process, or on the decision. */
	WFCalledElementBindingVersionTag
};

/* What of a decision's result a business rule task keeps, as
 * camunda:mapDecisionResult. */
typedef NS_ENUM(NSInteger, WFDecisionResultMapping) {
	/* Every result, a list of dictionaries of outputs. */
	WFDecisionResultMappingResultList = 0,
	/* The only result's only output; it is an error to have more. */
	WFDecisionResultMappingSingleEntry,
	/* The only result, a dictionary of outputs. */
	WFDecisionResultMappingSingleResult,
	/* The only output of every result, a list. */
	WFDecisionResultMappingCollectEntries
};

@interface WFTask : WFFlowNode
@property (nonatomic, readonly) WFTaskKind kind;
/* The topic a service, send or business rule task's external task has,
 * and the action a script task runs. */
@property (nonatomic, readonly, copy) NSString *actionKey;
/* The message a receive task waits for (the actionKey it was made with),
 * or a send task sends. */
@property (nonatomic, readonly, copy) NSString *messageName;
/* instantiate="true": the receive task, with no incoming flow, is where
 * its process starts, in place of a start event. Its message starts an
 * instance, which begins with the task done; an instance started
 * otherwise -- by key, or by a call activity -- waits there for it. */
@property (nonatomic, readonly, getter=isInstantiate) BOOL instantiate;
/* A service, send or business rule task's code: camunda:class or
 * camunda:delegateExpression; nil for an external task. */
@property (nonatomic, readonly, strong) WFDelegateReference *delegate;
/* camunda:taskListener on a user task. */
@property (nonatomic, readonly, copy) NSArray<WFListener *> *taskListeners;
/* A business rule task's decision, camunda:decisionRef, which version
 * of it, and where its result goes: camunda:resultVariable, set as the
 * mapping has it, or nowhere when nil. A business rule task without a
 * decision is an external task. */
@property (nonatomic, readonly, copy) NSString *decisionRef;
/* camunda:decisionRef given as an expression, ${key} or =FEEL: evaluated
 * over the variables as the task is entered, to the decision's key. When
 * set, decisionRef is nil. */
@property (nonatomic, readonly, strong) WFFeelExpression *decisionRefExpression;
@property (nonatomic, readonly) WFCalledElementBinding decisionBinding;
/* For WFCalledElementBindingVersion; 0 otherwise. */
@property (nonatomic, readonly) NSInteger decisionVersion;
/* For WFCalledElementBindingVersionTag; nil otherwise. */
@property (nonatomic, readonly, copy) NSString *decisionVersionTag;
/* camunda:decisionRefTenantId: the tenant whose decision is evaluated,
 * literal text, or an expression whose value is a tenant id or null (no
 * tenant). Neither set: the process's own tenant's, else a shared one. */
@property (nonatomic, readonly, copy) NSString *decisionRefTenantId;
@property (nonatomic, readonly, strong) WFFeelExpression *decisionRefTenantIdExpression;
@property (nonatomic, readonly, copy) NSString *resultVariable;
@property (nonatomic, readonly) WFDecisionResultMapping mapDecisionResult;
/* A user task's assignee when it is literal text; nil when it is computed
 * or not set. */
@property (nonatomic, readonly, copy) NSString *assignee;
/* A user task's assignment, each evaluated over the variables when the
 * task is created; nil when not set. camunda:assignee (a user),
 * candidateUsers and candidateGroups (a list, or text separated by
 * commas), dueDate and followUpDate (a date and time, a date, or its
 * text), priority (a whole number; 50 when not set). */
@property (nonatomic, readonly, strong) WFFeelExpression *assigneeExpression;
@property (nonatomic, readonly, strong) WFFeelExpression *candidateUsers;
@property (nonatomic, readonly, strong) WFFeelExpression *candidateGroups;
@property (nonatomic, readonly, strong) WFFeelExpression *dueDate;
@property (nonatomic, readonly, strong) WFFeelExpression *followUpDate;
@property (nonatomic, readonly, strong) WFFeelExpression *priority;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name
                             kind:(WFTaskKind)kind
                        actionKey:(NSString *)actionKey
                         assignee:(NSString *)assignee NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name NS_UNAVAILABLE;
@end

@interface WFGateway : WFFlowNode
@property (nonatomic, readonly) WFGatewayKind kind;
@property (nonatomic, readonly, copy) NSString *defaultFlowId;
/*
 * A complex gateway's activationCondition, as BPMN gives it. Waiting for
 * start, the gateway evaluates it as a token arrives, seeing
 * activationCount, the tokens waiting on its incoming flows, and
 * activationCounts, how many on each, by flow id; when it holds, the
 * gateway takes one token from each incoming flow that has one and sends
 * tokens out as an inclusive gateway does -- every flow whose condition
 * holds, else the default, else the command fails. It then waits to
 * reset: for a token on each flow that gave none, unless, as for an
 * inclusive join, none can come. Resetting, it takes those tokens and
 * evaluates the conditions again; none holding and no default, it sends
 * nothing. Conditions see waitingForStart, true as it activates and
 * false as it resets; a flow without one is taken as it activates only.
 * nil for a gateway with one incoming flow, which activates on each
 * token.
 */
@property (nonatomic, readonly, strong) WFFeelExpression *activationCondition;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name
                             kind:(WFGatewayKind)kind
                    defaultFlowId:(NSString *)defaultFlowId NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name NS_UNAVAILABLE;
@end

@class WFProcessDefinition;

@interface WFSubProcess : WFFlowNode
@property (nonatomic, readonly, strong) WFProcessDefinition *innerDefinition;
/* An event subprocess (triggeredByEvent): no flows in or out; its start
 * event -- message, timer, signal or error -- starts it while the scope
 * around it is active, interrupting that scope or running beside it. */
@property (nonatomic, readonly, getter=isTriggeredByEvent) BOOL triggeredByEvent;
/* A transaction subprocess: one a cancel end event inside it cancels,
 * compensating what it completed before it leaves through its cancel
 * boundary event. */
@property (nonatomic, readonly, getter=isTransaction) BOOL transaction;
/*
 * An ad-hoc subprocess: no start or end events, and its activities run
 * when they are started (-[WFRuntimeService startActivity:inAdHocSubProcess:
 * variables:error:]) -- those with no incoming flow, any number of times,
 * one at a time when it is sequential -- and its flows lead on from
 * them. An intermediate catch event with no incoming flow waits while it
 * is active and goes on from each time it fires. After each path in it
 * ends, the completion condition is asked over its variables: when it
 * holds (or it is told to complete), it completes, the paths still in it
 * canceled when cancelRemainingInstances says so, else once they have
 * ended. Without a condition it completes only when told to.
 */
@property (nonatomic, readonly, getter=isAdHoc) BOOL adHoc;
@property (nonatomic, readonly, getter=isSequential) BOOL sequential;
@property (nonatomic, readonly) BOOL cancelRemainingInstances;
@property (nonatomic, readonly, strong) WFFeelExpression *completionCondition;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name
                 innerDefinition:(WFProcessDefinition *)innerDefinition NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name NS_UNAVAILABLE;
@end

/* One input or output parameter: a name and the expression its value
 * comes from; nil for null. */
@interface WFParameter : NSObject
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, strong) WFFeelExpression *expression;
+ (instancetype)parameter:(NSString *)name expression:(WFFeelExpression *)expression;
- (instancetype)init NS_UNAVAILABLE;
@end

/* One camunda:in or camunda:out of a call activity: a variable copied to
 * another name, an expression's value, every variable, or the business
 * key. */
@interface WFVariableMapping : NSObject
/* nil for an expression, all variables or the business key. */
@property (nonatomic, readonly, copy) NSString *source;
/* camunda:sourceExpression: evaluated over the variables of the side it
 * maps from -- the calling path's for an input, the called instance's for
 * an output -- its value set as target. */
@property (nonatomic, readonly, strong) WFFeelExpression *sourceExpression;
@property (nonatomic, readonly, copy) NSString *target;
/* local="true": an input reads only the call activity's own variables
 * (its input parameters'), not those of the scopes around it; an output
 * is set as a variable of the call activity's own, for its output
 * parameters to read, not where it is visible. */
@property (nonatomic, readonly, getter=isLocal) BOOL local;
/* variables="all": every variable, under its own name. */
@property (nonatomic, readonly, getter=isAllVariables) BOOL allVariables;
/* businessKey="#{execution.processBusinessKey}": the calling instance's
 * business key becomes the called one's. Inputs only. */
@property (nonatomic, readonly, getter=isBusinessKey) BOOL businessKey;
+ (instancetype)mappingFrom:(NSString *)source to:(NSString *)target;
+ (instancetype)mappingFromExpression:(WFFeelExpression *)expression to:(NSString *)target;
+ (instancetype)allVariables;
+ (instancetype)businessKey;
/* The same mapping, local="true". Not for the business key. */
- (instancetype)localMapping;
- (instancetype)init NS_UNAVAILABLE;
@end

/*
 * Starts an instance of another process and waits for it to end. The
 * inputs are evaluated against the variables visible at the activity and
 * become the called instance's; when it ends, the outputs are evaluated
 * against its variables and set as the process's (where they exist, else
 * on the process instance).
 */
@interface WFCallActivity : WFFlowNode
/* The called process's key; nil when it is an expression. */
@property (nonatomic, readonly, copy) NSString *calledElement;
/* camunda:caseRef: calledElement is the key of a case, of which the
 * activity creates an instance and waits for it to complete. Its binding
 * is camunda:caseBinding (no versionTag), its tenant camunda:caseTenantId;
 * inputs and outputs map the case instance's variables. */
@property (nonatomic, readonly) BOOL callsCase;
/* calledElement given as an expression, ${key} or =FEEL: evaluated over
 * the variables as the activity is entered, to the called process's key. */
@property (nonatomic, readonly, strong) WFFeelExpression *calledElementExpression;
@property (nonatomic, readonly) WFCalledElementBinding binding;
/* For WFCalledElementBindingVersion; 0 otherwise. */
@property (nonatomic, readonly) NSInteger calledElementVersion;
/* For WFCalledElementBindingVersionTag; nil otherwise. */
@property (nonatomic, readonly, copy) NSString *calledElementVersionTag;
/* camunda:calledElementTenantId: the tenant whose process is called, as
 * decisionRefTenantId picks a decision's. */
@property (nonatomic, readonly, copy) NSString *calledElementTenantId;
@property (nonatomic, readonly, strong) WFFeelExpression *calledElementTenantIdExpression;
@property (nonatomic, readonly, copy) NSArray<WFVariableMapping *> *inputs;
@property (nonatomic, readonly, copy) NSArray<WFVariableMapping *> *outputs;
/* camunda:variableMappingClass or camunda:variableMappingDelegateExpression:
 * a WFVariableMappingDelegate that adds to what the inputs pass in and to
 * what the outputs bring back (WFDelegation.h). */
@property (nonatomic, readonly, strong) WFDelegateReference *variableMapping;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name
                    calledElement:(NSString *)calledElement NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name NS_UNAVAILABLE;
@end

@interface WFSequenceFlow : NSObject <WFFlowElement>

@property (nonatomic, readonly, copy) NSString *elementId;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *sourceId;
@property (nonatomic, readonly, copy) NSString *targetId;
@property (nonatomic, readonly, strong) id condition;
@property (nonatomic, readonly, getter=isDefaultFlow) BOOL defaultFlow;
/* camunda:executionListener: take listeners. */
@property (nonatomic, readonly, copy) NSArray<WFListener *> *listeners;
/* Its edge's route in the diagram, the BPMN DI di:waypoints as NSPoint
 * values, first to last; empty when it has none. */
@property (nonatomic, readonly, copy) NSArray<NSValue *> *waypoints;

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithElementId:(NSString *)elementId
                             name:(NSString *)name
                         sourceId:(NSString *)sourceId
                         targetId:(NSString *)targetId
                        condition:(id)condition
                      defaultFlow:(BOOL)defaultFlow NS_DESIGNATED_INITIALIZER;

@end

/*
 * A message flow of a collaboration from an element of the process (a
 * message throw or end event, or a send task) to another process of the
 * same file: as the element sends its message, the engine correlates it
 * to the target in the same command. The target is a message catch,
 * boundary or start event or a receive task, or, for a pool, the
 * process's message start.
 */
@interface WFMessageFlow : NSObject
@property (nonatomic, readonly, copy) NSString *flowId;
@property (nonatomic, readonly, copy) NSString *sourceId;
@property (nonatomic, readonly, copy) NSString *targetProcessKey;
/* nil: the target process's pool. */
@property (nonatomic, readonly, copy) NSString *targetId;
/* The flow's messageRef; nil, the message its source sends. */
@property (nonatomic, readonly, copy) NSString *messageName;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithId:(NSString *)flowId
                    source:(NSString *)sourceId
             targetProcess:(NSString *)targetProcessKey
                    target:(NSString *)targetId
                   message:(NSString *)messageName NS_DESIGNATED_INITIALIZER;
@end

/*
 * A correlation property of the conversations a process takes part in,
 * and how each message gives it: its correlationPropertyRetrievalExpression's
 * messagePath, evaluated over what the message carries. In an instance
 * the property is the root variable of its name, set the first time the
 * instance sends or receives a message that gives it; a message reaches
 * an instance whose variables are what the message gives.
 */
@interface WFCorrelationProperty : NSObject
@property (nonatomic, readonly, copy) NSString *name;
/* By message name. */
@property (nonatomic, readonly, copy) NSDictionary<NSString *, WFFeelExpression *> *retrievals;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithName:(NSString *)name
                  retrievals:(NSDictionary<NSString *, WFFeelExpression *> *)retrievals NS_DESIGNATED_INITIALIZER;
/* What the message gives the property: nil when the message has no
 * retrieval for it, or it evaluates to null. */
- (id)valueOfMessage:(NSString *)messageName payload:(NSDictionary *)payload;
@end

