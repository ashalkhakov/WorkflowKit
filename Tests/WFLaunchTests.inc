/* Launches: what an application ships, deployed as it opens its engine --
 * every deployment or none, those no longer shipped withdrawn, a shipped
 * migration plan run, two launches on one store storing one version.
 * Included by each backend's file (see WFTestCase.h). */

/* A process of one user task, id'd for its key and task. */
- (NSData *)launchProcess:(NSString *)key task:(NSString *)task
{
	return [[NSString stringWithFormat:
		@"<definitions xmlns=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" targetNamespace=\"urn:launch\">"
		@"<process id=\"%@\" isExecutable=\"true\"><startEvent id=\"s\"/>"
		@"<sequenceFlow id=\"f1\" sourceRef=\"s\" targetRef=\"%@\"/><userTask id=\"%@\"/>"
		@"<sequenceFlow id=\"f2\" sourceRef=\"%@\" targetRef=\"e\"/><endEvent id=\"e\"/></process></definitions>",
		key, task, task, task] dataUsingEncoding:NSUTF8StringEncoding];
}

- (WFBuiltDeployment *)launchBuilt:(NSString *)name resources:(NSDictionary *)resources
{
	NSArray *problems = nil;
	WFBuiltDeployment *built = [WFBuiltDeployment deploymentNamed:name resources:resources problems:&problems];
	XCTAssertNotNil(built, @"%@", problems);
	return built;
}

- (WFBuiltDeployment *)launchBuilt:(NSString *)key task:(NSString *)task
{
	NSString *file = [key stringByAppendingPathExtension:@"bpmn"];
	return [self launchBuilt:key resources:@{ file: [self launchProcess:key task:task] }];
}

/* One built as wf-build would, then broken on disk: what deploying it
 * refuses, though reading it does not. */
- (WFBuiltDeployment *)launchBroken:(NSString *)key
{
	NSError *error = nil;
	WFBuiltDeployment *good = [self launchBuilt:key task:@"t"];
	NSURL *url = [[NSURL fileURLWithPath:NSTemporaryDirectory()]
		URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.wfdeployment", [[NSUUID UUID] UUIDString]]];
	XCTAssertTrue([good writeToURL:url error:&error], @"%@", error);
	NSURL *file = [[url URLByAppendingPathComponent:@"Resources"]
		URLByAppendingPathComponent:[key stringByAppendingPathExtension:@"bpmn"]];
	XCTAssertTrue([[@"<definitions" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:file atomically:YES]);
	WFBuiltDeployment *broken = [WFBuiltDeployment deploymentWithContentsOfURL:url error:&error];
	XCTAssertNotNil(broken, @"%@", error);
	[[NSFileManager defaultManager] removeItemAtURL:url error:NULL];
	return broken;
}

- (void)testALaunchStoresEveryDeploymentOrNone
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:[[WFMapHandler alloc] init]];
	WFBuiltDeployment *alpha = [self launchBuilt:@"alpha" task:@"t"];
	NSArray *refused = @[ alpha, [self launchBroken:@"beta"] ];
	XCTAssertNil([engine.repositoryService deployBuiltDeployments:refused error:&error]);
	XCTAssertTrue([[error localizedDescription] hasPrefix:@"deployment beta: "], @"%@", error);
	XCTAssertNil([engine.repositoryService latestDefinitionForKey:@"alpha" error:NULL], @"nothing stored");
	XCTAssertEqual([[self rows:@"WFDeployment" engine:engine] count], (NSUInteger)0);

	NSArray *shipped = @[ alpha, [self launchBuilt:@"beta" task:@"t"] ];
	NSArray *deployed = [engine.repositoryService deployBuiltDeployments:shipped error:&error];
	XCTAssertEqual([deployed count], (NSUInteger)2, @"%@", error);
	XCTAssertEqual([[engine.repositoryService latestDefinitionForKey:@"alpha" error:NULL] version], (NSInteger)1);
	XCTAssertEqual([[engine.repositoryService latestDefinitionForKey:@"beta" error:NULL] version], (NSInteger)1);
	/* The next launch, the same: nothing new. */
	XCTAssertEqual([[engine.repositoryService deployBuiltDeployments:shipped error:&error] count], (NSUInteger)2,
	               @"%@", error);
	XCTAssertEqual([[self rows:@"WFDeployment" engine:engine] count], (NSUInteger)2);
	[engine close];
}

- (void)testADeploymentNoLongerShippedIsWithdrawn
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:[[WFMapHandler alloc] init]];
	WFBuiltDeployment *alpha = [self launchBuilt:@"alpha" task:@"t"];
	WFBuiltDeployment *beta = [self launchBuilt:@"beta" task:@"t"];
	NSArray *both = @[ alpha, beta ];
	XCTAssertNotNil([engine.repositoryService deployBuiltDeployments:both error:&error], @"%@", error);
	NSString *running = [[engine.runtimeService startProcessInstanceByKey:@"beta" variables:@{} error:&error] processInstanceId];
	XCTAssertNotNil(running, @"%@", error);
	NSString *betaId = [[engine.repositoryService latestDefinitionForKey:@"beta" error:NULL] definitionId];

	/* Shipped without beta: it starts nothing, what runs of it finishes. */
	NSArray *alone = @[ alpha ];
	XCTAssertNotNil([engine.repositoryService deployBuiltDeployments:alone error:&error], @"%@", error);
	XCTAssertTrue([engine.repositoryService isDefinitionSuspended:betaId]);
	XCTAssertNil([engine.runtimeService startProcessInstanceByKey:@"beta" variables:@{} error:&error]);
	XCTAssertNotNil([engine.runtimeService startProcessInstanceByKey:@"alpha" variables:@{} error:&error], @"%@", error);
	[self complete:@"t" of:running engine:engine variables:@{}];
	XCTAssertTrue([self ended:running engine:engine], @"a withdrawn process's instance finishes");

	/* A deployment made otherwise -- a test's, an embedding application's
	 * -- is not the launch's to withdraw. */
	XCTAssertNotNil([engine.repositoryService deployResources:@{ @"gamma.bpmn": [self launchProcess:@"gamma" task:@"t"] }
	                                                     name:@"gamma" filterDuplicates:YES error:&error], @"%@", error);
	XCTAssertNotNil([engine.repositoryService deployBuiltDeployments:alone error:&error], @"%@", error);
	NSString *gammaId = [[engine.repositoryService latestDefinitionForKey:@"gamma" error:NULL] definitionId];
	XCTAssertFalse([engine.repositoryService isDefinitionSuspended:gammaId]);

	/* Shipped again: started again, the same version. */
	XCTAssertNotNil([engine.repositoryService deployBuiltDeployments:both error:&error], @"%@", error);
	XCTAssertFalse([engine.repositoryService isDefinitionSuspended:betaId]);
	XCTAssertEqual([[engine.repositoryService latestDefinitionForKey:@"beta" error:NULL] version], (NSInteger)1);
	XCTAssertNotNil([engine.runtimeService startProcessInstanceByKey:@"beta" variables:@{} error:&error], @"%@", error);
	[engine close];
}

- (void)testAShippedMigrationPlanMovesRunningInstances
{
	NSError *error = nil;
	WFProcessEngine *engine = [self engineWithHandler:[[WFMapHandler alloc] init]];
	NSArray *first = @[ [self launchBuilt:@"alpha" task:@"review"] ];
	XCTAssertNotNil([engine.repositoryService deployBuiltDeployments:first error:&error], @"%@", error);
	NSString *moved = [[engine.runtimeService startProcessInstanceByKey:@"alpha" variables:@{} error:&error] processInstanceId];
	XCTAssertNotNil(moved, @"%@", error);

	/* Version 2 renames the task, and says where its instances go. */
	NSDictionary *plans = @{ @"alpha": @{ @"Activities": @{ @"review": @"check" } } };
	NSData *plan = [NSPropertyListSerialization dataWithPropertyList:plans format:NSPropertyListXMLFormat_v1_0
	                                                         options:0 error:NULL];
	NSDictionary *resources = @{ @"alpha.bpmn": [self launchProcess:@"alpha" task:@"check"],
	                             WFMigrationPlanResource: plan };
	NSArray *second = @[ [self launchBuilt:@"alpha" resources:resources] ];
	XCTAssertNotNil([engine.repositoryService deployBuiltDeployments:second error:&error], @"%@", error);
	XCTAssertEqualObjects([self active:moved engine:engine], @[ @"check" ]);
	WFProcessDefinition *latest = [engine.repositoryService latestDefinitionForKey:@"alpha" error:NULL];
	XCTAssertEqual(latest.version, (NSInteger)2);
	XCTAssertNotNil([self task:@"check" of:moved engine:engine], @"the instance is on version 2");

	/* Without a plan, instances stay on the version they started on. */
	NSString *stays = [[engine.runtimeService startProcessInstanceByKey:@"alpha" variables:@{} error:&error] processInstanceId];
	NSArray *third = @[ [self launchBuilt:@"alpha" task:@"approve"] ];
	XCTAssertNotNil([engine.repositoryService deployBuiltDeployments:third error:&error], @"%@", error);
	XCTAssertEqualObjects([self active:stays engine:engine], @[ @"check" ]);
	[engine close];
}

- (void)testAPlanTheProcessCannotTakeIsABuildProblem
{
	NSDictionary *plans = @{ @"alpha": @{ @"Activities": @{ @"review": @"missing" } }, @"omega": @{} };
	NSData *plan = [NSPropertyListSerialization dataWithPropertyList:plans format:NSPropertyListXMLFormat_v1_0
	                                                         options:0 error:NULL];
	NSDictionary *resources = @{ @"alpha.bpmn": [self launchProcess:@"alpha" task:@"check"],
	                             WFMigrationPlanResource: plan };
	NSArray *problems = nil;
	XCTAssertNil([WFBuiltDeployment deploymentNamed:@"alpha" resources:resources problems:&problems]);
	XCTAssertEqual([problems count], (NSUInteger)2, @"%@", problems);
	NSString *said = [[problems valueForKey:@"message"] componentsJoinedByString:@"\n"];
	XCTAssertTrue([said rangeOfString:@"review is mapped to missing"].location != NSNotFound, @"%@", said);
	XCTAssertTrue([said rangeOfString:@"omega is not a process of the deployment"].location != NSNotFound, @"%@", said);
}

/* Two launches on one store, each from an engine of its own: one stores
 * while the other is in its batch, and that one's save is refused as a
 * conflict, storing nothing -- run again, it finds the deployment stored. */
- (void)testALaunchThatAnotherOvertookStoresNothing
{
	NSError *error = nil;
	NSURL *url = [self temporaryStoreURL];
	WFProcessEngine *one = [self durableEngineAtURL:url handler:[[WFMapHandler alloc] init]];
	WFProcessEngine *two = [self durableEngineAtURL:url handler:[[WFMapHandler alloc] init]];
	NSArray *first = @[ [self launchBuilt:@"alpha" task:@"t"] ];
	XCTAssertNotNil([one.repositoryService deployBuiltDeployments:first error:&error], @"%@", error);

	NSDictionary *beta = @{ @"beta.bpmn": [self launchProcess:@"beta" task:@"t"] };
	NSArray *second = @[ [self launchBuilt:@"alpha" task:@"t"], [self launchBuilt:@"beta" resources:beta] ];
	__block NSError *overtaking = nil;
	BOOL stored = [one.store inDeploymentBatch:^BOOL(NSError **batchError) {
		if ([one.repositoryService deployResources:beta name:@"beta" filterDuplicates:YES error:batchError] == nil) {
			return NO;
		}
		NSError *failure = nil;
		if ([two.repositoryService deployBuiltDeployments:second error:&failure] == nil) {
			overtaking = failure;
		}
		return YES;
	} error:&error];
	XCTAssertNil(overtaking);
	XCTAssertFalse(stored);
	XCTAssertEqualObjects([error domain], WFErrorDomain);
	XCTAssertEqual([error code], (NSInteger)WFErrorConflict, @"%@", error);
	XCTAssertEqual([[two.repositoryService latestDefinitionForKey:@"beta" error:NULL] version], (NSInteger)1);
	XCTAssertEqual([[self rows:@"WFDeployment" engine:two] count], (NSUInteger)2, @"one beta, the overtaker's");
	XCTAssertNotNil([one.repositoryService deployBuiltDeployments:second error:&error], @"%@", error);
	XCTAssertEqual([[self rows:@"WFDeployment" engine:one] count], (NSUInteger)2, @"run again: nothing new");
	[one close];
	[two close];
}

- (void)testLaunchesOnOneStoreStoreOneVersion
{
	NSURL *url = [self temporaryStoreURL];
	WFProcessEngine *one = [self durableEngineAtURL:url handler:[[WFMapHandler alloc] init]];
	WFProcessEngine *two = [self durableEngineAtURL:url handler:[[WFMapHandler alloc] init]];
	NSArray *shipped = @[ [self launchBuilt:@"alpha" task:@"t"], [self launchBuilt:@"beta" task:@"t"] ];
	NSMutableArray *results = [NSMutableArray arrayWithObjects:[NSNull null], [NSNull null], nil];
	dispatch_group_t group = dispatch_group_create();
	NSArray *engines = @[ one, two ];
	for (NSUInteger i = 0; i < 2; i++) {
		dispatch_group_async(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
			@autoreleasepool {
				NSError *failure = nil;
				id deployed = [[[engines objectAtIndex:i] repositoryService] deployBuiltDeployments:shipped
				                                                                              error:&failure];
				@synchronized (results) {
					[results replaceObjectAtIndex:i withObject:deployed ?: (id)failure ?: (id)[NSNull null]];
				}
			}
		});
	}
	dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
	WFDispatchRelease(group);
	XCTAssertTrue([[results objectAtIndex:0] isKindOfClass:[NSArray class]], @"%@", [results objectAtIndex:0]);
	XCTAssertTrue([[results objectAtIndex:1] isKindOfClass:[NSArray class]], @"%@", [results objectAtIndex:1]);
	XCTAssertEqual([[one.repositoryService latestDefinitionForKey:@"alpha" error:NULL] version], (NSInteger)1);
	XCTAssertEqual([[two.repositoryService latestDefinitionForKey:@"beta" error:NULL] version], (NSInteger)1);
	XCTAssertEqual([[self rows:@"WFDeployment" engine:two] count], (NSUInteger)2, @"one launch stored them");
	[one close];
	[two close];
}
