#import "WFCallActivity+Mapping.h"
#import "WFFeel.h"

@interface WFVariableMapping (WFApplying)
- (void)wf_applyTo:(NSDictionary *)variables into:(NSMutableDictionary *)result;
@end

@implementation WFVariableMapping (WFApplying)

/* The mapping applied to the variables it reads. */
- (void)wf_applyTo:(NSDictionary *)variables into:(NSMutableDictionary *)result
{
	if (self.isAllVariables) {
		[result addEntriesFromDictionary:variables];
	} else if (self.sourceExpression != nil) {
		[result setObject:[self.sourceExpression valueWithVariables:variables] forKey:self.target];
	} else if (!self.isBusinessKey) {
		/* A source that does not exist passes null, as the reference
		 * does. */
		[result setObject:[variables objectForKey:self.source] ?: [NSNull null] forKey:self.target];
	}
}

@end

@implementation WFCallActivity (WFMapping)

- (NSDictionary *)wf_inputsFrom:(NSDictionary *)visible local:(NSDictionary *)local
{
	NSMutableDictionary *result = [NSMutableDictionary dictionary];
	for (WFVariableMapping *mapping in self.inputs) {
		[mapping wf_applyTo:mapping.isLocal ? local : visible into:result];
	}
	return result;
}

- (NSDictionary *)wf_outputsFrom:(NSDictionary *)calledVariables local:(BOOL)local
{
	NSMutableDictionary *result = [NSMutableDictionary dictionary];
	for (WFVariableMapping *mapping in self.outputs) {
		if (mapping.isLocal == local) {
			[mapping wf_applyTo:calledVariables into:result];
		}
	}
	return result;
}

- (BOOL)wf_passesBusinessKey
{
	for (WFVariableMapping *mapping in self.inputs) {
		if (mapping.isBusinessKey) {
			return YES;
		}
	}
	return NO;
}

@end
