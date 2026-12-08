#import "WFProcessEngine+Internal.h"
#import "WFCommandContext.h"
#import "WFMigration.h"
#import "WFModification.h"
#import "WFEntities.h"
#import "WFTaskQuery+Internal.h"
#import "WFFlowElements.h"
#import "WFProcessDefinition.h"
#import "WFServiceValues.h"

#pragma mark - Decision service

@implementation WFDecisionService
{
	__weak WFProcessEngine *_engine;
}

- (instancetype)initWithProcessEngine:(WFProcessEngine *)engine
{
	self = [super init];
	if (self) {
		_engine = engine;
	}
	return self;
}

- (WFDecisionResult *)evaluate:(WFDecisionDefinition *)decision
                     variables:(NSDictionary *)variables
                         error:(NSError **)error
{
	if (decision == nil || ![WFCommandContext areStorableVariables:variables error:error]) {
		return nil;
	}
	__block WFDecisionResult *result = nil;
	BOOL ok = [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		result = [command evaluateDecision:decision variables:variables ?: @{} execution:nil];
		return result != nil;
	} error:error];
	return ok ? result : nil;
}

- (WFDecisionResult *)evaluateDecisionByKey:(NSString *)key
                                  variables:(NSDictionary *)variables
                                      error:(NSError **)error
{
	return [self evaluateDecisionByKey:key version:0 variables:variables error:error];
}

- (WFDecisionResult *)evaluateDecisionByKey:(NSString *)key
                                    version:(NSInteger)version
                                  variables:(NSDictionary *)variables
                                      error:(NSError **)error
{
	return [self evaluate:[_engine.repositoryService decisionForKey:key version:version error:error]
	            variables:variables error:error];
}

- (WFDecisionResult *)evaluateDecisionByKey:(NSString *)key
                                    version:(NSInteger)version
                                   tenantId:(NSString *)tenantId
                                  variables:(NSDictionary *)variables
                                      error:(NSError **)error
{
	return [self evaluate:[_engine.repositoryService decisionForKey:key version:version tenantId:tenantId
	                                                         error:error]
	            variables:variables error:error];
}

- (WFDecisionResult *)evaluateDecisionById:(NSString *)definitionId
                                 variables:(NSDictionary *)variables
                                     error:(NSError **)error
{
	return [self evaluate:[_engine.repositoryService decisionWithId:definitionId error:error]
	            variables:variables error:error];
}

@end
