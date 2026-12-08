/* Included into a class of each backend's suite: see WFTestCase.h. */

/* start -> work (a service task, topic work, mapped by map) -> after -> end */
- (WFProcessDefinition *)mapped:(void (^)(WFDefinitionBuilder *b))map
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"mapped"];
	[[[[b addStart:@"start"] addServiceTask:@"work" action:@"work"]
		addUserTask:@"after" name:@"After" assignee:@"ann"] addEnd:@"end"];
	[[[b connect:@"start" to:@"work"] connect:@"work" to:@"after"] connect:@"after" to:@"end"];
	map(b);
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

- (WFExternalTask *)fetch:(NSString *)topic engine:(WFProcessEngine *)engine
{
	NSError *error = nil;
	NSArray *tasks = [engine.externalTaskService fetchAndLock:1 workerId:@"w" topics:@{ topic: @60 } error:&error];
	XCTAssertEqual([tasks count], (NSUInteger)1, @"%@", error);
	return [tasks lastObject];
}

- (void)testInputsAreTheActivitysOwnAndOutputsGoBack
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:[self mapped:^(WFDefinitionBuilder *b) {
		[b addInputParameter:@"amount" value:@"${order.total}" forElement:@"work"];
		[b addInputParameter:@"currency" value:@"EUR" forElement:@"work"];
		[b addInputParameter:@"nothing" value:nil forElement:@"work"];
		[b addOutputParameter:@"approvedAmount" value:@"=amount * 2" forElement:@"work"];
		[b addOutputParameter:@"decision" value:@"${verdict}" forElement:@"work"];
	}] engine:engine variables:@{ @"order": @{ @"total": @21 } }];

	WFExternalTask *task = [self fetch:@"work" engine:engine];
	XCTAssertEqualObjects([task.variables objectForKey:@"amount"], @21);
	XCTAssertEqualObjects([task.variables objectForKey:@"currency"], @"EUR");
	XCTAssertEqualObjects([task.variables objectForKey:@"nothing"], [NSNull null]);
	NSDictionary *outside = [engine.runtimeService variablesForProcessInstance:pid error:NULL];
	XCTAssertNil([outside objectForKey:@"amount"]);

	XCTAssertTrue([engine.externalTaskService complete:task.externalTaskId workerId:@"w"
	                                         variables:@{ @"verdict": @"yes" } error:&error], @"%@", error);
	outside = [engine.runtimeService variablesForProcessInstance:pid error:NULL];
	XCTAssertEqualObjects([outside objectForKey:@"approvedAmount"], @42);
	XCTAssertEqualObjects([outside objectForKey:@"decision"], @"yes");
	/* The activity's own variables went with it. */
	XCTAssertNil([outside objectForKey:@"amount"]);
	XCTAssertNil([outside objectForKey:@"currency"]);
}

- (void)testListsAndMaps
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	[self run:[self mapped:^(WFDefinitionBuilder *b) {
		[b addInputParameter:@"approvers"
		          expression:[WFFeelExpression expressionWithString:@"[\"ann\", boss]" error:NULL]
		          forElement:@"work"];
		[b addInputParameter:@"limits"
		          expression:[WFFeelExpression expressionWithString:@"{low: 10, high: cap}" error:NULL]
		          forElement:@"work"];
	}] engine:engine variables:@{ @"boss": @"bob", @"cap": @100 }];
	WFExternalTask *task = [self fetch:@"work" engine:engine];
	XCTAssertEqualObjects([task.variables objectForKey:@"approvers"], (@[ @"ann", @"bob" ]));
	XCTAssertEqualObjects([[task.variables objectForKey:@"limits"] objectForKey:@"high"], @100);
	(void)error;
}

- (void)testAnInterruptedActivityMapsNoOutputs
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	engine.jobExecutorActive = NO;
	NSString *pid = [self run:[self mapped:^(WFDefinitionBuilder *b) {
		[b addOutputParameter:@"result" value:@"done" forElement:@"work"];
		[b addBoundaryTimer:@"late" onTask:@"work" duration:3600 interrupting:YES];
		[b connect:@"late" to:@"after"];
	}] engine:engine variables:nil];
	WFJob *timer = [[engine.managementService jobsForProcessInstance:pid] lastObject];
	XCTAssertTrue([engine.managementService executeJob:timer.jobId error:&error], @"%@", error);
	XCTAssertEqualObjects([self active:pid engine:engine], @[ @"after" ]);
	XCTAssertNil([[engine.runtimeService variablesForProcessInstance:pid error:NULL] objectForKey:@"result"]);
}

- (void)testSubprocessAndMultiInstanceParameters
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	WFDefinitionBuilder *inner = [WFDefinitionBuilder process:@"sub"];
	[[[inner addStart:@"s"] addServiceTask:@"step" action:@"step"] addEnd:@"e"];
	[[inner connect:@"s" to:@"step"] connect:@"step" to:@"e"];
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"outer"];
	[[[b addStart:@"start"] addSubProcess:@"sub" name:@"Sub" inner:[inner build:&error]] addEnd:@"end"];
	[[b connect:@"start" to:@"sub"] connect:@"sub" to:@"end"];
	[b addInputParameter:@"label" value:@"=\"item \" + string(loopCounter)" forElement:@"sub"];
	[b setMultiInstanceSequential:NO loopCardinality:@"2" collection:nil elementVariable:nil
	          completionCondition:nil forElement:@"sub"];
	NSString *pid = [self run:[b build:&error] engine:engine variables:nil];
	NSArray *steps = [engine.externalTaskService fetchAndLock:10 workerId:@"w" topics:@{ @"step": @60 }
	                                                    error:&error];
	NSArray *labels = [[steps valueForKeyPath:@"variables.label"] sortedArrayUsingSelector:@selector(compare:)];
	XCTAssertEqualObjects(labels, (@[ @"item 0", @"item 1" ]), @"%@", [steps valueForKey:@"variables"]);
	for (WFExternalTask *step in steps) {
		XCTAssertTrue([engine.externalTaskService complete:step.externalTaskId workerId:@"w" variables:nil
		                                            error:&error], @"%@", error);
	}
	XCTAssertTrue([self ended:pid engine:engine]);
}

- (void)testReadsAndWritesCamundaInputOutput
{
	NSError *error = nil;
	NSString *xml =
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/bpmn\" id=\"d\">"
		 @"<bpmn:process id=\"p\" isExecutable=\"true\"><bpmn:startEvent id=\"s\"/>"
		 @"<bpmn:userTask id=\"t\"><bpmn:extensionElements><camunda:inputOutput>"
		 @"<camunda:inputParameter name=\"who\">ann</camunda:inputParameter>"
		 @"<camunda:inputParameter name=\"sum\">${a + b}</camunda:inputParameter>"
		 @"<camunda:inputParameter name=\"list\"><camunda:list><camunda:value>x</camunda:value>"
		 @"<camunda:value>${y}</camunda:value></camunda:list></camunda:inputParameter>"
		 @"<camunda:inputParameter name=\"map\"><camunda:map><camunda:entry key=\"k\">v</camunda:entry>"
		 @"</camunda:map></camunda:inputParameter>"
		 @"<camunda:outputParameter name=\"out\">${sum}</camunda:outputParameter>"
		 @"</camunda:inputOutput></bpmn:extensionElements></bpmn:userTask>"
		 @"<bpmn:endEvent id=\"e\"/><bpmn:sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"t\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"t\" targetRef=\"e\"/></bpmn:process></bpmn:definitions>";
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:xml error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	NSArray *inputs = [[definition nodeWithId:@"t"] inputParameters];
	XCTAssertEqualObjects([inputs valueForKey:@"name"], (@[ @"who", @"sum", @"list", @"map" ]));
	XCTAssertEqualObjects([((WFParameter *)[inputs objectAtIndex:2]).expression expressionString], @"[\"x\", y]");
	XCTAssertEqualObjects([((WFParameter *)[inputs objectAtIndex:3]).expression expressionString], @"{k: \"v\"}");

	NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertNotNil(again, @"%@\n%@", error, written);
	NSArray *reread = [[again nodeWithId:@"t"] inputParameters];
	for (NSUInteger i = 0; i < [inputs count]; i++) {
		XCTAssertEqualObjects([((WFParameter *)[reread objectAtIndex:i]).expression expressionString],
			[((WFParameter *)[inputs objectAtIndex:i]).expression expressionString], @"%@", written);
	}
	XCTAssertEqualObjects([[[[again nodeWithId:@"t"] outputParameters] lastObject] name], @"out");

	NSString *script = [xml stringByReplacingOccurrencesOfString:@"<camunda:inputParameter name=\"who\">ann</camunda:inputParameter>"
		withString:@"<camunda:inputParameter name=\"who\"><camunda:script scriptFormat=\"js\">1</camunda:script></camunda:inputParameter>"];
	XCTAssertNil([WFBpmnReader definitionFromXMLString:script error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"script"].location != NSNotFound, @"%@", error);
}

/* A process whose subprocess's service task reads and writes BPMN data:
 * the process's data objects order and note, the subprocess's draft, and
 * work's data input amount, given order.total, draftIn, given draft, and
 * data output result, which sets note. extra goes into work. */
static NSString *
WFDataDocument(NSString *extra)
{
	return [NSString stringWithFormat:
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/bpmn\" id=\"d\">"
		 @"<bpmn:process id=\"p\" isExecutable=\"true\">"
		 @"<bpmn:dataObject id=\"DO_order\" name=\"order\"/><bpmn:dataObject id=\"note\"/>"
		 @"<bpmn:dataObjectReference id=\"R_order\" dataObjectRef=\"DO_order\"/>"
		 @"<bpmn:dataObjectReference id=\"R_note\" dataObjectRef=\"note\"/>"
		 @"<bpmn:startEvent id=\"start\"/>"
		 @"<bpmn:subProcess id=\"sub\"><bpmn:dataObject id=\"DO_draft\" name=\"draft\"/>"
		 @"<bpmn:dataObjectReference id=\"R_draft\" dataObjectRef=\"DO_draft\"/>"
		 @"<bpmn:startEvent id=\"s\"/>"
		 @"<bpmn:serviceTask id=\"work\" camunda:type=\"external\" camunda:topic=\"work\">"
		 @"<bpmn:ioSpecification><bpmn:dataInput id=\"I_amount\" name=\"amount\"/>"
		 @"<bpmn:dataInput id=\"draftIn\"/><bpmn:dataOutput id=\"O_result\" name=\"result\"/>"
		 @"<bpmn:inputSet><bpmn:dataInputRefs>I_amount</bpmn:dataInputRefs></bpmn:inputSet>"
		 @"<bpmn:outputSet><bpmn:dataOutputRefs>O_result</bpmn:dataOutputRefs></bpmn:outputSet>"
		 @"</bpmn:ioSpecification>"
		 @"<bpmn:dataInputAssociation><bpmn:sourceRef>R_order</bpmn:sourceRef>"
		 @"<bpmn:targetRef>I_amount</bpmn:targetRef>"
		 @"<bpmn:transformation>order.total</bpmn:transformation></bpmn:dataInputAssociation>"
		 @"<bpmn:dataInputAssociation><bpmn:sourceRef>R_draft</bpmn:sourceRef>"
		 @"<bpmn:targetRef>draftIn</bpmn:targetRef></bpmn:dataInputAssociation>"
		 @"<bpmn:dataOutputAssociation><bpmn:sourceRef>O_result</bpmn:sourceRef>"
		 @"<bpmn:targetRef>R_note</bpmn:targetRef></bpmn:dataOutputAssociation>"
		 @"%@</bpmn:serviceTask>"
		 @"<bpmn:endEvent id=\"e\"/><bpmn:sequenceFlow id=\"g1\" sourceRef=\"s\" targetRef=\"work\"/>"
		 @"<bpmn:sequenceFlow id=\"g2\" sourceRef=\"work\" targetRef=\"e\"/></bpmn:subProcess>"
		 @"<bpmn:userTask id=\"after\" camunda:assignee=\"ann\"/><bpmn:endEvent id=\"end\"/>"
		 @"<bpmn:dataStoreReference id=\"store\"/>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"start\" targetRef=\"sub\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"sub\" targetRef=\"after\"/>"
		 @"<bpmn:sequenceFlow id=\"f3\" sourceRef=\"after\" targetRef=\"end\"/>"
		 @"</bpmn:process></bpmn:definitions>", extra];
}

/* Data objects are variables of their process or subprocess, null until
 * set; data associations are the activity's input and output parameters. */
- (void)testDataObjectsAndDataAssociations
{
	NSError *error = nil;
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:WFDataDocument(@"") error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	XCTAssertEqualObjects(definition.dataObjects, (@[ @"order", @"note" ]));
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *pid = [self run:definition engine:engine variables:@{ @"order": @{ @"total": @21 } }];
	NSDictionary *variables = [engine.runtimeService variablesForProcessInstance:pid error:NULL];
	XCTAssertEqualObjects([variables objectForKey:@"note"], [NSNull null]);
	XCTAssertEqualObjects([variables objectForKey:@"order"], (@{ @"total": @21 }), @"the start's value stays");

	WFExternalTask *task = [self fetch:@"work" engine:engine];
	XCTAssertEqualObjects([task.variables objectForKey:@"amount"], @21);
	XCTAssertEqualObjects([task.variables objectForKey:@"draftIn"], [NSNull null]);
	XCTAssertEqualObjects([task.variables objectForKey:@"draft"], [NSNull null]);
	XCTAssertTrue([engine.externalTaskService complete:task.externalTaskId workerId:@"w"
	                                         variables:@{ @"result": @"done" } error:&error], @"%@", error);
	variables = [engine.runtimeService variablesForProcessInstance:pid error:NULL];
	XCTAssertEqualObjects([variables objectForKey:@"note"], @"done");
	XCTAssertNil([variables objectForKey:@"draft"], @"the subprocess's own");
	XCTAssertNil([variables objectForKey:@"amount"]);
}

- (void)testDataObjectsAreWrittenAndReadBack
{
	NSError *error = nil;
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:WFDataDocument(
		@"<bpmn:property id=\"P_attempts\" name=\"attempts\"/>") error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	XCTAssertNotNil(written, @"%@", error);
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertNotNil(again, @"%@\n%@", error, written);
	for (WFProcessDefinition *each in @[ definition, again ]) {
		XCTAssertEqualObjects(each.dataObjects, (@[ @"order", @"note" ]), @"%@", written);
		WFSubProcess *sub = (WFSubProcess *)[each nodeWithId:@"sub"];
		XCTAssertEqualObjects(sub.innerDefinition.dataObjects, (@[ @"draft" ]), @"%@", written);
		WFFlowNode *work = [sub.innerDefinition nodeWithId:@"work"];
		XCTAssertEqualObjects([work.inputParameters valueForKey:@"name"], (@[ @"attempts", @"amount", @"draftIn" ]));
		XCTAssertEqualObjects([[work.inputParameters objectAtIndex:1] expression].expressionString, @"order.total");
		XCTAssertEqualObjects([[work.inputParameters objectAtIndex:2] expression].expressionString, @"draft");
		WFParameter *output = [work.outputParameters lastObject];
		XCTAssertEqualObjects(output.name, @"note");
		XCTAssertEqualObjects(output.expression.expressionString, @"result");
	}
}

/* What bpmn-js draws for a task that reads and writes a data object --
 * an input association to a __targetRef_placeholder property, an output
 * association with no source -- copies nothing. */
- (void)testDrawnDataAssociationsCopyNothing
{
	NSError *error = nil;
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:
		[[WFDataDocument(@"") stringByReplacingOccurrencesOfString:@"<bpmn:ioSpecification>"
			withString:@"<bpmn:property id=\"P_1\" name=\"__targetRef_placeholder\"/>"
			           @"<bpmn:dataInputAssociation><bpmn:sourceRef>R_draft</bpmn:sourceRef>"
			           @"<bpmn:targetRef>P_1</bpmn:targetRef></bpmn:dataInputAssociation>"
			           @"<bpmn:dataOutputAssociation><bpmn:targetRef>R_order</bpmn:targetRef>"
			           @"</bpmn:dataOutputAssociation><bpmn:ioSpecification>"]
			stringByReplacingOccurrencesOfString:@"<bpmn:startEvent id=\"start\"/>"
			withString:@"<bpmn:startEvent id=\"start\"><bpmn:dataOutputAssociation>"
			           @"<bpmn:targetRef>R_order</bpmn:targetRef></bpmn:dataOutputAssociation></bpmn:startEvent>"]
		error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	WFFlowNode *work = [[(WFSubProcess *)[definition nodeWithId:@"sub"] innerDefinition] nodeWithId:@"work"];
	XCTAssertEqualObjects([work.inputParameters valueForKey:@"name"], (@[ @"amount", @"draftIn" ]));
	XCTAssertEqual([work.outputParameters count], (NSUInteger)1);
}

- (void)testRefusesDataItCannotCopy
{
	NSDictionary *cases = @{
		@"<bpmn:dataOutputAssociation><bpmn:sourceRef>store</bpmn:sourceRef>"
		 @"<bpmn:targetRef>R_note</bpmn:targetRef></bpmn:dataOutputAssociation>": @"a data store is read by an input",
		@"<bpmn:dataInputAssociation><bpmn:sourceRef>R_order</bpmn:sourceRef><bpmn:sourceRef>R_note</bpmn:sourceRef>"
		 @"<bpmn:targetRef>draftIn</bpmn:targetRef></bpmn:dataInputAssociation>": @"more than one source",
		@"<bpmn:dataInputAssociation><bpmn:sourceRef>R_order</bpmn:sourceRef><bpmn:targetRef>draftIn</bpmn:targetRef>"
		 @"<bpmn:assignment><bpmn:from>1</bpmn:from><bpmn:to>draftIn.x</bpmn:to></bpmn:assignment>"
		 @"</bpmn:dataInputAssociation>": @"sets the whole target",
		@"<bpmn:dataInputAssociation><bpmn:sourceRef>nowhere</bpmn:sourceRef>"
		 @"<bpmn:targetRef>draftIn</bpmn:targetRef></bpmn:dataInputAssociation>": @"not a data object",
	};
	for (NSString *extra in cases) {
		NSError *error = nil;
		XCTAssertNil([WFBpmnReader definitionFromXMLString:WFDataDocument(extra) error:&error], @"%@", extra);
		XCTAssertTrue([[error localizedDescription] rangeOfString:[cases objectForKey:extra]].location != NSNotFound,
			@"%@: %@", extra, error);
	}
	NSError *error = nil;
	NSString *event = [WFDataDocument(@"") stringByReplacingOccurrencesOfString:@"<bpmn:startEvent id=\"start\"/>"
		withString:@"<bpmn:startEvent id=\"start\"><bpmn:dataInput id=\"I_s\"/><bpmn:dataInputAssociation>"
		           @"<bpmn:sourceRef>R_order</bpmn:sourceRef><bpmn:targetRef>I_s</bpmn:targetRef>"
		           @"</bpmn:dataInputAssociation></bpmn:startEvent>"];
	XCTAssertNil([WFBpmnReader definitionFromXMLString:event error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"a catch event has data output associations"].location
		!= NSNotFound, @"%@", error);
	NSString *none = [WFDataDocument(@"") stringByReplacingOccurrencesOfString:@"<bpmn:endEvent id=\"end\"/>"
		withString:@"<bpmn:endEvent id=\"end\"><bpmn:dataInput id=\"I_e\"/><bpmn:dataInputAssociation>"
		           @"<bpmn:sourceRef>R_order</bpmn:sourceRef><bpmn:targetRef>I_e</bpmn:targetRef>"
		           @"</bpmn:dataInputAssociation></bpmn:endEvent>"];
	XCTAssertNotEqualObjects(none, WFDataDocument(@""));
	XCTAssertNil([WFBpmnReader definitionFromXMLString:none error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"a message or signal throw event its inputs"].location
		!= NSNotFound, @"%@", error);
}

/* A picking process whose task take reads the data store stock as its
 * data input count, and writes its data output left back to it. */
static NSString *
WFDataStoreDocument(void)
{
	return
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/bpmn\" id=\"d\">"
		 @"<bpmn:dataStore id=\"DS_stock\" name=\"stock\"/>"
		 @"<bpmn:process id=\"pick\" isExecutable=\"true\">"
		 @"<bpmn:dataStoreReference id=\"R_stock\" dataStoreRef=\"DS_stock\"/>"
		 @"<bpmn:startEvent id=\"start\"/>"
		 @"<bpmn:serviceTask id=\"take\" camunda:type=\"external\" camunda:topic=\"take\">"
		 @"<bpmn:ioSpecification><bpmn:dataInput id=\"I_count\" name=\"count\"/>"
		 @"<bpmn:dataOutput id=\"O_left\" name=\"left\"/>"
		 @"<bpmn:inputSet><bpmn:dataInputRefs>I_count</bpmn:dataInputRefs></bpmn:inputSet>"
		 @"<bpmn:outputSet><bpmn:dataOutputRefs>O_left</bpmn:dataOutputRefs></bpmn:outputSet>"
		 @"</bpmn:ioSpecification>"
		 @"<bpmn:dataInputAssociation><bpmn:sourceRef>R_stock</bpmn:sourceRef>"
		 @"<bpmn:targetRef>I_count</bpmn:targetRef></bpmn:dataInputAssociation>"
		 @"<bpmn:dataOutputAssociation><bpmn:sourceRef>O_left</bpmn:sourceRef>"
		 @"<bpmn:targetRef>R_stock</bpmn:targetRef></bpmn:dataOutputAssociation>"
		 @"</bpmn:serviceTask><bpmn:endEvent id=\"end\"/>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"start\" targetRef=\"take\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"take\" targetRef=\"end\"/>"
		 @"</bpmn:process></bpmn:definitions>";
}

/* A data store is the engine's, not an instance's: null once deployed,
 * what one instance writes there is what the next one reads. */
- (void)testADataStoreOutlivesTheInstancesThatShareIt
{
	NSError *error = nil;
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:WFDataStoreDocument() error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	XCTAssertEqualObjects([[definition nodeWithId:@"take"] dataStores], (@[ @"stock" ]));
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *first = [self run:definition engine:engine variables:@{}];
	XCTAssertEqualObjects([engine.runtimeService valueOfDataStore:@"stock" error:&error], [NSNull null], @"%@", error);
	XCTAssertNil([engine.runtimeService valueOfDataStore:@"nothing" error:&error]);
	XCTAssertNotNil(error);

	WFExternalTask *task = [self fetch:@"take" engine:engine];
	XCTAssertEqualObjects([task.variables objectForKey:@"count"], [NSNull null]);
	XCTAssertTrue([engine.externalTaskService complete:task.externalTaskId workerId:@"w"
	                                         variables:@{ @"left": @5 } error:&error], @"%@", error);
	XCTAssertTrue([self ended:first engine:engine]);
	XCTAssertEqualObjects([engine.runtimeService valueOfDataStore:@"stock" error:NULL], @5);

	WFProcessInstance *second = [engine.runtimeService startProcessInstanceByKey:@"pick" variables:@{} error:&error];
	XCTAssertNotNil(second, @"%@", error);
	task = [self fetch:@"take" engine:engine];
	XCTAssertEqualObjects([task.variables objectForKey:@"count"], @5);
	XCTAssertTrue([engine.externalTaskService complete:task.externalTaskId workerId:@"w"
	                                         variables:@{ @"left": @4 } error:&error], @"%@", error);
	XCTAssertEqualObjects([engine.runtimeService valueOfDataStore:@"stock" error:NULL], @4);
	XCTAssertNil([[engine.runtimeService variablesForProcessInstance:second.processInstanceId error:NULL]
		objectForKey:@"stock"], @"not a variable");
}

- (void)testDataStoresAreWrittenAndReadBack
{
	NSError *error = nil;
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:WFDataStoreDocument() error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	XCTAssertNotNil(written, @"%@", error);
	XCTAssertTrue([written rangeOfString:@"<bpmn:dataStore id=\"DataStore_stock\" name=\"stock\""].location
		!= NSNotFound, @"%@", written);
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertNotNil(again, @"%@\n%@", error, written);
	WFFlowNode *take = [again nodeWithId:@"take"];
	XCTAssertEqualObjects(take.dataStores, (@[ @"stock" ]), @"%@", written);
	XCTAssertEqualObjects([take.inputParameters valueForKey:@"name"], (@[ @"count" ]));
	XCTAssertEqualObjects([[take.inputParameters lastObject] expression].expressionString, @"stock");
	XCTAssertEqualObjects([take.outputParameters valueForKey:@"name"], (@[ @"stock" ]));
	XCTAssertEqualObjects([[take.outputParameters lastObject] expression].expressionString, @"left");
}

/* An order process whose events carry data: the message start's data
 * output amount goes to the data object total; the signal catch's carrier
 * to shipment; the message throw's data input sum, total + 1, is what its
 * message carries. What else came is not set. */
static NSString *
WFEventDataDocument(void)
{
	return
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" id=\"d\">"
		 @"<bpmn:message id=\"M\" name=\"order\"/><bpmn:message id=\"N\" name=\"notify\"/>"
		 @"<bpmn:signal id=\"S\" name=\"shipped\"/>"
		 @"<bpmn:process id=\"orderData\" isExecutable=\"true\">"
		 @"<bpmn:dataObject id=\"DO_total\" name=\"total\"/><bpmn:dataObject id=\"DO_ship\" name=\"shipment\"/>"
		 @"<bpmn:dataObjectReference id=\"R_total\" dataObjectRef=\"DO_total\"/>"
		 @"<bpmn:dataObjectReference id=\"R_ship\" dataObjectRef=\"DO_ship\"/>"
		 @"<bpmn:startEvent id=\"start\"><bpmn:dataOutput id=\"O_amount\" name=\"amount\"/>"
		 @"<bpmn:dataOutputAssociation><bpmn:sourceRef>O_amount</bpmn:sourceRef>"
		 @"<bpmn:targetRef>R_total</bpmn:targetRef></bpmn:dataOutputAssociation>"
		 @"<bpmn:messageEventDefinition messageRef=\"M\"/></bpmn:startEvent>"
		 @"<bpmn:intermediateCatchEvent id=\"wait\"><bpmn:dataOutput id=\"O_carrier\" name=\"carrier\"/>"
		 @"<bpmn:dataOutputAssociation><bpmn:sourceRef>O_carrier</bpmn:sourceRef>"
		 @"<bpmn:targetRef>R_ship</bpmn:targetRef></bpmn:dataOutputAssociation>"
		 @"<bpmn:signalEventDefinition signalRef=\"S\"/></bpmn:intermediateCatchEvent>"
		 @"<bpmn:intermediateThrowEvent id=\"tell\"><bpmn:dataInput id=\"I_sum\" name=\"sum\"/>"
		 @"<bpmn:dataInputAssociation><bpmn:sourceRef>R_total</bpmn:sourceRef><bpmn:targetRef>I_sum</bpmn:targetRef>"
		 @"<bpmn:transformation>total + 1</bpmn:transformation></bpmn:dataInputAssociation>"
		 @"<bpmn:messageEventDefinition messageRef=\"N\"/></bpmn:intermediateThrowEvent>"
		 @"<bpmn:userTask id=\"look\" camunda:assignee=\"ann\" xmlns:camunda=\"http://camunda.org/schema/1.0/bpmn\"/>"
		 @"<bpmn:endEvent id=\"end\"/>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"start\" targetRef=\"wait\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"wait\" targetRef=\"tell\"/>"
		 @"<bpmn:sequenceFlow id=\"f3\" sourceRef=\"tell\" targetRef=\"look\"/>"
		 @"<bpmn:sequenceFlow id=\"f4\" sourceRef=\"look\" targetRef=\"end\"/>"
		 @"</bpmn:process></bpmn:definitions>";
}

- (void)testEventsCarryDataByTheirAssociations
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	WFMessageRecorder *recorder = [[WFMessageRecorder alloc] init];
	engine.delegate = recorder;
	XCTAssertTrue([engine openWithError:&error], @"%@", error);
	XCTAssertNotNil([engine.repositoryService
		deployResources:@{ @"order.bpmn": [WFEventDataDocument() dataUsingEncoding:NSUTF8StringEncoding] }
		           name:@"order" filterDuplicates:NO error:&error], @"%@", error);
	NSArray *started = [engine.runtimeService correlateMessageToAll:@"order" businessKey:@"o1" correlationKeys:nil
	                                                      variables:@{ @"amount": @5, @"junk": @1 } error:&error];
	XCTAssertEqual([started count], (NSUInteger)1, @"%@", error);
	NSString *pid = [started firstObject];
	NSDictionary *variables = [engine.runtimeService variablesForProcessInstance:pid error:&error];
	XCTAssertEqualObjects(variables, (@{ @"total": @5, @"shipment": [NSNull null] }),
		@"only what the start's association gave");
	XCTAssertTrue([engine.runtimeService signal:@"shipped" variables:@{ @"carrier": @"ups" } error:&error], @"%@", error);
	[engine waitUntilSettled:pid timeout:10.0];
	variables = [engine.runtimeService variablesForProcessInstance:pid error:&error];
	XCTAssertEqualObjects([variables objectForKey:@"shipment"], @"ups");
	XCTAssertNil([variables objectForKey:@"carrier"]);
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5.0];
	while ([deadline timeIntervalSinceNow] > 0 && [[recorder messages] count] == 0) {
		[NSThread sleepForTimeInterval:0.02];
	}
	XCTAssertEqualObjects([recorder messages], @[ @"notify" ]);
	XCTAssertEqualObjects([[recorder variables] firstObject], (@{ @"sum": @6 }), @"its data input, not every variable");

	/* Written as camunda:inputOutput, and read back the same. */
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:WFEventDataDocument() error:&error];
	NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertNotNil(again, @"%@\n%@", error, written);
	XCTAssertEqualObjects([[[again nodeWithId:@"start"] outputParameters] valueForKey:@"name"], @[ @"total" ]);
	XCTAssertEqualObjects([[[again nodeWithId:@"wait"] outputParameters] valueForKey:@"name"], @[ @"shipment" ]);
	XCTAssertEqualObjects([[[again nodeWithId:@"tell"] inputParameters] valueForKey:@"name"], @[ @"sum" ]);
}
