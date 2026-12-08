#import "WFMultiInstanceBehaviour.h"
#import "WFCommandContext+Runtime.h"
#import "WFThrownEvent.h"
#import "WFSubProcessBehaviour.h"
#import "WFEntities.h"
#import "WFFeel.h"

static NSString * const WFNrOfInstances = @"nrOfInstances";
static NSString * const WFNrOfActiveInstances = @"nrOfActiveInstances";
static NSString * const WFNrOfCompletedInstances = @"nrOfCompletedInstances";
static NSString * const WFLoopCounter = @"loopCounter";

static BOOL
WFGone(NSManagedObject *object)
{
	return [object isDeleted] || [object managedObjectContext] == nil;
}

static NSError *
WFLoopError(NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain code:WFErrorInvalidState
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@interface WFMultiInstanceBehaviour ()
{
@protected
	WFFlowNode *_node;
	__unsafe_unretained WFCommandContext *_command;
}
- (instancetype)initWithNode:(WFFlowNode *)node command:(WFCommandContext *)command;
/* The body is ready: its first instances start. */
- (void)begin:(WFExecutionEntity *)body;
/* An instance has been counted: another starts, or the body ends. */
- (void)after:(NSInteger)completed active:(NSInteger)active body:(WFExecutionEntity *)body;
- (NSInteger)count:(NSString *)name of:(WFExecutionEntity *)body;
- (void)setCount:(NSString *)name to:(NSInteger)value on:(WFExecutionEntity *)body;
- (void)newInstance:(NSUInteger)index body:(WFExecutionEntity *)body item:(id)item;
- (void)completeBody:(WFExecutionEntity *)body;
@end

/* A collection's items, or a cardinality's count, each an instance:
 * all at once, or one after another. */
@interface WFCollectionLoopBehaviour : WFMultiInstanceBehaviour
@end

/* The activity again while its loop condition holds. */
@interface WFStandardLoopBehaviour : WFMultiInstanceBehaviour
@end

@implementation WFMultiInstanceBehaviour

+ (instancetype)behaviourOf:(WFFlowNode *)node command:(WFCommandContext *)command
{
	Class kind = [node.multiInstance isKindOfClass:[WFStandardLoop class]]
		? [WFStandardLoopBehaviour class] : [WFCollectionLoopBehaviour class];
	return [[kind alloc] initWithNode:node command:command];
}

- (instancetype)initWithNode:(WFFlowNode *)node command:(WFCommandContext *)command
{
	if ((self = [super init])) {
		_node = node;
		_command = command;
	}
	return self;
}

- (NSInteger)count:(NSString *)name of:(WFExecutionEntity *)body
{
	return [[[body localVariableNamed:name] wf_value] integerValue];
}

- (void)setCount:(NSString *)name to:(NSInteger)value on:(WFExecutionEntity *)body
{
	[_command setLocal:name value:[NSNumber numberWithInteger:value] on:body];
}

+ (void)instanceRemovedFrom:(WFExecutionEntity *)body command:(WFCommandContext *)command
{
	NSInteger active = [[[body localVariableNamed:WFNrOfActiveInstances] wf_value] integerValue];
	[command setLocal:WFNrOfActiveInstances value:[NSNumber numberWithInteger:MAX(0, active - 1)] on:body];
}

- (void)enter:(WFExecutionEntity *)execution
{
	WFProcessDefinition *scope = [_command scopeOf:_node.elementId execution:execution];
	execution.activityId = _node.elementId;
	execution.activityInstanceId = [WFCommandContext newId];
	[_command.history bodyStarted:_node execution:execution];
	if (![self canBegin:execution]) {
		return;
	}
	WFExecutionEntity *body = [_command newChildOf:execution concurrent:NO];
	body.isMultiInstanceBody = YES;
	body.activityId = _node.elementId;
	body.isActive = NO;
	execution.isActive = NO;
	[_command armBoundaryEventsOf:_node scope:scope on:body];
	[self begin:body];
}

/* Whether what the instances are made from can be read; NO, with the
 * command failed, when it cannot. */
- (BOOL)canBegin:(WFExecutionEntity *)execution
{
	(void)execution;
	return YES;
}

- (void)begin:(WFExecutionEntity *)body
{
	(void)body;
}

- (void)after:(NSInteger)completed active:(NSInteger)active body:(WFExecutionEntity *)body
{
	(void)completed;
	(void)active;
	(void)body;
}

- (void)newInstance:(NSUInteger)index body:(WFExecutionEntity *)body item:(id)item
{
	WFExecutionEntity *instance = [_command newChildOf:body concurrent:NO];
	instance.activityId = _node.elementId;
	[_command setLocal:WFLoopCounter value:[NSNumber numberWithUnsignedInteger:index] on:instance];
	NSString *elementVariable = _node.multiInstance.elementVariable;
	if (elementVariable != nil) {
		[_command setLocal:elementVariable value:item on:instance];
	}
	/* The instance's own, so what completes it sets it there rather than
	 * where every instance would. */
	NSString *outputElement = _node.multiInstance.outputElement;
	if (outputElement != nil) {
		[_command setLocal:outputElement value:[NSNull null] on:instance];
	}
	WFFlowNode *node = _node;
	WFCommandContext *command = _command;
	[_command schedule:^{
		if (!WFGone(instance)) {
			[command enter:node execution:instance];
		}
	}];
}

- (void)startInstance:(WFExecutionEntity *)instance
{
	instance.activityId = _node.elementId;
	instance.activityInstanceId = [WFCommandContext newId];
	instance.isActive = YES;
	[_command.history activityStarted:_node execution:instance];
	if (![_command mapInputsOf:_node from:instance into:instance]
	    || ![_command fire:_node.executionListeners event:WFListenerEventStart on:instance
	              activity:_node.elementId canceled:NO]) {
		return;
	}
	if ([_node isKindOfClass:[WFSubProcess class]]) {
		WFExecutionEntity *inner = [_command newChildOf:instance concurrent:NO];
		instance.isActive = NO;
		[[WFSubProcessBehaviour behaviourOf:(WFSubProcess *)_node command:_command] start:inner];
		return;
	}
	[_command execute:_node scope:[_command scopeOf:_node.elementId execution:instance] execution:instance];
}

- (void)instanceCompleted:(WFExecutionEntity *)instance
{
	WFExecutionEntity *body = instance.parent;
	[_command.history activityEnded:instance.activityInstanceId canceled:NO];
	if (![_command mapOutputsOf:_node from:instance to:body]) {
		return;
	}
	NSString *output = _node.multiInstance.outputCollection;
	if (output != nil) {
		/* Its slot in the output collection: two instances finishing at
		 * once both update the list, and conflict. */
		id value = [[_command visibleVariables:instance] objectForKey:_node.multiInstance.outputElement];
		NSUInteger index = [[[instance localVariableNamed:WFLoopCounter] wf_value] unsignedIntegerValue];
		NSMutableArray *slots = [[[body localVariableNamed:output] wf_value] mutableCopy];
		if (index < [slots count]) {
			[slots replaceObjectAtIndex:index withObject:value ?: [NSNull null]];
			[_command setLocal:output value:slots on:body];
		}
	}
	id loopCounter = [[instance localVariableNamed:WFLoopCounter] wf_value];
	[_command remove:instance];
	/* Two instances finishing at once both update the body's counts, so
	 * their commands conflict rather than each missing the other. */
	body.lockRevision += 1;
	NSInteger completed = [self count:WFNrOfCompletedInstances of:body] + 1;
	NSInteger active = [self count:WFNrOfActiveInstances of:body] - 1;
	[self setCount:WFNrOfCompletedInstances to:completed on:body];
	[self setCount:WFNrOfActiveInstances to:active on:body];
	if (![self throwBehaviorOf:body loopCounter:loopCounter first:completed == 1]) {
		return;
	}
	[self after:completed active:active body:body];
}

/* The events the activity's behavior says are thrown from its body as an
 * instance completes. NO when that failed or a boundary event caught one
 * and interrupted the activity. */
- (BOOL)throwBehaviorOf:(WFExecutionEntity *)body loopCounter:(id)loopCounter first:(BOOL)first
{
	WFMultiInstance *loop = _node.multiInstance;
	if (loop.behavior == WFMultiInstanceBehaviorAll) {
		return YES;
	}
	NSMutableDictionary *variables = [[_command visibleVariables:body] mutableCopy];
	[variables setObject:loopCounter ?: [NSNull null] forKey:WFLoopCounter];
	NSMutableArray *events = [NSMutableArray array];
	if (loop.behaviorEvent != nil && (loop.behavior == WFMultiInstanceBehaviorNone
	                                  || (loop.behavior == WFMultiInstanceBehaviorOne && first))) {
		[events addObject:loop.behaviorEvent];
	}
	if (loop.behavior == WFMultiInstanceBehaviorComplex) {
		for (WFComplexBehavior *complex in loop.complexBehaviors) {
			NSError *error = nil;
			BOOL holds = [complex.condition evaluateWithVariables:variables error:&error];
			if (error != nil) {
				[_command fail:error];
				return NO;
			}
			if (holds) {
				[events addObject:complex.event];
			}
		}
	}
	for (WFEvent *event in events) {
		NSDictionary *payload = [self payloadOf:event body:body variables:variables loopCounter:loopCounter];
		if (event.trigger == WFEventTriggerSignal) {
			[_command broadcastSignal:event.signalName variables:payload processInstanceId:nil
			                  tenants:[_command tenantsReachedFrom:body]];
		} else if (event.trigger == WFEventTriggerMessage) {
			[_command.messages send:event.messageName from:event payload:payload execution:body];
		} else if (event.trigger == WFEventTriggerEscalation) {
			[[WFThrownEvent throwing:WFEventTriggerEscalation code:event.escalationCode command:_command]
				propagateFromBody:body of:_node];
		}
		if ([_command failed] || WFGone(body)) {
			return NO;
		}
	}
	return YES;
}

/* What a signal or message carries: the event's inputs, else the body's
 * counts and the instance's loop counter. */
- (NSDictionary *)payloadOf:(WFEvent *)event
                       body:(WFExecutionEntity *)body
                  variables:(NSDictionary *)variables
                loopCounter:(id)loopCounter
{
	if ([event.inputParameters count] == 0) {
		return @{
			WFNrOfInstances: [variables objectForKey:WFNrOfInstances] ?: [NSNull null],
			WFNrOfActiveInstances: [variables objectForKey:WFNrOfActiveInstances] ?: [NSNull null],
			WFNrOfCompletedInstances: [variables objectForKey:WFNrOfCompletedInstances] ?: [NSNull null],
			WFLoopCounter: loopCounter ?: [NSNull null],
		};
	}
	NSMutableDictionary *seen = [[_command variablesOf:event seenFrom:body] mutableCopy];
	[seen setObject:loopCounter ?: [NSNull null] forKey:WFLoopCounter];
	NSMutableDictionary *inputs = [NSMutableDictionary dictionary];
	for (WFParameter *parameter in event.inputParameters) {
		[inputs setObject:parameter.expression != nil ? [parameter.expression valueWithVariables:seen]
			: [NSNull null] forKey:parameter.name];
	}
	return inputs;
}

/* Every instance is done: the path that arrived leaves the activity. */
- (void)completeBody:(WFExecutionEntity *)body
{
	WFExecutionEntity *path = body.parent;
	NSString *output = _node.multiInstance.outputCollection;
	id outputs = output != nil ? [[body localVariableNamed:output] wf_value] : nil;
	[_command remove:body];
	path.isActive = YES;
	[_command.history activityEnded:path.activityInstanceId canceled:NO];
	if (output != nil && ![_command setVariables:@{ output: outputs ?: @[] } from:path]) {
		return;
	}
	if (_node.multiInstance.isAsyncAfter) {
		/* The command stops here; a job takes the outgoing flows. */
		[_command.jobs job:WFJobTypeAsyncAfter execution:path node:_node due:[NSDate date]
		         exclusive:_node.multiInstance.isExclusive];
		return;
	}
	[_command leaveNow:_node execution:path];
}

@end

@implementation WFCollectionLoopBehaviour
{
	NSArray *_items;
}

/* The instances' items, for a collection, or as many NSNulls as the
 * cardinality says; nil, with the command failed, for a value that is
 * neither a list nor a whole number of zero or more. */
- (NSArray *)itemsAt:(WFExecutionEntity *)execution
{
	WFMultiInstance *loop = _node.multiInstance;
	NSDictionary *variables = [_command visibleVariables:execution];
	if (loop.collection != nil) {
		id items = [loop.collection valueWithVariables:variables];
		if (![items isKindOfClass:[NSArray class]]) {
			[_command fail:WFLoopError([NSString stringWithFormat:@"%@: the collection %@ is not a list",
				_node.elementId, [loop.collection expressionString]])];
			return nil;
		}
		return items;
	}
	id count = [loop.loopCardinality valueWithVariables:variables];
	NSInteger whole = [count isKindOfClass:[NSNumber class]] ? [count integerValue] : -1;
	if (whole < 0 || whole > 100000 || [count doubleValue] != (double)whole) {
		[_command fail:WFLoopError([NSString stringWithFormat:
			@"%@: the loop cardinality %@ is not a whole number of instances", _node.elementId,
			[loop.loopCardinality expressionString]])];
		return nil;
	}
	NSMutableArray *items = [NSMutableArray array];
	for (NSInteger i = 0; i < whole; i++) {
		[items addObject:[NSNull null]];
	}
	return items;
}

- (BOOL)canBegin:(WFExecutionEntity *)execution
{
	_items = [self itemsAt:execution];
	return _items != nil;
}

- (void)begin:(WFExecutionEntity *)body
{
	NSUInteger count = [_items count];
	NSUInteger first = _node.multiInstance.isSequential ? MIN(count, (NSUInteger)1) : count;
	[self setCount:WFNrOfInstances to:(NSInteger)count on:body];
	[self setCount:WFNrOfActiveInstances to:(NSInteger)first on:body];
	[self setCount:WFNrOfCompletedInstances to:0 on:body];
	NSString *output = _node.multiInstance.outputCollection;
	if (output != nil) {
		/* A slot for each instance, which it fills as it completes. */
		NSMutableArray *slots = [NSMutableArray arrayWithCapacity:count];
		for (NSUInteger i = 0; i < count; i++) {
			[slots addObject:[NSNull null]];
		}
		[_command setLocal:output value:slots on:body];
	}
	if (count == 0) {
		[self completeBody:body];
		return;
	}
	for (NSUInteger i = 0; i < first; i++) {
		[self newInstance:i body:body item:[_items objectAtIndex:i]];
	}
}

/* When the completion condition holds the others are canceled; a
 * sequential one starts the next; once none is active, it is done. */
- (void)after:(NSInteger)completed active:(NSInteger)active body:(WFExecutionEntity *)body
{
	WFFeelExpression *condition = _node.multiInstance.completionCondition;
	if (condition != nil) {
		NSError *error = nil;
		BOOL done = [condition evaluateWithVariables:[_command visibleVariables:body] error:&error];
		if (error != nil) {
			[_command fail:error];
			return;
		}
		if (done) {
			for (WFExecutionEntity *other in [body.children allObjects]) {
				if (![other isDeleted]) {
					[_command cancelSubtree:other];
					[_command remove:other];
				}
			}
			[self setCount:WFNrOfActiveInstances to:0 on:body];
			[self completeBody:body];
			return;
		}
	}
	NSInteger total = [self count:WFNrOfInstances of:body];
	if (_node.multiInstance.isSequential && completed < total) {
		/* The collection is read again, as it is now. */
		NSArray *items = [self itemsAt:body.parent];
		if (items == nil) {
			return;
		}
		id item = (NSUInteger)completed < [items count] ? [items objectAtIndex:(NSUInteger)completed] : [NSNull null];
		[self setCount:WFNrOfActiveInstances to:1 on:body];
		[self newInstance:(NSUInteger)completed body:body item:item];
		return;
	}
	if (active <= 0) {
		[self completeBody:body];
	}
}

@end

@implementation WFStandardLoopBehaviour

- (void)begin:(WFExecutionEntity *)body
{
	[self setCount:WFNrOfActiveInstances to:0 on:body];
	[self setCount:WFNrOfCompletedInstances to:0 on:body];
	[self loop:body runs:0 test:[(WFStandardLoop *)_node.multiInstance isTestBefore]];
}

- (void)after:(NSInteger)completed active:(NSInteger)active body:(WFExecutionEntity *)body
{
	(void)active;
	[self loop:body runs:completed test:YES];
}

/* It has run runs times: it runs again unless that is its maximum or,
 * when test says to ask, its condition does not hold. */
- (void)loop:(WFExecutionEntity *)body runs:(NSInteger)runs test:(BOOL)test
{
	WFStandardLoop *loop = (WFStandardLoop *)_node.multiInstance;
	BOOL again = loop.loopMaximum == nil || runs < [loop.loopMaximum integerValue];
	if (again && test && loop.loopCondition != nil) {
		NSError *error = nil;
		again = [loop.loopCondition evaluateWithVariables:[_command visibleVariables:body] error:&error];
		if (error != nil) {
			[_command fail:error];
			return;
		}
	}
	if (!again) {
		[self completeBody:body];
		return;
	}
	[self setCount:WFNrOfActiveInstances to:1 on:body];
	[self newInstance:(NSUInteger)runs body:body item:nil];
}

@end
