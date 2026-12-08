/* Included into a class of each backend's suite: see WFTestCase.h. */

#pragma mark - Events

- (void)testTimerAndMessageCatch
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	WFDefinitionBuilder *tb = [WFDefinitionBuilder process:@"t"];
	[[[tb addStart:@"start"] addTimerCatch:@"wait" duration:0] addEnd:@"end"];
	[[tb connect:@"start" to:@"wait"] connect:@"wait" to:@"end"];
	NSString *timed = [self run:[tb build:&error] engine:engine variables:nil];
	XCTAssertTrue([self waitForEnd:timed engine:engine seconds:5.0]);

	WFDefinitionBuilder *mb = [WFDefinitionBuilder process:@"m"];
	[[[mb addStart:@"start"] addMessageCatch:@"go" message:@"go"] addEnd:@"end"];
	[[mb connect:@"start" to:@"go"] connect:@"go" to:@"end"];
	NSString *waiting = [self run:[mb build:&error] engine:engine variables:nil];
	XCTAssertEqualObjects([self active:waiting engine:engine], @[ @"go" ]);
	XCTAssertTrue([engine.runtimeService correlateMessage:@"go"
	                                    processInstanceId:waiting
	                                            variables:@{ @"ok": @YES }
	                                                error:&error], @"%@", error);
	XCTAssertTrue([self ended:waiting engine:engine]);
	XCTAssertEqualObjects([[self variables:waiting engine:engine] objectForKey:@"ok"], @YES);
}

- (WFProcessDefinition *)raceDefinition:(NSTimeInterval)timeout
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"egw"];
	[[[[b addStart:@"start"] addEventBased:@"choice"]
		addMessageCatch:@"msg" message:@"arrive"]
		addTimerCatch:@"timeout" duration:timeout];
	[[b addEnd:@"arrived"] addEnd:@"timedOut"];
	[b connect:@"start" to:@"choice"];
	[[b connect:@"choice" to:@"msg"] connect:@"choice" to:@"timeout"];
	[[b connect:@"msg" to:@"arrived"] connect:@"timeout" to:@"timedOut"];
	WFProcessDefinition *def = [b build:&error];
	XCTAssertNotNil(def, @"%@", error);
	return def;
}

- (void)testEventBasedGatewayMessageWins
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self raceDefinition:30] engine:engine variables:nil];
	/* The path waits at the gateway itself. */
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"choice" ]);
	XCTAssertTrue([engine.runtimeService correlateMessage:@"arrive" processInstanceId:pid
	                                            variables:nil error:&error], @"%@", error);
	XCTAssertTrue([self ended:pid engine:engine]);
	/* The losing timer went with the path. */
	XCTAssertEqual([[self rows:@"WFJob" engine:engine] count], (NSUInteger)0);
}

- (void)testEventBasedGatewayTimerWins
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	XCTAssertTrue([engine openWithError:&error], @"%@", error);
	NSString *pid = [self run:[self raceDefinition:0.2] engine:engine variables:nil];
	XCTAssertFalse([self ended:pid engine:engine]);
	XCTAssertTrue([self waitForEnd:pid engine:engine seconds:5.0]);
	XCTAssertFalse([engine.runtimeService correlateMessage:@"arrive" processInstanceId:pid
	                                             variables:nil error:&error]);
	XCTAssertEqual([[self rows:@"WFEventSubscription" engine:engine] count], (NSUInteger)0);
}

- (void)testInterruptingTimerBoundary
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"escalate"];
	[[[[b addStart:@"start"] addUserTask:@"work" name:@"Work" assignee:@"ann"]
		addUserTask:@"escalated" name:@"Escalated" assignee:@"boss"] addEnd:@"end"];
	[b addBoundaryTimer:@"late" onTask:@"work" duration:0.2 interrupting:YES];
	[[b connect:@"start" to:@"work"] connect:@"work" to:@"end"];
	[[b connect:@"late" to:@"escalated"] connect:@"escalated" to:@"end"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	XCTAssertTrue([engine openWithError:&error], @"%@", error);
	NSString *pid = [self run:[b build:&error] engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"work" ]);
	XCTAssertTrue([self waitForActive:@"escalated" in:pid engine:engine]);
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"escalated" ]);
	XCTAssertNil([self task:@"work" of:pid engine:engine], @"the interrupted task is gone");
}

- (void)testNonInterruptingMessageBoundaryStaysArmed
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"nudge"];
	[[[[b addStart:@"start"] addUserTask:@"work" name:@"Work" assignee:@"ann"]
		addUserTask:@"answer" name:@"Answer" assignee:@"ann"] addEnd:@"end"];
	[b addEnd:@"answered"];
	[b addBoundaryMessage:@"asked" onTask:@"work" message:@"question" interrupting:NO];
	[[b connect:@"start" to:@"work"] connect:@"work" to:@"end"];
	[[b connect:@"asked" to:@"answer"] connect:@"answer" to:@"answered"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[b build:&error] engine:engine variables:nil];
	for (int round = 0; round < 2; round++) {
		XCTAssertTrue([engine.runtimeService correlateMessage:@"question" processInstanceId:pid
		                                            variables:nil error:&error], @"%@", error);
		XCTAssertEqualObjects([self active:pid engine:engine], (@[ @"answer", @"work" ]));
		[self complete:@"answer" of:pid engine:engine variables:nil];
		XCTAssertEqualObjects([self active:pid engine:engine], @[ @"work" ]);
	}
	[self complete:@"work" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
}

#pragma mark - Messages and correlation

- (WFProcessDefinition *)paymentDefinition
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"corr"];
	[[[b addStart:@"start"] addMessageCatch:@"pay" message:@"paid"] addEnd:@"end"];
	[[b connect:@"start" to:@"pay"] connect:@"pay" to:@"end"];
	return [b build:&error];
}

- (void)testCorrelationByBusinessKeyAndVariables
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	[self deploy:[self paymentDefinition] engine:engine];
	WFRuntimeService *runtime = engine.runtimeService;
	NSString *eight = [runtime startProcessInstanceByKey:@"corr" businessKey:@"SO-8"
	                                           variables:@{ @"region": @"eu" } error:&error].processInstanceId;
	NSString *nine = [runtime startProcessInstanceByKey:@"corr" businessKey:@"SO-9"
	                                          variables:@{ @"region": @"us" } error:&error].processInstanceId;
	/* Two recipients: correlating to exactly one fails and changes nothing. */
	XCTAssertFalse([runtime correlateMessage:@"paid" businessKey:nil correlationKeys:nil
	                               variables:nil error:&error]);
	XCTAssertTrue([runtime correlateMessage:@"paid" businessKey:@"SO-9" correlationKeys:nil
	                              variables:@{ @"paid": @YES } error:&error], @"%@", error);
	XCTAssertTrue([self ended:nine engine:engine]);
	XCTAssertFalse([self ended:eight engine:engine]);
	XCTAssertTrue([runtime correlateMessage:@"paid" businessKey:nil
	                        correlationKeys:@{ @"region": @"eu" }
	                              variables:nil error:&error], @"%@", error);
	XCTAssertTrue([self ended:eight engine:engine]);
}

- (void)testCorrelateToAll
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	[self deploy:[self paymentDefinition] engine:engine];
	for (int i = 0; i < 3; i++) {
		[engine.runtimeService startProcessInstanceByKey:@"corr" variables:nil error:&error];
	}
	NSArray *reached = [engine.runtimeService correlateMessageToAll:@"paid" businessKey:nil
	                                                correlationKeys:nil variables:nil
	                                                          error:&error];
	XCTAssertEqual([reached count], (NSUInteger)3, @"%@", error);
	XCTAssertEqual([[self rows:@"WFExecution" engine:engine] count], (NSUInteger)0);
}

- (void)testMessageStartEvent
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"onOrder"];
	[[[b addMessageStart:@"received" message:@"order"] addUserTask:@"pack" name:@"Pack" assignee:@"joe"]
		addEnd:@"end"];
	[[b connect:@"received" to:@"pack"] connect:@"pack" to:@"end"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	[self deploy:[b build:&error] engine:engine];
	XCTAssertTrue([engine.runtimeService correlateMessage:@"order" businessKey:@"SO-1"
	                                      correlationKeys:nil variables:@{ @"qty": @2 }
	                                                error:&error], @"%@", error);
	WFWorkItem *pack = [[engine.taskService tasksForAssignee:@"joe"] lastObject];
	XCTAssertNotNil(pack);
	XCTAssertEqualObjects([[engine.runtimeService processInstanceWithId:pack.processInstanceId
	                                                             error:&error] businessKey], @"SO-1");
	XCTAssertEqualObjects([[engine.runtimeService variablesForProcessInstance:pack.processInstanceId
	                                                                    error:&error] objectForKey:@"qty"], @2);
}

/* several: a none start -> enter (clerk); the message order -> pack
 * (packer); the message return -> refund (cashier); an hour's timer ->
 * report (ops). */
- (WFProcessDefinition *)severalStarts:(BOOL)withNoneStart
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"several"];
	if (withNoneStart) {
		[[b addStart:@"begin"] addUserTask:@"enter" name:@"Enter" assignee:@"clerk"];
		[b connect:@"begin" to:@"enter"];
	}
	[[b addMessageStart:@"ordered" message:@"order"] addUserTask:@"pack" name:@"Pack" assignee:@"packer"];
	[[b addMessageStart:@"returned" message:@"return"] addUserTask:@"refund" name:@"Refund" assignee:@"cashier"];
	[[b addTimerStart:@"hourly" duration:3600] addUserTask:@"report" name:@"Report" assignee:@"ops"];
	[b addEnd:@"end"];
	[[b connect:@"ordered" to:@"pack"] connect:@"returned" to:@"refund"];
	[b connect:@"hourly" to:@"report"];
	for (NSString *task in withNoneStart ? @[ @"enter", @"pack", @"refund", @"report" ]
	                                     : @[ @"pack", @"refund", @"report" ]) {
		[b connect:task to:@"end"];
	}
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

/* Each start event of a process starts it on its own: the none start when
 * it is started by key, each message start on its message, the timer when
 * it is due. */
- (void)testEachStartEventStartsTheProcess
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	WFProcessDefinition *definition = [self severalStarts:YES];
	XCTAssertEqualObjects(definition.startEvent.elementId, @"begin");
	XCTAssertEqualObjects([definition.startEvents valueForKey:@"elementId"],
		(@[ @"begin", @"hourly", @"ordered", @"returned" ]));
	[self deploy:definition engine:engine];
	XCTAssertNotNil([engine.runtimeService startProcessInstanceByKey:@"several" variables:nil error:&error], @"%@", error);
	XCTAssertTrue([engine.runtimeService correlateMessage:@"order" businessKey:@"o1" correlationKeys:nil
	                                            variables:nil error:&error], @"%@", error);
	XCTAssertTrue([engine.runtimeService correlateMessage:@"return" businessKey:@"r1" correlationKeys:nil
	                                            variables:nil error:&error], @"%@", error);
	NSString *definitionId = [engine.repositoryService latestDefinitionForKey:@"several" error:&error].definitionId;
	NSArray *jobs = [engine.managementService jobsForDefinition:definitionId];
	XCTAssertEqual([jobs count], (NSUInteger)1);
	XCTAssertTrue([engine.managementService executeJob:[[jobs firstObject] jobId] error:&error], @"%@", error);
	for (NSString *assignee in @[ @"clerk", @"packer", @"cashier", @"ops" ]) {
		XCTAssertEqual([[engine.taskService tasksForAssignee:assignee] count], (NSUInteger)1, @"%@", assignee);
	}
	XCTAssertEqual([[self instances:engine] count], (NSUInteger)4);
	XCTAssertEqual([[self rows:@"WFEventSubscription" engine:engine] count], (NSUInteger)2,
		@"both messages go on starting instances");
}

/* Without a none start, a process is started only by its events. */
- (void)testOnlyItsEventsStartAProcessWithoutANoneStart
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	WFProcessDefinition *definition = [self severalStarts:NO];
	XCTAssertNil(definition.startEvent);
	[self deploy:definition engine:engine];
	XCTAssertNil([engine.runtimeService startProcessInstanceByKey:@"several" variables:nil error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"several start events and no none start event"].location
		!= NSNotFound, @"%@", error);
	error = nil;
	XCTAssertTrue([engine.runtimeService correlateMessage:@"return" businessKey:nil correlationKeys:nil
	                                            variables:nil error:&error], @"%@", error);
	XCTAssertEqual([[engine.taskService tasksForAssignee:@"cashier"] count], (NSUInteger)1);
}

/* What several start events of one process may not be. */
- (void)testStartEventsThatCannotGoTogether
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"twoNone"];
	[[[b addStart:@"a"] addStart:@"b"] addEnd:@"end"];
	[[b connect:@"a" to:@"end"] connect:@"b" to:@"end"];
	XCTAssertNil([b build:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"b: a none start event beside a: a process has one none start event at most"].location
		!= NSNotFound, @"%@", error);

	error = nil;
	b = [WFDefinitionBuilder process:@"twice"];
	[[[b addMessageStart:@"a" message:@"order"] addMessageStart:@"b" message:@"order"] addEnd:@"end"];
	[[b connect:@"a" to:@"end"] connect:@"b" to:@"end"];
	XCTAssertNil([b build:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"b: waits for the message order, as a does"].location
		!= NSNotFound, @"%@", error);

	error = nil;
	b = [WFDefinitionBuilder process:@"signals"];
	[[[b addSignalStart:@"a" signal:@"go"] addSignalStart:@"b" signal:@"go"] addEnd:@"end"];
	[[b connect:@"a" to:@"end"] connect:@"b" to:@"end"];
	XCTAssertNil([b build:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"b: waits for the signal go, as a does"].location
		!= NSNotFound, @"%@", error);
}

#pragma mark - Jobs

- (void)testTimerStartEvent
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"nightly"];
	[[[b addTimerStart:@"tick" duration:0.2] addUserTask:@"report" name:@"Report" assignee:@"ops"]
		addEnd:@"end"];
	[[b connect:@"tick" to:@"report"] connect:@"report" to:@"end"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	XCTAssertTrue([engine openWithError:&error], @"%@", error);
	WFDeployment *deployment = [engine.repositoryService deployDefinition:[b build:&error] error:&error];
	NSString *definitionId = [[deployment.definitions lastObject] definitionId];
	XCTAssertEqual([[engine.managementService jobsForDefinition:definitionId] count], (NSUInteger)1);
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5.0];
	while ([deadline timeIntervalSinceNow] > 0
	       && [[engine.taskService tasksForAssignee:@"ops"] count] == 0) {
		[NSThread sleepForTimeInterval:0.02];
	}
	XCTAssertEqual([[engine.taskService tasksForAssignee:@"ops"] count], (NSUInteger)1);
	XCTAssertEqual([[engine.managementService jobsForDefinition:definitionId] count], (NSUInteger)0);
}

- (void)testNewVersionReplacesTheTimerStart
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	NSString *ids[2];
	for (int version = 0; version < 2; version++) {
		WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"weekly"];
		[[[b addTimerStart:@"tick" duration:3600] addUserTask:@"report" name:@"Report" assignee:@"ops"]
			addEnd:version == 0 ? @"end" : @"done"];
		[[b connect:@"tick" to:@"report"] connect:@"report" to:version == 0 ? @"end" : @"done"];
		ids[version] = [[[engine.repositoryService deployDefinition:[b build:&error] error:&error]
			definitions] lastObject].definitionId;
	}
	XCTAssertEqual([[engine.managementService jobsForDefinition:ids[0]] count], (NSUInteger)0);
	XCTAssertEqual([[engine.managementService jobsForDefinition:ids[1]] count], (NSUInteger)1);
}

#pragma mark - Signals and terminate

- (WFProcessDefinition *)waitForSignal:(NSString *)key signal:(NSString *)signal
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:key];
	[[[b addStart:@"start"] addSignalCatch:@"wait" signal:signal] addEnd:@"end"];
	[[b connect:@"start" to:@"wait"] connect:@"wait" to:@"end"];
	WFProcessDefinition *def = [b build:&error];
	XCTAssertNotNil(def, @"%@", error);
	return def;
}

- (void)testSignalReachesEveryWaitingInstance
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	[self deploy:[self waitForSignal:@"listener" signal:@"go"] engine:engine];
	NSMutableArray *pids = [NSMutableArray array];
	for (int i = 0; i < 3; i++) {
		[pids addObject:[engine.runtimeService startProcessInstanceByKey:@"listener"
		                                                       variables:nil error:&error].processInstanceId];
	}
	XCTAssertTrue([engine.runtimeService signal:@"go" variables:@{ @"why": @"launch" } error:&error], @"%@", error);
	for (NSString *pid in pids) {
		XCTAssertTrue([self ended:pid engine:engine]);
		XCTAssertEqualObjects([[self variables:pid engine:engine] objectForKey:@"why"], @"launch");
	}
	/* Nobody waiting any more: still not an error. */
	XCTAssertTrue([engine.runtimeService signal:@"go" variables:nil error:&error], @"%@", error);
}

- (void)testThrownSignalStartsAndWakesInOneTransaction
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	WFDefinitionBuilder *thrower = [WFDefinitionBuilder process:@"alarm"];
	[[[thrower addStart:@"start"] addSignalThrow:@"ring" signal:@"fire"] addSignalEnd:@"done" signal:@"allClear"];
	[[thrower connect:@"start" to:@"ring"] connect:@"ring" to:@"done"];
	WFDefinitionBuilder *starter = [WFDefinitionBuilder process:@"evacuate"];
	[[[starter addSignalStart:@"heard" signal:@"fire"] addUserTask:@"leave" name:@"Leave" assignee:@"everyone"]
		addEnd:@"out"];
	[[starter connect:@"heard" to:@"leave"] connect:@"leave" to:@"out"];
	[self deploy:[thrower build:&error] engine:engine];
	[self deploy:[starter build:&error] engine:engine];
	[self deploy:[self waitForSignal:@"sprinkler" signal:@"fire"] engine:engine];
	[self deploy:[self waitForSignal:@"reset" signal:@"allClear"] engine:engine];
	NSString *sprinkler = [engine.runtimeService startProcessInstanceByKey:@"sprinkler"
	                                                            variables:nil error:&error].processInstanceId;
	NSString *reset = [engine.runtimeService startProcessInstanceByKey:@"reset"
	                                                        variables:nil error:&error].processInstanceId;

	WFProcessInstance *alarm = [engine.runtimeService startProcessInstanceByKey:@"alarm"
	                                                                 variables:nil error:&error];
	XCTAssertTrue(alarm.isEnded, @"%@", error);
	XCTAssertTrue([self ended:sprinkler engine:engine]);
	XCTAssertTrue([self ended:reset engine:engine], @"the signal end event broadcast too");
	XCTAssertEqual([[engine.taskService tasksForAssignee:@"everyone"] count], (NSUInteger)1,
		@"the signal start event started an instance");
}

- (void)testSignalBoundaryAndSignallingOneInstance
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"recallable"];
	[[[[b addStart:@"start"] addUserTask:@"work" name:@"Work" assignee:@"ann"]
		addUserTask:@"recheck" name:@"Recheck" assignee:@"ann"] addEnd:@"end"];
	[b addEnd:@"rechecked"];
	[b addBoundarySignal:@"recalled" onTask:@"work" signal:@"recall" interrupting:NO];
	[[b connect:@"start" to:@"work"] connect:@"work" to:@"end"];
	[[b connect:@"recalled" to:@"recheck"] connect:@"recheck" to:@"rechecked"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *first = [self run:[b build:&error] engine:engine variables:nil];
	NSString *second = [engine.runtimeService startProcessInstanceByKey:@"recallable"
	                                                         variables:nil error:&error].processInstanceId;
	XCTAssertTrue([engine.runtimeService signal:@"recall" processInstanceId:first
	                                  variables:nil error:&error], @"%@", error);
	XCTAssertEqualObjects([self active:first engine:engine], (@[ @"recheck", @"work" ]));
	XCTAssertEqualObjects([self active:second engine:engine], @[ @"work" ]);
	/* Non-interrupting: it stays armed. */
	XCTAssertTrue([engine.runtimeService signal:@"recall" variables:nil error:&error], @"%@", error);
	XCTAssertEqual([[engine.taskService tasksForProcessInstance:first] count], (NSUInteger)3);
	XCTAssertEqualObjects([self active:second engine:engine], (@[ @"recheck", @"work" ]));
}

- (void)testTerminateEndEndsEveryPath
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"abort"];
	[[[[b addStart:@"start"] addParallel:@"fork"] addUserTask:@"slow" name:@"Slow" assignee:@"ann"]
		addUserTask:@"decide" name:@"Decide" assignee:@"boss"];
	[[b addEnd:@"done"] addTerminateEnd:@"stop"];
	[b connect:@"start" to:@"fork"];
	[[b connect:@"fork" to:@"slow"] connect:@"fork" to:@"decide"];
	[[b connect:@"slow" to:@"done"] connect:@"decide" to:@"stop"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[b build:&error] engine:engine variables:nil];
	[self complete:@"decide" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
	XCTAssertEqual([[self rows:@"WFExecution" engine:engine] count], (NSUInteger)0);
	XCTAssertEqual([[self rows:@"WFTask" engine:engine] count], (NSUInteger)0);
	NSDictionary *reasons = [NSDictionary dictionaryWithObjects:
			[[engine.historyService historicTaskInstancesForProcessInstance:pid] valueForKey:@"deleteReason"]
		forKeys:[[engine.historyService historicTaskInstancesForProcessInstance:pid] valueForKey:@"taskDefinitionKey"]];
	XCTAssertEqualObjects([reasons objectForKey:@"slow"], WFTaskDeleteReasonDeleted);
	XCTAssertEqualObjects([reasons objectForKey:@"decide"], WFTaskDeleteReasonCompleted);
}

- (void)testTerminateInsideASubprocessEndsOnlyTheSubprocess
{
	NSError *error = nil;
	WFDefinitionBuilder *inner = [WFDefinitionBuilder process:@"attempt"];
	[[[[inner addStart:@"s"] addParallel:@"fork"] addUserTask:@"wait" name:@"Wait" assignee:@"ann"]
		addTerminateEnd:@"enough"];
	[inner addEnd:@"e"];
	[inner connect:@"s" to:@"fork"];
	[[inner connect:@"fork" to:@"wait"] connect:@"fork" to:@"enough"];
	[inner connect:@"wait" to:@"e"];
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"outer"];
	[[[[b addStart:@"start"] addSubProcess:@"sub" name:@"Sub" inner:[inner build:&error]]
		addUserTask:@"after" name:@"After" assignee:@"ann"] addEnd:@"end"];
	[[[b connect:@"start" to:@"sub"] connect:@"sub" to:@"after"] connect:@"after" to:@"end"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[b build:&error] engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
	XCTAssertFalse([self ended:pid engine:engine]);
}

#pragma mark - Multiple events

/* start -> wait (catch made of parts, combined, parallel or not) -> end.
 * parts adds the parts, ids wait.1, wait.2, ... */
- (WFProcessDefinition *)multiple:(void (^)(WFDefinitionBuilder *b))parts
                            count:(NSUInteger)count
                         parallel:(BOOL)parallel
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"multiple"];
	[[b addStart:@"start"] addEnd:@"end"];
	parts(b);
	NSMutableArray *ids = [NSMutableArray array];
	for (NSUInteger i = 1; i <= count; i++) {
		[ids addObject:[NSString stringWithFormat:@"wait.%lu", (unsigned long)i]];
	}
	[b combineEvents:ids asEvent:@"wait" parallel:parallel];
	[[b connect:@"start" to:@"wait"] connect:@"wait" to:@"end"];
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

/* Any one part fires a multiple catch event; the others stop waiting. */
- (void)testAMultipleCatchFiresOnAnyPart
{
	NSError *error = nil;
	WFProcessDefinition *definition = [self multiple:^(WFDefinitionBuilder *b) {
		[[b addMessageCatch:@"wait.1" message:@"paid"] addTimerCatch:@"wait.2" duration:3600];
	} count:2 parallel:NO];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	NSString *byMessage = [self run:definition engine:engine variables:nil];
	XCTAssertEqualObjects([self active:byMessage engine:engine], @[ @"wait" ]);
	XCTAssertEqual([[engine.managementService jobsForProcessInstance:byMessage] count], (NSUInteger)1);
	XCTAssertTrue([engine.runtimeService correlateMessage:@"paid" processInstanceId:byMessage variables:nil
	                                                error:&error], @"%@", error);
	XCTAssertTrue([self ended:byMessage engine:engine]);
	XCTAssertEqual([[engine.managementService jobsForProcessInstance:byMessage] count], (NSUInteger)0,
		@"the timer stopped");

	NSString *byTimer = [engine.runtimeService startProcessInstanceByKey:@"multiple" variables:nil
	                                                               error:&error].processInstanceId;
	NSArray *jobs = [engine.managementService jobsForProcessInstance:byTimer];
	XCTAssertEqual([jobs count], (NSUInteger)1);
	XCTAssertTrue([engine.managementService executeJob:[[jobs firstObject] jobId] error:&error], @"%@", error);
	XCTAssertTrue([self ended:byTimer engine:engine]);
	XCTAssertEqual([[self rows:@"WFEventSubscription" engine:engine] count], (NSUInteger)0, @"the message stopped");
}

/* A parallel multiple catch event fires once every part has. */
- (void)testAParallelMultipleCatchWaitsForEveryPart
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self multiple:^(WFDefinitionBuilder *b) {
		[[b addMessageCatch:@"wait.1" message:@"paid"] addSignalCatch:@"wait.2" signal:@"shipped"];
	} count:2 parallel:YES] engine:engine variables:nil];
	XCTAssertTrue([engine.runtimeService correlateMessage:@"paid" processInstanceId:pid variables:@{ @"a": @1 }
	                                                error:&error], @"%@", error);
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"wait" ], @"still waiting for the signal");
	XCTAssertFalse([engine.runtimeService correlateMessage:@"paid" processInstanceId:pid variables:nil
	                                                 error:&error], @"each part once");
	XCTAssertTrue([engine.runtimeService signal:@"shipped" variables:nil error:&error], @"%@", error);
	XCTAssertTrue([self ended:pid engine:engine]);
}

/* A multiple boundary event: any part interrupts; with parallelMultiple,
 * the last. */
- (void)testMultipleBoundaryEvents
{
	for (NSNumber *parallel in @[ @NO, @YES ]) {
		NSError *error = nil;
		WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"recallable"];
		[[[[b addStart:@"start"] addUserTask:@"work" name:@"Work" assignee:@"ann"] addEnd:@"end"] addEnd:@"stopped"];
		[b addBoundaryMessage:@"stop.1" onTask:@"work" message:@"cancel" interrupting:YES];
		[b addBoundarySignal:@"stop.2" onTask:@"work" signal:@"recall" interrupting:YES];
		[b combineEvents:@[ @"stop.1", @"stop.2" ] asEvent:@"stop" parallel:[parallel boolValue]];
		[[[b connect:@"start" to:@"work"] connect:@"work" to:@"end"] connect:@"stop" to:@"stopped"];
		WFProcessEngine *engine = [self engineWithHandler:nil];
		NSString *pid = [self run:[b build:&error] engine:engine variables:nil];
		XCTAssertTrue([engine.runtimeService signal:@"recall" variables:nil error:&error], @"%@", error);
		if ([parallel boolValue]) {
			XCTAssertEqualObjects([self active:pid engine:engine], @[ @"work" ]);
			XCTAssertTrue([engine.runtimeService correlateMessage:@"cancel" processInstanceId:pid variables:nil
			                                                error:&error], @"%@", error);
		}
		XCTAssertTrue([self ended:pid engine:engine], @"parallel %@", parallel);
		XCTAssertEqual([[engine.taskService tasksForProcessInstance:pid] count], (NSUInteger)0);
		NSArray *ended = [[engine.historyService historicActivityInstancesForProcessInstance:pid]
			valueForKey:@"activityId"];
		XCTAssertTrue([ended containsObject:@"stopped"]);
	}
}

/* A multiple throw throws every part: here the message goes to the
 * engine's delegate, and the signal to the instance waiting for it. */
- (void)testAMultipleThrowThrowsEveryPart
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	WFMessageRecorder *recorder = [[WFMessageRecorder alloc] init];
	engine.delegate = recorder;
	[self deploy:[self waitForSignal:@"listener" signal:@"shipped"] engine:engine];
	NSString *waiting = [engine.runtimeService startProcessInstanceByKey:@"listener" variables:nil
	                                                               error:&error].processInstanceId;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"announce"];
	[[[b addStart:@"start"] addMessageEnd:@"done.1" message:@"paid"] addSignalEnd:@"done.2" signal:@"shipped"];
	[b combineEvents:@[ @"done.1", @"done.2" ] asEvent:@"done" parallel:NO];
	[b connect:@"start" to:@"done"];
	NSString *thrower = [self run:[b build:&error] engine:engine variables:nil];
	XCTAssertTrue([self ended:thrower engine:engine]);
	XCTAssertTrue([self ended:waiting engine:engine], @"the signal was broadcast");
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5.0];
	while ([deadline timeIntervalSinceNow] > 0 && [[recorder messages] count] == 0) {
		[NSThread sleepForTimeInterval:0.02];
	}
	XCTAssertEqualObjects([recorder messages], @[ @"paid" ]);
}

/* A multiple catch event's conditional part fires it once its condition
 * holds, as its message part would. */
- (void)testAMultipleCatchMayWaitForACondition
{
	NSError *error = nil;
	WFProcessDefinition *definition = [self multiple:^(WFDefinitionBuilder *b) {
		[[b addMessageCatch:@"wait.1" message:@"paid"] addConditionalCatch:@"wait.2" condition:@"stock > 0"];
	} count:2 parallel:NO];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *byCondition = [self run:definition engine:engine variables:@{ @"stock": @0 }];
	XCTAssertEqualObjects([self active:byCondition engine:engine], @[ @"wait" ]);
	XCTAssertTrue([engine.runtimeService setVariables:@{ @"stock": @2 } processInstanceId:byCondition
	                                            error:&error], @"%@", error);
	XCTAssertTrue([self ended:byCondition engine:engine]);

	NSString *byMessage = [engine.runtimeService startProcessInstanceByKey:@"multiple" variables:@{ @"stock": @0 }
	                                                                 error:&error].processInstanceId;
	XCTAssertTrue([engine.runtimeService correlateMessage:@"paid" processInstanceId:byMessage variables:nil
	                                                error:&error], @"%@", error);
	XCTAssertTrue([self ended:byMessage engine:engine]);
	XCTAssertEqual([[self rows:@"WFEventSubscription" engine:engine] count], (NSUInteger)0);

	NSString *atOnce = [engine.runtimeService startProcessInstanceByKey:@"multiple" variables:@{ @"stock": @1 }
	                                                              error:&error].processInstanceId;
	XCTAssertTrue([self ended:atOnce engine:engine], @"holding already, it does not wait");
}

/* A multiple end event throws its signal, then terminates the instance
 * with every path in it. */
- (void)testAMultipleEndSignalsThenTerminates
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	[self deploy:[self waitForSignal:@"listener" signal:@"shipped"] engine:engine];
	NSString *waiting = [engine.runtimeService startProcessInstanceByKey:@"listener" variables:nil
	                                                               error:&error].processInstanceId;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"closing"];
	[[[[[b addStart:@"start"] addParallel:@"fork"] addUserTask:@"work" name:@"Work" assignee:@"ann"] addEnd:@"end"]
		addSignalEnd:@"done.1" signal:@"shipped"];
	[b addTerminateEnd:@"done.2"];
	[b combineEvents:@[ @"done.1", @"done.2" ] asEvent:@"done" parallel:NO];
	[[[[b connect:@"start" to:@"fork"] connect:@"fork" to:@"work"] connect:@"fork" to:@"done"] connect:@"work" to:@"end"];
	NSString *closing = [self run:[b build:&error] engine:engine variables:nil];
	XCTAssertTrue([self ended:closing engine:engine], @"terminated");
	XCTAssertEqual([[engine.taskService tasksForProcessInstance:closing] count], (NSUInteger)0);
	XCTAssertTrue([self ended:waiting engine:engine], @"the signal was broadcast");
}

/* A multiple end event with an error part throws the error, which a
 * boundary event catches, after its message part has gone out. */
- (void)testAMultipleEndThrowsItsError
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	WFMessageRecorder *recorder = [[WFMessageRecorder alloc] init];
	engine.delegate = recorder;
	NSString *xml =
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" id=\"d\">"
		 @"<bpmn:message id=\"M\" name=\"failed\"/><bpmn:error id=\"E\" errorCode=\"broken\"/>"
		 @"<bpmn:process id=\"faulty\" isExecutable=\"true\"><bpmn:startEvent id=\"s\"/>"
		 @"<bpmn:subProcess id=\"sub\"><bpmn:startEvent id=\"in\"/>"
		 @"<bpmn:endEvent id=\"fail\"><bpmn:messageEventDefinition messageRef=\"M\"/>"
		 @"<bpmn:errorEventDefinition errorRef=\"E\"/></bpmn:endEvent>"
		 @"<bpmn:sequenceFlow id=\"i1\" sourceRef=\"in\" targetRef=\"fail\"/></bpmn:subProcess>"
		 @"<bpmn:boundaryEvent id=\"caught\" attachedToRef=\"sub\"><bpmn:errorEventDefinition errorRef=\"E\"/>"
		 @"</bpmn:boundaryEvent>"
		 @"<bpmn:endEvent id=\"ok\"/><bpmn:endEvent id=\"handled\"/>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"sub\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"sub\" targetRef=\"ok\"/>"
		 @"<bpmn:sequenceFlow id=\"f3\" sourceRef=\"caught\" targetRef=\"handled\"/>"
		 @"</bpmn:process></bpmn:definitions>";
	XCTAssertNotNil([engine.repositoryService deployResources:@{ @"faulty.bpmn": [xml dataUsingEncoding:NSUTF8StringEncoding] }
	                                                     name:@"faulty" filterDuplicates:NO error:&error], @"%@", error);
	NSString *pid = [engine.runtimeService startProcessInstanceByKey:@"faulty" variables:nil
	                                                           error:&error].processInstanceId;
	XCTAssertNotNil(pid, @"%@", error);
	XCTAssertTrue([self ended:pid engine:engine]);
	NSArray *ended = [[engine.historyService historicActivityInstancesForProcessInstance:pid] valueForKey:@"activityId"];
	XCTAssertTrue([ended containsObject:@"handled"], @"%@", ended);
	XCTAssertFalse([ended containsObject:@"ok"], @"%@", ended);
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5.0];
	while ([deadline timeIntervalSinceNow] > 0 && [[recorder messages] count] == 0) {
		[NSThread sleepForTimeInterval:0.02];
	}
	XCTAssertEqualObjects([recorder messages], @[ @"failed" ]);
}

/* Behind an event-based gateway, a multiple event's first part wins the
 * race as any event would. */
- (void)testAMultipleEventBehindAnEventBasedGateway
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"race"];
	[[[[b addStart:@"start"] addEventBased:@"choice"] addMessageCatch:@"either.1" message:@"a"]
		addSignalCatch:@"either.2" signal:@"b"];
	[b combineEvents:@[ @"either.1", @"either.2" ] asEvent:@"either" parallel:NO];
	[[[b addTimerCatch:@"late" duration:3600] addEnd:@"won"] addEnd:@"lost"];
	[[[b connect:@"start" to:@"choice"] connect:@"choice" to:@"either"] connect:@"choice" to:@"late"];
	[[b connect:@"either" to:@"won"] connect:@"late" to:@"lost"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	NSString *pid = [self run:[b build:&error] engine:engine variables:nil];
	XCTAssertTrue([engine.runtimeService signal:@"b" variables:nil error:&error], @"%@", error);
	XCTAssertTrue([self ended:pid engine:engine]);
	XCTAssertEqual([[self rows:@"WFEventSubscription" engine:engine] count], (NSUInteger)0);
	XCTAssertEqual([[self rows:@"WFJob" engine:engine] count], (NSUInteger)0);
}

/* orders: a multiple start of the message order, the signal paid and an
 * hour's timer -> handle (a user task) -> end. */
- (WFProcessDefinition *)multipleStart:(BOOL)parallel
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"orders"];
	[[[b addMessageStart:@"start.1" message:@"order"] addSignalStart:@"start.2" signal:@"paid"]
		addTimerStart:@"start.3" duration:3600];
	[b combineEvents:@[ @"start.1", @"start.2", @"start.3" ] asEvent:@"start" parallel:parallel];
	[[b addUserTask:@"handle" name:@"Handle" assignee:@"ann"] addEnd:@"end"];
	[[b connect:@"start" to:@"handle"] connect:@"handle" to:@"end"];
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

/* The process instances there are, running or not. */
- (NSSet *)instances:(WFProcessEngine *)engine
{
	return [NSSet setWithArray:[[self rows:@"WFExecution" engine:engine] valueForKey:@"processInstanceId"]];
}

/* Any part of a multiple start event starts an instance. */
- (void)testAMultipleStartStartsOnAnyPart
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	[self deploy:[self multipleStart:NO] engine:engine];
	XCTAssertTrue([engine.runtimeService correlateMessage:@"order" businessKey:@"o1" correlationKeys:nil
	                                            variables:nil error:&error], @"%@", error);
	XCTAssertTrue([engine.runtimeService signal:@"paid" variables:nil error:&error], @"%@", error);
	NSString *definitionId = [engine.repositoryService latestDefinitionForKey:@"orders" error:&error].definitionId;
	NSArray *jobs = [engine.managementService jobsForDefinition:definitionId];
	XCTAssertEqual([jobs count], (NSUInteger)1);
	XCTAssertTrue([engine.managementService executeJob:[[jobs firstObject] jobId] error:&error], @"%@", error);
	XCTAssertEqual([[self instances:engine] count], (NSUInteger)3);
	XCTAssertEqual([[engine.taskService tasksForAssignee:@"ann"] count], (NSUInteger)3, @"each passed the start");
	XCTAssertEqual([[self rows:@"WFEventSubscription" engine:engine] count], (NSUInteger)2,
		@"the message and the signal go on starting instances");
}

/* A parallel multiple start: the first part creates the instance, which
 * waits at the start for the others; a part some instance waits for goes
 * to it -- a message to the one it correlates with, a signal or the timer
 * to each -- and only a part none waits for starts another. */
- (void)testAParallelMultipleStartWaitsForEveryPart
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	[self deploy:[self multipleStart:YES] engine:engine];
	XCTAssertTrue([engine.runtimeService correlateMessage:@"order" businessKey:@"o1" correlationKeys:nil
	                                            variables:@{ @"item": @"tea" } error:&error], @"%@", error);
	NSString *first = [[self instances:engine] anyObject];
	XCTAssertEqualObjects([self active:first engine:engine], @[ @"start" ], @"it waits at its start");
	XCTAssertTrue([engine.runtimeService correlateMessage:@"order" businessKey:@"o2" correlationKeys:nil
	                                            variables:nil error:&error], @"%@", error);
	XCTAssertEqual([[self instances:engine] count], (NSUInteger)2, @"the first does not wait for an order");
	XCTAssertTrue([engine.runtimeService signal:@"paid" variables:@{ @"paidBy": @"card" } error:&error], @"%@", error);
	XCTAssertEqual([[self instances:engine] count], (NSUInteger)2, @"both waited for the signal");
	XCTAssertEqual([[engine.taskService tasksForAssignee:@"ann"] count], (NSUInteger)0, @"and still for the timer");

	NSString *definitionId = [engine.repositoryService latestDefinitionForKey:@"orders" error:&error].definitionId;
	NSArray *jobs = [engine.managementService jobsForDefinition:definitionId];
	XCTAssertEqual([jobs count], (NSUInteger)1);
	XCTAssertTrue([engine.managementService executeJob:[[jobs firstObject] jobId] error:&error], @"%@", error);
	XCTAssertEqual([[self instances:engine] count], (NSUInteger)2, @"the timer went to both");
	XCTAssertEqual([[engine.taskService tasksForAssignee:@"ann"] count], (NSUInteger)2);
	XCTAssertEqualObjects([self active:first engine:engine], @[ @"handle" ]);
	NSDictionary *variables = [engine.runtimeService variablesForProcessInstance:first error:&error];
	XCTAssertEqualObjects([variables objectForKey:@"item"], @"tea");
	XCTAssertEqualObjects([variables objectForKey:@"paidBy"], @"card");

	/* Now none waits: the signal starts an instance, which the order
	 * then reaches. */
	XCTAssertTrue([engine.runtimeService signal:@"paid" variables:nil error:&error], @"%@", error);
	XCTAssertEqual([[self instances:engine] count], (NSUInteger)3);
	XCTAssertTrue([engine.runtimeService correlateMessage:@"order" businessKey:nil correlationKeys:nil
	                                            variables:nil error:&error], @"%@", error);
	XCTAssertEqual([[self instances:engine] count], (NSUInteger)3, @"exactly one recipient: the waiting instance");
	NSMutableSet *third = [[self instances:engine] mutableCopy];
	[third minusSet:[NSSet setWithArray:[[engine.taskService tasksForAssignee:@"ann"] valueForKey:@"processInstanceId"]]];
	XCTAssertEqual([third count], (NSUInteger)1);
	XCTAssertEqualObjects([self active:[third anyObject] engine:engine], @[ @"start" ], @"waiting for the timer");
}

/* Started by the API, an instance passes a parallel multiple start as any. */
- (void)testAParallelMultipleStartPassedWhenStartedByKey
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	[self deploy:[self multipleStart:YES] engine:engine];
	NSString *pid = [engine.runtimeService startProcessInstanceByKey:@"orders" variables:nil
	                                                           error:&error].processInstanceId;
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"handle" ]);
}

- (void)testReadsAndWritesMultipleEvents
{
	NSError *error = nil;
	NSString *xml =
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" id=\"d\">"
		 @"<bpmn:message id=\"M\" name=\"paid\"/><bpmn:signal id=\"S\" name=\"shipped\"/>"
		 @"<bpmn:process id=\"p\" isExecutable=\"true\"><bpmn:startEvent id=\"s\"/>"
		 @"<bpmn:intermediateCatchEvent id=\"wait\" parallelMultiple=\"true\">"
		 @"<bpmn:messageEventDefinition messageRef=\"M\"/><bpmn:signalEventDefinition signalRef=\"S\"/>"
		 @"<bpmn:timerEventDefinition><bpmn:timeDuration>PT1H</bpmn:timeDuration></bpmn:timerEventDefinition>"
		 @"</bpmn:intermediateCatchEvent>"
		 @"<bpmn:endEvent id=\"e\"><bpmn:messageEventDefinition messageRef=\"M\"/>"
		 @"<bpmn:signalEventDefinition signalRef=\"S\"/></bpmn:endEvent>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"wait\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"wait\" targetRef=\"e\"/></bpmn:process></bpmn:definitions>";
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:xml error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertNotNil(again, @"%@\n%@", error, written);
	for (WFProcessDefinition *each in @[ definition, again ]) {
		WFEvent *wait = (WFEvent *)[each nodeWithId:@"wait"];
		XCTAssertEqual(wait.trigger, WFEventTriggerMultiple, @"%@", written);
		XCTAssertTrue(wait.isParallelMultiple);
		XCTAssertEqualObjects([wait.parts valueForKey:@"elementId"], (@[ @"wait", @"wait", @"wait" ]));
		XCTAssertEqualObjects([[wait.parts objectAtIndex:0] messageName], @"paid");
		XCTAssertEqualObjects([[wait.parts objectAtIndex:1] signalName], @"shipped");
		XCTAssertEqual([[wait.parts objectAtIndex:2] trigger], WFEventTriggerTimer);
		WFEvent *end = (WFEvent *)[each nodeWithId:@"e"];
		XCTAssertEqual(end.trigger, WFEventTriggerMultiple);
		XCTAssertFalse(end.isParallelMultiple);
		XCTAssertNil([each nodeWithId:@"wait#0"], @"the parts are not nodes");
	}
	NSString *starting = [xml stringByReplacingOccurrencesOfString:@"<bpmn:startEvent id=\"s\"/>"
		withString:@"<bpmn:startEvent id=\"s\" parallelMultiple=\"true\"><bpmn:messageEventDefinition messageRef=\"M\"/>"
		           @"<bpmn:signalEventDefinition signalRef=\"S\"/></bpmn:startEvent>"];
	definition = [WFBpmnReader definitionFromXMLString:starting error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertNotNil(again, @"%@\n%@", error, written);
	for (WFProcessDefinition *each in @[ definition, again ]) {
		WFEvent *start = [each startEvent];
		XCTAssertEqualObjects(start.elementId, @"s", @"%@", written);
		XCTAssertEqual(start.trigger, WFEventTriggerMultiple);
		XCTAssertTrue(start.isParallelMultiple);
		XCTAssertEqualObjects([[start.parts objectAtIndex:0] messageName], @"paid");
		XCTAssertEqualObjects([[start.parts objectAtIndex:1] signalName], @"shipped");
	}

	NSDictionary *refused = @{
		[xml stringByReplacingOccurrencesOfString:@"<bpmn:startEvent id=\"s\"/>"
			withString:@"<bpmn:startEvent id=\"s\" parallelMultiple=\"true\">"
			           @"<bpmn:timerEventDefinition><bpmn:timeDuration>PT1H</bpmn:timeDuration></bpmn:timerEventDefinition>"
			           @"<bpmn:timerEventDefinition><bpmn:timeDuration>PT2H</bpmn:timeDuration></bpmn:timerEventDefinition>"
			           @"</bpmn:startEvent>"]: @"one timer at most",
		[xml stringByReplacingOccurrencesOfString:@"<bpmn:endEvent id=\"e\">"
			withString:@"<bpmn:endEvent id=\"e\" parallelMultiple=\"true\">"]: @"parallel multiple is for a catch",
		[xml stringByReplacingOccurrencesOfString:@"<bpmn:endEvent id=\"e\"><bpmn:messageEventDefinition messageRef=\"M\"/>"
			withString:@"<bpmn:endEvent id=\"e\"><bpmn:timerEventDefinition><bpmn:timeDuration>PT1H</bpmn:timeDuration>"
			           @"</bpmn:timerEventDefinition>"]: @"a multiple end event throws messages",
		[xml stringByReplacingOccurrencesOfString:@"<bpmn:endEvent id=\"e\"><bpmn:messageEventDefinition messageRef=\"M\"/>"
			withString:@"<bpmn:endEvent id=\"e\"><bpmn:terminateEventDefinition/><bpmn:errorEventDefinition/>"]:
			@"one escalation, compensation, error, terminate or cancel at most",
		[xml stringByReplacingOccurrencesOfString:@"<bpmn:signalEventDefinition signalRef=\"S\"/><bpmn:timerEventDefinition>"
			withString:@"<bpmn:conditionalEventDefinition><bpmn:condition>a</bpmn:condition></bpmn:conditionalEventDefinition>"
			           @"<bpmn:conditionalEventDefinition><bpmn:condition>b</bpmn:condition></bpmn:conditionalEventDefinition>"
			           @"<bpmn:timerEventDefinition>"]: @"one condition at most",
		[xml stringByReplacingOccurrencesOfString:@"<bpmn:startEvent id=\"s\"/>"
			withString:@"<bpmn:startEvent id=\"s\" parallelMultiple=\"true\"><bpmn:messageEventDefinition messageRef=\"M\"/>"
			           @"<bpmn:conditionalEventDefinition><bpmn:condition>a</bpmn:condition></bpmn:conditionalEventDefinition>"
			           @"</bpmn:startEvent>"]: @"has no condition",
	};
	for (NSString *document in refused) {
		XCTAssertNil([WFBpmnReader definitionFromXMLString:document error:&error], @"%@", document);
		XCTAssertTrue([[error localizedDescription] rangeOfString:[refused objectForKey:document]].location != NSNotFound,
			@"%@", error);
	}
}
