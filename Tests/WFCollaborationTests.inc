/* Included into a class of each backend's suite: see WFTestCase.h. */

#pragma mark - Collaborations: message flows and conversations

/*
 * An order and its supplier, two pools of one collaboration. The order's
 * send task sends "order" along a message flow to the supplier's pool,
 * whose message start starts an instance; the supplier's end event sends
 * "shipment" back along a flow to the order's receive task. keys is put
 * into the collaboration, properties beside it.
 */
- (NSString *)orderAndSupplierWithKeys:(NSString *)keys properties:(NSString *)properties
{
	return [NSString stringWithFormat:
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" id=\"d\">"
		 @"<bpmn:message id=\"M\" name=\"order\"/><bpmn:message id=\"R\" name=\"shipment\"/>%@"
		 @"<bpmn:collaboration id=\"c\">"
		  @"<bpmn:participant id=\"P_order\" processRef=\"order\"/>"
		  @"<bpmn:participant id=\"P_supplier\" processRef=\"supplier\"/>"
		  @"<bpmn:participant id=\"P_customer\"/>"
		  @"<bpmn:messageFlow id=\"mf1\" sourceRef=\"request\" targetRef=\"P_supplier\" messageRef=\"M\"/>"
		  @"<bpmn:messageFlow id=\"mf2\" sourceRef=\"shipped\" targetRef=\"await\"/>"
		  @"<bpmn:messageFlow id=\"mf3\" sourceRef=\"P_customer\" targetRef=\"s1\"/>%@"
		 @"</bpmn:collaboration>"
		 @"<bpmn:process id=\"order\" isExecutable=\"true\">"
		  @"<bpmn:startEvent id=\"s1\"/><bpmn:sendTask id=\"request\" messageRef=\"M\"/>"
		  @"<bpmn:receiveTask id=\"await\" messageRef=\"R\"/><bpmn:endEvent id=\"e1\"/>"
		  @"<bpmn:sequenceFlow id=\"o1\" sourceRef=\"s1\" targetRef=\"request\"/>"
		  @"<bpmn:sequenceFlow id=\"o2\" sourceRef=\"request\" targetRef=\"await\"/>"
		  @"<bpmn:sequenceFlow id=\"o3\" sourceRef=\"await\" targetRef=\"e1\"/>"
		 @"</bpmn:process>"
		 @"<bpmn:process id=\"supplier\" isExecutable=\"true\">"
		  @"<bpmn:startEvent id=\"s2\"><bpmn:messageEventDefinition messageRef=\"M\"/></bpmn:startEvent>"
		  @"<bpmn:userTask id=\"ship\"/>"
		  @"<bpmn:endEvent id=\"shipped\"><bpmn:messageEventDefinition messageRef=\"R\"/></bpmn:endEvent>"
		  @"<bpmn:sequenceFlow id=\"u1\" sourceRef=\"s2\" targetRef=\"ship\"/>"
		  @"<bpmn:sequenceFlow id=\"u2\" sourceRef=\"ship\" targetRef=\"shipped\"/>"
		 @"</bpmn:process>"
		 @"<bpmn:choreography id=\"ch\"/>"
		@"</bpmn:definitions>", properties ?: @"", keys ?: @""];
}

- (NSString *)orderKey
{
	return @"<bpmn:conversation id=\"ordering\"><bpmn:messageFlowRef>mf1</bpmn:messageFlowRef>"
	       @"<bpmn:correlationKey id=\"byOrder\"><bpmn:correlationPropertyRef>orderProperty</bpmn:correlationPropertyRef>"
	       @"</bpmn:correlationKey></bpmn:conversation>";
}

- (NSString *)orderProperty
{
	return @"<bpmn:correlationProperty id=\"orderProperty\" name=\"order\">"
	       @"<bpmn:correlationPropertyRetrievalExpression messageRef=\"M\"><bpmn:messagePath>orderId</bpmn:messagePath>"
	       @"</bpmn:correlationPropertyRetrievalExpression>"
	       @"<bpmn:correlationPropertyRetrievalExpression messageRef=\"R\"><bpmn:messagePath>orderId</bpmn:messagePath>"
	       @"</bpmn:correlationPropertyRetrievalExpression></bpmn:correlationProperty>";
}

- (BOOL)deployXML:(NSString *)xml engine:(WFProcessEngine *)engine error:(NSError **)error
{
	return [engine.repositoryService deployResources:@{ @"collaboration.bpmn": [xml dataUsingEncoding:NSUTF8StringEncoding] }
	                                            name:@"collaboration"
	                                filterDuplicates:NO
	                                           error:error] != nil;
}

/* The supplier instances: the only ones with a user task. */
- (NSArray<WFProcessInstance *> *)suppliers:(WFProcessEngine *)engine
{
	NSMutableArray *instances = [NSMutableArray array];
	for (NSString *pid in [[self rows:@"WFTask" engine:engine] valueForKey:@"processInstanceId"]) {
		[instances addObject:[engine.runtimeService processInstanceWithId:pid error:NULL]];
	}
	return instances;
}

- (void)testReadsMessageFlowsAndConversations
{
	NSError *error = nil;
	NSArray *definitions = [WFBpmnReader definitionsFromData:
		[[self orderAndSupplierWithKeys:[self orderKey] properties:[self orderProperty]]
			dataUsingEncoding:NSUTF8StringEncoding] error:&error];
	XCTAssertEqual([definitions count], (NSUInteger)2, @"%@", error);
	WFProcessDefinition *order = [definitions firstObject];
	XCTAssertEqualObjects([order.messageFlows valueForKey:@"flowId"], @[ @"mf1" ], @"the customer's is not the engine's");
	WFMessageFlow *flow = [order.messageFlows firstObject];
	XCTAssertEqualObjects(flow.sourceId, @"request");
	XCTAssertEqualObjects(flow.targetProcessKey, @"supplier");
	XCTAssertNil(flow.targetId, @"to the pool");
	XCTAssertEqualObjects(flow.messageName, @"order");
	XCTAssertEqualObjects([(WFTask *)[order nodeWithId:@"request"] messageName], @"order");
	NSString *written = [WFBpmnWriter XMLStringFromDefinition:order error:&error];
	WFProcessDefinition *again = [WFBpmnReader definitionFromXMLString:written error:&error];
	XCTAssertEqualObjects([(WFTask *)[again nodeWithId:@"request"] messageName], @"order", @"%@\n%@", error, written);
	WFProcessDefinition *supplier = [definitions lastObject];
	XCTAssertEqualObjects([[supplier.messageFlows firstObject] targetId], @"await");
	XCTAssertNil([[supplier.messageFlows firstObject] messageName]);
	for (WFProcessDefinition *each in definitions) {
		XCTAssertEqualObjects([each.correlationProperties valueForKey:@"name"], @[ @"order" ]);
		XCTAssertEqualObjects([each correlationKeysOfMessage:@"shipment" payload:@{ @"orderId": @7 }], @{ @"order": @7 });
		XCTAssertEqualObjects([each correlationKeysOfMessage:@"other" payload:@{ @"orderId": @7 }], @{});
	}
}

- (void)testRefusesMessageFlowsTheEngineCannotFollow
{
	NSString *xml = [self orderAndSupplierWithKeys:nil properties:nil];
	NSDictionary *refused = @{
		[xml stringByReplacingOccurrencesOfString:@"sourceRef=\"shipped\" targetRef=\"await\""
			withString:@"sourceRef=\"shipped\" targetRef=\"e1\""]:
			@"takes shipment to e1, which does not wait for it",
		[xml stringByReplacingOccurrencesOfString:@"sourceRef=\"shipped\" targetRef=\"await\""
			withString:@"sourceRef=\"shipped\" targetRef=\"ship\""]:
			@"goes between pools",
		[xml stringByReplacingOccurrencesOfString:@"targetRef=\"P_supplier\" messageRef=\"M\""
			withString:@"targetRef=\"P_supplier\" messageRef=\"R\""]: @"carries shipment, which request does not send",
		[xml stringByReplacingOccurrencesOfString:@"<bpmn:sendTask id=\"request\" messageRef=\"M\"/>"
			withString:@"<bpmn:sendTask id=\"request\"/>"]: @"a send task sends its messageRef",
		[self orderAndSupplierWithKeys:[self orderKey] properties:nil]: @"names correlation property orderProperty",
	};
	for (NSString *document in refused) {
		NSError *error = nil;
		XCTAssertNil([WFBpmnReader definitionsFromData:[document dataUsingEncoding:NSUTF8StringEncoding] error:&error],
			@"%@", document);
		XCTAssertTrue([[error localizedDescription] rangeOfString:[refused objectForKey:document]].location != NSNotFound,
			@"%@", error);
	}
}

/* A flow to the supplier's message start event, not its pool, starts an
 * instance just the same. */
- (void)testAFlowToAMessageStartEventStartsTheProcess
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *xml = [[self orderAndSupplierWithKeys:nil properties:nil]
		stringByReplacingOccurrencesOfString:@"targetRef=\"P_supplier\"" withString:@"targetRef=\"s2\""];
	XCTAssertTrue([self deployXML:xml engine:engine error:&error], @"%@", error);
	NSString *order = [engine.runtimeService startProcessInstanceByKey:@"order" businessKey:@"o-1" variables:nil
	                                                             error:&error].processInstanceId;
	XCTAssertNotNil(order, @"%@", error);
	NSArray *suppliers = [self suppliers:engine];
	XCTAssertEqual([suppliers count], (NSUInteger)1);
	XCTAssertEqualObjects([[suppliers firstObject] businessKey], @"o-1");
}

/* Along the flows, by business key: the send task starts the supplier
 * with the order's business key, and the supplier's end event reaches the
 * order with it, not the other one waiting. The delegate hears both. */
- (void)testMessagesGoAlongTheFlowsByBusinessKey
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	WFMessageRecorder *recorder = [[WFMessageRecorder alloc] init];
	engine.delegate = recorder;
	XCTAssertTrue([self deployXML:[self orderAndSupplierWithKeys:nil properties:nil] engine:engine error:&error], @"%@", error);
	NSString *first = [engine.runtimeService startProcessInstanceByKey:@"order" businessKey:@"o-1" variables:nil
	                                                             error:&error].processInstanceId;
	XCTAssertNotNil(first, @"%@", error);
	NSString *second = [engine.runtimeService startProcessInstanceByKey:@"order" businessKey:@"o-2" variables:nil
	                                                              error:&error].processInstanceId;
	XCTAssertNotNil(second, @"%@", error);
	XCTAssertEqualObjects([self active:first engine:engine], @[ @"await" ]);
	NSArray *suppliers = [self suppliers:engine];
	XCTAssertEqual([suppliers count], (NSUInteger)2);
	NSString *forSecond = nil;
	for (WFProcessInstance *instance in suppliers) {
		if ([instance.businessKey isEqualToString:@"o-2"]) {
			forSecond = instance.processInstanceId;
		}
	}
	XCTAssertNotNil(forSecond);
	[self complete:@"ship" of:forSecond engine:engine variables:nil];
	XCTAssertTrue([self ended:forSecond engine:engine]);
	XCTAssertTrue([self ended:second engine:engine]);
	XCTAssertEqualObjects([self active:first engine:engine], @[ @"await" ]);
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5.0];
	while ([deadline timeIntervalSinceNow] > 0 && [[recorder messages] count] < 3) {
		[NSThread sleepForTimeInterval:0.02];
	}
	XCTAssertEqualObjects([recorder messages], (@[ @"order", @"order", @"shipment" ]));
}

/* By the conversation's correlation key: the order keeps the key as it
 * sends, the supplier as it receives, and the shipment goes to the order
 * whose key it gives. correlateMessage: matches the key too. */
- (void)testMessagesGoAlongTheFlowsByConversationKey
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	XCTAssertTrue([self deployXML:[self orderAndSupplierWithKeys:[self orderKey] properties:[self orderProperty]]
	                       engine:engine error:&error], @"%@", error);
	NSString *first = [engine.runtimeService startProcessInstanceByKey:@"order" variables:@{ @"orderId": @7 }
	                                                             error:&error].processInstanceId;
	NSString *second = [engine.runtimeService startProcessInstanceByKey:@"order" variables:@{ @"orderId": @8 }
	                                                              error:&error].processInstanceId;
	XCTAssertNotNil(second, @"%@", error);
	XCTAssertEqualObjects([[self variables:first engine:engine] objectForKey:@"order"], @7, @"kept as it sent");
	NSString *supplier = nil;
	for (WFProcessInstance *instance in [self suppliers:engine]) {
		if ([[[self variables:instance.processInstanceId engine:engine] objectForKey:@"order"] isEqual:@8]) {
			supplier = instance.processInstanceId;
		}
	}
	XCTAssertNotNil(supplier, @"kept as it received");
	[self complete:@"ship" of:supplier engine:engine variables:nil];
	XCTAssertTrue([self ended:second engine:engine]);
	XCTAssertEqualObjects([self active:first engine:engine], @[ @"await" ]);

	XCTAssertFalse([engine.runtimeService correlateMessage:@"shipment" businessKey:nil correlationKeys:nil
	                                            variables:@{ @"orderId": @9 } error:&error], @"no order 9");
	XCTAssertTrue([engine.runtimeService correlateMessage:@"shipment" businessKey:nil correlationKeys:nil
	                                           variables:@{ @"orderId": @7 } error:&error], @"%@", error);
	XCTAssertTrue([self ended:first engine:engine]);
}

/* One sender, one receiver: none waiting where the flow goes, or more
 * than one, fails the sending command. */
- (void)testAMessageAlongAFlowNeedsOneReceiver
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	XCTAssertTrue([self deployXML:[self orderAndSupplierWithKeys:nil properties:nil] engine:engine error:&error], @"%@", error);
	NSString *order = [engine.runtimeService startProcessInstanceByKey:@"order" variables:nil
	                                                             error:&error].processInstanceId;
	XCTAssertNotNil(order, @"%@", error);
	NSString *other = [engine.runtimeService startProcessInstanceByKey:@"order" variables:nil
	                                                             error:&error].processInstanceId;
	XCTAssertNotNil(other, @"%@", error);
	NSArray *suppliers = [self suppliers:engine];
	XCTAssertEqual([suppliers count], (NSUInteger)2);
	NSString *supplier = [[suppliers firstObject] processInstanceId];
	WFWorkItem *task = [self task:@"ship" of:supplier engine:engine];
	XCTAssertFalse([engine.taskService completeTask:task.taskId variables:nil error:&error],
		@"two orders wait, and nothing tells them apart");
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"reached 2 waiting instances"].location != NSNotFound,
		@"%@", error);
	XCTAssertTrue([engine.runtimeService deleteProcessInstance:other reason:@"test" error:&error], @"%@", error);
	XCTAssertTrue([engine.taskService completeTask:task.taskId variables:nil error:&error], @"%@", error);
	XCTAssertTrue([self ended:order engine:engine]);

	supplier = [[[self suppliers:engine] firstObject] processInstanceId];
	task = [self task:@"ship" of:supplier engine:engine];
	XCTAssertFalse([engine.taskService completeTask:task.taskId variables:nil error:&error], @"no order waits");
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"reached 0"].location != NSNotFound, @"%@", error);
}
