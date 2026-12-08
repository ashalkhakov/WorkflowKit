#import "WFThrownEvent.h"
#import "WFCommandContext+Runtime.h"
#import "WFCallActivity+Mapping.h"
#import "WFProcessDefinition+Structure.h"
#import "WFEntities.h"

@implementation WFThrownEvent
{
	WFEventTrigger _trigger;
	NSString *_code;
	__unsafe_unretained WFCommandContext *_command;
}

+ (instancetype)throwing:(WFEventTrigger)trigger code:(NSString *)code command:(WFCommandContext *)command
{
	return [[self alloc] initWithTrigger:trigger code:code command:command];
}

- (instancetype)initWithTrigger:(WFEventTrigger)trigger code:(NSString *)code command:(WFCommandContext *)command
{
	if ((self = [super init])) {
		_trigger = trigger;
		_code = [code copy];
		_command = command;
	}
	return self;
}

/* The catching event's code variable gets the code it caught. */
- (BOOL)caughtBy:(WFEvent *)catcher on:(WFExecutionEntity *)execution
{
	if (catcher.codeVariable == nil) {
		return YES;
	}
	return [_command setVariables:@{ catcher.codeVariable: _code ?: [NSNull null] } from:execution];
}

/* The boundary event on the node that catches it, in the node's scope. */
- (WFEvent *)catcherOn:(WFFlowNode *)node in:(WFProcessDefinition *)definition
{
	return [[definition scopeOfFlowNode:node.elementId] wf_boundaryOn:node catching:_trigger code:_code];
}

- (BOOL)propagateFrom:(WFExecutionEntity *)execution
{
	WFProcessDefinition *definition = [_command definitionForExecution:execution];
	WFExecutionEntity *scopeExecution = execution;
	/* The execution it came up through, just below this one. */
	WFExecutionEntity *below = nil;
	while (scopeExecution != nil) {
		WFProcessDefinition *inner = scopeExecution.isScope ? [_command definitionScopeOf:scopeExecution] : nil;
		if (inner != nil && ![inner wf_isEventSubProcess:scopeExecution.activityId]
		    && ![inner wf_isEventSubProcess:below.activityId]) {
			WFSubProcess *handler = [inner wf_eventSubProcessCatching:_trigger code:_code];
			if (handler != nil) {
				[self handledBy:handler in:inner on:scopeExecution];
				return YES;
			}
		}
		if (scopeExecution.parent == nil) {
			WFExecutionEntity *caller = scopeExecution.superExecution;
			if (caller == nil) {
				return NO;
			}
			definition = [_command definitionForExecution:caller];
			WFFlowNode *call = [definition flowNodeWithId:caller.activityId];
			WFEvent *catcher = [call isKindOfClass:[WFCallActivity class]] ? [self catcherOn:call in:definition] : nil;
			if (catcher != nil) {
				[self caughtBy:catcher atCall:(WFCallActivity *)call caller:caller from:scopeExecution];
				return YES;
			}
			below = nil;
			scopeExecution = caller;
			continue;
		}
		if (scopeExecution.isScope && !scopeExecution.parent.isMultiInstanceBody) {
			/* An instance's boundary events are its body's, which is next. */
			WFFlowNode *owner = [definition flowNodeWithId:scopeExecution.parent.activityId];
			WFEvent *catcher = [owner isKindOfClass:[WFTask class]] || [owner isKindOfClass:[WFSubProcess class]]
				? [self catcherOn:owner in:definition] : nil;
			if (catcher != nil) {
				if ([self caughtBy:catcher on:scopeExecution]) {
					[_command boundary:catcher firedOn:scopeExecution subscription:nil];
				}
				return YES;
			}
		}
		below = scopeExecution;
		scopeExecution = scopeExecution.parent;
	}
	return NO;
}

/* An event subprocess of the scope catches it: interrupting, it replaces
 * what the scope does; else it runs beside. */
- (void)handledBy:(WFSubProcess *)handler in:(WFProcessDefinition *)inner on:(WFExecutionEntity *)scopeExecution
{
	WFEvent *start = [handler.innerDefinition startEvent];
	if (![self caughtBy:start on:scopeExecution]) {
		return;
	}
	if (start.isInterrupting) {
		[_command interruptScope:scopeExecution];
		[_command enterNow:handler execution:scopeExecution];
	} else {
		[_command enterNow:handler execution:[_command pathBeside:scopeExecution keeping:[_command scopeWaitsOf:inner]]];
	}
}

/* Out of a called instance, the call activity's boundary event catches
 * it. A call activity with boundary events is a scope: the caller is its
 * scope execution, or, for one instance of a multi-instance call
 * activity, the instance under the body that has them. The outputs are
 * passed back as on a normal end. */
- (void)caughtBy:(WFEvent *)catcher
          atCall:(WFCallActivity *)call
          caller:(WFExecutionEntity *)caller
            from:(WFExecutionEntity *)called
{
	NSDictionary *outputs = [call wf_outputsFrom:[_command visibleVariables:called] local:NO];
	WFExecutionEntity *scopeOfCall = [caller isInstanceOf:call.elementId] ? caller.parent : caller;
	if ([_command setVariables:outputs from:caller] && [self caughtBy:catcher on:caller]) {
		[_command boundary:catcher firedOn:scopeOfCall subscription:nil];
	}
}

- (void)propagateFromBody:(WFExecutionEntity *)body of:(WFFlowNode *)node
{
	WFEvent *catcher = [self catcherOn:node in:[_command definitionForExecution:body]];
	if (catcher == nil) {
		[self propagateFrom:body.parent];
	} else if ([self caughtBy:catcher on:body]) {
		[_command boundary:catcher firedOn:body subscription:nil];
	}
}

@end
