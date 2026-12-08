#import "WFCaseRuntime.h"
#import "WFCommandContext.h"
#import "WFProcessEngine+Internal.h"
#import "WFCase+Repository.h"
#import "WFEntities.h"
#import "WFFeel.h"
#import "WFFeelInternal.h"
#import "WFFlowElements.h"
#import "WFDecision.h"
#import "WFDecisionResult+Mapping.h"
#import "WFCallActivity+Mapping.h"
#import "WFCallActivityBehaviour.h"
#import "WFJobScheduler.h"
#import "WFIdentity.h"
#import "WFDelegation.h"
#import "WFCommandContext+Runtime.h"

static NSString * const WFCaseExecutionName = @"WFCaseExecution";

/* Repeating more often than this in one command is a case that never
 * stops: a repetition rule that always holds on a task that is done at
 * once. */
static const NSUInteger WFMaximumRepetitions = 100;

static NSError *
WFCaseError(WFErrorCode code, NSString *format, ...)
{
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	return [NSError errorWithDomain:WFErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

static BOOL
WFIsTerminal(NSString *state)
{
	return [state isEqualToString:WFCaseStateCompleted] || [state isEqualToString:WFCaseStateTerminated]
		|| [state isEqualToString:WFCaseStateClosed];
}

static BOOL
WFLive(WFCaseExecutionEntity *execution)
{
	return execution != nil && ![execution isDeleted] && [execution managedObjectContext] != nil
		&& !WFIsTerminal(execution.state);
}

/* A plan item that occurs rather than runs -- a milestone, an event
 * listener -- and so ends, with its stage, by parentTerminate. */
static NSString *
WFExitEvent(WFCaseExecutionEntity *execution)
{
	NSString *type = execution.activityType;
	return [type isEqualToString:@"milestone"] || [type hasSuffix:@"ventListener"] ? @"parentTerminate" : @"exit";
}

static BOOL
WFIsListener(WFCaseExecutionEntity *execution)
{
	return [execution.activityType hasSuffix:@"ventListener"];
}

/* The key a sentry's part is remembered under once it has happened. */
static NSString *
WFPartKey(WFCaseSentry *sentry, NSUInteger index)
{
	return [NSString stringWithFormat:@"%@#%lu", sentry.sentryId, (unsigned long)index];
}

@implementation WFCaseRuntime
{
	__unsafe_unretained WFCommandContext *_command;
	/* How often each plan item has repeated in this command. */
	NSMutableDictionary<NSString *, NSNumber *> *_repetitions;
}

- (instancetype)initWithCommand:(WFCommandContext *)command
{
	if ((self = [super init])) {
		_command = command;
	}
	return self;
}

#pragma mark - Rows

- (WFCaseExecutionEntity *)caseExecutionWithId:(NSString *)caseExecutionId
{
	WFCaseExecutionEntity *execution = caseExecutionId == nil ? nil
		: [[_command fetch:WFCaseExecutionName
		     predicate:[NSPredicate predicateWithFormat:@"caseExecutionId == %@", caseExecutionId]
		          sort:nil
		         limit:1] lastObject];
	if (execution == nil || [execution isDeleted]) {
		[_command fail:WFCaseError(WFErrorUnknownElement, @"no case execution %@", caseExecutionId)];
		return nil;
	}
	return execution;
}

- (WFCaseDefinition *)caseDefinitionOf:(WFCaseExecutionEntity *)execution
{
	NSError *error = nil;
	WFCaseDefinition *definition = [_command.engine.repositoryService caseDefinitionWithId:execution.definitionId
	                                                                              error:&error];
	if (definition == nil) {
		[_command fail:error];
	}
	return definition;
}

- (WFCasePlanItem *)planItemOf:(WFCaseExecutionEntity *)execution
{
	WFCasePlanItem *item = [[self caseDefinitionOf:execution] planItemWithId:execution.activityId];
	if (item == nil && ![_command failed]) {
		[_command fail:WFCaseError(WFErrorInvalidState, @"case %@ has no plan item %@", execution.definitionId,
			execution.activityId)];
	}
	return item;
}

- (WFCaseExecutionEntity *)caseInstanceOf:(WFCaseExecutionEntity *)execution
{
	WFCaseExecutionEntity *root = execution;
	while (root.parent != nil) {
		root = root.parent;
	}
	return root;
}

- (WFCaseExecutionEntity *)caseInstanceWithId:(NSString *)caseInstanceId
{
	WFCaseExecutionEntity *root = caseInstanceId == nil ? nil
		: [[_command fetch:WFCaseExecutionName
		     predicate:[NSPredicate predicateWithFormat:@"caseExecutionId == %@", caseInstanceId]
		          sort:nil
		         limit:1] lastObject];
	return root != nil && ![root isDeleted] ? root : nil;
}

/* The executions of the case instance not yet completed or terminated,
 * oldest first. */
- (NSArray<WFCaseExecutionEntity *> *)liveExecutionsOf:(NSString *)caseInstanceId
{
	NSMutableArray *live = [NSMutableArray array];
	for (WFCaseExecutionEntity *execution in [_command fetch:WFCaseExecutionName
	                                           predicate:[NSPredicate predicateWithFormat:@"caseInstanceId == %@",
	                                               caseInstanceId]
	                                                sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"createdAt"
	                                                                                      ascending:YES] ]
	                                               limit:0]) {
		if (WFLive(execution)) {
			[live addObject:execution];
		}
	}
	return live;
}

- (NSArray<WFCaseExecutionEntity *> *)liveChildrenOf:(WFCaseExecutionEntity *)stage
{
	NSMutableArray *live = [NSMutableArray array];
	for (WFCaseExecutionEntity *child in stage.children) {
		if (WFLive(child)) {
			[live addObject:child];
		}
	}
	[live sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"createdAt" ascending:YES] ]];
	return live;
}

#pragma mark - Variables

- (NSDictionary *)caseVariablesOfInstance:(NSString *)caseInstanceId
{
	NSMutableDictionary *variables = [NSMutableDictionary dictionary];
	for (WFVariableEntity *variable in [self caseInstanceWithId:caseInstanceId].variables) {
		if (![variable isDeleted]) {
			[variables setObject:[variable wf_value] ?: [NSNull null] forKey:variable.name];
		}
	}
	return variables;
}

- (NSDictionary *)caseVariablesOf:(WFCaseExecutionEntity *)execution
{
	return [self caseVariablesOfInstance:execution.caseInstanceId];
}

- (WFVariableEntity *)caseVariable:(NSString *)name of:(WFCaseExecutionEntity *)root
{
	for (WFVariableEntity *variable in root.variables) {
		if (![variable isDeleted] && [variable.name isEqualToString:name]) {
			return variable;
		}
	}
	return nil;
}

- (BOOL)setCaseVariables:(NSDictionary *)variables on:(WFCaseExecutionEntity *)execution
{
	WFCaseExecutionEntity *root = [self caseInstanceOf:execution];
	NSMutableArray *changes = [NSMutableArray array];
	for (NSString *name in [[variables allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		WFVariableEntity *variable = [self caseVariable:name of:root];
		NSString *change = variable == nil ? @"create" : @"update";
		if (variable == nil) {
			variable = [_command insert:@"WFVariable"];
			variable.variableId = [WFCommandContext newId];
			variable.name = name;
			variable.caseInstanceId = root.caseInstanceId;
			variable.caseExecution = root;
		}
		if (![variable wf_setValue:[variables objectForKey:name]]) {
			[_command fail:WFCaseError(WFErrorInvalidState, @"variable %@ is not a value the engine stores", name)];
			return NO;
		}
		[_command.history variableChanged:variable];
		[changes addObject:@[ name, change ]];
	}
	[self caseVariables:changes changedIn:root];
	return ![_command failed];
}

- (void)removeCaseVariables:(NSArray<NSString *> *)names from:(WFCaseExecutionEntity *)execution
{
	WFCaseExecutionEntity *root = [self caseInstanceOf:execution];
	NSMutableArray *changes = [NSMutableArray array];
	for (NSString *name in names) {
		WFVariableEntity *variable = [self caseVariable:name of:root];
		if (variable != nil) {
			[_command remove:variable];
			[changes addObject:@[ name, @"delete" ]];
		}
	}
	[self caseVariables:changes changedIn:root];
}

#pragma mark - Rules and sentries

/* A rule over the case's variables: absent, NO; without a condition,
 * YES. NO, with the command failed, for a condition that is neither true
 * nor false. */
- (BOOL)holds:(WFCaseRule *)rule named:(NSString *)name of:(WFCasePlanItem *)item in:(NSString *)caseInstanceId
{
	if (rule == nil) {
		return NO;
	}
	return rule.condition == nil
		|| [self condition:rule.condition named:name of:item.planItemId in:caseInstanceId];
}

- (BOOL)condition:(WFFeelExpression *)condition
            named:(NSString *)name
               of:(NSString *)elementId
               in:(NSString *)caseInstanceId
{
	id value = [condition valueWithVariables:[self caseVariablesOfInstance:caseInstanceId]];
	if (!WFFeelIsBoolean(value)) {
		[_command fail:WFCaseError(WFErrorCondition, @"%@: its %@ %@ is %@, not true or false", elementId, name,
			[condition expressionString], value == [NSNull null] ? @"null" : value)];
		return NO;
	}
	return [value boolValue];
}

- (NSMutableSet *)partsOf:(WFCaseExecutionEntity *)execution
{
	NSMutableSet *parts = [NSMutableSet set];
	for (NSString *part in [execution.satisfiedParts componentsSeparatedByString:@" "]) {
		if ([part length] > 0) {
			[parts addObject:part];
		}
	}
	return parts;
}

- (BOOL)isSatisfied:(WFCaseSentry *)sentry
                 on:(WFCaseExecutionEntity *)execution
              parts:(NSSet *)parts
{
	for (NSUInteger i = 0; i < [sentry.onParts count]; i++) {
		if (![parts containsObject:WFPartKey(sentry, i)]) {
			return NO;
		}
	}
	return sentry.ifPart == nil
		|| [self condition:sentry.ifPart named:@"ifPart" of:sentry.sentryId in:execution.caseInstanceId];
}

/* Whether the execution's state lets its entry, or its exit, criteria
 * fire: entry while it is available, exit while it is not yet done. */
- (BOOL)watches:(WFCaseExecutionEntity *)execution entry:(BOOL)entry
{
	return entry ? [execution.state isEqualToString:WFCaseStateAvailable] : WFLive(execution);
}

/* Something happened in the case instance -- a plan item's transition, or
 * variables' changes, each matched by its parts -- and each sentry it
 * satisfies fires. */
- (void)caseInstance:(NSString *)caseInstanceId
       sawPartsWhere:(BOOL (^)(WFCaseOnPart *part))matches
{
	NSMutableArray *fired = [NSMutableArray array];
	for (WFCaseExecutionEntity *target in [self liveExecutionsOf:caseInstanceId]) {
		WFCasePlanItem *item = [self planItemOf:target];
		if (item == nil) {
			return;
		}
		if (item.timerStart != nil && matches(item.timerStart)
		    && [target.state isEqualToString:WFCaseStateAvailable] && ![self hasTimer:target]) {
			[self armTimerOf:target item:item];
		}
		NSMutableSet *parts = [self partsOf:target];
		NSUInteger before = [parts count];
		for (NSNumber *entry in @[ @YES, @NO ]) {
			if (![self watches:target entry:[entry boolValue]]) {
				continue;
			}
			for (WFCaseSentry *sentry in [entry boolValue] ? item.entryCriteria : item.exitCriteria) {
				BOOL concerned = NO;
				for (NSUInteger i = 0; i < [sentry.onParts count]; i++) {
					if (matches([sentry.onParts objectAtIndex:i])) {
						[parts addObject:WFPartKey(sentry, i)];
						concerned = YES;
					}
				}
				/* A variable's change has an if part look again, and a part that
				 * has just happened its sentry. */
				if (concerned || (matches(nil) && sentry.ifPart != nil)) {
					[fired addObject:@[ target, sentry, entry ]];
				}
			}
		}
		if ([parts count] != before) {
			target.satisfiedParts = [[[parts allObjects] sortedArrayUsingSelector:@selector(compare:)]
				componentsJoinedByString:@" "];
		}
	}
	for (NSArray *candidate in fired) {
		WFCaseExecutionEntity *target = [candidate objectAtIndex:0];
		WFCaseSentry *sentry = [candidate objectAtIndex:1];
		BOOL entry = [[candidate objectAtIndex:2] boolValue];
		if ([_command failed] || ![self watches:target entry:entry]
		    || ![self isSatisfied:sentry on:target parts:[self partsOf:target]]) {
			continue;
		}
		if (entry) {
			[self enterCaseExecution:target firedBy:sentry];
		} else {
			[self exitCaseExecution:target event:@"exit"];
		}
	}
}

- (void)planItem:(NSString *)planItemId did:(NSString *)event in:(NSString *)caseInstanceId
{
	[self caseInstance:caseInstanceId sawPartsWhere:^BOOL(WFCaseOnPart *part) {
		return part != nil && [part.sourceRef isEqualToString:planItemId] && [part.standardEvent isEqualToString:event];
	}];
}

/* Changes, each @[name, create, update or delete]; a case file item's
 * variable created or deleted also its parent's addChild or removeChild,
 * and the addReference or removeReference of those that reference it,
 * while they are there. */
- (void)caseVariables:(NSArray *)changes changedIn:(WFCaseExecutionEntity *)root
{
	if ([changes count] == 0 || !WFLive(root)) {
		return;
	}
	WFCaseDefinition *definition = [self caseDefinitionOf:root];
	NSMutableArray *all = [NSMutableArray arrayWithArray:changes];
	for (NSArray *change in changes) {
		NSString *event = [change objectAtIndex:1];
		if ([event isEqualToString:@"update"]) {
			continue;
		}
		for (NSArray *fileEvent in [definition caseFileEventsOfVariable:[change objectAtIndex:0]
		                                                        created:[event isEqualToString:@"create"]]) {
			if ([self caseVariable:[fileEvent objectAtIndex:0] of:root] != nil) {
				[all addObject:fileEvent];
			}
		}
	}
	for (NSArray *change in changes) {
		for (WFCaseExecutionEntity *execution in [self liveExecutionsOf:root.caseInstanceId]) {
			if (![self notify:[change objectAtIndex:1] of:execution variable:[change objectAtIndex:0]]) {
				return;
			}
		}
	}
	changes = all;
	[self caseInstance:root.caseInstanceId sawPartsWhere:^BOOL(WFCaseOnPart *part) {
		if (part == nil) {
			return YES;
		}
		for (NSArray *change in changes) {
			if ([part.variableName isEqualToString:[change objectAtIndex:0]]
			    && [part.variableEvent isEqualToString:[change objectAtIndex:1]]) {
				return YES;
			}
		}
		return NO;
	}];
}

#pragma mark - Listeners

/* The plan item's listeners on the event -- a standard event's, or with
 * a variable, its change's -- called in order: NO, with the command
 * failed, when one fails. */
- (BOOL)notify:(NSString *)event of:(WFCaseExecutionEntity *)execution variable:(NSString *)variableName
{
	WFCasePlanItem *item = [self planItemOf:execution];
	for (WFCaseListener *listener in [item listenersOn:event variable:variableName != nil]) {
		if ([_command failed]) {
			return NO;
		}
		WFDelegateExecution *context = [[WFDelegateExecution alloc] initWithCommand:_command caseExecution:execution];
		context.eventName = event;
		context.variableName = variableName;
		context.fields = [_command fieldsOf:listener.delegate
		                          variables:[self caseVariablesOfInstance:execution.caseInstanceId]];
		NSError *error = nil;
		if (![_command call:listener.delegate protocol:@protocol(WFExecutionListener) fields:context.fields
		              error:&error invoke:^BOOL(id delegate, NSError **callError) {
			return [delegate notifyWithExecution:context error:callError];
		}]) {
			[_command fail:WFCaseError(WFErrorHandler, @"the %@ %@listener on %@: %@", event,
				variableName != nil ? @"variable " : @"", execution.activityId, [error localizedDescription])];
			return NO;
		}
	}
	return ![_command failed];
}

/* A case's task removed without being completed: its delete listeners
 * first. */
- (void)deleteTask:(WFTaskEntity *)task
{
	[_command fireTaskListeners:WFListenerEventDelete task:task];
	[_command.history task:task.taskId endedBecause:@"deleted"];
	[_command remove:task];
}

- (WFTask *)workOfTask:(WFTaskEntity *)task
{
	NSError *error = nil;
	WFCaseDefinition *definition = [_command.engine.repositoryService caseDefinitionWithId:task.caseDefinitionId
	                                                                              error:&error];
	for (WFCasePlanItem *item in [definition wf_planItems]) {
		if (item.kind == WFCasePlanItemKindHumanTask && [item.definitionRef isEqualToString:task.taskDefinitionKey]
		    && [item.work isKindOfClass:[WFTask class]]) {
			return (WFTask *)item.work;
		}
	}
	return nil;
}

- (WFCaseExecutionEntity *)caseExecutionOfTask:(WFTaskEntity *)task
{
	return task.caseExecution ?: [self caseInstanceWithId:task.caseInstanceId];
}

#pragma mark - Creating

- (WFCaseExecutionEntity *)createCaseInstance:(WFCaseDefinition *)definition
                                  businessKey:(NSString *)businessKey
                                    variables:(NSDictionary *)variables
                               superExecution:(WFExecutionEntity *)superExecution
                           superCaseExecution:(WFCaseExecutionEntity *)superCaseExecution
{
	WFCaseExecutionEntity *root = [_command insert:WFCaseExecutionName];
	root.caseExecutionId = [WFCommandContext newId];
	root.caseInstanceId = root.caseExecutionId;
	root.definitionId = definition.definitionId;
	root.activityId = definition.planModel.planItemId;
	root.activityName = definition.planModel.name;
	root.activityType = definition.planModel.activityType;
	root.tenantId = definition.tenantId;
	root.businessKey = businessKey;
	root.createdAt = [NSDate date];
	root.state = WFCaseStateActive;
	root.superExecutionId = superExecution.executionId;
	root.superProcessInstanceId = superExecution.processInstanceId;
	root.superCaseExecutionId = superCaseExecution.caseExecutionId;
	root.superCaseInstanceId = superCaseExecution.caseInstanceId;
	if (superExecution == nil && superCaseExecution == nil) {
		[_command.span setAttribute:definition.key forKey:@"workflow.case_definition.key"];
		[_command.span setAttribute:root.caseInstanceId forKey:@"workflow.case_instance.id"];
	}
	[_command.history caseInstanceStarted:root definition:definition];
	if (![self setCaseVariables:[definition variablesFromInputs:variables ?: @{}] on:root]
	    || ![self notify:@"create" of:root variable:nil]) {
		return nil;
	}
	[self activateStage:root];
	return [_command failed] ? nil : root;
}

/* A plan item of the stage, made available: its required rule evaluated
 * once, now. */
- (WFCaseExecutionEntity *)createPlanItem:(WFCasePlanItem *)item in:(WFCaseExecutionEntity *)stage
{
	WFCaseExecutionEntity *execution = [_command insert:WFCaseExecutionName];
	execution.caseExecutionId = [WFCommandContext newId];
	execution.caseInstanceId = stage.caseInstanceId;
	execution.definitionId = stage.definitionId;
	execution.activityId = item.planItemId;
	execution.activityName = item.name;
	execution.activityType = item.activityType;
	execution.tenantId = stage.tenantId;
	execution.parentId = stage.caseExecutionId;
	execution.parent = stage;
	/* Ordered after what is already there, within the same instant. */
	execution.createdAt = [NSDate dateWithTimeIntervalSinceReferenceDate:
		MAX([NSDate timeIntervalSinceReferenceDate], [[[self liveChildrenOf:stage] lastObject] createdAt]
			.timeIntervalSinceReferenceDate + 0.000001)];
	execution.state = WFCaseStateAvailable;
	execution.required = [self holds:item.requiredRule named:@"required rule" of:item in:stage.caseInstanceId];
	[_command.history planItemCreated:execution item:item];
	[self notify:@"create" of:execution variable:nil];
	return execution;
}

/* A stage, the case plan model too, has become active: its plan items
 * are made available, each then entered if nothing holds it back. */
- (void)activateStage:(WFCaseExecutionEntity *)stage
{
	WFCasePlanItem *stageItem = [self planItemOf:stage];
	NSMutableArray *created = [NSMutableArray array];
	for (WFCasePlanItem *item in stageItem.children) {
		WFCaseExecutionEntity *child = [self createPlanItem:item in:stage];
		if ([_command failed]) {
			return;
		}
		[created addObject:child];
	}
	for (WFCaseExecutionEntity *child in created) {
		if ([_command failed] || !WFLive(stage)) {
			return;
		}
		if (WFLive(child)) {
			[self planItem:child.activityId did:@"create" in:child.caseInstanceId];
			[self evaluateEntryOf:child];
		}
	}
	[self checkCompletionOf:stage];
}

/* An available plan item without entry criteria is entered at once; one
 * with a sentry that needs nothing to happen, if its if part holds. */
- (void)evaluateEntryOf:(WFCaseExecutionEntity *)execution
{
	if (![execution.state isEqualToString:WFCaseStateAvailable] || [_command failed]) {
		return;
	}
	WFCasePlanItem *item = [self planItemOf:execution];
	if (item.kind == WFCasePlanItemKindEventListener) {
		/* It waits, available, to occur: a timer's from now unless
		 * something else starts it. */
		if (item.timer != nil && item.timerStart == nil) {
			[self armTimerOf:execution item:item];
		}
		return;
	}
	if ([item.entryCriteria count] == 0) {
		[self enterCaseExecution:execution firedBy:nil];
		return;
	}
	NSSet *parts = [self partsOf:execution];
	for (WFCaseSentry *sentry in item.entryCriteria) {
		if ([_command failed] || ![execution.state isEqualToString:WFCaseStateAvailable]) {
			return;
		}
		if ([self isSatisfied:sentry on:execution parts:parts]) {
			[self enterCaseExecution:execution firedBy:sentry];
			return;
		}
	}
}

#pragma mark - Transitions

/* The execution's state changes by the transition; history follows,
 * then the sentries that wait for it. A plan item that is done goes, and
 * its stage sees whether it is done too. */
- (void)moveCaseExecution:(WFCaseExecutionEntity *)execution to:(NSString *)state event:(NSString *)event
{
	execution.state = state;
	BOOL done = WFIsTerminal(state);
	[_command.history planItemOf:execution update:^(WFHistoricCaseActivityInstanceEntity *row) {
		row.state = state;
		if (done) {
			row.endTime = [NSDate date];
		}
	}];
	if (![self notify:event of:execution variable:nil]) {
		return;
	}
	WFCaseExecutionEntity *stage = execution.parent;
	NSString *caseInstanceId = execution.caseInstanceId;
	NSString *planItemId = execution.activityId;
	WFCasePlanItem *item = stage != nil ? [self planItemOf:execution] : nil;
	if (done && stage != nil) {
		[_command remove:execution];
	}
	if (stage == nil) {
		return;
	}
	/* A plan item with a repetition rule and no entry criteria comes
	 * again on its repeating transition: there before what the transition
	 * sets off, so that its stage does not end without it. */
	WFCaseRule *repetition = item.repetitionRule;
	WFCaseExecutionEntity *again = nil;
	if (repetition != nil && [item.entryCriteria count] == 0 && WFLive(stage)
	    && [stage.state isEqualToString:WFCaseStateActive]
	    && [event isEqualToString:repetition.repeatOnStandardEvent]
	    && [self holds:repetition named:@"repetition rule" of:item in:caseInstanceId]
	    && [self countRepetitionOf:item]) {
		again = [self createPlanItem:item in:stage];
	}
	[self planItem:planItemId did:event in:caseInstanceId];
	if ([_command failed]) {
		return;
	}
	if (WFLive(again)) {
		[self planItem:planItemId did:@"create" in:caseInstanceId];
		[self evaluateEntryOf:again];
	}
	if (done || [state isEqualToString:WFCaseStateDisabled]) {
		[self checkCompletionOf:stage];
	}
}

- (BOOL)countRepetitionOf:(WFCasePlanItem *)item
{
	if (_repetitions == nil) {
		_repetitions = [NSMutableDictionary dictionary];
	}
	NSUInteger count = [[_repetitions objectForKey:item.planItemId] unsignedIntegerValue] + 1;
	[_repetitions setObject:[NSNumber numberWithUnsignedInteger:count] forKey:item.planItemId];
	if (count > WFMaximumRepetitions) {
		[_command fail:WFCaseError(WFErrorInvalidDefinition,
			@"%@ repeats without end: its repetition rule holds each time it is done", item.planItemId)];
		return NO;
	}
	return YES;
}

/* An entry criterion is satisfied (or there is none): a milestone occurs;
 * a task or stage is enabled, or started, as its manual activation rule
 * has it. With a repetition rule, a sentry that waited for something to
 * happen leaves a new instance behind, waiting for it again. */
- (void)enterCaseExecution:(WFCaseExecutionEntity *)execution firedBy:(WFCaseSentry *)sentry
{
	WFCasePlanItem *item = [self planItemOf:execution];
	if (item == nil) {
		return;
	}
	BOOL repeats = sentry != nil && [sentry.onParts count] > 0 && item.repetitionRule != nil
		&& [self holds:item.repetitionRule named:@"repetition rule" of:item in:execution.caseInstanceId];
	WFCaseExecutionEntity *stage = execution.parent;
	/* The next instance is there first, so that its stage does not end
	 * as this one completes. */
	WFCaseExecutionEntity *again = repeats && ![_command failed] && WFLive(stage)
		&& [stage.state isEqualToString:WFCaseStateActive] && [self countRepetitionOf:item]
		? [self createPlanItem:item in:stage] : nil;
	if (item.kind == WFCasePlanItemKindMilestone) {
		[self moveCaseExecution:execution to:WFCaseStateCompleted event:@"occur"];
	} else if ([self holds:item.manualActivationRule named:@"manual activation rule" of:item
	                    in:execution.caseInstanceId]) {
		[self moveCaseExecution:execution to:WFCaseStateEnabled event:@"enable"];
	} else if (![_command failed]) {
		[self startCaseExecution:execution event:@"start"];
	}
	if (WFLive(again) && ![_command failed]) {
		[self planItem:item.planItemId did:@"create" in:again.caseInstanceId];
		[self evaluateEntryOf:again];
	}
}

/* A task or a stage becomes active and does its work. */
- (void)startCaseExecution:(WFCaseExecutionEntity *)execution event:(NSString *)event
{
	WFCasePlanItem *item = [self planItemOf:execution];
	[self moveCaseExecution:execution to:WFCaseStateActive event:event];
	if ([_command failed] || ![execution.state isEqualToString:WFCaseStateActive]) {
		return;
	}
	switch (item.kind) {
	case WFCasePlanItemKindStage:
		[self activateStage:execution];
		break;
	case WFCasePlanItemKindHumanTask:
		[self createTaskFor:execution item:item];
		break;
	case WFCasePlanItemKindProcessTask:
		[self startProcessFor:execution item:item];
		break;
	case WFCasePlanItemKindCaseTask:
		[self startCaseFor:execution item:item];
		break;
	case WFCasePlanItemKindDecisionTask:
		[self evaluateDecisionFor:execution item:item];
		break;
	case WFCasePlanItemKindTask:
		if (!item.isBlocking) {
			[self moveCaseExecution:execution to:WFCaseStateCompleted event:@"complete"];
		}
		break;
	case WFCasePlanItemKindMilestone:
	case WFCasePlanItemKindEventListener:
	case WFCasePlanItemKindPlanFragment:
		break;
	}
}

/* A stage is done when none of its plan items is active and those it
 * waits for -- the required ones under autoComplete, else all -- are done
 * or disabled. The others go as it completes. */
- (BOOL)canComplete:(WFCaseExecutionEntity *)stage manually:(BOOL)manually
{
	WFCasePlanItem *item = [self planItemOf:stage];
	for (WFCaseExecutionEntity *child in [self liveChildrenOf:stage]) {
		NSString *state = child.state;
		if (WFIsListener(child)) {
			/* Waiting for an event holds no stage back. */
			continue;
		}
		if ([state isEqualToString:WFCaseStateActive]) {
			return NO;
		}
		BOOL waitedFor = item.autoComplete || manually ? child.required : YES;
		if (waitedFor && ![state isEqualToString:WFCaseStateDisabled]) {
			return NO;
		}
	}
	return YES;
}

- (void)checkCompletionOf:(WFCaseExecutionEntity *)stage
{
	if ([_command failed] || !WFLive(stage) || ![stage.state isEqualToString:WFCaseStateActive]
	    || ![self canComplete:stage manually:NO]) {
		return;
	}
	[self completeStage:stage];
}

- (void)completeStage:(WFCaseExecutionEntity *)stage
{
	for (WFCaseExecutionEntity *child in [self liveChildrenOf:stage]) {
		[self exitCaseExecution:child event:WFExitEvent(child)];
	}
	if ([_command failed]) {
		return;
	}
	if (stage.parent != nil) {
		[self moveCaseExecution:stage to:WFCaseStateCompleted event:@"complete"];
		return;
	}
	[self caseInstanceEnded:stage state:WFCaseStateCompleted];
}

/* A plan item's work is done, its task's or its called instance's. */
- (void)completeTask:(WFCaseExecutionEntity *)execution
{
	for (WFTaskEntity *task in execution.tasks) {
		if (![task isDeleted]) {
			[_command.history taskCompleted:task.taskId];
			[_command remove:task];
		}
	}
	[self moveCaseExecution:execution to:WFCaseStateCompleted event:@"complete"];
}

/* The execution ends before it is done: its plan items, its task and the
 * instance it called first. exit for an exit criterion or its stage's
 * end, terminate for a case worker's, parentTerminate for a milestone
 * whose stage ends. */
- (void)exitCaseExecution:(WFCaseExecutionEntity *)execution event:(NSString *)event
{
	if (!WFLive(execution)) {
		return;
	}
	NSString *previous = execution.state;
	/* Gone for what its children's and called instance's ends report. */
	execution.state = WFCaseStateTerminated;
	for (WFCaseExecutionEntity *child in [self liveChildrenOf:execution]) {
		[self exitCaseExecution:child event:WFExitEvent(child)];
	}
	[self removeTimersOf:execution];
	for (WFTaskEntity *task in execution.tasks) {
		if (![task isDeleted]) {
			[self deleteTask:task];
		}
	}
	if ([previous isEqualToString:WFCaseStateActive] && execution.calledInstanceId != nil) {
		[self endInstanceCalledBy:execution];
	}
	if ([_command failed]) {
		return;
	}
	if (execution.parent == nil) {
		[self caseInstanceEnded:execution state:WFCaseStateTerminated];
		return;
	}
	[self moveCaseExecution:execution to:WFCaseStateTerminated event:event];
}

- (void)endInstanceCalledBy:(WFCaseExecutionEntity *)execution
{
	if ([execution.activityType isEqualToString:@"caseTask"]) {
		WFCaseExecutionEntity *called = [self caseInstanceWithId:execution.calledInstanceId];
		if (WFLive(called)) {
			[self exitCaseExecution:called event:@"terminate"];
		}
		return;
	}
	WFExecutionEntity *root = [[_command fetch:@"WFExecution"
	                             predicate:[NSPredicate predicateWithFormat:@"executionId == %@",
	                                 execution.calledInstanceId]
	                                  sort:nil
	                                 limit:1] lastObject];
	if (root != nil && ![root isDeleted]) {
		[_command deleteProcessInstance:root reason:@"its process task ended"];
	}
}

/* The case instance completes or is terminated: it stays, until closed;
 * what called it hears of a completion, and a case task of a termination
 * too. */
- (void)caseInstanceEnded:(WFCaseExecutionEntity *)root state:(NSString *)state
{
	root.state = state;
	[_command.history caseInstance:root.caseInstanceId update:^(WFHistoricCaseInstanceEntity *row) {
		row.state = state;
		row.endTime = [NSDate date];
	}];
	BOOL completed = [state isEqualToString:WFCaseStateCompleted];
	if (![self notify:completed ? @"complete" : @"terminate" of:root variable:nil]) {
		return;
	}
	if (root.superExecutionId != nil && completed) {
		WFExecutionEntity *caller = [[_command fetch:@"WFExecution"
		                               predicate:[NSPredicate predicateWithFormat:@"executionId == %@",
		                                   root.superExecutionId]
		                                    sort:nil
		                                   limit:1] lastObject];
		if (caller != nil && ![caller isDeleted]) {
			[WFCallActivityBehaviour returnFrom:[[self caseDefinitionOf:root] outputsOfVariables:[self caseVariablesOf:root]]
			                                 to:caller command:_command];
		}
	}
	if (root.superCaseExecutionId != nil) {
		WFCaseExecutionEntity *caller = [[_command fetch:WFCaseExecutionName
		                                   predicate:[NSPredicate predicateWithFormat:@"caseExecutionId == %@",
		                                       root.superCaseExecutionId]
		                                        sort:nil
		                                       limit:1] lastObject];
		if (WFLive(caller) && [caller.state isEqualToString:WFCaseStateActive]) {
			if (completed) {
				[self returnTo:caller from:[[self caseDefinitionOf:root] outputsOfVariables:[self caseVariablesOf:root]]];
			} else {
				[self exitCaseExecution:caller event:@"terminate"];
			}
		}
	}
}

/* A process or case task's called instance completed: its outputs go to
 * the case, and the task is done. */
- (void)returnTo:(WFCaseExecutionEntity *)caller from:(NSDictionary *)calledVariables
{
	WFCasePlanItem *item = [self planItemOf:caller];
	WFCallActivity *call = (WFCallActivity *)item.work;
	if (![call isKindOfClass:[WFCallActivity class]]) {
		return;
	}
	NSDictionary *outputs = [call wf_outputsFrom:calledVariables local:NO];
	if ([outputs count] > 0 && ![self setCaseVariables:outputs on:caller]) {
		return;
	}
	if (WFLive(caller) && [caller.state isEqualToString:WFCaseStateActive]) {
		[self moveCaseExecution:caller to:WFCaseStateCompleted event:@"complete"];
	}
}

#pragma mark - Work

- (void)createTaskFor:(WFCaseExecutionEntity *)execution item:(WFCasePlanItem *)item
{
	WFTask *work = (WFTask *)item.work;
	WFTaskEntity *row = [_command insert:@"WFTask"];
	row.taskId = [WFCommandContext newId];
	row.name = item.name;
	row.taskDefinitionKey = item.definitionRef;
	row.caseInstanceId = execution.caseInstanceId;
	row.caseDefinitionId = execution.definitionId;
	row.tenantId = execution.tenantId;
	row.createdAt = [NSDate date];
	row.priority = 50;
	/* A blocking task's plan item waits for it; a non-blocking one's is
	 * done, and the task stands on its own in the case. */
	if (item.isBlocking) {
		row.caseExecutionId = execution.caseExecutionId;
		row.caseExecution = execution;
	}
	if (![_command assign:work to:row]) {
		return;
	}
	[_command.history taskStarted:row];
	if (![_command fireTaskListeners:WFListenerEventCreate task:row]
	    || (row.assignee != nil && ![_command fireTaskListeners:WFListenerEventAssignment task:row])) {
		return;
	}
	NSString *taskId = row.taskId;
	[_command.history planItemOf:execution update:^(WFHistoricCaseActivityInstanceEntity *history) {
		history.taskId = taskId;
	}];
	WFWorkItem *value = [WFWorkItem wf_workItemWithEntity:row];
	WFProcessEngine *engine = _command.engine;
	[_command afterCommit:^{
		[engine wf_taskCreated:value];
	}];
	if (!item.isBlocking) {
		[self moveCaseExecution:execution to:WFCaseStateCompleted event:@"complete"];
	}
}

- (void)startProcessFor:(WFCaseExecutionEntity *)execution item:(WFCasePlanItem *)item
{
	WFCallActivity *call = (WFCallActivity *)item.work;
	NSDictionary *variables = [self caseVariablesOf:execution];
	WFCaseDefinition *definition = [self caseDefinitionOf:execution];
	WFProcessDefinition *called = [_command calledDefinition:call variables:variables tenant:execution.tenantId
	                                        deploymentId:definition.deploymentId];
	if (called == nil) {
		return;
	}
	NSString *businessKey = nil;
	for (WFVariableMapping *mapping in call.inputs) {
		if (mapping.isBusinessKey) {
			businessKey = [self caseInstanceOf:execution].businessKey;
		}
	}
	WFExecutionEntity *root = [_command startProcessInstance:called businessKey:businessKey
	                                          variables:[call wf_inputsFrom:variables local:variables]
	                                         startEvent:nil superExecution:nil];
	if (root == nil) {
		return;
	}
	root.superCaseInstanceId = execution.caseInstanceId;
	NSString *processInstanceId = root.processInstanceId;
	[_command.history processInstance:processInstanceId calledByCase:execution.caseInstanceId];
	[_command.history planItemOf:execution update:^(WFHistoricCaseActivityInstanceEntity *history) {
		history.calledProcessInstanceId = processInstanceId;
	}];
	if (item.isBlocking) {
		root.superCaseExecutionId = execution.caseExecutionId;
		execution.calledInstanceId = processInstanceId;
	} else {
		[self moveCaseExecution:execution to:WFCaseStateCompleted event:@"complete"];
	}
}

- (void)startCaseFor:(WFCaseExecutionEntity *)execution item:(WFCasePlanItem *)item
{
	WFCallActivity *call = (WFCallActivity *)item.work;
	NSDictionary *variables = [self caseVariablesOf:execution];
	WFCaseDefinition *called = [_command calledDefinition:call variables:variables tenant:execution.tenantId
	                                     deploymentId:[self caseDefinitionOf:execution].deploymentId];
	if (called == nil) {
		return;
	}
	NSString *businessKey = nil;
	for (WFVariableMapping *mapping in call.inputs) {
		if (mapping.isBusinessKey) {
			businessKey = [self caseInstanceOf:execution].businessKey;
		}
	}
	if (item.isBlocking) {
		/* Set first: a case that completes at once returns here. */
		execution.calledInstanceId = @"";
	}
	WFCaseExecutionEntity *root = [self createCaseInstance:called businessKey:businessKey
	                                             variables:[call wf_inputsFrom:variables local:variables]
	                                        superExecution:nil
	                                    superCaseExecution:item.isBlocking ? execution : nil];
	if (root == nil) {
		return;
	}
	if (!item.isBlocking) {
		root.superCaseInstanceId = execution.caseInstanceId;
	} else if (WFLive(execution)) {
		execution.calledInstanceId = root.caseInstanceId;
	}
	NSString *calledId = root.caseInstanceId;
	[_command.history planItemOf:execution update:^(WFHistoricCaseActivityInstanceEntity *history) {
		history.calledCaseInstanceId = calledId;
	}];
	[_command.history caseInstance:calledId update:^(WFHistoricCaseInstanceEntity *history) {
		history.superCaseInstanceId = execution.caseInstanceId;
	}];
	if (!item.isBlocking && WFLive(execution)) {
		[self moveCaseExecution:execution to:WFCaseStateCompleted event:@"complete"];
	}
}

- (void)evaluateDecisionFor:(WFCaseExecutionEntity *)execution item:(WFCasePlanItem *)item
{
	WFTask *task = (WFTask *)item.work;
	NSDictionary *variables = [self caseVariablesOf:execution];
	if ([item.decisionInputs count] > 0) {
		NSMutableDictionary *seen = [variables mutableCopy];
		for (WFVariableMapping *mapping in item.decisionInputs) {
			id value = mapping.sourceExpression != nil ? [mapping.sourceExpression valueWithVariables:variables]
			                                           : [variables objectForKey:mapping.source];
			if (value != nil) {
				[seen setObject:value forKey:mapping.target];
			} else {
				[seen removeObjectForKey:mapping.target];
			}
		}
		variables = seen;
	}
	WFDecisionDefinition *decision = [_command decisionOf:task variables:variables tenant:execution.tenantId
	                                     deploymentId:[self caseDefinitionOf:execution].deploymentId];
	WFDecisionResult *result = decision != nil
		? [_command evaluateDecision:decision variables:variables execution:nil] : nil;
	if (result == nil) {
		return;
	}
	if (task.resultVariable != nil) {
		NSError *error = nil;
		id value = [result wf_valueMappedBy:task error:&error];
		if (value == nil) {
			[_command fail:error];
			return;
		}
		if (![self setCaseVariables:@{ task.resultVariable: value } on:execution]) {
			return;
		}
	}
	if (WFLive(execution) && [execution.state isEqualToString:WFCaseStateActive]) {
		[self moveCaseExecution:execution to:WFCaseStateCompleted event:@"complete"];
	}
}

#pragma mark - What case workers do

- (BOOL)refuse:(WFCaseExecutionEntity *)execution to:(NSString *)what
{
	[_command fail:WFCaseError(WFErrorInvalidState, @"case execution %@ (%@) is %@: it cannot %@",
		execution.caseExecutionId, execution.activityId, execution.state, what)];
	return NO;
}

- (BOOL)manuallyStartCaseExecution:(WFCaseExecutionEntity *)execution
{
	if (![execution.state isEqualToString:WFCaseStateEnabled]) {
		return [self refuse:execution to:@"be started"];
	}
	[self startCaseExecution:execution event:@"manualStart"];
	return ![_command failed];
}

- (BOOL)disableCaseExecution:(WFCaseExecutionEntity *)execution
{
	if (![execution.state isEqualToString:WFCaseStateEnabled]) {
		return [self refuse:execution to:@"be disabled"];
	}
	[self moveCaseExecution:execution to:WFCaseStateDisabled event:@"disable"];
	return ![_command failed];
}

- (BOOL)reenableCaseExecution:(WFCaseExecutionEntity *)execution
{
	if (![execution.state isEqualToString:WFCaseStateDisabled]) {
		return [self refuse:execution to:@"be reenabled"];
	}
	[self moveCaseExecution:execution to:WFCaseStateEnabled event:@"reenable"];
	return ![_command failed];
}

- (BOOL)completeCaseExecution:(WFCaseExecutionEntity *)execution
{
	if (![execution.state isEqualToString:WFCaseStateActive]) {
		return [self refuse:execution to:@"complete"];
	}
	NSString *type = execution.activityType;
	if ([type isEqualToString:@"stage"] || [type isEqualToString:@"casePlanModel"]) {
		if (![self canComplete:execution manually:YES]) {
			[_command fail:WFCaseError(WFErrorInvalidState,
				@"%@ cannot complete: a plan item in it is active, or a required one is not done", execution.activityId)];
			return NO;
		}
		[self completeStage:execution];
	} else if ([type isEqualToString:@"humanTask"] || [type isEqualToString:@"task"]) {
		[self completeTask:execution];
	} else {
		[_command fail:WFCaseError(WFErrorInvalidState, @"%@: a %@ completes when its work does", execution.activityId,
			type)];
		return NO;
	}
	return ![_command failed];
}

- (BOOL)terminateCaseExecution:(WFCaseExecutionEntity *)execution
{
	if (![execution.state isEqualToString:WFCaseStateActive]) {
		return [self refuse:execution to:@"be terminated"];
	}
	[self exitCaseExecution:execution event:@"terminate"];
	return ![_command failed];
}

- (BOOL)closeCaseInstance:(WFCaseExecutionEntity *)caseInstance
{
	if (caseInstance.parent != nil) {
		[_command fail:WFCaseError(WFErrorInvalidState, @"%@ is a plan item, not a case instance: only a case instance closes",
			caseInstance.caseExecutionId)];
		return NO;
	}
	if (![caseInstance.state isEqualToString:WFCaseStateCompleted]
	    && ![caseInstance.state isEqualToString:WFCaseStateTerminated]) {
		return [self refuse:caseInstance to:@"close until it is completed or terminated"];
	}
	[_command.history caseInstance:caseInstance.caseInstanceId update:^(WFHistoricCaseInstanceEntity *row) {
		row.state = WFCaseStateClosed;
		row.closeTime = [NSDate date];
	}];
	if (![self notify:@"close" of:caseInstance variable:nil]) {
		return NO;
	}
	/* Tasks a non-blocking human task left go with it. */
	for (WFTaskEntity *task in [_command fetch:@"WFTask"
	                             predicate:[NSPredicate predicateWithFormat:@"caseInstanceId == %@",
	                                 caseInstance.caseInstanceId]
	                                  sort:nil
	                                 limit:0]) {
		[self deleteTask:task];
	}
	[_command remove:caseInstance];
	return ![_command failed];
}

- (BOOL)completeCaseTask:(WFTaskEntity *)task variables:(NSDictionary *)variables
{
	WFCaseExecutionEntity *execution = task.caseExecution;
	WFCaseExecutionEntity *root = [self caseInstanceWithId:task.caseInstanceId];
	if ([variables count] > 0 && root != nil && ![self setCaseVariables:variables on:root]) {
		return NO;
	}
	if (![_command taskCompleting:task]) {
		return NO;
	}
	[_command.history taskCompleted:task.taskId];
	[_command remove:task];
	if (WFLive(execution) && [execution.state isEqualToString:WFCaseStateActive]) {
		[self moveCaseExecution:execution to:WFCaseStateCompleted event:@"complete"];
	}
	return ![_command failed];
}

#pragma mark - Event listeners

- (NSArray<WFJobEntity *> *)timersOf:(WFCaseExecutionEntity *)execution
{
	NSMutableArray *timers = [NSMutableArray array];
	for (WFJobEntity *job in [_command fetch:@"WFJob"
	                            predicate:[NSPredicate predicateWithFormat:@"caseExecutionId == %@",
	                                execution.caseExecutionId]
	                                 sort:nil
	                                limit:0]) {
		if (![job isDeleted]) {
			[timers addObject:job];
		}
	}
	return timers;
}

- (BOOL)hasTimer:(WFCaseExecutionEntity *)execution
{
	return [[self timersOf:execution] count] > 0;
}

- (void)removeTimersOf:(WFCaseExecutionEntity *)execution
{
	if (!WFIsListener(execution)) {
		return;
	}
	for (WFJobEntity *job in [self timersOf:execution]) {
		[_command.history job:job loggedAs:WFJobLogStateDeleted];
		[_command remove:job];
	}
}

- (void)armTimerOf:(WFCaseExecutionEntity *)execution item:(WFCasePlanItem *)item
{
	[_command.jobs caseTimer:item.timer for:execution variables:[self caseVariablesOf:execution]];
}

- (BOOL)occurCaseExecution:(WFCaseExecutionEntity *)execution identity:(WFIdentity *)identity
{
	if (!WFIsListener(execution)) {
		[_command fail:WFCaseError(WFErrorInvalidState, @"%@ is a %@: only an event listener occurs when told",
			execution.activityId, execution.activityType)];
		return NO;
	}
	if ([execution.activityType isEqualToString:@"timerEventListener"]) {
		[_command fail:WFCaseError(WFErrorInvalidState, @"%@ occurs when its timer fires", execution.activityId)];
		return NO;
	}
	if (![execution.state isEqualToString:WFCaseStateAvailable]) {
		return [self refuse:execution to:@"occur"];
	}
	WFCasePlanItem *item = [self planItemOf:execution];
	if (item == nil) {
		return NO;
	}
	if (![item isAuthorizedFor:identity]) {
		[_command fail:WFCaseError(WFErrorNotAuthorized, @"%@ may not say %@ has occurred: that takes the role %@",
			identity.userId ?: @"the caller", execution.activityId,
			[item.authorizedRoles componentsJoinedByString:@" or "])];
		return NO;
	}
	[self moveCaseExecution:execution to:WFCaseStateCompleted event:@"occur"];
	return ![_command failed];
}

- (void)timerFiredFor:(NSString *)caseExecutionId last:(BOOL)last
{
	if (caseExecutionId == nil) {
		return;
	}
	WFCaseExecutionEntity *execution = [[_command fetch:WFCaseExecutionName
		     predicate:[NSPredicate predicateWithFormat:@"caseExecutionId == %@", caseExecutionId]
		          sort:nil
		         limit:1] lastObject];
	if (!WFLive(execution) || ![execution.state isEqualToString:WFCaseStateAvailable]) {
		/* Nothing waits for a cycle's next firing. */
		for (WFJobEntity *job in [_command fetch:@"WFJob"
		                            predicate:[NSPredicate predicateWithFormat:@"caseExecutionId == %@", caseExecutionId]
		                                 sort:nil
		                                limit:0]) {
			if (![job isDeleted]) {
				[_command.history job:job loggedAs:WFJobLogStateDeleted];
				[_command remove:job];
			}
		}
		return;
	}
	[_command.span setAttribute:execution.caseInstanceId forKey:@"workflow.case_instance.id"];
	if (last) {
		[self removeTimersOf:execution];
		[self moveCaseExecution:execution to:WFCaseStateCompleted event:@"occur"];
	} else {
		/* A cycle's firing before its last: it occurs, and waits on. */
		[self planItem:execution.activityId did:@"occur" in:execution.caseInstanceId];
	}
}

#pragma mark - Discretionary items

- (NSArray<WFCasePlanItem *> *)discretionaryItemsOf:(WFCaseExecutionEntity *)execution
                                           identity:(WFIdentity *)identity
{
	WFCasePlanItem *item = [self planItemOf:execution];
	if (item == nil) {
		return nil;
	}
	if (item.kind != WFCasePlanItemKindStage && item.kind != WFCasePlanItemKindHumanTask) {
		[_command fail:WFCaseError(WFErrorInvalidState, @"%@ is a %@: discretionary items are planned in a stage or through a human task",
			execution.activityId, execution.activityType)];
		return nil;
	}
	if (![execution.state isEqualToString:WFCaseStateActive]) {
		[self refuse:execution to:@"have discretionary items planned"];
		return nil;
	}
	NSMutableArray *applicable = [NSMutableArray array];
	for (WFCasePlanItem *candidate in item.discretionaryItems) {
		BOOL holds = YES;
		for (WFCaseRule *rule in candidate.applicabilityRules) {
			holds = holds && [self holds:rule named:[NSString stringWithFormat:@"applicability rule %@", rule.ruleId]
			                          of:candidate in:execution.caseInstanceId];
			if ([_command failed]) {
				return nil;
			}
		}
		if (holds && [candidate isAuthorizedFor:identity]) {
			[applicable addObject:candidate];
		}
	}
	return applicable;
}

- (WFCaseExecutionEntity *)planDiscretionaryItem:(NSString *)planItemId
                                              in:(WFCaseExecutionEntity *)execution
                                        identity:(WFIdentity *)identity
{
	WFCasePlanItem *planned = nil;
	for (WFCasePlanItem *candidate in [self discretionaryItemsOf:execution identity:nil]) {
		if ([candidate.planItemId isEqualToString:planItemId]) {
			planned = candidate;
		}
	}
	if ([_command failed]) {
		return nil;
	}
	if (planned != nil && ![planned isAuthorizedFor:identity]) {
		[_command fail:WFCaseError(WFErrorNotAuthorized, @"%@ may not plan %@: that takes a role it is authorized for",
			identity.userId ?: @"the caller", planItemId)];
		return nil;
	}
	if (planned == nil) {
		[_command fail:WFCaseError(WFErrorUnknownElement,
			@"%@ is no discretionary item of %@ that applies now", planItemId, execution.activityId)];
		return nil;
	}
	/* A human task's items go into its stage. */
	WFCaseExecutionEntity *stage = [execution.activityType isEqualToString:@"humanTask"] ? execution.parent : execution;
	if (!WFLive(stage) || ![stage.state isEqualToString:WFCaseStateActive]) {
		[self refuse:stage to:@"have discretionary items planned"];
		return nil;
	}
	/* A plan fragment's plan items join the stage, as a stage's do as it
	 * becomes active. */
	NSArray *items = planned.kind == WFCasePlanItemKindPlanFragment ? planned.children : @[ planned ];
	NSMutableArray *created = [NSMutableArray array];
	for (WFCasePlanItem *item in items) {
		WFCaseExecutionEntity *child = [self createPlanItem:item in:stage];
		if ([_command failed]) {
			return nil;
		}
		[created addObject:child];
	}
	for (WFCaseExecutionEntity *child in created) {
		if ([_command failed]) {
			return nil;
		}
		if (WFLive(child)) {
			[self planItem:child.activityId did:@"create" in:child.caseInstanceId];
			[self evaluateEntryOf:child];
		}
	}
	if ([_command failed]) {
		return nil;
	}
	return planned.kind == WFCasePlanItemKindPlanFragment ? stage : [created firstObject];
}

#pragma mark - Processes and cases

- (void)callCase:(WFCallActivity *)call execution:(WFExecutionEntity *)execution
{
	WFCaseDefinition *called = [_command calledDefinition:call variables:[_command visibleVariables:execution]
	                                           tenant:execution.tenantId
	                                     deploymentId:[[_command definitionForExecution:execution] deploymentId]];
	if (called == nil) {
		return;
	}
	NSString *businessKey = [call wf_passesBusinessKey] ? [execution processInstance].businessKey : nil;
	[self createCaseInstance:called businessKey:businessKey
	               variables:[call wf_inputsFrom:[_command visibleVariables:execution] local:[execution localVariables]]
	          superExecution:execution superCaseExecution:nil];
}

- (void)calledInstanceOf:(NSString *)caseExecutionId completedWith:(NSDictionary *)variables
{
	WFCaseExecutionEntity *caller = [[_command fetch:WFCaseExecutionName
	                                   predicate:[NSPredicate predicateWithFormat:@"caseExecutionId == %@",
	                                       caseExecutionId]
	                                        sort:nil
	                                       limit:1] lastObject];
	if (WFLive(caller) && [caller.state isEqualToString:WFCaseStateActive]) {
		[self returnTo:caller from:variables];
	}
}

- (void)calledInstanceOfTerminated:(NSString *)caseExecutionId
{
	WFCaseExecutionEntity *caller = [[_command fetch:WFCaseExecutionName
	                                   predicate:[NSPredicate predicateWithFormat:@"caseExecutionId == %@",
	                                       caseExecutionId]
	                                        sort:nil
	                                       limit:1] lastObject];
	if (WFLive(caller) && [caller.state isEqualToString:WFCaseStateActive]) {
		caller.calledInstanceId = nil;
		[self exitCaseExecution:caller event:@"terminate"];
	}
}

/* A call activity is canceled: the case instances it created are
 * terminated, and closed. */
- (void)terminateCasesCalledBy:(WFExecutionEntity *)execution
{
	if (execution.executionId == nil) {
		return;
	}
	for (WFCaseExecutionEntity *root in [_command fetch:WFCaseExecutionName
	                                      predicate:[NSPredicate predicateWithFormat:@"superExecutionId == %@",
	                                          execution.executionId]
	                                           sort:nil
	                                          limit:0]) {
		if ([root isDeleted]) {
			continue;
		}
		root.superExecutionId = nil;
		if (WFLive(root)) {
			[self exitCaseExecution:root event:@"terminate"];
		}
		[self closeCaseInstance:root];
	}
}

@end
