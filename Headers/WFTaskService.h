#import "WFTypes.h"
#import "WFTaskQuery.h"

/* An open user task: a work item for a person. */
@interface WFWorkItem : NSObject
@property (nonatomic, readonly, copy) NSString *taskId;
@property (nonatomic, readonly, copy) NSString *name;
/* The user task's id in the BPMN. */
@property (nonatomic, readonly, copy) NSString *taskDefinitionKey;
@property (nonatomic, readonly, copy) NSString *assignee;
/* Its process instance and definition; nil for a case's task. */
@property (nonatomic, readonly, copy) NSString *processInstanceId;
@property (nonatomic, readonly, copy) NSString *definitionId;
/* A case's human task's case instance, plan item execution (nil when
 * the task does not block it) and case definition; nil for a process's. */
@property (nonatomic, readonly, copy) NSString *caseInstanceId;
@property (nonatomic, readonly, copy) NSString *caseExecutionId;
@property (nonatomic, readonly, copy) NSString *caseDefinitionId;
/* The tenant of its definition; nil for none. */
@property (nonatomic, readonly, copy) NSString *tenantId;
@property (nonatomic, readonly, copy) NSDate *createdAt;
@property (nonatomic, readonly, copy) NSDate *dueDate;
@property (nonatomic, readonly, copy) NSDate *followUpDate;
@property (nonatomic, readonly) NSInteger priority;
/* Who it is offered to, until someone claims it. */
@property (nonatomic, readonly, copy) NSArray<NSString *> *candidateUsers;
@property (nonatomic, readonly, copy) NSArray<NSString *> *candidateGroups;
/* Its process instance is suspended: it cannot be completed. */
@property (nonatomic, readonly, getter=isSuspended) BOOL suspended;
@end

/* User tasks. */
@interface WFTaskService : NSObject

- (instancetype)init NS_UNAVAILABLE;

- (WFWorkItem *)taskWithId:(NSString *)taskId error:(NSError **)error;
- (NSArray<WFWorkItem *> *)tasksForProcessInstance:(NSString *)processInstanceId;
/* A case instance's human tasks' tasks. */
- (NSArray<WFWorkItem *> *)tasksForCaseInstance:(NSString *)caseInstanceId;
- (NSArray<WFWorkItem *> *)tasksForAssignee:(NSString *)assignee;
/* Unclaimed tasks offered to the user, or to one of the groups -- the
 * user's own, which the engine does not know: there is no identity
 * service. */
- (NSArray<WFWorkItem *> *)tasksForCandidateUser:(NSString *)userId groups:(NSArray<NSString *> *)groupIds;
- (NSArray<WFWorkItem *> *)tasksForCandidateGroup:(NSString *)groupId;

/* The open tasks the query finds, in its order: max of them from the
 * first (0 for all of them). nil, with an error, for a query the engine
 * cannot evaluate. */
- (NSArray<WFWorkItem *> *)tasksMatching:(WFTaskQuery *)query
                                   first:(NSUInteger)first
                                     max:(NSUInteger)max
                                   error:(NSError **)error;
/* How many it finds; NSNotFound, with an error, as above. */
- (NSUInteger)countOfTasksMatching:(WFTaskQuery *)query error:(NSError **)error;

/* Takes the task: it becomes the user's. Fails when someone else has it. */
- (BOOL)claimTask:(NSString *)taskId user:(NSString *)userId error:(NSError **)error;
/* Gives it back to its candidates. */
- (BOOL)unclaimTask:(NSString *)taskId error:(NSError **)error;
/* Gives it to the user, or with nil to nobody, whoever had it. */
- (BOOL)setAssignee:(NSString *)userId forTask:(NSString *)taskId error:(NSError **)error;

/* Completes the task and continues its path, as one command. The
 * variables are set on the process: existing ones where they are, new
 * ones on the process instance. */
- (BOOL)completeTask:(NSString *)taskId
           variables:(NSDictionary *)variables
               error:(NSError **)error;

@end
