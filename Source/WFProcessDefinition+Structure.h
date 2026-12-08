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
/* Whether any event in it, or in its subprocesses, waits for a condition. */
- (BOOL)wf_hasConditionalEvents;
/* The link catch event of that name in this scope. */
- (WFEvent *)wf_linkCatchNamed:(NSString *)linkName;
/* Its intermediate catch events with no incoming flow, which in an ad-hoc
 * subprocess wait on its scope execution while it is active. */
- (NSArray<WFEvent *> *)wf_freeCatches;
/* The boundary event on the node, one of this scope's, that catches an
 * error or escalation with the code: one for that code, else a
 * catch-all. */
- (WFEvent *)wf_boundaryOn:(WFFlowNode *)node catching:(WFEventTrigger)trigger code:(NSString *)code;
/* This scope's event subprocess whose error or escalation start catches
 * the code: one for that code, else a catch-all. */
- (WFSubProcess *)wf_eventSubProcessCatching:(WFEventTrigger)trigger code:(NSString *)code;
/* This scope's event subprocess whose start event that is. */
- (WFSubProcess *)wf_eventSubProcessStartedBy:(NSString *)startId;
/* Its compensation event subprocess; nil when it has none. */
- (WFSubProcess *)wf_compensationEventSubProcess;
/* Whether the activity is one of this scope's event subprocesses. */
- (BOOL)wf_isEventSubProcess:(NSString *)activityId;
/* Every node, inside subprocesses too. */
- (NSArray<WFFlowNode *> *)wf_allFlowNodes;
@end

@interface WFFlowNode (WFStructure)
/* Of the same kind, as migration needs a source and a target activity to
 * be: one class, element type and trigger, multi-instance or not. */
- (BOOL)wf_isSameKindAs:(WFFlowNode *)other;
/* Whether a firing timer's cycle goes on: on a free catch event, a
 * non-interrupting boundary event, or a non-interrupting event
 * subprocess's start -- not a parallel multiple one, which waits for each
 * part anew. */
- (BOOL)wf_timerRepeats;
/* An intermediate catch event, not a link's, with no incoming flow. */
- (BOOL)wf_isFreeCatch;
/* An embedded subprocess's compensation event subprocess; nil for any
 * other node, or one without. */
- (WFSubProcess *)wf_compensationEventSubProcess;
/* The messages it sends: a message throw or end event's (each message
 * part's, for a multiple one), a send task's. */
- (NSArray<NSString *> *)wf_messagesSent;
/* The messages it waits for: a message start, catch or boundary event's
 * (each message part's), a receive task's. */
- (NSArray<NSString *> *)wf_messagesReceived;
@end

@interface WFEvent (WFStructure)
/* The event itself when it has the trigger; for a multiple event, its part
 * that has it; else nil. */
- (WFEvent *)wf_part:(WFEventTrigger)trigger;
/* What decides how the path goes on at a throw or end event: its trigger;
 * for a multiple one, the trigger of its escalation, compensation, error,
 * terminate or cancel part, or WFEventTriggerMultiple when it has none
 * (its message and signal parts are thrown first). */
- (WFEventTrigger)wf_actingTrigger;
@end
