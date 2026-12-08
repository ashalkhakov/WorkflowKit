#import "WFProcessEngine.h"

@class WFCommandContext;
@class WFStore;
@class WFIdentity;
@class WFProcessDefinition;
@class WFExecutionEntity;
@class WFTaskEntity;
@class WFHistoricProcessInstanceEntity;

/* What commands tell the engine after they commit, and how services run
 * commands. */
@interface WFProcessEngine (WFInternal)
/* A command a service method runs, named for it (pass _cmd and self): its
 * span's name. */
- (BOOL)wf_runCommand:(SEL)method of:(id)owner
                 body:(BOOL (^)(WFCommandContext *command, NSError **error))body
                error:(NSError **)error;
/* A command under a name of its own, with these attributes; untraced with
 * a nil name. */
- (BOOL)wf_runCommandNamed:(NSString *)name attributes:(NSDictionary *)attributes
                      body:(BOOL (^)(WFCommandContext *command, NSError **error))body
                     error:(NSError **)error;
- (void)wf_taskCreated:(WFWorkItem *)task;
- (void)wf_processInstanceEnded:(WFProcessInstance *)instance;
- (void)wf_messageThrown:(NSString *)messageName
               variables:(NSDictionary *)variables
       processInstanceId:(NSString *)processInstanceId;
- (void)wf_externalTaskCreated:(NSString *)externalTaskId
             processInstanceId:(NSString *)processInstanceId;
- (void)wf_jobCreated:(NSString *)jobId
    processInstanceId:(NSString *)processInstanceId
              dueDate:(NSDate *)dueDate
            exclusive:(BOOL)exclusive;
/* Runs one job on the calling thread: acquire, then run, then on failure
 * record it. force ignores the due date, retries and other owners' locks. */
- (BOOL)wf_runJob:(NSString *)jobId force:(BOOL)force error:(NSError **)error;
- (void)wf_reschedule;
/* What a reference names: an instance of its class, made now, or the
 * registered object. nil, with an error, when it names nothing that
 * conforms to the protocol. */
- (id)wf_delegateFor:(WFDelegateReference *)reference protocol:(Protocol *)protocol error:(NSError **)error;
/* Orders history written in the same instant. */
- (int64_t)wf_nextSequence;
/* The serial queue a process instance's work runs on. */
- (dispatch_queue_t)wf_queueFor:(NSString *)key;
@end

@interface WFExternalTaskService (WFInternal)
- (instancetype)initWithProcessEngine:(WFProcessEngine *)engine;
/* Locks that one task, if it is available: how the in-process worker
 * takes a task the moment it is created. */
- (WFExternalTask *)wf_lockTask:(NSString *)externalTaskId
                       workerId:(NSString *)workerId
                       duration:(NSTimeInterval)duration;
@end

@interface WFRuntimeService (WFTenants)
/* Among the tenants, as -[WFRepositoryService wf_definitionForKey:...]
 * picks; nil, any. The identity, whose user is the initiator, is not
 * checked: the caller has done that. */
- (WFProcessInstance *)wf_startProcessInstanceByKey:(NSString *)key
                                            tenants:(NSArray *)tenants
                                        businessKey:(NSString *)businessKey
                                          variables:(NSDictionary *)variables
                                           identity:(WFIdentity *)identity
                                              error:(NSError **)error;
/* To exactly one recipient among the tenants' (WFTenantPredicate's). */
- (BOOL)wf_correlateMessage:(NSString *)messageName
                    tenants:(NSArray *)tenants
                businessKey:(NSString *)businessKey
                  variables:(NSDictionary *)variables
                      error:(NSError **)error;
@end

@interface WFManagementService (WFInternal)
- (instancetype)initWithProcessEngine:(WFProcessEngine *)engine;
@end

@interface WFCaseService (WFInternal)
- (instancetype)initWithProcessEngine:(WFProcessEngine *)engine;
/* Of the latest version among the tenants, as -[WFRepositoryService
 * wf_definitionForKey:...] looks a key up. */
- (WFCaseExecution *)wf_createCaseInstanceByKey:(NSString *)key
                                        tenants:(NSArray *)tenants
                                    businessKey:(NSString *)businessKey
                                      variables:(NSDictionary *)variables
                                          error:(NSError **)error;
@end

@interface WFRepositoryService (WFInternal)
/* Called after each stored deployment: a timer start event may have added
 * a job. */
@property (nonatomic, copy) void (^didStoreDeployment)(void);
/* The engine whose commands suspend and activate definitions. */
- (void)wf_setEngine:(WFProcessEngine *)engine;
- (WFProcessEngine *)wf_engine;
- (WFStore *)wf_store;
/* -deployResources:..., marked built: as an application deploys what it
 * ships. */
- (WFDeployment *)wf_deployResources:(NSDictionary<NSString *, NSData *> *)resources
                                name:(NSString *)name
                            tenantId:(NSString *)tenantId
                    filterDuplicates:(BOOL)filterDuplicates
                               built:(BOOL)built
                               error:(NSError **)error;
/*
 * The latest version of the key -- version 0 any, else that one; a nil
 * versionTag any, else carrying it -- among the tenants: tenant ids, NSNull
 * among them for the definitions deployed for none. A tenant's own
 * definition is picked before a shared one; two tenants' are an error
 * (name the tenant). nil tenants: any tenant's, which must then be one.
 */
- (WFProcessDefinition *)wf_definitionForKey:(NSString *)key
                                     version:(NSInteger)version
                                  versionTag:(NSString *)versionTag
                                     tenants:(NSArray *)tenants
                                       error:(NSError **)error;
- (WFDecisionDefinition *)wf_decisionForKey:(NSString *)key
                                    version:(NSInteger)version
                                 versionTag:(NSString *)versionTag
                                    tenants:(NSArray *)tenants
                                      error:(NSError **)error;
- (WFCaseDefinition *)wf_caseDefinitionForKey:(NSString *)key
                                      version:(NSInteger)version
                                      tenants:(NSArray *)tenants
                                        error:(NSError **)error;
/* The version of the case deployed in that deployment. */
- (WFCaseDefinition *)wf_caseDefinitionForKey:(NSString *)key
                                 inDeployment:(NSString *)deploymentId
                                        error:(NSError **)error;
@end

/* A tenant id as a selection of tenants: that one, or NSNull for none. */
NSArray *WFTenantSelection(NSString *tenantId);

@interface WFWorkItem (WFInternal)
+ (instancetype)wf_workItemWithEntity:(WFTaskEntity *)entity;
@end

@interface WFProcessInstance (WFInternal)
+ (instancetype)wf_instanceWithExecution:(WFExecutionEntity *)root
                              definition:(WFProcessDefinition *)definition
                                   ended:(BOOL)ended;
+ (instancetype)wf_instanceWithHistory:(WFHistoricProcessInstanceEntity *)history;
/* An instance that ended within the command that started it, when there
 * is no history to read it back from. */
+ (instancetype)wf_endedInstance:(NSString *)processInstanceId
                     businessKey:(NSString *)businessKey
                      definition:(WFProcessDefinition *)definition;
@end

@interface WFHistoricProcessInstance (WFInternal)
+ (instancetype)wf_instanceWithEntity:(WFHistoricProcessInstanceEntity *)entity;
@end

@interface WFRuntimeService (WFInternal)
- (instancetype)initWithProcessEngine:(WFProcessEngine *)engine;
@end

@interface WFTaskService (WFInternal)
- (instancetype)initWithProcessEngine:(WFProcessEngine *)engine;
@end

@interface WFFormService (WFInternal)
- (instancetype)initWithProcessEngine:(WFProcessEngine *)engine;
/* Among the tenants, as -[WFRepositoryService wf_definitionForKey:...]
 * picks; nil, any. */
- (WFFormData *)wf_startFormDataForKey:(NSString *)definitionKey tenants:(NSArray *)tenants error:(NSError **)error;
- (WFProcessInstance *)wf_submitStartFormForKey:(NSString *)definitionKey
                                        tenants:(NSArray *)tenants
                                    businessKey:(NSString *)businessKey
                                       instance:(NSXMLDocument *)instance
                                       identity:(WFIdentity *)identity
                                          error:(NSError **)error;
@end

@interface WFHistoryService (WFInternal)
- (instancetype)initWithProcessEngine:(WFProcessEngine *)engine;
- (WFProcessEngine *)wf_engine;
@end

@interface WFDecisionService (WFInternal)
- (instancetype)initWithProcessEngine:(WFProcessEngine *)engine;
@end
