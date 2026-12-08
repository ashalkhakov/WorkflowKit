#import "WFDefinitionValidator.h"
#import "WFProcessDefinition.h"
#import "WFFlowElements.h"
#import "WFProcessDefinition+Structure.h"
#import "WFDuration.h"

@implementation WFDefinitionValidator
{
	NSDictionary<NSString *, WFFlowNode *> *_nodes;
	NSDictionary<NSString *, WFSequenceFlow *> *_flows;
	BOOL _adHoc;
	BOOL _eventSubProcess;
	NSSet<NSString *> *_unread;
	/* Where every problem goes when collecting; nil to stop at the first. */
	NSMutableArray<NSError *> *_problems;
}

- (instancetype)initWithNodes:(NSDictionary<NSString *, WFFlowNode *> *)nodes
                        flows:(NSDictionary<NSString *, WFSequenceFlow *> *)flows
                        adHoc:(BOOL)adHoc
              eventSubProcess:(BOOL)eventSubProcess
                       unread:(NSSet<NSString *> *)unread
                     problems:(NSMutableArray<NSError *> *)problems
{
	if ((self = [super init])) {
		_nodes = nodes;
		_flows = flows;
		_adHoc = adHoc;
		_eventSubProcess = eventSubProcess;
		_unread = unread;
		_problems = problems;
	}
	return self;
}

- (BOOL)fail:(NSError **)error message:(NSString *)message
{
	NSError *problem = [NSError errorWithDomain:WFErrorDomain
	                                       code:WFErrorInvalidDefinition
	                                   userInfo:@{ NSLocalizedDescriptionKey: message }];
	[_problems addObject:problem];
	if (error != NULL) {
		*error = problem;
	}
	return NO;
}

- (BOOL)validateCall:(WFCallActivity *)call error:(NSError **)error
{
	if ([call.calledElement length] == 0 && call.calledElementExpression == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a call activity needs the key of the %@ it calls", call.elementId,
			call.callsCase ? @"case" : @"process"]];
	}
	if (call.callsCase && call.binding == WFCalledElementBindingVersionTag) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a case has no version tag to bind to", call.elementId]];
	}
	if (call.callsCase && call.variableMapping != nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a call activity calling a case has no variable mapping delegate", call.elementId]];
	}
	if (call.binding == WFCalledElementBindingVersionTag && [call.calledElementVersionTag length] == 0) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: the versionTag binding needs a version tag", call.elementId]];
	}
	if (call.binding == WFCalledElementBindingVersion && call.calledElementVersion < 1) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: the version binding needs a version of 1 or more", call.elementId]];
	}
	NSArray *groups = @[ call.inputs, call.outputs ];
	for (NSUInteger i = 0; i < [groups count]; i++) {
		for (WFVariableMapping *mapping in [groups objectAtIndex:i]) {
			if (mapping.isBusinessKey && i == 1) {
				return [self fail:error message:[NSString stringWithFormat:
					@"%@: the business key can only be passed in", call.elementId]];
			}
			if (!mapping.isBusinessKey && !mapping.isAllVariables
			    && (([mapping.source length] == 0 && mapping.sourceExpression == nil)
			        || [mapping.target length] == 0)) {
				return [self fail:error message:[NSString stringWithFormat:
					@"%@: a variable mapping needs a source and a target", call.elementId]];
			}
		}
	}
	return YES;
}

/* An embedded subprocess starts from a none start event; an event
 * subprocess from a message, timer, signal or error start, and takes no
 * sequence flows. */
- (BOOL)validateSubProcess:(WFSubProcess *)node error:(NSError **)error
{
	WFEvent *start = [node.innerDefinition startEvent];
	BOOL cancels = NO;
	for (WFFlowNode *inner in [node.innerDefinition.nodes allValues]) {
		if ([inner isKindOfClass:[WFEvent class]] && [(WFEvent *)inner kind] == WFEventKindEnd
		    && [(WFEvent *)inner wf_part:WFEventTriggerCancel] != nil) {
			cancels = YES;
		}
	}
	if (cancels && !node.isTransaction) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a cancel end event can only be in a transaction", node.elementId]];
	}
	if (cancels && [[self cancelBoundariesOn:node.elementId] count] == 0) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a transaction with a cancel end event needs a cancel boundary event", node.elementId]];
	}
	if (!node.isAdHoc && [[node.innerDefinition startEvents] count] > 1) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a subprocess has one start event", node.elementId]];
	}
	if (!node.isTriggeredByEvent) {
		if (!node.isAdHoc && (start == nil || start.trigger != WFEventTriggerNone)) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: an embedded subprocess starts from a none start event", node.elementId]];
		}
		NSUInteger handlers = 0;
		for (WFFlowNode *inner in [node.innerDefinition.nodes allValues]) {
			if ([inner isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)inner isTriggeredByEvent]
			    && [[(WFSubProcess *)inner innerDefinition] startEvent].trigger == WFEventTriggerCompensation) {
				handlers += 1;
			}
		}
		if (handlers > 1) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a subprocess has at most one compensation event subprocess", node.elementId]];
		}
		if (handlers == 1) {
			for (WFFlowNode *other in [_nodes allValues]) {
				WFEvent *event = [other isKindOfClass:[WFEvent class]] ? (WFEvent *)other : nil;
				if (event.kind == WFEventKindBoundary && event.trigger == WFEventTriggerCompensation
				    && [event.attachedToId isEqualToString:node.elementId]) {
					return [self fail:error message:[NSString stringWithFormat:
						@"%@: a subprocess is compensated by its compensation event subprocess or by a compensation boundary event, not both",
						node.elementId]];
				}
			}
		}
		return YES;
	}
	/* Its compensation throws compensate this scope's activities, or its
	 * own. */
	for (WFFlowNode *inner in [node.innerDefinition.nodes allValues]) {
		NSString *target = [inner isKindOfClass:[WFEvent class]]
			? [[(WFEvent *)inner wf_part:WFEventTriggerCompensation] activityRef] : nil;
		if (target != nil && [node.innerDefinition nodeWithId:target] == nil && [_nodes objectForKey:target] == nil) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@ compensates %@, which is not in its scope", inner.elementId, target]];
		}
	}
	if ([node.incomingFlowIds count] > 0 || [node.outgoingFlowIds count] > 0) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: an event subprocess has no sequence flows in or out", node.elementId]];
	}
	if (node.multiInstance != nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: an event subprocess cannot be multi-instance", node.elementId]];
	}
	if (start.trigger != WFEventTriggerMessage && start.trigger != WFEventTriggerTimer
	    && start.trigger != WFEventTriggerSignal && start.trigger != WFEventTriggerError
	    && start.trigger != WFEventTriggerEscalation && start.trigger != WFEventTriggerConditional
	    && start.trigger != WFEventTriggerCompensation && start.trigger != WFEventTriggerMultiple) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: an event subprocess starts from a message, timer, signal, error, escalation, conditional, compensation or multiple start event",
			node.elementId]];
	}
	if (start.trigger == WFEventTriggerCompensation && !start.isInterrupting) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a compensation start event always interrupts", node.elementId]];
	}
	if (start.trigger == WFEventTriggerError && !start.isInterrupting) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: an error start event always interrupts", node.elementId]];
	}
	return YES;
}

- (NSArray<WFEvent *> *)cancelBoundariesOn:(NSString *)activityId
{
	NSMutableArray *found = [NSMutableArray array];
	for (WFFlowNode *node in [_nodes allValues]) {
		WFEvent *event = [node isKindOfClass:[WFEvent class]] ? (WFEvent *)node : nil;
		if (event.kind == WFEventKindBoundary && event.trigger == WFEventTriggerCancel
		    && [event.attachedToId isEqualToString:activityId]) {
			[found addObject:event];
		}
	}
	return found;
}

- (BOOL)validateMultiInstance:(WFFlowNode *)node error:(NSError **)error
{
	WFMultiInstance *loop = node.multiInstance;
	if (![node isKindOfClass:[WFTask class]] && ![node isKindOfClass:[WFSubProcess class]]
	    && ![node isKindOfClass:[WFCallActivity class]]) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: only tasks, subprocesses and call activities can be multi-instance",
			node.elementId]];
	}
	if ([loop isKindOfClass:[WFStandardLoop class]]) {
		WFStandardLoop *standard = (WFStandardLoop *)loop;
		if (standard.loopCondition == nil && standard.loopMaximum == nil) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a standard loop needs a loop condition or a loop maximum, or it never ends", node.elementId]];
		}
		if (standard.loopMaximum != nil && [standard.loopMaximum integerValue] < 0) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a loop maximum is a whole number of zero or more", node.elementId]];
		}
		return YES;
	}
	if ((loop.loopCardinality == nil) == (loop.collection == nil)) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a multi-instance activity needs a loop cardinality or a collection, not both",
			node.elementId]];
	}
	if (loop.elementVariable != nil && loop.collection == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: an element variable needs a collection", node.elementId]];
	}
	if ((loop.outputCollection == nil) != (loop.outputElement == nil)) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: an output collection and an output element go together", node.elementId]];
	}
	if (loop.behaviorEvent != nil && loop.behavior != WFMultiInstanceBehaviorNone
	    && loop.behavior != WFMultiInstanceBehaviorOne) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a behavior event is the none or one behavior's", node.elementId]];
	}
	if ([loop.complexBehaviors count] > 0 && loop.behavior != WFMultiInstanceBehaviorComplex) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: complex behavior definitions are the complex behavior's", node.elementId]];
	}
	NSMutableArray *events = [NSMutableArray arrayWithArray:[loop.complexBehaviors valueForKey:@"event"]];
	if (loop.behaviorEvent != nil) {
		[events addObject:loop.behaviorEvent];
	}
	for (WFEvent *event in events) {
		if (event.kind != WFEventKindIntermediateThrow
		    || (event.trigger != WFEventTriggerSignal && event.trigger != WFEventTriggerMessage
		        && event.trigger != WFEventTriggerEscalation)) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a multi-instance activity's behavior throws a signal, message or escalation", node.elementId]];
		}
	}
	return YES;
}

- (BOOL)validate:(NSError **)error
{
	NSUInteger starts = 0;
	NSUInteger instantiating = 0;
	NSMutableArray *noneStarts = [NSMutableArray array];
	NSUInteger ends = 0;
	NSMutableDictionary *messageStarts = [NSMutableDictionary dictionary];
	NSMutableDictionary *signalStarts = [NSMutableDictionary dictionary];
	NSString *twice = nil;

	for (WFFlowNode *node in [_nodes allValues]) {
		if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node isInstantiate]) {
			instantiating += 1;
		}
		if ([node isKindOfClass:[WFEvent class]]) {
			WFEvent *event = (WFEvent *)node;
			if (event.kind == WFEventKindStart) {
				starts += 1;
				if (event.trigger == WFEventTriggerNone) {
					[noneStarts addObject:event.elementId];
				}
				for (WFEvent *part in event.trigger == WFEventTriggerMultiple ? event.parts : @[ event ]) {
					BOOL message = part.trigger == WFEventTriggerMessage && part.messageName != nil;
					BOOL signal = part.trigger == WFEventTriggerSignal && part.signalName != nil;
					if (!message && !signal) {
						continue;
					}
					NSMutableDictionary *starts = message ? messageStarts : signalStarts;
					NSString *name = message ? part.messageName : part.signalName;
					NSString *other = [starts objectForKey:name];
					if (other != nil) {
						NSArray *two = [@[ other, event.elementId ] sortedArrayUsingSelector:@selector(compare:)];
						NSString *found = [NSString stringWithFormat:@"%@: waits for the %@ %@, as %@ does: two start "
							@"events of a process wait for the same %@", [two lastObject], message ? @"message" : @"signal",
							name, [two firstObject], message ? @"message" : @"signal"];
						if (twice == nil || [found compare:twice] == NSOrderedAscending) {
							twice = found;
						}
					} else {
						[starts setObject:event.elementId forKey:name];
					}
				}
			} else if (event.kind == WFEventKindEnd) {
				ends += 1;
			}
		}
	}
	BOOL valid = YES;
	NSUInteger handlers = 0;
	for (WFFlowNode *node in [_nodes allValues]) {
		if ([node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTriggeredByEvent]
		    && [[(WFSubProcess *)node innerDefinition] startEvent].trigger == WFEventTriggerCompensation) {
			handlers += 1;
		}
	}
	if (handlers > 1) {
		valid = [self fail:error message:@"a process or subprocess has at most one compensation event subprocess"];
	}
	BOOL activities = NO;
	for (WFFlowNode *node in [_nodes allValues]) {
		activities = activities || (![node isKindOfClass:[WFEvent class]] && ![node isKindOfClass:[WFGateway class]]);
	}
	if (_adHoc && (starts + instantiating > 0 || ends > 0)) {
		valid = [self fail:error message:@"an ad-hoc subprocess has no start or end events"];
	} else if (_adHoc && !activities && [_unread count] == 0) {
		valid = [self fail:error message:@"an ad-hoc subprocess has an activity at least"];
	} else if (_adHoc) {
		/* Its activities start when they are started. */
	} else if ([_unread count] == 0) {
		/* With elements unread, how many starts and ends there are is not known. */
		/* Several start events, as a process may have (BPMN 2.0.2 10.5.2):
		 * one none start at most, each message starting it at one. */
		if ((starts == 0 && instantiating != 1) || (starts > 0 && instantiating > 0)) {
			valid = [self fail:error message:
				@"definition needs a start event, or one receive task that instantiates it in its place"];
		} else if ([noneStarts count] > 1) {
			[noneStarts sortUsingSelector:@selector(compare:)];
			valid = [self fail:error message:[NSString stringWithFormat:@"%@: a none start event beside %@: a process "
				@"has one none start event at most", [noneStarts lastObject],
				[[noneStarts subarrayWithRange:NSMakeRange(0, [noneStarts count] - 1)] componentsJoinedByString:@", "]]];
		} else if (twice != nil) {
			valid = [self fail:error message:twice];
		}
		if (ends < 1) {
			valid = [self fail:error message:@"definition needs at least one end event"];
		}
	}
	if (!valid && _problems == nil) {
		return NO;
	}

	for (WFSequenceFlow *flow in [_flows allValues]) {
		if ([_unread containsObject:flow.sourceId] || [_unread containsObject:flow.targetId]) {
			continue;
		}
		if ([_nodes objectForKey:flow.sourceId] == nil) {
			valid = [self fail:error message:[NSString stringWithFormat:
				@"%@: its source %@ is missing", flow.elementId, flow.sourceId]];
		} else if ([_nodes objectForKey:flow.targetId] == nil) {
			valid = [self fail:error message:[NSString stringWithFormat:
				@"%@: its target %@ is missing", flow.elementId, flow.targetId]];
		}
		if (!valid && _problems == nil) {
			return NO;
		}
	}

	/* Link catch events by name: each throw needs one. */
	NSMutableDictionary *linkCatches = [NSMutableDictionary dictionary];
	for (WFFlowNode *node in [_nodes allValues]) {
		WFEvent *event = [node isKindOfClass:[WFEvent class]] ? (WFEvent *)node : nil;
		if (event.trigger == WFEventTriggerLink && event.kind == WFEventKindIntermediateCatch) {
			if ([event.linkName length] == 0 || [linkCatches objectForKey:event.linkName] != nil) {
				valid = [self fail:error message:[NSString stringWithFormat:
					@"%@: a link catch event needs a name no other one in its scope has", node.elementId]];
				if (_problems == nil) {
					return NO;
				}
				continue;
			}
			[linkCatches setObject:event forKey:event.linkName];
		}
	}

	/* Each node's first problem, and on to the next when collecting. */
	for (WFFlowNode *node in [_nodes allValues]) {
		if ([_unread containsObject:node.elementId]) {
			continue;
		}
		if (![self validateNode:node linkCatches:linkCatches error:error]) {
			valid = NO;
			if (_problems == nil) {
				return NO;
			}
		}
	}
	return valid;
}

/* A multiple event. Catching or starting: of message, signal, timer and
 * conditional parts -- one conditional at most, and none in a parallel
 * multiple start of a process -- parallel ones on a start, an
 * intermediate catch or an interrupting boundary. Throwing: of message and
 * signal parts, with at most one part that decides how the path goes on --
 * an escalation or compensation, and on an end event an error, terminate
 * or cancel. */
- (BOOL)validateMultiple:(WFEvent *)event error:(NSError **)error
{
	BOOL catching = event.kind == WFEventKindIntermediateCatch || event.kind == WFEventKindBoundary
		|| event.kind == WFEventKindStart;
	BOOL ending = event.kind == WFEventKindEnd;
	if ([event.parts count] < 2) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a multiple event has two event definitions or more", event.elementId]];
	}
	if (event.isParallelMultiple && (!catching || (event.kind == WFEventKindBoundary && !event.isInterrupting))) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: parallel multiple is for a catch event or an interrupting boundary event", event.elementId]];
	}
	NSUInteger conditions = 0, consequences = 0;
	for (WFEvent *part in event.parts) {
		WFEventTrigger trigger = part.trigger;
		BOOL instant = trigger == WFEventTriggerMessage || trigger == WFEventTriggerSignal;
		BOOL consequence = trigger == WFEventTriggerEscalation || trigger == WFEventTriggerCompensation
			|| (ending && (trigger == WFEventTriggerError || trigger == WFEventTriggerTerminate
			               || trigger == WFEventTriggerCancel));
		BOOL allowed = catching
			? instant || trigger == WFEventTriggerTimer || trigger == WFEventTriggerConditional
			: instant || consequence;
		conditions += trigger == WFEventTriggerConditional;
		consequences += !catching && consequence;
		if (!allowed || part.kind != event.kind
		    || (event.kind == WFEventKindBoundary && (![part.attachedToId isEqualToString:event.attachedToId]
		                                              || part.isInterrupting != event.isInterrupting))) {
			return [self fail:error message:[NSString stringWithFormat:@"%@: a multiple %@ event %@",
				event.elementId, catching ? @"catching" : ending ? @"end" : @"throw",
				catching ? @"catches messages, signals, timers and conditions"
				: ending ? @"throws messages, signals, an escalation or compensation, or an error, terminate or cancel"
				: @"throws messages, signals, an escalation or compensation"]];
		}
	}
	if (conditions > 1) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a multiple event has one condition at most", event.elementId]];
	}
	if (consequences > 1) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a multiple event throws one escalation, compensation, error, terminate or cancel at most",
			event.elementId]];
	}
	if (conditions > 0 && event.kind == WFEventKindStart && event.isParallelMultiple && !_eventSubProcess) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a parallel multiple start event of a process has no condition", event.elementId]];
	}
	if (event.kind == WFEventKindStart && event.isParallelMultiple) {
		/* Which part has come is told by its name: one timer, and no
		 * message or signal twice. */
		NSMutableSet *seen = [NSMutableSet set];
		for (WFEvent *part in event.parts) {
			NSString *what = part.trigger == WFEventTriggerTimer ? @"timer"
				: [NSString stringWithFormat:@"%@ %@", part.trigger == WFEventTriggerMessage ? @"message" : @"signal",
					part.trigger == WFEventTriggerMessage ? part.messageName : part.signalName];
			if ([seen containsObject:what]) {
				return [self fail:error message:[NSString stringWithFormat:
					@"%@: a parallel multiple start event has one timer at most, and each message and signal once",
					event.elementId]];
			}
			[seen addObject:what];
		}
	}
	return YES;
}

- (BOOL)validateNode:(WFFlowNode *)node linkCatches:(NSDictionary *)linkCatches error:(NSError **)error
{
	WFEvent *event = [node isKindOfClass:[WFEvent class]] ? (WFEvent *)node : nil;
	BOOL isLinkCatch = event.trigger == WFEventTriggerLink && event.kind == WFEventKindIntermediateCatch;
	BOOL isLinkThrow = event.trigger == WFEventTriggerLink && event.kind == WFEventKindIntermediateThrow;
	if (isLinkThrow && [linkCatches objectForKey:event.linkName ?: @""] == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: no link catch event in its scope is named \"%@\"", node.elementId, event.linkName]];
	}
	if ((isLinkThrow && [node.outgoingFlowIds count] > 0) || (isLinkCatch && [node.incomingFlowIds count] > 0)) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a link throw event has no outgoing flow, and a link catch event no incoming one",
			node.elementId]];
	}
	if ([event wf_part:WFEventTriggerConditional] != nil && [event wf_part:WFEventTriggerConditional].condition == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a conditional event needs its condition", node.elementId]];
	}
	if (event.trigger == WFEventTriggerMultiple && ![self validateMultiple:event error:error]) {
		return NO;
	}
	if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node delegate] != nil
	    && [(WFTask *)node kind] != WFTaskKindService && [(WFTask *)node kind] != WFTaskKindSend
	    && [(WFTask *)node kind] != WFTaskKindBusinessRule) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: only service, send and business rule tasks run a delegate", node.elementId]];
	}
	if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node kind] == WFTaskKindSend
	    && [[(WFTask *)node actionKey] length] == 0 && [(WFTask *)node delegate] == nil
	    && [(WFTask *)node messageName] == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a send task needs a message, an external task's topic or a delegate", node.elementId]];
	}
	if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node kind] == WFTaskKindBusinessRule
	    && [[(WFTask *)node decisionRef] length] == 0 && [(WFTask *)node decisionRefExpression] == nil
	    && [[(WFTask *)node actionKey] length] == 0
	    && [(WFTask *)node delegate] == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a business rule task needs a decision or an external task's topic", node.elementId]];
	}
	if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node decisionBinding] == WFCalledElementBindingVersion
	    && [(WFTask *)node decisionVersion] < 1) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a decision bound by version needs the version", node.elementId]];
	}
	if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node decisionBinding] == WFCalledElementBindingVersionTag
	    && [[(WFTask *)node decisionVersionTag] length] == 0) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a decision bound by versionTag needs the version tag", node.elementId]];
	}
	if ([node isKindOfClass:[WFTask class]]
	    && ([(WFTask *)node decisionRefTenantId] != nil || [(WFTask *)node decisionRefTenantIdExpression] != nil)
	    && [[(WFTask *)node decisionRef] length] == 0 && [(WFTask *)node decisionRefExpression] == nil) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a decision's tenant needs a decision", node.elementId]];
	}
	if ([node isKindOfClass:[WFTask class]] && [(WFTask *)node kind] == WFTaskKindReceive
	    && [[(WFTask *)node messageName] length] == 0) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a receive task needs its message", node.elementId]];
	}
	BOOL instantiates = [node isKindOfClass:[WFTask class]] && [(WFTask *)node isInstantiate];
	if (instantiates && ([(WFTask *)node kind] != WFTaskKindReceive || [node.incomingFlowIds count] > 0
	                     || node.multiInstance != nil || node.isForCompensation || node.isAsyncBefore)) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a receive task that instantiates its process has no incoming flow, loop, asyncBefore or compensation",
			node.elementId]];
	}
	BOOL isStart = ([node isKindOfClass:[WFEvent class]]
		&& [(WFEvent *)node kind] == WFEventKindStart) || instantiates;
	BOOL isEnd = [node isKindOfClass:[WFEvent class]]
		&& [(WFEvent *)node kind] == WFEventKindEnd;
	BOOL isBoundary = [node isKindOfClass:[WFEvent class]]
		&& [(WFEvent *)node kind] == WFEventKindBoundary;

	if ([node isKindOfClass:[WFGateway class]] && [(WFGateway *)node kind] == WFGatewayKindComplex) {
		if (node.isAsyncAfter) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a complex gateway chooses its flows as it activates or resets; asyncAfter cannot defer that",
				node.elementId]];
		}
		if ([node.incomingFlowIds count] > 1 && [(WFGateway *)node activationCondition] == nil) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a complex gateway joining flows needs its activation condition", node.elementId]];
		}
	}
	if ([node isKindOfClass:[WFGateway class]] && node.isAsyncAfter
	    && [(WFGateway *)node kind] == WFGatewayKindEventBased) {
		return [self fail:error
		          message:[NSString stringWithFormat:
				@"%@: an event-based gateway waits for its events; asyncAfter has nothing to defer",
				node.elementId]];
	}

	if ([node isKindOfClass:[WFCallActivity class]]
	    && ![self validateCall:(WFCallActivity *)node error:error]) {
		return NO;
	}
	if (node.multiInstance != nil && ![self validateMultiInstance:node error:error]) {
		return NO;
	}
	if (([node.inputParameters count] > 0 || [node.outputParameters count] > 0)
	    && ![node isKindOfClass:[WFTask class]] && ![node isKindOfClass:[WFSubProcess class]]
	    && ![node isKindOfClass:[WFCallActivity class]]) {
		/* An event's data: a message, signal, timer or conditional catch
		 * event's outputs, from what fired it; a message or signal throw
		 * event's inputs, what it carries. */
		WFEvent *event = [node isKindOfClass:[WFEvent class]] ? (WFEvent *)node : nil;
		BOOL fired = event.trigger == WFEventTriggerMessage || event.trigger == WFEventTriggerSignal
			|| event.trigger == WFEventTriggerMultiple;
		BOOL catching = (event.kind == WFEventKindStart || event.kind == WFEventKindIntermediateCatch
		                 || event.kind == WFEventKindBoundary)
			&& (fired || event.trigger == WFEventTriggerTimer || event.trigger == WFEventTriggerConditional);
		BOOL carrying = (event.kind == WFEventKindIntermediateThrow || event.kind == WFEventKindEnd) && fired;
		if (!(catching && [node.inputParameters count] == 0) && !(carrying && [node.outputParameters count] == 0)) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: only tasks, subprocesses and call activities map inputs and outputs; of events, a message, signal, timer or conditional catch event its outputs, and a message or signal throw event its inputs",
				node.elementId]];
		}
	}
	if ([node isKindOfClass:[WFSubProcess class]] && ![self validateSubProcess:(WFSubProcess *)node error:error]) {
		return NO;
	}
	if ([node isKindOfClass:[WFSubProcess class]] && [(WFSubProcess *)node isTriggeredByEvent]) {
		/* Checked above; it has no flows to check. */
		return YES;
	}

	if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node trigger] == WFEventTriggerTimer
	    && [(WFEvent *)node timer] == nil) {
		return [self fail:error message:[NSString stringWithFormat:@"%@: a timer event needs its timer",
			node.elementId]];
	}

	if (node.retryTimeCycle != nil) {
		NSInteger attempts = 0;
		NSArray *delays = nil;
		if (!WFParseRetryCycle(node.retryTimeCycle, &attempts, &delays)) {
			return [self fail:error
			          message:[NSString stringWithFormat:
					@"%@: retry time cycle \"%@\" is neither R<n>/<duration> nor a list of durations",
					node.elementId, node.retryTimeCycle]];
		}
	}

	if (isBoundary) {
		WFEvent *boundary = (WFEvent *)node;
		WFFlowNode *host = [_nodes objectForKey:boundary.attachedToId];
		if (![host isKindOfClass:[WFTask class]] && ![host isKindOfClass:[WFSubProcess class]]
		    && ![host isKindOfClass:[WFCallActivity class]]) {
			return [self fail:error
			          message:[NSString stringWithFormat:
					@"%@: a boundary event needs a task, subprocess or call activity host",
					node.elementId]];
		}
		if (boundary.trigger == WFEventTriggerCancel
		    && (![host isKindOfClass:[WFSubProcess class]] || ![(WFSubProcess *)host isTransaction])) {
			return [self fail:error message:[NSString stringWithFormat:
				@"cancel boundary %@ can only be on a transaction", node.elementId]];
		}
		if (boundary.trigger == WFEventTriggerCancel
		    && (!boundary.isInterrupting || [[self cancelBoundariesOn:host.elementId] count] > 1)) {
			return [self fail:error message:[NSString stringWithFormat:
				@"cancel boundary %@ always interrupts, and is the only one on %@", node.elementId,
				host.elementId]];
		}
		if (boundary.trigger == WFEventTriggerCompensation) {
			/* Its handler hangs off an association, not a flow. */
			WFFlowNode *handler = [_nodes objectForKey:boundary.compensationHandlerId];
			if (handler == nil || [node.outgoingFlowIds count] > 0) {
				return [self fail:error message:[NSString stringWithFormat:
					@"%@: a compensation boundary event needs a handler in its scope, and no outgoing flow",
					node.elementId]];
			}
			return YES;
		}
		if ([node.outgoingFlowIds count] == 0) {
			return [self fail:error
			          message:[NSString stringWithFormat:
					@"%@: a boundary event needs an outgoing flow", node.elementId]];
		}
		return YES;
	}

	if (node.isForCompensation) {
		if ([node.incomingFlowIds count] > 0 || [node.outgoingFlowIds count] > 0) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: a compensation handler has no sequence flows", node.elementId]];
		}
		return YES;
	}

	if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node wf_part:WFEventTriggerCompensation] != nil
	    && [(WFEvent *)node kind] != WFEventKindBoundary) {
		NSString *target = [[(WFEvent *)node wf_part:WFEventTriggerCompensation] activityRef];
		if (target != nil && [_nodes objectForKey:target] == nil
		    /* an event subprocess's may name its parent's: validateSubProcess: */
		    && !_eventSubProcess) {
			return [self fail:error message:[NSString stringWithFormat:
				@"%@: it compensates %@, which is not in its scope", node.elementId, target]];
		}
	}

	/* In an ad-hoc subprocess, an activity starts when it is started, and
	 * a catch event fires while the subprocess is active; a path ends
	 * after an activity or throw event with nowhere to go. */
	BOOL activity = ![node isKindOfClass:[WFEvent class]] && ![node isKindOfClass:[WFGateway class]];
	BOOL catching = event.kind == WFEventKindIntermediateCatch;
	if (_adHoc && catching && [node.incomingFlowIds count] == 0 && event.isParallelMultiple) {
		return [self fail:error message:[NSString stringWithFormat:
			@"%@: a parallel multiple catch event in an ad-hoc subprocess has an incoming flow", node.elementId]];
	}
	if (!isStart && !isLinkCatch && [node.incomingFlowIds count] == 0 && !(_adHoc && (activity || catching))) {
		return [self fail:error
		          message:[NSString stringWithFormat:
				@"%@: no incoming flow", node.elementId]];
	}
	if (_adHoc && (activity || event.kind == WFEventKindIntermediateThrow)) {
		return YES;
	}
	if (!isEnd && !isLinkThrow && [node.outgoingFlowIds count] == 0) {
		return [self fail:error
		          message:[NSString stringWithFormat:
				@"%@: no outgoing flow", node.elementId]];
	}
	return YES;
}

@end
