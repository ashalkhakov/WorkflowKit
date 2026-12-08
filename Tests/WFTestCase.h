#import <XCTest/XCTest.h>
#import <CoreData/CoreData.h>
#import "WorkflowKit.h"
#import "WFExampleDelegates.h"
#ifdef WORKFLOWKIT_ODATA
#import "WFODataService.h"
#endif

/* A service handler that answers each topic as the test tells it to. */
@interface WFMapHandler : NSObject <WFServiceTaskHandler>
@property (nonatomic, strong) NSMutableDictionary *results;
/* Topic to the BPMN error code the task answers with. */
@property (nonatomic, strong) NSMutableDictionary *bpmnErrors;
/* Topic to the number of failures before the task succeeds. */
@property (nonatomic, strong) NSMutableDictionary *failures;
/* Invocations taken and never finished, as if the process died mid-call. */
@property (nonatomic) BOOL drops;
@property (nonatomic, strong) NSMutableArray *taskIds;
/* Every invocation taken, in order. */
@property (nonatomic, strong) NSMutableArray<WFServiceInvocation *> *invocations;
/* How many invocations it has taken. */
- (NSUInteger)calls;
/* The topics invoked, in order: for one process instance, or for all. */
- (NSArray<NSString *> *)topicsFor:(NSString *)processInstanceId;
@end

/* A delegate that completes every task as it is created and records the
 * instances that end. */
@interface WFCompletingDelegate : NSObject <WFProcessEngineDelegate>
@property (nonatomic, strong) NSMutableArray *ended;
/* Why the last task it completed was not completed, if it was not. */
@property (atomic, strong) NSError *failure;
@end

/* A delegate that records the messages the engine throws, by name. */
@interface WFMessageRecorder : NSObject <WFProcessEngineDelegate>
- (NSArray<NSString *> *)messages;
/* What each message carried, in the same order. */
- (NSArray<NSDictionary *> *)variables;
@end

/* What the delegates and listeners below were called for, in order:
 * "event@activity", with " canceled" when so. */
@interface WFTestRecorder : NSObject
+ (void)reset;
+ (void)record:(NSString *)entry;
+ (NSArray<NSString *> *)entries;
@end

/* Sets "approved" to whether "amount" is below its field "limit" (given
 * by key-value coding), and records "approve". */
@interface WFApproveDelegate : NSObject <WFActivityDelegate>
@property (nonatomic, strong) NSNumber *limit;
@end

/* Fails as its field "mode" says: "bpmn" with a BPMN error REJECTED,
 * anything else with a plain error. */
@interface WFFailingDelegate : NSObject <WFActivityDelegate>
@end

/* Passes in what the inputs mapped, with "mappedIn" (how many there were)
 * and the calling activity's id as "caller"; brings back the called
 * instance's "verdict" as "mappedOut". Refuses to map in when the calling
 * path has "refuse". */
@interface WFRecordingVariableMapping : NSObject <WFVariableMappingDelegate>
@end

/* Records each call, as event@activity (:variable, for a variable
 * listener); a task listener with a field "assignee" assigns the task to
 * it. */
@interface WFRecordingListener : NSObject <WFExecutionListener, WFTaskListener>
@end

/* An order form's handler: it opens <order> with the lines variable's
 * lines and its total, and takes back only the total, as a variable, and
 * the number of lines; an order without a total is refused. */
@interface WFOrderFormHandler : NSObject <WFFormHandler>
@end

#ifdef WORKFLOWKIT_ODATA
/* Who is asking, from headers: X-User the subject, X-Groups (comma
 * separated) the groups claim, X-Department a department claim, X-Scopes
 * the scope claim, X-Tenants (comma separated) the tenants claim. An empty X-User: no one; none: a tester with every
 * scope the API has. */
@interface WFHeaderAuthenticator : NSObject <HSAuthenticator>
@end
#endif

/* A span the engine started: what it was named and given, the span that
 * was current on its thread then, and how it ended. */
@interface WFRecordedSpan : NSObject <WFSpan>
@property (nonatomic, copy) NSString *name;
@property (nonatomic, weak) WFRecordedSpan *parent;
@property (atomic, readonly, copy) NSDictionary *attributes;
@property (atomic, strong) NSError *error;
@property (atomic) BOOL ended;
@end

/* Keeps every span the engine starts, current on its thread until it
 * ends, as OTelKit's tracer has them. */
@interface WFRecordingTracer : NSObject <WFTracer>
@property (atomic, readonly, copy) NSArray<WFRecordedSpan *> *spans;
- (NSArray<WFRecordedSpan *> *)spansNamed:(NSString *)name;
@end

/* Registers a WFApproveDelegate as "approver" and a WFRecordingListener
 * as "recorder". */
@interface WFTestPlugin : NSObject <WFEnginePlugin>
@end

/* The engine fixtures and helpers every test case shares.
 *
 * The store the engines run on is a backend's choice. Each backend's file
 * (WFInMemoryTests.m, WFSQLiteTests.m, WFPostgreSQLTests.m, WFMySQLTests.m)
 * subclasses this once, saying how to open a store, and gives every area
 * a class of its own - WFGatewayInMemoryTests, WFGatewaySQLiteTests, ... -
 * whose @implementation #includes the area's tests from WFGatewayTests.inc.
 * They are included rather than inherited because tools-xctest runs only
 * the test methods a class declares itself: a subclass of a class full of
 * tests runs none of them. */
@interface WFTestCase : XCTestCase

/* What a backend supplies: a store at url, one that outlives its engine
 * so that a second engine opened there sees what the first saved, or a
 * store of its own when url is nil. */
- (WFStore *)storeAtURL:(NSURL *)url;

/* A fresh engine on a store of its own. */
- (WFProcessEngine *)engineWithHandler:(WFMapHandler *)handler;

/* A new name for a store, to open with -durableEngineAtURL:. */
- (NSURL *)temporaryStoreURL;

- (WFProcessEngine *)durableEngineAtURL:(NSURL *)url handler:(WFMapHandler *)handler;

/* Turns the store at url, which the current model wrote, into one the
 * older version model wrote, as an engine of that version would have
 * left it: what model lacks is gone. For the migration tests. */
- (void)downgradeStoreAtURL:(NSURL *)url toModel:(NSManagedObjectModel *)model;

/* Whether the store at url opens with the current model when nothing
 * migrates it: NO for a store an older version wrote. */
- (BOOL)opensWithoutMigrationStoreAtURL:(NSURL *)url;

- (void)deploy:(WFProcessDefinition *)definition engine:(WFProcessEngine *)engine;

/* Deploys, starts, and waits for the engine's own work on the instance. */
- (NSString *)run:(WFProcessDefinition *)definition
           engine:(WFProcessEngine *)engine
        variables:(NSDictionary *)variables;

- (BOOL)ended:(NSString *)processInstanceId engine:(WFProcessEngine *)engine;

- (NSDictionary *)variables:(NSString *)processInstanceId engine:(WFProcessEngine *)engine;

- (NSArray *)active:(NSString *)processInstanceId engine:(WFProcessEngine *)engine;

- (WFWorkItem *)task:(NSString *)key of:(NSString *)processInstanceId engine:(WFProcessEngine *)engine;

- (void)complete:(NSString *)key
              of:(NSString *)processInstanceId
          engine:(WFProcessEngine *)engine
       variables:(NSDictionary *)variables;

/* Timers are waits, not work: poll history until the instance ends. */
- (BOOL)waitForEnd:(NSString *)processInstanceId
            engine:(WFProcessEngine *)engine
           seconds:(NSTimeInterval)seconds;

- (BOOL)waitForActive:(NSString *)activityId
                   in:(NSString *)processInstanceId
               engine:(WFProcessEngine *)engine;

- (NSArray *)rows:(NSString *)entity engine:(WFProcessEngine *)engine;

- (WFProcessDefinition *)approvalDefinition;
/* A purchase reviewed by sales, by whoever is in purchasing (a claim, not a
 * group: department:purchasing), or by carol; started by requesters or
 * purchasing. */
- (WFProcessDefinition *)claimedPurchase;

/* An exclusive gateway behind an async continuation, with no default: it
 * fails until "amount" is set. */
- (WFProcessDefinition *)fragileDefinition:(NSString *)cycle;

- (void)assertNode:(WFFlowNode *)a matches:(WFFlowNode *)b;

- (void)assertDefinition:(WFProcessDefinition *)a matches:(WFProcessDefinition *)b;

@end

/* A backend on a database server, reached through one of FreeCoreData's
 * SQL stores: each store is a schema of its own in the database the
 * environment names, dropped after the test. */
@interface WFServerTestCase : WFTestCase

- (Class)storeClass;
- (NSString *)storeType;
- (NSString *)schemaNameOptionKey;
- (NSString *)URLEnvironmentVariableName;

@end
