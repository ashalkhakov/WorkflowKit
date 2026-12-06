#import "WFModification.h"
#import "WFCommandContext.h"
#import "WFProcessDefinition+Structure.h"
#import "WFEntities.h"

static NSError *
WFModificationError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

static BOOL
WFGone(NSManagedObject *object)
{
	return [object isDeleted] || [object managedObjectContext] == nil;
}

/* One step of a modification: it applies itself to the instance. */
@interface WFModificationInstruction : NSObject
- (BOOL)checkVariables:(NSError **)error;
- (void)applyTo:(WFExecutionEntity *)root in:(WFCommandContext *)command;
@end

@implementation WFModificationInstruction

- (BOOL)checkVariables:(NSError **)error
{
	(void)error;
	return YES;
}

- (void)applyTo:(WFExecutionEntity *)root in:(WFCommandContext *)command
{
	(void)root;
	(void)command;
}

/* The scope execution the node's flow runs in: the subprocess instances
 * around it, found or opened, the ancestor saying which when there are
 * several. nil, with the command failed, when that cannot be. */
- (WFExecutionEntity *)scopeExecutionFor:(WFFlowNode *)node
                                    root:(WFExecutionEntity *)root
                                ancestor:(NSString *)ancestor
                                      in:(WFCommandContext *)command
{
	WFProcessDefinition *definition = [command definitionForExecution:root];
	NSMutableArray *chain = [NSMutableArray array];
	for (WFProcessDefinition *scope = [definition scopeOfFlowNode:node.elementId];
	     scope != nil && scope != definition; ) {
		WFSubProcess *container = [definition wf_containerOf:scope];
		if (container == nil) {
			break;
		}
		[chain insertObject:container atIndex:0];
		scope = [definition scopeOfFlowNode:container.elementId];
	}
	WFExecutionEntity *current = root;
	for (WFSubProcess *container in chain) {
		if (container.multiInstance != nil || container.isTriggeredByEvent) {
			[command fail:WFModificationError(WFErrorInvalidState, [NSString stringWithFormat:
				@"%@ is inside %@, and instances cannot be started inside a %@ subprocess",
				node.elementId, container.elementId, container.multiInstance != nil ? @"multi-instance" : @"event"])];
			return nil;
		}
		NSMutableArray *hosts = [NSMutableArray array];
		for (WFExecutionEntity *execution in [current subtree]) {
			if ([execution.activityId isEqualToString:container.elementId] && execution.activityInstanceId != nil
			    && ![execution.parent.activityInstanceId isEqualToString:execution.activityInstanceId]
			    && (ancestor == nil || [execution isUnderActivityInstance:ancestor]
			        || [execution executionOfActivityInstance:ancestor] != nil)) {
				[hosts addObject:execution];
			}
		}
		if ([hosts count] > 1) {
			[command fail:WFModificationError(WFErrorInvalidState, [NSString stringWithFormat:
				@"%@ has %lu instances; name the ancestor activity instance to start %@ in",
				container.elementId, (unsigned long)[hosts count], node.elementId])];
			return nil;
		}
		if ([hosts count] == 1) {
			WFExecutionEntity *inner = nil;
			for (WFExecutionEntity *child in [[hosts firstObject] children]) {
				if (child.isScope && !child.isConcurrent && !WFGone(child)) {
					inner = child;
				}
			}
			current = inner ?: current;
			continue;
		}
		current = [command openScope:container on:[command newPathIn:current]];
		if (current == nil) {
			return nil;
		}
	}
	return current;
}

/* A path that takes the flow, in the scope it leaves from. */
- (void)take:(WFSequenceFlow *)flow root:(WFExecutionEntity *)root in:(WFCommandContext *)command
{
	WFProcessDefinition *definition = [command definitionForExecution:root];
	WFFlowNode *source = [definition flowNodeWithId:flow.sourceId];
	WFExecutionEntity *scopeExecution = [self scopeExecutionFor:source root:root ancestor:nil in:command];
	if (scopeExecution == nil) {
		return;
	}
	[command take:@[ flow ] scope:[definition scopeOfFlowNode:source.elementId]
	    execution:[command newPathIn:scopeExecution]];
}

@end

/* A new path that enters the activity, its variables the path's own. */
@interface WFStartBeforeInstruction : WFModificationInstruction
@property (nonatomic, copy) NSString *activityId;
@property (nonatomic, copy) NSString *ancestor;
@property (nonatomic, copy) NSDictionary *variables;
@end

@implementation WFStartBeforeInstruction

- (BOOL)checkVariables:(NSError **)error
{
	return self.variables == nil || [WFCommandContext areStorableVariables:self.variables error:error];
}

- (void)applyTo:(WFExecutionEntity *)root in:(WFCommandContext *)command
{
	WFFlowNode *node = [[command definitionForExecution:root] flowNodeWithId:self.activityId];
	if (node == nil || ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node kind] == WFEventKindBoundary)) {
		[command fail:WFModificationError(WFErrorUnknownElement, [NSString stringWithFormat:node == nil
			? @"the process has no activity %@" : @"%@ is a boundary event; start after it instead", self.activityId])];
		return;
	}
	WFExecutionEntity *scopeExecution = [self scopeExecutionFor:node root:root ancestor:self.ancestor in:command];
	if (scopeExecution == nil) {
		return;
	}
	WFExecutionEntity *path = [command newPathIn:scopeExecution];
	for (NSString *name in self.variables) {
		if (![command setLocal:name value:[self.variables objectForKey:name] on:path]) {
			return;
		}
	}
	[command schedule:^{
		if (!WFGone(path)) {
			[command enter:node execution:path];
		}
	}];
}

@end

/* A new path that leaves the activity by its one outgoing flow. */
@interface WFStartAfterInstruction : WFModificationInstruction
@property (nonatomic, copy) NSString *activityId;
@end

@implementation WFStartAfterInstruction

- (void)applyTo:(WFExecutionEntity *)root in:(WFCommandContext *)command
{
	WFProcessDefinition *definition = [command definitionForExecution:root];
	WFFlowNode *node = [definition flowNodeWithId:self.activityId];
	NSArray *outgoing = [[definition scopeOfFlowNode:self.activityId] outgoingFlowsFrom:self.activityId];
	if (node == nil || [outgoing count] != 1) {
		[command fail:WFModificationError(WFErrorInvalidState, [NSString stringWithFormat:node == nil
			? @"the process has no activity %@" : @"%@ has %lu outgoing flows; start after an activity with one",
			self.activityId, (unsigned long)[outgoing count]])];
		return;
	}
	[self take:[outgoing firstObject] root:root in:command];
}

@end

/* A new path on the sequence flow. */
@interface WFStartTransitionInstruction : WFModificationInstruction
@property (nonatomic, copy) NSString *flowId;
@end

@implementation WFStartTransitionInstruction

- (void)applyTo:(WFExecutionEntity *)root in:(WFCommandContext *)command
{
	WFProcessDefinition *definition = [command definitionForExecution:root];
	WFSequenceFlow *flow = [definition wf_flowWithId:self.flowId];
	if (flow == nil || [definition flowNodeWithId:flow.sourceId] == nil) {
		[command fail:WFModificationError(WFErrorUnknownElement, [NSString stringWithFormat:
			@"the process has no sequence flow %@", self.flowId])];
		return;
	}
	[self take:flow root:root in:command];
}

@end

@interface WFCancelInstruction : WFModificationInstruction
@property (nonatomic, copy) NSString *activityInstanceId;
@end

@implementation WFCancelInstruction

- (void)applyTo:(WFExecutionEntity *)root in:(WFCommandContext *)command
{
	[command cancelActivityInstance:self.activityInstanceId under:root];
}

@end

/* Every instance of the activity. */
@interface WFCancelAllInstruction : WFModificationInstruction
@property (nonatomic, copy) NSString *activityId;
@end

@implementation WFCancelAllInstruction

- (void)applyTo:(WFExecutionEntity *)root in:(WFCommandContext *)command
{
	NSMutableArray *instances = [NSMutableArray array];
	for (WFExecutionEntity *execution in [root subtree]) {
		if ([execution.activityId isEqualToString:self.activityId] && execution.activityInstanceId != nil
		    && ![instances containsObject:execution.activityInstanceId]) {
			[instances addObject:execution.activityInstanceId];
		}
	}
	for (NSString *activityInstanceId in instances) {
		/* An instance inside one canceled before it is gone already. */
		if ([root executionOfActivityInstance:activityInstanceId] != nil) {
			[command cancelActivityInstance:activityInstanceId under:root];
		}
	}
}

@end

@implementation WFProcessInstanceModification
{
	NSMutableArray<WFModificationInstruction *> *_instructions;
}

+ (instancetype)modificationOfProcessInstance:(NSString *)processInstanceId
{
	return [[self alloc] initWithProcessInstance:processInstanceId];
}

- (instancetype)initWithProcessInstance:(NSString *)processInstanceId
{
	self = [super init];
	if (self) {
		_processInstanceId = [processInstanceId copy];
		_instructions = [NSMutableArray array];
	}
	return self;
}

- (instancetype)add:(WFModificationInstruction *)instruction
{
	[_instructions addObject:instruction];
	return self;
}

- (instancetype)startBeforeActivity:(NSString *)activityId
{
	return [self startBeforeActivity:activityId ancestor:nil variables:nil];
}

- (instancetype)startBeforeActivity:(NSString *)activityId
                           ancestor:(NSString *)ancestorActivityInstanceId
                          variables:(NSDictionary *)variables
{
	WFStartBeforeInstruction *instruction = [[WFStartBeforeInstruction alloc] init];
	instruction.activityId = activityId ?: @"";
	instruction.ancestor = ancestorActivityInstanceId;
	instruction.variables = variables;
	return [self add:instruction];
}

- (instancetype)startAfterActivity:(NSString *)activityId
{
	WFStartAfterInstruction *instruction = [[WFStartAfterInstruction alloc] init];
	instruction.activityId = activityId ?: @"";
	return [self add:instruction];
}

- (instancetype)startTransition:(NSString *)flowId
{
	WFStartTransitionInstruction *instruction = [[WFStartTransitionInstruction alloc] init];
	instruction.flowId = flowId ?: @"";
	return [self add:instruction];
}

- (instancetype)cancelActivityInstance:(NSString *)activityInstanceId
{
	WFCancelInstruction *instruction = [[WFCancelInstruction alloc] init];
	instruction.activityInstanceId = activityInstanceId ?: @"";
	return [self add:instruction];
}

- (instancetype)cancelAllForActivity:(NSString *)activityId
{
	WFCancelAllInstruction *instruction = [[WFCancelAllInstruction alloc] init];
	instruction.activityId = activityId ?: @"";
	return [self add:instruction];
}

- (BOOL)wf_checkVariables:(NSError **)error
{
	for (WFModificationInstruction *instruction in _instructions) {
		if (![instruction checkVariables:error]) {
			return NO;
		}
	}
	return YES;
}

- (void)wf_applyTo:(WFExecutionEntity *)root in:(WFCommandContext *)command
{
	if (root.suspended) {
		[command fail:WFModificationError(WFErrorSuspended, [NSString stringWithFormat:
			@"process instance %@ is suspended", root.processInstanceId])];
		return;
	}
	for (WFModificationInstruction *instruction in [_instructions copy]) {
		if ([command failed]) {
			return;
		}
		[instruction applyTo:root in:command];
		/* Each instruction's work is done before the next looks. */
		[command runAgenda];
	}
	if (![command failed] && !WFGone(root) && root.activityId == nil && [root.children count] == 0) {
		[command deleteProcessInstance:root reason:@"all activity instances were canceled"];
	}
}

@end
