# WorkflowKit on GNUstep.
#
#   make                 the library, obj/libWorkflowKit.so, wf-build and the
#                        designer's tools; with ODataKit installed (or
#                        ODATAKIT, below) its OData API, wf-serve (Server/)
#                        and WorkflowDesk (Apps/) too; with UDCode's SDK
#                        installed, UDCode's BPMN and DMN extension
#                        (UDCodeExtension/)
#   make check           the XCTest suite, on every store there is a server
#                        for; wf-serve over HTTP; WorkflowDesk's, the
#                        designer's and the extension's tests; the demo
#   make install         the library, wf-serve and WorkflowDesk
#   make examples        the demo tools in Examples/
#   make test            the library, then the XCTest suite (tools-xctest)
#
# Built against the patched GNUstep stack and the releases of FreeCoreData,
# ODataKit, DiagramKit, XFormsKit and UDCode's SDK that .github/pins.env names, which
# gnustep-release-actions' scripts/deps.sh unpacks into /opt/gnustep (CI,
# .github/workflows/build.yml); see CLAUDE.md for the docker box.
#
# A library rather than a framework, like RDLKit: on GNUstep a framework puts
# its binary under WorkflowKit.framework/Versions/<v>/<target>/, which every
# tool and test bundle in the tree then has to name to link against it.
include $(GNUSTEP_MAKEFILES)/common.make

LIBRARY_NAME = WorkflowKit

WorkflowKit_OBJC_FILES = \
	Source/WFFlowElements.m \
	Source/WFFeelLexer.m \
	Source/WFFeelParser.m \
	Source/WFFeelHighlight.m \
	Source/WFFeelEvaluator.m \
	Source/WFFeelFunctions.m \
	Source/WFFeelTemporal.m \
	Source/WFFeel.m \
	Source/WFTimers.m \
	Source/WFProcessDefinition.m \
	Source/WFDefinitionValidator.m \
	Source/WFHandlers.m \
	Source/WFStore.m \
	Source/WFRepositoryService.m \
	Source/WFDeploymentChecker.m \
	Source/WFStructureAdvisor.m \
	Source/WFExtensionAdvisor.m \
	Source/WFSoundnessChecker.m \
	Source/WFModelForms.m \
	Source/WFModelFormHandler.m \
	Source/WFBuiltDeployment.m \
	Source/WFDuration.m \
	Source/WFBpmn.m \
	Source/WFBpmnWriter.m \
	Source/WFBpmnReader.m \
	Source/WFDmn.m \
	Source/WFDmnBoxed.m \
	Source/WFCmmn.m \
	Source/WFEntities.m \
	Source/WFCommandContext.m \
	Source/WFHistoryRecorder.m \
	Source/WFMigration.m \
	Source/WFModification.m \
	Source/WFGatewayBehaviour.m \
	Source/WFTaskBehaviour.m \
	Source/WFCallActivityBehaviour.m \
	Source/WFCallActivity+Mapping.m \
	Source/WFConditionWatcher.m \
	Source/WFMessageCorrelation.m \
	Source/WFEventBehaviour.m \
	Source/WFThrownEvent.m \
	Source/WFJobScheduler.m \
	Source/WFMultiInstanceBehaviour.m \
	Source/WFCompensation.m \
	Source/WFSubProcessBehaviour.m \
	Source/WFDecisionResult+Mapping.m \
	Source/WFProcessDefinition+Structure.m \
	Source/WFServiceValues.m \
	Source/WFRuntimeService.m \
	Source/WFTaskService.m \
	Source/WFHistoryService.m \
	Source/WFDecisionService.m \
	Source/WFManagementService.m \
	Source/WFCaseRuntime.m \
	Source/WFCaseService.m \
	Source/WFTaskQuery.m \
	Source/WFIdentity.m \
	Source/WFForm.m \
	Source/WFFormService.m \
	Source/WFExternalTaskService.m \
	Source/WFProcessEngine.m

WorkflowKit_HEADER_FILES_DIR = Headers
WorkflowKit_HEADER_FILES_INSTALL_DIR = WorkflowKit
WorkflowKit_HEADER_FILES = \
	WFTypes.h \
	WFCondition.h \
	WFFeel.h \
	WFDelegation.h \
	WFFlowElements.h \
	WFProcessDefinition.h \
	WFDecision.h \
	WFCase.h \
	WFHandlers.h \
	WFStore.h \
	WFRepositoryService.h \
	WFDeploymentChecker.h \
	WFModelForms.h \
	WFModelFormHandler.h \
	WFBuiltDeployment.h \
	WFRuntimeService.h \
	WFIdentity.h \
	WFTaskQuery.h \
	WFForm.h \
	WFFormService.h \
	WFTaskService.h \
	WFHistoryService.h \
	WFManagementService.h \
	WFExternalTaskService.h \
	WFDecisionService.h \
	WFCaseService.h \
	WFProcessEngine.h \
	WFBpmn.h \
	WorkflowKit.h

WorkflowKit_INCLUDE_DIRS = -IHeaders -ISource
WorkflowKit_OBJCFLAGS += -fobjc-arc -fblocks -Wall -Werror=objc-method-access
WorkflowKit_LIBRARIES_DEPEND_UPON += -lCoreData -ldispatch $(FND_LIBS) $(OBJC_LIBS)
# Windows: a DLL exports what it marks, and once the runtime marks its
# classes, its C constants and functions must be marked too: WORKFLOWKIT_EXPORT
# and WORKFLOWKITODATA_EXPORT (in the headers) are "export" while each library
# is built, an import elsewhere.
ifneq ($(filter mingw% windows%,$(GNUSTEP_TARGET_OS)),)
WorkflowKit_CPPFLAGS += "-DWORKFLOWKIT_EXPORT=__declspec(dllexport) extern"
WorkflowKitOData_CPPFLAGS += "-DWORKFLOWKITODATA_EXPORT=__declspec(dllexport) extern"
endif

# The store's Core Data model, compiled by FreeCoreData's momc into
# WorkflowKit.momd and installed in the library's resource bundle, where
# +[NSBundle bundleForClass:] finds it. Uninstalled, the test bundle and
# the examples carry their own copy.
WorkflowKit_XCDATAMODELD_FILES = Model/WorkflowKit.xcdatamodeld
# Its entities' classes too, generated from the model as it builds
# (obj/CoreDataGenerated/WorkflowKit): Source/WFEntities.h imports them.
WorkflowKit_COREDATA_CODEGEN = yes
WorkflowKit_HAS_RESOURCE_BUNDLE = yes

# The OData API (OData/, WorkflowKitOData) over ODataKit's server, and the
# engine's HTTP server (WFServerApplication) over its HTTPServerKit, built
# when ODATAKIT names a built ODataKit checkout, or with odata=yes against
# an installed ODataKit:
#
#   make ODATAKIT=../ODataStore      (after make in ../ODataStore)
#   make test ODATAKIT=../ODataStore
#
# An installed ODataKit (its ODataService headers) builds them as well.
ifneq ($(ODATAKIT),)
override ODATAKIT := $(abspath $(ODATAKIT))
odata = yes
endif
ifeq ($(odata),)
ifneq ($(wildcard $(GNUSTEP_LOCAL_HEADERS)/ODataService $(GNUSTEP_SYSTEM_HEADERS)/ODataService),)
odata = yes
endif
endif
export ODATAKIT odata
ifeq ($(odata),yes)
LIBRARY_NAME += WorkflowKitOData
WorkflowKitOData_OBJC_FILES = \
	OData/WFODataService.m \
	OData/WFODataOperations.m \
	OData/WFODataServer.m
WorkflowKitOData_HEADER_FILES_DIR = OData
WorkflowKitOData_HEADER_FILES_INSTALL_DIR = WorkflowKitOData
WorkflowKitOData_HEADER_FILES = WFODataService.h WFODataServer.h
ifneq ($(ODATAKIT),)
WorkflowKitOData_INCLUDE_DIRS = -I$(ODATAKIT)/Source/ODataKit/include -I$(ODATAKIT)/Source/ODataService/include \
	-I$(ODATAKIT)/Source/HTTPServerKit/include -I$(ODATAKIT)/Source/OTelKit/include
WorkflowKitOData_LIB_DIRS = -L$(ODATAKIT)/obj
endif
WorkflowKitOData_INCLUDE_DIRS += -IHeaders -ISource -IOData -I$(GNUSTEP_OBJ_DIR)/CoreDataGenerated/WorkflowKit
WorkflowKitOData_LIB_DIRS += -L./$(GNUSTEP_OBJ_DIR)
WorkflowKitOData_OBJCFLAGS += -fobjc-arc -fblocks -Wall -Werror=objc-method-access
WorkflowKitOData_LIBRARIES_DEPEND_UPON += -lWorkflowKit -lODataService -lHTTPServerKit -lOTelKit -lODataKit \
	-lCoreData -ldispatch \
	$(FND_LIBS) $(OBJC_LIBS)
endif

include $(GNUSTEP_MAKEFILES)/coredata-model.make

include $(GNUSTEP_MAKEFILES)/library.make

# WorkflowKitOData links WorkflowKit: under make -j it waits for it, which
# gnustep-make would otherwise build alongside.
ifeq ($(odata),yes)
WorkflowKitOData.all.library.variables: WorkflowKit.all.library.variables
endif

# wf-serve with FreeCoreData's PostgreSQL and MySQL stores, where they are
# installed (FREECOREDATA_PARTS in .github/pins.env).
ifneq ($(wildcard $(GNUSTEP_LOCAL_LIBRARIES)/libCDPostgreSQLStore*),)
postgresql ?= yes
endif
ifneq ($(wildcard $(GNUSTEP_LOCAL_LIBRARIES)/libCDMySQLStore*),)
mysql ?= yes
endif
export postgresql mysql

# The tests' databases: gnustep-release-actions' databases.sh names its
# servers POSTGRES_URL and MYSQL_URL.
export WORKFLOWKIT_TEST_POSTGRES_URL ?= $(POSTGRES_URL)
export WORKFLOWKIT_TEST_MYSQL_URL ?= $(MYSQL_URL)

# wf-build and workflow-deployment.make (Tools/) and the designer's parts
# (Apps/WorkflowDesigner), always; wf-serve and WorkflowDesk, over the
# OData API; UDCode's BPMN and DMN extension (UDCodeExtension/) where
# UDCode's SDK is installed (UDCODEKIT_VERSION in .github/pins.env).
ifneq ($(wildcard $(GNUSTEP_LOCAL_HEADERS)/UDCodeKit/UDExtension.h),)
udcode ?= yes
endif
WF_PARTS = Tools Apps/WorkflowDesigner $(if $(filter yes,$(odata)),Server Apps/WorkflowDesk) \
	$(if $(filter yes,$(udcode)),UDCodeExtension)

after-all::
	@for part in $(WF_PARTS); do $(MAKE) -C $$part || exit 1; done

after-install::
	@for part in $(WF_PARTS); do $(MAKE) -C $$part install || exit 1; done

after-clean::
	@for part in $(WF_PARTS) Tests Examples Examples/Plugins; do $(MAKE) -C $$part clean || exit 1; done

check:: all
	$(MAKE) -C Tests run-tests
	$(MAKE) examples
	$(MAKE) -C Apps/WorkflowDesigner check
ifeq ($(odata),yes)
	$(MAKE) -C Examples/Plugins
	$(MAKE) -C Server check
	$(MAKE) -C Apps/WorkflowDesk check
endif
ifeq ($(udcode),yes)
	$(MAKE) -C UDCodeExtension check
endif
	timeout 120 $(MAKE) -C Examples run

.PHONY: examples test server
examples: all
	$(MAKE) -C Examples

# wf-serve (Server/), with the OData API.
server: all
	$(MAKE) -C Server

test: all
	$(MAKE) -C Tests run-tests
