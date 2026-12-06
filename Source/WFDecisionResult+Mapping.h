#import "WFDecision.h"
#import "WFFlowElements.h"

@interface WFDecisionResult (WFMapping)
/* What of the result the task keeps, as its mapDecisionResult says: the
 * result list, the single result, the single entry, or the entries of the
 * one output collected. NSNull for nothing; nil, with a WFErrorDecision
 * error naming the task, when the result does not fit the mapping. */
- (id)wf_valueMappedBy:(WFTask *)task error:(NSError **)error;
@end
