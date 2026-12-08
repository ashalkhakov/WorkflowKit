#import "WFCommandContext.h"
#import "WFFlowElements.h"
#import "WFDelegation.h"

/*
 * What the behaviours of flow nodes ask of the command: the runtime
 * operations on the execution tree, its listeners, jobs and waits. The
 * behaviours decide what a node does; the command does it.
 */
@class WFCompensation;
@class WFCaseExecutionEntity;

@interface WFCommandContext ()

/* Keeps and runs the command's compensations, and cancels transactions. */
@property (nonatomic, readonly, strong) WFCompensation *compensation;

#pragma mark Paths

/* The scope execution's work is done: its host leaves the activity, or
 * the process instance ends. */
- (void)scopeEnded:(WFExecutionEntity *)scopeExecution;
/* The execution's activity's end listeners hear it was canceled. */
- (void)fireCanceledEndOf:(WFExecutionEntity *)execution;

/* The scope execution whose concurrent paths the execution is one of. */
- (WFExecutionEntity *)levelOf:(WFExecutionEntity *)execution;
/* The paths at that level: its concurrent children, or itself. */
- (NSArray<WFExecutionEntity *> *)pathsAt:(WFExecutionEntity *)level;
- (WFExecutionEntity *)newChildOf:(WFExecutionEntity *)parent concurrent:(BOOL)concurrent;
/* The one path left folds back into its scope execution. */
- (void)compact:(WFExecutionEntity *)level into:(WFExecutionEntity *)path;
- (void)endPath:(WFExecutionEntity *)execution;

#pragma mark Nodes and flows

- (WFFlowNode *)node:(NSString *)activityId of:(WFExecutionEntity *)execution;
- (WFProcessDefinition *)scopeOf:(NSString *)activityId execution:(WFExecutionEntity *)execution;
- (BOOL)condition:(WFSequenceFlow *)flow holdsFor:(WFExecutionEntity *)execution error:(NSError **)error;

#pragma mark Listeners, jobs and waits

/* NO, with the command failed, when a listener fails. */
- (BOOL)fire:(NSArray<WFListener *> *)listeners
       event:(WFListenerEvent)event
          on:(WFExecutionEntity *)execution
    activity:(NSString *)activityId
    canceled:(BOOL)canceled;
/* Waits on the path for the catch event's trigger. */
- (void)arm:(WFEvent *)event on:(WFExecutionEntity *)execution;
- (void)subscribe:(WFExecutionEntity *)execution
          message:(NSString *)messageName
         activity:(NSString *)activityId;
/* Whether a message started the instance with no start event, its
 * instantiating receive task to be done at once; answered once. */
- (BOOL)takeMessageStartOf:(NSString *)processInstanceId;
- (WFEventSubscriptionEntity *)subscribe:(WFExecutionEntity *)execution
                                    type:(NSString *)eventType
                                    name:(NSString *)eventName
                                activity:(NSString *)activityId;
/* What the path waits for at the node has come. */
- (void)event:(WFFlowNode *)node
  triggeredOn:(WFExecutionEntity *)execution
 subscription:(WFEventSubscriptionEntity *)subscription;

#pragma mark Events

- (void)leave:(WFFlowNode *)node execution:(WFExecutionEntity *)execution;
/* What came with an event set where it is; NO, with the command failed,
 * when it cannot be. */
- (BOOL)setPayload:(NSDictionary *)payload of:(WFFlowNode *)node on:(WFExecutionEntity *)execution;
/* A message or signal throw, or each part of a multiple one. */
- (void)throwParts:(WFEvent *)event execution:(WFExecutionEntity *)execution;
- (void)throwEscalation:(WFEvent *)event execution:(WFExecutionEntity *)execution;
- (void)terminate:(WFExecutionEntity *)execution;
/* The scope's work stops for an interrupting event subprocess. */
- (void)interruptScope:(WFExecutionEntity *)scopeExecution;
/* The path enters the node now, not after what is scheduled. */
- (void)enterNow:(WFFlowNode *)node execution:(WFExecutionEntity *)execution;
/* The event stops waiting on the execution. */
- (void)disarm:(NSString *)activityId on:(WFExecutionEntity *)execution;
- (void)boundary:(WFEvent *)boundary
         firedOn:(WFExecutionEntity *)inner
    subscription:(WFEventSubscriptionEntity *)subscription;
/* A new path beside what the scope execution holds, keeping the scope's
 * waits on the scope execution. */
- (WFExecutionEntity *)pathBeside:(WFExecutionEntity *)scopeExecution keeping:(NSSet *)scopeWaits;
- (NSSet *)scopeWaitsOf:(WFProcessDefinition *)scope;
/* The part of the definition whose flow runs directly in this scope
 * execution; nil for an activity's own scope. */
- (WFProcessDefinition *)definitionScopeOf:(WFExecutionEntity *)execution;

#pragma mark Activities

/* Runs the node's own behaviour on the path. */
- (void)execute:(WFFlowNode *)node scope:(WFProcessDefinition *)scope execution:(WFExecutionEntity *)execution;
/* The activity's boundary events wait on its scope execution. */
- (void)armBoundaryEventsOf:(WFFlowNode *)node scope:(WFProcessDefinition *)scope on:(WFExecutionEntity *)inner;
/* The node's input parameters set on the scope, from the outer
 * execution; NO, with the command failed, when one cannot be. */
- (BOOL)mapInputsOf:(WFFlowNode *)node from:(WFExecutionEntity *)outer into:(WFExecutionEntity *)scope;
- (BOOL)mapOutputsOf:(WFFlowNode *)node from:(WFExecutionEntity *)scope to:(WFExecutionEntity *)outer;
/* A process or subprocess starts in its scope execution: its data
 * objects become variables, its event subprocesses' starts wait. */
- (void)beginScope:(WFProcessDefinition *)scope on:(WFExecutionEntity *)execution;
/* The variables the node sees from the execution: its own parameters'
 * scope, then the execution's. */
- (NSDictionary *)variablesOf:(WFFlowNode *)node seenFrom:(WFExecutionEntity *)execution;

/* Everything in the subtree is about to be removed by an interruption:
 * its activity instances canceled, its tasks, incidents and jobs gone. */
- (void)cancelSubtree:(WFExecutionEntity *)root;

#pragma mark Jobs

/* An instance started at a start event, or at a part of a multiple one. */
- (WFExecutionEntity *)startProcessInstance:(WFProcessDefinition *)definition
                                businessKey:(NSString *)businessKey
                                  variables:(NSDictionary *)variables
                                 startEvent:(WFEvent *)startEvent
                                       part:(WFEvent *)part
                             superExecution:(WFExecutionEntity *)superExecution;
/* The part of a multiple start that has that trigger and name. */
- (WFEvent *)partOf:(WFEvent *)start trigger:(WFEventTrigger)trigger name:(NSString *)name;
/* The path leaves the node now, its asyncAfter done. */
- (void)leaveNow:(WFFlowNode *)node execution:(WFExecutionEntity *)execution;

#pragma mark Delegates and errors

- (NSDictionary *)fieldsOf:(WFDelegateReference *)reference execution:(WFExecutionEntity *)execution;
- (NSDictionary *)fieldsOf:(WFDelegateReference *)reference variables:(NSDictionary *)variables;
/* The delegate the reference names, made and invoked; NO, with the error,
 * when it fails or cannot be made. */
- (BOOL)call:(WFDelegateReference *)reference
    protocol:(Protocol *)protocol
      fields:(NSDictionary *)fields
       error:(NSError **)error
      invoke:(BOOL (^)(id delegate, NSError **error))invoke;
- (void)throwBpmnError:(NSString *)errorCode fromExecution:(WFExecutionEntity *)execution;
/* NO, with the command failed, when a task listener fails. */
- (BOOL)fireTaskListeners:(WFListenerEvent)event task:(WFTaskEntity *)row;

@end

/* A delegate's view of the execution it runs for. */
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
@property (nonatomic, strong) WFCaseExecutionEntity *caseExecution;
@property (nonatomic, readwrite, copy) NSString *caseInstanceId;
@property (nonatomic, readwrite, copy) NSString *caseExecutionId;
@property (nonatomic, readwrite, copy) NSString *caseDefinitionId;
@property (nonatomic, readwrite, copy) NSString *variableName;
- (instancetype)initWithCommand:(WFCommandContext *)command execution:(WFExecutionEntity *)execution;
/* On a case: the plan item's execution, the case instance's variables. */
- (instancetype)initWithCommand:(WFCommandContext *)command caseExecution:(WFCaseExecutionEntity *)execution;
@end
