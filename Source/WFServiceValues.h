#import "WFRuntimeService.h"
#import "WFTaskService.h"
#import "WFHistoryService.h"

/* What the services set in the values they answer. */

@interface WFProcessInstance ()
@property (nonatomic, readwrite, copy) NSString *processInstanceId;
@property (nonatomic, readwrite, copy) NSString *businessKey;
@property (nonatomic, readwrite, copy) NSString *definitionId;
@property (nonatomic, readwrite, copy) NSString *definitionKey;
@property (nonatomic, readwrite, copy) NSString *tenantId;
@property (nonatomic, readwrite, copy) NSString *superProcessInstanceId;
@property (nonatomic, readwrite, copy) NSString *superCaseInstanceId;
@property (nonatomic, readwrite, getter=isEnded) BOOL ended;
@property (nonatomic, readwrite, getter=isSuspended) BOOL suspended;
@end

@interface WFWorkItem ()
@property (nonatomic, readwrite, copy) NSString *taskId;
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite, copy) NSString *taskDefinitionKey;
@property (nonatomic, readwrite, copy) NSString *assignee;
@property (nonatomic, readwrite, copy) NSString *processInstanceId;
@property (nonatomic, readwrite, copy) NSString *definitionId;
@property (nonatomic, readwrite, copy) NSString *caseInstanceId;
@property (nonatomic, readwrite, copy) NSString *caseExecutionId;
@property (nonatomic, readwrite, copy) NSString *caseDefinitionId;
@property (nonatomic, readwrite, copy) NSString *tenantId;
@property (nonatomic, readwrite, copy) NSDate *createdAt;
@property (nonatomic, readwrite, copy) NSDate *dueDate;
@property (nonatomic, readwrite) NSInteger priority;
@property (nonatomic, readwrite, getter=isSuspended) BOOL suspended;
@property (nonatomic, readwrite, copy) NSDate *followUpDate;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *candidateUsers;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *candidateGroups;
@end

@interface WFHistoricProcessInstance ()
@property (nonatomic, readwrite, copy) NSString *processInstanceId;
@property (nonatomic, readwrite, copy) NSString *businessKey;
@property (nonatomic, readwrite, copy) NSString *definitionId;
@property (nonatomic, readwrite, copy) NSString *definitionKey;
@property (nonatomic, readwrite, copy) NSString *tenantId;
@property (nonatomic, readwrite, copy) NSDate *startTime;
@property (nonatomic, readwrite, copy) NSDate *endTime;
@property (nonatomic, readwrite, copy) NSString *state;
@property (nonatomic, readwrite, copy) NSString *superProcessInstanceId;
@property (nonatomic, readwrite, copy) NSString *superCaseInstanceId;
@property (nonatomic, readwrite, copy) NSString *deleteReason;
@end
