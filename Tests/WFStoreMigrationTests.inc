/* Included into a class of each backend's suite: see WFTestCase.h.
 *
 * A store an older version of the model wrote, opened by this engine. */

/* start -> hotel (reserve; its compensation event subprocess runs
 * cancelRoom) -> undo (compensation end): an event scope and a
 * subscription's configuration, which version 2 added with definitions'
 * version tags. */
- (WFProcessDefinition *)eventScopeDefinition
{
	NSError *error = nil;
	WFDefinitionBuilder *handler = [WFDefinitionBuilder process:@"undoHotel"];
	handler.eventSubProcess = YES;
	[[[handler addCompensationStart:@"cs"] addUserTask:@"cancelRoom" name:@"Cancel room" assignee:@"ann"]
		addEnd:@"ce"];
	[[handler connect:@"cs" to:@"cancelRoom"] connect:@"cancelRoom" to:@"ce"];
	WFDefinitionBuilder *inner = [WFDefinitionBuilder process:@"hotel"];
	[[[inner addStart:@"s"] addUserTask:@"reserve" name:@"Reserve" assignee:@"ann"] addEnd:@"e"];
	[[inner connect:@"s" to:@"reserve"] connect:@"reserve" to:@"e"];
	[inner addEventSubProcess:@"undoHotel" name:@"Undo hotel" inner:[handler build:&error]];
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"trip"];
	[[[b addStart:@"start"] addSubProcess:@"hotel" name:@"Hotel" inner:[inner build:&error]]
		addCompensationEnd:@"undo" activity:nil];
	[[b connect:@"start" to:@"hotel"] connect:@"hotel" to:@"undo"];
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

- (void)testTheModelKeepsEveryVersion
{
	NSArray<NSManagedObjectModel *> *versions = [WFStore modelVersions];
	XCTAssertGreaterThanOrEqual([versions count], (NSUInteger)2);
	XCTAssertEqualObjects([[versions lastObject] entityVersionHashesByName],
	                      [[WFStore model] entityVersionHashesByName], @"the current one last");
	NSEntityDescription *subscription = [[[versions firstObject] entitiesByName] objectForKey:@"WFEventSubscription"];
	XCTAssertNotNil(subscription);
	XCTAssertNil([[subscription attributesByName] objectForKey:@"configuration"], @"version 1 is the first");
}

- (void)testAStoreTheFirstVersionWroteIsMigrated
{
	NSError *error = nil;
	NSURL *url = [self temporaryStoreURL];
	NSString *pid = nil;
	@autoreleasepool {
		WFProcessEngine *first = [self durableEngineAtURL:url handler:nil];
		[self deploy:[self approvalDefinition] engine:first];
		pid = [first.runtimeService startProcessInstanceByKey:@"approval"
		                                            variables:@{ @"amount": @2500 }
		                                                error:&error].processInstanceId;
		XCTAssertNotNil(pid, @"%@", error);
		[first close];
	}
	[self downgradeStoreAtURL:url toModel:[[WFStore modelVersions] firstObject]];
	XCTAssertFalse([self opensWithoutMigrationStoreAtURL:url], @"the store is version 1's");

	WFMapHandler *h = [[WFMapHandler alloc] init];
	[h.results setObject:@{ @"booked": @YES } forKey:@"book"];
	WFProcessEngine *second = [self durableEngineAtURL:url handler:h];
	XCTAssertNotNil(second);
	XCTAssertTrue([second openWithError:&error], @"%@", error);
	XCTAssertEqualObjects([[second.runtimeService variablesForProcessInstance:pid error:&error]
		objectForKey:@"amount"], @2500, @"what it held is there");
	[self complete:@"approve" of:pid engine:second variables:@{ @"approved": @YES }];
	XCTAssertTrue([self ended:pid engine:second]);

	/* What version 2 added is stored. */
	NSString *trip = [self run:[self eventScopeDefinition] engine:second variables:nil];
	[self complete:@"reserve" of:trip engine:second variables:nil];
	XCTAssertEqualObjects([self active:trip engine:second], @[ @"cancelRoom" ]);
	WFDefinitionBuilder *tagged = [WFDefinitionBuilder process:@"tagged"];
	[tagged setProcessVersionTag:@"1.0"];
	[[[tagged addStart:@"start"] addEnd:@"end"] connect:@"start" to:@"end"];
	[self deploy:[tagged build:&error] engine:second];
	[second close];

	XCTAssertTrue([self opensWithoutMigrationStoreAtURL:url], @"it is the current version's now");
	WFProcessEngine *third = [self durableEngineAtURL:url handler:nil];
	XCTAssertTrue([third openWithError:&error], @"%@", error);
	XCTAssertEqualObjects([self active:trip engine:third], @[ @"cancelRoom" ], @"the event scope was saved");
	XCTAssertNotNil([third.repositoryService definitionForKey:@"tagged" versionTag:@"1.0" error:&error],
	                @"the version tag was saved: %@", error);
	[self complete:@"cancelRoom" of:trip engine:third variables:nil];
	XCTAssertTrue([self ended:trip engine:third]);
	[third close];
}
