/* Included into a class of each backend's suite: see WFTestCase.h. */

#pragma mark - Gateways

- (void)testExclusiveAutoApprove
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"xor"];
	[[[[b addStart:@"start"] addExclusive:@"g" defaultFlow:@"low"] addServiceTask:@"hi" action:@"hi"]
		addServiceTask:@"lo" action:@"lo"];
	[b addEnd:@"end"];
	[b connect:@"start" to:@"g"];
	[b connect:@"g" to:@"hi" when:@"amount > 1000"];
	[b connect:@"g" to:@"lo" flowId:@"low"];
	[[b connect:@"hi" to:@"end"] connect:@"lo" to:@"end"];
	WFMapHandler *h = [[WFMapHandler alloc] init];
	[h.results setObject:@{ @"path": @"lo" } forKey:@"lo"];
	[h.results setObject:@{ @"path": @"hi" } forKey:@"hi"];
	WFProcessEngine *engine = [self engineWithHandler:h];
	NSString *pid = [self run:[b build:&error] engine:engine variables:@{ @"amount": @50 }];
	XCTAssertTrue([self ended:pid engine:engine]);
	XCTAssertEqualObjects([[self variables:pid engine:engine] objectForKey:@"path"], @"lo");
}

- (void)testParallelJoin
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"and"];
	[[[[b addStart:@"start"] addParallel:@"fork"] addServiceTask:@"a" action:@"a"]
		addServiceTask:@"b" action:@"b"];
	[[b addParallel:@"join"] addEnd:@"end"];
	[b connect:@"start" to:@"fork"];
	[[b connect:@"fork" to:@"a"] connect:@"fork" to:@"b"];
	[[b connect:@"a" to:@"join"] connect:@"b" to:@"join"];
	[b connect:@"join" to:@"end"];
	WFMapHandler *h = [[WFMapHandler alloc] init];
	[h.results setObject:@{ @"a": @YES } forKey:@"a"];
	[h.results setObject:@{ @"b": @YES } forKey:@"b"];
	WFProcessEngine *engine = [self engineWithHandler:h];
	NSString *pid = [self run:[b build:&error] engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
	NSDictionary *vars = [self variables:pid engine:engine];
	XCTAssertEqualObjects([vars objectForKey:@"a"], @YES);
	XCTAssertEqualObjects([vars objectForKey:@"b"], @YES);
}

- (void)testParallelJoinWaitsForBothUserTasks
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"review"];
	[[[[b addStart:@"start"] addParallel:@"fork"]
		addUserTask:@"legal" name:@"Legal" assignee:@"ann"]
		addUserTask:@"finance" name:@"Finance" assignee:@"bob"];
	[[[b addParallel:@"join"] addUserTask:@"sign" name:@"Sign" assignee:@"cat"] addEnd:@"end"];
	[b connect:@"start" to:@"fork"];
	[[b connect:@"fork" to:@"legal"] connect:@"fork" to:@"finance"];
	[[b connect:@"legal" to:@"join"] connect:@"finance" to:@"join"];
	[[b connect:@"join" to:@"sign"] connect:@"sign" to:@"end"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[b build:&error] engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], (@[ @"finance", @"legal" ]));
	XCTAssertEqual([[engine.taskService tasksForAssignee:@"ann"] count], (NSUInteger)1);
	[self complete:@"legal" of:pid engine:engine variables:nil];
	/* Waiting at the join is not active. */
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"finance" ]);
	[self complete:@"finance" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"sign" ]);
	/* One path again: the tree is back to the process instance alone. */
	XCTAssertEqual([[self rows:@"WFExecution" engine:engine] count], (NSUInteger)1);
	[self complete:@"sign" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
	XCTAssertEqual([[self rows:@"WFExecution" engine:engine] count], (NSUInteger)0);
}

- (WFProcessDefinition *)inclusiveDefinition
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"or"];
	[[[[b addStart:@"start"] addInclusive:@"split" defaultFlow:@"d"]
		addServiceTask:@"audit" action:@"audit"] addServiceTask:@"ship" action:@"ship"];
	[[b addInclusive:@"join" defaultFlow:nil] addEnd:@"end"];
	[b connect:@"start" to:@"split"];
	[b connect:@"split" to:@"audit" when:@"audit = true"];
	[b connect:@"split" to:@"ship" when:@"ship = true"];
	[b connect:@"split" to:@"ship" flowId:@"d"];
	[[b connect:@"audit" to:@"join"] connect:@"ship" to:@"join"];
	[b connect:@"join" to:@"end"];
	WFProcessDefinition *def = [b build:&error];
	XCTAssertNotNil(def, @"%@", error);
	return def;
}

- (void)testInclusiveTwoBranches
{
	WFMapHandler *h = [[WFMapHandler alloc] init];
	[h.results setObject:@{ @"audited": @YES } forKey:@"audit"];
	[h.results setObject:@{ @"shipped": @YES } forKey:@"ship"];
	WFProcessEngine *engine = [self engineWithHandler:h];
	NSString *pid = [self run:[self inclusiveDefinition] engine:engine
	                variables:@{ @"audit": @YES, @"ship": @YES }];
	XCTAssertTrue([self ended:pid engine:engine]);
	NSDictionary *vars = [self variables:pid engine:engine];
	XCTAssertEqualObjects([vars objectForKey:@"audited"], @YES);
	XCTAssertEqualObjects([vars objectForKey:@"shipped"], @YES);
}

- (void)testInclusiveJoinWithOneBranchTaken
{
	WFMapHandler *h = [[WFMapHandler alloc] init];
	[h.results setObject:@{ @"audited": @YES } forKey:@"audit"];
	WFProcessEngine *engine = [self engineWithHandler:h];
	NSString *pid = [self run:[self inclusiveDefinition] engine:engine
	                variables:@{ @"audit": @YES, @"ship": @NO }];
	/* Nothing else can reach the join, so it does not wait for "ship". */
	XCTAssertTrue([self ended:pid engine:engine]);
	XCTAssertNil([[self variables:pid engine:engine] objectForKey:@"shipped"]);
}

#pragma mark - Jobs

- (void)testConcurrentCompletionsJoinOnce
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"race"];
	[[[[b addStart:@"start"] addParallel:@"fork"]
		addUserTask:@"left" name:@"Left" assignee:@"a"] addUserTask:@"right" name:@"Right" assignee:@"b"];
	[[[b addParallel:@"join"] addUserTask:@"after" name:@"After" assignee:@"c"] addEnd:@"end"];
	[b connect:@"start" to:@"fork"];
	[[b connect:@"fork" to:@"left"] connect:@"fork" to:@"right"];
	[[b connect:@"left" to:@"join"] connect:@"right" to:@"join"];
	[[b connect:@"join" to:@"after"] connect:@"after" to:@"end"];
	WFProcessDefinition *definition = [b build:&error];
	WFProcessEngine *engine = [self durableEngineAtURL:[self temporaryStoreURL] handler:nil];
	[self deploy:definition engine:engine];
	__block NSUInteger conflicts = 0;
	NSMutableArray *failures = [NSMutableArray array];
	for (int round = 0; round < 20; round++) {
		NSString *pid = [engine.runtimeService startProcessInstanceByKey:@"race"
		                                                        variables:nil error:&error].processInstanceId;
		NSArray *tasks = [engine.taskService tasksForProcessInstance:pid];
		XCTAssertEqual([tasks count], (NSUInteger)2);
		dispatch_group_t group = dispatch_group_create();
		for (WFWorkItem *task in tasks) {
			/* In a pool of its own, as the engine's own blocks are: on
			 * GNUstep a worker thread drains only when it goes idle. */
			dispatch_group_async(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{ @autoreleasepool {
				NSError *completeError = nil;
				/* A lost race changed nothing: the caller tries again. */
				while (![engine.taskService completeTask:task.taskId variables:nil error:&completeError]) {
					if ([completeError code] != WFErrorConflict) {
						@synchronized (self) {
							[failures addObject:completeError];
						}
						break;
					}
					@synchronized (self) {
						conflicts += 1;
					}
				}
			}});
		}
		dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
		WFDispatchRelease(group);
		XCTAssertEqualObjects(failures, @[], @"round %d", round);
		/* The join fired exactly once. */
		XCTAssertEqualObjects([[engine.taskService tasksForProcessInstance:pid]
			valueForKey:@"taskDefinitionKey"], @[ @"after" ], @"round %d", round);
	}
	NSLog(@"conflicts resolved by retrying: %lu", (unsigned long)conflicts);
}

/* A path that could still reach an inclusive join ends elsewhere as
 * another arrives at it: one of the two commands fires the join. */
- (void)testAPathEndingAsAnotherArrivesFiresTheInclusiveJoin
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"inclusive-race"];
	[[[[b addStart:@"start"] addInclusive:@"fork" defaultFlow:nil]
		addUserTask:@"first" name:@"First" assignee:@"a"] addUserTask:@"second" name:@"Second" assignee:@"b"];
	[[[b addUserTask:@"third" name:@"Third" assignee:@"c"] addExclusive:@"choose" defaultFlow:@"toEnd"]
		addEnd:@"elsewhere"];
	[[[b addInclusive:@"join" defaultFlow:nil] addUserTask:@"after" name:@"After" assignee:@"d"] addEnd:@"end"];
	[b connect:@"start" to:@"fork"];
	[[[b connect:@"fork" to:@"first" when:@"true"] connect:@"fork" to:@"second" when:@"true"]
		connect:@"fork" to:@"third" when:@"true"];
	[[b connect:@"first" to:@"join"] connect:@"second" to:@"join"];
	[b connect:@"third" to:@"choose"];
	[b connect:@"choose" to:@"join" when:@"false"];
	[b connect:@"choose" to:@"elsewhere" flowId:@"toEnd"];
	[[b connect:@"join" to:@"after"] connect:@"after" to:@"end"];
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	WFProcessEngine *engine = [self durableEngineAtURL:[self temporaryStoreURL] handler:nil];
	[self deploy:definition engine:engine];
	NSMutableArray *failures = [NSMutableArray array];
	for (int round = 0; round < 20; round++) {
		NSString *pid = [engine.runtimeService startProcessInstanceByKey:@"inclusive-race"
		                                                        variables:nil error:&error].processInstanceId;
		NSArray *tasks = [engine.taskService tasksForProcessInstance:pid];
		XCTAssertEqual([tasks count], (NSUInteger)3);
		for (WFWorkItem *task in tasks) {
			if ([task.taskDefinitionKey isEqualToString:@"first"]) {
				XCTAssertTrue([engine.taskService completeTask:task.taskId variables:nil error:&error], @"%@", error);
			}
		}
		dispatch_group_t group = dispatch_group_create();
		for (WFWorkItem *task in tasks) {
			if ([task.taskDefinitionKey isEqualToString:@"first"]) {
				continue;
			}
			dispatch_group_async(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{ @autoreleasepool {
				NSError *completeError = nil;
				while (![engine.taskService completeTask:task.taskId variables:nil error:&completeError]) {
					if ([completeError code] != WFErrorConflict) {
						@synchronized (self) {
							[failures addObject:completeError];
						}
						break;
					}
				}
			}});
		}
		dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
		WFDispatchRelease(group);
		XCTAssertEqualObjects(failures, @[], @"round %d", round);
		XCTAssertEqualObjects([[engine.taskService tasksForProcessInstance:pid]
			valueForKey:@"taskDefinitionKey"], @[ @"after" ], @"round %d", round);
	}
}

#pragma mark - Complex gateways

/* start -> fork -> a, b, c (user tasks) -> join (complex, by flows fromA,
 * fromB, fromC) -> next; with reset, join -> tally when not waiting for
 * start. */
- (WFProcessDefinition *)complex:(NSString *)activation reset:(BOOL)reset
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"complex"];
	[[b addStart:@"start"] addParallel:@"fork"];
	for (NSString *task in @[ @"a", @"b", @"c" ]) {
		[b addUserTask:task name:task assignee:@"ann"];
		[[b connect:@"fork" to:task] connect:task to:@"join"
		                              flowId:[@"from" stringByAppendingString:[task uppercaseString]]];
	}
	[b addComplex:@"join" activationCondition:[WFFeelExpression expressionWithString:activation error:NULL]
	  defaultFlow:nil];
	[[[b addUserTask:@"next" name:@"Next" assignee:@"ann"] addEnd:@"end"] connect:@"next" to:@"end"];
	[[b connect:@"start" to:@"fork"] connect:@"join" to:@"next"];
	if (reset) {
		[[[b addUserTask:@"tally" name:@"Tally" assignee:@"ann"] addEnd:@"tallied"] connect:@"tally" to:@"tallied"];
		[b connect:@"join" to:@"tally" when:@"not(waitingForStart)"];
	}
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

/* Two of three: the second token activates it; the third resets it,
 * sending nothing on a flow without a condition. */
- (void)testAComplexGatewayActivatesOnItsConditionAndResets
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self complex:@"activationCount >= 2" reset:NO] engine:engine variables:nil];
	[self complete:@"a" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([[self active:pid engine:engine] sortedArrayUsingSelector:@selector(compare:)],
		(@[ @"b", @"c" ]), @"a's token waits, inactive");
	[self complete:@"b" of:pid engine:engine variables:nil];
	NSArray *active = [[self active:pid engine:engine] sortedArrayUsingSelector:@selector(compare:)];
	XCTAssertEqualObjects(active, (@[ @"c", @"next" ]), @"activated");
	XCTAssertEqual([[self rows:@"WFExecution" engine:engine] count], (NSUInteger)5,
		@"the instance, c, next, and the gateway's record of a and b");
	[self complete:@"c" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"next" ], @"reset, and nothing more sent");
	XCTAssertEqual([[self rows:@"WFExecution" engine:engine] count], (NSUInteger)1, @"the record went with it");
	[self complete:@"next" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
}

/* Resetting, it evaluates the conditions again: one that asks for
 * waitingForStart = false is taken then. */
- (void)testAComplexGatewaySendsOnResetWhereConditionsSay
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self complex:@"activationCount >= 1" reset:YES] engine:engine variables:nil];
	[self complete:@"b" of:pid engine:engine variables:nil];
	XCTAssertNotNil([self task:@"next" of:pid engine:engine], @"the first activates it");
	XCTAssertNil([self task:@"tally" of:pid engine:engine]);
	[self complete:@"a" of:pid engine:engine variables:nil];
	XCTAssertNil([self task:@"tally" of:pid engine:engine], @"still waiting for c");
	[self complete:@"c" of:pid engine:engine variables:nil];
	NSArray *active = [[self active:pid engine:engine] sortedArrayUsingSelector:@selector(compare:)];
	XCTAssertEqualObjects(active, (@[ @"next", @"tally" ]));
}

/* Per-flow counts: only b's token activates it. Tokens on a flow that
 * gave one already wait for the next activation. */
- (void)testAComplexGatewayCountsByFlow
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self complex:@"activationCounts.fromB >= 1" reset:YES] engine:engine variables:nil];
	[self complete:@"a" of:pid engine:engine variables:nil];
	XCTAssertNil([self task:@"next" of:pid engine:engine]);
	[self complete:@"b" of:pid engine:engine variables:nil];
	XCTAssertNotNil([self task:@"next" of:pid engine:engine], @"activated, taking a's token too");
	[self complete:@"c" of:pid engine:engine variables:nil];
	XCTAssertNotNil([self task:@"tally" of:pid engine:engine], @"reset with c's");
	XCTAssertFalse([[self active:pid engine:engine] containsObject:@"join"]);
}

/* Every flow gave its token as it activated: it resets at once. */
- (void)testAComplexGatewayWithEveryTokenResetsAtOnce
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self complex:@"activationCount = 3" reset:YES] engine:engine variables:nil];
	[self complete:@"a" of:pid engine:engine variables:nil];
	[self complete:@"b" of:pid engine:engine variables:nil];
	[self complete:@"c" of:pid engine:engine variables:nil];
	NSArray *active = [[self active:pid engine:engine] sortedArrayUsingSelector:@selector(compare:)];
	XCTAssertEqualObjects(active, (@[ @"next", @"tally" ]));
}

/* As an inclusive join, it waits only for tokens that can still come: a
 * path that ends elsewhere lets it reset. */
- (void)testAComplexGatewayResetsWhenNoMoreTokensCanCome
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"complex"];
	[[[[b addStart:@"start"] addParallel:@"fork"] addUserTask:@"a" name:@"A" assignee:@"ann"]
		addUserTask:@"b" name:@"B" assignee:@"ann"];
	[[b addExclusive:@"check" defaultFlow:@"skip"] addEnd:@"skipped"];
	[b addComplex:@"join" activationCondition:[WFFeelExpression expressionWithString:@"activationCount >= 1" error:NULL]
	  defaultFlow:nil];
	[[[b addUserTask:@"next" name:@"Next" assignee:@"ann"] addUserTask:@"tally" name:@"Tally" assignee:@"ann"]
		addEnd:@"end"];
	[[[b connect:@"start" to:@"fork"] connect:@"fork" to:@"a"] connect:@"fork" to:@"b"];
	[[b connect:@"a" to:@"join"] connect:@"b" to:@"check"];
	[[b connect:@"check" to:@"join" when:@"go"] connect:@"check" to:@"skipped" flowId:@"skip"];
	[[b connect:@"join" to:@"next"] connect:@"join" to:@"tally" when:@"not(waitingForStart)"];
	[[b connect:@"next" to:@"end"] connect:@"tally" to:@"end"];
	WFDefinitionBuilder *again = b;
	WFProcessDefinition *definition = [again build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:definition engine:engine variables:nil];
	[self complete:@"a" of:pid engine:engine variables:nil];
	XCTAssertNil([self task:@"tally" of:pid engine:engine], @"b may still come");
	[self complete:@"b" of:pid engine:engine variables:@{ @"go": @NO }];
	NSArray *active = [[self active:pid engine:engine] sortedArrayUsingSelector:@selector(compare:)];
	XCTAssertEqualObjects(active, (@[ @"next", @"tally" ]), @"b ended elsewhere: it reset");
}

/* Activating, a flow must be taken; resetting, none need be. */
- (void)testAComplexGatewayActivatingWithNoFlowFails
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"split"];
	[[[b addStart:@"start"] addComplex:@"split" activationCondition:nil defaultFlow:nil] addEnd:@"end"];
	[[b connect:@"start" to:@"split"] connect:@"split" to:@"end" when:@"go"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[b build:&error] engine:engine variables:@{ @"go": @YES }];
	XCTAssertTrue([self ended:pid engine:engine], @"one incoming flow: each token activates it");
	WFProcessInstance *failed = [engine.runtimeService startProcessInstanceByKey:@"split"
	                                                                   variables:@{ @"go": @NO } error:&error];
	XCTAssertNil(failed);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"matched no outgoing flow"].location != NSNotFound,
		@"%@", error);
}

- (void)testReadsAndWritesComplexGateways
{
	NSError *error = nil;
	NSString *xml =
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" "
		 @"xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" id=\"d\">"
		 @"<bpmn:process id=\"p\" isExecutable=\"true\"><bpmn:startEvent id=\"s\"/>"
		 @"<bpmn:parallelGateway id=\"fork\"/><bpmn:task id=\"a\"/><bpmn:task id=\"b\"/>"
		 @"<bpmn:complexGateway id=\"join\" default=\"f6\">"
		 @"<bpmn:activationCondition xsi:type=\"bpmn:tFormalExpression\">${activationCount >= 1}"
		 @"</bpmn:activationCondition></bpmn:complexGateway><bpmn:endEvent id=\"e\"/>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"fork\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"fork\" targetRef=\"a\"/>"
		 @"<bpmn:sequenceFlow id=\"f3\" sourceRef=\"fork\" targetRef=\"b\"/>"
		 @"<bpmn:sequenceFlow id=\"f4\" sourceRef=\"a\" targetRef=\"join\"/>"
		 @"<bpmn:sequenceFlow id=\"f5\" sourceRef=\"b\" targetRef=\"join\"/>"
		 @"<bpmn:sequenceFlow id=\"f6\" sourceRef=\"join\" targetRef=\"e\"/>"
		 @"</bpmn:process></bpmn:definitions>";
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:xml error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertNotNil(again, @"%@\n%@", error, written);
	for (WFProcessDefinition *each in @[ definition, again ]) {
		WFGateway *join = (WFGateway *)[each nodeWithId:@"join"];
		XCTAssertEqual(join.kind, WFGatewayKindComplex, @"%@", written);
		XCTAssertEqualObjects(join.defaultFlowId, @"f6");
		XCTAssertEqualObjects([join.activationCondition expressionString], @"activationCount >= 1", @"%@", written);
	}
	NSString *bare = [xml stringByReplacingOccurrencesOfString:
		@"<bpmn:activationCondition xsi:type=\"bpmn:tFormalExpression\">${activationCount >= 1}</bpmn:activationCondition>"
		withString:@""];
	XCTAssertNil([WFBpmnReader definitionFromXMLString:bare error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"activation condition"].location != NSNotFound,
		@"%@", error);
}
