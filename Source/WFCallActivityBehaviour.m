#import "WFCallActivityBehaviour.h"
#import "WFCaseRuntime.h"
#import "WFCommandContext+Runtime.h"
#import "WFCallActivity+Mapping.h"
#import "WFEntities.h"
#import "WFProcessDefinition.h"

static NSError *
WFCallError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@implementation WFCallActivityBehaviour
{
	WFCallActivity *_call;
	__unsafe_unretained WFCommandContext *_command;
}

+ (instancetype)behaviourOf:(WFCallActivity *)call command:(WFCommandContext *)command
{
	return [[self alloc] initWithCall:call command:command];
}

- (instancetype)initWithCall:(WFCallActivity *)call command:(WFCommandContext *)command
{
	if ((self = [super init])) {
		_call = call;
		_command = command;
	}
	return self;
}

- (void)execute:(WFExecutionEntity *)execution
{
	if (_call.callsCase) {
		[_command.cases callCase:_call execution:execution];
		return;
	}
	WFProcessDefinition *called = [_command calledDefinition:_call
	                                               variables:[_command visibleVariables:execution]
	                                                  tenant:execution.tenantId
	                                            deploymentId:[[_command definitionForExecution:execution] deploymentId]];
	if (called == nil) {
		return;
	}
	NSString *businessKey = [_call wf_passesBusinessKey] ? [execution processInstance].businessKey : nil;
	__block NSDictionary *inputs = [_call wf_inputsFrom:[_command visibleVariables:execution]
	                                              local:[execution localVariables]];
	if (_call.variableMapping != nil
	    && ![self mapVariablesOf:execution invoke:^BOOL(id<WFVariableMappingDelegate> delegate,
	                                                    WFDelegateExecution *context, NSError **error) {
		NSDictionary *mapped = [delegate inputVariables:inputs fromCalling:context error:error];
		inputs = mapped;
		return mapped != nil;
	}]) {
		return;
	}
	WFExecutionEntity *child = [_command startProcessInstance:called
	                                              businessKey:businessKey
	                                                variables:inputs
	                                               startEvent:nil
	                                           superExecution:execution];
	[_command.history activityOf:execution calledProcessInstance:child.processInstanceId];
}

+ (void)returnFrom:(NSDictionary *)calledVariables
                to:(WFExecutionEntity *)caller
           command:(WFCommandContext *)command
{
	WFFlowNode *node = [command node:caller.activityId of:caller];
	if (![node isKindOfClass:[WFCallActivity class]]) {
		[command fail:WFCallError(WFErrorInvalidState, [NSString stringWithFormat:
			@"the calling execution is at %@, not a call activity", caller.activityId])];
		return;
	}
	[[self behaviourOf:(WFCallActivity *)node command:command] returnFrom:calledVariables to:caller];
}

- (void)returnFrom:(NSDictionary *)calledVariables to:(WFExecutionEntity *)caller
{
	if (![_command setVariables:[_call wf_outputsFrom:calledVariables local:NO] from:caller]) {
		return;
	}
	NSDictionary *local = [_call wf_outputsFrom:calledVariables local:YES];
	for (NSString *name in local) {
		if (![_command setLocal:name value:[local objectForKey:name] on:caller]) {
			return;
		}
	}
	if (_call.variableMapping != nil
	    && ![self mapVariablesOf:caller invoke:^BOOL(id<WFVariableMappingDelegate> delegate,
	                                                 WFDelegateExecution *context, NSError **error) {
		return [delegate outputVariables:calledVariables toCalling:context error:error];
	}]) {
		return;
	}
	[_command completeActivity:caller];
}

/* The call's variable mapping delegate, called with the calling path; NO,
 * with the command failed, when it fails. */
- (BOOL)mapVariablesOf:(WFExecutionEntity *)execution
                invoke:(BOOL (^)(id<WFVariableMappingDelegate> delegate, WFDelegateExecution *context,
                                 NSError **error))invoke
{
	WFDelegateExecution *context = [[WFDelegateExecution alloc] initWithCommand:_command execution:execution];
	context.activityId = _call.elementId;
	context.fields = @{};
	NSError *error = nil;
	if (![_command call:_call.variableMapping protocol:@protocol(WFVariableMappingDelegate) fields:context.fields
	              error:&error invoke:^BOOL(id delegate, NSError **callError) {
		return invoke(delegate, context, callError);
	}]) {
		[_command fail:WFCallError(WFErrorHandler, [NSString stringWithFormat:@"the variable mapping of %@: %@",
			_call.elementId, [error localizedDescription]])];
		return NO;
	}
	return ![_command failed];
}

@end
