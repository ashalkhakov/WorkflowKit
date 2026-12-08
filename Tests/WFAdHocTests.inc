/* Included into a class of each backend's suite: see WFTestCase.h. */

/* Writing a chapter: start -> write (ad-hoc) -> after -> end. In write,
 * research and draft have no incoming flow, draft leads to edit, and the
 * message catch note, with no incoming flow, to noted. attributes and
 * completion go into write. */
static NSString *
WFChapterDocument(NSString *attributes, NSString *completion)
{
	return [NSString stringWithFormat:
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/bpmn\" id=\"d\">"
		 @"<bpmn:message id=\"M\" name=\"note\"/>"
		 @"<bpmn:process id=\"chapter\" isExecutable=\"true\">"
		 @"<bpmn:startEvent id=\"start\"/>"
		 @"<bpmn:adHocSubProcess id=\"write\" %@>"
		 @"<bpmn:userTask id=\"research\" camunda:assignee=\"ann\"/>"
		 @"<bpmn:userTask id=\"draft\" camunda:assignee=\"ann\"/>"
		 @"<bpmn:userTask id=\"edit\" camunda:assignee=\"ann\"/>"
		 @"<bpmn:intermediateCatchEvent id=\"note\"><bpmn:messageEventDefinition messageRef=\"M\"/>"
		 @"</bpmn:intermediateCatchEvent>"
		 @"<bpmn:userTask id=\"noted\" camunda:assignee=\"ann\"/>"
		 @"<bpmn:sequenceFlow id=\"g1\" sourceRef=\"draft\" targetRef=\"edit\"/>"
		 @"<bpmn:sequenceFlow id=\"g2\" sourceRef=\"note\" targetRef=\"noted\"/>"
		 @"%@</bpmn:adHocSubProcess>"
		 @"<bpmn:userTask id=\"after\" camunda:assignee=\"ann\"/><bpmn:endEvent id=\"end\"/>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"start\" targetRef=\"write\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"write\" targetRef=\"after\"/>"
		 @"<bpmn:sequenceFlow id=\"f3\" sourceRef=\"after\" targetRef=\"end\"/>"
		 @"</bpmn:process></bpmn:definitions>", attributes, completion];
}

static NSString * const WFDoneCondition = @"<bpmn:completionCondition>done = true</bpmn:completionCondition>";

/* Deploys the chapter, starts it, and answers its instance and write's
 * activity instance. */
- (NSString *)startChapter:(NSString *)xml engine:(WFProcessEngine *)engine adHoc:(NSString **)adHocId
{
	NSError *error = nil;
	XCTAssertNotNil([engine.repositoryService
		deployResources:@{ @"chapter.bpmn": [xml dataUsingEncoding:NSUTF8StringEncoding] }
		           name:@"chapter" filterDuplicates:NO error:&error], @"%@", error);
	WFProcessInstance *instance = [engine.runtimeService startProcessInstanceByKey:@"chapter"
	                                                                     variables:@{ @"done": @NO }
	                                                                         error:&error];
	XCTAssertNotNil(instance, @"%@", error);
	WFActivityInstance *tree = [engine.runtimeService activityInstanceTreeOfProcessInstance:instance.processInstanceId
	                                                                                  error:&error];
	*adHocId = [[[tree activityInstancesForActivity:@"write"] firstObject] activityInstanceId];
	XCTAssertNotNil(*adHocId, @"%@", error);
	return instance.processInstanceId;
}

/* The instance's tasks' keys, sorted. */
- (NSArray *)taskKeys:(NSString *)pid engine:(WFProcessEngine *)engine
{
	NSMutableArray *keys = [NSMutableArray array];
	for (WFWorkItem *task in [engine.taskService tasksForProcessInstance:pid]) {
		[keys addObject:task.taskDefinitionKey];
	}
	return [keys sortedArrayUsingSelector:@selector(compare:)];
}

- (void)start:(NSString *)activityId in:(NSString *)adHocId engine:(WFProcessEngine *)engine
{
	NSError *error = nil;
	XCTAssertTrue([engine.runtimeService startActivity:activityId inAdHocSubProcess:adHocId variables:nil
	                                             error:&error], @"%@", error);
}

/* Nothing starts of itself; what is started runs, as often as it is
 * started, and its flows lead on; the catch event fires each time its
 * message comes; once the condition holds the rest is canceled. */
- (void)testActivitiesRunWhenStartedUntilTheConditionHolds
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *adHoc = nil;
	NSString *pid = [self startChapter:WFChapterDocument(@"", WFDoneCondition) engine:engine adHoc:&adHoc];
	XCTAssertEqualObjects([self taskKeys:pid engine:engine], @[]);
	XCTAssertEqualObjects([engine.runtimeService enabledActivitiesInAdHocSubProcess:adHoc error:&error],
		(@[ @"draft", @"research" ]), @"%@", error);
	XCTAssertFalse([engine.runtimeService startActivity:@"edit" inAdHocSubProcess:adHoc variables:nil error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"edit cannot start"].location != NSNotFound,
		@"%@", error);

	XCTAssertTrue([engine.runtimeService startActivity:@"research" inAdHocSubProcess:adHoc
	                                         variables:@{ @"topic": @"owls" } error:&error], @"%@", error);
	[self start:@"research" in:adHoc engine:engine];
	XCTAssertEqualObjects([self taskKeys:pid engine:engine], (@[ @"research", @"research" ]));
	[self complete:@"research" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self taskKeys:pid engine:engine], @[ @"research" ], @"the subprocess goes on");

	[self start:@"draft" in:adHoc engine:engine];
	[self complete:@"draft" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self taskKeys:pid engine:engine], (@[ @"edit", @"research" ]));
	for (NSUInteger i = 0; i < 2; i++) {
		XCTAssertTrue([engine.runtimeService correlateMessage:@"note" processInstanceId:pid variables:nil
		                                                error:&error], @"%@", error);
	}
	XCTAssertEqualObjects([self taskKeys:pid engine:engine], (@[ @"edit", @"noted", @"noted", @"research" ]));

	[self complete:@"edit" of:pid engine:engine variables:@{ @"done": @YES }];
	XCTAssertEqualObjects([self taskKeys:pid engine:engine], @[ @"after" ]);
	XCTAssertNil([engine.runtimeService enabledActivitiesInAdHocSubProcess:adHoc error:&error]);
	XCTAssertEqual([[self rows:@"WFEventSubscription" engine:engine] count], (NSUInteger)0);
	[self complete:@"after" of:pid engine:engine variables:nil];
	XCTAssertTrue([self ended:pid engine:engine]);
}

/* Sequential: one at a time. Not canceling: once the condition holds,
 * nothing more starts, and it completes when what runs has. */
- (void)testSequentialAndNotCancelingTheRest
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *adHoc = nil;
	NSString *pid = [self startChapter:WFChapterDocument(@"ordering=\"Sequential\"", WFDoneCondition)
	                            engine:engine adHoc:&adHoc];
	[self start:@"research" in:adHoc engine:engine];
	XCTAssertEqualObjects([engine.runtimeService enabledActivitiesInAdHocSubProcess:adHoc error:NULL], @[]);
	XCTAssertFalse([engine.runtimeService startActivity:@"draft" inAdHocSubProcess:adHoc variables:nil error:&error]);
	[self complete:@"research" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([engine.runtimeService enabledActivitiesInAdHocSubProcess:adHoc error:NULL],
		(@[ @"draft", @"research" ]));

	WFProcessEngine *other = [self engineWithHandler:nil];
	pid = [self startChapter:WFChapterDocument(@"cancelRemainingInstances=\"false\"", WFDoneCondition)
	                  engine:other adHoc:&adHoc];
	[self start:@"research" in:adHoc engine:other];
	[self start:@"draft" in:adHoc engine:other];
	[self complete:@"research" of:pid engine:other variables:@{ @"done": @YES }];
	XCTAssertEqualObjects([self taskKeys:pid engine:other], @[ @"draft" ], @"what runs goes on");
	XCTAssertEqualObjects([other.runtimeService enabledActivitiesInAdHocSubProcess:adHoc error:NULL], @[]);
	[self complete:@"draft" of:pid engine:other variables:nil];
	XCTAssertEqualObjects([self taskKeys:pid engine:other], @[ @"after" ], @"draft's flow is not taken");
}

/* Without a condition it completes when told to. */
- (void)testCompletingWhenTold
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *adHoc = nil;
	NSString *pid = [self startChapter:WFChapterDocument(@"", @"") engine:engine adHoc:&adHoc];
	[self start:@"research" in:adHoc engine:engine];
	[self complete:@"research" of:pid engine:engine variables:@{ @"done": @YES }];
	XCTAssertEqualObjects([self taskKeys:pid engine:engine], @[]);
	[self start:@"research" in:adHoc engine:engine];
	XCTAssertTrue([engine.runtimeService completeAdHocSubProcess:adHoc error:&error], @"%@", error);
	XCTAssertTrue([engine waitUntilSettled:pid timeout:10.0]);
	XCTAssertEqualObjects([self taskKeys:pid engine:engine], @[ @"after" ]);
	NSArray *history = [engine.historyService historicActivityInstancesForProcessInstance:pid];
	NSString *type = nil;
	for (WFHistoricActivityInstance *each in history) {
		if ([each.activityId isEqualToString:@"write"]) {
			type = each.activityType;
		}
	}
	XCTAssertEqualObjects(type, @"adHocSubProcess");
}

- (void)testReadsAndWritesAdHocSubprocesses
{
	NSError *error = nil;
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:
		WFChapterDocument(@"ordering=\"Sequential\" cancelRemainingInstances=\"false\"", WFDoneCondition) error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	XCTAssertNotNil(written, @"%@", error);
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertNotNil(again, @"%@\n%@", error, written);
	for (WFProcessDefinition *each in @[ definition, again ]) {
		WFSubProcess *write = (WFSubProcess *)[each nodeWithId:@"write"];
		XCTAssertTrue(write.isAdHoc, @"%@", written);
		XCTAssertTrue(write.isSequential);
		XCTAssertFalse(write.cancelRemainingInstances);
		XCTAssertEqualObjects([write.completionCondition expressionString], @"done = true");
		XCTAssertTrue(write.innerDefinition.isAdHoc);
	}
	WFSubProcess *plain = (WFSubProcess *)[[WFBpmnReader definitionFromXMLString:WFChapterDocument(@"", @"")
	                                                                      error:NULL] nodeWithId:@"write"];
	XCTAssertFalse(plain.isSequential);
	XCTAssertTrue(plain.cancelRemainingInstances);
	XCTAssertNil(plain.completionCondition);

	NSDictionary *refused = @{
		@"<bpmn:startEvent id=\"inner\"/>": @"no start or end events",
		@"<bpmn:endEvent id=\"inner\"/>": @"no start or end events",
		@"<bpmn:exclusiveGateway id=\"inner\"/>": @"no incoming flow",
	};
	for (NSString *extra in refused) {
		error = nil;
		XCTAssertNil([WFBpmnReader definitionFromXMLString:WFChapterDocument(@"", extra) error:&error], @"%@", extra);
		XCTAssertTrue([[error localizedDescription] rangeOfString:[refused objectForKey:extra]].location != NSNotFound,
			@"%@: %@", extra, error);
	}
	error = nil;
	XCTAssertNil([WFBpmnReader definitionFromXMLString:WFChapterDocument(@"ordering=\"Whenever\"", @"") error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"not Parallel or Sequential"].location != NSNotFound,
		@"%@", error);
}

/* A modification may start any of its activities; the subprocess waits on
 * after it. */
- (void)testAModificationStartsInsideIt
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *adHoc = nil;
	NSString *pid = [self startChapter:WFChapterDocument(@"", @"") engine:engine adHoc:&adHoc];
	XCTAssertTrue([engine.runtimeService modifyProcessInstance:
		[[WFProcessInstanceModification modificationOfProcessInstance:pid] startBeforeActivity:@"edit"]
		error:&error], @"%@", error);
	XCTAssertEqualObjects([self taskKeys:pid engine:engine], @[ @"edit" ]);
	[self complete:@"edit" of:pid engine:engine variables:nil];
	XCTAssertEqualObjects([self taskKeys:pid engine:engine], @[]);
	XCTAssertEqualObjects([engine.runtimeService enabledActivitiesInAdHocSubProcess:adHoc error:&error],
		(@[ @"draft", @"research" ]), @"%@", error);
}
