#import "WFDecisionResult+Mapping.h"

static NSError *
WFMappingError(NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain code:WFErrorDecision
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@implementation WFDecisionResult (WFMapping)

- (id)wf_valueMappedBy:(WFTask *)task error:(NSError **)error
{
	NSError *problem = nil;
	id value = nil;
	switch (task.mapDecisionResult) {
	case WFDecisionResultMappingResultList:
		value = self.resultList;
		break;
	case WFDecisionResultMappingSingleResult:
		value = [self singleResult:&problem];
		break;
	case WFDecisionResultMappingSingleEntry:
		value = [self singleEntry:&problem];
		break;
	case WFDecisionResultMappingCollectEntries: {
		NSMutableSet *names = [NSMutableSet set];
		for (NSDictionary *each in self.resultList) {
			[names addObjectsFromArray:[each allKeys]];
		}
		if ([names count] > 1) {
			problem = WFMappingError([NSString stringWithFormat:
				@"collectEntries needs a single output, and the result has %@",
				[[[names allObjects] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "]]);
		}
		value = [self collectEntries:[names anyObject]];
		break;
	}
	}
	if (problem != nil) {
		if (error != NULL) {
			*error = WFMappingError([NSString stringWithFormat:@"%@: %@", task.elementId,
				[problem localizedDescription]]);
		}
		return nil;
	}
	return value ?: [NSNull null];
}

@end
