# WorkflowKit

[![Build](https://github.com/ashalkhakov/WorkflowKit/actions/workflows/build.yml/badge.svg)](https://github.com/ashalkhakov/WorkflowKit/actions/workflows/build.yml)

A **BPMN 2.0 workflow engine** in Objective-C, for **macOS, Linux and
Windows (GNUstep)**. It runs processes, DMN decisions and CMMN cases as
Camunda Modeler draws them: user tasks with forms, service tasks done by
workers, timers, messages, signals, errors, subprocesses, call
activities, transactions and compensation. Each command commits in one
Core Data transaction, in memory, in SQLite, or in PostgreSQL or MySQL.
You can embed it as a library, or run it as `wf-serve`, which serves an
OData API. On top of it sit WorkflowDesk, a task list and operations
app, and a BPMN and DMN designer that runs as a UDCode extension.

![Order fulfilment, one of the example processes](docs/examples/order-fulfilment.png)

## Get it

Download from [Releases](https://github.com/ashalkhakov/WorkflowKit/releases/latest):

| Platform | Download | Contains |
|---|---|---|
| macOS 10.15+ | `WorkflowDesk-macOS-*.zip` | WorkflowDesk, signed and notarized; it updates itself (*Check for Updates…*) |
| Linux x86_64 | `WorkflowKit-*.AppImage` | WorkflowDesk, and `wf-serve` (`./WorkflowKit-*.AppImage wf-serve …`) |
| Windows x64 | `WorkflowKit-*-win64.msi` | WorkflowDesk, with `wf-serve` in its runtime |
| UDCode 0.22.2+ | `workflowkit-*-<platform>.udcx` | The BPMN and DMN designer as a UDCode extension ([docs/UDCODE.md](docs/UDCODE.md)) |
| Any | `UDCode-WorkflowKit-*` | UDCode with the extension already in it, for those who want only the designer |
| Developers | `workflowkit-*-apple.zip`, `workflowkit-*-<os>-<arch>.tar.xz` | The libraries, `wf-serve` and `wf-build`: XCFrameworks for macOS; headers and libraries for Ubuntu 22.04 and MSYS2 CLANG64 |

Every push also uploads unsigned builds to its
[Actions run](https://github.com/ashalkhakov/WorkflowKit/actions).

## Three ways in

Build first ([Building](#building)). Each way takes a few minutes.

### 1. Embed the engine

Open a store, deploy a process, start it, and work its tasks.
[`Examples/PurchaseRequestDemo.m`](Examples/PurchaseRequestDemo.m) does
this end to end, with processes it builds in code:

```objc
WFStore *store = [WFStore SQLiteStoreAtURL:[NSURL fileURLWithPath:@"workflows.sqlite"] error:&error];
WFProcessEngine *engine = [[WFProcessEngine alloc] initWithStore:store];
engine.serviceHandler = services;   // does the service tasks' work
[engine openWithError:&error];

NSData *bpmn = [NSData dataWithContentsOfFile:@"purchase-request.bpmn"];
[engine.repositoryService deployResources:@{ @"purchase-request.bpmn": bpmn } name:@"purchase"
                          filterDuplicates:YES error:&error];

WFProcessInstance *instance = [engine.runtimeService startProcessInstanceByKey:@"purchase-request"
                                                                     variables:@{ @"amount": @1500 }
                                                                         error:&error];
WFWorkItem *task = [[engine.taskService tasksForProcessInstance:instance.processInstanceId] firstObject];
[engine.taskService completeTask:task.taskId variables:@{ @"approved": @YES } error:&error];
```

```sh
make examples && make -C Examples run     # GNUstep
```

An application ships its processes the way it ships a Core Data model.
`wf-build` checks a deployment's directory and compiles it into a
`.wfdeployment` in the app's resources. The engine deploys it at launch,
and tests load the same file
([docs/deployments.md](docs/deployments.md)).

### 2. Run the server

`wf-serve` opens a store, deploys what `wf-build` built, loads plugins,
runs the job executor and serves the OData API. It deploys nothing else:
the API has no deploy. `make -C Server run` builds every example process
and serves them:

```sh
make server && make -C Server run         # http://127.0.0.1:8080/api/
```

```sh
curl -X POST -H 'Content-Type: application/json' \
     -d '{"Key":"purchase","Instance":"<data><reference>PO-1</reference><item>Chairs</item><amount>12</amount></data>"}' \
     http://127.0.0.1:8080/api/SubmitStartForm
curl 'http://127.0.0.1:8080/api/Tasks'
curl -X POST -H 'Content-Type: application/json' -d '{"Instance":"<data><approved>true</approved></data>"}' \
     "http://127.0.0.1:8080/api/Tasks('<TaskId>')/WorkflowKit.SubmitForm"
```

Every change goes through an action that calls the engine: start,
complete, claim, correlate, cancel, and external tasks' fetch and lock.
The API requires a signed-in caller holding the scopes it declares.
Sign-in comes from an OpenID Connect provider, or from a development
user that the example configuration sets and that a real server must
never use. It also serves health, readiness, metrics and OpenTelemetry
traces ([`OData/WFODataService.h`](OData/WFODataService.h),
[`OData/WFODataServer.h`](OData/WFODataServer.h)).

### 3. WorkflowDesk and the designer

**WorkflowDesk** is the desktop client of a `wf-serve`. Its Tasks window
shows your tasks and opens their XForms forms. Its Operations window
shows each definition's instances on the process diagram, with their
variables, history, incidents and jobs, and controls to suspend,
cancel and retry ([its README](Apps/WorkflowDesk/README.md)).

**The designer** is UDCode's BPMN and DMN extension. It edits `.bpmn`
and `.dmn` files as part of an application's project: canvas, outline,
inspector, palette, decision tables, and the forms beside them. Its
Issues navigator shows, as you edit, everything the engine would refuse,
and as warnings where a process is not well-formed: one start and one
end event, splits and merges in blocks, every element on a path from
start to end, and where it is not sound: a join waiting for ever, two
tokens on a flow, an element that can never run (`wf-build -advice` says
the same); a soundness warning chosen is replayed on the canvas, step by
step, its tokens drawn where they are ([docs/UDCODE.md](docs/UDCODE.md)).

## What works

- **Activities**: user tasks with assignees, candidates, due dates and
  forms; service, send, business rule and script tasks done by external
  workers or by host delegates; receive tasks; embedded, event,
  transaction and ad-hoc subprocesses; call activities (bound by key, version or
  version tag, with expressions and variable mappings); multi-instance,
  parallel or sequential; `asyncBefore`/`asyncAfter`.
- **Gateways**: exclusive, parallel, inclusive, event-based and complex.
- **Events**: timers (dates, durations, cycles), messages, signals,
  conditions, errors, escalations, compensation, cancel and terminate, as
  start, intermediate, boundary and end events, interrupting or not; and
  multiple and parallel multiple events of messages, signals and timers.
- **Expressions**: FEEL, DMN's expression language, parsed into a tree.
  The engine also takes Camunda 8's `=` and a subset of Camunda 7's
  `${…}`.
- **Decisions**: DMN 1.1–1.5 decision tables with every hit policy,
  literal and boxed expressions, required decisions, business knowledge
  models and decision services, evaluated by business rule tasks or on
  their own.
- **Cases**: CMMN 1.1 stages, human, process, case and decision tasks,
  milestones, event listeners (user and timer), discretionary items and
  the case file, with sentries, manual activation, required and
  repetition rules, worked through a case service, the OData API, or a
  call activity's `camunda:caseRef`.
- **Forms**: `camunda:formData` fields checked by the engine, and XForms
  documents deployed beside the process, with handlers that build a
  form's instance and read it back.
- **Operations**: suspension, incidents and retries, history at four
  levels with cleanup, instance migration between versions, a stored
  model migrated as the store opens, and a span for every command.
- **Checked**: the 11 example deployments in
  [`Examples/Processes`](Examples/Processes/README.md) run their scenarios
  as tests, and every test runs on all four stores, on macOS, Linux and
  Windows, in CI.

The full list, construct by construct, is the
[BPMN subset](WorkflowKit-BPMN-Subset.md).

## Limitations

- **Not Camunda.** WorkflowKit follows Camunda 7's execution model and
  reads its extensions, but it is a separate engine. It has no Java
  delegates, no scripts (JavaScript, Groovy), no JUEL beyond the
  compatibility subset, and no REST API compatible with Camunda's.
- **Refused on import**: what the engine does not run -- CMMN's roles
  and plan fragments, DMN's Java and PMML functions, among others ([the
  subset](WorkflowKit-BPMN-Subset.md) lists them). The reader names what it
  refuses rather than dropping it. The designer has no CMMN canvas.
- **GNUstep** needs the patched stack from
  [gnustep-patches](https://github.com/ashalkhakov/gnustep-patches) and
  [FreeCoreData](https://github.com/ashalkhakov/FreeCoreData).

## Architecture

```mermaid
block-beta
    columns 3
    desk["WorkflowDesk"]:1
    designer["Designer: UDCode's BPMN and DMN extension"]:1
    app["Your app"]:1
    odataclient["ODataIncrementalStore"]:1
    parts["Designer parts · DiagramKit · XFormsDesignKit"]:1
    space
    serve["wf-serve: WorkflowKitOData · HTTPServerKit"]:3
    engine["WorkflowKit: repository · runtime · tasks · forms · decisions · history · jobs · external tasks"]:3
    bpmn["BPMN and DMN readers and writers"]
    feel["FEEL"]
    store["WFStore: Core Data model, versioned"]
    platform["Apple Foundation and Core Data · GNUstep and FreeCoreData: in memory, SQLite, PostgreSQL, MySQL"]:3
```

The engine is a library with no user interface and no server. A command
(start, complete, correlate, a timer firing) runs on the engine's queue,
moves the process's executions as far as they go, and commits at the
next wait state, all in one transaction. `docs/execution-model.md`
describes the model. The server is an HTTPServerKit application
around it. WorkflowDesk is a client of the server and never links the
engine: it opens the engine's own Core Data model over OData. The
designer reads and writes BPMN as text, and the engine's own reader
checks every edit.

| Path | What |
|---|---|
| `Headers/` · `Source/` | The engine: services, the BPMN and DMN readers and writers, FEEL, the command context, the store |
| `Model/` | The store's Core Data model, in versions |
| `OData/` · `Server/` | The OData API and `wf-serve`, with its example configuration and check |
| `Tools/` | `wf-build`, and `workflow-deployment.make` for a GNUstep app's processes |
| `Apps/WorkflowDesk/` | The task list and operations app |
| `Apps/WorkflowDesigner/` · `UDCodeExtension/` | The designer's parts, and UDCode's extension that hosts them |
| `Apps/Shared/` | What the apps share: the session, sign-in, the process model and renderer |
| `Examples/` | The demo, the example processes and the plugin they call |
| `Tests/` | XCTest, each area once for every store |
| `docs/` | The execution model, persistence, deployments, the designer in UDCode |

## Building

WorkflowKit builds on [FreeCoreData](https://github.com/ashalkhakov/FreeCoreData)
(Core Data on GNUstep), [ODataKit](https://github.com/ashalkhakov/ODataKit)
(the API, the server and the apps' client),
[XFormsKit](https://github.com/ashalkhakov/XFormsKit) (forms),
[DiagramKit](https://github.com/ashalkhakov/DiagramKit) (diagrams) and
[UDCodeKit](https://github.com/ashalkhakov/UDCodeKit) (the extension's
SDK). `.github/pins.env` names the exact releases it builds on, along
with the GNUstep stack and Sparkle.

macOS. The first command fetches those releases' XCFrameworks into
`.deps/`:

```sh
bash ../gnustep-release-actions/scripts/deps.sh apple
make -f Makefile.apple && make -f Makefile.apple check
make -f Makefile.apple install DESTDIR=out
```

or open `WorkflowKit.xcworkspace`.

GNUstep (clang, libobjc2, the gnustep-2.0 runtime, tools-xctest), with
those releases installed (`scripts/deps.sh linux` unpacks them into
`/opt/gnustep`):

```sh
. /opt/gnustep/System/Library/Makefiles/GNUstep.sh
make && make check && make install
```

The tests also run against PostgreSQL and MySQL when given their URLs:
`make check WORKFLOWKIT_TEST_POSTGRES_URL=postgresql://… WORKFLOWKIT_TEST_MYSQL_URL=mysql://…`.

`.github/workflows/build.yml` runs the same commands on every push, on
macOS, Linux (x86_64 and aarch64) and Windows, using
gnustep-release-actions' workflows. A `v*` tag releases the packages
listed under [Get it](#get-it).

## Documentation

- [The BPMN subset](WorkflowKit-BPMN-Subset.md): what the engine loads, runs and refuses
- [Execution model](docs/execution-model.md) · [Persistence](docs/persistence-design.md)
- [Processes in an application's life cycle](docs/deployments.md): `wf-build`, shipping and deploying
- [Example processes](Examples/Processes/README.md) · [WorkflowDesk](Apps/WorkflowDesk/README.md) · [The designer in UDCode](docs/UDCODE.md) · [The designer's parts](Apps/WorkflowDesigner/README.md)
- [GNUstep patches](https://github.com/ashalkhakov/gnustep-patches)

## License

LGPL 2.1 ([COPYING.LIB](COPYING.LIB)). What it builds on are separate
projects, each under its own licence.
