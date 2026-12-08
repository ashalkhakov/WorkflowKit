# Processes in an application's life cycle

An application's processes are part of its source, like its data model:
edited with it, built with it, tested with it, shipped in it and deployed
when it starts. Nothing is deployed from an editor. This is how a Core Data
model goes from its `.xcdatamodeld` through `momc` to the `.momd` an
application loads, and WorkflowKit follows it step by step.

| Step | Core Data | WorkflowKit |
|---|---|---|
| Source | `Model.xcdatamodeld` | a deployment's directory: its `.bpmn` files, the `.dmn` files and the forms (`.xhtml`) they use |
| Edit | Xcode, Model Builder, UDCode's Core Data extension | UDCode's BPMN and DMN extension ([UDCODE.md](UDCODE.md)) |
| Build | `momc` into `Model.momd` | `wf-build` into `<name>.wfdeployment` |
| Ship | in the application's resources | in the application's resources |
| Load | `NSManagedObjectModel` from the bundle | `-deployBuiltDeploymentsInBundle:error:` when the engine opens |
| Test | the model from the test bundle | `+testEngineWithDeploymentsInBundle:error:` |

## The source

A deployment is a directory in the application's repository, as
`Examples/Processes/loan-application` is:

```
Processes/loan-application/
  loan-application.bpmn      the process
  risk.dmn                   the decisions its business rule tasks evaluate
  underwrite.xhtml           the form its user task names
```

A form is the one a task names as
`camunda:formKey="embedded:deployment:underwrite.xhtml"`, and a decision the
one a business rule task names by key (`camunda:decisionRef`). The editor
makes both beside the process (Edit Form…, Edit Decision…), and its Issues
navigator says, as you edit, what the engine would refuse the deployment
for: what the next step would fail on.

## Building

`wf-build` checks a deployment's directory as deploying it would and, when
the engine would take it, writes it as a `.wfdeployment`:

```sh
wf-build [-advice] [-name NAME] [-o OUTPUT.wfdeployment] DIRECTORY
```

The name is the directory's, without an extension, unless `-name` gives
another. When the engine would refuse it, nothing is written and every
problem is printed as compilers print theirs, so an editor or a CI log
links each one to its line:

```
loan-application.bpmn:42:7: error: underwrite: form underwrite.xhtml is not in the deployment
```

With `-advice` (`WF_ADVICE=yes` in the make fragment) it also says where a
process it takes is not well-formed, as warnings that do not stop the
build: one start and one end event, splits and merges in blocks, every
element on a path from start to end (`WFStructureAdvisor.h`); and where it
is not sound: a token stuck at a join, a loop with no way out, two tokens
on one flow, an end event reached twice, an element that can never run,
and, between a collaboration's pools, a receiver waiting for a message
that is not sent or a message never received,
each with the steps that lead there (`WFSoundnessChecker.h`). The
designer shows the same advice as warnings in UDCode's issues.

```
order-fulfilment.bpmn:13:5: warning: inStock: opens no block: its branches do not meet again at one exclusive gateway
```

A `.wfdeployment` is a directory (`WFBuiltDeployment.h`): `Deployment.plist`,
which says what it is -- its name, its resources, the processes and
decisions in them, the WorkflowKit that built it -- and `Resources/`, the
files as they were checked.

`wf-build` and the make fragment below are installed with the library
(`make install`), as FreeCoreData installs `momc` and `coredata-model.make`.

**On GNUstep**, a target names its deployments in its GNUmakefile, and
`workflow-deployment.make` builds each into its resources:

```make
include $(GNUSTEP_MAKEFILES)/common.make

APP_NAME = MyApp
MyApp_OBJC_FILES = ...
MyApp_WORKFLOW_DEPLOYMENTS = Processes/orders Processes/billing

include $(GNUSTEP_MAKEFILES)/workflow-deployment.make
include $(GNUSTEP_MAKEFILES)/application.make
```

A deployment the engine would refuse fails the build. `WF_BUILD` names
another `wf-build` than the one on the `PATH`.

**In Xcode**, a Run Script build phase does the same, after the target's
resources are copied, with `wf-build` from wherever it is built or
installed:

```sh
wf-build -o "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/orders.wfdeployment" \
  "$SRCROOT/Processes/orders" || exit 1
```

WorkflowKit's own test bundle builds the example deployments this way,
with the `wf-build` its project builds (`.tools/genxcodeproj.py`'s "Build
Deployments" phase). Let the phase run every time: a directory's date does
not change when a file in it does.

## Deploying when the application starts

The application deploys what it ships when it opens its engine:

```objc
WFProcessEngine *engine = ...;   // opened on its store
NSError *error = nil;
if ([engine.repositoryService deployBuiltDeploymentsInBundle:[NSBundle mainBundle] error:&error] == nil) {
	// a deployment was refused: error says which, and why
}
```

Every `.wfdeployment` in the bundle's resources is deployed, in name order,
unless the latest deployment of that name is the same byte for byte. So
the first launch deploys everything, a later launch of the same build
deploys nothing, and a launch of a build whose processes changed deploys
them again. This is the only way processes reach a running engine: the
API and the apps deploy nothing, so a change goes through the build, its
tests and a release like any other change to the application.

- every process and decision in a changed deployment gets the next version,
  even those whose own file did not change;
- new instances start on the latest version, and the old versions' timer
  and message starts are replaced by the new version's;
- running instances stay on the version they started on, unless the
  deployment ships a migration plan (below);
- call activities and business rule tasks follow their binding: `latest`
  (the default), `deployment` or `version`.

A launch stores all of its deployments in one transaction, or, when one
is refused, none of them: the error names the deployment and says why.
Several instances of an application launching against one database at once
store each new version once. A launch that another saved before reads what
it stored and finds nothing left to deploy.

A deployment that an earlier build shipped and this one does not is
withdrawn. Its definitions are suspended, so they start nothing: not
by the API, and not by their timer, message or signal starts. Their running
instances carry on to their end. If a later build ships it again, it is
activated. Deployments made otherwise, through the library's
`-deployResources:...` by a test or an embedding application, are not a
launch's to withdraw.

### Migration plans

To move the running instances of a process's older versions to the
version a build ships, put `migration.plist` beside its BPMN. It is keyed
by process key: each plan's `Activities` maps a source activity's id to
its target's, and `MapEqualActivities` (`YES` unless `NO`) maps the
activities of the same id and kind as well:

```xml
<dict>
  <key>loan-application</key>
  <dict>
    <key>Activities</key>
    <dict><key>assess</key><string>underwrite</string></dict>
  </dict>
</dict>
```

`wf-build` refuses a plan for a process the deployment does not have, or
one whose target is not in the process. After storing, the launch moves
the instances (`-[WFRuntimeService migrateProcessInstances:plan:error:]`).
If one cannot move, the error says which; the deployments stay stored.
Without a plan, instances stay where they are.

**wf-serve** deploys what `wf-build` built, as an application launches. Its
`Deployments` setting (`OData/WFODataServer.h`) names `.wfdeployment`s, or
directories of them, all deployed in one launch when it starts. A directory
of loose BPMN is refused, with the `wf-build` command that builds it.
`make -C Server run` builds the example deployments into
`Server/obj/deployments` and serves them, and `make -C Server check` builds
the purchase request and a worker's process into `Server/obj/check-deployments`.

## Testing

An application's tests run its processes as it ships them: the test
bundle builds the same deployments into its own resources
(`MyAppTests_WORKFLOW_DEPLOYMENTS`, or the Xcode phase), and each test opens
an engine on them:

```objc
WFProcessEngine *engine = [WFProcessEngine testEngineWithDeploymentsInBundle:[NSBundle bundleForClass:[self class]]
                                                                       error:&error];
```

It is on a store in memory, with full history, its job executor stopped (a
test runs jobs itself), and the bundle's deployments deployed.

## Checking in code

What `wf-build`, the editor and the repository check is one public class:
`+[WFDeploymentChecker problemsInResources:]` (`WFDeploymentChecker.h`)
returns what deploying the resources would be refused for, as `WFProblem`s
with the file, the element, and the line and column. The repository
refuses a deployment for the same reasons, from the same code.
