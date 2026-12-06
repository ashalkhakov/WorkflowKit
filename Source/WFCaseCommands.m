#import "WFCommandContext.h"
#import "WFProcessEngine+Internal.h"
#import "WFCase+Repository.h"
#import "WFEntities.h"
#import "WFFeel.h"
#import "WFFeelInternal.h"
#import <objc/runtime.h>
#import "WFFlowElements.h"
#import "WFDecision.h"

static NSString * const WFCaseExecutionName = @"WFCaseExecution";
static NSString * const WFHistoricCaseInstanceName = @"WFHistoricCaseInstance";
static NSString * const WFHistoricCaseActivityName = @"WFHistoricCaseActivityInstance";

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

/* The key a sentry's part is remembered under once it has happened. */
static NSString *
WFPartKey(WFCaseSentry *sentry, NSUInteger index)
{
	return [NSString stringWithFormat:@"%@#%lu", sentry.sentryId, (unsigned long)index];
}

@implementation WFCommandContext (WFCases)

#pragma mark - Rows

- (WFCaseExecutionEntity *)caseExecutionWithId:(NSString *)caseExecutionId
{
	WFCaseExecutionEntity *execution = caseExecutionId == nil ? nil
		: [[self fetch:WFCaseExecutionName
		     predicate:[NSPredicate predicateWithFormat:@"caseExecutionId == %@", caseExecutionId]
		          sort:nil
		         limit:1] lastObject];
	if (execution == nil || [execution isDeleted]) {
		[self fail:WFCaseError(WFErrorUnknownElement, @"no case execution %@", caseExecutionId)];
		return nil;
	}
	return execution;
}

- (WFCaseDefinition *)caseDefinitionOf:(WFCaseExecutionEntity *)execution
{
	NSError *error = nil;
	WFCaseDefinition *definition = [self.engine.repositoryService caseDefinitionWithId:execution.definitionId
	                                                                              error:&error];
	if (definition == nil) {
		[self fail:error];
	}
	return definition;
}

- (WFCasePlanItem *)planItemOf:(WFCaseExecutionEntity *)execution
{
	WFCasePlanItem *item = [[self caseDefinitionOf:execution] planItemWithId:execution.activityId];
	if (item == nil && ![self failed]) {
		[self fail:WFCaseError(WFErrorInvalidState, @"case %@ has no plan item %@", execution.definitionId,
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
		: [[self fetch:WFCaseExecutionName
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
	for (WFCaseExecutionEntity *execution in [self fetch:WFCaseExecutionName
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
			variable = [self insert:@"WFVariable"];
			variable.variableId = [WFCommandContext newId];
			variable.name = name;
			variable.caseInstanceId = root.caseInstanceId;
			variable.caseExecution = root;
		}
		if (![variable wf_setValue:[variables objectForKey:name]]) {
			[self fail:WFCaseError(WFErrorInvalidState, @"variable %@ is not a value the engine stores", name)];
			return NO;
		}
		[self recordHistoryOf:variable];
		[changes addObject:@[ name, change ]];
	}
	[self caseVariables:changes changedIn:root];
	return ![self failed];
}

- (void)removeCaseVariables:(NSArray<NSString *> *)names from:(WFCaseExecutionEntity *)execution
{
	WFCaseExecutionEntity *root = [self caseInstanceOf:execution];
	NSMutableArray *changes = [NSMutableArray array];
	for (NSString *name in names) {
		WFVariableEntity *variable = [self caseVariable:name of:root];
		if (variable != nil) {
			[self remove:variable];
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
		[self fail:WFCaseError(WFErrorCondition, @"%@: its %@ %@ is %@, not true or false", elementId, name,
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
		if ([self failed] || ![self watches:target entry:entry]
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

/* Changes, each @[name, create, update or delete]. */
- (void)caseVariables:(NSArray *)changes changedIn:(WFCaseExecutionEntity *)root
{
	if ([changes count] == 0 || !WFLive(root)) {
		return;
	}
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

#pragma mark - History

- (void)historyOf:(WFCaseExecutionEntity *)execution update:(void (^)(WFHistoricCaseActivityInstanceEntity *row))update
{
	if (![self records:WFHistoryLevelActivity] || execution.parent == nil) {
		return;
	}
	WFHistoricCaseActivityInstanceEntity *row = [[self fetch:WFHistoricCaseActivityName
	                                               predicate:[NSPredicate predicateWithFormat:
	                                                   @"caseActivityInstanceId == %@", execution.caseExecutionId]
	                                                    sort:nil
	                                                   limit:1] lastObject];
	if (row != nil) {
		update(row);
	}
}

- (void)historyOfInstance:(NSString *)caseInstanceId update:(void (^)(WFHistoricCaseInstanceEntity *row))update
{
	if (![self records:WFHistoryLevelActivity]) {
		return;
	}
	WFHistoricCaseInstanceEntity *row = [[self fetch:WFHistoricCaseInstanceName
	                                       predicate:[NSPredicate predicateWithFormat:@"caseInstanceId == %@",
	                                           caseInstanceId]
	                                            sort:nil
	                                           limit:1] lastObject];
	if (row != nil) {
		update(row);
	}
}

#pragma mark - Creating

- (WFCaseExecutionEntity *)createCaseInstance:(WFCaseDefinition *)definition
                                  businessKey:(NSString *)businessKey
                                    variables:(NSDictionary *)variables
                               superExecution:(WFExecutionEntity *)superExecution
                           superCaseExecution:(WFCaseExecutionEntity *)superCaseExecution
{
	WFCaseExecutionEntity *root = [self insert:WFCaseExecutionName];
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
		[self.span setAttribute:definition.key forKey:@"workflow.case_definition.key"];
		[self.span setAttribute:root.caseInstanceId forKey:@"workflow.case_instance.id"];
	}
	if ([self records:WFHistoryLevelActivity]) {
		WFHistoricCaseInstanceEntity *history = [self insert:WFHistoricCaseInstanceName];
		history.caseInstanceId = root.caseInstanceId;
		history.businessKey = businessKey;
		history.definitionId = definition.definitionId;
		history.definitionKey = definition.key;
		history.tenantId = definition.tenantId;
		history.startTime = root.createdAt;
		history.state = WFCaseStateActive;
		history.superProcessInstanceId = root.superProcessInstanceId;
		history.superCaseInstanceId = root.superCaseInstanceId;
	}
	if (![self setCaseVariables:variables ?: @{} on:root]) {
		return nil;
	}
	[self activateStage:root];
	return [self failed] ? nil : root;
}

/* A plan item of the stage, made available: its required rule evaluated
 * once, now. */
- (WFCaseExecutionEntity *)createPlanItem:(WFCasePlanItem *)item in:(WFCaseExecutionEntity *)stage
{
	WFCaseExecutionEntity *execution = [self insert:WFCaseExecutionName];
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
	if ([self records:WFHistoryLevelActivity]) {
		WFHistoricCaseActivityInstanceEntity *row = [self insert:WFHistoricCaseActivityName];
		row.caseActivityInstanceId = execution.caseExecutionId;
		row.caseInstanceId = execution.caseInstanceId;
		row.activityId = item.planItemId;
		row.activityName = item.name;
		row.activityType = item.activityType;
		row.required = execution.required;
		row.state = WFCaseStateAvailable;
		row.tenantId = execution.tenantId;
		row.startTime = [NSDate date];
		row.sequence = [self.engine wf_nextSequence];
	}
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
		if ([self failed]) {
			return;
		}
		[created addObject:child];
	}
	for (WFCaseExecutionEntity *child in created) {
		if ([self failed] || !WFLive(stage)) {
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
	if (![execution.state isEqualToString:WFCaseStateAvailable] || [self failed]) {
		return;
	}
	WFCasePlanItem *item = [self planItemOf:execution];
	if ([item.entryCriteria count] == 0) {
		[self enterCaseExecution:execution firedBy:nil];
		return;
	}
	NSSet *parts = [self partsOf:execution];
	for (WFCaseSentry *sentry in item.entryCriteria) {
		if ([self failed] || ![execution.state isEqualToString:WFCaseStateAvailable]) {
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
	[self historyOf:execution update:^(WFHistoricCaseActivityInstanceEntity *row) {
		row.state = state;
		if (done) {
			row.endTime = [NSDate date];
		}
	}];
	WFCaseExecutionEntity *stage = execution.parent;
	NSString *caseInstanceId = execution.caseInstanceId;
	NSString *planItemId = execution.activityId;
	WFCasePlanItem *item = stage != nil ? [self planItemOf:execution] : nil;
	if (done && stage != nil) {
		[self remove:execution];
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
	if ([self failed]) {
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
	static void *key = &key;
	NSMutableDictionary *counts = objc_getAssociatedObject(self, key);
	if (counts == nil) {
		counts = [NSMutableDictionary dictionary];
		objc_setAssociatedObject(self, key, counts, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	NSUInteger count = [[counts objectForKey:item.planItemId] unsignedIntegerValue] + 1;
	[counts setObject:[NSNumber numberWithUnsignedInteger:count] forKey:item.planItemId];
	if (count > WFMaximumRepetitions) {
		[self fail:WFCaseError(WFErrorInvalidDefinition,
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
	WFCaseExecutionEntity *again = repeats && ![self failed] && WFLive(stage)
		&& [stage.state isEqualToString:WFCaseStateActive] && [self countRepetitionOf:item]
		? [self createPlanItem:item in:stage] : nil;
	if (item.kind == WFCasePlanItemKindMilestone) {
		[self moveCaseExecution:execution to:WFCaseStateCompleted event:@"occur"];
	} else if ([self holds:item.manualActivationRule named:@"manual activation rule" of:item
	                    in:execution.caseInstanceId]) {
		[self moveCaseExecution:execution to:WFCaseStateEnabled event:@"enable"];
	} else if (![self failed]) {
		[self startCaseExecution:execution event:@"start"];
	}
	if (WFLive(again) && ![self failed]) {
		[self planItem:item.planItemId did:@"create" in:again.caseInstanceId];
		[self evaluateEntryOf:again];
	}
}

/* A task or a stage becomes active and does its work. */
- (void)startCaseExecution:(WFCaseExecutionEntity *)execution event:(NSString *)event
{
	WFCasePlanItem *item = [self planItemOf:execution];
	[self moveCaseExecution:execution to:WFCaseStateActive event:event];
	if ([self failed] || ![execution.state isEqualToString:WFCaseStateActive]) {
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
	if ([self failed] || !WFLive(stage) || ![stage.state isEqualToString:WFCaseStateActive]
	    || ![self canComplete:stage manually:NO]) {
		return;
	}
	[self completeStage:stage];
}

- (void)completeStage:(WFCaseExecutionEntity *)stage
{
	for (WFCaseExecutionEntity *child in [self liveChildrenOf:stage]) {
		[self exitCaseExecution:child event:[child.activityType isEqualToString:@"milestone"] ? @"parentTerminate" : @"exit"];
	}
	if ([self failed]) {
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
			[self historyTaskCompleted:task.taskId];
			[self remove:task];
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
		[self exitCaseExecution:child event:[child.activityType isEqualToString:@"milestone"] ? @"parentTerminate" : @"exit"];
	}
	for (WFTaskEntity *task in execution.tasks) {
		if (![task isDeleted]) {
			[self task:task.taskId endedBecause:@"deleted"];
			[self remove:task];
		}
	}
	if ([previous isEqualToString:WFCaseStateActive] && execution.calledInstanceId != nil) {
		[self endInstanceCalledBy:execution];
	}
	if ([self failed]) {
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
	WFExecutionEntity *root = [[self fetch:@"WFExecution"
	                             predicate:[NSPredicate predicateWithFormat:@"executionId == %@",
	                                 execution.calledInstanceId]
	                                  sort:nil
	                                 limit:1] lastObject];
	if (root != nil && ![root isDeleted]) {
		[self deleteProcessInstance:root reason:@"its process task ended"];
	}
}

/* The case instance completes or is terminated: it stays, until closed;
 * what called it hears of a completion, and a case task of a termination
 * too. */
- (void)caseInstanceEnded:(WFCaseExecutionEntity *)root state:(NSString *)state
{
	root.state = state;
	[self historyOfInstance:root.caseInstanceId update:^(WFHistoricCaseInstanceEntity *row) {
		row.state = state;
		row.endTime = [NSDate date];
	}];
	BOOL completed = [state isEqualToString:WFCaseStateCompleted];
	if (root.superExecutionId != nil && completed) {
		WFExecutionEntity *caller = [[self fetch:@"WFExecution"
		                               predicate:[NSPredicate predicateWithFormat:@"executionId == %@",
		                                   root.superExecutionId]
		                                    sort:nil
		                                   limit:1] lastObject];
		if (caller != nil && ![caller isDeleted]) {
			[self returnFrom:[self caseVariablesOf:root] to:caller];
		}
	}
	if (root.superCaseExecutionId != nil) {
		WFCaseExecutionEntity *caller = [[self fetch:WFCaseExecutionName
		                                   predicate:[NSPredicate predicateWithFormat:@"caseExecutionId == %@",
		                                       root.superCaseExecutionId]
		                                        sort:nil
		                                       limit:1] lastObject];
		if (WFLive(caller) && [caller.state isEqualToString:WFCaseStateActive]) {
			if (completed) {
				[self returnTo:caller from:[self caseVariablesOf:root]];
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
	NSDictionary *outputs = [self outputsOf:call from:calledVariables local:NO];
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
	WFTaskEntity *row = [self insert:@"WFTask"];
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
	if (![self assign:work to:row]) {
		return;
	}
	[self taskStarted:row];
	NSString *taskId = row.taskId;
	[self historyOf:execution update:^(WFHistoricCaseActivityInstanceEntity *history) {
		history.taskId = taskId;
	}];
	WFWorkItem *value = [WFWorkItem wf_workItemWithEntity:row];
	WFProcessEngine *engine = self.engine;
	[self afterCommit:^{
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
	WFProcessDefinition *called = [self calledDefinition:call variables:variables tenant:execution.tenantId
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
	WFExecutionEntity *root = [self startProcessInstance:called businessKey:businessKey
	                                          variables:[self inputsOf:call visible:variables local:variables]
	                                         startEvent:nil superExecution:nil];
	if (root == nil) {
		return;
	}
	root.superCaseInstanceId = execution.caseInstanceId;
	NSString *processInstanceId = root.processInstanceId;
	if ([self records:WFHistoryLevelActivity]) {
		WFHistoricProcessInstanceEntity *history = [[self fetch:@"WFHistoricProcessInstance"
		                                              predicate:[NSPredicate predicateWithFormat:
		                                                  @"processInstanceId == %@", processInstanceId]
		                                                   sort:nil
		                                                  limit:1] lastObject];
		history.superCaseInstanceId = execution.caseInstanceId;
	}
	[self historyOf:execution update:^(WFHistoricCaseActivityInstanceEntity *history) {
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
	WFCaseDefinition *called = [self calledDefinition:call variables:variables tenant:execution.tenantId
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
	                                             variables:[self inputsOf:call visible:variables local:variables]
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
	[self historyOf:execution update:^(WFHistoricCaseActivityInstanceEntity *history) {
		history.calledCaseInstanceId = calledId;
	}];
	[self historyOfInstance:calledId update:^(WFHistoricCaseInstanceEntity *history) {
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
	WFDecisionDefinition *decision = [self decisionOf:task variables:variables tenant:execution.tenantId
	                                     deploymentId:[self caseDefinitionOf:execution].deploymentId];
	WFDecisionResult *result = decision != nil
		? [self evaluateDecision:decision variables:variables execution:nil] : nil;
	if (result == nil) {
		return;
	}
	if (task.resultVariable != nil) {
		id value = [self valueOf:result mappedBy:task];
		if (value == nil || ![self setCaseVariables:@{ task.resultVariable: value } on:execution]) {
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
	[self fail:WFCaseError(WFErrorInvalidState, @"case execution %@ (%@) is %@: it cannot %@",
		execution.caseExecutionId, execution.activityId, execution.state, what)];
	return NO;
}

- (BOOL)manuallyStartCaseExecution:(WFCaseExecutionEntity *)execution
{
	if (![execution.state isEqualToString:WFCaseStateEnabled]) {
		return [self refuse:execution to:@"be started"];
	}
	[self startCaseExecution:execution event:@"manualStart"];
	return ![self failed];
}

- (BOOL)disableCaseExecution:(WFCaseExecutionEntity *)execution
{
	if (![execution.state isEqualToString:WFCaseStateEnabled]) {
		return [self refuse:execution to:@"be disabled"];
	}
	[self moveCaseExecution:execution to:WFCaseStateDisabled event:@"disable"];
	return ![self failed];
}

- (BOOL)reenableCaseExecution:(WFCaseExecutionEntity *)execution
{
	if (![execution.state isEqualToString:WFCaseStateDisabled]) {
		return [self refuse:execution to:@"be reenabled"];
	}
	[self moveCaseExecution:execution to:WFCaseStateEnabled event:@"reenable"];
	return ![self failed];
}

- (BOOL)completeCaseExecution:(WFCaseExecutionEntity *)execution
{
	if (![execution.state isEqualToString:WFCaseStateActive]) {
		return [self refuse:execution to:@"complete"];
	}
	NSString *type = execution.activityType;
	if ([type isEqualToString:@"stage"] || [type isEqualToString:@"casePlanModel"]) {
		if (![self canComplete:execution manually:YES]) {
			[self fail:WFCaseError(WFErrorInvalidState,
				@"%@ cannot complete: a plan item in it is active, or a required one is not done", execution.activityId)];
			return NO;
		}
		[self completeStage:execution];
	} else if ([type isEqualToString:@"humanTask"] || [type isEqualToString:@"task"]) {
		[self completeTask:execution];
	} else {
		[self fail:WFCaseError(WFErrorInvalidState, @"%@: a %@ completes when its work does", execution.activityId,
			type)];
		return NO;
	}
	return ![self failed];
}

- (BOOL)terminateCaseExecution:(WFCaseExecutionEntity *)execution
{
	if (![execution.state isEqualToString:WFCaseStateActive]) {
		return [self refuse:execution to:@"be terminated"];
	}
	[self exitCaseExecution:execution event:@"terminate"];
	return ![self failed];
}

- (BOOL)closeCaseInstance:(WFCaseExecutionEntity *)caseInstance
{
	if (caseInstance.parent != nil) {
		[self fail:WFCaseError(WFErrorInvalidState, @"%@ is a plan item, not a case instance: only a case instance closes",
			caseInstance.caseExecutionId)];
		return NO;
	}
	if (![caseInstance.state isEqualToString:WFCaseStateCompleted]
	    && ![caseInstance.state isEqualToString:WFCaseStateTerminated]) {
		return [self refuse:caseInstance to:@"close until it is completed or terminated"];
	}
	[self historyOfInstance:caseInstance.caseInstanceId update:^(WFHistoricCaseInstanceEntity *row) {
		row.state = WFCaseStateClosed;
		row.closeTime = [NSDate date];
	}];
	/* Tasks a non-blocking human task left go with it. */
	for (WFTaskEntity *task in [self fetch:@"WFTask"
	                             predicate:[NSPredicate predicateWithFormat:@"caseInstanceId == %@",
	                                 caseInstance.caseInstanceId]
	                                  sort:nil
	                                 limit:0]) {
		[self task:task.taskId endedBecause:@"deleted"];
		[self remove:task];
	}
	[self remove:caseInstance];
	return YES;
}

- (BOOL)completeCaseTask:(WFTaskEntity *)task variables:(NSDictionary *)variables
{
	WFCaseExecutionEntity *execution = task.caseExecution;
	WFCaseExecutionEntity *root = [self caseInstanceWithId:task.caseInstanceId];
	if ([variables count] > 0 && root != nil && ![self setCaseVariables:variables on:root]) {
		return NO;
	}
	[self historyTaskCompleted:task.taskId];
	[self remove:task];
	if (WFLive(execution) && [execution.state isEqualToString:WFCaseStateActive]) {
		[self moveCaseExecution:execution to:WFCaseStateCompleted event:@"complete"];
	}
	return ![self failed];
}

#pragma mark - Processes and cases

- (void)callCase:(WFCallActivity *)call execution:(WFExecutionEntity *)execution
{
	WFCaseDefinition *called = [self calledDefinition:call variables:[self visibleVariables:execution]
	                                           tenant:execution.tenantId
	                                     deploymentId:[[self definitionForExecution:execution] deploymentId]];
	if (called == nil) {
		return;
	}
	NSString *businessKey = nil;
	for (WFVariableMapping *mapping in call.inputs) {
		if (mapping.isBusinessKey) {
			businessKey = [execution processInstance].businessKey;
		}
	}
	[self createCaseInstance:called businessKey:businessKey variables:[self inputsOf:call execution:execution]
	          superExecution:execution superCaseExecution:nil];
}

- (void)calledInstanceOf:(NSString *)caseExecutionId completedWith:(NSDictionary *)variables
{
	WFCaseExecutionEntity *caller = [[self fetch:WFCaseExecutionName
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
	WFCaseExecutionEntity *caller = [[self fetch:WFCaseExecutionName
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
	for (WFCaseExecutionEntity *root in [self fetch:WFCaseExecutionName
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
