/* Included into a class of each backend's suite: see WFTestCase.h. */

#pragma mark - Tenants

/* A process key with a user task, work, between start and end; body goes
 * into the definitions before the process, elements into the process. */
static NSData *
WFTenantDocument(NSString *key, NSString *body, NSString *elements, NSString *first)
{
	return [[NSString stringWithFormat:
		@"<bpmn:definitions xmlns:bpmn=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/bpmn\" id=\"d\">%@"
		 @"<bpmn:process id=\"%@\" isExecutable=\"true\">%@"
		 @"<bpmn:userTask id=\"work\" camunda:assignee=\"ann\"/><bpmn:endEvent id=\"end\"/>"
		 @"<bpmn:sequenceFlow id=\"f1\" sourceRef=\"start\" targetRef=\"%@\"/>"
		 @"<bpmn:sequenceFlow id=\"f9\" sourceRef=\"work\" targetRef=\"end\"/>"
		 @"</bpmn:process></bpmn:definitions>", body, key, elements, first]
		dataUsingEncoding:NSUTF8StringEncoding];
}

/* start -> work -> end. */
static NSData *
WFTenantPlainDocument(NSString *key)
{
	return WFTenantDocument(key, @"", @"<bpmn:startEvent id=\"start\"/>", @"work");
}

/* start -> step -> work -> end, step's element given. */
static NSData *
WFTenantStepDocument(NSString *key, NSString *body, NSString *step)
{
	return WFTenantDocument(key, body, [NSString stringWithFormat:
		@"<bpmn:startEvent id=\"start\"/>%@<bpmn:sequenceFlow id=\"f2\" sourceRef=\"step\" targetRef=\"work\"/>", step],
		@"step");
}

/* A decision rate, a literal expression whose value is the text. */
static NSData *
WFTenantRateDmn(NSString *text)
{
	return [[NSString stringWithFormat:
		@"<definitions xmlns=\"https://www.omg.org/spec/DMN/20191111/MODEL/\" id=\"d\" name=\"D\" namespace=\"n\">"
		 @"<decision id=\"rate\" name=\"Rate\"><variable id=\"v\" name=\"rate\" typeRef=\"string\"/>"
		 @"<literalExpression id=\"le\"><text>\"%@\"</text></literalExpression></decision></definitions>", text]
		dataUsingEncoding:NSUTF8StringEncoding];
}

- (WFDeployment *)deploy:(NSDictionary *)resources
                    name:(NSString *)name
                  tenant:(NSString *)tenantId
                  engine:(WFProcessEngine *)engine
{
	NSError *error = nil;
	WFDeployment *deployment = [engine.repositoryService deployResources:resources name:name tenantId:tenantId
	                                                    filterDuplicates:NO error:&error];
	XCTAssertNotNil(deployment, @"%@", error);
	XCTAssertEqualObjects(deployment.tenantId, tenantId);
	return deployment;
}

- (WFProcessInstance *)start:(NSString *)key
                      tenant:(NSString *)tenantId
                   variables:(NSDictionary *)variables
                      engine:(WFProcessEngine *)engine
{
	NSError *error = nil;
	WFProcessInstance *instance = [engine.runtimeService startProcessInstanceByKey:key tenantId:tenantId
	                                                                   businessKey:nil variables:variables
	                                                                         error:&error];
	XCTAssertNotNil(instance, @"%@ for %@: %@", key, tenantId, error);
	return instance;
}

/* The tenant of the only task of the instance, or "none". */
- (NSString *)taskTenantOf:(NSString *)processInstanceId engine:(WFProcessEngine *)engine
{
	NSArray *tasks = [engine.taskService tasksForProcessInstance:processInstanceId];
	XCTAssertEqual([tasks count], (NSUInteger)1, @"%@", tasks);
	return [[tasks firstObject] tenantId] ?: @"none";
}

/* A key each tenant deploys is versioned apart, and so is one deployed for
 * none; what names no tenant refuses a key several deployed; an instance,
 * its tasks and its history are its definition's tenant's, and stay
 * there. */
- (void)testDefinitionsAreVersionedPerTenant
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSDictionary *order = @{ @"order.bpmn": WFTenantPlainDocument(@"order") };
	WFDeployment *first = [self deploy:order name:@"order" tenant:@"a" engine:engine];
	WFDeployment *second = [self deploy:order name:@"order" tenant:@"a" engine:engine];
	[self deploy:order name:@"order" tenant:@"b" engine:engine];
	[self deploy:order name:@"order" tenant:nil engine:engine];

	WFProcessDefinition *a = [engine.repositoryService latestDefinitionForKey:@"order" tenantId:@"a" error:&error];
	XCTAssertEqual(a.version, (NSInteger)2, @"%@", error);
	XCTAssertEqualObjects(a.tenantId, @"a");
	XCTAssertEqualObjects(a.deploymentId, second.deploymentId);
	WFProcessDefinition *b = [engine.repositoryService latestDefinitionForKey:@"order" tenantId:@"b" error:&error];
	XCTAssertEqual(b.version, (NSInteger)1, @"%@", error);
	XCTAssertEqualObjects(b.tenantId, @"b");
	WFProcessDefinition *shared = [engine.repositoryService latestDefinitionForKey:@"order" tenantId:nil error:&error];
	XCTAssertEqual(shared.version, (NSInteger)1, @"%@", error);
	XCTAssertNil(shared.tenantId);
	XCTAssertEqualObjects([[engine.repositoryService definitionForKey:@"order" version:1 tenantId:@"a" error:&error]
		deploymentId], first.deploymentId, @"%@", error);
	XCTAssertNil([engine.repositoryService latestDefinitionForKey:@"order" tenantId:@"c" error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"for tenant c"].location != NSNotFound, @"%@", error);

	XCTAssertNil([engine.repositoryService latestDefinitionForKey:@"order" error:&error]);
	XCTAssertEqual([error code], (NSInteger)WFErrorConflict);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"name the tenant"].location != NSNotFound, @"%@", error);
	XCTAssertNil([engine.runtimeService startProcessInstanceByKey:@"order" variables:nil error:&error]);
	XCTAssertEqual([error code], (NSInteger)WFErrorConflict);

	/* Duplicates are the tenant's own latest deployment's. */
	XCTAssertEqualObjects([[engine.repositoryService deployResources:order name:@"order" tenantId:@"a"
	                                                filterDuplicates:YES error:&error] deploymentId],
		second.deploymentId, @"%@", error);
	WFDeployment *other = [engine.repositoryService deployResources:order name:@"order" tenantId:@"c"
	                                               filterDuplicates:YES error:&error];
	XCTAssertEqualObjects(other.tenantId, @"c", @"%@", error);
	XCTAssertEqual([[other.definitions firstObject] version], (NSInteger)1);

	WFProcessInstance *instance = [self start:@"order" tenant:@"b" variables:nil engine:engine];
	XCTAssertEqualObjects(instance.tenantId, @"b");
	XCTAssertEqualObjects(instance.definitionId, b.definitionId);
	XCTAssertEqualObjects([[engine.runtimeService processInstanceWithId:instance.processInstanceId error:NULL]
		tenantId], @"b");
	XCTAssertEqualObjects([self taskTenantOf:instance.processInstanceId engine:engine], @"b");
	XCTAssertEqualObjects([[engine.historyService historicProcessInstanceWithId:instance.processInstanceId]
		tenantId], @"b");
	WFProcessInstance *none = [self start:@"order" tenant:nil variables:nil engine:engine];
	XCTAssertNil(none.tenantId);
	XCTAssertEqualObjects([self taskTenantOf:none.processInstanceId engine:engine], @"none");
	NSArray *found = [engine.taskService tasksMatching:[[WFTaskQuery query] tenantIdIn:@[ @"b" ]]
	                                             first:0 max:0 error:&error];
	XCTAssertEqualObjects([found valueForKey:@"processInstanceId"], @[ instance.processInstanceId ], @"%@", error);
	found = [engine.taskService tasksMatching:[[WFTaskQuery query] tenantIdIn:@[ [NSNull null] ]]
	                                    first:0 max:0 error:&error];
	XCTAssertEqualObjects([found valueForKey:@"processInstanceId"], @[ none.processInstanceId ], @"%@", error);

	XCTAssertFalse([engine.runtimeService validateMigrationPlan:[WFMigrationPlan planFromDefinition:b.definitionId
	                                                                                    toDefinition:a.definitionId]
	                                                       error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"between tenants"].location != NSNotFound, @"%@", error);
}

/* A call activity calls, and a business rule task evaluates, the process
 * or decision of its own process's tenant, else a shared one; the tenant
 * an attribute names, literally or by an expression (null: none), in its
 * place. */
- (void)testCallActivitiesAndDecisionsLookInTheirTenant
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	[self deploy:@{ @"child.bpmn": WFTenantPlainDocument(@"child") } name:@"child" tenant:@"a" engine:engine];
	[self deploy:@{ @"child.bpmn": WFTenantPlainDocument(@"child") } name:@"child" tenant:nil engine:engine];
	NSDictionary *callers = @{
		@"own": @"",
		@"literal": @" camunda:calledElementTenantId=\"a\"",
		@"computed": @" camunda:calledElementTenantId=\"=which\"",
	};
	for (NSString *key in callers) {
		NSData *caller = WFTenantStepDocument(key, @"", [NSString stringWithFormat:
			@"<bpmn:callActivity id=\"step\" calledElement=\"child\"%@/>", [callers objectForKey:key]]);
		for (NSString *tenant in @[ @"a", @"b" ]) {
			[self deploy:@{ @"caller.bpmn": caller } name:key tenant:tenant engine:engine];
		}
	}
	/* Each caller's child instance, by the tenant it ran in. */
	NSString * (^calledTenant)(NSString *, NSString *, NSDictionary *) =
		^NSString *(NSString *key, NSString *tenant, NSDictionary *variables) {
			WFProcessInstance *caller = [self start:key tenant:tenant variables:variables engine:engine];
			NSArray *children = [engine.runtimeService subProcessInstancesOf:caller.processInstanceId error:NULL];
			return [children count] == 1 ? ([[children firstObject] tenantId] ?: @"none") : @"not called";
		};
	XCTAssertEqualObjects(calledTenant(@"own", @"a", nil), @"a", @"the caller's tenant's");
	XCTAssertEqualObjects(calledTenant(@"own", @"b", nil), @"none", @"b has none: the shared one");
	XCTAssertEqualObjects(calledTenant(@"literal", @"b", nil), @"a");
	XCTAssertEqualObjects(calledTenant(@"computed", @"b", @{ @"which": @"a" }), @"a");
	XCTAssertEqualObjects(calledTenant(@"computed", @"a", @{ @"which": [NSNull null] }), @"none");
	XCTAssertNil([engine.runtimeService startProcessInstanceByKey:@"computed" tenantId:@"a" businessKey:nil
	                                                    variables:@{ @"which": @"c" } error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"for tenant c"].location != NSNotFound, @"%@", error);
	XCTAssertNil([engine.runtimeService startProcessInstanceByKey:@"computed" tenantId:@"a" businessKey:nil
	                                                    variables:@{ @"which": @7 } error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"not a tenant id"].location != NSNotFound, @"%@", error);

	[self deploy:@{ @"rate.dmn": WFTenantRateDmn(@"a's") } name:@"rate" tenant:@"a" engine:engine];
	[self deploy:@{ @"rate.dmn": WFTenantRateDmn(@"shared") } name:@"rate" tenant:nil engine:engine];
	NSData *pricing = WFTenantStepDocument(@"pricing", @"",
		@"<bpmn:businessRuleTask id=\"step\" camunda:decisionRef=\"rate\" camunda:resultVariable=\"rate\" "
		 @"camunda:mapDecisionResult=\"singleEntry\"/>");
	NSData *pinned = WFTenantStepDocument(@"pinned", @"",
		@"<bpmn:businessRuleTask id=\"step\" camunda:decisionRef=\"rate\" camunda:resultVariable=\"rate\" "
		 @"camunda:mapDecisionResult=\"singleEntry\" camunda:decisionRefTenantId=\"a\"/>");
	for (NSString *tenant in @[ @"a", @"b" ]) {
		[self deploy:@{ @"pricing.bpmn": pricing, @"pinned.bpmn": pinned } name:@"pricing" tenant:tenant engine:engine];
	}
	NSDictionary *rates = @{ @[ @"pricing", @"a" ]: @"a's", @[ @"pricing", @"b" ]: @"shared",
	                         @[ @"pinned", @"b" ]: @"a's" };
	for (NSArray *run in rates) {
		WFProcessInstance *instance = [self start:[run firstObject] tenant:[run lastObject] variables:nil engine:engine];
		XCTAssertEqualObjects([[engine.runtimeService variablesForProcessInstance:instance.processInstanceId error:NULL]
			objectForKey:@"rate"], [rates objectForKey:run], @"%@", run);
	}
	XCTAssertEqualObjects([[engine.decisionService evaluateDecisionByKey:@"rate" version:0 tenantId:@"a"
	                                                           variables:@{} error:&error]
		singleEntry:NULL], @"a's", @"%@", error);
}

/* A signal or message the API sends for a tenant reaches its instances
 * and starts alone; one an instance throws reaches its tenant's and the
 * shared ones. */
- (void)testSignalsAndMessagesStayInTheirTenant
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSString *signal = @"<bpmn:signal id=\"S\" name=\"go\"/>";
	NSData *waiter = WFTenantStepDocument(@"waiter", signal,
		@"<bpmn:intermediateCatchEvent id=\"step\"><bpmn:signalEventDefinition signalRef=\"S\"/>"
		 @"</bpmn:intermediateCatchEvent>");
	NSData *shouter = WFTenantStepDocument(@"shouter", signal,
		@"<bpmn:intermediateThrowEvent id=\"step\"><bpmn:signalEventDefinition signalRef=\"S\"/>"
		 @"</bpmn:intermediateThrowEvent>");
	NSData *mail = WFTenantDocument(@"mail", @"<bpmn:message id=\"M\" name=\"mail\"/>",
		@"<bpmn:startEvent id=\"start\"><bpmn:messageEventDefinition messageRef=\"M\"/></bpmn:startEvent>", @"work");
	NSMutableDictionary *waiting = [NSMutableDictionary dictionary];
	for (NSString *tenant in @[ @"a", @"b", @"none" ]) {
		NSString *tenantId = [tenant isEqualToString:@"none"] ? nil : tenant;
		[self deploy:@{ @"waiter.bpmn": waiter, @"shouter.bpmn": shouter, @"mail.bpmn": mail }
		        name:@"events" tenant:tenantId engine:engine];
		[waiting setObject:[self start:@"waiter" tenant:tenantId variables:nil engine:engine].processInstanceId
		            forKey:tenant];
	}
	/* Which tenants' waiters have moved on to work. */
	NSArray * (^moved)(void) = ^NSArray *(void) {
		NSMutableArray *tenants = [NSMutableArray array];
		for (NSString *tenant in @[ @"a", @"b", @"none" ]) {
			if ([[engine.taskService tasksForProcessInstance:[waiting objectForKey:tenant]] count] > 0) {
				[tenants addObject:tenant];
			}
		}
		return tenants;
	};
	XCTAssertTrue([engine.runtimeService signal:@"go" tenantId:@"b" variables:nil error:&error], @"%@", error);
	XCTAssertEqualObjects(moved(), @[ @"b" ]);
	for (NSString *tenant in @[ @"b", @"none" ]) {
		[waiting setObject:[self start:@"waiter" tenant:[tenant isEqualToString:@"none"] ? nil : tenant
		                     variables:nil engine:engine].processInstanceId forKey:tenant];
	}
	[self start:@"shouter" tenant:@"a" variables:nil engine:engine];
	XCTAssertEqualObjects(moved(), (@[ @"a", @"none" ]), @"a's throw: a's and the shared waiters");

	XCTAssertFalse([engine.runtimeService correlateMessage:@"mail" businessKey:nil correlationKeys:nil variables:nil
	                                                 error:&error], @"three tenants' starts");
	NSArray *started = [engine.runtimeService correlateMessageToAll:@"mail" tenantId:@"b" businessKey:nil
	                                                correlationKeys:nil variables:nil error:&error];
	XCTAssertEqual([started count], (NSUInteger)1, @"%@", error);
	XCTAssertEqualObjects([[engine.runtimeService processInstanceWithId:[started firstObject] error:NULL] tenantId],
		@"b");
	XCTAssertTrue([engine.runtimeService correlateMessage:@"mail" tenantId:nil businessKey:nil correlationKeys:nil
	                                            variables:nil error:&error], @"%@", error);
	NSArray *shared = [engine.taskService tasksMatching:[[[WFTaskQuery query] processDefinitionKey:@"mail"]
	                                                        tenantIdIn:@[ [NSNull null] ]]
	                                              first:0 max:0 error:&error];
	XCTAssertEqual([shared count], (NSUInteger)1, @"the shared one's start: %@", error);
}

/* A data store is its tenant's: each tenant's instances share their own. */
- (void)testDataStoresArePerTenant
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:nil];
	NSData *store = WFTenantStepDocument(@"stock", @"<bpmn:dataStore id=\"DS\" name=\"stock\"/>",
		@"<bpmn:dataStoreReference id=\"R\" dataStoreRef=\"DS\"/>"
		 @"<bpmn:serviceTask id=\"step\" camunda:type=\"external\" camunda:topic=\"take\">"
		 @"<bpmn:ioSpecification><bpmn:dataOutput id=\"O\" name=\"left\"/>"
		 @"<bpmn:outputSet><bpmn:dataOutputRefs>O</bpmn:dataOutputRefs></bpmn:outputSet></bpmn:ioSpecification>"
		 @"<bpmn:dataOutputAssociation><bpmn:sourceRef>O</bpmn:sourceRef><bpmn:targetRef>R</bpmn:targetRef>"
		 @"</bpmn:dataOutputAssociation></bpmn:serviceTask>");
	for (NSString *tenant in @[ @"a", @"b" ]) {
		[self deploy:@{ @"stock.bpmn": store } name:@"stock" tenant:tenant engine:engine];
	}
	XCTAssertEqualObjects([engine.runtimeService valueOfDataStore:@"stock" tenantId:@"a" error:&error], [NSNull null],
		@"%@", error);
	XCTAssertNil([engine.runtimeService valueOfDataStore:@"stock" error:&error], @"none of no tenant");
	[self start:@"stock" tenant:@"a" variables:nil engine:engine];
	[self start:@"stock" tenant:@"b" variables:nil engine:engine];
	/* Only a's worker sees a's task. */
	NSArray *tasks = [engine.externalTaskService fetchAndLock:5 workerId:@"w" topics:@{ @"take": @60 } variableNames:nil
	                                                  tenants:@[ @"a" ] error:&error];
	XCTAssertEqual([tasks count], (NSUInteger)1, @"%@", error);
	XCTAssertEqualObjects([[tasks firstObject] tenantId], @"a");
	XCTAssertTrue([engine.externalTaskService complete:[[tasks firstObject] externalTaskId] workerId:@"w"
	                                         variables:@{ @"left": @5 } error:&error], @"%@", error);
	XCTAssertEqualObjects([engine.runtimeService valueOfDataStore:@"stock" tenantId:@"a" error:NULL], @5);
	XCTAssertEqualObjects([engine.runtimeService valueOfDataStore:@"stock" tenantId:@"b" error:NULL], [NSNull null]);
}

- (void)testReadsAndWritesTenantReferences
{
	NSError *error = nil;
	NSData *data = WFTenantDocument(@"refs", @"",
		@"<bpmn:startEvent id=\"start\"/>"
		 @"<bpmn:callActivity id=\"call\" calledElement=\"child\" camunda:calledElementTenantId=\"acme\"/>"
		 @"<bpmn:callActivity id=\"computed\" calledElement=\"child\" camunda:calledElementTenantId=\"=tenant\"/>"
		 @"<bpmn:businessRuleTask id=\"decide\" camunda:decisionRef=\"rate\" camunda:decisionRefTenantId=\"${t}\"/>"
		 @"<bpmn:sequenceFlow id=\"f2\" sourceRef=\"call\" targetRef=\"computed\"/>"
		 @"<bpmn:sequenceFlow id=\"f3\" sourceRef=\"computed\" targetRef=\"decide\"/>"
		 @"<bpmn:sequenceFlow id=\"f4\" sourceRef=\"decide\" targetRef=\"work\"/>", @"call");
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:
		[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] error:&error];
	XCTAssertNotNil(definition, @"%@", error);
	for (int pass = 0; pass < 2; pass++) {
		WFCallActivity *call = (WFCallActivity *)[definition nodeWithId:@"call"];
		XCTAssertEqualObjects(call.calledElementTenantId, @"acme");
		XCTAssertNil(call.calledElementTenantIdExpression);
		WFCallActivity *computed = (WFCallActivity *)[definition nodeWithId:@"computed"];
		XCTAssertNil(computed.calledElementTenantId);
		XCTAssertEqualObjects(computed.calledElementTenantIdExpression.expressionString, @"tenant");
		WFTask *decide = (WFTask *)[definition nodeWithId:@"decide"];
		XCTAssertEqualObjects(decide.decisionRefTenantIdExpression.expressionString, @"t");
		NSString *written = [WFBpmnWriter XMLStringFromDefinition:definition error:&error];
		XCTAssertTrue([written rangeOfString:@"camunda:calledElementTenantId=\"acme\""].location != NSNotFound,
			@"%@", written);
		definition = [WFBpmnReader definitionFromXMLString:written error:&error];
		XCTAssertNotNil(definition, @"%@\n%@", error, written);
	}
	WFDefinitionBuilder *builder = [WFDefinitionBuilder process:@"bare"];
	[[[[builder addStart:@"start"] addTask:@"step"] addEnd:@"end"] setTenantId:@"a" expression:nil forElement:@"step"];
	[[builder connect:@"start" to:@"step"] connect:@"step" to:@"end"];
	XCTAssertNil([builder build:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"needs a decision"].location != NSNotFound, @"%@", error);
}
