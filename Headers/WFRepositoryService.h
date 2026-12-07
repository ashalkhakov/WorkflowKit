#import "WFProcessDefinition.h"
#import "WFDecision.h"
#import "WFCase.h"

@class WFStore;

/* A deployment as stored, with the definitions it holds. */
@interface WFDeployment : NSObject
@property (nonatomic, readonly, copy) NSString *deploymentId;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSDate *deployedAt;
/* The tenant it was deployed for; nil for none. */
@property (nonatomic, readonly, copy) NSString *tenantId;
@property (nonatomic, readonly, copy) NSArray<WFProcessDefinition *> *definitions;
@property (nonatomic, readonly, copy) NSArray<WFDecisionDefinition *> *decisions;
@property (nonatomic, readonly, copy) NSArray<WFCaseDefinition *> *cases;
@end

/*
 * Deployments and process definitions.
 *
 * A deployment is a named set of resources. Every resource whose name ends
 * in .bpmn or .bpmn20.xml is parsed, and each executable process in it
 * becomes a definition, versioned per process key by the repository: the
 * first deployment of a key is version 1, and every later one the next.
 * Instances run on the version they started on. Every resource whose name
 * ends in .dmn or .dmn11.xml is read the same way, each decision in it
 * versioned per decision key, and every one ending in .cmmn or
 * .cmmn11.xml, each case in it versioned per case key.
 *
 * Definitions are read back from the stored BPMN when first needed, so an
 * engine opened on an existing store needs nothing deployed again.
 *
 * A deployment may be for a tenant. Its definitions and decisions are the
 * tenant's, versioned apart from other tenants' of the same key, and so
 * are the instances started from them and everything those make. One for
 * no tenant is shared by every tenant. The methods that name no tenant
 * look among every tenant's: a key two tenants deploy is an error there,
 * and the methods that take a tenant id (nil: no tenant) pick between
 * them.
 */
@interface WFRepositoryService : NSObject

- (instancetype)initWithStore:(WFStore *)store NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/* With filterDuplicates, a deployment whose resources are byte for byte
 * those of the latest deployment of the same name is not stored again:
 * that deployment is answered instead. */
- (WFDeployment *)deployResources:(NSDictionary<NSString *, NSData *> *)resources
                             name:(NSString *)name
                 filterDuplicates:(BOOL)filterDuplicates
                            error:(NSError **)error;
/* For the tenant; nil for none. Duplicates are those of the tenant's
 * latest deployment of the name. */
- (WFDeployment *)deployResources:(NSDictionary<NSString *, NSData *> *)resources
                             name:(NSString *)name
                         tenantId:(NSString *)tenantId
                 filterDuplicates:(BOOL)filterDuplicates
                            error:(NSError **)error;

/* Writes the definition as BPMN and deploys that, as <key>.bpmn in a
 * deployment named after the key, filtering duplicates. What runs is what
 * was stored: the deployment's definitions are read from the BPMN. */
- (WFDeployment *)deployDefinition:(WFProcessDefinition *)definition
                             error:(NSError **)error;

- (WFDeployment *)deploymentWithId:(NSString *)deploymentId error:(NSError **)error;
- (WFProcessDefinition *)latestDefinitionForKey:(NSString *)key error:(NSError **)error;
- (WFProcessDefinition *)definitionForKey:(NSString *)key
                                  version:(NSInteger)version
                                    error:(NSError **)error;
/* The latest version of the key whose camunda:versionTag is the tag. */
- (WFProcessDefinition *)definitionForKey:(NSString *)key
                               versionTag:(NSString *)versionTag
                                    error:(NSError **)error;
- (WFProcessDefinition *)definitionWithId:(NSString *)definitionId error:(NSError **)error;
/* The same, among the tenant's definitions; nil, those of no tenant. */
- (WFProcessDefinition *)latestDefinitionForKey:(NSString *)key
                                       tenantId:(NSString *)tenantId
                                          error:(NSError **)error;
- (WFProcessDefinition *)definitionForKey:(NSString *)key
                                  version:(NSInteger)version
                                 tenantId:(NSString *)tenantId
                                    error:(NSError **)error;
- (WFProcessDefinition *)definitionForKey:(NSString *)key
                               versionTag:(NSString *)versionTag
                                 tenantId:(NSString *)tenantId
                                    error:(NSError **)error;

- (WFDecisionDefinition *)latestDecisionForKey:(NSString *)key error:(NSError **)error;
/* version 0 means the latest. */
- (WFDecisionDefinition *)decisionForKey:(NSString *)key
                                 version:(NSInteger)version
                                   error:(NSError **)error;
/* The version of the process deployed in that deployment. */
- (WFProcessDefinition *)definitionForKey:(NSString *)key
                             inDeployment:(NSString *)deploymentId
                                    error:(NSError **)error;
/* The version of the decision deployed in that deployment. */
- (WFDecisionDefinition *)decisionForKey:(NSString *)key
                             inDeployment:(NSString *)deploymentId
                                    error:(NSError **)error;
/* The latest version of the key whose camunda:versionTag is the tag. */
- (WFDecisionDefinition *)decisionForKey:(NSString *)key
                              versionTag:(NSString *)versionTag
                                   error:(NSError **)error;
- (WFDecisionDefinition *)decisionWithId:(NSString *)definitionId error:(NSError **)error;
/* The same, among the tenant's decisions; nil, those of no tenant. */
- (WFDecisionDefinition *)latestDecisionForKey:(NSString *)key
                                      tenantId:(NSString *)tenantId
                                         error:(NSError **)error;
- (WFDecisionDefinition *)decisionForKey:(NSString *)key
                                 version:(NSInteger)version
                                tenantId:(NSString *)tenantId
                                   error:(NSError **)error;
- (WFDecisionDefinition *)decisionForKey:(NSString *)key
                              versionTag:(NSString *)versionTag
                                tenantId:(NSString *)tenantId
                                   error:(NSError **)error;

- (WFCaseDefinition *)latestCaseDefinitionForKey:(NSString *)key error:(NSError **)error;
/* version 0 means the latest. */
- (WFCaseDefinition *)caseDefinitionForKey:(NSString *)key
                                   version:(NSInteger)version
                                     error:(NSError **)error;
- (WFCaseDefinition *)caseDefinitionWithId:(NSString *)definitionId error:(NSError **)error;
/* The same, among the tenant's cases; nil, those of no tenant. */
- (WFCaseDefinition *)latestCaseDefinitionForKey:(NSString *)key
                                        tenantId:(NSString *)tenantId
                                           error:(NSError **)error;
- (WFCaseDefinition *)caseDefinitionForKey:(NSString *)key
                                   version:(NSInteger)version
                                  tenantId:(NSString *)tenantId
                                     error:(NSError **)error;

/* A suspended definition starts no instances -- by the API, a message, a
 * signal, its timer or a call activity. With includeInstances its running
 * instances are suspended, or activated, with it. */
- (BOOL)suspendDefinition:(NSString *)definitionId
         includeInstances:(BOOL)includeInstances
                    error:(NSError **)error;
- (BOOL)activateDefinition:(NSString *)definitionId
          includeInstances:(BOOL)includeInstances
                     error:(NSError **)error;
- (BOOL)isDefinitionSuspended:(NSString *)definitionId;

@end
