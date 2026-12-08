#import "WFRuntimeService.h"

@class WFCommandContext;
@class WFExecutionEntity;

/* What a modification asks of the command and the runtime service. */
@interface WFProcessInstanceModification (WFInternal)
/* NO, with the error, when an instruction carries variables the engine
 * cannot store. */
- (BOOL)wf_checkVariables:(NSError **)error;
/* Its instructions, in order, each one's work done before the next
 * looks; an instance left with nothing is deleted. */
- (void)wf_applyTo:(WFExecutionEntity *)root in:(WFCommandContext *)command;
@end
