# Execution model

Status: adopted and implemented, steps 1 to 5; what each step left out is noted under Implementation order. Replaces the token-marking model of
`persistence-design.md`, which describes the code as it stands today.

## Reference, and the clean-room rule

WorkflowKit follows the design of **Camunda 7**: an execution tree persisted
as ordinary rows, commits at wait states, asynchronous continuations, a job
executor with retries and incidents, external tasks, and history levels. When
a construct's behaviour is in question, Camunda 7's documented behaviour
settles it, and the BPMN 2.0 specification settles what Camunda leaves open.
Deviations are listed at the end, each with its reason; there should be few.

**Clean room.** WorkflowKit is to be licensed under the LGPL (2.1 or similar).
Camunda 7 is Apache-2.0, which is incompatible with GPLv2-family licences, so
nothing is taken from its source. We work from its public documentation, its
observable behaviour, and the specification. No code, SQL, or documentation
text is copied, and entity and class names are our own. Where this document
names Camunda concepts (execution, activity instance, wait state, async
continuation, job, external task, incident), those are the domain's terms,
not its code.

## Services

The engine is used through one object and six services, split the way the
reference splits them:

| Service | Covers |
|---|---|
| `repositoryService` | Deployments, process definitions, versions, BPMN resources |
| `runtimeService` | Starting instances, correlating messages, signalling, variables, suspension |
| `taskService` | User tasks: query, claim, assign, complete, task variables |
| `externalTaskService` | Fetch-and-lock by topic, complete, fail (with retries), BPMN error, extend lock |
| `managementService` | Jobs, retries, incidents, the job executor |
| `historyService` | Finished and running history, by level |

`WFProcessEngine` is built with a Core Data store description and owns the
job executor.

**Over HTTP**, `WorkflowKitOData` (in `OData/`) serves the same state as an
OData service, through ODataKit's `ODataService` over the engine's store.
What it serves is the model's `API` configuration -- tasks, process
instances, definitions, and their history -- with what the engine keeps
for itself left out of each (`OData.served` `NO`): the execution tree
below a process instance, locks, flags. It reads the store and never
writes it: every change is an action that calls a service -- start an
instance, correlate a message, claim, assign or complete a task, suspend,
activate or cancel an instance, set or remove its variables. Its types
are static: a variable is an entity of its own, an instance's
(`ProcessInstances(id)/Variables`), with its value in the property of its
type, so tasks are filtered by variables as by any navigation
(`ProcessInstance/Variables/any(v: ...)`). A task's form is
served as a row with its XForms document (`Forms`), a task linking to its
own, and its instance comes and goes as XML through the form's handler
(`FormInstance()`, `SubmitForm`, `SubmitStartForm`).

Who may use the API is twofold. What a caller may do at all is the OAuth
scopes its identity provider grants, named for what they allow
(`Tasks.Work`, `Operations.Read`, `Operations.Manage`,
`ExternalTasks.Work` for workers, and `Cases.Work` for case workers), declared on the sets and operations and checked by
ODataKit before anything runs. Which rows it sees is the processes': a
person's tasks and those offered to them, and the definitions they may
start, matched by user, group or claim; a few scopes lift those limits for
operators. The service requires a signed-in caller.

## Repository

A **deployment** is a named set of resources: the BPMN XML files. Deploying
parses each process into an immutable `WFProcessDefinition` graph. The engine
**assigns versions**: a process key's first deployment is version 1, and each
deployment whose content differs is the next version. Content that is
identical to the latest version is not deployed again (duplicate filtering).
New instances start on the latest version. Running instances stay on theirs.

An application deploys only what wf-build built, as it launches
(`docs/deployments.md`). A launch stores its deployments in one
transaction or none. A built deployment it no longer ships is withdrawn:
its definitions are suspended, and it is activated if a later launch ships
it again. A migration plan shipped beside a process moves the instances of
its older versions.

A definition is loaded from its stored BPMN when it is first needed and then
cached, so an engine that restarts needs nothing re-deployed. This needs the
BPMN writer and reader to be lossless for everything we support (phase 2).

## The execution tree

An **execution** is a path of control through a process instance. Executions
form a tree whose root is the process instance itself.

- **Scope executions** carry variables, event subscriptions and jobs. They
  exist for:
  - the process instance;
  - an embedded subprocess;
  - an activity with boundary events;
  - a multi-instance body;
  - an activity with input and output mappings.
- **Concurrent executions** exist when a scope has more than one path
  running: after a parallel or inclusive split, or when an activity with a
  boundary event runs beside its siblings. The scope's own execution then
  goes inactive and parents one concurrent child per path.
- **Compaction.** When a scope is back to one path, its tree is compacted:
  the last concurrent child is folded back into the scope execution. Which
  execution carries on is therefore an implementation detail. This is the
  reference's documented behaviour, and callers must not rely on execution
  ids staying the same across a join.
- **Activity instances** give the state-oriented view: one per running
  activity, nested by BPMN scope. They are what the API reports, and what
  history records. Their relation to executions is many-to-one.

A **multi-instance activity** runs under a **body**: a scope execution
under the arriving path, marked as the body, holding `nrOfInstances`,
`nrOfActiveInstances` and `nrOfCompletedInstances` as its own variables and
the activity's boundary subscriptions and timers. Each instance is a scope
execution under the body with its own `loopCounter` and element variable,
running the activity as it would run once. A finishing instance does not
take the outgoing flows: the body counts it, evaluates the completion
condition, and starts the next instance (sequential) or, when the
condition holds or none is left, cancels what still runs and lets the path
leave the activity. Instances finishing at once conflict on the body's
counters rather than lose a count.

An **event subprocess** waits on its scope execution: when a scope starts
-- the process instance, a subprocess, one instance of a multi-instance
subprocess -- its event subprocesses' message and signal starts subscribe
and their timers are set on that execution, and they go when it does.
Interrupting, the start cancels the scope's paths and whatever the scope
execution was doing, and the scope execution runs the event subprocess;
when that ends, so does the scope. Non-interrupting, a new concurrent path
runs it; if the scope execution was itself the scope's one path, that path
moves into a concurrent child first, taking its tasks, jobs, waits and
called instance and leaving the scope's own waits behind. An error walks
out through the scopes and, at each, tries the scope's error event
subprocesses before the error boundaries of the activity around it; an
error from inside an event subprocess skips its own scope's.

**Errors and escalations** travel the same way (`propagate`): outward
through the scopes, at each trying the scope's event subprocesses, then the
boundary events of the activity around it, then out of a called instance
to its call activity. An escalation is not critical: whether or not
something catches it, a thrower that was not interrupted goes on.

**Compensation** is kept as event subscriptions of type `compensate` on
the scope execution: one per completed activity with a compensation
handler (per instance, for multi-instance). A completing subprocess moves
its own up to its scope, noting itself as where they came from, unless it
has a handler of its own. A compensation throw moves the matching ones
onto the throwing execution as a queue and runs each handler in a child
execution of it, newest first; when the last is done, the thrower goes on
or its path ends. Handlers see the variables of the scope as they are
now, not a snapshot from when the activity completed.

A subprocess with a **compensation event subprocess** keeps its scope
execution when it completes, as an **event scope**: out of the tree (no
parent; it hangs off the scope execution where the subprocess's
compensation waits, through its own relationship, and goes with it),
holding the subprocess's variables as it left them -- an instance's own
copied in, for a multi-instance one -- and the compensations waiting in
it. The subprocess's compensation subscription names it. Compensating the
subprocess makes the event scope a compensation execution of the thrower,
which runs the event subprocess in it; when that ends, so does the event
scope. A compensation throw in an event subprocess compensates the scope
around it -- here, the event scope -- and an interrupting event subprocess
keeps the compensations of the scope it interrupts.

A **transaction** is an embedded subprocess whose cancel end event cancels
it. The cancel takes the compensation subscriptions off the transaction's
scope execution -- off each instance's, for a multi-instance one -- and
interrupts the transaction through its cancel boundary event, as any
interrupting boundary does. Subprocesses in it that were still running go
with their own subscriptions. The taken subscriptions are queued on the
path at the boundary event, which works through them as a compensation
thrower does and then leaves through the boundary's flows; with
`asyncBefore` on the boundary, a job starts on the queue.

A **call activity** starts another process instance, with a tree of its
own. Its root points at the execution at the call activity (the super
execution), which points back at it; both are Core Data relationships, and
removing the calling execution removes the called instance. The called
instance starts in the calling command and runs to its own wait states
there. When it ends, the call activity's outputs are evaluated against its
variables and the calling execution leaves the activity, in the same
command. A BPMN error nobody in the called instance catches continues at
the call activity, as if thrown there. Commands on the called instance may
touch the caller's executions; optimistic locking turns a race with a
command on the caller into a conflict and a retry.

Parallel joins wait by making each arriving execution inactive at the join.
The join fires when every incoming flow has an inactive execution in the same
scope. The inclusive join fires when no execution in the scope can still
reach it, per the specification's OR-join, which the reference approximates
the same way.

## How the engine advances

Behaviour lives in objects, one class for each way an element works, made
for the element and the command that runs it (`+behaviourOf:command:`):
gateways (`WFGatewayBehaviour`), tasks (`WFTaskBehaviour`), events
(`WFEventBehaviour`), subprocesses, call activities, and multi-instance
bodies and loops. `docs/DESIGN.md` has a card for each.

- `-execute:` enters the element; a gateway's `-arrive:` brings a path to it.
- A wait state is resumed by what it waits for: an event's subscription
  firing (`-triggeredOn:subscription:`), a task completed.
- An activity is left by taking outgoing transitions.

The engine never recurses through the graph. It keeps an **agenda** of small
operations (start activity, take transition, end activity, create scope,
destroy scope, notify listeners) and runs them in a loop until the agenda is
empty. At that point every execution is at a wait state or has ended.

A **command** is one call into the engine:
- start an instance;
- complete a task;
- correlate a message;
- execute a job;
- complete an external task.

Each command runs in its own Core Data context. It runs the agenda to
completion and saves once. That save is the transaction.

- **Wait states** (commits) by default:
  - user task and receive task;
  - message, timer and signal catch events;
  - the event-based gateway;
  - an external service task.
- **Asynchronous continuations.** `asyncBefore` and `asyncAfter` on any
  activity add a commit boundary: the command stops there and leaves a job
  that continues from that point.
- **Failure rolls everything back.** An unhandled failure discards the
  context, which leaves the instance at its last commit. Side effects outside
  the database are not undone, which is why I/O belongs in external tasks or
  behind an async continuation.
- **Optimistic locking.** Every row carries a version (Core Data's `Z_OPT`),
  and a save that loses a race fails with a conflict and changes nothing. The
  job executor retries a conflicted job without spending a retry. An API
  caller gets the error and decides whether to retry.

There is no per-instance queue. Commands on one instance may run
concurrently; conflicts are what optimistic locking is for. Exclusive jobs
keep the common case free of them.

## Service tasks

A service task is either of two kinds, as in the reference:

- **Delegate.** An in-process `WFActivityDelegate` runs *inside* the command,
  synchronously, and its failure rolls the command back. It is meant for
  quick, local work. Combined with `asyncBefore`, it runs from a job with
  retries.
- **External task.** The task waits under a **topic**. Workers fetch and lock
  tasks for a topic, with a worker id and a lock duration. A worker then does
  one of:
  - completes the task, with variables;
  - reports a failure, with the retries left and a retry delay; when retries
    reach zero, an incident is raised;
  - reports a BPMN error, which the task's error boundary events can catch;
  - extends its lock.

  Tasks have priorities.

The asynchronous `WFServiceTaskHandler` of today becomes an **in-process
external-task worker**: the engine fetches and locks for the handler's
topics and calls it on the worker queue. So the handler API survives, and a
worker in another process works the same way, through the same service.

## Jobs and the job executor

A job is one of:
- a **timer**, for a timer event;
- an **async continuation**, before or after an activity;
- **asynchronous event handling**, added later.

Each job has:
- a due date and a priority;
- **retries**: three attempts by default, or as a retry cycle such as
  `R5/PT5M`;
- a lock owner and a lock expiry;
- an exclusive flag, on by default;
- the last failure's message and details.

The job executor:

1. **Acquires** jobs that are due, unlocked (or whose lock has expired), have
   retries left and whose instance is not suspended. It locks them with its
   owner id and an expiry, ordering by priority when that is configured.
2. **Executes** each job as its own command. Exclusive jobs of the same
   process instance run one after another, never side by side.
3. **On failure,** it rolls back the job's command, and in a separate
   transaction decrements retries, records the failure and unlocks the job,
   due again after the retry cycle's delay. When retries reach zero it
   raises an **incident**. Setting retries again resolves it.

On a single node the owner is the process. Several nodes share the job table
the same way, with no further design needed.

## Variables

Variables live on scope executions and, for task-local values, on tasks.
- **Reading** walks up the scope chain.
- **`setVariable`** updates the variable in the nearest scope that has it,
  and otherwise creates it on the process instance.
- **`setVariableLocal`** always writes to the current scope.
- **Input and output mappings** copy values between an activity's scope and
  its parent.

A variable row stores:
- a type tag: string, boolean, integer, double, date, bytes, null, or JSON
  for arrays and dictionaries;
- the value in typed fields (text, integer, double, bytes).

So variables can be queried, and read by a worker in any language.

## Events and correlation

Waiting catch events are **event subscriptions**: type (message, signal,
and later compensation and conditional), event name, execution, activity.

A message is correlated by:
- its name;
- the process instance's **business key**;
- equality on process variables;
- its **conversation keys**: the values the message gives the correlation
  properties of the recipient's collaboration, which the instance keeps as
  root variables of the properties' names the first time it sends or
  receives such a message.

It can also start an instance through a message start event. Business key
plus variables replaces today's separate correlation table.

A message thrown by an event or sent by a send task goes along the
**message flows** from its element to other processes of the same file,
in the same command: to the one instance waiting where the flow ends,
matched by the conversation keys or else the sender's business key, or,
with none waiting, to a new instance on the target's message start. No
receiver or more than one fails the command. The engine's delegate hears
of every message thrown, after commit. `WFMessageCorrelation`, a
collaborator of the command, does all of this, for the runtime service's
`correlateMessage:` too.

A **multiple** event's parts are events under its id. Catching, any part
fires it, or with `parallelMultiple` all of them. Throwing, its message
and signal parts go first, then the one escalation, compensation, error,
terminate or cancel part acts as that event alone would.

Timers are jobs. Boundary events subscribe on the host activity's scope
execution, and interrupting ones cancel that scope.

## User tasks

A task row holds:
- name, definition key, assignee;
- candidate users and groups (identity links);
- due date, follow-up date, priority, creation time;
- its execution and process instance.

Completing a task signals its execution. Identity management itself (users,
groups, passwords) is out of scope: who is asking arrives as a
`WFIdentity` -- a user, groups and claims, from an API's sign-in -- which
is matched against what a process names. A candidate group may name a claim
(`department:purchasing`) rather than a group, so that a process names what
a person is, not an organization's group names; candidate starters work the
same way. Assignees and groups are plain strings,
resolved by the application: a query for a candidate user takes that
user's groups as an argument. Claiming a task someone else holds fails.

**Queries** (`WFTaskQuery`) find open tasks by what the task holds, who
it is offered to, its process, and its process instance's variables,
sorted and paged. A query is one fetch: its conditions are one predicate
over task rows, so the store evaluates it, and a variable condition is a
subquery over the variables of the task's process instance, reached by a
relationship from the task to the instance's root execution. It asks the
instance's own variables, not a scope's inside it. A variable row keeps
its value in the column of its type -- text, JSON, a number (every number
as a real, a whole one exactly as well), a boolean, a date, data -- so a
condition is typed by its value and compared in that column. The same predicate serves
whatever else filters tasks by variables, such as an API.

**Forms** are XForms documents, reached as Camunda 7 reaches its forms: a
user task or a start event has a form key, fields (`camunda:formData`), a
handler (`camunda:formHandlerClass`), or several. A key
`embedded:deployment:<resource>` names a document deployed with the
process; fields generate one; any other key the application resolves.
Documents are stored beside their definition at deployment. The engine
renders nothing and runs no XForms: a form's *handler* gives the instance
it opens with and decides what a submitted instance does -- which of the
few variables the process runs on it sets -- or refuses it, and the
engine sets those variables as it completes the task or starts the
process. Fields have the engine's own handler, which fills and checks
their flat instance; any richer form has one of the application's, which
keeps the rest of what is submitted where it belongs.

**Input/output mappings** make an activity a scope: its inputs are its
own variables, set as it is entered, and its outputs are evaluated in
that scope when it completes normally -- a task or call activity as its
scope execution is removed, a subprocess as its scope ends, an instance
of a multi-instance activity as its body counts it.

**Suspension** is a flag on every row an instance owns -- executions,
tasks, jobs, external tasks -- set across the instance and the instances
it called, so each place that picks work up filters on its own table.
A suspended definition is checked where any instance starts.

## Cases

A CMMN case runs on case executions (`WFCaseExecution`), a tree beside the
process's: the case instance at the root, then one execution per plan
item instance, each in its lifecycle's state. There are no tokens and no
flows. What moves a case is a transition -- a plan item created, enabled,
started, completed, terminated, exited, or a variable of the case
changed -- and each transition is offered to the sentries of the live
executions, which remember the on parts that have happened
(`satisfiedParts`). A sentry whose parts have all happened, and whose if
part holds, enters its available plan item or exits its live one. A
stage looks again at whether it is done after each of its plan items
completes, terminates or is disabled.

The case instance holds the case's variables; plan items have none of
their own. A plan item's execution goes once it is completed or
terminated, and its history keeps the last state; the case instance stays
until a case worker closes it. Each task's work is a BPMN element the
reader builds (a user task, a call activity, a business rule task), so
human tasks are ordinary task rows, and process and case tasks call as a
call activity does. A process started by a process task points back at
the case execution (`superCaseExecutionId`); a case started by a call
activity points back at its execution (`superExecutionId`). A case worker's
call runs as one command, as any other.

## History

History is written in the same transaction as the runtime change, at the
configured level:

| Level | Records |
|---|---|
| NONE | nothing |
| ACTIVITY | process instances, activity instances, task instances, case instances and their plan items' instances |
| AUDIT (default) | the above, and the latest value of each variable |
| FULL | the above, every variable update, incidents, and a job log |

Runtime rows are deleted when their instance ends, so runtime tables stay
small. History is kept until a history time-to-live removes it.

## Core Data model

A new `Model/WorkflowKit.xcdatamodeld`. Relationships are Core Data
relationships, so a command faults in only the executions it touches.

| Group | Entities |
|---|---|
| Repository | `WFDeployment` (built by wf-build, withdrawn), `WFResource` (BPMN bytes), `WFDefinitionRecord` (key, version, deployment, resource, suspended), `WFCaseRecord`; `WFProperty` `deployments`, the row every launch's batch writes |
| Runtime | `WFExecution` (parent/children, process instance, activity id, activity instance id, active, concurrent, scope, business key, suspended, super execution and called instance), `WFVariable`, `WFTask`, `WFIdentityLink`, `WFEventSubscription`, `WFJob`, `WFExternalTask`, `WFIncident`, `WFCaseExecution` |
| History | `WFHistoricProcessInstance`, `WFHistoricActivityInstance`, `WFHistoricTaskInstance`, `WFHistoricVariable`, `WFHistoricVariableUpdate`, `WFHistoricIncident`, `WFHistoricJobLog`, `WFHistoricCaseInstance`, `WFHistoricCaseActivityInstance` |

## BPMN extensions and expressions

**Extensions.** Settings BPMN has no attribute for are read and written in
Camunda's `camunda:` namespace:
- `asyncBefore`, `asyncAfter`, `exclusive`;
- `type="external"` with `topic`;
- `assignee`, `candidateUsers`, `candidateGroups`, `dueDate`;
- `failedJobRetryTimeCycle`;
- input and output mappings.

Files from Camunda Modeler therefore run unchanged. A `wf:` attribute is
added only where the reference has nothing equivalent, and there should be
very few.

**Expressions are FEEL**, the expression language standardised with DMN.
Where an expression appears, the file says which language it is in:
- the definitions' `expressionLanguage`;
- an expression's own `language` attribute;
- or the `=` prefix Camunda 8 files use.

The engine implements FEEL's core the usual way: a lexer, a recursive
descent parser with one method per precedence level, a tree whose nodes
print themselves back as canonical FEEL, and an evaluator that walks it,
with decimal numbers and FEEL's null semantics. `WorkflowKit-BPMN-Subset.md`
lists what is in. A condition is a handful of nodes evaluated once per
gateway pass, so the tree is walked directly; compiling it to bytecode for
a small stack machine is the next step if measurement ever calls for it,
and the tree is the seam for it.

For Camunda 7 files there is also a **compatibility subset of the `${...}`
syntax**: comparisons, `&&`, `||`, `!`, property paths and `+ - * /` (so
the usual `${nrOfCompletedInstances/nrOfInstances >= 0.6}` runs), with no
method calls or bean lookups. It exists only so those files run, and it is not
extended beyond that.

**XPath is an option** as a second language. It is the specification's
default, and XFormsKit (`../XFormsKit`) already has a solid XPath
interpreter that could evaluate it over the variables. It is not planned;
it is noted because it would cost little.

The BPMN 2.0 specification's own default expression language is XPath,
which executable engines have almost never implemented. Camunda 7 inherited
`${...}` (the Java EE Unified Expression Language) from Activiti, which
predates FEEL; Camunda 8 moved to FEEL.

## Deviations from the reference

- **No Java.** Delegates, listeners and scripts are Objective-C objects found
  by key. No JavaScript.
- **No identity service.**
- **One node first.** The job executor is written for many, but only one is
  tested.
- **`asyncAfter` with several outgoing flows**, which the reference's
  documentation leaves open: the node finishes in the current transaction
  -- a join fires, a task completes -- and one job takes its outgoing flows,
  evaluating their conditions when it runs. Refused on an event-based
  gateway, which waits for its events.
- **Signals are thrown synchronously**, within the throwing transaction;
  the reference's asynchronous throw and `camunda:in` variable passing on
  signal events are not supported yet. `runtimeService` signals carry
  variables to every receiver.
- **Priorities are whole numbers.** `camunda:taskPriority` as an
  expression is refused on deployment.
- **Call activities pass variables only by name.** `camunda:in` and
  `camunda:out` take `source`/`target`, `variables="all"`, and the business
  key; `sourceExpression`, `local="true"`, mapping delegates, the
  `versionTag` binding and expressions in `calledElement` are refused on
  deployment. An error uncaught all the way up ends the throwing path in the
  called instance, as for any uncaught error.
- **Multi-instance asynchronous continuations** are the activity's, on
  each instance; `camunda:asyncBefore` and `asyncAfter` on the loop
  characteristics (the body's) are refused for now. A sequential loop
  reads its collection again for each instance.
- **Timers:** a date and time without an offset is taken as UTC; cron
  cycles are refused. A cycle's next firing is counted from when the last
  was due, not from when it ran.
- **Deleting a called instance** is refused; the instance that called it
  is deleted instead, taking it along. Deleting fires no listeners.
- **History cleanup** runs on demand (`cleanUpHistory:`) or every
  `historyCleanupInterval` seconds, not in a daily batch window, and only
  by end time. A definition without `camunda:historyTimeToLive` keeps its
  history; the reference requires one on every deployment.

## Implementation order

Each step lands with the existing scenarios passing again on GNUstep and
macOS:

1. ~~**Repository.** The new model's repository entities, deployment with
   engine-assigned versions and duplicate filtering, and definitions loaded
   back from stored BPMN.~~ Done, with standard BPMN reading and writing for
   the current subset.
2. ~~**Core.** Executions, the agenda and behaviours for today's subset,
   commands with one context and one save, optimistic locking, scoped
   variables, tasks, event subscriptions, business-key and variable
   correlation.~~ Done. So that nothing the token engine did was lost, it
   also brought forward what the existing scenarios needed from later
   steps: timer jobs with a basic executor (acquire, then execute), external
   tasks with the in-process worker and three attempts, message start
   events, and history of process instances and latest variable values.
   Still to come in those steps: retry cycles and incidents, async
   continuations, the external task service, timer start events, and the
   rest of history.
3. ~~**Jobs.** Timers, async continuations, exclusive execution, retries,
   retry cycles and incidents.~~ Done, with timer start events and
   `managementService` (jobs, incidents, running a job, giving retries
   back), and `jobExecutorActive` for stepping through jobs in tests.
   Later completed: `asyncAfter` on gateways and async continuations on
   boundary events (see Deviations for how `asyncAfter` behaves).
4. ~~**External tasks.** Fetch-and-lock, the in-process worker behind
   `WFServiceTaskHandler`, and BPMN errors from workers.~~ Done:
   `externalTaskService` fetches and locks by topic (priority, then age),
   completes, reports failures with a retry timeout and BPMN errors,
   extends and releases locks, and gives retries back, resolving the
   incident. The in-process worker is a client of it. Later completed:
   `camunda:taskPriority` on tasks and processes (whole numbers), and the
   variables a fetch returns, per topic.
5. ~~**History**, by level.~~ Done: process, activity and task instances
   (canceled ones marked), latest variable values, and at FULL every
   variable update, incidents from open to resolved or deleted, and the
   job log. Later completed: `camunda:historyTimeToLive` with cleanup of
   what outlived it, and the level recorded in the store, which refuses an
   engine configured otherwise.

The token engine is removed at step 2. After that come standard BPMN
reading (phase 2) and the remaining constructs (phase 5), each one following
the reference's documented behaviour. Phase 5 so far: signal events and
terminate end events; call activities (bindings, `camunda:in`/`out`,
business key, errors out of the called instance, cancellation with the
caller); FEEL (see above); multi-instance; event subprocesses. Still to
come: escalation and compensation (now in, with error end events). FEEL's
temporal values brought timers
with them: `timeDate`, `timeDuration` and `timeCycle`, literal or
computed, with cycles on timer starts and non-interrupting boundary events
and event subprocesses.
