/* Included into a class of each backend's suite: see WFTestCase.h. */

/* A user task with a compensation handler, itself a user task. */
- (void)add:(NSString *)task undoneBy:(NSString *)handler to:(WFDefinitionBuilder *)b
{
	[[b addUserTask:task name:task assignee:@"ann"] addUserTask:handler name:handler assignee:@"ann"];
	[b addBoundaryCompensation:[@"undo_" stringByAppendingString:task] onTask:task handler:handler];
}

- (id<WFCondition>)when:(NSString *)feel
{
	NSError *error = nil;
	WFFeelExpression *expression = [WFFeelExpression expressionWithString:feel error:&error];
	XCTAssertNotNil(expression, @"%@", error);
	return expression;
}

/* start -> booking (a transaction, built by inner) -> done -> end, and
 * from its cancel boundary -> cancelled -> end. */
- (WFProcessDefinition *)booking:(WFDefinitionBuilder *)inner
{
	NSError *error = nil;
	WFProcessDefinition *scope = [inner build:&error];
	XCTAssertNotNil(scope, @"%@", error);
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"booking"];
	[[[b addStart:@"start"] addTransaction:@"booking" name:@"Booking" inner:scope]
		addBoundaryCancel:@"onCancel" onTask:@"booking"];
	[[b addUserTask:@"done" name:@"Done" assignee:@"ann"] addUserTask:@"cancelled" name:@"Cancelled"
		assignee:@"ann"];
	[[[b addEnd:@"end"] connect:@"start" to:@"booking"] connect:@"booking" to:@"done"];
	[[[b connect:@"done" to:@"end"] connect:@"onCancel" to:@"cancelled"] connect:@"cancelled" to:@"end"];
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

/* book -> charge -> confirm, a gateway: cancel (cancel end) or not (end). */
- (WFDefinitionBuilder *)bookAndCharge
{
	WFDefinitionBuilder *inner = [WFDefinitionBuilder process:@"booking"];
	[inner addStart:@"s"];
	[self add:@"book" undoneBy:@"cancelBooking" to:inner];
	[self add:@"charge" undoneBy:@"refund" to:inner];
	[[[inner addExclusive:@"confirm" defaultFlow:@"toEnd"] addCancelEnd:@"cancel"] addEnd:@"e"];
	[[[inner connect:@"s" to:@"book"] connect:@"book" to:@"charge"] connect:@"charge" to:@"confirm"];
	[inner connect:@"confirm" to:@"cancel" flowId:@"toCancel" condition:[self when:@"cancel = true"]];
	[inner connect:@"confirm" to:@"e" flowId:@"toEnd" condition:nil];
	return inner;
}

- (void)testACompletedTransactionLeavesNormally
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self booking:[self bookAndCharge]] engine:engine variables:@{ @"cancel": @NO }];
	[self complete:@"book" of:pid engine:engine variables:nil];
	[self complete:@"charge" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"done" ]);
	[self complete:@"done" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
}

- (void)testACancelCompensatesNewestFirstThenLeavesThroughTheBoundary
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self booking:[self bookAndCharge]] engine:engine variables:@{ @"cancel": @YES }];
	[self complete:@"book" of:pid engine:engine variables:nil];
	[self complete:@"charge" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"refund" ]);
	[self complete:@"refund" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelBooking" ]);
	[self complete:@"cancelBooking" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelled" ]);
	XCTAssertEqual([[self rows:@"WFEventSubscription" engine:engine] count], (NSUInteger)0);
	[self complete:@"cancelled" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);

	NSMutableDictionary *history = [NSMutableDictionary dictionary];
	for (WFHistoricActivityInstance *activity in
	     [engine.historyService historicActivityInstancesForProcessInstance:pid]) {
		[history setObject:activity forKey:activity.activityId];
	}
	XCTAssertEqualObjects([[history objectForKey:@"booking"] activityType], @"transaction");
	XCTAssertTrue([[history objectForKey:@"booking"] isCanceled]);
	XCTAssertFalse([[history objectForKey:@"cancel"] isCanceled]);
	XCTAssertNotNil([[history objectForKey:@"onCancel"] endTime]);
}

/* A cancel interrupts what else runs in the transaction, which is not
 * compensated; a subprocess in it that completed is. */
- (void)testACancelInterruptsTheOtherPaths
{
	NSError *error = nil;
	WFDefinitionBuilder *nested = [WFDefinitionBuilder process:@"hotel"];
	[nested addStart:@"hs"];
	[self add:@"reserve" undoneBy:@"release" to:nested];
	[[nested addEnd:@"he"] connect:@"hs" to:@"reserve"];
	[nested connect:@"reserve" to:@"he"];
	WFDefinitionBuilder *inner = [WFDefinitionBuilder process:@"booking"];
	[[inner addStart:@"s"] addParallel:@"fork"];
	[inner addSubProcess:@"hotel" name:@"Hotel" inner:[nested build:&error]];
	[self add:@"book" undoneBy:@"cancelBooking" to:inner];
	[[inner addCancelEnd:@"cancel"] addEnd:@"e"];
	[[[inner connect:@"s" to:@"fork"] connect:@"fork" to:@"hotel"] connect:@"hotel" to:@"book"];
	[[[inner connect:@"book" to:@"cancel"] addUserTask:@"approve" name:@"Approve" assignee:@"ann"]
		connect:@"fork" to:@"approve"];
	[inner connect:@"approve" to:@"e"];
	[self add:@"pay" undoneBy:@"repay" to:inner];
	[[inner connect:@"fork" to:@"pay"] addEnd:@"e2"];
	[inner connect:@"pay" to:@"e2"];

	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self booking:inner] engine:engine variables:nil];
	[self complete:@"reserve" of:pid engine:engine variables:nil];
	[self complete:@"book" of:pid engine:engine variables:nil];
	/* pay never completed, so it is not undone; approve is gone. */
	XCTAssertNil([self task:@"approve" of:pid engine:engine]);
	XCTAssertNil([self task:@"pay" of:pid engine:engine]);
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelBooking" ]);
	[self complete:@"cancelBooking" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"release" ]);
	[self complete:@"release" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelled" ]);
}

- (void)testACancelWithNothingToCompensateLeavesAtOnce
{
	WFDefinitionBuilder *inner = [WFDefinitionBuilder process:@"booking"];
	[[[inner addStart:@"s"] addCancelEnd:@"cancel"] connect:@"s" to:@"cancel"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self booking:inner] engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelled" ]);
}

/* One instance's cancel cancels them all; what that instance completed is
 * compensated. */
- (void)testACancelInOneInstanceCancelsEveryInstance
{
	WFDefinitionBuilder *inner = [WFDefinitionBuilder process:@"booking"];
	[inner addStart:@"s"];
	[self add:@"book" undoneBy:@"cancelBooking" to:inner];
	[[[inner addExclusive:@"confirm" defaultFlow:@"toEnd"] addCancelEnd:@"cancel"] addEnd:@"e"];
	[[[inner connect:@"s" to:@"book"] connect:@"book" to:@"confirm"]
		connect:@"confirm" to:@"cancel" flowId:@"toCancel" condition:[self when:@"abort = true"]];
	[inner connect:@"confirm" to:@"e" flowId:@"toEnd" condition:nil];
	NSError *error = nil;
	WFProcessDefinition *scope = [inner build:&error];
	XCTAssertNotNil(scope, @"%@", error);
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"bookings"];
	[[[b addStart:@"start"] addTransaction:@"booking" name:@"Booking" inner:scope]
		addBoundaryCancel:@"onCancel" onTask:@"booking"];
	[[[b addUserTask:@"cancelled" name:@"Cancelled" assignee:@"ann"] addEnd:@"end"] addEnd:@"cancelEnd"];
	[[[b connect:@"start" to:@"booking"] connect:@"booking" to:@"end"] connect:@"onCancel" to:@"cancelled"];
	[b connect:@"cancelled" to:@"cancelEnd"];
	[b setMultiInstanceSequential:NO loopCardinality:@"3" collection:nil elementVariable:nil
	          completionCondition:nil forElement:@"booking"];
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);

	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:definition engine:engine variables:@{ @"abort": @NO }];
	XCTAssertEqual([[engine.taskService tasksForProcessInstance:pid] count], (NSUInteger)3);
	[self complete:@"book" of:pid engine:engine variables:@{ @"abort": @YES }];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelBooking" ]);
	XCTAssertEqual([[engine.taskService tasksForProcessInstance:pid] count], (NSUInteger)1);
	[self complete:@"cancelBooking" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelled" ]);
}

/* asyncBefore on the cancel boundary: the transaction is canceled at
 * once, and a job compensates and leaves. */
- (void)testAnAsyncCancelBoundaryCompensatesInAJob
{
	NSError *error = nil;
	WFProcessDefinition *scope = [[self bookAndCharge] build:&error];
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"booking"];
	[[[b addStart:@"start"] addTransaction:@"booking" name:@"Booking" inner:scope]
		addBoundaryCancel:@"onCancel" onTask:@"booking"];
	[[[b addEnd:@"end"] addUserTask:@"cancelled" name:@"Cancelled" assignee:@"ann"] addEnd:@"cancelEnd"];
	[[[b connect:@"start" to:@"booking"] connect:@"booking" to:@"end"] connect:@"onCancel" to:@"cancelled"];
	[b connect:@"cancelled" to:@"cancelEnd"];
	[b setAsyncBefore:YES asyncAfter:NO exclusive:YES forElement:@"onCancel"];
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);

	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	NSString *pid = [self run:definition engine:engine variables:@{ @"cancel": @YES }];
	[self complete:@"book" of:pid engine:engine variables:nil];
	[self complete:@"charge" of:pid engine:engine variables:nil];
	XCTAssertNil([self task:@"refund" of:pid engine:engine]);
	WFJob *job = [[engine.managementService jobsForProcessInstance:pid] lastObject];
	XCTAssertNotNil(job);
	XCTAssertTrue([engine.managementService executeJob:job.jobId error:&error], @"%@", error);
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"refund" ]);
	[self complete:@"refund" of:pid engine:engine variables:nil];
	[self complete:@"cancelBooking" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelled" ]);
}

- (void)testBuildRefusesMisplacedCancelEvents
{
	NSError *error = nil;
	/* A cancel end event in a plain subprocess. */
	WFDefinitionBuilder *inner = [WFDefinitionBuilder process:@"sub"];
	[[[inner addStart:@"s"] addCancelEnd:@"cancel"] connect:@"s" to:@"cancel"];
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"p"];
	[[[b addStart:@"start"] addSubProcess:@"sub" name:@"Sub" inner:[inner build:&error]] addEnd:@"end"];
	[[b connect:@"start" to:@"sub"] connect:@"sub" to:@"end"];
	XCTAssertNil([b build:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"only be in a transaction"].location != NSNotFound,
		@"%@", error);

	/* A transaction that cancels without a cancel boundary event. */
	b = [WFDefinitionBuilder process:@"p"];
	[[[b addStart:@"start"] addTransaction:@"sub" name:@"Sub" inner:[inner build:&error]] addEnd:@"end"];
	[[b connect:@"start" to:@"sub"] connect:@"sub" to:@"end"];
	XCTAssertNil([b build:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"needs a cancel boundary"].location != NSNotFound,
		@"%@", error);

	/* A cancel boundary event on a task. */
	b = [WFDefinitionBuilder process:@"p"];
	[[[b addStart:@"start"] addUserTask:@"t" name:@"T" assignee:nil] addEnd:@"end"];
	[[b addBoundaryCancel:@"c" onTask:@"t"] connect:@"start" to:@"t"];
	[[b connect:@"t" to:@"end"] connect:@"c" to:@"end"];
	XCTAssertNil([b build:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"only be on a transaction"].location != NSNotFound,
		@"%@", error);
}

- (NSString *)modelerTransaction:(NSString *)tag boundary:(NSString *)boundary
{
	return [NSString stringWithFormat:
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" id=\"d\">"
		 @"<bpmn:process id=\"p\" isExecutable=\"true\">"
		 @"<bpmn:startEvent id=\"s\"/>"
		 @"<bpmn:%@ id=\"tx\" name=\"Book trip\">"
		  @"<bpmn:startEvent id=\"ts\"/>"
		  @"<bpmn:userTask id=\"book\"/>"
		  @"<bpmn:boundaryEvent id=\"undoBook\" attachedToRef=\"book\"><bpmn:compensateEventDefinition/></bpmn:boundaryEvent>"
		  @"<bpmn:userTask id=\"unbook\" isForCompensation=\"true\"/>"
		  @"<bpmn:endEvent id=\"te\"><bpmn:cancelEventDefinition/></bpmn:endEvent>"
		  @"<bpmn:sequenceFlow id=\"t1\" sourceRef=\"ts\" targetRef=\"book\"/>"
		  @"<bpmn:sequenceFlow id=\"t2\" sourceRef=\"book\" targetRef=\"te\"/>"
		  @"<bpmn:association id=\"a1\" associationDirection=\"One\" sourceRef=\"undoBook\" targetRef=\"unbook\"/>"
		 @"</bpmn:%@>"
		 @"%@"
		 @"<bpmn:endEvent id=\"e\"/>"
		 @"<bpmn:endEvent id=\"ce\"/>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"tx\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"tx\" targetRef=\"e\"/>"
		 @"<bpmn:sequenceFlow id=\"f3\" sourceRef=\"c\" targetRef=\"ce\"/>"
		 @"</bpmn:process></bpmn:definitions>", tag, tag, boundary];
}

- (void)testReadsAndWritesCamundaModelerTransactions
{
	NSError *error = nil;
	NSString *boundary = @"<bpmn:boundaryEvent id=\"c\" attachedToRef=\"tx\"><bpmn:cancelEventDefinition/></bpmn:boundaryEvent>";
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:
		[self modelerTransaction:@"transaction" boundary:boundary] error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	WFSubProcess *tx = (WFSubProcess *)[definition nodeWithId:@"tx"];
	XCTAssertTrue([tx isKindOfClass:[WFSubProcess class]] && tx.isTransaction);
	XCTAssertEqual([(WFEvent *)[definition nodeWithId:@"c"] trigger], WFEventTriggerCancel);
	XCTAssertEqual([(WFEvent *)[tx.innerDefinition nodeWithId:@"te"] trigger], WFEventTriggerCancel);

	NSString *xml = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	XCTAssertNotNil(xml, @"%@", error);
	XCTAssertTrue([xml rangeOfString:@"<bpmn:transaction"].location != NSNotFound, @"%@", xml);
	XCTAssertTrue([xml rangeOfString:@"cancelEventDefinition"].location != NSNotFound, @"%@", xml);
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:xml error:&error];
	XCTAssertNotNil(again, @"%@", error);
	[self assertDefinition:definition matches:again];
	XCTAssertTrue([(WFSubProcess *)[again nodeWithId:@"tx"] isTransaction]);

	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:definition engine:engine variables:nil];
	[self complete:@"book" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"unbook" ]);
	[self complete:@"unbook" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);

	/* The cancel end event needs the transaction, and the transaction
	 * the boundary event. */
	XCTAssertNil([WFBpmnReader definitionFromXMLString:[self modelerTransaction:@"subProcess" boundary:boundary]
	                                             error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"only be in a transaction"].location != NSNotFound,
		@"%@", error);
	NSString *none = [[self modelerTransaction:@"transaction" boundary:@""]
		stringByReplacingOccurrencesOfString:@"<bpmn:sequenceFlow id=\"f3\" sourceRef=\"c\" targetRef=\"ce\"/>"
		withString:@"<bpmn:sequenceFlow id=\"f3\" sourceRef=\"tx\" targetRef=\"ce\"/>"];
	XCTAssertNil([WFBpmnReader definitionFromXMLString:none error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"needs a cancel boundary"].location != NSNotFound,
		@"%@", error);
	NSString *notInterrupting = [boundary stringByReplacingOccurrencesOfString:@"attachedToRef=\"tx\""
		withString:@"attachedToRef=\"tx\" cancelActivity=\"false\""];
	XCTAssertNil([WFBpmnReader definitionFromXMLString:
		[self modelerTransaction:@"transaction" boundary:notInterrupting] error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"always interrupts"].location != NSNotFound,
		@"%@", error);
}

/* A subprocess in the transaction that completed is compensated by its
 * compensation event subprocess, over its variables as they were. */
- (void)testACancelRunsACompletedSubprocessCompensationEventSubprocess
{
	NSError *error = nil;
	WFDefinitionBuilder *handler = [WFDefinitionBuilder process:@"undoHotel"];
	handler.eventSubProcess = YES;
	[[[handler addCompensationStart:@"cs"] addUserTask:@"cancelRoom" name:@"Cancel room" assignee:@"ann"]
		addEnd:@"ce"];
	[[handler connect:@"cs" to:@"cancelRoom"] connect:@"cancelRoom" to:@"ce"];
	WFDefinitionBuilder *hotel = [WFDefinitionBuilder process:@"hotel"];
	[[[hotel addStart:@"hs"] addUserTask:@"reserve" name:@"Reserve" assignee:@"ann"] addEnd:@"he"];
	[[hotel connect:@"hs" to:@"reserve"] connect:@"reserve" to:@"he"];
	[hotel addEventSubProcess:@"undoHotel" name:@"Undo hotel" inner:[handler build:&error]];
	WFDefinitionBuilder *inner = [WFDefinitionBuilder process:@"booking"];
	[[[inner addStart:@"s"] addSubProcess:@"hotel" name:@"Hotel" inner:[hotel build:&error]]
		addCancelEnd:@"cancel"];
	[[inner connect:@"s" to:@"hotel"] connect:@"hotel" to:@"cancel"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self booking:inner] engine:engine variables:nil];
	[self complete:@"reserve" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelRoom" ]);
	[self complete:@"cancelRoom" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelled" ]);
}
