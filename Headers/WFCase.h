#import "WFTypes.h"

@class WFFeelExpression;
@class WFFlowNode;
@class WFIdentity;
@class WFTimer;
@class WFVariableMapping;
@class WFDelegateReference;

/* What a plan item is, as its plan item definition says. */
typedef NS_ENUM(NSInteger, WFCasePlanItemKind) {
	/* The case plan model, or a stage in it: plan items of its own. */
	WFCasePlanItemKindStage = 0,
	/* A task for a person, in the task list. */
	WFCasePlanItemKindHumanTask,
	/* Starts a process instance; blocking, it waits for its end. */
	WFCasePlanItemKindProcessTask,
	/* Creates a case instance; blocking, it waits for its completion. */
	WFCasePlanItemKindCaseTask,
	/* Evaluates a decision, and is done. */
	WFCasePlanItemKindDecisionTask,
	/* A task the engine does nothing for: completed through the case
	 * service. */
	WFCasePlanItemKindTask,
	/* Occurs when its entry criteria are satisfied. */
	WFCasePlanItemKindMilestone,
	/* An event listener: occurs when its timer fires (timerEventListener),
	 * or when a case worker says it has (userEventListener,
	 * eventListener). */
	WFCasePlanItemKindEventListener,
	/* A discretionary plan fragment: no plan item of its own; planned, its
	 * plan items, with their sentries, join the stage. */
	WFCasePlanItemKindPlanFragment
};

/* The states of CMMN 1.1's lifecycles (8.4) the engine has. */
WORKFLOWKIT_EXPORT NSString * const WFCaseStateAvailable;
WORKFLOWKIT_EXPORT NSString * const WFCaseStateEnabled;
WORKFLOWKIT_EXPORT NSString * const WFCaseStateDisabled;
WORKFLOWKIT_EXPORT NSString * const WFCaseStateActive;
WORKFLOWKIT_EXPORT NSString * const WFCaseStateCompleted;
WORKFLOWKIT_EXPORT NSString * const WFCaseStateTerminated;
/* A case instance's only, after completed or terminated. */
WORKFLOWKIT_EXPORT NSString * const WFCaseStateClosed;

/*
 * One part of a sentry that waits for something to happen: a plan item's
 * standard event (planItemOnPart), a case file item's
 * (caseFileItemOnPart), or a case variable's (camunda:variableOnPart:
 * create, update or delete). A case file item is the case variable of
 * its name, so its part is that variable's too.
 */
@interface WFCaseOnPart : NSObject
/* The plan item, and its transition: create, enable, disable, reenable,
 * start, manualStart, complete, terminate or exit for a task or stage;
 * create, occur, terminate or parentTerminate for a milestone or an event
 * listener. The case file item, and create, update, replace or delete --
 * or, for an item with children, addChild or removeChild (one of them
 * created or deleted), and for one that references others (targetRefs),
 * addReference or removeReference (one of those created or deleted). nil
 * for a variable's. */
@property (nonatomic, readonly, copy) NSString *sourceRef;
@property (nonatomic, readonly, copy) NSString *standardEvent;
/* A case file item's part: YES, sourceRef is the item's id. */
@property (nonatomic, readonly, getter=isCaseFileItemPart) BOOL caseFileItemPart;
/* The variable, and what happened to it (create, update or delete); a
 * case file item's name, its replace an update, its child and reference
 * events as they are. nil for a plan item's. */
@property (nonatomic, readonly, copy) NSString *variableName;
@property (nonatomic, readonly, copy) NSString *variableEvent;
@end

/*
 * A sentry: satisfied when each of its on parts has happened -- since the
 * plan item it guards was created -- and its if part, a condition over
 * the case's variables, holds.
 */
@interface WFCaseSentry : NSObject
@property (nonatomic, readonly, copy) NSString *sentryId;
@property (nonatomic, readonly, copy) NSArray<WFCaseOnPart *> *onParts;
/* nil when it has none. */
@property (nonatomic, readonly, strong) WFFeelExpression *ifPart;
@end

/* A manual activation, required, repetition or applicability rule. */
@interface WFCaseRule : NSObject
/* An applicability rule's id and name; nil for the others. */
@property (nonatomic, readonly, copy) NSString *ruleId;
@property (nonatomic, readonly, copy) NSString *name;
/* The rule's condition over the case's variables; nil: it holds. */
@property (nonatomic, readonly, strong) WFFeelExpression *condition;
/* A repetition rule's camunda:repeatOnStandardEvent, for a plan item
 * without entry criteria: the transition that repeats it. */
@property (nonatomic, readonly, copy) NSString *repeatOnStandardEvent;
@end

/* A plan item of a case plan model or a stage, with its definition. */
/*
 * A camunda:caseExecutionListener or camunda:variableListener on a plan
 * item's definition: its delegate, a WFExecutionListener, is called with
 * the case's WFDelegateExecution when the plan item goes through its
 * event -- a standard event (create, start, complete, occur, ..., close
 * on the case plan model) -- or, for a variable listener, when a variable
 * of the case is created, updated or deleted while the plan item is there.
 */
@interface WFCaseListener : NSObject
@property (nonatomic, readonly, copy) NSString *event;
@property (nonatomic, readonly, getter=isVariableListener) BOOL variableListener;
@property (nonatomic, readonly, strong) WFDelegateReference *delegate;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface WFCasePlanItem : NSObject
/* The plan item's id; the case plan model's own for it. */
@property (nonatomic, readonly, copy) NSString *planItemId;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly) WFCasePlanItemKind kind;
/* The id of its plan item definition: a human task's task definition
 * key. */
@property (nonatomic, readonly, copy) NSString *definitionRef;
/* casePlanModel, stage, humanTask, processTask, caseTask, decisionTask,
 * task, milestone, eventListener, userEventListener or
 * timerEventListener. */
@property (nonatomic, readonly, copy) NSString *activityType;
/* The stage it is in; nil for the case plan model. A discretionary
 * item's is the stage it is planned into: the one whose planning table
 * has it, or the human task's stage. */
@property (nonatomic, readonly, weak) WFCasePlanItem *parent;
/* A stage's plan items: there as it becomes active. */
@property (nonatomic, readonly, copy) NSArray<WFCasePlanItem *> *children;
/* A discretionary item: there only once a case worker plans it. */
@property (nonatomic, readonly, getter=isDiscretionary) BOOL discretionary;
/* The discretionary items of a stage's or a human task's planning table,
 * its nested tables' included. */
@property (nonatomic, readonly, copy) NSArray<WFCasePlanItem *> *discretionaryItems;
/* A discretionary item's applicability rules, its tables' included: it
 * can be planned while each holds. */
@property (nonatomic, readonly, copy) NSArray<WFCaseRule *> *applicabilityRules;
/* The case roles (their names) a discretionary item's authorizedRoleRefs
 * name, or a user event listener's: those who may plan it, or say it has
 * occurred. Empty when it names none. */
@property (nonatomic, readonly, copy) NSArray<NSString *> *authorizedRoles;
/* Whether the identity may plan it, or make it occur: it holds a role of
 * the item's authorizedRoleRefs, and of each of its planning tables',
 * where they name any. A role is held as a candidate group is: a group of
 * the identity's of the role's name, or, for a name:value role, its
 * claim (WFIdentity.h). nil, a caller the engine trusts, may. */
- (BOOL)isAuthorizedFor:(WFIdentity *)identity;
/* A human task's performerRef: the role (its name) whose holders are its
 * task's candidates, beside camunda:candidateGroups. nil when not set. */
@property (nonatomic, readonly, copy) NSString *performer;
/* A timer event listener's timer: a duration, a date, or a cycle
 * (R/PT1H), read as Camunda's timers are. With a cycle it occurs at each
 * repetition, and is done after the last; an unbounded one, never. */
@property (nonatomic, readonly, strong) WFTimer *timer;
/* What starts its timer: a plan item's or case file item's event; nil,
 * the listener's creation. */
@property (nonatomic, readonly, strong) WFCaseOnPart *timerStart;
/* A stage's autoComplete: it completes once its required plan items have,
 * not waiting for the others. */
@property (nonatomic, readonly) BOOL autoComplete;
/* A task's isBlocking: NO, it is done as soon as it has started its
 * work. */
@property (nonatomic, readonly, getter=isBlocking) BOOL blocking;
@property (nonatomic, readonly, copy) NSArray<WFCaseSentry *> *entryCriteria;
@property (nonatomic, readonly, copy) NSArray<WFCaseSentry *> *exitCriteria;
/* Its item control's rules, else its definition's default control's;
 * nil when it has none. */
@property (nonatomic, readonly, strong) WFCaseRule *manualActivationRule;
@property (nonatomic, readonly, strong) WFCaseRule *requiredRule;
@property (nonatomic, readonly, strong) WFCaseRule *repetitionRule;
/* What does a task's work, as the BPMN element that does the same in a
 * process: a user task for a human task (its assignment), a business rule
 * task with a decision for a decision task, and a call activity for a
 * process task, or for a case task, one that calls a case. nil for the
 * others. */
@property (nonatomic, readonly, strong) WFFlowNode *work;
/* Its case execution and variable listeners. */
@property (nonatomic, readonly, copy) NSArray<WFCaseListener *> *listeners;
/* Those called on the event: a standard event's, or a variable's change. */
- (NSArray<WFCaseListener *> *)listenersOn:(NSString *)event variable:(BOOL)variable;
/* A decision task's parameter mappings: what the decision sees besides
 * the case's variables. */
@property (nonatomic, readonly, copy) NSArray<WFVariableMapping *> *decisionInputs;
@end

/*
 * A case, as a CMMN file defines it: its case plan model, a stage of plan
 * items -- tasks, stages and milestones -- with the sentries that start
 * and end them. Deployed, a case has a version per key, as a process
 * does.
 */
@interface WFCaseDefinition : NSObject
/* The case's id, the key its versions are counted under. */
@property (nonatomic, readonly, copy) NSString *key;
@property (nonatomic, readonly, copy) NSString *name;
/* Set once deployed: 0 and nil before. */
@property (nonatomic, readonly) NSInteger version;
@property (nonatomic, readonly, copy) NSString *definitionId;
@property (nonatomic, readonly, copy) NSString *deploymentId;
@property (nonatomic, readonly, copy) NSString *resourceName;
/* Its deployment's tenant; nil for none. */
@property (nonatomic, readonly, copy) NSString *tenantId;
@property (nonatomic, readonly, strong) WFCasePlanItem *planModel;
/* The case file's items, by id: each the name of the case variable it
 * is. */
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSString *> *caseFileItems;
/* Its case roles: id to name. */
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSString *> *roles;
/* Its input and output parameters: each name to the variable of the case
 * file item it binds to, or to its own name. */
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSString *> *inputs;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSString *> *outputs;
/* The variables a case starts with, given these: an input parameter's
 * under its case file item's name, the others as they are. */
- (NSDictionary *)variablesFromInputs:(NSDictionary *)variables;
/* What a case with these variables gives what called it: the variables,
 * and each output parameter's value under its name. */
- (NSDictionary *)outputsOfVariables:(NSDictionary *)variables;
/* What creating (or deleting) the variable of a case file item also is:
 * its parent's addChild (removeChild), and the addReference
 * (removeReference) of each item that references it; @[name, event]
 * pairs, the name the variable of the item it happens to. */
- (NSArray<NSArray<NSString *> *> *)caseFileEventsOfVariable:(NSString *)name created:(BOOL)created;
- (instancetype)init NS_UNAVAILABLE;
/* The plan item with that id, the case plan model and discretionary
 * items included. */
- (WFCasePlanItem *)planItemWithId:(NSString *)planItemId;
@end

/*
 * Reads CMMN 1.1, as Camunda Modeler writes it: a case plan model of
 * human, process, case and decision tasks, plain tasks, stages,
 * milestones and event listeners (timer, user and plain); planning tables
 * of discretionary items -- tasks, stages and plan fragments -- with
 * applicability rules and authorized roles; case roles, and a human
 * task's performer; the case file's items, their children and references;
 * sentries of plan item, case file item and camunda:variableOnPart on
 * parts and if parts; manual activation, required and repetition rules;
 * Camunda's attributes on the tasks (assignment, bindings, tenants,
 * camunda:in and camunda:out, the decision's result, a human task's form);
 * case and task input and output parameters, bound to the case file, and
 * the parameter mappings of process, case and decision tasks; the
 * *RefExpression elements; Camunda's case execution, variable and task
 * listeners. What it does not read it refuses, with an error saying
 * what.
 */
@interface WFCmmnReader : NSObject
+ (NSArray<WFCaseDefinition *> *)casesFromData:(NSData *)data error:(NSError **)error;
+ (NSArray<WFCaseDefinition *> *)casesFromXMLString:(NSString *)xml error:(NSError **)error;
@end
