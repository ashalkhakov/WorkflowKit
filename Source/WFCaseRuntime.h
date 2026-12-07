#import <Foundation/Foundation.h>

@class WFCommandContext;
@class WFCaseDefinition;
@class WFCaseExecutionEntity;
@class WFExecutionEntity;
@class WFTaskEntity;
@class WFCallActivity;

/*
 * The case engine: case instances and their plan items' lifecycles, as
 * CMMN 1.1's chapter 8 has them, run for its command. A case
 * execution is a row of its own; the case instance is the one at the
 * root, the case plan model's, and holds the case's variables. A plan
 * item's execution goes once it is completed or terminated; the case
 * instance stays, completed or terminated, until it is closed.
 */
@interface WFCaseRuntime : NSObject

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithCommand:(WFCommandContext *)command;

- (WFCaseExecutionEntity *)createCaseInstance:(WFCaseDefinition *)definition
                                  businessKey:(NSString *)businessKey
                                    variables:(NSDictionary *)variables
                               superExecution:(WFExecutionEntity *)superExecution
                           superCaseExecution:(WFCaseExecutionEntity *)superCaseExecution;
/* The case execution with that id; nil, with the command failed, for
 * none. */
- (WFCaseExecutionEntity *)caseExecutionWithId:(NSString *)caseExecutionId;
- (WFCaseDefinition *)caseDefinitionOf:(WFCaseExecutionEntity *)execution;
/* The case instance's variables. */
- (NSDictionary *)caseVariablesOfInstance:(NSString *)caseInstanceId;
- (BOOL)setCaseVariables:(NSDictionary *)variables on:(WFCaseExecutionEntity *)execution;
- (void)removeCaseVariables:(NSArray<NSString *> *)names from:(WFCaseExecutionEntity *)execution;
/* What a case worker does: NO, with the command failed, where the
 * execution is in no state for it. */
- (BOOL)manuallyStartCaseExecution:(WFCaseExecutionEntity *)execution;
- (BOOL)disableCaseExecution:(WFCaseExecutionEntity *)execution;
- (BOOL)reenableCaseExecution:(WFCaseExecutionEntity *)execution;
- (BOOL)completeCaseExecution:(WFCaseExecutionEntity *)execution;
- (BOOL)terminateCaseExecution:(WFCaseExecutionEntity *)execution;
- (BOOL)closeCaseInstance:(WFCaseExecutionEntity *)caseInstance;
/* A case's human task done: its variables set on the case instance, and
 * its plan item completed. */
- (BOOL)completeCaseTask:(WFTaskEntity *)task variables:(NSDictionary *)variables;
/* What a process does to the cases it calls and that call it. */
- (void)callCase:(WFCallActivity *)call execution:(WFExecutionEntity *)execution;
- (void)calledInstanceOf:(NSString *)caseExecutionId completedWith:(NSDictionary *)variables;
- (void)calledInstanceOfTerminated:(NSString *)caseExecutionId;
- (void)terminateCasesCalledBy:(WFExecutionEntity *)execution;
@end
