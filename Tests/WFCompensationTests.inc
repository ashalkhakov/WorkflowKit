/* Included into a class of each backend's suite: see WFTestCase.h. */

/* A user task with a compensation handler, itself a user task. */
- (void)add:(NSString *)task undoneBy:(NSString *)handler to:(WFDefinitionBuilder *)b
{
	[[b addUserTask:task name:task assignee:@"ann"] addUserTask:handler name:handler assignee:@"ann"];
	[b addBoundaryCompensation:[@"undo_" stringByAppendingString:task] onTask:task handler:handler];
}

/* start -> book -> charge -> undo (compensation throw of target) -> after -> end */
- (WFProcessDefinition *)trip:(NSString *)target
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"trip"];
	[b addStart:@"start"];
	[self add:@"book" undoneBy:@"cancelBooking" to:b];
	[self add:@"charge" undoneBy:@"refund" to:b];
	[[[b addCompensationThrow:@"undo" activity:target] addUserTask:@"after" name:@"After" assignee:@"ann"]
		addEnd:@"end"];
	[[[b connect:@"start" to:@"book"] connect:@"book" to:@"charge"] connect:@"charge" to:@"undo"];
	[[b connect:@"undo" to:@"after"] connect:@"after" to:@"end"];
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

- (void)testHandlersRunNewestFirstAndTheThrowerWaits
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self trip:nil] engine:engine variables:nil];
	[self complete:@"book" of:pid engine:engine variables:nil];
	[self complete:@"charge" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"refund" ]);
	[self complete:@"refund" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelBooking" ]);
	[self complete:@"cancelBooking" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
	/* Compensated once: nothing waits any more. */
	XCTAssertEqual([[self rows:@"WFEventSubscription" engine:engine] count], (NSUInteger)0);
}

- (void)testActivityRefCompensatesOnlyThatActivity
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self trip:@"book"] engine:engine variables:nil];
	[self complete:@"book" of:pid engine:engine variables:nil];
	[self complete:@"charge" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelBooking" ]);
	[self complete:@"cancelBooking" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
}

- (void)testNothingCompletedNothingToCompensate
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"early"];
	[[[b addStart:@"start"] addCompensationThrow:@"undo" activity:nil] addEnd:@"end"];
	[[b connect:@"start" to:@"undo"] connect:@"undo" to:@"end"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[b build:&error] engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
}

- (void)testAnInterruptedActivityIsNotCompensated
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"cut"];
	[b addStart:@"start"];
	[self add:@"book" undoneBy:@"cancelBooking" to:b];
	[[b addBoundaryTimer:@"late" onTask:@"book" duration:3600 interrupting:YES]
		addCompensationEnd:@"undo" activity:nil];
	[[b addEnd:@"end"] connect:@"start" to:@"book"];
	[[b connect:@"book" to:@"end"] connect:@"late" to:@"undo"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	NSString *pid = [self run:[b build:&error] engine:engine variables:nil];
	WFJob *timer = [[engine.managementService jobsForProcessInstance:pid] lastObject];
	XCTAssertTrue([engine.managementService executeJob:timer.jobId error:&error], @"%@", error);
	XCTAssertTrue([self ended:pid engine:engine]);
	XCTAssertNil([self task:@"cancelBooking" of:pid engine:engine]);
}

/* A subprocess's completed activities are compensated from outside it --
 * or its own handler is, when it has one. */
- (WFProcessDefinition *)nested:(BOOL)ownHandler target:(NSString *)target
{
	NSError *error = nil;
	WFDefinitionBuilder *inner = [WFDefinitionBuilder process:@"sub"];
	[inner addStart:@"s"];
	[self add:@"reserve" undoneBy:@"release" to:inner];
	[inner addEnd:@"e"];
	[[inner connect:@"s" to:@"reserve"] connect:@"reserve" to:@"e"];
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"outer"];
	[[[b addStart:@"start"] addSubProcess:@"sub" name:@"Sub" inner:[inner build:&error]]
		addCompensationEnd:@"undo" activity:target];
	[[b connect:@"start" to:@"sub"] connect:@"sub" to:@"undo"];
	if (ownHandler) {
		[b addUserTask:@"releaseAll" name:@"Release all" assignee:@"ann"];
		[b addBoundaryCompensation:@"undoSub" onTask:@"sub" handler:@"releaseAll"];
	}
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

- (void)testASubprocessIsCompensatedFromInside
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	for (id target in @[ [NSNull null], @"sub" ]) {
		NSString *pid = [self run:[self nested:NO target:target == [NSNull null] ? nil : target]
		                   engine:engine variables:nil];
		[self complete:@"reserve" of:pid engine:engine variables:nil];
		XCTAssertEqualObjects([self active:pid engine:engine], @[ @"release" ], @"%@", target);
		[self complete:@"release" of:pid engine:engine variables:nil];
		XCTAssertTrue([self ended:pid engine:engine], @"%@", target);
	}
}

- (void)testASubprocessHandlerStandsForItsInside
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self nested:YES target:nil] engine:engine variables:nil];
	[self complete:@"reserve" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"releaseAll" ]);
	[self complete:@"releaseAll" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
}

- (void)testEachInstanceOfAMultiInstanceActivityIsCompensated
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"many"];
	[b addStart:@"start"];
	[self add:@"ship" undoneBy:@"recall" to:b];
	[[b addCompensationEnd:@"undo" activity:nil] connect:@"start" to:@"ship"];
	[b connect:@"ship" to:@"undo"];
	[b setMultiInstanceSequential:NO loopCardinality:@"3" collection:nil elementVariable:nil
	          completionCondition:nil forElement:@"ship"];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[b build:&error] engine:engine variables:nil];
	for (WFWorkItem *task in [engine.taskService tasksForProcessInstance:pid]) {
		XCTAssertTrue([engine.taskService completeTask:task.taskId variables:nil error:&error], @"%@", error);
	}
	for (int i = 0; i < 3; i++) {
		XCTAssertEqualObjects([self active:pid engine:engine], @[ @"recall" ], @"%d", i);
		[self complete:@"recall" of:pid engine:engine variables:nil];
	}
	XCTAssertTrue([self ended:pid engine:engine]);
}

- (void)testReadsCamundaModelerCompensation
{
	NSError *error = nil;
	NSString *xml =
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" id=\"d\">"
		 @"<bpmn:escalation id=\"Escalation_1\" escalationCode=\"LATE\"/>"
		 @"<bpmn:process id=\"p\" isExecutable=\"true\">"
		 @"<bpmn:startEvent id=\"s\"/>"
		 @"<bpmn:userTask id=\"book\"/>"
		 @"<bpmn:boundaryEvent id=\"undoBook\" attachedToRef=\"book\"><bpmn:compensateEventDefinition/></bpmn:boundaryEvent>"
		 @"<bpmn:userTask id=\"cancel\" isForCompensation=\"true\"/>"
		 @"<bpmn:intermediateThrowEvent id=\"late\"><bpmn:escalationEventDefinition escalationRef=\"Escalation_1\"/>"
		 @"</bpmn:intermediateThrowEvent>"
		 @"<bpmn:endEvent id=\"e\"><bpmn:compensateEventDefinition activityRef=\"book\"/></bpmn:endEvent>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"book\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"book\" targetRef=\"late\"/>"
		 @"<bpmn:sequenceFlow id=\"f3\" sourceRef=\"late\" targetRef=\"e\"/>"
		 @"<bpmn:association id=\"a1\" associationDirection=\"One\" sourceRef=\"undoBook\" targetRef=\"cancel\"/>"
		 @"</bpmn:process></bpmn:definitions>";
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:xml error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	XCTAssertEqualObjects([(WFEvent *)[definition nodeWithId:@"undoBook"] compensationHandlerId], @"cancel");
	XCTAssertTrue([[definition nodeWithId:@"cancel"] isForCompensation]);
	XCTAssertEqualObjects([(WFEvent *)[definition nodeWithId:@"late"] escalationCode], @"LATE");
	XCTAssertEqualObjects([(WFEvent *)[definition nodeWithId:@"e"] activityRef], @"book");

	NSString *noHandler = [xml stringByReplacingOccurrencesOfString:
		@"<bpmn:association id=\"a1\" associationDirection=\"One\" sourceRef=\"undoBook\" targetRef=\"cancel\"/>"
		withString:@""];
	XCTAssertNil([WFBpmnReader definitionFromXMLString:noHandler error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"needs a handler"].location != NSNotFound,
		@"%@", error);
	NSString *noWait = [xml stringByReplacingOccurrencesOfString:@"activityRef=\"book\""
		withString:@"activityRef=\"book\" waitForCompletion=\"false\""];
	WFProcessDefinition *goesOn = [WFBpmnReader definitionFromXMLString:noWait error:&error];
	XCTAssertNotNil(goesOn, @"%@", error);
	BOOL waits = YES;
	for (WFFlowNode *node in [goesOn.nodes allValues]) {
		if ([node isKindOfClass:[WFEvent class]] && [(WFEvent *)node activityRef] != nil) {
			waits = [(WFEvent *)node waitsForCompletion];
		}
	}
	XCTAssertFalse(waits, @"waitForCompletion=\"false\" is read");
}

- (id<WFCondition>)feel:(NSString *)text
{
	NSError *error = nil;
	WFFeelExpression *expression = [WFFeelExpression expressionWithString:text error:&error];
	XCTAssertNotNil(expression, @"%@", error);
	return expression;
}

/* start -> hotel (reserve, undone by release; its compensation event
 * subprocess runs handler) -> undo (compensation end). The subprocess's
 * local room is "101". */
- (WFProcessDefinition *)hotel:(WFDefinitionBuilder *)handler loop:(BOOL)loop
{
	NSError *error = nil;
	WFDefinitionBuilder *inner = [WFDefinitionBuilder process:@"hotel"];
	[inner addStart:@"s"];
	[self add:@"reserve" undoneBy:@"release" to:inner];
	[[inner addEnd:@"e"] connect:@"s" to:@"reserve"];
	[inner connect:@"reserve" to:@"e"];
	WFProcessDefinition *handlerScope = [handler build:&error];
	XCTAssertNotNil(handlerScope, @"%@", error);
	[inner addEventSubProcess:@"undoHotel" name:@"Undo hotel" inner:handlerScope];
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"trip"];
	[[[b addStart:@"start"] addSubProcess:@"hotel" name:@"Hotel" inner:[inner build:&error]]
		addCompensationEnd:@"undo" activity:nil];
	[[b connect:@"start" to:@"hotel"] connect:@"hotel" to:@"undo"];
	[b addInputParameter:@"room" value:@"101" forElement:@"hotel"];
	if (loop) {
		[b setMultiInstanceSequential:NO loopCardinality:@"2" collection:nil elementVariable:nil
		          completionCondition:nil forElement:@"hotel"];
	}
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

/* compensation start -> checkRoom: room = "101" -> cancelRoom, else wrong. */
- (WFDefinitionBuilder *)roomHandler
{
	WFDefinitionBuilder *handler = [WFDefinitionBuilder process:@"undoHotel"];
	handler.eventSubProcess = YES;
	[[handler addCompensationStart:@"cs"] addExclusive:@"checkRoom" defaultFlow:@"toWrong"];
	[[handler addUserTask:@"cancelRoom" name:@"Cancel room" assignee:@"ann"]
		addUserTask:@"wrong" name:@"Wrong" assignee:@"ann"];
	[[handler addEnd:@"ce"] connect:@"cs" to:@"checkRoom"];
	[handler connect:@"checkRoom" to:@"cancelRoom" flowId:@"toRoom" condition:[self feel:@"room = \"101\""]];
	[handler connect:@"checkRoom" to:@"wrong" flowId:@"toWrong" condition:nil];
	[[handler connect:@"cancelRoom" to:@"ce"] connect:@"wrong" to:@"ce"];
	return handler;
}

- (void)testACompensationEventSubprocessStandsForItsSubprocess
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self hotel:[self roomHandler] loop:NO] engine:engine variables:nil];
	[self complete:@"reserve" of:pid engine:engine variables:nil];
	/* It sees the subprocess's room, which the process does not. */
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelRoom" ]);
	XCTAssertNil([[engine.runtimeService variablesForProcessInstance:pid error:NULL] objectForKey:@"room"]);
	XCTAssertNil([self task:@"release" of:pid engine:engine], @"it stands for the handlers inside");
	[self complete:@"cancelRoom" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
	XCTAssertEqual([[self rows:@"WFExecution" engine:engine] count], (NSUInteger)0, @"no event scope is left");
}

- (void)testACompensationEventSubprocessCompensatesTheSubprocessInside
{
	for (id target in @[ [NSNull null], @"reserve" ]) {
		WFDefinitionBuilder *handler = [WFDefinitionBuilder process:@"undoHotel"];
		handler.eventSubProcess = YES;
		[[[handler addCompensationStart:@"cs"] addCompensationThrow:@"undoInside"
			activity:target == [NSNull null] ? nil : target] addEnd:@"ce"];
		[[handler connect:@"cs" to:@"undoInside"] connect:@"undoInside" to:@"ce"];
		WFProcessEngine *engine = [self engineWithHandler:nil];
		NSString *pid = [self run:[self hotel:handler loop:NO] engine:engine variables:nil];
		[self complete:@"reserve" of:pid engine:engine variables:nil];
		XCTAssertEqualObjects([self active:pid engine:engine], @[ @"release" ], @"%@", target);
		[self complete:@"release" of:pid engine:engine variables:nil];
		XCTAssertTrue([self ended:pid engine:engine], @"%@", target);
	}
}

- (void)testEachCompletedInstanceRunsTheCompensationEventSubprocess
{
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self hotel:[self roomHandler] loop:YES] engine:engine variables:nil];
	[self complete:@"reserve" of:pid engine:engine variables:nil];
	[self complete:@"reserve" of:pid engine:engine variables:nil];
	for (int i = 0; i < 2; i++) {
		XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelRoom" ], @"%d", i);
		[self complete:@"cancelRoom" of:pid engine:engine variables:nil];
	}
	XCTAssertTrue([self ended:pid engine:engine]);
}

/* An error event subprocess undoes what its scope completed. */
- (void)testAnErrorEventSubprocessCompensatesItsScope
{
	NSError *error = nil;
	WFDefinitionBuilder *handler = [WFDefinitionBuilder process:@"onError"];
	handler.eventSubProcess = YES;
	[[[handler addErrorStart:@"es" errorRef:@"FULL"] addCompensationThrow:@"undoAll" activity:nil] addEnd:@"ee"];
	[[handler connect:@"es" to:@"undoAll"] connect:@"undoAll" to:@"ee"];
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"trip"];
	[b addStart:@"start"];
	[self add:@"book" undoneBy:@"cancelBooking" to:b];
	[[b addErrorEnd:@"full" errorRef:@"FULL"] connect:@"start" to:@"book"];
	[b connect:@"book" to:@"full"];
	[b addEventSubProcess:@"onError" name:@"On error" inner:[handler build:&error]];
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:definition engine:engine variables:nil];
	[self complete:@"book" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelBooking" ]);
	[self complete:@"cancelBooking" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
}

- (NSString *)modelerHotel:(NSString *)extra boundary:(NSString *)boundary interrupting:(NSString *)interrupting
{
	return [NSString stringWithFormat:
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" id=\"d\">"
		 @"<bpmn:process id=\"p\" isExecutable=\"true\">"
		 @"<bpmn:startEvent id=\"s\"/>"
		 @"<bpmn:subProcess id=\"hotel\">"
		  @"<bpmn:startEvent id=\"hs\"/>"
		  @"<bpmn:userTask id=\"reserve\"/>"
		  @"<bpmn:endEvent id=\"he\"/>"
		  @"<bpmn:sequenceFlow id=\"h1\" sourceRef=\"hs\" targetRef=\"reserve\"/>"
		  @"<bpmn:sequenceFlow id=\"h2\" sourceRef=\"reserve\" targetRef=\"he\"/>"
		  @"<bpmn:subProcess id=\"undoHotel\" triggeredByEvent=\"true\">"
		   @"<bpmn:startEvent id=\"cs\"%@><bpmn:compensateEventDefinition/></bpmn:startEvent>"
		   @"<bpmn:userTask id=\"cancelRoom\"/>"
		   @"<bpmn:endEvent id=\"ce\"/>"
		   @"<bpmn:sequenceFlow id=\"c1\" sourceRef=\"cs\" targetRef=\"cancelRoom\"/>"
		   @"<bpmn:sequenceFlow id=\"c2\" sourceRef=\"cancelRoom\" targetRef=\"ce\"/>"
		  @"</bpmn:subProcess>"
		  @"%@"
		 @"</bpmn:subProcess>"
		 @"%@"
		 @"<bpmn:endEvent id=\"e\"><bpmn:compensateEventDefinition/></bpmn:endEvent>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"hotel\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"hotel\" targetRef=\"e\"/>"
		 @"</bpmn:process></bpmn:definitions>", interrupting, extra, boundary];
}

- (void)testReadsCamundaModelerCompensationEventSubprocesses
{
	NSError *error = nil;
	NSString *xml = [self modelerHotel:@"" boundary:@"" interrupting:@""];
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:xml error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	XCTAssertNotNil(written, @"%@", error);
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertNotNil(again, @"%@", error);
	[self assertDefinition:definition matches:again];
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:again engine:engine variables:nil];
	[self complete:@"reserve" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelRoom" ]);

	NSDictionary *refused = @{
		@"always interrupts": [self modelerHotel:@"" boundary:@"" interrupting:@" isInterrupting=\"false\""],
		@"not both": [self modelerHotel:@"" boundary:
			@"<bpmn:boundaryEvent id=\"undoBoundary\" attachedToRef=\"hotel\"><bpmn:compensateEventDefinition/></bpmn:boundaryEvent>"
			 @"<bpmn:userTask id=\"undoAll\" isForCompensation=\"true\"/>"
			 @"<bpmn:association id=\"a1\" sourceRef=\"undoBoundary\" targetRef=\"undoAll\"/>" interrupting:@""],
		@"at most one": [self modelerHotel:
			@"<bpmn:subProcess id=\"again\" triggeredByEvent=\"true\">"
			 @"<bpmn:startEvent id=\"cs2\"><bpmn:compensateEventDefinition/></bpmn:startEvent><bpmn:endEvent id=\"ce2\"/>"
			 @"<bpmn:sequenceFlow id=\"d1\" sourceRef=\"cs2\" targetRef=\"ce2\"/></bpmn:subProcess>"
			boundary:@"" interrupting:@""],
		@"a process or subprocess has at most one": [xml stringByReplacingOccurrencesOfString:@"<bpmn:endEvent id=\"e\">"
			withString:@"<bpmn:subProcess id=\"top\" triggeredByEvent=\"true\">"
			 @"<bpmn:startEvent id=\"ts\"><bpmn:compensateEventDefinition/></bpmn:startEvent><bpmn:endEvent id=\"te\"/>"
			 @"<bpmn:sequenceFlow id=\"t1\" sourceRef=\"ts\" targetRef=\"te\"/></bpmn:subProcess>"
			 @"<bpmn:subProcess id=\"top2\" triggeredByEvent=\"true\">"
			 @"<bpmn:startEvent id=\"ts2\"><bpmn:compensateEventDefinition/></bpmn:startEvent><bpmn:endEvent id=\"te2\"/>"
			 @"<bpmn:sequenceFlow id=\"t2\" sourceRef=\"ts2\" targetRef=\"te2\"/></bpmn:subProcess><bpmn:endEvent id=\"e\">"],
	};
	for (NSString *reason in refused) {
		XCTAssertNil([WFBpmnReader definitionFromXMLString:[refused objectForKey:reason] error:&error], @"%@", reason);
		XCTAssertTrue([[error localizedDescription] rangeOfString:reason].location != NSNotFound, @"%@", error);
	}
}

#pragma mark - Call activities and waitForCompletion

/* hotelProcess: start -> reserve (undone by release) -> end, with the
 * room handler as its compensation event subprocess when handler; and
 * trip: start -> book (calls it) -> undo (compensation end), book undone
 * by its own refundAll when ownHandler. */
- (WFProcessEngine *)calledHotel:(BOOL)handler ownHandler:(BOOL)ownHandler
{
	NSError *error = nil;
	WFDefinitionBuilder *called = [WFDefinitionBuilder process:@"hotelProcess"];
	[called addStart:@"s"];
	[self add:@"reserve" undoneBy:@"release" to:called];
	[[called addEnd:@"e"] connect:@"s" to:@"reserve"];
	[called connect:@"reserve" to:@"e"];
	if (handler) {
		WFProcessDefinition *handlerScope = [[self roomHandler] build:&error];
		XCTAssertNotNil(handlerScope, @"%@", error);
		[called addEventSubProcess:@"undoHotel" name:@"Undo hotel" inner:handlerScope];
	}
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"trip"];
	[[[b addStart:@"start"] addCallActivity:@"book" calledElement:@"hotelProcess"] addCompensationEnd:@"undo" activity:nil];
	[[b connect:@"start" to:@"book"] connect:@"book" to:@"undo"];
	if (ownHandler) {
		[b addUserTask:@"refundAll" name:@"Refund all" assignee:@"ann"];
		[b addBoundaryCompensation:@"undo_book" onTask:@"book" handler:@"refundAll"];
	}
	WFProcessEngine *engine = [self engineWithHandler:nil];
	WFProcessDefinition *calledDefinition = [called build:&error];
	XCTAssertNotNil(calledDefinition, @"%@", error);
	[self deploy:calledDefinition engine:engine];
	WFProcessDefinition *trip = [b build:&error];
	XCTAssertNotNil(trip, @"%@", error);
	[self deploy:trip engine:engine];
	return engine;
}

/* Starts trip and completes the called reserve with room "101": the
 * called instance's id. */
- (NSString *)bookIn:(NSString *)pid engine:(WFProcessEngine *)engine
{
	NSString *calledId = [[[engine.runtimeService subProcessInstancesOf:pid error:NULL] firstObject] processInstanceId];
	XCTAssertNotNil(calledId);
	[self complete:@"reserve" of:calledId engine:engine variables:@{ @"room": @"101" }];
	return calledId;
}

/* A called process's compensation event subprocess compensates the call
 * activity, over the called instance's variables as it completed. */
- (void)testACalledProcessIsCompensatedByItsCompensationEventSubprocess
{
	NSError *error = nil;
	WFProcessEngine *engine = [self calledHotel:YES ownHandler:NO];
	NSString *pid = [engine.runtimeService startProcessInstanceByKey:@"trip" variables:nil error:&error].processInstanceId;
	NSString *calledId = [self bookIn:pid engine:engine];
	XCTAssertTrue([self ended:calledId engine:engine], @"the called instance has ended");
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelRoom" ], @"it saw the called instance's room");
	XCTAssertNil([self task:@"release" of:pid engine:engine], @"it stands for the handlers inside");
	[self complete:@"cancelRoom" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
	XCTAssertEqual([[self rows:@"WFExecution" engine:engine] count], (NSUInteger)0, @"nothing is kept");
}

/* Without one, the handlers of what the called instance completed run. */
- (void)testACalledProcessWithoutAHandlerHasWhatItCompletedCompensated
{
	NSError *error = nil;
	WFProcessEngine *engine = [self calledHotel:NO ownHandler:NO];
	NSString *pid = [engine.runtimeService startProcessInstanceByKey:@"trip" variables:nil error:&error].processInstanceId;
	[self bookIn:pid engine:engine];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"release" ]);
	[self complete:@"release" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
	XCTAssertEqual([[self rows:@"WFExecution" engine:engine] count], (NSUInteger)0);
}

/* A call activity's own handler stands for the called process. */
- (void)testACallActivitysOwnHandlerStandsForTheCalledProcess
{
	NSError *error = nil;
	WFProcessEngine *engine = [self calledHotel:YES ownHandler:YES];
	NSString *pid = [engine.runtimeService startProcessInstanceByKey:@"trip" variables:nil error:&error].processInstanceId;
	[self bookIn:pid engine:engine];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"refundAll" ]);
	[self complete:@"refundAll" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
}

/* waitForCompletion="false": the thrower goes on at once, and the
 * handlers run beside it, newest first. */
- (void)testACompensationThrowThatDoesNotWait
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"trip"];
	[b addStart:@"start"];
	[self add:@"book" undoneBy:@"cancelBooking" to:b];
	[self add:@"charge" undoneBy:@"refund" to:b];
	[[[b addCompensationThrow:@"undo" activity:nil] addUserTask:@"after" name:@"After" assignee:@"ann"] addEnd:@"end"];
	[b setWaitForCompletion:NO forElement:@"undo"];
	[[[b connect:@"start" to:@"book"] connect:@"book" to:@"charge"] connect:@"charge" to:@"undo"];
	[[b connect:@"undo" to:@"after"] connect:@"after" to:@"end"];
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:definition engine:engine variables:nil];
	[self complete:@"book" of:pid engine:engine variables:nil];
	[self complete:@"charge" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], (@[ @"after", @"refund" ]));
	[self complete:@"after" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"refund" ], @"the instance waits for its handlers");
	[self complete:@"refund" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"cancelBooking" ]);
	[self complete:@"cancelBooking" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);

	NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	XCTAssertTrue([written rangeOfString:@"waitForCompletion=\"false\""].location != NSNotFound, @"%@", written);
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertNotNil(again, @"%@", error);
	XCTAssertFalse([(WFEvent *)[again nodeWithId:@"undo"] waitsForCompletion]);
	XCTAssertTrue([(WFEvent *)[definition nodeWithId:@"end"] waitsForCompletion]);
}
