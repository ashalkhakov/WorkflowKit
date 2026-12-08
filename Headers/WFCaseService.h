#import "WFCase.h"
#import "WFHistoryService.h"

@class WFProcessEngine;

/*
 * A case execution: the case instance (the case plan model's, at the
 * root), or one of its plan items' instances, in its lifecycle's state
 * (WFCase.h's WFCaseState...). A plan item's goes once it is completed or
 * terminated; the case instance stays, completed or terminated, until it
 * is closed.
 */
@interface WFCaseExecution : NSObject
@property (nonatomic, readonly, copy) NSString *caseExecutionId;
@property (nonatomic, readonly, copy) NSString *caseInstanceId;
@property (nonatomic, readonly, copy) NSString *definitionId;
/* The plan item's id; the case plan model's for the case instance. */
@property (nonatomic, readonly, copy) NSString *activityId;
@property (nonatomic, readonly, copy) NSString *activityName;
/* casePlanModel, stage, humanTask, processTask, caseTask, decisionTask,
 * task, milestone, eventListener, userEventListener or
 * timerEventListener. */
@property (nonatomic, readonly, copy) NSString *activityType;
/* The stage's execution it is in; nil for the case instance. */
@property (nonatomic, readonly, copy) NSString *parentId;
@property (nonatomic, readonly, copy) NSString *state;
/* Its required rule held when it was created. */
@property (nonatomic, readonly, getter=isRequired) BOOL required;
@property (nonatomic, readonly, copy) NSString *tenantId;
/* The case instance's. */
@property (nonatomic, readonly, copy) NSString *businessKey;
/* What created the case instance: a call activity's process instance, or
 * a case task's case instance; nil for one created through the API. */
@property (nonatomic, readonly, copy) NSString *superProcessInstanceId;
@property (nonatomic, readonly, copy) NSString *superCaseInstanceId;
@property (nonatomic, readonly, getter=isCaseInstance) BOOL caseInstance;
@property (nonatomic, readonly, getter=isAvailable) BOOL available;
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly, getter=isDisabled) BOOL disabled;
@property (nonatomic, readonly, getter=isActive) BOOL active;
@property (nonatomic, readonly, getter=isCompleted) BOOL completed;
@property (nonatomic, readonly, getter=isTerminated) BOOL terminated;
@end

/*
 * Case instances. Each call is one command; a case instance runs in it
 * until every plan item waits -- for a person, a sentry, a called
 * instance.
 */
@interface WFCaseService : NSObject

- (instancetype)init NS_UNAVAILABLE;

/* An instance of the latest version of the case with that key: its case
 * plan model active, its plan items available and those that can, entered.
 * The variables are the case instance's. */
- (WFCaseExecution *)createCaseInstanceByKey:(NSString *)key
                                 businessKey:(NSString *)businessKey
                                   variables:(NSDictionary *)variables
                                       error:(NSError **)error;
/* The tenant's case; nil, one of no tenant. */
- (WFCaseExecution *)createCaseInstanceByKey:(NSString *)key
                                    tenantId:(NSString *)tenantId
                                 businessKey:(NSString *)businessKey
                                   variables:(NSDictionary *)variables
                                       error:(NSError **)error;
- (WFCaseExecution *)createCaseInstanceById:(NSString *)definitionId
                                businessKey:(NSString *)businessKey
                                  variables:(NSDictionary *)variables
                                      error:(NSError **)error;

/* nil, with an error, for none (a closed case instance has gone). */
- (WFCaseExecution *)caseExecutionWithId:(NSString *)caseExecutionId error:(NSError **)error;
/* The case instance and every execution of its plan items, as they are. */
- (NSArray<WFCaseExecution *> *)caseExecutionsOfCaseInstance:(NSString *)caseInstanceId;
/* The case instances of the case key, any version: nil, all of them. */
- (NSArray<WFCaseExecution *> *)caseInstancesForKey:(NSString *)key;

/* An enabled task or stage started, disabled; a disabled one enabled
 * again. variables are set on the case instance first. */
- (BOOL)manuallyStartCaseExecution:(NSString *)caseExecutionId
                         variables:(NSDictionary *)variables
                             error:(NSError **)error;
- (BOOL)disableCaseExecution:(NSString *)caseExecutionId error:(NSError **)error;
- (BOOL)reenableCaseExecution:(NSString *)caseExecutionId error:(NSError **)error;
/* An active human task (its task with it) or plain task completed; an
 * active stage or case instance, when none of its plan items is active
 * and its required ones are done or disabled. */
- (BOOL)completeCaseExecution:(NSString *)caseExecutionId
                    variables:(NSDictionary *)variables
                        error:(NSError **)error;
/* An active task, stage or case instance terminated, with everything in
 * it and whatever it called. */
- (BOOL)terminateCaseExecution:(NSString *)caseExecutionId error:(NSError **)error;
/* A completed or terminated case instance closed: it goes, its history
 * stays. */
- (BOOL)closeCaseInstance:(NSString *)caseInstanceId error:(NSError **)error;

/* An available user event listener (or plain one) occurs: its on parts'
 * sentries see it. A timer event listener occurs by its job. The
 * identity, when given, must hold one of the listener's authorized roles
 * (-[WFCasePlanItem isAuthorizedFor:]); without one, the caller is
 * trusted. */
- (BOOL)occurCaseExecution:(NSString *)caseExecutionId error:(NSError **)error;
- (BOOL)occurCaseExecution:(NSString *)caseExecutionId
                  identity:(WFIdentity *)identity
                     error:(NSError **)error;

/* What a case worker can plan now in an active stage or case instance,
 * or through an active human task: the discretionary items of its
 * planning table whose applicability rules hold, and, given an identity,
 * that it may plan. */
- (NSArray<WFCasePlanItem *> *)discretionaryItemsOfCaseExecution:(NSString *)caseExecutionId
                                                           error:(NSError **)error;
- (NSArray<WFCasePlanItem *> *)discretionaryItemsOfCaseExecution:(NSString *)caseExecutionId
                                                        identity:(WFIdentity *)identity
                                                           error:(NSError **)error;
/* One of them planned into its stage (a human task's: the task's stage),
 * variables set on the case instance first: its execution, as it is once
 * its criteria have had their say. A plan fragment has none: its plan
 * items join the stage, and the stage's execution is answered. */
- (WFCaseExecution *)planDiscretionaryItem:(NSString *)planItemId
                           inCaseExecution:(NSString *)caseExecutionId
                                 variables:(NSDictionary *)variables
                                     error:(NSError **)error;
- (WFCaseExecution *)planDiscretionaryItem:(NSString *)planItemId
                           inCaseExecution:(NSString *)caseExecutionId
                                 variables:(NSDictionary *)variables
                                  identity:(WFIdentity *)identity
                                     error:(NSError **)error;

/* The case instance's variables, given it or any of its executions. */
- (NSDictionary *)variablesOfCaseExecution:(NSString *)caseExecutionId error:(NSError **)error;
- (BOOL)setVariables:(NSDictionary *)variables
    ofCaseExecution:(NSString *)caseExecutionId
              error:(NSError **)error;
- (BOOL)removeVariables:(NSArray<NSString *> *)names
       ofCaseExecution:(NSString *)caseExecutionId
                 error:(NSError **)error;

@end

/* A case instance, running or not, at history level activity. */
@interface WFHistoricCaseInstance : NSObject
@property (nonatomic, readonly, copy) NSString *caseInstanceId;
@property (nonatomic, readonly, copy) NSString *businessKey;
@property (nonatomic, readonly, copy) NSString *definitionId;
@property (nonatomic, readonly, copy) NSString *definitionKey;
@property (nonatomic, readonly, copy) NSString *tenantId;
/* active, completed, terminated or closed. */
@property (nonatomic, readonly, copy) NSString *state;
@property (nonatomic, readonly, copy) NSDate *startTime;
/* When it completed or was terminated; nil before. */
@property (nonatomic, readonly, copy) NSDate *endTime;
@property (nonatomic, readonly, copy) NSDate *closeTime;
@property (nonatomic, readonly, copy) NSString *superProcessInstanceId;
@property (nonatomic, readonly, copy) NSString *superCaseInstanceId;
@end

/* One instance of a plan item, in the state it last reached. */
@interface WFHistoricCaseActivityInstance : NSObject
@property (nonatomic, readonly, copy) NSString *caseActivityInstanceId;
@property (nonatomic, readonly, copy) NSString *caseInstanceId;
@property (nonatomic, readonly, copy) NSString *activityId;
@property (nonatomic, readonly, copy) NSString *activityName;
@property (nonatomic, readonly, copy) NSString *activityType;
@property (nonatomic, readonly, copy) NSString *state;
@property (nonatomic, readonly, getter=isRequired) BOOL required;
@property (nonatomic, readonly, copy) NSDate *startTime;
@property (nonatomic, readonly, copy) NSDate *endTime;
/* A human task's task, a process task's or a case task's instance. */
@property (nonatomic, readonly, copy) NSString *taskId;
@property (nonatomic, readonly, copy) NSString *calledProcessInstanceId;
@property (nonatomic, readonly, copy) NSString *calledCaseInstanceId;
@end

@interface WFHistoryService (WFCases)
- (WFHistoricCaseInstance *)historicCaseInstanceWithId:(NSString *)caseInstanceId;
/* In the order they were created. */
- (NSArray<WFHistoricCaseActivityInstance *> *)historicCaseActivityInstancesForCaseInstance:(NSString *)caseInstanceId;
@end
