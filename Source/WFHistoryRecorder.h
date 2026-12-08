#import <Foundation/Foundation.h>
#import "WFHistoryService.h"

@class WFCommandContext;
@class WFFlowNode;
@class WFProcessDefinition;
@class WFDecisionDefinition;
@class WFDecisionResult;
@class WFCaseDefinition;
@class WFCasePlanItem;
@class WFExecutionEntity;
@class WFTaskEntity;
@class WFVariableEntity;
@class WFJobEntity;
@class WFIncidentEntity;
@class WFCaseExecutionEntity;
@class WFHistoricCaseInstanceEntity;
@class WFHistoricCaseActivityInstanceEntity;

/*
 * What happened, kept as history: a command's runtime operations tell
 * it, and it writes the rows the engine's history level asks for, in the
 * command's transaction. The command's one service provider for history:
 * nothing else writes a historic row.
 */
@interface WFHistoryRecorder : NSObject

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithCommand:(WFCommandContext *)command;

/* Whether the engine keeps history at that level. */
- (BOOL)records:(WFHistoryLevel)level;

#pragma mark Process instances

- (void)processInstanceStarted:(WFExecutionEntity *)root definition:(WFProcessDefinition *)definition;
/* Completed, or terminated internally or externally (the state), with
 * why for a deleted one. */
- (void)processInstance:(NSString *)processInstanceId endedAs:(NSString *)state reason:(NSString *)reason;
/* A case's process task started it. */
- (void)processInstance:(NSString *)processInstanceId calledByCase:(NSString *)caseInstanceId;
/* Migrated onto the target: its activities under the ids mapped gives. */
- (void)processInstance:(NSString *)processInstanceId
             migratedTo:(WFProcessDefinition *)target
             activities:(NSString *(^)(NSString *activityId))mapped;
/* The tenant of an instance that has ended, as history keeps it. */
- (NSString *)tenantOfEndedInstance:(NSString *)processInstanceId;

#pragma mark Activities

- (void)activityStarted:(WFFlowNode *)node execution:(WFExecutionEntity *)execution;
/* A multi-instance activity's body: an activity instance of its own,
 * id#multiInstanceBody. */
- (void)bodyStarted:(WFFlowNode *)node execution:(WFExecutionEntity *)execution;
/* Ends the activity instance if it is still open: several ways out of an
 * activity pass here, and only the first counts. */
- (void)activityEnded:(NSString *)activityInstanceId canceled:(BOOL)canceled;
/* The call activity the execution is at started that instance. */
- (void)activityOf:(WFExecutionEntity *)execution calledProcessInstance:(NSString *)processInstanceId;

#pragma mark Tasks

- (void)taskStarted:(WFTaskEntity *)task;
- (void)task:(NSString *)taskId assignedTo:(NSString *)assignee;
- (void)taskCompleted:(NSString *)taskId;
- (void)task:(NSString *)taskId endedBecause:(NSString *)reason;

#pragma mark Variables, jobs, incidents, decisions

/* The variable's new value: the latest kept at audit, every update at full. */
- (void)variableChanged:(WFVariableEntity *)variable;
- (void)job:(WFJobEntity *)job loggedAs:(NSString *)state;
- (void)incidentRaised:(WFIncidentEntity *)incident;
- (void)incident:(NSString *)incidentId endedAs:(NSString *)state;
- (void)decision:(WFDecisionDefinition *)decision
       evaluated:(NSDictionary *)inputs
          result:(WFDecisionResult *)result
       execution:(WFExecutionEntity *)execution;

#pragma mark Cases

- (void)caseInstanceStarted:(WFCaseExecutionEntity *)root definition:(WFCaseDefinition *)definition;
- (void)caseInstance:(NSString *)caseInstanceId update:(void (^)(WFHistoricCaseInstanceEntity *row))update;
- (void)planItemCreated:(WFCaseExecutionEntity *)execution item:(WFCasePlanItem *)item;
/* The row of a plan item's execution; none for the case instance. */
- (void)planItemOf:(WFCaseExecutionEntity *)execution
            update:(void (^)(WFHistoricCaseActivityInstanceEntity *row))update;

@end
