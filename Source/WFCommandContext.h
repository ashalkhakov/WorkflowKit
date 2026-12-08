#import <CoreData/CoreData.h>
#import "WFTypes.h"
#import "WFStore.h"
#import "WFHistoryService.h"
#import "WFHistoryRecorder.h"
#import "WFConditionWatcher.h"
#import "WFJobScheduler.h"
#import "WFMessageCorrelation.h"

@class WFProcessEngine;
@class WFCaseRuntime;
@protocol WFSpan;
@class WFProcessDefinition;
@class WFEvent;
@class WFFlowNode;
@class WFSequenceFlow;
@class WFSubProcess;
@class WFExecutionEntity;
@class WFEventSubscriptionEntity;
@class WFJobEntity;

/*
 * One command: a Core Data context of its own, the agenda of operations
 * that advance executions, and what to do once the command has committed.
 *
 * -execute:error: runs the body, then the agenda until it is empty -- at
 * which point every path is at a wait state or has ended -- then saves.
 * Anything that fails rolls the whole command back; nothing it scheduled
 * after commit happens.
 */
@class WFDecisionDefinition;
@class WFTaskEntity;
@class WFDecisionResult;
@class WFVariableEntity;
@class WFTask;
@class WFCallActivity;
@class WFCaseDefinition;
@class WFCaseExecutionEntity;

@interface WFCommandContext : NSObject

@property (nonatomic, readonly, weak) WFProcessEngine *engine;
@property (nonatomic, readonly, strong) NSManagedObjectContext *context;
/* The command's span, when the engine traces: what it worked on goes in
 * its attributes. */
@property (nonatomic, strong) id<WFSpan> span;
/* Writes the command's history: everything that happens is told to it. */
@property (nonatomic, readonly, strong) WFHistoryRecorder *history;
/* Watches the variables conditional events see. */
@property (nonatomic, readonly, strong) WFConditionWatcher *conditions;
/* Finds who a message reaches, delivers and sends it. */
@property (nonatomic, readonly, strong) WFMessageCorrelation *messages;
/* Makes and runs the command's jobs. */
@property (nonatomic, readonly, strong) WFJobScheduler *jobs;
/* Runs the command's cases. */
@property (nonatomic, readonly, strong) WFCaseRuntime *cases;

- (instancetype)initWithEngine:(WFProcessEngine *)engine;

- (BOOL)execute:(BOOL (^)(WFCommandContext *command, NSError **error))body
          error:(NSError **)error;

/* Fails the command: the agenda stops and nothing is saved. */
- (void)fail:(NSError *)error;
/* Runs on the calling thread after a successful save, in order. */
- (void)afterCommit:(void (^)(void))block;

+ (NSString *)newId;
/* Whether the engine can store the value as a variable. */
+ (BOOL)isStorableValue:(id)value;
+ (BOOL)areStorableVariables:(NSDictionary *)variables error:(NSError **)error;

- (NSArray *)fetch:(NSString *)entity
         predicate:(NSPredicate *)predicate
              sort:(NSArray *)sort
             limit:(NSUInteger)limit;
- (id)insert:(NSString *)entity;
- (WFProcessDefinition *)definitionForExecution:(WFExecutionEntity *)execution;

/* The runtime operations commands are made of. */
/* An instance the message starts: at its message start event, or a
 * multiple one, or with its instantiating receive task done. */
- (WFExecutionEntity *)startProcessInstance:(WFProcessDefinition *)definition
                                businessKey:(NSString *)businessKey
                                  onMessage:(NSString *)messageName
                                  variables:(NSDictionary *)variables;
/* The process key of the instance the subscription is on, when it waits
 * there at its parallel multiple start event for that part; else nil. A
 * part an instance waits for goes to it, not to a new instance. */
- (NSString *)processWaitingToStartOn:(WFEventSubscriptionEntity *)subscription;
- (WFExecutionEntity *)startProcessInstance:(WFProcessDefinition *)definition
                                businessKey:(NSString *)businessKey
                                  variables:(NSDictionary *)variables
                                 startEvent:(WFEvent *)startEvent;
/* The execution's wait state is over (its user or external task is done):
 * it leaves the activity. */
- (void)completeActivity:(WFExecutionEntity *)execution;
/* A BPMN error with that code, raised at the execution's activity. */
- (void)throwBpmnError:(NSString *)errorCode fromExecution:(WFExecutionEntity *)execution;
- (void)deliverSubscription:(WFEventSubscriptionEntity *)subscription
                  variables:(NSDictionary *)variables;
/* Delivers the signal to every path waiting for it and starts every
 * process whose start event it is -- or, with processInstanceId, only to
 * that instance's paths; with tenants (WFTenantPredicate's), only to
 * theirs. Answers how many it reached. */
- (NSUInteger)broadcastSignal:(NSString *)signalName
                    variables:(NSDictionary *)variables
            processInstanceId:(NSString *)processInstanceId
                      tenants:(NSArray *)tenants;
/* The tenants what an instance throws reaches: its own and the shared
 * ones; every one from an instance of no tenant (nil). */
- (NSArray *)tenantsReachedFrom:(WFExecutionEntity *)execution;
/* The tenant of a process instance, running or in history. */
- (NSString *)tenantOfInstance:(NSString *)processInstanceId;
/* Suspension, of an instance with the instances it called, or of a
 * definition (its timer start too) and, optionally, its instances. */
- (BOOL)isDefinitionSuspended:(NSString *)definitionId;
- (void)setSuspended:(BOOL)suspended processInstance:(NSString *)processInstanceId;
- (void)setSuspended:(BOOL)suspended definition:(NSString *)definitionId includeInstances:(BOOL)instances;
- (void)deleteProcessInstance:(WFExecutionEntity *)root reason:(NSString *)reason;
/* What a modification asks of the command. */
/* Runs the operation once the current one is done. */
- (void)schedule:(void (^)(void))operation;
/* Runs what is scheduled until nothing is. */
- (void)runAgenda;
- (void)enter:(WFFlowNode *)node execution:(WFExecutionEntity *)execution;
- (void)take:(NSArray<WFSequenceFlow *> *)flows
       scope:(WFProcessDefinition *)scope
   execution:(WFExecutionEntity *)execution;
/* Somewhere new to start in the scope: the scope execution itself when it
 * holds nothing, else a path beside what it holds. */
- (WFExecutionEntity *)newPathIn:(WFExecutionEntity *)scopeExecution;
/* A subprocess instance opened without its start event, on the path: its
 * inner scope, empty, answered for work to start in. */
- (WFExecutionEntity *)openScope:(WFSubProcess *)container on:(WFExecutionEntity *)path;
/* NO, with the command failed, when the instance has no such activity
 * instance. */
- (BOOL)cancelActivityInstance:(NSString *)activityInstanceId under:(WFExecutionEntity *)root;
/* An ad-hoc subprocess instance, by its activity instance id: what can
 * start in it, starting one, completing it. nil or NO with the command
 * failed. */
- (NSArray<NSString *> *)enabledActivitiesInAdHocSubProcess:(NSString *)activityInstanceId;
- (BOOL)startActivity:(NSString *)activityId
    inAdHocSubProcess:(NSString *)activityInstanceId
            variables:(NSDictionary *)variables;
- (BOOL)completeAdHocSubProcess:(NSString *)activityInstanceId;
/* What a migration asks of the command. */
/* Boundary events and event subprocesses the target has and the
 * executions do not wait on yet: armed where they run. */
- (void)armWhatTheTargetAdds:(NSArray<WFExecutionEntity *> *)executions target:(WFProcessDefinition *)target;
/* The activity instance tree: nested dictionaries of activityInstanceId,
 * activityId and children, the process instance at the root. */
- (NSDictionary *)activityInstanceTreeOf:(WFExecutionEntity *)root;
/* A job or external task that ran out of retries. */
- (void)raiseIncident:(NSString *)type
        configuration:(NSString *)configuration
              message:(NSString *)message
           activityId:(NSString *)activityId
    processInstanceId:(NSString *)processInstanceId
            execution:(WFExecutionEntity *)execution;
- (void)resolveIncidentsFor:(NSString *)configuration;

/* Variables visible from the execution: its scope chain, nearest first. */
/* Evaluates the decision over the variables, recording it at history
 * level full; nil, with the command failed, when it cannot be. The
 * execution is the business rule task's, nil for the decision service. */
- (WFDecisionResult *)evaluateDecision:(WFDecisionDefinition *)decision
                             variables:(NSDictionary *)variables
                             execution:(WFExecutionEntity *)execution;
/* A user task's assignment and completion listeners; NO, with the
 * command failed, when one fails. */
- (BOOL)taskAssigned:(WFTaskEntity *)row;
- (BOOL)taskCompleting:(WFTaskEntity *)row;
- (BOOL)setLocal:(NSString *)name value:(id)value on:(WFExecutionEntity *)execution;
- (NSDictionary *)visibleVariables:(WFExecutionEntity *)execution;
/* Each one where it exists in the scope chain, else on the process
 * instance. NO, with the command failed, for a value that cannot be
 * stored. */
- (BOOL)setVariables:(NSDictionary *)variables from:(WFExecutionEntity *)execution;
/* Removes the execution's own variables of those names; others are left. */
- (void)removeVariables:(NSArray<NSString *> *)names from:(WFExecutionEntity *)execution;

/* What the case commands share with the process's. */
- (BOOL)failed;
- (void)remove:(NSManagedObject *)object;
/* A user task's assignment, over the variables where its row is. */
- (BOOL)assign:(WFTask *)task to:(WFTaskEntity *)row;
/* What a call activity calls: a process, or a case. */
- (id)calledDefinition:(WFCallActivity *)call
             variables:(NSDictionary *)variables
                tenant:(NSString *)own
          deploymentId:(NSString *)deploymentId;
- (WFExecutionEntity *)startProcessInstance:(WFProcessDefinition *)definition
                                businessKey:(NSString *)businessKey
                                  variables:(NSDictionary *)variables
                                 startEvent:(WFEvent *)startEvent
                             superExecution:(WFExecutionEntity *)superExecution;
/* A business rule task's decision. */
- (WFDecisionDefinition *)decisionOf:(WFTask *)task
                           variables:(NSDictionary *)variables
                              tenant:(NSString *)own
                        deploymentId:(NSString *)deploymentId;

@end
