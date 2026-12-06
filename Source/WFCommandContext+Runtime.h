#import "WFCommandContext.h"
#import "WFFlowElements.h"
#import "WFDelegation.h"

/*
 * What the behaviours of flow nodes ask of the command: the runtime
 * operations on the execution tree, its listeners, jobs and waits. The
 * behaviours decide what a node does; the command does it.
 */
@interface WFCommandContext ()

#pragma mark Paths

/* The scope execution whose concurrent paths the execution is one of. */
- (WFExecutionEntity *)levelOf:(WFExecutionEntity *)execution;
/* The paths at that level: its concurrent children, or itself. */
- (NSArray<WFExecutionEntity *> *)pathsAt:(WFExecutionEntity *)level;
- (WFExecutionEntity *)newChildOf:(WFExecutionEntity *)parent concurrent:(BOOL)concurrent;
/* The one path left folds back into its scope execution. */
- (void)compact:(WFExecutionEntity *)level into:(WFExecutionEntity *)path;
/* The ad-hoc subprocess whose inner scope the execution is, if any. */
- (WFSubProcess *)adHocOf:(WFExecutionEntity *)execution;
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
- (WFJobEntity *)job:(NSString *)type
          execution:(WFExecutionEntity *)execution
               node:(WFFlowNode *)node
                due:(NSDate *)due;
/* Waits on the path for the catch event's trigger. */
- (void)arm:(WFEvent *)event on:(WFExecutionEntity *)execution;
- (void)subscribe:(WFExecutionEntity *)execution
          message:(NSString *)messageName
         activity:(NSString *)activityId;
/* Whether a message started the instance with no start event, its
 * instantiating receive task to be done at once; answered once. */
- (BOOL)takeMessageStartOf:(NSString *)processInstanceId;

#pragma mark Delegates and errors

- (NSDictionary *)fieldsOf:(WFDelegateReference *)reference execution:(WFExecutionEntity *)execution;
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
- (instancetype)initWithCommand:(WFCommandContext *)command execution:(WFExecutionEntity *)execution;
@end
