/* Included into a class of each backend's suite: see WFTestCase.h. */

/* start -> work (made multi-instance by loop) -> after (a user task) -> end.
 * kind: "service" (topic work), "user", or "subprocess" (a service task
 * inside, topic step). */
- (WFProcessDefinition *)loop:(void (^)(WFDefinitionBuilder *b))loop kind:(NSString *)kind
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"loop"];
	[b addStart:@"start"];
	if ([kind isEqualToString:@"service"]) {
		[b addServiceTask:@"work" action:@"work"];
	} else if ([kind isEqualToString:@"user"]) {
		[b addUserTask:@"work" name:@"Work" assignee:@"ann"];
	} else {
		WFDefinitionBuilder *inner = [WFDefinitionBuilder process:@"work"];
		[[[inner addStart:@"s"] addServiceTask:@"step" action:@"step"] addEnd:@"e"];
		[[inner connect:@"s" to:@"step"] connect:@"step" to:@"e"];
		[b addSubProcess:@"work" name:@"Work" inner:[inner build:&error]];
	}
	[[b addUserTask:@"after" name:@"After" assignee:@"ann"] addEnd:@"end"];
	[[[b connect:@"start" to:@"work"] connect:@"work" to:@"after"] connect:@"after" to:@"end"];
	loop(b);
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

- (NSArray<WFExternalTask *> *)fetch:(NSString *)topic engine:(WFProcessEngine *)engine
{
	NSError *error = nil;
	NSArray *tasks = [engine.externalTaskService fetchAndLock:100 workerId:@"w"
	                                                   topics:@{ topic: @60 } error:&error];
	XCTAssertNotNil(tasks, @"%@", error);
	return [tasks sortedArrayUsingComparator:^NSComparisonResult(WFExternalTask *x, WFExternalTask *y) {
		return [[x.variables objectForKey:@"loopCounter"] compare:[y.variables objectForKey:@"loopCounter"]];
	}];
}

- (void)finish:(WFExternalTask *)task engine:(WFProcessEngine *)engine variables:(NSDictionary *)variables
{
	NSError *error = nil;
	XCTAssertTrue([engine.externalTaskService complete:task.externalTaskId workerId:@"w"
	                                          variables:variables error:&error], @"%@", error);
}

- (NSArray<WFHistoricActivityInstance *> *)history:(NSString *)pid
                                          activity:(NSString *)activityId
                                            engine:(WFProcessEngine *)engine
{
	NSMutableArray *rows = [NSMutableArray array];
	for (WFHistoricActivityInstance *row in
	     [engine.historyService historicActivityInstancesForProcessInstance:pid]) {
		if ([row.activityId isEqualToString:activityId]) {
			[rows addObject:row];
		}
	}
	return rows;
}

- (void)testParallelInstancesOverACollection
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstanceSequential:NO loopCardinality:nil collection:@"reviewers"
		              elementVariable:@"reviewer" completionCondition:nil forElement:@"work"];
	} kind:@"service"] engine:engine variables:@{ @"reviewers": @[ @"ann", @"bob", @"cy" ] }];

	NSArray *tasks = [self fetch:@"work" engine:engine];
	XCTAssertEqual([tasks count], (NSUInteger)3);
	NSArray *expected = @[ @"ann", @"bob", @"cy" ];
	for (NSUInteger i = 0; i < [tasks count]; i++) {
		NSDictionary *variables = [[tasks objectAtIndex:i] variables];
		XCTAssertEqualObjects([variables objectForKey:@"reviewer"], [expected objectAtIndex:i]);
		XCTAssertEqualObjects([variables objectForKey:@"loopCounter"], @(i));
		XCTAssertEqualObjects([variables objectForKey:@"nrOfInstances"], @3);
		XCTAssertEqualObjects([variables objectForKey:@"nrOfActiveInstances"], @3);
	}
	/* The instances' own variables stay theirs. */
	XCTAssertNil([[engine.runtimeService variablesForProcessInstance:pid error:NULL]
		objectForKey:@"reviewer"]);

	[self finish:[tasks objectAtIndex:0] engine:engine variables:@{ @"seen": @YES }];
	[self finish:[tasks objectAtIndex:1] engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"work" ]);
	[self finish:[tasks objectAtIndex:2] engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
	/* A new variable an instance sets lands on the process instance. */
	XCTAssertEqualObjects([[engine.runtimeService variablesForProcessInstance:pid error:NULL]
		objectForKey:@"seen"], @YES);

	NSArray *body = [self history:pid activity:@"work#multiInstanceBody" engine:engine];
	XCTAssertEqual([body count], (NSUInteger)1);
	XCTAssertEqualObjects([[body lastObject] activityType], @"multiInstanceBody");
	XCTAssertNotNil([[body lastObject] endTime]);
	XCTAssertEqual([[self history:pid activity:@"work" engine:engine] count], (NSUInteger)3);
	XCTAssertEqual([[self rows:@"WFExecution" engine:engine] count], (NSUInteger)1);
}

/* Instances finishing at once each count: the body's counters conflict,
 * and the caller retries, rather than one completion being lost. */
- (void)testInstancesFinishingAtOnceAreAllCounted
{
	NSError *error = nil;
	WFProcessEngine *engine = [self durableEngineAtURL:[self temporaryStoreURL] handler:nil];
	[self deploy:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstanceSequential:NO loopCardinality:@"4" collection:nil elementVariable:nil
		          completionCondition:nil forElement:@"work"];
	} kind:@"user"] engine:engine];
	for (int round = 0; round < 10; round++) {
		NSString *pid = [engine.runtimeService startProcessInstanceByKey:@"loop" variables:nil
		                                                           error:&error].processInstanceId;
		NSArray *tasks = [engine.taskService tasksForProcessInstance:pid];
		XCTAssertEqual([tasks count], (NSUInteger)4);
		dispatch_group_t group = dispatch_group_create();
		for (WFWorkItem *task in tasks) {
			/* In a pool of its own: see WFGatewayTests.inc. */
			dispatch_group_async(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{ @autoreleasepool {
				NSError *completeError = nil;
				while (![engine.taskService completeTask:task.taskId variables:nil error:&completeError]
				       && [completeError code] == WFErrorConflict) {
				}
			}});
		}
		dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
		WFDispatchRelease(group);
		XCTAssertEqualObjects([[engine.taskService tasksForProcessInstance:pid]
			valueForKey:@"taskDefinitionKey"], @[ @"after" ], @"round %d", round);
	}
}

- (void)testSequentialInstancesOneAfterAnother
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstanceSequential:YES loopCardinality:@"n + 1" collection:nil
		              elementVariable:nil completionCondition:nil forElement:@"work"];
	} kind:@"service"] engine:engine variables:@{ @"n": @2 }];
	for (NSUInteger i = 0; i < 3; i++) {
		NSArray *tasks = [self fetch:@"work" engine:engine];
		XCTAssertEqual([tasks count], (NSUInteger)1, @"round %lu", (unsigned long)i);
		NSDictionary *variables = [[tasks lastObject] variables];
		XCTAssertEqualObjects([variables objectForKey:@"loopCounter"], @(i));
		XCTAssertEqualObjects([variables objectForKey:@"nrOfCompletedInstances"], @(i));
		XCTAssertEqualObjects([variables objectForKey:@"nrOfActiveInstances"], @1);
		[self finish:[tasks lastObject] engine:engine variables:nil];
	}
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
}

- (void)testCompletionConditionCancelsTheRest
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstanceSequential:NO loopCardinality:@"4" collection:nil elementVariable:nil
		          completionCondition:@"nrOfCompletedInstances / nrOfInstances >= 0.5"
		                   forElement:@"work"];
	} kind:@"user"] engine:engine variables:nil];
	NSArray *tasks = [engine.taskService tasksForProcessInstance:pid];
	XCTAssertEqual([tasks count], (NSUInteger)4);
	NSError *error = nil;
	XCTAssertTrue([engine.taskService completeTask:[[tasks objectAtIndex:0] taskId] variables:nil error:&error],
		@"%@", error);
	XCTAssertEqual([[engine.taskService tasksForProcessInstance:pid] count], (NSUInteger)3);
	XCTAssertTrue([engine.taskService completeTask:[[tasks objectAtIndex:1] taskId] variables:nil error:&error],
		@"%@", error);
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
	NSUInteger deleted = 0;
	for (WFHistoricTaskInstance *task in [engine.historyService historicTaskInstancesForProcessInstance:pid]) {
		deleted += [task.deleteReason isEqualToString:WFTaskDeleteReasonDeleted];
	}
	XCTAssertEqual(deleted, (NSUInteger)2);
}

- (void)testNoInstancesPassesStraightThrough
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstanceSequential:NO loopCardinality:nil collection:@"items"
		              elementVariable:@"item" completionCondition:nil forElement:@"work"];
	} kind:@"service"] engine:engine variables:@{ @"items": @[] }];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
	XCTAssertEqual([[self history:pid activity:@"work#multiInstanceBody" engine:engine] count],
		(NSUInteger)1);
	XCTAssertEqual([[self history:pid activity:@"work" engine:engine] count], (NSUInteger)0);
}

- (void)testATimerOnTheActivityCancelsEveryInstance
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstanceSequential:NO loopCardinality:@"3" collection:nil elementVariable:nil
		          completionCondition:nil forElement:@"work"];
		[b addBoundaryTimer:@"late" onTask:@"work" duration:3600 interrupting:YES];
		[b connect:@"late" to:@"after"];
	} kind:@"user"] engine:engine variables:nil];
	XCTAssertEqual([[engine.taskService tasksForProcessInstance:pid] count], (NSUInteger)3);
	NSArray *jobs = [engine.managementService jobsForProcessInstance:pid];
	/* One timer, on the body, not one per instance. */
	XCTAssertEqual([jobs count], (NSUInteger)1);
	XCTAssertTrue([engine.managementService executeJob:[[jobs lastObject] jobId] error:&error], @"%@", error);
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
	XCTAssertEqual([[engine.taskService tasksForProcessInstance:pid] count], (NSUInteger)1);
	XCTAssertTrue([[[self history:pid activity:@"work#multiInstanceBody" engine:engine] lastObject] isCanceled]);
}

- (void)testAnErrorFromOneInstanceIsCaughtOnTheActivity
{
	WFMapHandler *h = [[WFMapHandler alloc] init];
	[h.bpmnErrors setObject:@"STOP" forKey:@"work"];
	WFProcessEngine *engine = [self engineWithHandler:h];
	NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstanceSequential:NO loopCardinality:@"2" collection:nil elementVariable:nil
		          completionCondition:nil forElement:@"work"];
		[[b addUserTask:@"handle" name:@"Handle" assignee:@"ann"] addEnd:@"handled"];
		[b addBoundaryError:@"stopped" onTask:@"work" errorRef:@"STOP" interrupting:YES];
		[[b connect:@"stopped" to:@"handle"] connect:@"handle" to:@"handled"];
	} kind:@"service"] engine:engine variables:nil];
	XCTAssertTrue([self waitForActive:@"handle" in:pid engine:engine]);
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"handle" ]);
	XCTAssertEqual([[self rows:@"WFExternalTask" engine:engine] count], (NSUInteger)0);
}

- (void)testMultiInstanceSubprocess
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstanceSequential:NO loopCardinality:nil collection:@"[\"a\", \"b\"]"
		              elementVariable:@"part" completionCondition:nil forElement:@"work"];
	} kind:@"subprocess"] engine:engine variables:nil];
	NSArray *steps = [self fetch:@"step" engine:engine];
	XCTAssertEqual([steps count], (NSUInteger)2);
	XCTAssertEqualObjects([[[steps objectAtIndex:0] variables] objectForKey:@"part"], @"a");
	XCTAssertEqualObjects([[[steps objectAtIndex:1] variables] objectForKey:@"part"], @"b");
	for (WFExternalTask *step in steps) {
		[self finish:step engine:engine variables:nil];
	}
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
}

- (void)testMultiInstanceCallActivity
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	WFDefinitionBuilder *c = [WFDefinitionBuilder process:@"child"];
	[[[c addStart:@"s"] addUserTask:@"check" name:@"Check" assignee:@"ann"] addEnd:@"e"];
	[[c connect:@"s" to:@"check"] connect:@"check" to:@"e"];
	[self deploy:[c build:&error] engine:engine];
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"parent"];
	[[[[b addStart:@"start"] addCallActivity:@"call" calledElement:@"child"]
		addUserTask:@"after" name:@"After" assignee:@"ann"] addEnd:@"end"];
	[[[b connect:@"start" to:@"call"] connect:@"call" to:@"after"] connect:@"after" to:@"end"];
	[b addInput:[WFVariableMapping mappingFrom:@"order" to:@"order"] forElement:@"call"];
	[b setMultiInstanceSequential:NO loopCardinality:nil collection:@"orders"
	              elementVariable:@"order" completionCondition:nil forElement:@"call"];
	NSString *pid = [self run:[b build:&error] engine:engine variables:@{ @"orders": @[ @"o1", @"o2" ] }];
	NSArray *children = [engine.runtimeService subProcessInstancesOf:pid error:NULL];
	XCTAssertEqual([children count], (NSUInteger)2);
	NSMutableSet *orders = [NSMutableSet set];
	for (WFProcessInstance *child in children) {
		[orders addObject:[[engine.runtimeService variablesForProcessInstance:child.processInstanceId
		                                                                error:NULL] objectForKey:@"order"]];
	}
	XCTAssertEqualObjects(orders, ([NSSet setWithObjects:@"o1", @"o2", nil]));
	for (WFProcessInstance *child in children) {
		[self complete:@"check" of:child.processInstanceId engine:engine variables:nil];
	}
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
}

- (void)testACollectionThatIsNotAListFailsTheStart
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	[self deploy:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstanceSequential:NO loopCardinality:nil collection:@"items"
		              elementVariable:@"item" completionCondition:nil forElement:@"work"];
	} kind:@"service"] engine:engine];
	XCTAssertNil([engine.runtimeService startProcessInstanceByKey:@"loop"
		variables:@{ @"items": @"not a list" } error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"not a list"].location != NSNotFound,
		@"%@", error);
	XCTAssertEqual([[self rows:@"WFExecution" engine:engine] count], (NSUInteger)0);
}

- (void)testTheBuilderRefusesALoopWithoutACount
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"p"];
	[[[b addStart:@"s"] addUserTask:@"t" name:@"T" assignee:nil] addEnd:@"e"];
	[[b connect:@"s" to:@"t"] connect:@"t" to:@"e"];
	[b setMultiInstanceSequential:NO loopCardinality:nil collection:nil elementVariable:nil
	          completionCondition:nil forElement:@"t"];
	XCTAssertNil([b build:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"cardinality or a collection"].location
		!= NSNotFound, @"%@", error);
}

static NSString *
WFLoopDocument(NSString *loop)
{
	return [NSString stringWithFormat:
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/bpmn\" "
		 @"xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" id=\"d\">"
		 @"<bpmn:process id=\"p\" isExecutable=\"true\">"
		 @"<bpmn:startEvent id=\"s\"/>"
		 @"<bpmn:userTask id=\"review\">%@</bpmn:userTask>"
		 @"<bpmn:endEvent id=\"e\"/>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"review\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"review\" targetRef=\"e\"/>"
		 @"</bpmn:process></bpmn:definitions>", loop];
}

- (void)testReadsCamundaModelerLoops
{
	NSError *error = nil;
	NSString *xml = WFLoopDocument(
		@"<bpmn:multiInstanceLoopCharacteristics isSequential=\"true\" "
		 @"camunda:collection=\"${reviewers}\" camunda:elementVariable=\"reviewer\">"
		 @"<bpmn:completionCondition xsi:type=\"bpmn:tFormalExpression\">${approved == false}"
		 @"</bpmn:completionCondition></bpmn:multiInstanceLoopCharacteristics>");
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:xml error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	WFMultiInstance *loop = [[definition nodeWithId:@"review"] multiInstance];
	XCTAssertTrue(loop.isSequential);
	XCTAssertEqualObjects([loop.collection expressionString], @"reviewers");
	XCTAssertEqualObjects(loop.elementVariable, @"reviewer");
	XCTAssertEqualObjects([loop.completionCondition expressionString], @"approved = false");

	NSDictionary *refused = @{
		@"<bpmn:multiInstanceLoopCharacteristics><bpmn:loopCardinality>3</bpmn:loopCardinality>"
		 @"<bpmn:complexBehaviorDefinition/></bpmn:multiInstanceLoopCharacteristics>": @"is for behavior=\"Complex\"",
		@"<bpmn:multiInstanceLoopCharacteristics behavior=\"Some\"><bpmn:loopCardinality>3</bpmn:loopCardinality>"
		 @"</bpmn:multiInstanceLoopCharacteristics>": @"not All, None, One or Complex",
		@"<bpmn:multiInstanceLoopCharacteristics behavior=\"Complex\"><bpmn:loopCardinality>3</bpmn:loopCardinality>"
		 @"<bpmn:complexBehaviorDefinition><bpmn:condition>true</bpmn:condition>"
		 @"<bpmn:event><bpmn:timerEventDefinition/></bpmn:event></bpmn:complexBehaviorDefinition>"
		 @"</bpmn:multiInstanceLoopCharacteristics>": @"throws a signal, message or escalation",
		@"<bpmn:multiInstanceLoopCharacteristics behavior=\"One\" oneBehaviorEventRef=\"nowhere\">"
		 @"<bpmn:loopCardinality>3</bpmn:loopCardinality></bpmn:multiInstanceLoopCharacteristics>":
			@"is not an event definition",
		@"<bpmn:multiInstanceLoopCharacteristics camunda:collection=\"a\">"
		 @"<bpmn:loopDataInputRef>b</bpmn:loopDataInputRef></bpmn:multiInstanceLoopCharacteristics>": @"not both",
		@"<bpmn:multiInstanceLoopCharacteristics><bpmn:loopCardinality>3</bpmn:loopCardinality>"
		 @"<bpmn:loopDataOutputRef>all</bpmn:loopDataOutputRef></bpmn:multiInstanceLoopCharacteristics>":
			@"output collection and an output element",
		@"<bpmn:standardLoopCharacteristics/>": @"never ends",
		@"<bpmn:standardLoopCharacteristics loopMaximum=\"-1\"/>": @"whole number",
		@"<bpmn:standardLoopCharacteristics loopMaximum=\"2\"/><bpmn:multiInstanceLoopCharacteristics>"
		 @"<bpmn:loopCardinality>3</bpmn:loopCardinality></bpmn:multiInstanceLoopCharacteristics>": @"one loop",
		@"<bpmn:multiInstanceLoopCharacteristics><bpmn:loopCardinality>3</bpmn:loopCardinality>"
		 @"<bpmn:completionCondition>${size(list) > 1}"
		 @"</bpmn:completionCondition></bpmn:multiInstanceLoopCharacteristics>": @"completion condition",
		@"<bpmn:multiInstanceLoopCharacteristics/>": @"cardinality or a collection",
	};
	for (NSString *loopXML in refused) {
		error = nil;
		XCTAssertNil([WFBpmnReader definitionFromXMLString:WFLoopDocument(loopXML) error:&error], @"%@", loopXML);
		XCTAssertTrue([[error localizedDescription] rangeOfString:[refused objectForKey:loopXML]].location
			!= NSNotFound, @"%@: %@", loopXML, error);
	}
	/* The usual Camunda 7 completion condition, and the same in FEEL. */
	for (NSString *condition in @[ @"${nrOfCompletedInstances/nrOfInstances >= 0.6}",
	                               @"nrOfCompletedInstances / nrOfInstances >= 0.6" ]) {
		xml = WFLoopDocument([NSString stringWithFormat:
			@"<bpmn:multiInstanceLoopCharacteristics><bpmn:loopCardinality>3</bpmn:loopCardinality>"
			 @"<bpmn:completionCondition>%@</bpmn:completionCondition>"
			 @"</bpmn:multiInstanceLoopCharacteristics>", condition]);
		WFProcessDefinition *read = [WFBpmnReader definitionFromXMLString:xml error:&error];
		XCTAssertNotNil(read, @"%@", error);
		XCTAssertEqualObjects([[[read nodeWithId:@"review"] multiInstance].completionCondition expressionString],
			@"nrOfCompletedInstances / nrOfInstances >= 0.6");
	}
}

static WFFeelExpression *
WFFeel(NSString *text)
{
	return [WFFeelExpression expressionWithString:text error:NULL];
}

/* The loop characteristics' asyncBefore and asyncAfter hold the body back:
 * a job starts its instances, and another takes the flows after the last. */
- (void)testTheLoopCharacteristicsAsyncIsTheBodys
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstance:[[WFMultiInstance alloc] initSequential:NO loopCardinality:WFFeel(@"2") collection:nil
			elementVariable:nil completionCondition:nil outputCollection:nil outputElement:nil
			asyncBefore:YES asyncAfter:YES exclusive:NO] forElement:@"work"];
	} kind:@"user"] engine:engine variables:nil];
	XCTAssertEqual([[engine.taskService tasksForProcessInstance:pid] count], (NSUInteger)0);
	WFJob *before = [[engine.managementService jobsForProcessInstance:pid] lastObject];
	XCTAssertEqualObjects(before.activityId, @"work");
	XCTAssertEqualObjects(before.jobType, WFJobTypeAsyncBeforeName);
	XCTAssertFalse(before.isExclusive, @"the loop characteristics' exclusive");
	XCTAssertTrue([engine.managementService executeJob:before.jobId error:&error], @"%@", error);

	NSArray *tasks = [engine.taskService tasksForProcessInstance:pid];
	XCTAssertEqual([tasks count], (NSUInteger)2, @"both instances at once");
	for (WFWorkItem *task in tasks) {
		XCTAssertTrue([engine.taskService completeTask:task.taskId variables:nil error:&error], @"%@", error);
	}
	XCTAssertEqual([[engine.taskService tasksForProcessInstance:pid] count], (NSUInteger)0, @"the flows wait for a job");
	XCTAssertNotNil([[[self history:pid activity:@"work#multiInstanceBody" engine:engine] lastObject] endTime]);
	WFJob *after = [[engine.managementService jobsForProcessInstance:pid] lastObject];
	XCTAssertEqualObjects(after.jobType, WFJobTypeAsyncAfterName);
	XCTAssertTrue([engine.managementService executeJob:after.jobId error:&error], @"%@", error);
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
}

/* Each instance's output element goes into the output collection at its
 * index, whatever order they finish in; the element stays each
 * instance's own. */
- (void)testAnOutputCollectionGathersEachInstancesValue
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstance:[[WFMultiInstance alloc] initSequential:NO loopCardinality:nil collection:WFFeel(@"reviewers")
			elementVariable:@"reviewer" completionCondition:nil outputCollection:@"verdicts" outputElement:@"verdict"
			asyncBefore:NO asyncAfter:NO exclusive:YES] forElement:@"work"];
	} kind:@"service"] engine:engine variables:@{ @"reviewers": @[ @"ann", @"bob", @"cy" ] }];
	NSArray *tasks = [self fetch:@"work" engine:engine];
	XCTAssertEqual([tasks count], (NSUInteger)3);
	for (WFExternalTask *task in [tasks reverseObjectEnumerator]) {
		[self finish:task engine:engine
		   variables:@{ @"verdict": [[task.variables objectForKey:@"reviewer"] uppercaseString] }];
	}
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
	NSDictionary *variables = [engine.runtimeService variablesForProcessInstance:pid error:NULL];
	XCTAssertEqualObjects([variables objectForKey:@"verdicts"], (@[ @"ANN", @"BOB", @"CY" ]));
	XCTAssertNil([variables objectForKey:@"verdict"], @"each instance's own");
}

/* Instances the completion condition cancels leave their slots null. */
- (void)testAnOutputCollectionKeepsNullForInstancesThatDidNotFinish
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstance:[[WFMultiInstance alloc] initSequential:NO loopCardinality:WFFeel(@"3") collection:nil
			elementVariable:nil completionCondition:WFFeel(@"nrOfCompletedInstances >= 1")
			outputCollection:@"results" outputElement:@"result" asyncBefore:NO asyncAfter:NO exclusive:YES]
		       forElement:@"work"];
	} kind:@"service"] engine:engine variables:nil];
	NSArray *tasks = [self fetch:@"work" engine:engine];
	XCTAssertEqual([tasks count], (NSUInteger)3);
	[self finish:[tasks objectAtIndex:1] engine:engine variables:@{ @"result": @42 }];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
	XCTAssertEqualObjects([[engine.runtimeService variablesForProcessInstance:pid error:NULL] objectForKey:@"results"],
		(@[ [NSNull null], @42, [NSNull null] ]));
}

/* BPMN's loopDataInputRef and inputDataItem are camunda:collection and
 * camunda:elementVariable; the output side and the body's async are read
 * and written. */
- (void)testReadsAndWritesLoopDataAndTheBodysAsync
{
	NSError *error = nil;
	NSString *xml = WFLoopDocument(
		@"<bpmn:multiInstanceLoopCharacteristics camunda:asyncBefore=\"true\" camunda:asyncAfter=\"true\" "
		 @"camunda:exclusive=\"false\"><bpmn:loopDataInputRef>reviewers</bpmn:loopDataInputRef>"
		 @"<bpmn:loopDataOutputRef>verdicts</bpmn:loopDataOutputRef><bpmn:inputDataItem id=\"reviewer\"/>"
		 @"<bpmn:outputDataItem name=\"verdict\"/></bpmn:multiInstanceLoopCharacteristics>");
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:xml error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	XCTAssertNotNil(written, @"%@", error);
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertNotNil(again, @"%@\n%@", error, written);
	for (WFProcessDefinition *each in @[ definition, again ]) {
		WFMultiInstance *loop = [[each nodeWithId:@"review"] multiInstance];
		XCTAssertEqualObjects([loop.collection expressionString], @"reviewers");
		XCTAssertEqualObjects(loop.elementVariable, @"reviewer");
		XCTAssertEqualObjects(loop.outputCollection, @"verdicts");
		XCTAssertEqualObjects(loop.outputElement, @"verdict");
		XCTAssertTrue(loop.isAsyncBefore);
		XCTAssertTrue(loop.isAsyncAfter);
		XCTAssertFalse(loop.isExclusive);
	}
}

#pragma mark Standard loops

/* Runs again while the condition holds, which sees what each run set. */
- (void)testAStandardLoopRunsWhileItsConditionHolds
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstance:[[WFStandardLoop alloc] initWithCondition:WFFeel(@"approved = false") testBefore:NO
			maximum:nil] forElement:@"work"];
	} kind:@"service"] engine:engine variables:@{ @"approved": @YES }];
	for (NSUInteger run = 0; run < 3; run++) {
		NSArray *tasks = [self fetch:@"work" engine:engine];
		XCTAssertEqual([tasks count], (NSUInteger)1, @"one run at a time");
		WFExternalTask *task = [tasks firstObject];
		XCTAssertEqualObjects([task.variables objectForKey:@"loopCounter"], @(run));
		XCTAssertEqualObjects([task.variables objectForKey:@"nrOfCompletedInstances"], @(run));
		[self finish:task engine:engine variables:@{ @"approved": run == 2 ? @YES : @NO }];
	}
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
	XCTAssertEqual([[self history:pid activity:@"work" engine:engine] count], (NSUInteger)3);
	XCTAssertEqual([[self history:pid activity:@"work#multiInstanceBody" engine:engine] count], (NSUInteger)1);
	XCTAssertNil([[engine.runtimeService variablesForProcessInstance:pid error:NULL] objectForKey:@"loopCounter"]);
}

/* testBefore asks before the first run too, so a loop may not run at
 * all; without it the first run always happens. */
- (void)testATestBeforeLoopMayNotRunAtAll
{
	for (NSNumber *before in @[ @YES, @NO ]) {
		WFProcessEngine *engine = [self engineWithHandler:nil];
		NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
			[b setMultiInstance:[[WFStandardLoop alloc] initWithCondition:WFFeel(@"more")
				testBefore:[before boolValue] maximum:nil] forElement:@"work"];
		} kind:@"service"] engine:engine variables:@{ @"more": @NO }];
		NSArray *tasks = [self fetch:@"work" engine:engine];
		XCTAssertEqual([tasks count], (NSUInteger)([before boolValue] ? 0 : 1), @"testBefore %@", before);
		for (WFExternalTask *task in tasks) {
			[self finish:task engine:engine variables:nil];
		}
		XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ], @"testBefore %@", before);
	}
}

/* The maximum stops it whatever the condition says, and a timer on the
 * activity cancels the run under way. */
- (void)testALoopMaximumAndABoundaryTimer
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstance:[[WFStandardLoop alloc] initWithCondition:WFFeel(@"true") testBefore:YES
			maximum:@2] forElement:@"work"];
	} kind:@"subprocess"] engine:engine variables:nil];
	for (NSUInteger run = 0; run < 2; run++) {
		NSArray *steps = [self fetch:@"step" engine:engine];
		XCTAssertEqual([steps count], (NSUInteger)1);
		[self finish:[steps firstObject] engine:engine variables:nil];
	}
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);

	engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	pid = [self run:[self loop:^(WFDefinitionBuilder *b) {
		[b setMultiInstance:[[WFStandardLoop alloc] initWithCondition:nil testBefore:NO maximum:@5]
		         forElement:@"work"];
		[b addBoundaryTimer:@"late" onTask:@"work" duration:3600 interrupting:YES];
		[b connect:@"late" to:@"after"];
	} kind:@"service"] engine:engine variables:nil];
	[self finish:[[self fetch:@"work" engine:engine] firstObject] engine:engine variables:nil];
	NSArray *jobs = [engine.managementService jobsForProcessInstance:pid];
	XCTAssertEqual([jobs count], (NSUInteger)1, @"the timer stays armed on the body between runs");
	NSError *error = nil;
	XCTAssertTrue([engine.managementService executeJob:[[jobs firstObject] jobId] error:&error], @"%@", error);
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
	XCTAssertEqual([[self fetch:@"work" engine:engine] count], (NSUInteger)0);
}

- (void)testReadsAndWritesStandardLoops
{
	NSError *error = nil;
	NSString *xml = WFLoopDocument(
		@"<bpmn:standardLoopCharacteristics testBefore=\"true\" loopMaximum=\"10\">"
		 @"<bpmn:loopCondition xsi:type=\"bpmn:tFormalExpression\">${!approved}</bpmn:loopCondition>"
		 @"</bpmn:standardLoopCharacteristics>");
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:xml error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	XCTAssertNotNil(written, @"%@", error);
	XCTAssertTrue([written rangeOfString:@"standardLoopCharacteristics"].location != NSNotFound, @"%@", written);
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertNotNil(again, @"%@\n%@", error, written);
	for (WFProcessDefinition *each in @[ definition, again ]) {
		WFStandardLoop *loop = (WFStandardLoop *)[[each nodeWithId:@"review"] multiInstance];
		XCTAssertTrue([loop isKindOfClass:[WFStandardLoop class]], @"%@", written);
		XCTAssertTrue(loop.isTestBefore);
		XCTAssertEqualObjects(loop.loopMaximum, @10);
		XCTAssertEqualObjects([loop.loopCondition expressionString], @"not(approved)", @"%@", written);
	}
}

/* A review in three parallel instances of an external task: its
 * behavior's escalation half, caught by a boundary event on the activity
 * that goes to notice without interrupting it or to early interrupting
 * it, and its message done. loop and boundary are put in. */
static NSString *
WFBehaviorDocument(NSString *loop, NSString *interrupting)
{
	return [NSString stringWithFormat:
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/bpmn\" id=\"d\">"
		 @"<bpmn:escalation id=\"E\" escalationCode=\"half\"/><bpmn:message id=\"M\" name=\"done\"/>"
		 @"<bpmn:escalationEventDefinition id=\"ED_half\" escalationRef=\"E\"/>"
		 @"<bpmn:process id=\"review\" isExecutable=\"true\">"
		 @"<bpmn:startEvent id=\"s\"/>"
		 @"<bpmn:serviceTask id=\"work\" camunda:type=\"external\" camunda:topic=\"work\">%@</bpmn:serviceTask>"
		 @"<bpmn:boundaryEvent id=\"b\" attachedToRef=\"work\" cancelActivity=\"%@\">"
		 @"<bpmn:escalationEventDefinition escalationRef=\"E\"/></bpmn:boundaryEvent>"
		 @"<bpmn:userTask id=\"notice\" camunda:assignee=\"ann\"/>"
		 @"<bpmn:userTask id=\"after\" camunda:assignee=\"ann\"/><bpmn:endEvent id=\"e\"/>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"work\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"work\" targetRef=\"after\"/>"
		 @"<bpmn:sequenceFlow id=\"f3\" sourceRef=\"after\" targetRef=\"e\"/>"
		 @"<bpmn:sequenceFlow id=\"f4\" sourceRef=\"b\" targetRef=\"notice\"/>"
		 @"<bpmn:endEvent id=\"e2\"/><bpmn:sequenceFlow id=\"f5\" sourceRef=\"notice\" targetRef=\"e2\"/>"
		 @"</bpmn:process></bpmn:definitions>", loop, interrupting];
}

static NSString * const WFComplexLoop =
	@"<bpmn:multiInstanceLoopCharacteristics behavior=\"Complex\">"
	 @"<bpmn:loopCardinality>3</bpmn:loopCardinality>"
	 @"<bpmn:complexBehaviorDefinition id=\"CB_half\">"
	 @"<bpmn:condition>nrOfCompletedInstances = 2</bpmn:condition>"
	 @"<bpmn:event id=\"half\"><bpmn:escalationEventDefinition escalationRef=\"E\"/></bpmn:event>"
	 @"</bpmn:complexBehaviorDefinition>"
	 @"<bpmn:complexBehaviorDefinition id=\"CB_done\">"
	 @"<bpmn:condition>true</bpmn:condition>"
	 @"<bpmn:event id=\"done\"><bpmn:messageEventDefinition messageRef=\"M\"/></bpmn:event>"
	 @"</bpmn:complexBehaviorDefinition></bpmn:multiInstanceLoopCharacteristics>";

- (WFProcessEngine *)deployBehavior:(NSString *)xml recorder:(WFMessageRecorder *)recorder
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.delegate = recorder;
	XCTAssertTrue([engine openWithError:&error], @"%@", error);
	XCTAssertNotNil([engine.repositoryService
		deployResources:@{ @"review.bpmn": [xml dataUsingEncoding:NSUTF8StringEncoding] }
		           name:@"review" filterDuplicates:NO error:&error], @"%@", error);
	return engine;
}

/* Each time an instance completes, the complex behaviors whose
 * conditions hold throw their events: the message every time, carrying
 * the counts, the escalation at the second, which the activity's
 * non-interrupting boundary event catches. */
- (void)testAComplexBehaviorThrowsItsEventsAsInstancesComplete
{
	NSError *error = nil;
	WFMessageRecorder *recorder = [[WFMessageRecorder alloc] init];
	WFProcessEngine *engine = [self deployBehavior:WFBehaviorDocument(WFComplexLoop, @"false") recorder:recorder];
	WFProcessInstance *instance = [engine.runtimeService startProcessInstanceByKey:@"review" variables:@{}
	                                                                          error:&error];
	XCTAssertNotNil(instance, @"%@", error);
	NSString *pid = instance.processInstanceId;
	NSArray *tasks = [self fetch:@"work" engine:engine];
	XCTAssertEqual([tasks count], (NSUInteger)3);
	[self finish:[tasks objectAtIndex:0] engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"work" ]);
	[self finish:[tasks objectAtIndex:2] engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], (@[ @"notice", @"work" ]));
	[self finish:[tasks objectAtIndex:1] engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], (@[ @"after", @"notice" ]));

	/* The delegate hears of each message on the callback queue. */
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5.0];
	while ([deadline timeIntervalSinceNow] > 0 && [[recorder messages] count] < 3) {
		[NSThread sleepForTimeInterval:0.02];
	}
	XCTAssertEqualObjects([recorder messages], (@[ @"done", @"done", @"done" ]));
	NSDictionary *second = [[recorder variables] objectAtIndex:1];
	XCTAssertEqualObjects(second, (@{ @"nrOfInstances": @3, @"nrOfActiveInstances": @1,
		@"nrOfCompletedInstances": @2, @"loopCounter": @2 }));
}

/* The one behavior's event goes with the first instance to complete:
 * an interrupting boundary event catches it, and the others are
 * canceled. */
- (void)testTheOneBehaviorThrowsOnceAndMayInterrupt
{
	NSError *error = nil;
	WFProcessEngine *engine = [self deployBehavior:WFBehaviorDocument(
		@"<bpmn:multiInstanceLoopCharacteristics behavior=\"One\" oneBehaviorEventRef=\"ED_half\">"
		 @"<bpmn:loopCardinality>3</bpmn:loopCardinality></bpmn:multiInstanceLoopCharacteristics>", @"true")
		recorder:nil];
	WFProcessInstance *instance = [engine.runtimeService startProcessInstanceByKey:@"review" variables:@{}
	                                                                          error:&error];
	XCTAssertNotNil(instance, @"%@", error);
	NSArray *tasks = [self fetch:@"work" engine:engine];
	XCTAssertEqual([tasks count], (NSUInteger)3);
	[self finish:[tasks objectAtIndex:1] engine:engine variables:nil];
	XCTAssertEqualObjects([self active:instance.processInstanceId engine:engine], @[ @"notice" ]);
	XCTAssertEqual([[self fetch:@"work" engine:engine] count], (NSUInteger)0);
}

- (void)testReadsAndWritesBehaviors
{
	NSError *error = nil;
	NSString *one = @"<bpmn:multiInstanceLoopCharacteristics behavior=\"None\" noneBehaviorEventRef=\"bpmn:ED_half\">"
		@"<bpmn:loopCardinality>3</bpmn:loopCardinality></bpmn:multiInstanceLoopCharacteristics>";
	for (NSString *loopXML in @[ WFComplexLoop, one ]) {
		WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:WFBehaviorDocument(loopXML, @"false")
		                                                                  error:&error];
		XCTAssertNotNil(definition, @"%@", error);
		NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
		XCTAssertNotNil(written, @"%@", error);
		WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
		XCTAssertNotNil(again, @"%@\n%@", error, written);
		for (WFProcessDefinition *each in @[ definition, again ]) {
			WFMultiInstance *loop = [[each nodeWithId:@"work"] multiInstance];
			XCTAssertNil([each nodeWithId:@"half"], @"not a node of its own");
			if (loopXML == one) {
				XCTAssertEqual(loop.behavior, WFMultiInstanceBehaviorNone, @"%@", written);
				XCTAssertEqual(loop.behaviorEvent.trigger, WFEventTriggerEscalation);
				XCTAssertEqualObjects(loop.behaviorEvent.escalationCode, @"half");
				continue;
			}
			XCTAssertEqual(loop.behavior, WFMultiInstanceBehaviorComplex, @"%@", written);
			XCTAssertEqual([loop.complexBehaviors count], (NSUInteger)2, @"%@", written);
			WFComplexBehavior *half = [loop.complexBehaviors firstObject];
			XCTAssertEqualObjects([half.condition expressionString], @"nrOfCompletedInstances = 2");
			XCTAssertEqualObjects(half.event.escalationCode, @"half");
			XCTAssertEqualObjects([[loop.complexBehaviors lastObject] event].messageName, @"done");
		}
	}
}
