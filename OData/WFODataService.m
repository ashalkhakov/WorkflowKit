#import "WFODataInternal.h"
#import "WFStore.h"
#import "WFEntities.h"
#import "WFIdentity+Internal.h"
#import "WFTaskQuery+Internal.h"

NSString * const WFODataScopeWork = @"Tasks.Work";
NSString * const WFODataScopeOperationsRead = @"Operations.Read";
NSString * const WFODataScopeOperationsManage = @"Operations.Manage";
NSString * const WFODataScopeDeploy = @"Deployments.Create";
NSString * const WFODataScopeExternalWork = @"ExternalTasks.Work";
NSString * const WFODataScopeCaseWork = @"Cases.Work";
NSString * const WFODataScopeReadAllTasks = @"Tasks.ReadAll";
NSString * const WFODataScopeAssignTasks = @"Tasks.Assign";
NSString * const WFODataScopeReadAllDefinitions = @"ProcessDefinitions.ReadAll";
NSString * const WFODataScopeStartAny = @"ProcessInstances.StartAny";

BOOL
WFODataHasScope(ODataRequest *request, NSString *scope)
{
	return request.principal == nil || [request.principal.scopes containsObject:scope];
}

NSArray<NSString *> *
WFODataTenants(ODataRequest *request)
{
	HSPrincipal *principal = request.principal;
	id tenants = [principal.claims objectForKey:[WFODataOperations operationsOf:request].tenantsClaim ?: @"tenants"];
	if (tenants == nil) {
		return nil;
	}
	if ([tenants isKindOfClass:[NSString class]]) {
		tenants = [tenants componentsSeparatedByString:@","];
	}
	NSMutableArray *names = [NSMutableArray array];
	for (id tenant in [tenants isKindOfClass:[NSArray class]] ? tenants : @[]) {
		NSString *name = [[tenant description] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		if ([name length] > 0) {
			[names addObject:name];
		}
	}
	return names;
}

WFIdentity *
WFODataIdentity(ODataRequest *request)
{
	HSPrincipal *principal = request.principal;
	if (principal == nil) {
		return nil;
	}
	id groups = [principal.claims objectForKey:[WFODataOperations operationsOf:request].groupsClaim ?: @"groups"];
	if ([groups isKindOfClass:[NSString class]]) {
		groups = [groups componentsSeparatedByString:@","];
	}
	NSMutableArray *names = [NSMutableArray array];
	for (id group in [groups isKindOfClass:[NSArray class]] ? groups : @[]) {
		NSString *name = [[group description] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		if ([name length] > 0) {
			[names addObject:name];
		}
	}
	return [WFIdentity identityWithUserId:principal.subject groups:names claims:principal.claims];
}
#import <ODataKit/ODataError.h>

NSError *
WFODataError(NSError *error)
{
	NSString *message = [error localizedDescription] ?: @"The engine failed";
	if (![[error domain] isEqualToString:WFErrorDomain]) {
		return ODataServiceError(500, message);
	}
	switch ((WFErrorCode)[error code]) {
	case WFErrorUnknownElement:
		return ODataServiceError(404, message);
	case WFErrorNotAuthorized:
		return ODataServiceError(403, message);
	case WFErrorHandler:
		/* Host code that is not there: the server's to fix. */
		return ODataServiceError(500, message);
	case WFErrorInvalidState:
	case WFErrorSuspended:
	case WFErrorConflict:
		return ODataServiceError(409, message);
	default:
		return ODataServiceError(400, message);
	}
}

/* key == nil, key != nil. */
static NSPredicate *
WFODataIsNil(NSString *key, BOOL isNil)
{
	return [NSComparisonPredicate predicateWithLeftExpression:[NSExpression expressionForKeyPath:key]
	                                          rightExpression:[NSExpression expressionForConstantValue:nil]
	                                                 modifier:NSDirectPredicateModifier
	                                                     type:isNil ? NSEqualToPredicateOperatorType
	                                                                : NSNotEqualToPredicateOperatorType
	                                                  options:0];
}

/* What the engine keeps: read here, changed through its actions alone.
 * A principal with a tenants claim sees its tenants' rows and those of
 * no tenant: the tenant at tenantKeyPath. */
@interface WFODataHandler : ODataEntitySetHandler
@property (nonatomic, copy) NSString *tenantKeyPath;
/* The rows the handler's own condition shows, beside the tenants'. */
- (NSPredicate *)wf_visibleInRequest:(ODataRequest *)request;
@end

@implementation WFODataHandler

- (instancetype)initWithEntity:(NSEntityDescription *)entity
{
	if ((self = [super initWithEntity:entity])) {
		self.allowsInsert = NO;
		self.allowsUpdate = NO;
		self.allowsDelete = NO;
		self.tenantKeyPath = @"tenantId";
	}
	return self;
}

- (NSPredicate *)wf_visibleInRequest:(ODataRequest *)request
{
	(void)request;
	return nil;
}

- (NSPredicate *)predicateForVisibleObjectsInRequest:(ODataRequest *)request
{
	NSMutableArray *conditions = [NSMutableArray array];
	for (NSPredicate *condition in @[ [super predicateForVisibleObjectsInRequest:request] ?: [NSNull null],
	                                  [self wf_visibleInRequest:request] ?: [NSNull null] ]) {
		if (condition != (id)[NSNull null]) {
			[conditions addObject:condition];
		}
	}
	NSArray *tenants = WFODataTenants(request);
	if (tenants != nil && self.tenantKeyPath != nil) {
		[conditions addObject:WFTenantPredicate(self.tenantKeyPath, [tenants arrayByAddingObject:[NSNull null]])];
	}
	return [conditions count] == 0 ? nil
		: [conditions count] == 1 ? [conditions firstObject]
		: [NSCompoundPredicate andPredicateWithSubpredicates:conditions];
}

@end

/* Rows the handler shows where the condition holds. */
@interface WFODataFilteredHandler : WFODataHandler
@property (nonatomic, strong) NSPredicate *visible;
@end

@implementation WFODataFilteredHandler

- (NSPredicate *)wf_visibleInRequest:(ODataRequest *)request
{
	(void)request;
	return self.visible;
}

@end

/* Variables: a process instance's, at the root of its execution tree, and
 * a case instance's, each its own tenant's; a case worker without
 * Operations.Read sees the cases'. */
@interface WFODataVariablesHandler : WFODataHandler
@end

@implementation WFODataVariablesHandler

- (instancetype)initWithEntity:(NSEntityDescription *)entity
{
	if ((self = [super initWithEntity:entity])) {
		self.tenantKeyPath = nil;
	}
	return self;
}

- (NSPredicate *)wf_visibleInRequest:(ODataRequest *)request
{
	NSArray *tenants = WFODataTenants(request);
	NSArray *allowed = tenants != nil ? [tenants arrayByAddingObject:[NSNull null]] : nil;
	NSMutableArray *ofProcesses = [NSMutableArray arrayWithObjects:WFODataIsNil(@"execution", NO),
		WFODataIsNil(@"execution.parent", YES), WFODataIsNil(@"execution.eventScopeParent", YES), nil];
	NSMutableArray *ofCases = [NSMutableArray arrayWithObject:WFODataIsNil(@"caseExecution", NO)];
	if (allowed != nil) {
		[ofProcesses addObject:WFTenantPredicate(@"execution.tenantId", allowed)];
		[ofCases addObject:WFTenantPredicate(@"caseExecution.tenantId", allowed)];
	}
	NSPredicate *cases = [NSCompoundPredicate andPredicateWithSubpredicates:ofCases];
	if (!WFODataHasScope(request, WFODataScopeOperationsRead)) {
		return cases;
	}
	return [NSCompoundPredicate orPredicateWithSubpredicates:@[
		[NSCompoundPredicate andPredicateWithSubpredicates:ofProcesses], cases ]];
}

@end

/* Tasks: the caller's, or offered to them. */
@interface WFODataTasksHandler : WFODataHandler
@end

@implementation WFODataTasksHandler

- (NSPredicate *)wf_visibleInRequest:(ODataRequest *)request
{
	WFIdentity *identity = WFODataIdentity(request);
	if (identity == nil || WFODataHasScope(request, WFODataScopeReadAllTasks)) {
		return nil;
	}
	return [[[WFTaskQuery query] visibleTo:identity] wf_predicateWithDefinitionIds:nil error:NULL];
}

@end

/* Process definitions: those the caller may start. */
@interface WFODataDefinitionsHandler : WFODataHandler
@end

@implementation WFODataDefinitionsHandler

- (NSPredicate *)wf_visibleInRequest:(ODataRequest *)request
{
	WFIdentity *identity = WFODataIdentity(request);
	if (identity == nil || WFODataHasScope(request, WFODataScopeReadAllDefinitions)) {
		return nil;
	}
	NSPredicate *anyone = [NSComparisonPredicate predicateWithLeftExpression:[NSExpression expressionForKeyPath:@"starterLinks.@count"]
	                                                         rightExpression:[NSExpression expressionForConstantValue:@0]
	                                                                modifier:NSDirectPredicateModifier
	                                                                    type:NSEqualToPredicateOperatorType
	                                                                 options:0];
	return [NSCompoundPredicate orPredicateWithSubpredicates:@[
		anyone, WFLinksMatch(@"starterLinks", WFIdentityLinkStarter, identity) ]];
}

@end

@implementation WFODataService

+ (ODataService *)serviceForEngine:(WFProcessEngine *)engine serviceRoot:(NSURL *)serviceRoot
{
	return [self serviceForEngine:engine serviceRoot:serviceRoot groupsClaim:@"groups"];
}

+ (ODataService *)serviceForEngine:(WFProcessEngine *)engine
                       serviceRoot:(NSURL *)serviceRoot
                       groupsClaim:(NSString *)groupsClaim
{
	return [self serviceForEngine:engine serviceRoot:serviceRoot groupsClaim:groupsClaim tenantsClaim:@"tenants"];
}

+ (ODataService *)serviceForEngine:(WFProcessEngine *)engine
                       serviceRoot:(NSURL *)serviceRoot
                       groupsClaim:(NSString *)groupsClaim
                      tenantsClaim:(NSString *)tenantsClaim
{
	ODataService *service = [[ODataService alloc] initWithPersistentStoreCoordinator:engine.store.coordinator
	                                                                      serviceRoot:serviceRoot];
	service.namespaceName = @"WorkflowKit";
	service.configurationName = @"API";
	WFODataOperations *operations = [[WFODataOperations alloc] initWithEngine:engine];
	operations.groupsClaim = groupsClaim;
	operations.tenantsClaim = tenantsClaim;
	service.serviceOperations = operations;
	NSDictionary *entities = [service.model entitiesByName];
	NSSet *working = [NSSet setWithObjects:WFODataScopeWork, WFODataScopeOperationsRead, nil];
	NSSet *operating = [NSSet setWithObject:WFODataScopeOperationsRead];
	WFODataHandler *tasks = [[WFODataTasksHandler alloc] initWithEntity:[entities objectForKey:@"WFTask"]];
	tasks.readScopes = [NSSet setWithObjects:WFODataScopeWork, WFODataScopeReadAllTasks, nil];
	[service setHandler:tasks forEntitySet:@"Tasks"];
	WFODataHandler *definitions = [[WFODataDefinitionsHandler alloc] initWithEntity:[entities objectForKey:@"WFDefinitionRecord"]];
	definitions.readScopes = working;
	[service setHandler:definitions forEntitySet:@"ProcessDefinitions"];
	NSDictionary *sets = @{ @"Forms": @"WFFormRecord",
	                        @"Deployments": @"WFDeployment",
	                        @"Resources": @"WFResource",
	                        @"DecisionDefinitions": @"WFDecisionRecord",
	                        @"Jobs": @"WFJob",
	                        @"Incidents": @"WFIncident",
	                        @"ExternalTasks": @"WFExternalTask",
	                        @"HistoricActivityInstances": @"WFHistoricActivityInstance",
	                        @"HistoricVariableUpdates": @"WFHistoricVariableUpdate",
	                        @"HistoricIncidents": @"WFHistoricIncident",
	                        @"HistoricJobLogs": @"WFHistoricJobLog",
	                        @"HistoricDecisionInstances": @"WFHistoricDecisionInstance",
	                        @"HistoricProcessInstances": @"WFHistoricProcessInstance",
	                        @"HistoricTaskInstances": @"WFHistoricTaskInstance",
	                        @"CaseDefinitions": @"WFCaseRecord",
	                        @"CaseExecutions": @"WFCaseExecution",
	                        @"HistoricCaseInstances": @"WFHistoricCaseInstance",
	                        @"HistoricCaseActivityInstances": @"WFHistoricCaseActivityInstance" };
	NSSet *casing = [NSSet setWithObjects:WFODataScopeOperationsRead, WFODataScopeCaseWork, nil];
	for (NSString *set in sets) {
		WFODataHandler *handler = [[WFODataHandler alloc] initWithEntity:[entities objectForKey:[sets objectForKey:set]]];
		/* A form is its definition's tenant's, a resource its deployment's. */
		handler.tenantKeyPath = [set isEqualToString:@"Forms"] ? @"definition.tenantId"
			: [set isEqualToString:@"Resources"] ? @"deployment.tenantId" : @"tenantId";
		handler.readScopes = [set isEqualToString:@"Forms"] ? working
			: [set isEqualToString:@"ExternalTasks"] ? [NSSet setWithObjects:WFODataScopeOperationsRead,
			                                              WFODataScopeExternalWork, nil]
			: [set isEqualToString:@"CaseDefinitions"] || [set isEqualToString:@"CaseExecutions"] ? casing
			: operating;
		[service setHandler:handler forEntitySet:set];
	}
	/* A process instance is the root of its execution tree, and its
	 * variables are the root's own, not a scope's inside it. */
	WFODataFilteredHandler *instances =
		[[WFODataFilteredHandler alloc] initWithEntity:[entities objectForKey:@"WFExecution"]];
	/* Roots: not the event scopes completed subprocesses leave, which have
	 * no parent either. */
	instances.visible = [NSCompoundPredicate andPredicateWithSubpredicates:@[
		WFODataIsNil(@"parent", YES), WFODataIsNil(@"eventScopeParent", YES) ]];
	instances.readScopes = operating;
	[service setHandler:instances forEntitySet:@"ProcessInstances"];
	WFODataHandler *variables = [[WFODataVariablesHandler alloc] initWithEntity:[entities objectForKey:@"WFVariable"]];
	variables.readScopes = casing;
	[service setHandler:variables forEntitySet:@"Variables"];
	return service;
}

@end
