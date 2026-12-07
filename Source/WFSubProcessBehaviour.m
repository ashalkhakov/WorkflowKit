#import "WFSubProcessBehaviour.h"
#import "WFCommandContext+Runtime.h"
#import "WFProcessDefinition+Structure.h"
#import "WFEntities.h"
#import "WFFeel.h"
#import "WFCondition.h"

static BOOL
WFGone(NSManagedObject *object)
{
	return object == nil || [object isDeleted] || [object managedObjectContext] == nil;
}

static NSError *
WFSubProcessError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@interface WFSubProcessBehaviour ()
- (instancetype)initWithNode:(WFSubProcess *)node command:(WFCommandContext *)command;
@end

@implementation WFSubProcessBehaviour
{
@protected
	WFSubProcess *_node;
	__unsafe_unretained WFCommandContext *_command;
}

+ (instancetype)behaviourOf:(WFSubProcess *)node command:(WFCommandContext *)command
{
	Class kind = node.isAdHoc ? [WFAdHocSubProcessBehaviour class]
		: node.isTriggeredByEvent ? [WFEventSubProcessBehaviour class]
		: [WFSubProcessBehaviour class];
	return [[kind alloc] initWithNode:node command:command];
}

- (instancetype)initWithNode:(WFSubProcess *)node command:(WFCommandContext *)command
{
	if ((self = [super init])) {
		_node = node;
		_command = command;
	}
	return self;
}

- (void)begin:(WFExecutionEntity *)inner
{
	[_command beginScope:_node.innerDefinition on:inner];
}

- (void)start:(WFExecutionEntity *)inner
{
	[self begin:inner];
	WFEvent *start = [_node.innerDefinition startEvent];
	WFCommandContext *command = _command;
	[command schedule:^{
		if (!WFGone(inner)) {
			[command enter:start execution:inner];
		}
	}];
}

@end

@implementation WFAdHocSubProcessBehaviour

+ (instancetype)of:(WFExecutionEntity *)scope command:(WFCommandContext *)command
{
	if (!scope.isScope || scope.isConcurrent || scope.isMultiInstanceBody || scope.parent == nil
	    || scope.parent.isMultiInstanceBody) {
		return nil;
	}
	WFExecutionEntity *host = scope.parent;
	WFFlowNode *node = [command node:host.activityId of:host];
	if (![node isKindOfClass:[WFSubProcess class]] || ![(WFSubProcess *)node isAdHoc]) {
		return nil;
	}
	return [[self alloc] initWithNode:(WFSubProcess *)node command:command];
}

/* It waits, inactive, for its activities to be started and its free
 * catch events to fire. */
- (void)begin:(WFExecutionEntity *)inner
{
	[super begin:inner];
	inner.isActive = NO;
	for (WFEvent *event in [_node.innerDefinition wf_freeCatches]) {
		[_command arm:event on:inner];
	}
}

- (void)start:(WFExecutionEntity *)inner
{
	[self begin:inner];
}

/* Whether its completion condition holds, asked over the variables seen
 * from the execution; NO, with the command failed, when it cannot be
 * asked. */
- (BOOL)isCompleting:(WFExecutionEntity *)scope seenFrom:(WFExecutionEntity *)execution
{
	if (!scope.isCompleting && _node.completionCondition != nil) {
		NSError *error = nil;
		BOOL holds = [_node.completionCondition evaluateWithVariables:[_command visibleVariables:execution]
		                                                         error:&error];
		if (error != nil) {
			[_command fail:error];
			return NO;
		}
		scope.isCompleting = holds;
	}
	return scope.isCompleting;
}

- (BOOL)completes:(WFExecutionEntity *)scope
{
	if ([_command failed] || ![self isCompleting:scope seenFrom:scope]) {
		return NO;
	}
	NSArray *paths = [scope concurrentChildren];
	if ([paths count] == 0) {
		return YES;
	}
	if (!_node.cancelRemainingInstances) {
		return NO;
	}
	for (WFExecutionEntity *path in paths) {
		[_command cancelSubtree:path];
		[_command remove:path];
	}
	return YES;
}

- (BOOL)completesAfter:(WFExecutionEntity *)path
{
	WFExecutionEntity *scope = path.isConcurrent ? path.parent : path;
	if ([_command failed]) {
		return NO;
	}
	return [self isCompleting:scope seenFrom:path];
}

- (NSArray<NSString *> *)enabledActivitiesIn:(WFExecutionEntity *)scope
{
	if (scope.isCompleting || (_node.isSequential && [[scope concurrentChildren] count] > 0)) {
		return @[];
	}
	NSMutableArray *enabled = [NSMutableArray array];
	for (WFFlowNode *node in [_node.innerDefinition.nodes allValues]) {
		if (![node isKindOfClass:[WFEvent class]] && ![node isKindOfClass:[WFGateway class]]
		    && [node.incomingFlowIds count] == 0 && !node.isForCompensation
		    && !([node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTriggeredByEvent])) {
			[enabled addObject:node.elementId];
		}
	}
	return [enabled sortedArrayUsingSelector:@selector(compare:)];
}

- (BOOL)startActivity:(NSString *)activityId in:(WFExecutionEntity *)scope variables:(NSDictionary *)variables
{
	if (![[self enabledActivitiesIn:scope] containsObject:activityId ?: @""]) {
		[_command fail:WFSubProcessError(WFErrorInvalidState, [NSString stringWithFormat:
			@"%@ cannot start in %@: it is not one of its activities with no incoming flow, or the subprocess is completing%@",
			activityId, _node.elementId, _node.isSequential ? @" or running another" : @""])];
		return NO;
	}
	WFExecutionEntity *path = [_command pathBeside:scope keeping:[_command scopeWaitsOf:_node.innerDefinition]];
	for (NSString *name in variables) {
		if (![_command setLocal:name value:[variables objectForKey:name] on:path]) {
			return NO;
		}
	}
	WFFlowNode *target = [_node.innerDefinition nodeWithId:activityId];
	WFCommandContext *command = _command;
	[command schedule:^{
		if (!WFGone(path)) {
			[command enter:target execution:path];
		}
	}];
	return YES;
}

- (void)complete:(WFExecutionEntity *)scope
{
	scope.isCompleting = YES;
	if ([self completes:scope]) {
		[_command scopeEnded:scope];
	}
}

@end

@implementation WFEventSubProcessBehaviour

- (void)triggeredOn:(WFExecutionEntity *)scopeExecution
{
	if ([_node.innerDefinition startEvent].isInterrupting) {
		/* Everything else in the scope stops; the scope goes on in the
		 * event subprocess and ends with it. */
		[_command interruptScope:scopeExecution];
		[_command enterNow:_node execution:scopeExecution];
		return;
	}
	/* Beside the scope's other paths; a message or signal start stays
	 * armed for the next one. */
	WFExecutionEntity *path = [_command pathBeside:scopeExecution
	                                       keeping:[_command scopeWaitsOf:[_command definitionScopeOf:scopeExecution]]];
	[_command enterNow:_node execution:path];
}

@end
