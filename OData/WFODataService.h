#import <ODataService/ODataService.h>

/* WorkflowKitOData's own: exported where it is built for Windows (the GNUmakefile),
   imported everywhere else, as FOUNDATION_EXPORT. */
#ifndef WORKFLOWKITODATA_EXPORT
#define WORKFLOWKITODATA_EXPORT FOUNDATION_EXPORT
#endif

@class WFProcessEngine;

/*
 * An engine's state as an OData service (ODataKit's ODataService), under
 * the model's API configuration, in the WorkflowKit namespace:
 *
 *   Tasks                     open user tasks; each one's BusinessKey its
 *                             process instance's (ODataKit's OData.keyPath:
 *                             selected and filtered by under Tasks.Work)
 *   ProcessInstances          running process instances
 *   Variables                 their variables
 *   ProcessDefinitions        deployed definitions, every version
 *   Forms                     their user tasks' and start events' forms
 *   HistoricProcessInstances  and HistoricTaskInstances, as history keeps them
 *   CaseDefinitions           deployed cases (CMMN), every version
 *   CaseExecutions            case instances (CaseExecutionId equal to
 *                             CaseInstanceId) and their plan items'
 *                             executions, in their lifecycle's State
 *   HistoricCaseInstances     and HistoricCaseActivityInstances
 *
 * What the engine keeps for itself -- the execution tree, locks, jobs,
 * subscriptions -- is not served (OData.served NO in the model).
 *
 * A variable is a process instance's own (ProcessInstances(id)/Variables)
 * or a case instance's (its CaseInstance, a case execution), its value in the property of its type: Text, Number, Boolean, Date,
 * Json or Bytes, the others null. Tasks are filtered by them as by any
 * navigation:
 *
 *   Tasks?$filter=ProcessInstance/Variables/any(v: v/Name eq 'amount' and v/Number gt 1000)
 *
 * A form is an XForms document: a task's is Tasks(id)/Form, its Document
 * the XHTML+XForms text (none for a form key the application resolves);
 * a definition's are ProcessDefinitions(id)/Forms, the start event's
 * IsStartForm. The instance a form opens with, as its handler gives it,
 * is Tasks(id)/WorkflowKit.FormInstance() or StartFormInstance(Key, TenantId), XML
 * text; submitting one hands it to the handler (WFFormHandler), whose
 * variables complete the task or start the process.
 *
 * The service reads the store and never writes it: every change is an
 * action that calls the engine.
 *
 *   StartProcessInstance(Key, BusinessKey, Variables, TenantId)
 *   CorrelateMessage(Name, BusinessKey, ProcessInstanceId, Variables, TenantId)
 *   Tasks(id)/WorkflowKit.Complete(Variables), .Claim(UserId),
 *       .Unclaim, .Assign(UserId)
 *   ProcessInstances(id)/WorkflowKit.Suspend, .Activate, .Cancel(Reason),
 *       .SetVariables(Variables), .RemoveVariables(Names),
 *       .StartActivity(ActivityId, ActivityInstanceId, Variables),
 *       .CompleteAdHocSubProcess(ActivityInstanceId)
 *       -- the last two in the instance's ad-hoc subprocess of that
 *       activity instance, whose EnabledActivities(ActivityInstanceId)
 *       say what can start
 *   Tasks(id)/WorkflowKit.SubmitForm(Instance)
 *   SubmitStartForm(Key, BusinessKey, Instance, TenantId)
 *   Deploy(Name, Resources, TenantId)
 *
 * Cases are worked through it as through WFCaseService:
 *
 *   CreateCaseInstance(Key, BusinessKey, Variables, TenantId)
 *   CaseExecutions(id)/WorkflowKit.ManualStart(Variables), .Disable,
 *       .Reenable, .Complete(Variables), .Terminate, .Close,
 *       .SetVariables(Variables), .RemoveVariables(Names), .Occur (a
 *       user event listener), .PlanItem(PlanItemId, Variables) (one of
 *       its DiscretionaryItems())
 *
 * A case's human tasks are Tasks, worked as a process's are.
 *
 * External tasks are worked through it as through WFExternalTaskService,
 * by workers anywhere:
 *
 *   FetchAndLock(WorkerId, MaxTasks, Topics)
 *       Topics a JSON object of topic to lock duration in seconds; the
 *       tasks locked, a JSON array: each task's ExternalTaskId, Topic,
 *       ProcessInstanceId, ProcessDefinitionId, TenantId, BusinessKey, ActivityId,
 *       Retries, ErrorMessage, Priority, LockExpiration and Variables,
 *       those visible at the task (a date as ISO 8601 text, bytes as
 *       base64)
 *   ExternalTasks(id)/WorkflowKit.Complete(WorkerId, Variables),
 *       .HandleFailure(WorkerId, ErrorMessage, Retries, RetryTimeout),
 *       .HandleBpmnError(WorkerId, ErrorCode, Variables),
 *       .ExtendLock(WorkerId, Duration), .Unlock, .SetRetries(Retries)
 *
 * RetryTimeout and Duration are seconds. A failure with no retries left
 * raises an incident (Incidents, its Configuration the task's id), which
 * SetRetries above 0 resolves. A worker that does not hold the lock is
 * answered 409.
 *
 * An instance that is not XML, or that the handler refuses, answers 400;
 * a form without a handler, 500.
 *
 * Variables given are a JSON object (Edm.Untyped). An engine error answers
 * with its status: 404 for what is not there, 409 for what its state does
 * not allow, 400 for the rest of what the caller got wrong.
 *
 * Who is asking is the service's authenticator's (HTTPServerKit's
 * HSAuthentication.h):
 * the principal's subject is the user, the groups claim their groups, and
 * every claim theirs to match (WFIdentity.h). With a principal, what a
 * caller sees and does follows the processes:
 *
 *   Tasks               theirs, or unclaimed and offered to them -- by
 *                       candidate user, group, or a claim a candidate
 *                       group name:value names
 *   ProcessDefinitions  those they may start (candidate starters); all,
 *                       for a process that names none
 *   Claim, Unclaim      for themselves; Assign, to themselves
 *   StartProcessInstance, SubmitStartForm   what they may start
 *
 * and a scope of the principal's lifts each limit, for whoever operates
 * the engine: WFODataScopeReadAllTasks, WFODataScopeAssignTasks,
 * WFODataScopeReadAllDefinitions, WFODataScopeStartAny.
 *
 * Every row has the TenantId of its deployment (WFRepositoryService.h);
 * null for none. A principal with a tenants claim works for those tenants
 * alone: it sees their rows and those of no tenant in every set, acts on
 * those alone, fetches their external tasks, and names one of them, or
 * none, as an action's TenantId (another is answered 403). Naming none, a
 * key is looked up among its tenants' and the shared definitions, its own
 * picked first; Deploy deploys for its only tenant, and needs TenantId
 * when it has several. A principal without the claim is not limited: a
 * TenantId it names is looked in alone, and naming none, a key any one
 * tenant deployed is found.
 *
 * What a caller may do at all is the scopes its identity provider grants
 * it, each naming what it allows, as $metadata says (Capabilities
 * restrictions' Permissions; ODataKit checks them before anything runs):
 *
 *   Tasks.Work          the task list: Tasks, Forms, the ProcessDefinitions
 *                       one may start; claiming, completing, submitting
 *                       forms; starting what one may
 *   Operations.Read     every other set, a definition's Bpmn(), an
 *                       instance's ActiveActivities() and
 *                       EnabledActivities()
 *   Operations.Manage   the rest of the actions: on instances, jobs and
 *                       definitions, CorrelateMessage
 *   Deployments.Create  Deploy
 *   ExternalTasks.Work  a worker's: ExternalTasks, FetchAndLock and what
 *                       the worker holding a lock does with it; Unlock
 *                       and SetRetries are Operations.Manage
 *   Cases.Work          a case worker's: CaseDefinitions, CaseExecutions,
 *                       the case instances' Variables, and the case
 *                       actions, which Operations.Manage allows too
 *
 * The service requires a signed-in caller: without an authenticator, or a
 * principal, a request is answered 401.
 */
WORKFLOWKITODATA_EXPORT NSString * const WFODataScopeWork;                /* Tasks.Work */
WORKFLOWKITODATA_EXPORT NSString * const WFODataScopeOperationsRead;      /* Operations.Read */
WORKFLOWKITODATA_EXPORT NSString * const WFODataScopeOperationsManage;    /* Operations.Manage */
WORKFLOWKITODATA_EXPORT NSString * const WFODataScopeDeploy;              /* Deployments.Create */
WORKFLOWKITODATA_EXPORT NSString * const WFODataScopeExternalWork;        /* ExternalTasks.Work */
WORKFLOWKITODATA_EXPORT NSString * const WFODataScopeCaseWork;            /* Cases.Work */
WORKFLOWKITODATA_EXPORT NSString * const WFODataScopeReadAllTasks;        /* Tasks.ReadAll */
WORKFLOWKITODATA_EXPORT NSString * const WFODataScopeAssignTasks;         /* Tasks.Assign */
WORKFLOWKITODATA_EXPORT NSString * const WFODataScopeReadAllDefinitions;  /* ProcessDefinitions.ReadAll */
WORKFLOWKITODATA_EXPORT NSString * const WFODataScopeStartAny;            /* ProcessInstances.StartAny */

@interface WFODataService : NSObject

/* A service over the engine's store, answering under the root; it keeps
 * the engine. Set anything else on it before its first request. A
 * principal's groups are its "groups" claim. */
+ (ODataService *)serviceForEngine:(WFProcessEngine *)engine serviceRoot:(NSURL *)serviceRoot;
/* The same, the groups in the claim of this name. */
+ (ODataService *)serviceForEngine:(WFProcessEngine *)engine
                       serviceRoot:(NSURL *)serviceRoot
                       groupsClaim:(NSString *)groupsClaim;
/* The same, a principal's tenants in the claim of this name ("tenants"
 * in the others). */
+ (ODataService *)serviceForEngine:(WFProcessEngine *)engine
                       serviceRoot:(NSURL *)serviceRoot
                       groupsClaim:(NSString *)groupsClaim
                      tenantsClaim:(NSString *)tenantsClaim;

@end
