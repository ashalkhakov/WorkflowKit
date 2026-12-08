/* Included into a class of each backend's suite: see WFTestCase.h. */

#pragma mark - Cases (CMMN)

/* A CMMN document with one case, key: outside goes into the definitions
 * before it, body into its case plan model, whose attributes are given. */
static NSData *
WFCaseDocument(NSString *key, NSString *planAttributes, NSString *body, NSString *outside)
{
	return [[NSString stringWithFormat:
		@"<cmmn:definitions xmlns:cmmn=\"http://www.omg.org/spec/CMMN/20151109/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/cmmn\" id=\"d_%@\" targetNamespace=\"t\">%@"
		 @"<cmmn:case id=\"%@\"><cmmn:casePlanModel id=\"plan\" name=\"Plan\"%@>%@"
		 @"</cmmn:casePlanModel></cmmn:case></cmmn:definitions>", key, outside ?: @"", key, planAttributes ?: @"",
		body] dataUsingEncoding:NSUTF8StringEncoding];
}

/* The same, with a case file model of the items given. */
static NSData *
WFCaseDocumentWithFile(NSString *key, NSString *file, NSString *body)
{
	return [[NSString stringWithFormat:
		@"<cmmn:definitions xmlns:cmmn=\"http://www.omg.org/spec/CMMN/20151109/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/cmmn\" id=\"d_%@\" targetNamespace=\"t\">"
		 @"<cmmn:case id=\"%@\"><cmmn:caseFileModel>%@</cmmn:caseFileModel>"
		 @"<cmmn:casePlanModel id=\"plan\" name=\"Plan\">%@</cmmn:casePlanModel></cmmn:case></cmmn:definitions>",
		key, key, file, body] dataUsingEncoding:NSUTF8StringEncoding];
}

/* A plan item and its definition, the item's own XML inside the plan
 * item (criteria, item control). */
static NSString *
WFCaseItem(NSString *itemId, NSString *inside, NSString *definition)
{
	return [NSString stringWithFormat:@"<cmmn:planItem id=\"%@\" definitionRef=\"def_%@\">%@</cmmn:planItem>%@",
		itemId, itemId, inside ?: @"", [definition stringByReplacingOccurrencesOfString:@"$ID"
			withString:[@"def_" stringByAppendingString:itemId]]];
}

/* A sentry, id, waiting for source's standard event. */
static NSString *
WFCaseSentryOn(NSString *sentryId, NSString *source, NSString *event, NSString *ifCondition)
{
	return [NSString stringWithFormat:@"<cmmn:sentry id=\"%@\">%@%@</cmmn:sentry>", sentryId,
		source == nil ? @"" : [NSString stringWithFormat:@"<cmmn:planItemOnPart sourceRef=\"%@\">"
			@"<cmmn:standardEvent>%@</cmmn:standardEvent></cmmn:planItemOnPart>", source, event],
		ifCondition == nil ? @"" : [NSString stringWithFormat:@"<cmmn:ifPart><cmmn:condition>%@</cmmn:condition>"
			@"</cmmn:ifPart>", ifCondition]];
}

/* A process key that waits in a user task, work. */
static NSData *
WFCaseProcessDocument(NSString *key, NSString *callAttributes)
{
	NSString *middle = callAttributes == nil ? @"<bpmn:userTask id=\"work\" camunda:assignee=\"ann\"/>"
		: [NSString stringWithFormat:@"<bpmn:callActivity id=\"work\"%@/>", callAttributes];
	return [[NSString stringWithFormat:
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/bpmn\" id=\"d\">"
		 @"<bpmn:process id=\"%@\" isExecutable=\"true\"><bpmn:startEvent id=\"start\"/>%@"
		 @"<bpmn:userTask id=\"after\" camunda:assignee=\"ann\"/><bpmn:endEvent id=\"end\"/>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"start\" targetRef=\"work\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"work\" targetRef=\"after\"/>"
		 @"<bpmn:sequenceFlow id=\"f3\" sourceRef=\"after\" targetRef=\"end\"/>"
		 @"</bpmn:process></bpmn:definitions>", key, middle] dataUsingEncoding:NSUTF8StringEncoding];
}

/* A human task's definition, assigned to ann. */
static NSString * const WFCaseHumanTask = @"<cmmn:humanTask id=\"$ID\" camunda:assignee=\"ann\"/>";
/* A plain task, done when a case worker completes it. */
static NSString * const WFCasePlainTask = @"<cmmn:task id=\"$ID\"/>";

- (WFProcessEngine *)caseEngine:(NSDictionary *)resources
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	XCTAssertNotNil([engine.repositoryService deployResources:resources name:@"cases" filterDuplicates:NO
	                                                    error:&error], @"%@", error);
	return engine;
}

- (WFCaseExecution *)createCase:(NSString *)key
                      variables:(NSDictionary *)variables
                         engine:(WFProcessEngine *)engine
{
	NSError *error = nil;
	WFCaseExecution *instance = [engine.caseService createCaseInstanceByKey:key businessKey:@"bk"
	                                                              variables:variables error:&error];
	XCTAssertNotNil(instance, @"%@", error);
	XCTAssertTrue(instance.isCaseInstance);
	return instance;
}

/* The plan items' executions, by plan item id, as @"state" (or a list
 * of states, for several). */
- (NSDictionary *)states:(NSString *)caseInstanceId engine:(WFProcessEngine *)engine
{
	NSMutableDictionary *states = [NSMutableDictionary dictionary];
	for (WFCaseExecution *execution in [engine.caseService caseExecutionsOfCaseInstance:caseInstanceId]) {
		if (execution.isCaseInstance) {
			continue;
		}
		id previous = [states objectForKey:execution.activityId];
		[states setObject:previous == nil ? execution.state
		                : [([previous isKindOfClass:[NSArray class]] ? previous : @[ previous ])
		                      arrayByAddingObject:execution.state]
		           forKey:execution.activityId];
	}
	return states;
}

- (WFCaseExecution *)execution:(NSString *)activityId of:(NSString *)caseInstanceId engine:(WFProcessEngine *)engine
{
	for (WFCaseExecution *execution in [engine.caseService caseExecutionsOfCaseInstance:caseInstanceId]) {
		if ([execution.activityId isEqualToString:activityId]) {
			return execution;
		}
	}
	XCTFail(@"no execution of %@ in %@", activityId, caseInstanceId);
	return nil;
}

- (NSString *)caseState:(NSString *)caseInstanceId engine:(WFProcessEngine *)engine
{
	NSError *error = nil;
	return [[engine.caseService caseExecutionWithId:caseInstanceId error:&error] state] ?: @"gone";
}

/* The history of a case's plan items, as @[activityId, state]. */
- (NSArray *)caseHistory:(NSString *)caseInstanceId engine:(WFProcessEngine *)engine
{
	NSMutableArray *history = [NSMutableArray array];
	for (WFHistoricCaseActivityInstance *activity in
	     [engine.historyService historicCaseActivityInstancesForCaseInstance:caseInstanceId]) {
		[history addObject:@[ activity.activityId, activity.state ]];
	}
	return history;
}

- (void)completeCaseTaskOf:(NSString *)caseInstanceId variables:(NSDictionary *)variables engine:(WFProcessEngine *)engine
{
	NSError *error = nil;
	NSArray *tasks = [engine.taskService tasksForCaseInstance:caseInstanceId];
	XCTAssertEqual([tasks count], (NSUInteger)1, @"%@", tasks);
	XCTAssertTrue([engine.taskService completeTask:[[tasks firstObject] taskId] variables:variables error:&error],
		@"%@", error);
}

/* A human task's task is the case's; completing it completes the plan
 * item, and with nothing left the case, which stays until it is closed;
 * its history stays after. */
- (void)testAHumanTaskCompletesTheCase
{
	NSError *error = nil;
	WFProcessEngine *engine = [self caseEngine:@{ @"claim.cmmn": WFCaseDocument(@"claim", nil,
		WFCaseItem(@"check", nil, @"<cmmn:humanTask id=\"$ID\" name=\"Check\" camunda:assignee=\"ann\" "
			@"camunda:priority=\"70\"/>"), nil) }];
	WFCaseDefinition *definition = [engine.repositoryService latestCaseDefinitionForKey:@"claim" error:&error];
	XCTAssertEqual(definition.version, (NSInteger)1, @"%@", error);
	XCTAssertEqualObjects(definition.resourceName, @"claim.cmmn");

	WFCaseExecution *instance = [self createCase:@"claim" variables:@{ @"amount": @10 } engine:engine];
	NSString *cid = instance.caseInstanceId;
	XCTAssertEqualObjects(instance.state, WFCaseStateActive);
	XCTAssertEqualObjects(instance.activityType, @"casePlanModel");
	XCTAssertEqualObjects(instance.businessKey, @"bk");
	XCTAssertEqualObjects(instance.definitionId, definition.definitionId);
	XCTAssertEqualObjects([self states:cid engine:engine], @{ @"check": WFCaseStateActive });
	WFCaseExecution *check = [self execution:@"check" of:cid engine:engine];
	XCTAssertEqualObjects(check.parentId, cid);
	XCTAssertEqualObjects(check.activityName, @"Check");
	XCTAssertEqualObjects(check.activityType, @"humanTask");
	XCTAssertEqualObjects(check.businessKey, @"bk");

	NSArray *tasks = [engine.taskService tasksForCaseInstance:cid];
	XCTAssertEqual([tasks count], (NSUInteger)1);
	WFWorkItem *task = [tasks firstObject];
	XCTAssertEqualObjects(task.name, @"Check");
	XCTAssertEqualObjects(task.assignee, @"ann");
	XCTAssertEqual(task.priority, (NSInteger)70);
	XCTAssertEqualObjects(task.caseExecutionId, check.caseExecutionId);
	XCTAssertEqualObjects(task.caseDefinitionId, definition.definitionId);
	XCTAssertNil(task.processInstanceId);
	XCTAssertEqualObjects([[engine.taskService tasksForAssignee:@"ann"] valueForKey:@"taskId"], @[ task.taskId ]);

	XCTAssertTrue([engine.taskService completeTask:task.taskId variables:@{ @"verdict": @"ok" } error:&error],
		@"%@", error);
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
	XCTAssertEqualObjects([self states:cid engine:engine], @{});
	XCTAssertEqualObjects([engine.caseService variablesOfCaseExecution:cid error:&error],
		(@{ @"amount": @10, @"verdict": @"ok" }), @"%@", error);
	XCTAssertEqualObjects([self caseHistory:cid engine:engine], (@[ @[ @"check", WFCaseStateCompleted ] ]));
	WFHistoricCaseActivityInstance *activity =
		[[engine.historyService historicCaseActivityInstancesForCaseInstance:cid] firstObject];
	XCTAssertEqualObjects(activity.taskId, task.taskId);
	XCTAssertNotNil(activity.endTime);
	WFHistoricCaseInstance *history = [engine.historyService historicCaseInstanceWithId:cid];
	XCTAssertEqualObjects(history.state, WFCaseStateCompleted);
	XCTAssertEqualObjects(history.definitionKey, @"claim");
	XCTAssertNotNil(history.endTime);
	XCTAssertNil(history.closeTime);

	XCTAssertTrue([engine.caseService closeCaseInstance:cid error:&error], @"%@", error);
	XCTAssertNil([engine.caseService caseExecutionWithId:cid error:&error]);
	XCTAssertEqual([error code], (NSInteger)WFErrorUnknownElement);
	XCTAssertEqualObjects([engine.caseService caseInstancesForKey:@"claim"], @[]);
	history = [engine.historyService historicCaseInstanceWithId:cid];
	XCTAssertEqualObjects(history.state, WFCaseStateClosed);
	XCTAssertNotNil(history.closeTime);
	XCTAssertEqual([[self rows:@"WFVariable" engine:engine] count], (NSUInteger)0);
}

/* A sentry's on part waits for a plan item's transition, its if part
 * for the case's variables; an exit criterion ends what is live. */
- (void)testSentriesEnterAndExitPlanItems
{
	NSError *error = nil;
	NSString *body = [@[
		WFCaseItem(@"first", nil, WFCasePlainTask),
		WFCaseItem(@"second", @"<cmmn:entryCriterion sentryRef=\"afterFirst\"/>"
			@"<cmmn:exitCriterion sentryRef=\"cancelled\"/>", WFCasePlainTask),
		WFCaseItem(@"big", @"<cmmn:entryCriterion sentryRef=\"rich\"/>", @"<cmmn:milestone id=\"$ID\"/>"),
		WFCaseSentryOn(@"afterFirst", @"first", @"complete", nil),
		WFCaseSentryOn(@"cancelled", nil, nil, @"${cancel == true}"),
		(@"<cmmn:sentry id=\"rich\"><cmmn:extensionElements><camunda:variableOnPart variableName=\"amount\">"
		 @"<camunda:variableEvent>update</camunda:variableEvent></camunda:variableOnPart></cmmn:extensionElements>"
		 @"<cmmn:ifPart><cmmn:condition>${amount &gt; 100}</cmmn:condition></cmmn:ifPart></cmmn:sentry>"),
	] componentsJoinedByString:@""];
	WFProcessEngine *engine = [self caseEngine:@{ @"s.cmmn": WFCaseDocument(@"s", nil, body, nil) }];
	NSString *cid = [self createCase:@"s" variables:@{ @"amount": @200, @"cancel": @NO } engine:engine].caseInstanceId;
	/* The milestone's sentry waits for an update, not the creation. */
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"first": WFCaseStateActive,
		@"second": WFCaseStateAvailable, @"big": WFCaseStateAvailable }));

	XCTAssertTrue([engine.caseService setVariables:@{ @"amount": @50 } ofCaseExecution:cid error:&error], @"%@", error);
	XCTAssertEqualObjects([[self states:cid engine:engine] objectForKey:@"big"], WFCaseStateAvailable);
	XCTAssertTrue([engine.caseService setVariables:@{ @"amount": @150 } ofCaseExecution:cid error:&error], @"%@", error);
	XCTAssertNil([[self states:cid engine:engine] objectForKey:@"big"], @"the milestone occurred");

	NSString *first = [self execution:@"first" of:cid engine:engine].caseExecutionId;
	XCTAssertTrue([engine.caseService completeCaseExecution:first variables:nil error:&error], @"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], @{ @"second": WFCaseStateActive });

	/* The if part alone looks again at each change. */
	XCTAssertTrue([engine.caseService setVariables:@{ @"cancel": @YES } ofCaseExecution:cid error:&error], @"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], @{});
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
	XCTAssertEqualObjects([self caseHistory:cid engine:engine], (@[ @[ @"first", WFCaseStateCompleted ],
		@[ @"second", WFCaseStateTerminated ], @[ @"big", WFCaseStateCompleted ] ]));

	/* An if part that is neither true nor false fails the command. */
	cid = [self createCase:@"s" variables:@{ @"amount": @1, @"cancel": @NO } engine:engine].caseInstanceId;
	XCTAssertFalse([engine.caseService setVariables:@{ @"cancel": @"perhaps" } ofCaseExecution:cid error:&error]);
	XCTAssertEqual([error code], (NSInteger)WFErrorCondition);
	XCTAssertEqualObjects([engine.caseService variablesOfCaseExecution:cid error:NULL],
		(@{ @"amount": @1, @"cancel": @NO }), @"the command rolled back");
}

/* A manual activation rule leaves a plan item enabled for a case worker
 * to start, or disable and enable again; a case does not complete while
 * one is enabled, unless it is disabled. */
- (void)testManualActivationEnablesAndDisables
{
	NSError *error = nil;
	NSString *manual = @"<cmmn:itemControl><cmmn:manualActivationRule><cmmn:condition>${big}</cmmn:condition>"
		@"</cmmn:manualActivationRule></cmmn:itemControl>";
	WFProcessEngine *engine = [self caseEngine:@{ @"m.cmmn": WFCaseDocument(@"m", nil,
		[WFCaseItem(@"review", manual, WFCasePlainTask) stringByAppendingString:
			WFCaseItem(@"audit", manual, WFCasePlainTask)], nil) }];
	NSString *cid = [self createCase:@"m" variables:@{ @"big": @YES } engine:engine].caseInstanceId;
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"review": WFCaseStateEnabled,
		@"audit": WFCaseStateEnabled }));
	NSString *review = [self execution:@"review" of:cid engine:engine].caseExecutionId;
	NSString *audit = [self execution:@"audit" of:cid engine:engine].caseExecutionId;

	XCTAssertFalse([engine.caseService completeCaseExecution:review variables:nil error:&error]);
	XCTAssertEqual([error code], (NSInteger)WFErrorInvalidState);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"is enabled"].location != NSNotFound, @"%@", error);
	XCTAssertFalse([engine.caseService reenableCaseExecution:review error:&error]);

	XCTAssertTrue([engine.caseService disableCaseExecution:review error:&error], @"%@", error);
	XCTAssertEqualObjects([[self states:cid engine:engine] objectForKey:@"review"], WFCaseStateDisabled);
	XCTAssertTrue([engine.caseService reenableCaseExecution:review error:&error], @"%@", error);
	XCTAssertTrue([engine.caseService manuallyStartCaseExecution:review variables:@{ @"note": @"go" } error:&error],
		@"%@", error);
	XCTAssertEqualObjects([[self states:cid engine:engine] objectForKey:@"review"], WFCaseStateActive);
	XCTAssertTrue([engine.caseService completeCaseExecution:review variables:nil error:&error], @"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], @{ @"audit": WFCaseStateEnabled });
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateActive, @"audit is still enabled");

	XCTAssertFalse([engine.caseService closeCaseInstance:cid error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"until it is completed"].location != NSNotFound,
		@"%@", error);
	XCTAssertFalse([engine.caseService closeCaseInstance:audit error:&error]);
	XCTAssertTrue([engine.caseService disableCaseExecution:audit error:&error], @"%@", error);
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);

	/* The rule is evaluated as the item is entered. */
	cid = [self createCase:@"m" variables:@{ @"big": @NO } engine:engine].caseInstanceId;
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"review": WFCaseStateActive,
		@"audit": WFCaseStateActive }));
}

/* Under autoComplete a stage waits only for its required plan items; the
 * others go as it completes. A case worker completes a stage whose
 * required items are done. */
- (void)testRequiredRulesAndAutoComplete
{
	NSError *error = nil;
	NSString *required = @"<cmmn:itemControl><cmmn:requiredRule><cmmn:condition>${strict}</cmmn:condition>"
		@"</cmmn:requiredRule></cmmn:itemControl>";
	NSString *manual = @"<cmmn:itemControl><cmmn:manualActivationRule/></cmmn:itemControl>";
	NSString *stage = [NSString stringWithFormat:@"<cmmn:stage id=\"$ID\" autoComplete=\"true\">%@%@</cmmn:stage>",
		WFCaseItem(@"must", required, WFCaseHumanTask), WFCaseItem(@"may", manual, WFCasePlainTask)];
	WFProcessEngine *engine = [self caseEngine:@{
		@"a.cmmn": WFCaseDocument(@"a", nil, WFCaseItem(@"stage", nil, stage), nil),
		@"b.cmmn": WFCaseDocument(@"b", nil, [WFCaseItem(@"must", required, WFCasePlainTask)
			stringByAppendingString:WFCaseItem(@"may", manual, WFCasePlainTask)], nil) }];

	NSString *cid = [self createCase:@"a" variables:@{ @"strict": @YES } engine:engine].caseInstanceId;
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"stage": WFCaseStateActive,
		@"must": WFCaseStateActive, @"may": WFCaseStateEnabled }));
	XCTAssertTrue([self execution:@"must" of:cid engine:engine].isRequired);
	XCTAssertFalse([self execution:@"may" of:cid engine:engine].isRequired);
	XCTAssertEqualObjects([self execution:@"must" of:cid engine:engine].parentId,
		[self execution:@"stage" of:cid engine:engine].caseExecutionId);
	[self completeCaseTaskOf:cid variables:nil engine:engine];
	XCTAssertEqualObjects([self states:cid engine:engine], @{});
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
	XCTAssertEqualObjects([self caseHistory:cid engine:engine], (@[ @[ @"stage", WFCaseStateCompleted ],
		@[ @"must", WFCaseStateCompleted ], @[ @"may", WFCaseStateTerminated ] ]));

	/* Without autoComplete, the case waits for everything; a case worker
	 * completes it once what is required is done. */
	cid = [self createCase:@"b" variables:@{ @"strict": @YES } engine:engine].caseInstanceId;
	XCTAssertFalse([engine.caseService completeCaseExecution:cid variables:nil error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"cannot complete"].location != NSNotFound, @"%@", error);
	XCTAssertTrue([engine.caseService completeCaseExecution:[self execution:@"must" of:cid engine:engine].caseExecutionId
	                                              variables:nil error:&error], @"%@", error);
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateActive);
	XCTAssertTrue([engine.caseService completeCaseExecution:cid variables:nil error:&error], @"%@", error);
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);

	/* An optional item enabled: the case worker completes the case. */
	cid = [self createCase:@"b" variables:@{ @"strict": @NO } engine:engine].caseInstanceId;
	XCTAssertTrue([engine.caseService terminateCaseExecution:[self execution:@"must" of:cid engine:engine].caseExecutionId
	                                                   error:&error], @"%@", error);
	XCTAssertTrue([engine.caseService completeCaseExecution:cid variables:nil error:&error], @"%@", error);
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
}

/* A repetition rule brings a plan item back each time it completes while
 * its condition holds, and each time a sentry that waits for something
 * fires; one that always holds on work done at once is refused. */
- (void)testRepetitionRules
{
	NSError *error = nil;
	NSString *repeat = @"<cmmn:itemControl><cmmn:repetitionRule><cmmn:condition>${rounds &lt; 2}</cmmn:condition>"
		@"</cmmn:repetitionRule></cmmn:itemControl>";
	NSString *body = [@[
		WFCaseItem(@"round", repeat, WFCasePlainTask),
		WFCaseItem(@"ping", @"<cmmn:itemControl><cmmn:repetitionRule/></cmmn:itemControl>"
			@"<cmmn:entryCriterion sentryRef=\"onRound\"/>", @"<cmmn:milestone id=\"$ID\"/>"),
		WFCaseSentryOn(@"onRound", @"round", @"complete", nil),
	] componentsJoinedByString:@""];
	WFProcessEngine *engine = [self caseEngine:@{
		@"r.cmmn": WFCaseDocument(@"r", nil, body, nil),
		@"endless.cmmn": WFCaseDocument(@"endless", nil, WFCaseItem(@"loop",
			@"<cmmn:itemControl><cmmn:repetitionRule/></cmmn:itemControl>", @"<cmmn:task id=\"$ID\" isBlocking=\"false\"/>"),
			nil) }];
	NSString *cid = [self createCase:@"r" variables:@{ @"rounds": @0 } engine:engine].caseInstanceId;
	for (NSNumber *rounds in @[ @1, @2 ]) {
		XCTAssertTrue([engine.caseService completeCaseExecution:[self execution:@"round" of:cid engine:engine].caseExecutionId
		                                              variables:@{ @"rounds": rounds } error:&error], @"%@", error);
	}
	XCTAssertEqualObjects([self states:cid engine:engine], @{ @"ping": WFCaseStateAvailable });
	XCTAssertEqualObjects([self caseHistory:cid engine:engine], (@[ @[ @"round", WFCaseStateCompleted ],
		@[ @"ping", WFCaseStateCompleted ], @[ @"round", WFCaseStateCompleted ], @[ @"ping", WFCaseStateCompleted ],
		@[ @"ping", WFCaseStateAvailable ] ]));

	XCTAssertNil([engine.caseService createCaseInstanceByKey:@"endless" businessKey:nil variables:nil error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"repeats without end"].location != NSNotFound,
		@"%@", error);
}

/* A process task starts a process; the case waits for it, and its
 * outputs come back as it ends. Terminating the task deletes the process;
 * deleting the process terminates the task. A non-blocking one is done at
 * once. */
- (void)testProcessTasks
{
	NSError *error = nil;
	NSString *body = [@[
		WFCaseItem(@"review", nil, @"<cmmn:processTask id=\"$ID\" processRef=\"review\"><cmmn:extensionElements>"
			@"<camunda:in source=\"amount\" target=\"sum\"/><camunda:in businessKey=\"#{caseExecution.caseBusinessKey}\"/>"
			@"<camunda:out source=\"verdict\" target=\"result\"/></cmmn:extensionElements></cmmn:processTask>"),
		WFCaseItem(@"notify", nil, @"<cmmn:processTask id=\"$ID\" processRef=\"review\" isBlocking=\"false\"/>"),
	] componentsJoinedByString:@""];
	WFProcessEngine *engine = [self caseEngine:@{ @"review.bpmn": WFCaseProcessDocument(@"review", nil),
		@"p.cmmn": WFCaseDocument(@"p", nil, body, nil) }];
	NSString *cid = [self createCase:@"p" variables:@{ @"amount": @10 } engine:engine].caseInstanceId;
	XCTAssertEqualObjects([self states:cid engine:engine], @{ @"review": WFCaseStateActive });

	NSString *called = nil;
	for (WFHistoricCaseActivityInstance *activity in
	     [engine.historyService historicCaseActivityInstancesForCaseInstance:cid]) {
		XCTAssertNotNil(activity.calledProcessInstanceId, @"%@", activity);
		if ([activity.activityId isEqualToString:@"review"]) {
			called = activity.calledProcessInstanceId;
		}
	}
	WFProcessInstance *process = [engine.runtimeService processInstanceWithId:called error:&error];
	XCTAssertNotNil(process, @"%@", error);
	XCTAssertEqualObjects(process.superCaseInstanceId, cid);
	XCTAssertEqualObjects(process.businessKey, @"bk");
	XCTAssertEqualObjects([engine.historyService historicProcessInstanceWithId:called].superCaseInstanceId, cid);
	XCTAssertEqualObjects([engine.runtimeService variablesForProcessInstance:called error:NULL], (@{ @"sum": @10 }));
	[self complete:@"work" of:called engine:engine variables:nil];
	[self complete:@"after" of:called engine:engine variables:@{ @"verdict": @"fine" }];
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
	XCTAssertEqualObjects([engine.caseService variablesOfCaseExecution:cid error:NULL],
		(@{ @"amount": @10, @"result": @"fine" }));

	/* Terminated, the case deletes the process it waits for. */
	cid = [self createCase:@"p" variables:@{ @"amount": @1 } engine:engine].caseInstanceId;
	called = [[[engine.historyService historicCaseActivityInstancesForCaseInstance:cid] firstObject]
		calledProcessInstanceId];
	XCTAssertTrue([engine.caseService terminateCaseExecution:cid error:&error], @"%@", error);
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateTerminated);
	XCTAssertEqualObjects([engine.historyService historicProcessInstanceWithId:called].state, @"EXTERNALLY_TERMINATED");
	XCTAssertEqualObjects([engine.historyService historicCaseInstanceWithId:cid].state, WFCaseStateTerminated);

	/* Deleted, the process terminates its process task. */
	cid = [self createCase:@"p" variables:@{ @"amount": @1 } engine:engine].caseInstanceId;
	called = [[[engine.historyService historicCaseActivityInstancesForCaseInstance:cid] firstObject]
		calledProcessInstanceId];
	XCTAssertTrue([engine.runtimeService deleteProcessInstance:called reason:@"no" error:&error], @"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], @{});
	XCTAssertEqualObjects([[self caseHistory:cid engine:engine] firstObject], (@[ @"review", WFCaseStateTerminated ]));
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
}

/* A process that ends as it starts completes its process task in the
 * same command. */
- (void)testAProcessTaskWhoseProcessEndsAtOnce
{
	NSError *error = nil;
	NSData *quick = [@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" id=\"d\">"
		@"<bpmn:process id=\"quick\" isExecutable=\"true\"><bpmn:startEvent id=\"s\"/><bpmn:endEvent id=\"e\"/>"
		@"<bpmn:sequenceFlow id=\"f\" sourceRef=\"s\" targetRef=\"e\"/></bpmn:process></bpmn:definitions>"
		dataUsingEncoding:NSUTF8StringEncoding];
	WFProcessEngine *engine = [self caseEngine:@{ @"quick.bpmn": quick,
		@"q.cmmn": WFCaseDocument(@"q", nil, WFCaseItem(@"run", nil, @"<cmmn:processTask id=\"$ID\" processRef=\"quick\">"
			@"<cmmn:extensionElements><camunda:out variables=\"all\"/></cmmn:extensionElements></cmmn:processTask>"), nil) }];
	NSString *cid = [self createCase:@"q" variables:@{ @"x": @1 } engine:engine].caseInstanceId;
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted, @"%@", error);
}

/* A case task creates a case instance and waits for it: its outputs come
 * back as it completes; terminated, it terminates the case task. */
- (void)testCaseTasks
{
	NSError *error = nil;
	WFProcessEngine *engine = [self caseEngine:@{
		@"inner.cmmn": WFCaseDocument(@"inner", nil, WFCaseItem(@"check", nil, WFCaseHumanTask), nil),
		@"outer.cmmn": WFCaseDocument(@"outer", nil, WFCaseItem(@"sub", nil,
			@"<cmmn:caseTask id=\"$ID\" caseRef=\"inner\" camunda:caseBinding=\"deployment\"><cmmn:extensionElements>"
			@"<camunda:in variables=\"all\"/><camunda:out source=\"verdict\" target=\"result\"/>"
			@"</cmmn:extensionElements></cmmn:caseTask>"), nil) }];
	NSString *cid = [self createCase:@"outer" variables:@{ @"amount": @3 } engine:engine].caseInstanceId;
	NSString *innerId = [[[engine.historyService historicCaseActivityInstancesForCaseInstance:cid] firstObject]
		calledCaseInstanceId];
	WFCaseExecution *inner = [engine.caseService caseExecutionWithId:innerId error:&error];
	XCTAssertNotNil(inner, @"%@", error);
	XCTAssertEqualObjects(inner.superCaseInstanceId, cid);
	XCTAssertNil(inner.businessKey);
	XCTAssertEqualObjects([engine.historyService historicCaseInstanceWithId:innerId].superCaseInstanceId, cid);
	XCTAssertEqualObjects([engine.caseService variablesOfCaseExecution:innerId error:NULL], (@{ @"amount": @3 }));
	[self completeCaseTaskOf:innerId variables:@{ @"verdict": @"yes" } engine:engine];
	XCTAssertEqualObjects([self caseState:innerId engine:engine], WFCaseStateCompleted);
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
	XCTAssertEqualObjects([engine.caseService variablesOfCaseExecution:cid error:NULL],
		(@{ @"amount": @3, @"result": @"yes" }));

	cid = [self createCase:@"outer" variables:nil engine:engine].caseInstanceId;
	innerId = [[[engine.historyService historicCaseActivityInstancesForCaseInstance:cid] firstObject]
		calledCaseInstanceId];
	XCTAssertTrue([engine.caseService terminateCaseExecution:innerId error:&error], @"%@", error);
	XCTAssertEqualObjects([[self caseHistory:cid engine:engine] firstObject], (@[ @"sub", WFCaseStateTerminated ]));
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);

	/* Terminating the case terminates the case it called. */
	cid = [self createCase:@"outer" variables:nil engine:engine].caseInstanceId;
	innerId = [[[engine.historyService historicCaseActivityInstancesForCaseInstance:cid] firstObject]
		calledCaseInstanceId];
	XCTAssertTrue([engine.caseService terminateCaseExecution:cid error:&error], @"%@", error);
	XCTAssertEqualObjects([self caseState:innerId engine:engine], WFCaseStateTerminated);
	XCTAssertEqualObjects([engine.taskService tasksForCaseInstance:innerId], @[]);
}

/* A decision task evaluates its decision over the case's variables and
 * sets the result. */
- (void)testDecisionTasks
{
	NSData *dmn = [@"<definitions xmlns=\"https://www.omg.org/spec/DMN/20191111/MODEL/\" id=\"d\" name=\"D\" namespace=\"n\">"
		@"<decision id=\"rate\" name=\"Rate\"><variable id=\"v\" name=\"rate\" typeRef=\"number\"/>"
		@"<literalExpression id=\"le\"><text>amount * 2</text></literalExpression></decision></definitions>"
		dataUsingEncoding:NSUTF8StringEncoding];
	NSString *body = [WFCaseItem(@"rate", nil, @"<cmmn:decisionTask id=\"$ID\" decisionRef=\"rate\" "
		@"camunda:resultVariable=\"rate\" camunda:mapDecisionResult=\"singleEntry\"/>")
		stringByAppendingString:WFCaseItem(@"next", @"<cmmn:entryCriterion sentryRef=\"rated\"/>", WFCasePlainTask)];
	body = [body stringByAppendingString:WFCaseSentryOn(@"rated", @"rate", @"complete", @"${rate &gt; 10}")];
	WFProcessEngine *engine = [self caseEngine:@{ @"rate.dmn": dmn,
		@"d.cmmn": WFCaseDocument(@"d", nil, body, nil) }];
	NSString *cid = [self createCase:@"d" variables:@{ @"amount": @7 } engine:engine].caseInstanceId;
	XCTAssertEqualObjects([[engine.caseService variablesOfCaseExecution:cid error:NULL] objectForKey:@"rate"], @14);
	XCTAssertEqualObjects([self states:cid engine:engine], @{ @"next": WFCaseStateActive });
}

/* Case parameters bind to the case file: a case's inputs set their
 * items' variables, its outputs give theirs to what called it; a case
 * task's parameter mappings pass its inputs on to the called case's, a
 * transformation's value in place of one, and take the called case's
 * outputs back into its own. Its caseRefExpression names the case. */
- (void)testCaseParametersAndMappings
{
	NSString *cmmn = @"<cmmn:definitions xmlns:cmmn=\"http://www.omg.org/spec/CMMN/20151109/MODEL\" "
		@"xmlns:camunda=\"http://camunda.org/schema/1.0/cmmn\" id=\"d\" targetNamespace=\"t\">"
		@"<cmmn:case id=\"inner\"><cmmn:caseFileModel><cmmn:caseFileItem id=\"cfi_seen\" name=\"amountSeen\"/>"
		@"<cmmn:caseFileItem id=\"cfi_verdict\" name=\"verdict\"/></cmmn:caseFileModel>"
		@"<cmmn:casePlanModel id=\"innerPlan\">"
		@"<cmmn:planItem id=\"check\" definitionRef=\"def_check\"/>"
		@"<cmmn:humanTask id=\"def_check\" camunda:assignee=\"ann\"/></cmmn:casePlanModel>"
		@"<cmmn:input id=\"in_amount\" name=\"amount\" bindingRef=\"cfi_seen\"/>"
		@"<cmmn:output id=\"out_decision\" name=\"decision\" bindingRef=\"cfi_verdict\"/></cmmn:case>"
		@"<cmmn:case id=\"outer\"><cmmn:caseFileModel><cmmn:caseFileItem id=\"cfi_total\" name=\"total\"/>"
		@"<cmmn:caseFileItem id=\"cfi_result\" name=\"result\"/></cmmn:caseFileModel>"
		@"<cmmn:casePlanModel id=\"outerPlan\">"
		@"<cmmn:planItem id=\"sub\" definitionRef=\"def_sub\"/>"
		@"<cmmn:caseTask id=\"def_sub\" camunda:caseBinding=\"deployment\">"
		@"<cmmn:caseRefExpression>\"in\" + \"ner\"</cmmn:caseRefExpression>"
		@"<cmmn:input id=\"t_in\" name=\"t\" bindingRef=\"cfi_total\"/>"
		@"<cmmn:output id=\"t_out\" name=\"r\" bindingRef=\"cfi_result\"/>"
		@"<cmmn:parameterMapping sourceRef=\"t_in\" targetRef=\"in_amount\">"
		@"<cmmn:transformation>${total * 2}</cmmn:transformation></cmmn:parameterMapping>"
		@"<cmmn:parameterMapping sourceRef=\"out_decision\" targetRef=\"t_out\"/>"
		@"</cmmn:caseTask></cmmn:casePlanModel></cmmn:case></cmmn:definitions>";
	WFProcessEngine *engine = [self caseEngine:@{ @"p.cmmn": [cmmn dataUsingEncoding:NSUTF8StringEncoding] }];

	NSString *direct = [self createCase:@"inner" variables:@{ @"amount": @4, @"other": @1 } engine:engine].caseInstanceId;
	XCTAssertEqualObjects([engine.caseService variablesOfCaseExecution:direct error:NULL],
		(@{ @"amountSeen": @4, @"other": @1 }));

	NSString *cid = [self createCase:@"outer" variables:@{ @"total": @5 } engine:engine].caseInstanceId;
	NSString *innerId = [[[engine.historyService historicCaseActivityInstancesForCaseInstance:cid] firstObject]
		calledCaseInstanceId];
	XCTAssertEqualObjects([engine.caseService variablesOfCaseExecution:innerId error:NULL],
		(@{ @"amountSeen": @10 }));
	[self completeCaseTaskOf:innerId variables:@{ @"verdict": @"yes" } engine:engine];
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
	XCTAssertEqualObjects([engine.caseService variablesOfCaseExecution:cid error:NULL],
		(@{ @"total": @5, @"result": @"yes" }));
}

/* A decision task's parameter mappings give the decision its inputs. */
- (void)testDecisionTaskParameterMappings
{
	NSData *dmn = [@"<definitions xmlns=\"https://www.omg.org/spec/DMN/20191111/MODEL/\" id=\"d\" name=\"D\" namespace=\"n\">"
		@"<decision id=\"rate\" name=\"Rate\"><variable id=\"v\" name=\"rate\" typeRef=\"number\"/>"
		@"<literalExpression id=\"le\"><text>amount * 2</text></literalExpression></decision></definitions>"
		dataUsingEncoding:NSUTF8StringEncoding];
	NSString *body = WFCaseItem(@"rate", nil, @"<cmmn:decisionTask id=\"$ID\" decisionRef=\"dec\" "
		@"camunda:resultVariable=\"rate\" camunda:mapDecisionResult=\"singleEntry\">"
		@"<cmmn:input id=\"d_in\" name=\"t\" bindingRef=\"cfi_total\"/>"
		@"<cmmn:parameterMapping sourceRef=\"d_in\" targetRef=\"dec_amount\"/></cmmn:decisionTask>");
	NSString *cmmn = [[NSString alloc] initWithData:WFCaseDocumentWithFile(@"d",
		@"<cmmn:caseFileItem id=\"cfi_total\" name=\"total\"/>", body) encoding:NSUTF8StringEncoding];
	cmmn = [cmmn stringByReplacingOccurrencesOfString:@"<cmmn:case id=" withString:
		@"<cmmn:decision id=\"dec\" externalRef=\"rate\"><cmmn:input id=\"dec_amount\" name=\"amount\"/>"
		@"</cmmn:decision><cmmn:case id="];
	WFProcessEngine *engine = [self caseEngine:@{ @"rate.dmn": dmn,
		@"d.cmmn": [cmmn dataUsingEncoding:NSUTF8StringEncoding] }];
	NSString *cid = [self createCase:@"d" variables:@{ @"total": @7 } engine:engine].caseInstanceId;
	XCTAssertEqualObjects([engine.caseService variablesOfCaseExecution:cid error:NULL],
		(@{ @"total": @7, @"rate": @14 }));
}

/* Camunda's listeners on a case: a case execution listener on its plan
 * item's standard events, a variable listener on the case's variables
 * while its plan item is there, a human task's task listeners on its
 * task, each seeing the case's variables. */
- (void)testCaseListeners
{
	NSString *recorder = @"camunda:class=\"WFRecordingListener\"";
	NSString *on = [NSString stringWithFormat:@"<camunda:caseExecutionListener event=\"%%@\" %@/>", recorder];
	NSString *body = WFCaseItem(@"check", nil, [NSString stringWithFormat:
		@"<cmmn:humanTask id=\"$ID\"><cmmn:extensionElements>%@%@"
		@"<camunda:variableListener event=\"update\" %@/>"
		@"<camunda:taskListener event=\"create\" %@><camunda:field name=\"assignee\" stringValue=\"bob\"/>"
		@"</camunda:taskListener><camunda:taskListener event=\"assignment\" %@/>"
		@"<camunda:taskListener event=\"complete\" %@/></cmmn:extensionElements></cmmn:humanTask>",
		[NSString stringWithFormat:on, @"start"], [NSString stringWithFormat:on, @"complete"], recorder, recorder,
		recorder, recorder]);
	body = [[NSString stringWithFormat:@"<cmmn:extensionElements>%@%@%@</cmmn:extensionElements>",
		[NSString stringWithFormat:on, @"create"], [NSString stringWithFormat:on, @"complete"],
		[NSString stringWithFormat:on, @"close"]] stringByAppendingString:body];
	WFProcessEngine *engine = [self caseEngine:@{ @"l.cmmn": WFCaseDocument(@"l", nil, body, nil) }];
	[engine addPlugin:[[WFTestPlugin alloc] init]];
	[WFTestRecorder reset];
	NSError *error = nil;
	NSString *cid = [self createCase:@"l" variables:@{ @"x": @1 } engine:engine].caseInstanceId;
	XCTAssertEqualObjects([WFTestRecorder entries],
		(@[ @"create@plan", @"start@check", @"create@def_check", @"assignment@def_check" ]));
	XCTAssertEqualObjects([[[engine.taskService tasksForCaseInstance:cid] firstObject] assignee], @"bob");
	[WFTestRecorder reset];
	XCTAssertTrue([engine.caseService setVariables:@{ @"x": @2 } ofCaseExecution:cid error:&error], @"%@", error);
	XCTAssertEqualObjects([WFTestRecorder entries], (@[ @"update@check:x" ]));
	[WFTestRecorder reset];
	[self completeCaseTaskOf:cid variables:nil engine:engine];
	XCTAssertEqualObjects([WFTestRecorder entries],
		(@[ @"complete@def_check", @"complete@check", @"complete@plan" ]));
	[WFTestRecorder reset];
	XCTAssertTrue([engine.caseService closeCaseInstance:cid error:&error], @"%@", error);
	XCTAssertEqualObjects([WFTestRecorder entries], (@[ @"close@plan" ]));
}

/* A case's human task's form: its key, and an embedded one's document
 * from the case's deployment; submitted, it completes the task. */
- (void)testCaseHumanTaskForms
{
	NSError *error = nil;
	NSData *form = [@"<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:xf=\"http://www.w3.org/2002/xforms\">"
		@"<head><xf:model><xf:instance><review><verdict/></review></xf:instance></xf:model></head><body/></html>"
		dataUsingEncoding:NSUTF8StringEncoding];
	NSString *body = WFCaseItem(@"check", nil,
		@"<cmmn:humanTask id=\"$ID\" camunda:formKey=\"embedded:deployment:review.xhtml\"/>");
	WFProcessEngine *engine = [self caseEngine:@{ @"f.cmmn": WFCaseDocument(@"f", nil, body, nil),
		@"review.xhtml": form }];
	NSString *cid = [self createCase:@"f" variables:@{ @"x": @1 } engine:engine].caseInstanceId;
	NSString *taskId = [[[engine.taskService tasksForCaseInstance:cid] firstObject] taskId];
	WFFormData *data = [engine.formService formDataForTask:taskId error:&error];
	XCTAssertNotNil(data, @"%@", error);
	XCTAssertEqualObjects(data.context.caseInstanceId, cid);
	XCTAssertEqualObjects(data.formKey, @"embedded:deployment:review.xhtml");
	XCTAssertEqualObjects([data.context.variables objectForKey:@"x"], @1);
	XCTAssertEqualObjects([[data.document rootElement] name], @"html");

	/* A form not in the deployment refuses it. */
	XCTAssertNil([engine.repositoryService deployResources:@{ @"g.cmmn": WFCaseDocument(@"g", nil, body, nil) }
	                                                  name:@"g" filterDuplicates:NO error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"check: form review.xhtml is not in the deployment"]
		.location != NSNotFound, @"%@", error);
}

/* A call activity's camunda:caseRef creates a case instance and waits
 * for it to complete; cancelled, it terminates and closes it. */
- (void)testACallActivityCallsACase
{
	NSError *error = nil;
	WFProcessEngine *engine = [self caseEngine:@{
		@"inner.cmmn": WFCaseDocument(@"inner", nil, WFCaseItem(@"check", nil, WFCaseHumanTask), nil),
		@"caller.bpmn": WFCaseProcessDocument(@"caller", @" camunda:caseRef=\"inner\""),
	}];
	/* The caller's call activity needs its mappings: deploy one with them. */
	NSData *mapped = [[[[NSString alloc] initWithData:WFCaseProcessDocument(@"mapped", @" camunda:caseRef=\"inner\"")
	                                        encoding:NSUTF8StringEncoding]
		stringByReplacingOccurrencesOfString:@"camunda:caseRef=\"inner\"/>"
		                          withString:@"camunda:caseRef=\"inner\"><bpmn:extensionElements>"
		                                     @"<camunda:in source=\"amount\" target=\"sum\"/>"
		                                     @"<camunda:in businessKey=\"#{execution.processBusinessKey}\"/>"
		                                     @"<camunda:out source=\"verdict\" target=\"result\"/>"
		                                     @"</bpmn:extensionElements></bpmn:callActivity>"]
		dataUsingEncoding:NSUTF8StringEncoding];
	XCTAssertNotNil([engine.repositoryService deployResources:@{ @"mapped.bpmn": mapped } name:@"mapped"
	                                         filterDuplicates:NO error:&error], @"%@", error);
	WFProcessInstance *process = [engine.runtimeService startProcessInstanceByKey:@"mapped" businessKey:@"order"
	                                                                    variables:@{ @"amount": @5 } error:&error];
	XCTAssertNotNil(process, @"%@", error);
	NSString *pid = process.processInstanceId;
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"work" ]);
	NSArray *cases = [engine.caseService caseInstancesForKey:@"inner"];
	XCTAssertEqual([cases count], (NSUInteger)1);
	WFCaseExecution *called = [cases firstObject];
	XCTAssertEqualObjects(called.superProcessInstanceId, pid);
	XCTAssertEqualObjects(called.businessKey, @"order");
	XCTAssertEqualObjects([engine.caseService variablesOfCaseExecution:called.caseInstanceId error:NULL],
		(@{ @"sum": @5 }));
	[self completeCaseTaskOf:called.caseInstanceId variables:@{ @"verdict": @"ok" } engine:engine];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
	XCTAssertEqualObjects([[self variables:pid engine:engine] objectForKey:@"result"], @"ok");
	XCTAssertEqualObjects([self caseState:called.caseInstanceId engine:engine], WFCaseStateCompleted,
		@"the case stays until it is closed");

	/* A case that is terminated leaves the call activity waiting. */
	pid = [engine.runtimeService startProcessInstanceByKey:@"caller" variables:nil error:&error].processInstanceId;
	called = [[[engine.caseService caseInstancesForKey:@"inner"] filteredArrayUsingPredicate:
		[NSPredicate predicateWithFormat:@"superProcessInstanceId == %@", pid]] firstObject];
	XCTAssertTrue([engine.caseService terminateCaseExecution:called.caseInstanceId error:&error], @"%@", error);
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"work" ]);

	/* Deleted, the process terminates and closes the case it called. */
	XCTAssertTrue([engine.caseService closeCaseInstance:called.caseInstanceId error:&error], @"%@", error);
	pid = [engine.runtimeService startProcessInstanceByKey:@"caller" variables:nil error:&error].processInstanceId;
	called = [[[engine.caseService caseInstancesForKey:@"inner"] filteredArrayUsingPredicate:
		[NSPredicate predicateWithFormat:@"superProcessInstanceId == %@", pid]] firstObject];
	XCTAssertNotNil(called);
	XCTAssertTrue([engine.runtimeService deleteProcessInstance:pid reason:@"no" error:&error], @"%@", error);
	XCTAssertEqualObjects([self caseState:called.caseInstanceId engine:engine], @"gone");
	XCTAssertEqualObjects([engine.historyService historicCaseInstanceWithId:called.caseInstanceId].state,
		WFCaseStateClosed);
	XCTAssertEqualObjects([engine.taskService tasksForCaseInstance:called.caseInstanceId], @[]);

	/* A call activity naming a case no one deployed fails its command. */
	XCTAssertNotNil([engine.repositoryService deployResources:@{
		@"lost.bpmn": WFCaseProcessDocument(@"lost", @" camunda:caseRef=\"nobody\"") } name:@"lost"
		filterDuplicates:NO error:&error], @"%@", error);
	XCTAssertNil([engine.runtimeService startProcessInstanceByKey:@"lost" variables:nil error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"nobody"].location != NSNotFound, @"%@", error);
}

/* A case is its tenant's: versioned apart, its executions and tasks
 * carry the tenant, and what it calls is the tenant's. */
- (void)testCasesAreTheirTenants
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSDictionary *resources = @{ @"t.cmmn": WFCaseDocument(@"t", nil, WFCaseItem(@"check", nil, WFCaseHumanTask), nil) };
	for (NSString *tenant in @[ @"a", @"a", @"b" ]) {
		XCTAssertNotNil([engine.repositoryService deployResources:resources name:@"t" tenantId:tenant
		                                         filterDuplicates:NO error:&error], @"%@", error);
	}
	XCTAssertEqual([engine.repositoryService latestCaseDefinitionForKey:@"t" tenantId:@"a" error:&error].version,
		(NSInteger)2, @"%@", error);
	XCTAssertEqual([engine.repositoryService latestCaseDefinitionForKey:@"t" tenantId:@"b" error:&error].version,
		(NSInteger)1, @"%@", error);
	XCTAssertNil([engine.caseService createCaseInstanceByKey:@"t" businessKey:nil variables:nil error:&error]);
	XCTAssertEqual([error code], (NSInteger)WFErrorConflict);

	WFCaseExecution *instance = [engine.caseService createCaseInstanceByKey:@"t" tenantId:@"b" businessKey:nil
	                                                              variables:nil error:&error];
	XCTAssertEqualObjects(instance.tenantId, @"b", @"%@", error);
	XCTAssertEqualObjects([self execution:@"check" of:instance.caseInstanceId engine:engine].tenantId, @"b");
	XCTAssertEqualObjects([[[engine.taskService tasksForCaseInstance:instance.caseInstanceId] firstObject] tenantId], @"b");
	XCTAssertEqualObjects([engine.historyService historicCaseInstanceWithId:instance.caseInstanceId].tenantId, @"b");

	WFCaseDefinition *first = [engine.repositoryService caseDefinitionForKey:@"t" version:1 tenantId:@"a" error:&error];
	XCTAssertNotNil(first, @"%@", error);
	instance = [engine.caseService createCaseInstanceById:first.definitionId businessKey:nil variables:nil error:&error];
	XCTAssertEqualObjects(instance.tenantId, @"a", @"%@", error);
}

/* The case's variables: set, removed, read from any of its executions. */
/* A user event listener occurs when a case worker says so; a timer
 * event listener when its job runs, armed by what starts it. Sentries
 * wait for their occur; waiting holds no stage back, and a stage that
 * ends takes its listeners and their timers with it. */
- (void)testEventListeners
{
	NSError *error = nil;
	NSString *body = [@[
		WFCaseItem(@"go", nil, @"<cmmn:userEventListener id=\"$ID\"/>"),
		WFCaseItem(@"late", nil, @"<cmmn:timerEventListener id=\"$ID\"><cmmn:timerExpression>PT1H</cmmn:timerExpression>"
			@"<cmmn:planItemStartTrigger sourceRef=\"work\"><cmmn:standardEvent>start</cmmn:standardEvent>"
			@"</cmmn:planItemStartTrigger></cmmn:timerEventListener>"),
		WFCaseItem(@"work", @"<cmmn:entryCriterion sentryRef=\"afterGo\"/>", WFCaseHumanTask),
		WFCaseItem(@"remind", @"<cmmn:entryCriterion sentryRef=\"afterLate\"/>", WFCasePlainTask),
		WFCaseSentryOn(@"afterGo", @"go", @"occur", nil),
		WFCaseSentryOn(@"afterLate", @"late", @"occur", nil),
	] componentsJoinedByString:@""];
	WFProcessEngine *engine = [self caseEngine:@{ @"l.cmmn": WFCaseDocument(@"l", nil, body, nil) }];
	NSString *cid = [self createCase:@"l" variables:nil engine:engine].caseInstanceId;
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"go": WFCaseStateAvailable,
		@"late": WFCaseStateAvailable, @"work": WFCaseStateAvailable, @"remind": WFCaseStateAvailable }));
	WFCaseExecution *late = [self execution:@"late" of:cid engine:engine];
	XCTAssertEqualObjects(late.activityType, @"timerEventListener");
	XCTAssertEqualObjects([engine.managementService jobsForCaseExecution:late.caseExecutionId], @[],
		@"its timer waits for the work to start");

	/* Only a user event listener occurs when told. */
	XCTAssertFalse([engine.caseService occurCaseExecution:late.caseExecutionId error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"occurs when its timer fires"].location != NSNotFound,
		@"%@", error);
	XCTAssertFalse([engine.caseService occurCaseExecution:[self execution:@"work" of:cid engine:engine].caseExecutionId
	                                                error:&error]);
	XCTAssertEqual([error code], (NSInteger)WFErrorInvalidState);

	NSDate *before = [NSDate date];
	XCTAssertTrue([engine.caseService occurCaseExecution:[self execution:@"go" of:cid engine:engine].caseExecutionId
	                                               error:&error], @"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"late": WFCaseStateAvailable,
		@"work": WFCaseStateActive, @"remind": WFCaseStateAvailable }));
	NSArray *jobs = [engine.managementService jobsForCaseExecution:late.caseExecutionId];
	XCTAssertEqual([jobs count], (NSUInteger)1);
	WFJob *timer = [jobs firstObject];
	XCTAssertEqualObjects(timer.jobType, WFJobTypeCaseTimerName);
	XCTAssertEqualObjects(timer.activityId, @"late");
	XCTAssertEqualObjects(timer.caseExecutionId, late.caseExecutionId);
	XCTAssertNil(timer.processInstanceId);
	XCTAssertEqualWithAccuracy([timer.dueDate timeIntervalSinceDate:before], 3600.0, 60.0);

	XCTAssertTrue([engine.managementService executeJob:timer.jobId error:&error], @"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"work": WFCaseStateActive,
		@"remind": WFCaseStateActive }));
	XCTAssertTrue([engine.caseService completeCaseExecution:[self execution:@"remind" of:cid engine:engine].caseExecutionId
	                                              variables:nil error:&error], @"%@", error);
	[self completeCaseTaskOf:cid variables:nil engine:engine];
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
	XCTAssertEqualObjects([self caseHistory:cid engine:engine], (@[ @[ @"go", WFCaseStateCompleted ],
		@[ @"late", WFCaseStateCompleted ], @[ @"work", WFCaseStateCompleted ],
		@[ @"remind", WFCaseStateCompleted ] ]));

	/* The case ends: its listeners, waiting or with a timer, end too. */
	cid = [self createCase:@"l" variables:nil engine:engine].caseInstanceId;
	XCTAssertTrue([engine.caseService occurCaseExecution:[self execution:@"go" of:cid engine:engine].caseExecutionId
	                                               error:&error], @"%@", error);
	late = [self execution:@"late" of:cid engine:engine];
	XCTAssertEqual([[engine.managementService jobsForCaseExecution:late.caseExecutionId] count], (NSUInteger)1);
	XCTAssertTrue([engine.caseService terminateCaseExecution:cid error:&error], @"%@", error);
	XCTAssertEqualObjects([engine.managementService jobsForCaseExecution:late.caseExecutionId], @[]);
	XCTAssertTrue([[self caseHistory:cid engine:engine] containsObject:(@[ @"late", WFCaseStateTerminated ])]);

	/* A timer without a start is armed as the listener is created; one
	 * computed may give a date. A stage with only listeners left
	 * completes. */
	NSString *timed = [@[
		WFCaseItem(@"wait", nil, @"<cmmn:timerEventListener id=\"$ID\"><cmmn:timerExpression>${due}"
			@"</cmmn:timerExpression></cmmn:timerEventListener>"),
		WFCaseItem(@"open", nil, WFCasePlainTask),
	] componentsJoinedByString:@""];
	engine = [self caseEngine:@{ @"t.cmmn": WFCaseDocument(@"t", nil, timed, nil) }];
	cid = [self createCase:@"t" variables:@{ @"due": @"2031-05-01T09:00:00Z" } engine:engine].caseInstanceId;
	WFCaseExecution *wait = [self execution:@"wait" of:cid engine:engine];
	timer = [[engine.managementService jobsForCaseExecution:wait.caseExecutionId] firstObject];
	XCTAssertEqualObjects(timer.dueDate, [NSDate dateWithTimeIntervalSince1970:1935392400]);
	cid = [self createCase:@"t" variables:@{ @"due": @"P1D" } engine:engine].caseInstanceId;
	wait = [self execution:@"wait" of:cid engine:engine];
	timer = [[engine.managementService jobsForCaseExecution:wait.caseExecutionId] firstObject];
	XCTAssertEqualWithAccuracy([timer.dueDate timeIntervalSinceNow], 86400.0, 60.0);
	XCTAssertNil([engine.caseService createCaseInstanceByKey:@"t" businessKey:nil
	                                               variables:@{ @"due": @"whenever" } error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"not a duration, a date or a cycle"].location != NSNotFound,
		@"%@", error);
	XCTAssertTrue([engine.caseService completeCaseExecution:[self execution:@"open" of:cid engine:engine].caseExecutionId
	                                              variables:nil error:&error], @"%@", error);
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted,
		@"the listener held nothing back");
	XCTAssertEqualObjects([engine.managementService jobsForCaseExecution:wait.caseExecutionId], @[]);
	XCTAssertTrue([[self caseHistory:cid engine:engine] containsObject:(@[ @"wait", WFCaseStateTerminated ])]);
}

/* A case worker plans what a planning table offers while its rules
 * hold: into the stage, or through a human task into the task's stage.
 * What is not planned holds nothing back. */
- (void)testDiscretionaryItems
{
	NSError *error = nil;
	NSString *body = [@[
		WFCaseItem(@"review", nil, @"<cmmn:humanTask id=\"$ID\" camunda:assignee=\"ann\"><cmmn:planningTable id=\"rt\">"
			@"<cmmn:discretionaryItem id=\"expert\" definitionRef=\"def_expert\" applicabilityRuleRefs=\"big\"/>"
			@"<cmmn:applicabilityRule id=\"big\"><cmmn:condition>${amount &gt; 1000}</cmmn:condition>"
			@"</cmmn:applicabilityRule></cmmn:planningTable></cmmn:humanTask>"),
		@"<cmmn:humanTask id=\"def_expert\" camunda:assignee=\"bob\"/><cmmn:task id=\"def_note\"/>",
		(@"<cmmn:planningTable id=\"top\"><cmmn:discretionaryItem id=\"note\" definitionRef=\"def_note\">"
		 @"<cmmn:entryCriterion sentryRef=\"afterReview\"/></cmmn:discretionaryItem></cmmn:planningTable>"),
		WFCaseSentryOn(@"afterReview", @"review", @"complete", nil),
	] componentsJoinedByString:@""];
	WFProcessEngine *engine = [self caseEngine:@{ @"p.cmmn": WFCaseDocument(@"p", nil, body, nil) }];
	NSString *cid = [self createCase:@"p" variables:@{ @"amount": @500 } engine:engine].caseInstanceId;
	XCTAssertEqualObjects([self states:cid engine:engine], @{ @"review": WFCaseStateActive });
	XCTAssertEqualObjects([[engine.caseService discretionaryItemsOfCaseExecution:cid error:&error]
		valueForKey:@"planItemId"], @[ @"note" ], @"%@", error);
	NSString *review = [self execution:@"review" of:cid engine:engine].caseExecutionId;
	XCTAssertEqualObjects([engine.caseService discretionaryItemsOfCaseExecution:review error:&error], @[],
		@"its rule does not hold: %@", error);
	XCTAssertNil([engine.caseService planDiscretionaryItem:@"expert" inCaseExecution:review variables:nil error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"no discretionary item of review that applies now"]
		.location != NSNotFound, @"%@", error);

	/* Variables given with the planning count. */
	WFCaseExecution *expert = [engine.caseService planDiscretionaryItem:@"expert" inCaseExecution:review
	                                                          variables:@{ @"amount": @5000 } error:&error];
	XCTAssertNotNil(expert, @"%@", error);
	XCTAssertEqualObjects(expert.activityType, @"humanTask");
	XCTAssertEqualObjects(expert.parentId, cid, @"into the human task's stage");
	XCTAssertEqualObjects(expert.state, WFCaseStateActive);
	XCTAssertEqualObjects([[engine.taskService tasksForAssignee:@"bob"] valueForKey:@"caseExecutionId"],
		@[ expert.caseExecutionId ]);
	WFCaseExecution *note = [engine.caseService planDiscretionaryItem:@"note" inCaseExecution:cid variables:nil
	                                                            error:&error];
	XCTAssertEqualObjects(note.state, WFCaseStateAvailable, @"%@: it waits for the review", error);

	/* Only a stage or a human task has items to plan. */
	XCTAssertNil([engine.caseService discretionaryItemsOfCaseExecution:note.caseExecutionId error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"planned in a stage or through a human task"]
		.location != NSNotFound, @"%@", error);

	for (WFWorkItem *task in [engine.taskService tasksForCaseInstance:cid]) {
		XCTAssertTrue([engine.taskService completeTask:task.taskId variables:nil error:&error], @"%@", error);
	}
	XCTAssertEqualObjects([self states:cid engine:engine], @{ @"note": WFCaseStateActive });
	XCTAssertTrue([engine.caseService completeCaseExecution:note.caseExecutionId variables:nil error:&error],
		@"%@", error);
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
	XCTAssertNil([engine.caseService discretionaryItemsOfCaseExecution:cid error:&error], @"a completed case plans nothing");

	/* What is never planned holds nothing back. */
	cid = [self createCase:@"p" variables:@{ @"amount": @500 } engine:engine].caseInstanceId;
	[self completeCaseTaskOf:cid variables:nil engine:engine];
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
}

/* A case file item is the case variable of its name: its on parts wait
 * for the variable's creation, update (replace too) or deletion. */
- (void)testCaseFileItems
{
	NSError *error = nil;
	NSString *body = [@[
		WFCaseItem(@"file", @"<cmmn:entryCriterion sentryRef=\"created\"/>", WFCasePlainTask),
		WFCaseItem(@"watch", @"<cmmn:exitCriterion sentryRef=\"replaced\"/>", WFCasePlainTask),
		WFCaseItem(@"gone", @"<cmmn:entryCriterion sentryRef=\"deleted\"/>", @"<cmmn:milestone id=\"$ID\"/>"),
		(@"<cmmn:sentry id=\"created\"><cmmn:caseFileItemOnPart sourceRef=\"CFI_doc\">"
		 @"<cmmn:standardEvent>create</cmmn:standardEvent></cmmn:caseFileItemOnPart></cmmn:sentry>"
		 @"<cmmn:sentry id=\"replaced\"><cmmn:caseFileItemOnPart sourceRef=\"CFI_doc\">"
		 @"<cmmn:standardEvent>replace</cmmn:standardEvent></cmmn:caseFileItemOnPart></cmmn:sentry>"
		 @"<cmmn:sentry id=\"deleted\"><cmmn:caseFileItemOnPart sourceRef=\"CFI_doc\">"
		 @"<cmmn:standardEvent>delete</cmmn:standardEvent></cmmn:caseFileItemOnPart></cmmn:sentry>"),
	] componentsJoinedByString:@""];
	WFProcessEngine *engine = [self caseEngine:@{ @"f.cmmn": WFCaseDocumentWithFile(@"f",
		@"<cmmn:caseFileItem id=\"CFI_doc\" name=\"document\"/>", body) }];
	NSString *cid = [self createCase:@"f" variables:nil engine:engine].caseInstanceId;
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"file": WFCaseStateAvailable,
		@"watch": WFCaseStateActive, @"gone": WFCaseStateAvailable }));
	XCTAssertTrue([engine.caseService setVariables:@{ @"document": @"draft" } ofCaseExecution:cid error:&error],
		@"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"file": WFCaseStateActive,
		@"watch": WFCaseStateActive, @"gone": WFCaseStateAvailable }));
	XCTAssertTrue([engine.caseService setVariables:@{ @"document": @"final" } ofCaseExecution:cid error:&error],
		@"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"file": WFCaseStateActive,
		@"gone": WFCaseStateAvailable }));
	XCTAssertTrue([engine.caseService removeVariables:@[ @"document" ] ofCaseExecution:cid error:&error], @"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], @{ @"file": WFCaseStateActive });

	/* Given as the case is created, it is there before the plan items
	 * that would wait for it, as a variable on part's is. */
	cid = [self createCase:@"f" variables:@{ @"document": @"scan" } engine:engine].caseInstanceId;
	XCTAssertEqualObjects([[self states:cid engine:engine] objectForKey:@"file"], WFCaseStateAvailable);
}

/* A case file item's child created or deleted is its parent's addChild
 * or removeChild; an item that another references (targetRefs) created
 * or deleted, the referencing item's addReference or removeReference --
 * while that item is there. */
- (void)testCaseFileChildrenAndReferences
{
	NSError *error = nil;
	NSString *(^on)(NSString *, NSString *, NSString *) = ^NSString *(NSString *sentry, NSString *item, NSString *event) {
		return [NSString stringWithFormat:@"<cmmn:sentry id=\"%@\"><cmmn:caseFileItemOnPart sourceRef=\"%@\">"
			@"<cmmn:standardEvent>%@</cmmn:standardEvent></cmmn:caseFileItemOnPart></cmmn:sentry>", sentry, item, event];
	};
	NSString *body = [@[
		WFCaseItem(@"paged", @"<cmmn:entryCriterion sentryRef=\"added\"/>", @"<cmmn:milestone id=\"$ID\"/>"),
		WFCaseItem(@"unpaged", @"<cmmn:entryCriterion sentryRef=\"removed\"/>", @"<cmmn:milestone id=\"$ID\"/>"),
		WFCaseItem(@"linked", @"<cmmn:entryCriterion sentryRef=\"referenced\"/>", @"<cmmn:milestone id=\"$ID\"/>"),
		WFCaseItem(@"unlinked", @"<cmmn:entryCriterion sentryRef=\"unreferenced\"/>", @"<cmmn:milestone id=\"$ID\"/>"),
		on(@"added", @"CFI_folder", @"addChild"), on(@"removed", @"CFI_folder", @"removeChild"),
		on(@"referenced", @"CFI_index", @"addReference"), on(@"unreferenced", @"CFI_index", @"removeReference"),
	] componentsJoinedByString:@""];
	WFProcessEngine *engine = [self caseEngine:@{ @"f.cmmn": WFCaseDocumentWithFile(@"f",
		@"<cmmn:caseFileItem id=\"CFI_folder\" name=\"folder\"><cmmn:children>"
		 @"<cmmn:caseFileItem id=\"CFI_page\" name=\"page\"/></cmmn:children></cmmn:caseFileItem>"
		 @"<cmmn:caseFileItem id=\"CFI_index\" name=\"index\" targetRefs=\"CFI_page\"/>", body) }];
	NSString *cid = [self createCase:@"f" variables:nil engine:engine].caseInstanceId;
	NSDictionary *waiting = @{ @"paged": WFCaseStateAvailable, @"unpaged": WFCaseStateAvailable,
		@"linked": WFCaseStateAvailable, @"unlinked": WFCaseStateAvailable };
	XCTAssertEqualObjects([self states:cid engine:engine], waiting);
	XCTAssertTrue([engine.caseService setVariables:@{ @"page": @1 } ofCaseExecution:cid error:&error], @"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], waiting, @"no folder, no index: nothing to add it to");
	XCTAssertTrue([engine.caseService removeVariables:@[ @"page" ] ofCaseExecution:cid error:&error], @"%@", error);

	XCTAssertTrue([engine.caseService setVariables:(@{ @"folder": @"f", @"index": @"i" }) ofCaseExecution:cid
	                                         error:&error], @"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], waiting, @"neither is a child or referenced");
	XCTAssertTrue([engine.caseService setVariables:@{ @"page": @1 } ofCaseExecution:cid error:&error], @"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"unpaged": WFCaseStateAvailable,
		@"unlinked": WFCaseStateAvailable }));
	XCTAssertTrue([engine.caseService setVariables:@{ @"page": @2 } ofCaseExecution:cid error:&error], @"%@", error);
	XCTAssertEqual([[self states:cid engine:engine] count], (NSUInteger)2, @"an update adds nothing");
	XCTAssertTrue([engine.caseService removeVariables:@[ @"page" ] ofCaseExecution:cid error:&error], @"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], @{});
}

/* Case roles: a user event listener occurs, and a discretionary item is
 * planned, only for an identity holding a role they are authorized for;
 * a trusted caller (no identity) may. A human task's performer's holders
 * are its candidates. */
- (void)testCaseRoles
{
	NSError *error = nil;
	NSString *xml =
		@"<cmmn:definitions xmlns:cmmn=\"http://www.omg.org/spec/CMMN/20151109/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/cmmn\" id=\"d\" targetNamespace=\"t\">"
		 @"<cmmn:case id=\"r\"><cmmn:casePlanModel id=\"plan\">"
		 @"<cmmn:planItem id=\"go\" definitionRef=\"def_go\"/>"
		 @"<cmmn:planItem id=\"check\" definitionRef=\"def_check\"/>"
		 @"<cmmn:planningTable id=\"pt\" authorizedRoleRefs=\"clerk head\">"
		 @"<cmmn:discretionaryItem id=\"note\" definitionRef=\"def_note\" authorizedRoleRefs=\"head\"/>"
		 @"<cmmn:discretionaryItem id=\"call\" definitionRef=\"def_call\"/></cmmn:planningTable>"
		 @"<cmmn:userEventListener id=\"def_go\" authorizedRoleRefs=\"head\"/>"
		 @"<cmmn:humanTask id=\"def_check\" performerRef=\"clerk\" camunda:candidateGroups=\"audit\"/>"
		 @"<cmmn:task id=\"def_note\"/><cmmn:task id=\"def_call\"/>"
		 @"</cmmn:casePlanModel><cmmn:caseRoles id=\"roles\"><cmmn:role id=\"clerk\" name=\"clerks\"/>"
		 @"<cmmn:role id=\"head\" name=\"dept:head\"/></cmmn:caseRoles></cmmn:case></cmmn:definitions>";
	WFProcessEngine *engine = [self caseEngine:@{ @"r.cmmn": [xml dataUsingEncoding:NSUTF8StringEncoding] }];
	NSString *cid = [self createCase:@"r" variables:nil engine:engine].caseInstanceId;
	WFIdentity *clerk = [WFIdentity identityWithUserId:@"ann" groups:@[ @"clerks" ] claims:nil];
	WFIdentity *head = [WFIdentity identityWithUserId:@"bob" groups:nil claims:@{ @"dept": @[ @"head" ] }];
	WFIdentity *outsider = [WFIdentity identityWithUserId:@"cy" groups:@[ @"audit" ] claims:nil];

	NSString *go = [self execution:@"go" of:cid engine:engine].caseExecutionId;
	XCTAssertFalse([engine.caseService occurCaseExecution:go identity:clerk error:&error]);
	XCTAssertEqual([error code], (NSInteger)WFErrorNotAuthorized, @"%@", error);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"ann may not say go has occurred"].location != NSNotFound,
		@"%@", error);
	XCTAssertTrue([engine.caseService occurCaseExecution:go identity:head error:&error], @"%@", error);

	XCTAssertEqualObjects([[engine.caseService discretionaryItemsOfCaseExecution:cid identity:clerk error:&error]
		valueForKey:@"planItemId"], @[ @"call" ], @"%@", error);
	XCTAssertEqualObjects([[engine.caseService discretionaryItemsOfCaseExecution:cid identity:head error:&error]
		valueForKey:@"planItemId"], (@[ @"note", @"call" ]), @"%@", error);
	XCTAssertEqualObjects([engine.caseService discretionaryItemsOfCaseExecution:cid identity:outsider error:&error], @[]);
	XCTAssertEqualObjects([[engine.caseService discretionaryItemsOfCaseExecution:cid error:&error]
		valueForKey:@"planItemId"], (@[ @"note", @"call" ]), @"a trusted caller: %@", error);
	XCTAssertNil([engine.caseService planDiscretionaryItem:@"note" inCaseExecution:cid variables:nil identity:clerk
	                                                 error:&error]);
	XCTAssertEqual([error code], (NSInteger)WFErrorNotAuthorized, @"%@", error);
	XCTAssertNotNil([engine.caseService planDiscretionaryItem:@"note" inCaseExecution:cid variables:nil identity:head
	                                                    error:&error], @"%@", error);
	XCTAssertNotNil([engine.caseService planDiscretionaryItem:@"call" inCaseExecution:cid variables:nil identity:clerk
	                                                    error:&error], @"%@", error);

	WFWorkItem *task = [[engine.taskService tasksForCaseInstance:cid] firstObject];
	XCTAssertEqualObjects([NSSet setWithArray:task.candidateGroups], ([NSSet setWithObjects:@"audit", @"clerks", nil]));
	XCTAssertEqualObjects([[engine.taskService tasksForCandidateGroup:@"clerks"] valueForKey:@"taskId"], @[ task.taskId ]);
}

/* A discretionary plan fragment, planned: its plan items join the stage,
 * entered as their sentries say. */
- (void)testPlanFragments
{
	NSError *error = nil;
	NSString *body = [@[
		WFCaseItem(@"open", nil, WFCasePlainTask),
		@"<cmmn:planningTable id=\"pt\"><cmmn:discretionaryItem id=\"audit\" definitionRef=\"def_audit\"/>"
		 @"</cmmn:planningTable><cmmn:planFragment id=\"def_audit\">",
		WFCaseItem(@"collect", nil, WFCasePlainTask),
		WFCaseItem(@"sign", @"<cmmn:entryCriterion sentryRef=\"collected\"/>", WFCaseHumanTask),
		WFCaseSentryOn(@"collected", @"collect", @"complete", nil),
		@"</cmmn:planFragment>",
	] componentsJoinedByString:@""];
	WFProcessEngine *engine = [self caseEngine:@{ @"a.cmmn": WFCaseDocument(@"a", nil, body, nil) }];
	NSString *cid = [self createCase:@"a" variables:nil engine:engine].caseInstanceId;
	XCTAssertEqualObjects([self states:cid engine:engine], @{ @"open": WFCaseStateActive });
	WFCaseExecution *stage = [engine.caseService planDiscretionaryItem:@"audit" inCaseExecution:cid variables:nil
	                                                              error:&error];
	XCTAssertEqualObjects(stage.caseExecutionId, cid, @"a fragment has no execution: %@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"open": WFCaseStateActive,
		@"collect": WFCaseStateActive, @"sign": WFCaseStateAvailable }));
	XCTAssertEqualObjects([self execution:@"sign" of:cid engine:engine].parentId, cid);
	XCTAssertTrue([engine.caseService completeCaseExecution:[self execution:@"collect" of:cid engine:engine].caseExecutionId
	                                              variables:nil error:&error], @"%@", error);
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"open": WFCaseStateActive,
		@"sign": WFCaseStateActive }));
	XCTAssertTrue([engine.caseService completeCaseExecution:[self execution:@"open" of:cid engine:engine].caseExecutionId
	                                              variables:nil error:&error], @"%@", error);
	[self completeCaseTaskOf:cid variables:nil engine:engine];
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
}

/* A timer event listener with a cycle occurs at each repetition, waiting
 * on between them, and is done after the last. */
- (void)testTimerCycles
{
	NSError *error = nil;
	NSString *body = [@[
		WFCaseItem(@"tick", nil, @"<cmmn:timerEventListener id=\"$ID\"><cmmn:timerExpression>R3/PT1H"
			@"</cmmn:timerExpression></cmmn:timerEventListener>"),
		WFCaseItem(@"remind", @"<cmmn:entryCriterion sentryRef=\"ticked\"/><cmmn:itemControl><cmmn:repetitionRule/>"
			@"</cmmn:itemControl>", WFCasePlainTask),
		WFCaseSentryOn(@"ticked", @"tick", @"occur", nil),
	] componentsJoinedByString:@""];
	WFProcessEngine *engine = [self caseEngine:@{ @"c.cmmn": WFCaseDocument(@"c", nil, body, nil) }];
	NSString *cid = [self createCase:@"c" variables:nil engine:engine].caseInstanceId;
	NSString *tick = [self execution:@"tick" of:cid engine:engine].caseExecutionId;
	NSDate *previous = nil;
	for (NSUInteger firing = 1; firing <= 3; firing++) {
		NSArray *jobs = [engine.managementService jobsForCaseExecution:tick];
		XCTAssertEqual([jobs count], (NSUInteger)1, @"firing %lu", (unsigned long)firing);
		WFJob *timer = [jobs firstObject];
		if (previous != nil) {
			XCTAssertEqualWithAccuracy([timer.dueDate timeIntervalSinceDate:previous], 3600.0, 1.0);
		}
		previous = timer.dueDate;
		XCTAssertTrue([engine.managementService executeJob:timer.jobId error:&error], @"%@", error);
		NSUInteger active = 0;
		for (WFCaseExecution *execution in [engine.caseService caseExecutionsOfCaseInstance:cid]) {
			active += [execution.activityId isEqualToString:@"remind"] && execution.isActive ? 1 : 0;
		}
		XCTAssertEqual(active, firing, @"each firing is an occur");
		XCTAssertEqualObjects([[self states:cid engine:engine] objectForKey:@"tick"],
			firing < 3 ? WFCaseStateAvailable : nil);
	}
	XCTAssertEqualObjects([engine.managementService jobsForCaseExecution:tick], @[]);
	XCTAssertTrue([[self caseHistory:cid engine:engine] containsObject:(@[ @"tick", WFCaseStateCompleted ])]);

	/* An unbounded cycle fires for as long as its stage runs. */
	NSString *forever = WFCaseItem(@"tick", nil, @"<cmmn:timerEventListener id=\"$ID\"><cmmn:timerExpression>"
		@"R/PT1M</cmmn:timerExpression></cmmn:timerEventListener>");
	engine = [self caseEngine:@{ @"u.cmmn": WFCaseDocument(@"u", nil, [forever stringByAppendingString:
		WFCaseItem(@"open", nil, WFCasePlainTask)], nil) }];
	cid = [self createCase:@"u" variables:nil engine:engine].caseInstanceId;
	tick = [self execution:@"tick" of:cid engine:engine].caseExecutionId;
	for (NSUInteger firing = 0; firing < 5; firing++) {
		WFJob *timer = [[engine.managementService jobsForCaseExecution:tick] firstObject];
		XCTAssertTrue([engine.managementService executeJob:timer.jobId error:&error], @"%@", error);
	}
	XCTAssertEqual([[engine.managementService jobsForCaseExecution:tick] count], (NSUInteger)1);
	XCTAssertTrue([engine.caseService completeCaseExecution:[self execution:@"open" of:cid engine:engine].caseExecutionId
	                                              variables:nil error:&error], @"%@", error);
	XCTAssertEqualObjects([self caseState:cid engine:engine], WFCaseStateCompleted);
	XCTAssertEqualObjects([engine.managementService jobsForCaseExecution:tick], @[], @"its timer went with it");
}

- (void)testCaseVariables
{
	NSError *error = nil;
	WFProcessEngine *engine = [self caseEngine:@{ @"v.cmmn": WFCaseDocument(@"v", nil,
		WFCaseItem(@"check", nil, WFCaseHumanTask), nil) }];
	NSString *cid = [self createCase:@"v" variables:@{ @"a": @1, @"b": @"two" } engine:engine].caseInstanceId;
	NSString *check = [self execution:@"check" of:cid engine:engine].caseExecutionId;
	XCTAssertTrue([engine.caseService setVariables:(@{ @"c": @[ @1, @2 ] }) ofCaseExecution:check error:&error], @"%@", error);
	XCTAssertTrue([engine.caseService removeVariables:(@[ @"a", @"nothing" ]) ofCaseExecution:cid error:&error], @"%@", error);
	XCTAssertEqualObjects([engine.caseService variablesOfCaseExecution:check error:&error],
		(@{ @"b": @"two", @"c": @[ @1, @2 ] }), @"%@", error);
	XCTAssertFalse([engine.caseService setVariables:@{ @"d": [NSObject new] } ofCaseExecution:cid error:&error]);
	XCTAssertNil([engine.caseService variablesOfCaseExecution:@"nobody" error:&error]);
	XCTAssertEqual([error code], (NSInteger)WFErrorUnknownElement);
	XCTAssertFalse([engine.caseService completeCaseExecution:[cid stringByAppendingString:@"x"] variables:nil
	                                                   error:&error]);
}

/* A case survives the engine: reopened, it carries on where it was. */
- (void)testACaseCarriesOnInAReopenedStore
{
	NSError *error = nil;
	NSURL *url = [self temporaryStoreURL];
	if (url == nil) {
		return;
	}
	NSString *cid = nil;
	@autoreleasepool {
		WFProcessEngine *engine = [self durableEngineAtURL:url handler:nil];
		NSString *body = [@[ WFCaseItem(@"one", nil, WFCaseHumanTask),
			WFCaseItem(@"two", @"<cmmn:entryCriterion sentryRef=\"s\"/>", WFCaseHumanTask),
			WFCaseSentryOn(@"s", @"one", @"complete", nil) ] componentsJoinedByString:@""];
		NSDictionary *resources = @{ @"c.cmmn": WFCaseDocument(@"c", nil, body, nil) };
		XCTAssertNotNil([engine.repositoryService deployResources:resources name:@"c" filterDuplicates:NO
		                                                    error:&error], @"%@", error);
		cid = [self createCase:@"c" variables:nil engine:engine].caseInstanceId;
		[engine close];
	}
	WFProcessEngine *engine = [self durableEngineAtURL:url handler:nil];
	XCTAssertEqualObjects([self states:cid engine:engine], (@{ @"one": WFCaseStateActive,
		@"two": WFCaseStateAvailable }));
	[self completeCaseTaskOf:cid variables:nil engine:engine];
	XCTAssertEqualObjects([self states:cid engine:engine], @{ @"two": WFCaseStateActive });
	[engine close];
}
