#import "WFFlowElements.h"

/* What a call activity's mappings pass between the caller and the called
 * instance. */
@interface WFCallActivity (WFMapping)
/* What the inputs pass to the called instance: a local one reads the
 * activity's own variables, the others every variable visible there. */
- (NSDictionary *)wf_inputsFrom:(NSDictionary *)visible local:(NSDictionary *)local;
/* What the outputs, the local ones or the others, bring back from the
 * called instance's variables. */
- (NSDictionary *)wf_outputsFrom:(NSDictionary *)calledVariables local:(BOOL)local;
/* Whether an input passes the caller's business key. */
- (BOOL)wf_passesBusinessKey;
@end
