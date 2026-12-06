#import "WFCase.h"

/* For the repository only: a case as deployed, stamped with the version
 * and ids the deployment gave it. */
@interface WFCaseDefinition (WFRepository)
- (WFCaseDefinition *)wf_deployedCopyWithVersion:(NSInteger)version
                                    definitionId:(NSString *)definitionId
                                    deploymentId:(NSString *)deploymentId
                                    resourceName:(NSString *)resourceName
                                        tenantId:(NSString *)tenantId;
/* Every plan item, the case plan model first, each stage before its
 * children. */
- (NSArray<WFCasePlanItem *> *)wf_planItems;
@end
