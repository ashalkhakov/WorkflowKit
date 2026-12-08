#import "WFRepositoryService.h"
#import "WFProcessEngine.h"
#import "WFDeploymentChecker.h"

/*
 * Processes as an application ships them, built as its other resources
 * are: a deployment's directory -- its BPMN files, the decisions (.dmn)
 * and the forms (.xhtml) they use -- checked and written by wf-build into
 * <name>.wfdeployment, which the application carries in its resources
 * and deploys when it opens its engine, as momc's .momd is its model.
 *
 * A .wfdeployment is a directory: Deployment.plist, which says what it
 * is -- its name, its resources, the processes and decisions in them, the
 * WorkflowKit that built it -- and Resources/, the files as they were
 * checked, by their paths in the deployment.
 *
 * A deployment may ship migration.plist: for a process of it, by its key,
 * how the instances of its older versions move to the version it ships --
 * Activities, each source activity's id to its target's, and
 * MapEqualActivities (YES unless NO: the activities of the same id and
 * kind). Building checks that each process is the deployment's and each
 * target its process's; launching migrates (-[WFRuntimeService
 * migrateProcessInstances:plan:error:]). Without a plan, instances stay on
 * the version they started on.
 */

WORKFLOWKIT_EXPORT NSString * const WFBuiltDeploymentExtension;
WORKFLOWKIT_EXPORT NSString * const WFMigrationPlanResource;

@interface WFBuiltDeployment : NSObject

@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSData *> *resources;
/* The keys of the processes, the decisions and the cases it deploys. */
@property (nonatomic, readonly, copy) NSArray<NSString *> *processKeys;
@property (nonatomic, readonly, copy) NSArray<NSString *> *decisionKeys;
@property (nonatomic, readonly, copy) NSArray<NSString *> *caseKeys;

/* A deployment's directory as resources: every file under it by its path
 * there, hidden ones aside -- what wf-build builds. */
+ (NSDictionary<NSString *, NSData *> *)resourcesInDirectory:(NSURL *)directory error:(NSError **)error;

/* The resources checked as deploying them would be: nil, with every
 * problem found, when it would be refused. */
+ (instancetype)deploymentNamed:(NSString *)name
                      resources:(NSDictionary<NSString *, NSData *> *)resources
                       problems:(NSArray<WFProblem *> **)problems;

/* A .wfdeployment, as wf-build wrote it. */
+ (instancetype)deploymentWithContentsOfURL:(NSURL *)url error:(NSError **)error;
/* Written as a .wfdeployment, in place of what is at the URL. */
- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error;

@end

@interface WFRepositoryService (WFBuiltDeployments)
/*
 * What an application ships, deployed as it launches. Each deployment is
 * stored under its name, unless the latest deployment of that name is the
 * same byte for byte; all of them in one save, or, with an error, none --
 * and a launch beside it on the same store, in this process or another,
 * stores before or after it, never both what one would (WFStore
 * -inDeploymentBatch:error:). Then a deployment built and shipped before
 * that is not among them is withdrawn: its definitions suspended, starting
 * nothing (their running instances carry on); one shipped again is
 * activated. Last, each migration plan shipped is run: an error then says
 * which instances did not move, the deployments being stored.
 */
- (NSArray<WFDeployment *> *)deployBuiltDeployments:(NSArray<WFBuiltDeployment *> *)deployments
                                              error:(NSError **)error;
/* Every .wfdeployment in the bundle's resources, in name order, as above. */
- (NSArray<WFDeployment *> *)deployBuiltDeploymentsInBundle:(NSBundle *)bundle error:(NSError **)error;
/* One deployment as above, the others left as they are. */
- (WFDeployment *)deployBuiltDeployment:(WFBuiltDeployment *)deployment error:(NSError **)error;
@end

@interface WFProcessEngine (WFTesting)
/* An engine for an application's tests: on a store in memory, with full
 * history, its job executor stopped (a test runs jobs itself), opened, the
 * bundle's built deployments deployed -- the processes the application
 * ships, as it ships them. */
+ (instancetype)testEngineWithDeploymentsInBundle:(NSBundle *)bundle error:(NSError **)error;
@end
