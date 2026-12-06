#import "WFProcessDefinition.h"
#import "WFFlowElements.h"

/* What a definition knows of its own shape, which the runtime asks: the
 * scopes its activities make, the subprocesses around them. */
@interface WFProcessDefinition (WFStructure)
/* Whether the node, one of this scope's, runs in a scope execution of its
 * own: a subprocess, or a task or call activity with boundary events or
 * input and output parameters. */
- (BOOL)wf_isScopeActivity:(WFFlowNode *)node;
/* The subprocess, at any depth in this definition, whose inside the scope
 * is; nil for the definition itself. */
- (WFSubProcess *)wf_containerOf:(WFProcessDefinition *)scope;
/* The id of the subprocess the node is in; nil at the process's level. */
- (NSString *)wf_containerIdOf:(NSString *)nodeId;
/* This scope's event subprocesses, by id. */
- (NSArray<WFSubProcess *> *)wf_eventSubProcesses;
/* The sequence flow, in this definition or a subprocess at any depth. */
- (WFSequenceFlow *)wf_flowWithId:(NSString *)flowId;
/* Outgoing flows in document order, so the first matching condition of an
 * exclusive gateway is well defined. */
- (NSArray<WFSequenceFlow *> *)wf_ordered:(NSArray<WFSequenceFlow *> *)flows;
/* Whether a path at from can still arrive at the target, following
 * sequence flows and the flows of boundary events on the way. */
- (BOOL)wf_canReach:(NSString *)target from:(NSString *)from;
/* The target's incoming flows a path at from could still take without
 * passing the target. */
- (NSSet<NSString *> *)wf_flowsInto:(NSString *)target from:(NSString *)from;
/* Whether a join anywhere in it waits for what can still reach it: an
 * inclusive gateway joining paths, or a complex gateway. */
- (BOOL)wf_hasReachingJoin;
/* A receive task an event-based gateway can wait for: not a scope of its
 * own, since the gateway's path passes it without entering. */
- (BOOL)wf_isPlainReceiveTask:(WFFlowNode *)node;
/* Every node, inside subprocesses too. */
- (NSArray<WFFlowNode *> *)wf_allFlowNodes;
@end

@interface WFFlowNode (WFStructure)
/* Of the same kind, as migration needs a source and a target activity to
 * be: one class, element type and trigger, multi-instance or not. */
- (BOOL)wf_isSameKindAs:(WFFlowNode *)other;
@end
