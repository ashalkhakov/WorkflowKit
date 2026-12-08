#import "WFTypes.h"

@class NSManagedObjectModel;
@class NSManagedObjectContext;
@class NSPersistentStoreCoordinator;
@class WFFormDefinition;
@class NSPredicate;

/* Rows whose tenant, at keyPath, is one of tenants: tenant ids, NSNull
 * among them for rows of no tenant. nil tenants: nil, every row. */
WORKFLOWKIT_EXPORT NSPredicate *WFTenantPredicate(NSString *keyPath, NSArray *tenants);

/* A deployment: a named set of BPMN and DMN resources. */
@interface WFDeploymentRecord : NSObject
@property (nonatomic, copy) NSString *deploymentId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSDate *deployedAt;
/* The tenant it was deployed for; nil for none, shared by every tenant. */
@property (nonatomic, copy) NSString *tenantId;
/* Resource name to bytes. */
@property (nonatomic, copy) NSDictionary<NSString *, NSData *> *resources;
/* Built by wf-build and deployed as an application launched; and, since,
 * no longer shipped. */
@property (nonatomic) BOOL built;
@property (nonatomic) BOOL withdrawn;
@end

/* A process definition as deployed: one version of one process key. */
@interface WFDefinitionRecord : NSObject
@property (nonatomic, copy) NSString *definitionId;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *name;
@property (nonatomic) NSInteger version;
/* camunda:versionTag on the process; nil when not set. */
@property (nonatomic, copy) NSString *versionTag;
@property (nonatomic, copy) NSString *deploymentId;
@property (nonatomic, copy) NSString *resourceName;
/* Its deployment's. */
@property (nonatomic, copy) NSString *tenantId;
@property (nonatomic) BOOL suspended;
/* The messages its start event starts this definition on: a message start
 * event's, or each of a multiple one's. */
@property (nonatomic, copy) NSArray<NSString *> *messageStartNames;
/* The signals it starts on, the same way. */
@property (nonatomic, copy) NSArray<NSString *> *signalStartNames;
/* Whether a conditional start event starts this definition. */
@property (nonatomic) BOOL conditionalStart;
@property (nonatomic, strong) NSNumber *historyTimeToLive;
/* The forms of its user tasks and start event, by activity id, stored
 * beside it for what serves them; the start event's id. */
@property (nonatomic, copy) NSDictionary<NSString *, WFFormDefinition *> *forms;
@property (nonatomic, copy) NSString *startEventId;
/* Their XForms documents, by activity id, where the engine has one. */
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *formDocuments;
/* Who may start it, stored as starter links of its record. */
@property (nonatomic, copy) NSArray<NSString *> *candidateStarterUsers;
@property (nonatomic, copy) NSArray<NSString *> *candidateStarterGroups;
/* The data stores its elements use, made as it is deployed. */
@property (nonatomic, copy) NSArray<NSString *> *dataStoreNames;
/* Each timer's first firing, a dictionary of @"due" (an NSDate),
 * @"repeat" (what of its cycle repeats, if any), @"activityId" (its start
 * event's id), @"attempts" (an NSNumber: what its jobs get) and, when
 * camunda:jobPriority sets one, @"priority" (an NSNumber): one for
 * each timer start event, one per timer of a multiple one. */
@property (nonatomic, copy) NSArray<NSDictionary *> *timerStarts;
@end

/*
 * The engine's persistent state, in Core Data: the WorkflowKit model
 * (Model/WorkflowKit.xcdatamodeld) over whichever store type the caller
 * names -- in-memory for tests, SQLite embedded, or a FreeCoreData SQL
 * backend such as CDPostgreSQLStoreType once that backend is linked.
 *
 * The repository methods are synchronous and safe to call from any thread:
 * the store owns one private-queue context and runs each call on it. The
 * engine's commands each work in a context of their own.
 */
/* A decision as deployed: one version of one decision key. */
@interface WFDecisionRecord : NSObject
@property (nonatomic, copy) NSString *definitionId;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *name;
@property (nonatomic) NSInteger version;
@property (nonatomic, copy) NSString *versionTag;
@property (nonatomic, copy) NSString *deploymentId;
@property (nonatomic, copy) NSString *resourceName;
@property (nonatomic, copy) NSString *tenantId;
@end

/* A case as deployed: one version of one case key, as a decision is. */
@interface WFCaseRecord : WFDecisionRecord
@end

@interface WFStore : NSObject

/* The compiled WorkflowKit.momd: the file WORKFLOWKIT_MODEL names if set
 * (for running from a build tree), else the one in the library's resource
 * bundle or the main bundle. */
+ (NSManagedObjectModel *)model;

/* Every version of the model the .momd holds, oldest first, the current
 * one last. */
+ (NSArray<NSManagedObjectModel *> *)modelVersions;

/* A store an older version of the model wrote is migrated as it is
 * opened: one in a file (SQLite) is rewritten from the version that wrote
 * it, and FreeCoreData's PostgreSQL and MySQL stores bring their schema
 * into line in place (WorkflowKit asks them to: its options are the
 * caller's, with CDSQLStoreMigrateSchemaOption and
 * NSIgnorePersistentStoreVersioningOption added for those two types). */
+ (instancetype)inMemoryStore:(NSError **)error;
+ (instancetype)SQLiteStoreAtURL:(NSURL *)url error:(NSError **)error;
- (instancetype)initWithStoreType:(NSString *)storeType
                              URL:(NSURL *)url
                          options:(NSDictionary *)options
                            error:(NSError **)error;
- (instancetype)init NS_UNAVAILABLE;

/* The coordinator of the store, for what reads it beside the engine --
 * an API serving its rows -- and never writes them itself. */
@property (nonatomic, readonly, strong) NSPersistentStoreCoordinator *coordinator;

/* A new private-queue context on the store, for one command. */
- (NSManagedObjectContext *)newCommandContext;

/* Stores a deployment, its resources and its definitions in one save.
 * Each definition gets the next version of its key, counted per key and
 * the deployment's tenant, and a fresh id; the records answered carry
 * them. A definition with a message start event gets a start subscription
 * for it, replacing the previous version's; a message name another process
 * key of the tenant already starts on is an error. A timer start event
 * gets a job, replacing the previous version's. Decisions and cases are
 * versioned per key and tenant as definitions are; their records are
 * given their version and id in place. */
- (NSArray<WFDefinitionRecord *> *)insertDeployment:(WFDeploymentRecord *)deployment
                                        definitions:(NSArray<WFDefinitionRecord *> *)definitions
                                          decisions:(NSArray<WFDecisionRecord *> *)decisions
                                              cases:(NSArray<WFCaseRecord *> *)cases
                                              error:(NSError **)error;
/* What the body deploys (-insertDeployment:...) is stored in one save,
 * once it answers YES: all of it, or, with an error, none. A launch's
 * batch and another's, of this process or another on the same store, are
 * one after the other: the second to save, having read what the first
 * stored as it began, fails with WFErrorConflict, and is run again. */
- (BOOL)inDeploymentBatch:(BOOL (^)(NSError **error))body error:(NSError **)error;
/* The latest deployment of each name that was built, resources included. */
- (NSArray<WFDeploymentRecord *> *)latestBuiltDeployments;
- (BOOL)setWithdrawn:(BOOL)withdrawn ofDeployment:(NSString *)deploymentId error:(NSError **)error;
/* The running instances of each version of the key but the latest, by
 * definition id; the tenant's (nil: none). */
- (NSDictionary<NSString *, NSArray<NSString *> *> *)runningInstancesOfOlderVersionsOf:(NSString *)key
                                                                               tenantId:(NSString *)tenantId;
/* The most recent deployment of that name for the tenant (nil: for none),
 * resources included. */
- (WFDeploymentRecord *)latestDeploymentNamed:(NSString *)name tenantId:(NSString *)tenantId;
- (WFDeploymentRecord *)deploymentWithId:(NSString *)deploymentId;
- (NSArray<WFDefinitionRecord *> *)definitionRecordsInDeployment:(NSString *)deploymentId;
/*
 * The latest version of the key -- version 0 any, else that one; a
 * versionTag nil any, else carrying it -- of each tenant selected that
 * has one. tenants nil selects every tenant; else it lists tenant ids,
 * NSNull standing for the definitions deployed for none.
 */
- (NSArray<WFDefinitionRecord *> *)definitionRecordsForKey:(NSString *)key
                                                   version:(NSInteger)version
                                                versionTag:(NSString *)versionTag
                                                   tenants:(NSArray *)tenants;
- (WFDefinitionRecord *)definitionRecordWithId:(NSString *)definitionId;
- (NSArray<WFDecisionRecord *> *)decisionRecordsInDeployment:(NSString *)deploymentId;
/* The same for decisions. */
- (NSArray<WFDecisionRecord *> *)decisionRecordsForKey:(NSString *)key
                                               version:(NSInteger)version
                                            versionTag:(NSString *)versionTag
                                               tenants:(NSArray *)tenants;
- (WFDecisionRecord *)decisionRecordWithId:(NSString *)definitionId;
/* The same for cases. */
- (NSArray<WFCaseRecord *> *)caseRecordsInDeployment:(NSString *)deploymentId;
- (NSArray<WFCaseRecord *> *)caseRecordsForKey:(NSString *)key
                                       version:(NSInteger)version
                                       tenants:(NSArray *)tenants;
- (WFCaseRecord *)caseRecordWithId:(NSString *)definitionId;

@end
