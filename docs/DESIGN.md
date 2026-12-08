# Design

WorkflowKit's objects are designed by their responsibilities, after
Wirfs-Brock and Wilkerson: each object has a role, knows some things,
decides some things, does some things, and works with a few others. This
document has the roles, where each kind of responsibility goes, and a card
for each main object. `execution-model.md` is the execution model the
objects carry out.

## Roles

| Role | Here |
|---|---|
| **Information holder** | Knows and answers facts: the flow elements, a definition, a decision, the public values the services answer (`WFProcessInstance`, `WFJob`, `WFHistoric*`), the Core Data entities. |
| **Structurer** | Keeps objects in relation and answers questions about the structure: `WFProcessDefinition` (nodes, flows, scopes, reach), the execution tree (`WFExecutionEntity`). |
| **Service provider** | Does one kind of work on request: `WFHistoryRecorder`, `WFDefinitionValidator`, `WFJobScheduler`, `WFConditionWatcher`, `WFMessageCorrelation`, `WFCompensation`, `WFMigration`, the readers and writers, the FEEL parser and evaluator, `WFDeploymentChecker`, `WFStructureAdvisor`, `WFSoundnessChecker`, `WFExtensionAdvisor`. |
| **Coordinator** | Hands work to others and keeps them in step without deciding it: `WFCommandContext`, `WFProcessEngine`. |
| **Controller** | Decides what happens and directs others: the behaviours of the flow nodes (gateways, tasks, call activities, events, subprocesses, multi-instance bodies), a thrown error or escalation, a modification's instructions. |
| **Interfacer** | Translates at a boundary: the services (the engine's API), `WFStore` (Core Data), `WFODataService` (HTTP), `WFBpmnReader`/`WFBpmnWriter` (XML). |

## Where responsibilities go

- **A fact about one object, or a decision it can make alone,** is a
  method of its class, in a prefixed category when the class is public and
  the method is the engine's own (`WFProcessDefinition (WFStructure)`,
  `WFFlowNode (WFStructure)`). The definition answers its own scopes,
  containers and reach; an execution answers its own subtree and ancestry.
- **What a kind of node does with a path** is its behaviour object's:
  one class per kind, chosen once from the node (`WFGatewayBehaviour`,
  `WFTaskBehaviour`, `WFCallActivityBehaviour`, `WFEventBehaviour`,
  `WFSubProcessBehaviour`, `WFMultiInstanceBehaviour`). The command never
  switches on a gateway's, a task's, an event's or a subprocess's kind.
- **Making, finding and removing** is the class's, or the owning
  structure's: a definition is built by `WFDefinitionBuilder` and read by
  `WFBpmnReader`; rows are made and fetched through the command's context.
- **Jobs** are made and run by `WFJobScheduler`; **conditions** that
  wait on variables are watched by `WFConditionWatcher`; **messages** are
  correlated, delivered and sent along message flows by
  `WFMessageCorrelation`; **compensation**,
  and canceling a transaction, is `WFCompensation`'s.
- **History** is written only by `WFHistoryRecorder`. Runtime code tells
  it what happened; it decides what the history level keeps.
- **Services** check their arguments, run one command, and translate rows
  into public values. They decide nothing about execution.
- **The command** runs the agenda, owns the transaction, and offers the
  runtime operations on the execution tree (paths, waits, jobs, listeners,
  variables) that behaviours call. Behaviours see those through
  `WFCommandContext+Runtime.h`; services see `WFCommandContext.h`.
- **Free C functions** only for value arithmetic and what belongs to no
  object: error construction, JSON values, date arithmetic.

## Cards

### WFProcessEngine — coordinator, interfacer

- **Knows:** its store, its services, its delegate, the history level, the
  tracer.
- **Decides:** when a job is due and who runs it (the job executor).
- **Does:** runs a command for a service (`wf_runCommand:of:body:error:`),
  as a span when it traces; delivers messages and signals thrown after
  commit; runs jobs and external-task handlers.
- **Collaborates with:** `WFStore`, `WFCommandContext`, the services.

### The services — interfacers

`WFRepositoryService`, `WFRuntimeService`, `WFTaskService`,
`WFExternalTaskService`, `WFManagementService`, `WFHistoryService`,
`WFDecisionService`, `WFFormService`, `WFCaseService`.

- **Know:** their engine.
- **Decide:** whether the arguments are acceptable (ids, storable
  variables, a tenant).
- **Do:** run one command per call and answer public values made from rows.
- **Collaborate with:** `WFProcessEngine`, `WFCommandContext`, the objects
  a command hands work to (`WFMigration`, `WFProcessInstanceModification`).

### WFCommandContext — coordinator

- **Knows:** its Core Data context, the agenda, what to do after commit,
  the definitions it has loaded, the failure; its collaborators `history`,
  `conditions`, `messages`, `jobs`, `compensation` and `cases`.
- **Decides:** nothing about BPMN that a node's behaviour can decide.
- **Does:** runs the body and the agenda, then saves or rolls back; makes,
  fetches and removes rows; enters and leaves nodes, handing each to its
  behaviour; offers the runtime operations behaviours use (paths, waits,
  listeners, variables, subscriptions, scopes).
- **Collaborates with:** `WFProcessEngine`, `WFHistoryRecorder`,
  `WFJobScheduler`, `WFConditionWatcher`, `WFMessageCorrelation`,
  `WFCompensation`, `WFCaseRuntime`, the node behaviours, `WFStore`, the
  definitions.

### WFHistoryRecorder — service provider

- **Knows:** its command; the history rows it has written or found in this
  command (open activity instances, variables).
- **Decides:** what the engine's history level keeps.
- **Does:** writes and updates every historic row: process and case
  instances, activity and plan item instances, tasks, variable updates,
  jobs, incidents, decisions.
- **Collaborates with:** `WFCommandContext` (rows, the engine).

### WFJobScheduler — service provider

- **Knows:** its command.
- **Decides:** when a timer is next due (date, duration, cycle, repeat),
  and whether a timer start event goes on after it fires.
- **Does:** makes jobs for timers, async continuations and timer start
  events, with their history; runs a job that is due.
- **Collaborates with:** `WFCommandContext`, `WFHistoryRecorder`, the
  timer and duration values.

### WFConditionWatcher — service provider

- **Knows:** its command, the variable changes not yet dispatched, the
  definitions with conditional events.
- **Decides:** whether a condition holds on an execution; which waiting
  conditional events a change concerns.
- **Does:** evaluates conditions, records variable changes, and triggers
  the conditional events they make true.
- **Collaborates with:** `WFCommandContext`, the expressions.

### WFMessageCorrelation — service provider

- **Knows:** its command.
- **Decides:** which subscriptions a message reaches (name, instance,
  business key, variables, and the values it gives the recipient's
  conversation keys); which one receiver a message sent along a message
  flow has, or that it has none or too many.
- **Does:** delivers a message to a waiting subscription or starts an
  instance on a start subscription; keeps the values a message gives an
  instance's correlation properties; sends a thrown message along its
  sender's message flows and tells the engine's delegate.
- **Collaborates with:** `WFCommandContext`, `WFRuntimeService` (which
  asks it to correlate), `WFProcessDefinition` (its message flows and
  correlation keys), `WFRepositoryService` (the target's version).

### WFCompensation — service provider

- **Knows:** its command.
- **Decides:** whether a completed activity's compensation waits (it has
  a compensation handler); where a completed subprocess's compensations
  go, or whether it, or a called instance, stays as an event scope for
  its compensation event subprocess; which handlers a throw runs; which
  cancel boundary event a transaction's cancel end event leaves by.
- **Does:** records compensations, runs the handlers one after another,
  newest first, and cancels transactions.
- **Collaborates with:** `WFCommandContext`, `WFHistoryRecorder`,
  `WFJobScheduler`, `WFProcessDefinition`, `WFExecutionEntity`.

### WFGatewayBehaviour — controller

One subclass per gateway kind: exclusive, parallel, inclusive, complex,
event-based.

- **Knows:** its gateway, the scope it is in, the command.
- **Decides:** whether an arriving path waits or leaves; which outgoing
  flows it takes; when a join is complete (all incoming flows, or nothing
  else that can reach it); a complex gateway's activation and reset.
- **Does:** joins paths, takes flows, arms the waits after an event-based
  gateway, schedules a job for asyncAfter.
- **Collaborates with:** `WFCommandContext` (through its runtime
  operations), `WFProcessDefinition` (reach, flow order).

### WFTaskBehaviour — controller

One subclass per way a task works: plain (manual and none), receive,
decision (business rule), delegate, user, external.

- **Knows:** its task, the command.
- **Decides:** what entering the task does: complete at once, wait for a
  message, evaluate the decision and keep its result, run the delegate (or
  throw its BPMN error), make a user task, or make an external task.
- **Collaborates with:** `WFCommandContext`, `WFHistoryRecorder`,
  `WFDecisionResult` (its mapping).

### WFEventBehaviour — controller

One subclass per place an event has: start, throw (intermediate throw,
link), end, catch (intermediate and after an event-based gateway),
boundary.

- **Knows:** its event, the command.
- **Decides:** what reaching the event does: wait (and on what
  subscription, timer or condition), throw a message, signal, error,
  escalation or compensation, jump to a link, end the path or the scope,
  terminate; what its trigger does when it comes, interrupting or not.
- **Collaborates with:** `WFCommandContext`, `WFJobScheduler`,
  `WFConditionWatcher`, `WFGatewayBehaviour` (the event-based gateway),
  `WFThrownEvent`.

### WFSubProcessBehaviour — controller

One subclass per kind: embedded (a transaction too), ad-hoc, event
subprocess.

- **Knows:** its subprocess, the command.
- **Decides:** how its inside begins and starts; an ad-hoc one's enabled
  activities and whether it completes (its condition, being told to,
  canceling what still runs); an event subprocess's start whether it
  interrupts its scope or runs beside it.
- **Collaborates with:** `WFCommandContext`, `WFProcessDefinition`.

### WFThrownEvent — controller

- **Knows:** what was thrown (BPMN error or escalation, its code), the
  command.
- **Decides:** who catches it: a boundary event, an event subprocess, a
  call activity's caller up the chain, or no one.
- **Does:** propagates it from the throwing execution outwards and hands
  it to the catcher.
- **Collaborates with:** `WFCommandContext`, `WFProcessDefinition`
  (catchers in scope).

### WFMultiInstanceBehaviour — controller

One subclass per kind of loop: a multi-instance body (over a collection
or a cardinality, parallel or sequential) and a standard loop.

- **Knows:** its activity, the command; a collection's items.
- **Decides:** how many instances to make, when the next starts, when the
  completion condition ends the body, what each instance's loop variables
  are, and what a complex behaviour throws as instances complete.
- **Does:** enters the body, starts and completes instances, keeps the
  instance counters, and leaves the body when it is done.
- **Collaborates with:** `WFCommandContext`, `WFExecutionEntity`.

### WFCallActivityBehaviour — controller

- **Knows:** its call activity, the command.
- **Decides:** what to call, with what inputs, and what comes back.
- **Does:** starts the called process (a case through the case commands),
  passes the outputs back when it ends, and calls the variable mapping
  delegate.
- **Collaborates with:** `WFCommandContext`, `WFCallActivity` (its
  mappings, `WFMapping`).

### WFMigration — service provider

- **Knows:** the source and target definitions, which target activity each
  source activity becomes, and which mappings update their event trigger.
- **Decides:** whether a plan holds (same kinds, corresponding scopes,
  boundary events with their activities); whether an instance can move.
- **Does:** moves an instance's executions, tasks, jobs, subscriptions,
  incidents and event scopes onto the target.
- **Collaborates with:** `WFCommandContext`, `WFHistoryRecorder`,
  `WFProcessDefinition`.

### WFProcessInstanceModification — controller

- **Knows:** the process instance and its instructions: start before,
  start after, start on a transition, cancel an activity instance, cancel
  every instance of an activity. Each instruction is an object of its own.
- **Decides:** each instruction where in the tree it applies (the scope
  executions to find or open), and whether the instance, left empty, ends.
- **Does:** applies its instructions in order, each one's work done before
  the next.
- **Collaborates with:** `WFCommandContext`, `WFExecutionEntity`.

### WFProcessDefinition — structurer, information holder

- **Knows:** its nodes, flows, flow order, listeners and attributes; a
  subprocess's inside is a definition of its own; the message flows from
  its elements and its conversations' correlation properties, and what a
  message gives those.
- **Decides:** (`WFStructure`) whether a node is a scope activity, which
  subprocess contains a scope, whether one node can reach another, which
  of a node's incoming flows a path can still take, whether it has a join
  that waits on reach; its start events, which one a start by key takes
  (the only one, else the none start) and which a message, signal or
  condition starts it at.
- **Does:** nothing at run time; it is read-only once built.
- **Collaborates with:** the flow elements.

### Flow elements — information holders

`WFFlowNode` and its subclasses `WFEvent`, `WFTask`, `WFGateway`,
`WFCallActivity`, `WFSubProcess`; `WFSequenceFlow`; `WFMultiInstance`,
`WFStandardLoop`, `WFParameter`, `WFListener`; `WFMessageFlow`,
`WFCorrelationProperty`.

- **Know:** what the BPMN says of them.
- **Decide:** (`WFStructure`) whether two nodes are of the same kind; the
  messages a node sends and waits for; a multiple event's part of a
  trigger and the part that decides how its path goes on; a call activity
  (`WFMapping`) what its inputs and outputs pass; a correlation property
  what a message gives it.

### WFDefinitionBuilder — service provider

- **Knows:** the definition being built.
- **Does:** makes a definition, node by node, for code and for the readers.
- **Collaborates with:** `WFBpmnReader`, `WFCmmnReader`,
  `WFDefinitionValidator`.

### WFDefinitionValidator — service provider

- **Knows:** the nodes and flows built, whether they are an ad-hoc or
  event subprocess's inside, the elements left unread.
- **Decides:** whether the definition is one the engine runs: its starts
  and ends, its flows' ends, its links, each node by its kind.
- **Does:** reports the first problem, or collects every one.

### WFBpmnReader, WFBpmnWriter, WFDmnReader, WFCmmnReader — interfacers

- **Do:** translate between XML and definitions, refusing what the engine
  does not run.

### WFDeploymentChecker — service provider

- **Decides:** what deploying the resources would find wrong, all of it,
  without a store; asked for advice, adds where a process it would take is
  not well-formed or not sound, and the camunda: settings its file has that
  the engine passes over, as advice that stops nothing. Answers a custom
  property of a file's processes through `WFSoundnessChecker`.
- **Collaborates with:** the readers, `WFModelForms`, `WFStructureAdvisor`,
  `WFSoundnessChecker`, `WFExtensionAdvisor`.

### WFStructureAdvisor — service provider

- **Decides:** where a process, and each subprocess as a scope of its own,
  is not well-formed, as El-Saber and Boronat define it (BM-FA 2014,
  Definitions 3 and 4): one start and one end event; one flow out of a
  start or boundary event and into an end event; one flow into and out of
  an activity or intermediate event; a gateway that either splits or
  merges; splits closed by merges of their kind in blocks of one entry and
  one exit (dominators and postdominators of the scope's flow graph),
  exclusive loops and interrupting boundary events merging back allowed;
  every element on a path from the start to an end.

### WFExtensionAdvisor — service provider

- **Knows:** the camunda: attributes and extension elements the reader
  uses, and the modelling tool's own.
- **Decides:** which of a BPMN file's camunda: attributes and extension
  elements have no effect, each said of the nearest element with an id.

### WFSoundnessChecker — service provider

- **Decides:** whether a process, and each subprocess as a scope of its
  own, is sound (BM-FA 2014, Definition 6, with safeness): it can always
  end, no end event is reached twice, no flow holds two tokens, and every
  element can run. Data left out, each decision may take any of its flows.
  The processes of a collaboration that message flows join are explored
  together, with the messages between them: a receiver waiting for a
  message that is not sent, and a message never received, are findings.
  Subprocesses and event subprocesses are scopes inside the process,
  explored with it; errors are caught by the nearest scope that catches
  them.
  Asked about a distribution of tokens (Kräuter et al.'s custom
  properties), whether some run reaches it, or none ever does.
- **Does:** explores every state the scope's tokens can reach, breadth
  first, up to a limit, and names each finding's element with the steps
  that lead to it; answers a custom property with a shortest run that
  reaches it.

### WFStore — interfacer

- **Knows:** the persistent store and the model; which deployments a
  launch built, and which are withdrawn.
- **Decides:** whether a deployment batch was overtaken by another
  launch's (the `deployments` property row both write): then it stores
  nothing and says so as a conflict.
- **Does:** opens, migrates and serves Core Data contexts; keeps the
  deployed definitions, decisions and cases; saves a launch's deployments
  in one batch.

### WFBuiltDeployment — information holder; its repository category — coordinator

- **Knows:** a deployment as wf-build built it: its name, its resources,
  the processes, decisions and cases in them, the migration plans it ships.
- **Decides:** what is wrong with it before it is written: what deploying
  it would be refused for, a plan for a process it lacks or to an activity
  its process lacks.
- **Does:** reads and writes itself as a `.wfdeployment`. Its repository
  category launches what an application ships: stores all of it in one
  batch (again, when another launch overtook it), withdraws what is no
  longer shipped and activates what is shipped again, then runs the
  shipped migration plans.
- **Collaborates with:** `WFDeploymentChecker`, `WFStore`, the repository
  and runtime services, `WFMigrationPlan`.

### WFExecutionEntity — structurer

- **Knows:** its place in the execution tree and what it is at.
- **Decides:** whether it is a process instance; its scope execution, its
  concurrent children, its subtree, the execution of an activity instance
  under it, whether it is under one, whether it waits for an activity,
  whether it is one instance of a multi-instance activity.

### WFDecisionDefinition — information holder, service provider

- **Knows:** its table, literal or boxed expression (or, deployed for a
  decision service, the service), the decisions and knowledge it
  requires, the variable its value goes under.
- **Decides:** which matching rules its hit policy keeps, in what order
  (`PRIORITY`, `OUTPUT ORDER` by its outputs' values).
- **Does:** evaluates itself over variables, its required decisions
  first. Its result maps itself as a business rule task asks
  (`WFDecisionResult (WFMapping)`).

### WFDmnBoxed and its kinds — service providers

`WFDmnLiteral`, `WFDmnTableExpression`, `WFDmnContext`, `WFDmnInvocation`,
`WFDmnList`, `WFDmnRelation`, `WFDmnFunctionDefinition`,
`WFDmnConditional`, `WFDmnFilter`, `WFDmnIteration`.

- **Know:** their parts, as the reader found them.
- **Do:** evaluate themselves over a scope to a FEEL value.

### WFDmnKnowledge — information holder, service provider

- **Knows:** a business knowledge model's parameters and body, or a
  decision service's input data and input and output decisions; the
  knowledge it requires.
- **Does:** is a FEEL function (`-function`) in the scope of what requires
  it; a service evaluates its output decisions over its arguments.

### WFCaseDefinition, WFCasePlanItem — information holders

- **Know:** the case plan model, plan items and sentries; a stage's or
  human task's discretionary items -- tasks, stages, plan fragments and
  the plan items in them -- with their applicability rules and authorized
  roles; the case's roles, and a human task's performer; an event
  listener's timer (a cycle too) and what starts it; the case file's
  items, each the case variable of its name, their children and
  references; the case's input and output parameters, the items they
  bind; a plan item's case execution and variable listeners, a decision
  task's mapped inputs.
- **Decide:** what a case starts with given its inputs, and gives what
  called it (`-variablesFromInputs:`, `-outputsOfVariables:`); which
  listeners an event or a variable's change calls (`-listenersOn:variable:`);
  whether an identity may plan a discretionary item or make
  a user event listener occur (`-isAuthorizedFor:`, through
  `WFIdentity`'s `-isInGroup:`); what creating or deleting a case file
  item's variable is to its parent and to the items referencing it
  (`-caseFileEventsOfVariable:created:`).

### WFCaseRuntime — controller

- **Knows:** its command; how often each plan item has repeated in it.
- **Decides:** when sentries are satisfied, and so when plan items become
  enabled, active, completed or terminated; when a stage or case completes;
  which discretionary items apply now, and to whom; when an event listener
  occurs, and whether a timer's firing is its cycle's last.
- **Does:** makes case instances and plan item executions, moves them
  through their lifecycle, does their work (human tasks, called processes
  and cases, decisions), arms timer listeners, plans discretionary items
  (a plan fragment's plan items into the stage), and keeps the case
  variables, telling the sentries their case file events; calls the
  plan items' listeners on their events and the case's variables'
  changes, and a human task's task listeners, with the case's
  `WFDelegateExecution`.
- **Collaborates with:** `WFCommandContext` (rows, processes it starts),
  `WFJobScheduler` (timer listeners' jobs), `WFHistoryRecorder`,
  `WFCallActivityBehaviour`, the case services.

### FEEL — service providers

`WFFeelLexer`, the parser, `WFFeelNode`, `WFFeelExpression`: a lexer,
a parser to an AST, and the AST's evaluation. `WFFeelFunctionValue` is a
function as a value -- a closure over the scope it was made in, a
business knowledge model, a decision service -- and applies itself to
arguments; `WFFeelTimeValue` and `WFFeelZonedDateTime` are the times
without a date and the dates and times with an offset or a zone.

### WFODataService, WFServerApplication — interfacers

- **Do:** serve the services over OData, with the scopes each set and
  action needs; run the engine as an HTTP server, launching the built
  deployments its settings name. Neither deploys anything else.

## The desk

WorkflowDesk (`Apps/WorkflowDesk`, `Apps/Shared/WD*`) is a client of the
API; its objects keep the same roles.

### The rows (`WDEntities`) — information holders, interfacers

`WDTask`, `WDDefinition`, `WDExecution`, `WDHistoricInstance`
(`WDInstance`), `WDIncident`, `WDJob`, `WDVariable`: the engine's rows as
the API serves them.

- **Know:** what the row says, in the words the desk shows.
- **Decide:** whether a task is claimed, an instance running, an incident
  retryable; a definition's latest version; a variable's last value.
- **Do:** find the rows they go with (a definition's instances, an
  instance's details, a task's form) and call the API's operations on
  themselves (claim, complete, suspend, cancel, retry, start, deploy).
- **Collaborate with:** `WDSession`.

`WDInstanceDetails`, `WDMarks` and `WDForm` are values: an instance's
lists, where instances are on a diagram, a form with its instance.

### WDSession — interfacer

- **Knows:** the server, the model, its contexts.
- **Does:** fetches and calls operations off the main queue, and tells the
  windows when an operation changed something.

### The windows — controllers

`WDTasksWindowController`, `WDOperationsWindowController`,
`WDFormWindowController`, `WDConnectWindowController`.

- **Do:** present the rows and turn each control into one question or
  operation of a row, showing its answer or why it failed. They name no
  API operation and decide no rule.

## The designer

The designer's parts (`Apps/WorkflowDesigner`, `Apps/Shared/WKD*`) and
UDCode's extension (`UDCodeExtension`) keep the same roles. The document's
XML is the carrier: the models are read from it once, every change is made
to the model alone, and the model is written into it only when the document
is asked for -- to save, to check, to show the text.

### WKDElementType, WKDNodeType — information holders

- **Know:** what BPMN says of an element type -- its kind, whether it is a
  shape or a container, its size when first drawn, its title and id
  prefix, the attributes and extensions only it has, whether it holds a
  form or evaluates a decision; the types the palette makes.

### WKDModel, WKDNode, WKDFlow, WKDLane — structurers, information holders

- **Know:** the processes as linked objects (`WKDProcess`, with its top
  lanes), with the diagram's bounds and
  routes: the first process and those the collaboration's pools name,
  each node's process, each pool's process (none for a participant only)
  and its lanes, message flows between nodes or pools; each element's
  typed settings (`WKDSetting`), its definitions and tables; a node's form and
  decision key; a top-level definition by value; a data object
  reference's state, and the data associations reading and writing the
  references (`WKDDataAssociation`); which elements changed or went since
  the last write; whether an id is taken, in the model or in the document.
- **Decide:** what a node may become (`-typesItMayBecome`), whether a
  sequence flow may go from it to another (`-refusalToFlowTo:except:`),
  whether a message flow may join two nodes or pools
  (`-refusalOfMessageFlowFrom:to:except:`, the model's), whether data may
  go between a node and a data object or store
  (`-refusalOfDataAssociationFrom:to:`),
  what goes with it when it moves, is copied or removed
  (`idsGoingWithIt`); whether a pool is a black box (`isBlackBox`: no
  process in the document, its name across its middle, where
  `WKDLaneNameRect` puts it); whether a gateway is a split, a flow directed, and
  a flow's route between its ends' shapes; a data association's route,
  its waypoints while they meet its ends, else straight across.
- **Do:** add and remove nodes, flows, data associations, pools, lanes and
  processes, rename an element and what refers to it, route a data
  association again; make a data object reference's data object, and
  remove those no reference names; give each element's state to the
  journal and take it back, marking what was put back as changed.
- **Collaborate with:** `WKDBpmnReader`, `WKDBpmnWriter` (interfacers),
  `WKDJournal`.

### WKDBpmnReader, WKDBpmnWriter — interfacers

- **Know** (the writer): each element's carrier -- its XML element and its
  diagram element -- and what a type change took out of an element, to put
  it back when the type is changed back.
- **Do:** the reader reads the document into the model once, and again
  after a change made some other way, keeping the objects whose ids last;
  the writer writes the elements that changed or went, where they differ:
  renames with their references, new elements in BPMN's order and
  references in the model's, lanes and the collaboration put back where
  they were, so an undone step writes the bytes it started from.

### WKDJournal — service provider

- **Knows:** for each step, the states of the elements it touched, before
  and after, and the model's own lists; no XML.
- **Does:** records an element's state the first time a step touches it,
  puts the states back to undo or redo a step, and merges a burst of
  nudges into one step.

### WKDEditor — controller

- **Does:** every change to a process, made to the model, one undo step
  each, the model written when the document is asked for: inserting, connecting, moving, deleting,
  renaming, changing a type, a node's form and decision, a default flow,
  data associations (a connection to or from a data object or store, its
  edge rerouted as its ends move),
  a loop, a timer's kind; pools, lanes and participants, each pool's
  process kept round its own nodes and laid out on its own.
- **Collaborates with:** the model, which it asks what is allowed;
  `WKDJournal`, which takes a step back.

### WKDDeployment — service provider

- **Knows:** a process file's directory and the files open beside it.
- **Does:** finds the forms and DMN files it deploys and is checked with,
  and the file a node's form or decision is kept in, making it when there
  is none.

### WKDDmnModel, WKDDmnDecision — structurers, information holders; WKDDmnEditor — controller

- **Know:** a DMN file's decisions, a table's hit policy letter, how the
  engine reads a column's entries and what is wrong with one; what changed
  since the last write, and each element's carrier (the writer's).
- **Decide:** whether a decision may require others
  (`-refusalToRequire:of:`).
- **Do** (the editor): every change to the decisions, one undo step each,
  made to the model and written, as a process's, when the document is
  asked for.

### WKDProperty, WKDColumn, WKDSection, WKDInspection — information holders

- **Know:** which of the model's settings each value the inspector shows
  is, how it is read and set as one change, and what is wrong with an expression
  typed into it; `WKDInspection`, which properties each kind of element
  shows.

### WKDProcessEditor, WKDDecisionEditor — coordinators

- **Know:** one document being edited: its text read into an editor, the
  selection or chosen decision, the engine's problems, and the replay of
  a soundness problem's instance, which any change ends.
- **Do:** choose a decision, making it when the file has none of that id;
  replay a problem that has an instance, its element selected.

### WKDReplay — information holder

- **Knows:** a soundness problem's instance (`WFProblem.trace`, the
  engine's `WFTraceStep`s) and the step shown: where its tokens are, what
  has run up to it, what ran last, and what the replay bar says.
- **Does:** steps back and forward, kept within the instance.

### The parts and the extension — controllers, interfacers

The view controllers (the replay bar, `WKDReplayViewController`, among
them), the canvas, the palette, `WKDProcessCommands`, and
the extension's tabs (`WKUProcessEditorViewController`,
`WKUDecisionEditorViewController`) with `WKUIssues` and `WKUTextEdits`.

- **Do:** present the models and turn each gesture into one question or
  change of a model, an editor or a deployment, showing its answer or why
  it was refused. They decide no rule.
