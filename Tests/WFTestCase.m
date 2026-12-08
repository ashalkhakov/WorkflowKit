#import "WFTestCase.h"

@implementation WFMapHandler
- (instancetype)init
{
	self = [super init];
	if (self) {
		_results = [NSMutableDictionary dictionary];
		_bpmnErrors = [NSMutableDictionary dictionary];
		_failures = [NSMutableDictionary dictionary];
		_taskIds = [NSMutableArray array];
		_invocations = [NSMutableArray array];
	}
	return self;
}
- (NSArray<NSString *> *)topicsFor:(NSString *)processInstanceId
{
	NSMutableArray *topics = [NSMutableArray array];
	@synchronized (self) {
		for (WFServiceInvocation *invocation in self.invocations) {
			if (processInstanceId == nil || [invocation.processInstanceId isEqualToString:processInstanceId]) {
				[topics addObject:invocation.topic];
			}
		}
	}
	return topics;
}
- (void)performInvocation:(WFServiceInvocation *)invocation
{
	NSInteger failuresLeft = 0;
	@synchronized (self) {
		[self.taskIds addObject:invocation.externalTaskId];
		[self.invocations addObject:invocation];
		failuresLeft = [[self.failures objectForKey:invocation.topic] integerValue];
		if (failuresLeft > 0) {
			[self.failures setObject:[NSNumber numberWithInteger:failuresLeft - 1]
			                  forKey:invocation.topic];
		}
	}
	if (self.drops) {
		return;
	}
	NSString *code = [self.bpmnErrors objectForKey:invocation.topic];
	if (code != nil) {
		[invocation finishWithVariables:nil
		                          error:[NSError errorWithDomain:WFErrorDomain
		                                                    code:WFErrorHandler
		                                                userInfo:@{ WFErrorRefKey: code }]];
		return;
	}
	if (failuresLeft != 0) {
		[invocation finishWithVariables:nil
		                          error:[NSError errorWithDomain:@"test"
		                                                    code:1
		                                                userInfo:@{ NSLocalizedDescriptionKey: @"down" }]];
		return;
	}
	[invocation finishWithVariables:[self.results objectForKey:invocation.topic] error:nil];
}
- (NSUInteger)calls
{
	@synchronized (self) {
		return [self.taskIds count];
	}
}
@end

@implementation WFMessageRecorder
{
	NSMutableArray *_messages;
	NSMutableArray *_variables;
}

- (instancetype)init
{
	self = [super init];
	if (self) {
		_messages = [NSMutableArray array];
		_variables = [NSMutableArray array];
	}
	return self;
}

- (void)processEngine:(WFProcessEngine *)engine
    processInstanceId:(NSString *)processInstanceId
      didThrowMessage:(NSString *)messageName
            variables:(NSDictionary *)variables
{
	@synchronized (self) {
		[_messages addObject:messageName];
		[_variables addObject:variables ?: @{}];
	}
}

- (NSArray<NSDictionary *> *)variables
{
	@synchronized (self) {
		return [_variables copy];
	}
}

- (NSArray<NSString *> *)messages
{
	@synchronized (self) {
		return [_messages copy];
	}
}

@end

@implementation WFCompletingDelegate
- (instancetype)init
{
	self = [super init];
	if (self) {
		_ended = [NSMutableArray array];
	}
	return self;
}
/* Completes every task from inside the callback, again after a conflict
 * -- a command of the engine's own may have touched the instance -- as any
 * caller of the engine's services must. */
- (void)processEngine:(WFProcessEngine *)engine taskCreated:(WFWorkItem *)task
{
	NSError *error = nil;
	for (int attempt = 0; attempt < 5; attempt++) {
		error = nil;
		if ([engine.taskService completeTask:task.taskId variables:@{ @"byDelegate": @YES } error:&error]) {
			break;
		}
		if (!([[error domain] isEqualToString:WFErrorDomain] && [error code] == WFErrorConflict)) {
			break;
		}
	}
	self.failure = error;
}
- (void)processEngine:(WFProcessEngine *)engine processInstanceEnded:(WFProcessInstance *)instance
{
	(void)engine;
	@synchronized (self) {
		[self.ended addObject:instance.processInstanceId];
	}
}
@end

static NSMutableArray *WFTestEntries;

@implementation WFTestRecorder

+ (void)reset
{
	@synchronized (self) {
		WFTestEntries = [NSMutableArray array];
	}
}

+ (void)record:(NSString *)entry
{
	@synchronized (self) {
		if (WFTestEntries == nil) {
			WFTestEntries = [NSMutableArray array];
		}
		[WFTestEntries addObject:entry];
	}
}

+ (NSArray<NSString *> *)entries
{
	@synchronized (self) {
		return [WFTestEntries copy] ?: @[];
	}
}

@end

@implementation WFApproveDelegate

- (BOOL)executeWithExecution:(WFDelegateExecution *)execution error:(NSError **)error
{
	[WFTestRecorder record:@"approve"];
	NSNumber *amount = [execution variableNamed:@"amount"];
	NSNumber *limit = self.limit ?: [execution.fields objectForKey:@"limit"] ?: @100;
	return [execution setVariable:@"approved"
	                        value:[NSNumber numberWithBool:[amount doubleValue] < [limit doubleValue]]
	                        error:error];
}

@end

@implementation WFRecordingVariableMapping

static BOOL
WFRefuses(WFDelegateExecution *execution, NSError **error)
{
	if ([execution variableNamed:@"refuse"] == nil) {
		return NO;
	}
	if (error != NULL) {
		*error = [NSError errorWithDomain:@"test" code:1 userInfo:@{ NSLocalizedDescriptionKey: @"refused" }];
	}
	return YES;
}

- (NSDictionary *)inputVariables:(NSDictionary *)inputs
                     fromCalling:(WFDelegateExecution *)execution
                           error:(NSError **)error
{
	if (WFRefuses(execution, error)) {
		return nil;
	}
	NSMutableDictionary *variables = [inputs mutableCopy];
	[variables setObject:[NSNumber numberWithUnsignedInteger:[inputs count]] forKey:@"mappedIn"];
	[variables setObject:execution.activityId forKey:@"caller"];
	return variables;
}

- (BOOL)outputVariables:(NSDictionary *)calledVariables
              toCalling:(WFDelegateExecution *)execution
                  error:(NSError **)error
{
	return [execution setVariable:@"mappedOut" value:[calledVariables objectForKey:@"verdict"] ?: [NSNull null]
	                        error:error];
}

@end

@implementation WFFailingDelegate

- (BOOL)executeWithExecution:(WFDelegateExecution *)execution error:(NSError **)error
{
	BOOL bpmn = [[execution.fields objectForKey:@"mode"] isEqual:@"bpmn"];
	if (error != NULL) {
		*error = [NSError errorWithDomain:@"test" code:1 userInfo:bpmn
			? @{ WFErrorRefKey: @"REJECTED", NSLocalizedDescriptionKey: @"rejected" }
			: @{ NSLocalizedDescriptionKey: @"the service is down" }];
	}
	return NO;
}

@end

@implementation WFRecordingListener

- (BOOL)notifyWithExecution:(WFDelegateExecution *)execution error:(NSError **)error
{
	(void)error;
	[WFTestRecorder record:[NSString stringWithFormat:@"%@@%@%@%@", execution.eventName,
		execution.activityId ?: @"process", execution.isCanceled ? @" canceled" : @"",
		execution.variableName != nil ? [@":" stringByAppendingString:execution.variableName] : @""]];
	return YES;
}

- (BOOL)notifyWithTask:(WFDelegateTask *)task error:(NSError **)error
{
	(void)error;
	[WFTestRecorder record:[NSString stringWithFormat:@"%@@%@", task.eventName, task.taskDefinitionKey]];
	NSString *assignee = [task.fields objectForKey:@"assignee"];
	if (assignee != nil && [task.eventName isEqualToString:@"create"]) {
		task.assignee = assignee;
	}
	return YES;
}

@end

@implementation WFOrderFormHandler

- (NSXMLDocument *)instanceForForm:(WFFormContext *)context error:(NSError **)error
{
	NSXMLElement *order = [[NSXMLElement alloc] initWithName:@"order"];
	NSXMLElement *lines = [[NSXMLElement alloc] initWithName:@"lines"];
	for (NSString *item in [context.variables objectForKey:@"lines"] ?: @[]) {
		NSXMLElement *line = [[NSXMLElement alloc] initWithName:@"line"];
		[line addAttribute:[NSXMLNode attributeWithName:@"item" stringValue:item]];
		[lines addChild:line];
	}
	[order addChild:lines];
	NSXMLElement *total = [[NSXMLElement alloc] initWithName:@"total"];
	[total setStringValue:[[context.variables objectForKey:@"total"] description] ?: @""];
	[order addChild:total];
	return [[NSXMLDocument alloc] initWithRootElement:order];
}

- (NSDictionary *)variablesFromInstance:(NSXMLDocument *)instance
                                   form:(WFFormContext *)context
                                  error:(NSError **)error
{
	NSString *total = [[[instance rootElement] elementsForName:@"total"].firstObject stringValue];
	if ([total length] == 0) {
		if (error != NULL) {
			*error = [NSError errorWithDomain:WFErrorDomain code:WFErrorInvalidFormData
				userInfo:@{ NSLocalizedDescriptionKey: @"an order needs its total" }];
		}
		return nil;
	}
	NSUInteger lines = [[[[instance rootElement] elementsForName:@"lines"].firstObject elementsForName:@"line"] count];
	context.businessKey = context.businessKey ?: [NSString stringWithFormat:@"order-%@", total];
	return @{ @"total": [NSNumber numberWithLongLong:[total longLongValue]],
	          @"lineCount": [NSNumber numberWithUnsignedInteger:lines] };
}

@end

#ifdef WORKFLOWKIT_ODATA
@implementation WFHeaderAuthenticator

- (void)authenticateRequest:(HSRequest *)request reply:(HSAuthenticationReply *)reply
{
	NSString *user = [request valueForHeader:@"X-User"];
	if (user == nil) {
		NSString *every = [@[ WFODataScopeWork, WFODataScopeOperationsRead, WFODataScopeOperationsManage,
		                      WFODataScopeDeploy, WFODataScopeExternalWork, WFODataScopeReadAllTasks,
		                      WFODataScopeAssignTasks, WFODataScopeReadAllDefinitions,
		                      WFODataScopeStartAny ] componentsJoinedByString:@" "];
		[reply finishWithPrincipal:[[HSPrincipal alloc] initWithSubject:@"tester" claims:@{ @"scope": every }]];
		return;
	}
	if ([user length] == 0) {
		[reply finishWithPrincipal:nil];
		return;
	}
	NSMutableDictionary *claims = [NSMutableDictionary dictionary];
	NSString *groups = [request valueForHeader:@"X-Groups"];
	[claims setObject:[groups length] > 0 ? [groups componentsSeparatedByString:@","] : @[] forKey:@"groups"];
	NSString *department = [request valueForHeader:@"X-Department"];
	if ([department length] > 0) {
		[claims setObject:department forKey:@"department"];
	}
	NSString *tenants = [request valueForHeader:@"X-Tenants"];
	if (tenants != nil) {
		[claims setObject:[tenants length] > 0 ? [tenants componentsSeparatedByString:@","] : @[] forKey:@"tenants"];
	}
	[claims setObject:[request valueForHeader:@"X-Scopes"] ?: @"" forKey:@"scope"];
	[reply finishWithPrincipal:[[HSPrincipal alloc] initWithSubject:user claims:claims]];
}

@end
#endif

@implementation WFRecordedSpan
{
	NSMutableDictionary *_attributes;
}

- (instancetype)init
{
	if ((self = [super init])) {
		_attributes = [NSMutableDictionary dictionary];
	}
	return self;
}

- (NSDictionary *)attributes
{
	@synchronized (self) {
		return [_attributes copy];
	}
}

- (void)setAttribute:(id)value forKey:(NSString *)key
{
	@synchronized (self) {
		if (value != nil) {
			[_attributes setObject:value forKey:key];
		} else {
			[_attributes removeObjectForKey:key];
		}
	}
}

- (void)recordError:(NSError *)error
{
	self.error = error;
}

- (void)end
{
	self.ended = YES;
	NSMutableArray *stack = [[[NSThread currentThread] threadDictionary] objectForKey:@"WFRecordedSpans"];
	[stack removeObjectIdenticalTo:self];
}

@end

@implementation WFRecordingTracer
{
	NSMutableArray *_spans;
}

- (NSArray *)spans
{
	@synchronized (self) {
		return [_spans copy] ?: @[];
	}
}

- (NSArray *)spansNamed:(NSString *)name
{
	return [[self spans] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"name == %@", name]];
}

- (id<WFSpan>)startSpanNamed:(NSString *)name attributes:(NSDictionary *)attributes
{
	WFRecordedSpan *span = [[WFRecordedSpan alloc] init];
	span.name = name;
	for (NSString *key in attributes) {
		[span setAttribute:[attributes objectForKey:key] forKey:key];
	}
	NSMutableDictionary *thread = [[NSThread currentThread] threadDictionary];
	NSMutableArray *stack = [thread objectForKey:@"WFRecordedSpans"];
	if (stack == nil) {
		stack = [NSMutableArray array];
		[thread setObject:stack forKey:@"WFRecordedSpans"];
	}
	span.parent = [stack lastObject];
	[stack addObject:span];
	@synchronized (self) {
		if (_spans == nil) {
			_spans = [NSMutableArray array];
		}
		[_spans addObject:span];
	}
	return span;
}

@end

@implementation WFTestPlugin

- (void)registerWithEngine:(WFProcessEngine *)engine
{
	[engine registerDelegate:[[WFApproveDelegate alloc] init] forName:@"approver"];
	[engine registerDelegate:[[WFRecordingListener alloc] init] forName:@"recorder"];
}

@end

@implementation WFTestCase {
	NSHashTable *_engines;
}

/* Engines still alive when a test ends stop here, so that they do no more
 * work while the next one runs. */
- (void)tearDown
{
	for (WFProcessEngine *engine in [_engines allObjects]) {
		[engine close];
	}
	[super tearDown];
}

- (WFStore *)storeAtURL:(NSURL *)url
{
	(void)url;
	[self doesNotRecognizeSelector:_cmd];
	return nil;
}

- (WFProcessEngine *)engineOnStoreAtURL:(NSURL *)url handler:(WFMapHandler *)handler
{
	WFStore *store = [self storeAtURL:url];
	if (store == nil) {
		return nil;
	}
	WFProcessEngine *engine = [[WFProcessEngine alloc] initWithStore:store];
	engine.serviceHandler = handler;
	if (_engines == nil) {
		_engines = [NSHashTable weakObjectsHashTable];
	}
	[_engines addObject:engine];
	return engine;
}

- (WFProcessEngine *)engineWithHandler:(WFMapHandler *)handler
{
	return [self engineOnStoreAtURL:nil handler:handler];
}

- (NSURL *)temporaryStoreURL
{
	NSString *name = [NSString stringWithFormat:@"workflowkit-%@.sqlite",
		[[NSUUID UUID] UUIDString]];
	return [NSURL fileURLWithPath:
		[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
}

- (WFProcessEngine *)durableEngineAtURL:(NSURL *)url handler:(WFMapHandler *)handler
{
	return [self engineOnStoreAtURL:url handler:handler];
}

/* A store at a URL is a SQLite file, in memory's suite as in SQLite's. */
- (void)downgradeStoreAtURL:(NSURL *)url toModel:(NSManagedObjectModel *)model
{
	NSError *error = nil;
	NSManagedObjectModel *current = [WFStore model];
	NSMappingModel *mapping = [NSMappingModel inferredMappingModelForSourceModel:current
	                                                            destinationModel:model
	                                                                       error:&error];
	XCTAssertNotNil(mapping, @"%@", error);
	NSURL *older = [NSURL fileURLWithPath:[[url path] stringByAppendingString:@"~older"]];
	@autoreleasepool {
		NSMigrationManager *manager = [[NSMigrationManager alloc] initWithSourceModel:current
		                                                             destinationModel:model];
		XCTAssertTrue([manager migrateStoreFromURL:url type:NSSQLiteStoreType options:nil
		                          withMappingModel:mapping toDestinationURL:older
		                           destinationType:NSSQLiteStoreType destinationOptions:nil
		                                     error:&error], @"%@", error);
	}
#ifdef __APPLE__
	NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc]
		initWithManagedObjectModel:model];
	XCTAssertTrue([coordinator replacePersistentStoreAtURL:url destinationOptions:nil
	                            withPersistentStoreFromURL:older sourceOptions:nil
	                                             storeType:NSSQLiteStoreType error:&error], @"%@", error);
	XCTAssertTrue([coordinator destroyPersistentStoreAtURL:older withType:NSSQLiteStoreType
	                                               options:nil error:&error], @"%@", error);
#else
	XCTAssertTrue([[NSFileManager defaultManager] removeItemAtURL:url error:&error], @"%@", error);
	XCTAssertTrue([[NSFileManager defaultManager] moveItemAtURL:older toURL:url error:&error], @"%@", error);
#endif
}

- (BOOL)opensWithoutMigrationStoreAtURL:(NSURL *)url
{
	@autoreleasepool {
		NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc]
			initWithManagedObjectModel:[WFStore model]];
		return [coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil
		                                           URL:url options:nil error:NULL] != nil;
	}
}

- (void)deploy:(WFProcessDefinition *)definition engine:(WFProcessEngine *)engine
{
	NSError *error = nil;
	XCTAssertNotNil(definition);
	XCTAssertNotNil([engine.repositoryService deployDefinition:definition error:&error],
		@"%@", error);
}

/* Deploys, starts, and waits for the engine's own work on the instance. */
- (NSString *)run:(WFProcessDefinition *)definition
           engine:(WFProcessEngine *)engine
        variables:(NSDictionary *)variables
{
	NSError *error = nil;
	[self deploy:definition engine:engine];
	WFProcessInstance *instance =
		[engine.runtimeService startProcessInstanceByKey:definition.processId
		                                       variables:variables
		                                           error:&error];
	XCTAssertNotNil(instance, @"%@", error);
	XCTAssertTrue([engine waitUntilSettled:instance.processInstanceId timeout:10.0]);
	return instance.processInstanceId;
}

- (BOOL)ended:(NSString *)processInstanceId engine:(WFProcessEngine *)engine
{
	return [[engine.historyService historicProcessInstanceWithId:processInstanceId] endTime] != nil;
}

- (NSDictionary *)variables:(NSString *)processInstanceId engine:(WFProcessEngine *)engine
{
	return [engine.historyService historicVariablesForProcessInstance:processInstanceId];
}

- (NSArray *)active:(NSString *)processInstanceId engine:(WFProcessEngine *)engine
{
	return [engine.runtimeService activeActivityIdsForProcessInstance:processInstanceId error:NULL];
}

- (WFWorkItem *)task:(NSString *)key of:(NSString *)processInstanceId engine:(WFProcessEngine *)engine
{
	for (WFWorkItem *task in [engine.taskService tasksForProcessInstance:processInstanceId]) {
		if ([task.taskDefinitionKey isEqualToString:key]) {
			return task;
		}
	}
	return nil;
}

- (void)complete:(NSString *)key
              of:(NSString *)processInstanceId
          engine:(WFProcessEngine *)engine
       variables:(NSDictionary *)variables
{
	NSError *error = nil;
	WFWorkItem *task = [self task:key of:processInstanceId engine:engine];
	XCTAssertNotNil(task, @"no task %@", key);
	XCTAssertTrue([engine.taskService completeTask:task.taskId variables:variables error:&error],
		@"%@", error);
	XCTAssertTrue([engine waitUntilSettled:processInstanceId timeout:10.0]);
}

/* Timers are waits, not work: poll history until the instance ends. */
- (BOOL)waitForEnd:(NSString *)processInstanceId
            engine:(WFProcessEngine *)engine
           seconds:(NSTimeInterval)seconds
{
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
	while ([deadline timeIntervalSinceNow] > 0) {
		[engine waitUntilSettled:processInstanceId timeout:1.0];
		if ([self ended:processInstanceId engine:engine]) {
			return YES;
		}
		[NSThread sleepForTimeInterval:0.02];
	}
	return NO;
}

- (BOOL)waitForActive:(NSString *)activityId
                   in:(NSString *)processInstanceId
               engine:(WFProcessEngine *)engine
{
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5.0];
	while ([deadline timeIntervalSinceNow] > 0) {
		if ([[self active:processInstanceId engine:engine] containsObject:activityId]) {
			return YES;
		}
		[NSThread sleepForTimeInterval:0.02];
	}
	return NO;
}

- (NSArray *)rows:(NSString *)entity engine:(WFProcessEngine *)engine
{
	__block NSArray *rows = nil;
	NSManagedObjectContext *context = [engine.store newCommandContext];
	[context performBlockAndWait:^{
		NSArray *objects = [context executeFetchRequest:
			[NSFetchRequest fetchRequestWithEntityName:entity] error:NULL];
		NSMutableArray *values = [NSMutableArray array];
		for (NSManagedObject *object in objects) {
			[values addObject:[object dictionaryWithValuesForKeys:
				[[[object entity] attributesByName] allKeys]]];
		}
		rows = values;
	}];
	return rows;
}

- (WFProcessDefinition *)approvalDefinition
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"approval"];
	[[[[b addStart:@"start"] addUserTask:@"approve" name:@"Approve" assignee:@"boss"]
		addServiceTask:@"book" action:@"book"] addEnd:@"end"];
	[[[b connect:@"start" to:@"approve"] connect:@"approve" to:@"book"]
		connect:@"book" to:@"end"];
	WFProcessDefinition *def = [b build:&error];
	XCTAssertNotNil(def, @"%@", error);
	return def;
}

/* An exclusive gateway behind an async continuation, with no default: it
 * fails until "amount" is set. */
- (WFProcessDefinition *)claimedPurchase
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"claimed"];
	[[[b addStart:@"start"] addUserTask:@"review" name:@"Review" assignee:nil] addEnd:@"end"];
	[[b connect:@"start" to:@"review"] connect:@"review" to:@"end"];
	[b setAssignment:@{ @"candidateGroups": @"sales, department:purchasing", @"candidateUsers": @"carol" }
	      forElement:@"review"];
	[b setCandidateStarterUsers:nil groups:@[ @"requesters", @"department:purchasing" ]];
	WFProcessDefinition *definition = [b build:&error];
	XCTAssertNotNil(definition, @"%@", error);
	return definition;
}

- (WFProcessDefinition *)fragileDefinition:(NSString *)cycle
{
	NSError *error = nil;
	WFDefinitionBuilder *b = [WFDefinitionBuilder process:@"fragile"];
	[[[[b addStart:@"start"] addExclusive:@"route" defaultFlow:nil] addEnd:@"big"] addEnd:@"small"];
	[b connect:@"start" to:@"route"];
	[b connect:@"route" to:@"big" when:@"amount > 100"];
	[b connect:@"route" to:@"small" when:@"amount <= 100"];
	[b setAsyncBefore:YES asyncAfter:NO exclusive:YES forElement:@"route"];
	if (cycle != nil) {
		[b setRetryTimeCycle:cycle forElement:@"route"];
	}
	WFProcessDefinition *def = [b build:&error];
	XCTAssertNotNil(def, @"%@", error);
	return def;
}

static NSArray *
WFMappingStrings(NSArray<WFVariableMapping *> *mappings)
{
	NSMutableArray *strings = [NSMutableArray array];
	for (WFVariableMapping *mapping in mappings) {
		[strings addObject:mapping.isAllVariables ? @"all"
			: mapping.isBusinessKey ? @"businessKey"
			: [NSString stringWithFormat:@"%@->%@", mapping.source, mapping.target]];
	}
	return strings;
}

- (void)assertNode:(WFFlowNode *)a matches:(WFFlowNode *)b
{
	XCTAssertEqualObjects(NSStringFromClass([a class]), NSStringFromClass([b class]), @"%@", a.elementId);
	XCTAssertEqualObjects(a.name, b.name, @"%@", a.elementId);
	XCTAssertEqualObjects([NSSet setWithArray:a.incomingFlowIds],
		[NSSet setWithArray:b.incomingFlowIds], @"%@", a.elementId);
	XCTAssertEqualObjects([NSSet setWithArray:a.outgoingFlowIds],
		[NSSet setWithArray:b.outgoingFlowIds], @"%@", a.elementId);
	XCTAssertEqualWithAccuracy(a.boundsX, b.boundsX, 0.001, @"%@", a.elementId);
	XCTAssertEqualWithAccuracy(a.boundsY, b.boundsY, 0.001, @"%@", a.elementId);
	XCTAssertEqualWithAccuracy(a.boundsWidth, b.boundsWidth, 0.001, @"%@", a.elementId);
	XCTAssertEqualWithAccuracy(a.boundsHeight, b.boundsHeight, 0.001, @"%@", a.elementId);
	XCTAssertEqual(a.isAsyncBefore, b.isAsyncBefore, @"%@", a.elementId);
	XCTAssertEqual(a.isAsyncAfter, b.isAsyncAfter, @"%@", a.elementId);
	XCTAssertEqual(a.isExclusive, b.isExclusive, @"%@", a.elementId);
	XCTAssertEqualObjects(a.retryTimeCycle, b.retryTimeCycle, @"%@", a.elementId);
	XCTAssertEqualObjects(a.taskPriority, b.taskPriority, @"%@", a.elementId);
	XCTAssertEqual(a.isForCompensation, b.isForCompensation, @"%@", a.elementId);
	XCTAssertEqual(a.multiInstance == nil, b.multiInstance == nil, @"%@", a.elementId);
	if (a.multiInstance != nil) {
		WFMultiInstance *x = a.multiInstance, *y = b.multiInstance;
		XCTAssertEqual(x.isSequential, y.isSequential, @"%@", a.elementId);
		XCTAssertEqualObjects([x.loopCardinality expressionString], [y.loopCardinality expressionString],
			@"%@", a.elementId);
		XCTAssertEqualObjects([x.collection expressionString], [y.collection expressionString],
			@"%@", a.elementId);
		XCTAssertEqualObjects(x.elementVariable, y.elementVariable, @"%@", a.elementId);
		XCTAssertEqualObjects([x.completionCondition expressionString],
			[y.completionCondition expressionString], @"%@", a.elementId);
	}
	if ([a isKindOfClass:[WFEvent class]]) {
		WFEvent *x = (WFEvent *)a, *y = (WFEvent *)b;
		XCTAssertEqual(x.kind, y.kind, @"%@", a.elementId);
		XCTAssertEqual(x.trigger, y.trigger, @"%@", a.elementId);
		if (x.trigger == WFEventTriggerMessage) {
			XCTAssertEqualObjects(x.messageName, y.messageName, @"%@", a.elementId);
		}
		if (x.trigger == WFEventTriggerError) {
			XCTAssertEqualObjects(x.errorRef, y.errorRef, @"%@", a.elementId);
		}
		XCTAssertEqual(x.timer.kind, y.timer.kind, @"%@", a.elementId);
		XCTAssertEqualObjects(x.escalationCode, y.escalationCode, @"%@", a.elementId);
		XCTAssertEqualObjects(x.activityRef, y.activityRef, @"%@", a.elementId);
		XCTAssertEqualObjects(x.compensationHandlerId, y.compensationHandlerId, @"%@", a.elementId);
		XCTAssertEqualObjects(x.codeVariable, y.codeVariable, @"%@", a.elementId);
		XCTAssertEqualObjects([x.timer.expression expressionString], [y.timer.expression expressionString],
			@"%@", a.elementId);
		XCTAssertEqualObjects(x.attachedToId, y.attachedToId, @"%@", a.elementId);
		if (x.kind == WFEventKindBoundary || x.kind == WFEventKindStart) {
			XCTAssertEqual(x.isInterrupting, y.isInterrupting, @"%@", a.elementId);
		}
	} else if ([a isKindOfClass:[WFTask class]]) {
		WFTask *x = (WFTask *)a, *y = (WFTask *)b;
		XCTAssertEqual(x.kind, y.kind, @"%@", a.elementId);
		XCTAssertEqualObjects(x.assignee, y.assignee, @"%@", a.elementId);
		for (NSString *key in @[ @"assigneeExpression", @"candidateUsers", @"candidateGroups", @"dueDate",
		                         @"followUpDate", @"priority" ]) {
			XCTAssertEqualObjects([[x valueForKey:key] expressionString], [[y valueForKey:key] expressionString],
				@"%@ %@", a.elementId, key);
		}
		if (x.kind != WFTaskKindUser) {
			XCTAssertEqualObjects(x.actionKey, y.actionKey, @"%@", a.elementId);
		}
	} else if ([a isKindOfClass:[WFCallActivity class]]) {
		WFCallActivity *x = (WFCallActivity *)a, *y = (WFCallActivity *)b;
		XCTAssertEqualObjects(x.calledElement, y.calledElement, @"%@", a.elementId);
		XCTAssertEqual(x.binding, y.binding, @"%@", a.elementId);
		XCTAssertEqual(x.calledElementVersion, y.calledElementVersion, @"%@", a.elementId);
		XCTAssertEqualObjects(WFMappingStrings(x.inputs), WFMappingStrings(y.inputs), @"%@", a.elementId);
		XCTAssertEqualObjects(WFMappingStrings(x.outputs), WFMappingStrings(y.outputs), @"%@", a.elementId);
	} else if ([a isKindOfClass:[WFGateway class]]) {
		XCTAssertEqual([(WFGateway *)a kind], [(WFGateway *)b kind], @"%@", a.elementId);
		XCTAssertEqualObjects([(WFGateway *)a defaultFlowId], [(WFGateway *)b defaultFlowId],
			@"%@", a.elementId);
	} else if ([a isKindOfClass:[WFSubProcess class]]) {
		XCTAssertEqual([(WFSubProcess *)a isTriggeredByEvent], [(WFSubProcess *)b isTriggeredByEvent],
			@"%@", a.elementId);
		[self assertDefinition:[(WFSubProcess *)a innerDefinition]
		               matches:[(WFSubProcess *)b innerDefinition]];
	}
}

- (void)assertDefinition:(WFProcessDefinition *)a matches:(WFProcessDefinition *)b
{
	XCTAssertEqualObjects(a.processId, b.processId);
	XCTAssertEqualObjects(a.name, b.name);
	XCTAssertEqualObjects(a.defaultTaskPriority, b.defaultTaskPriority);
	XCTAssertEqualObjects(a.historyTimeToLive, b.historyTimeToLive);
	XCTAssertEqualObjects([NSSet setWithArray:[a.nodes allKeys]],
		[NSSet setWithArray:[b.nodes allKeys]]);
	XCTAssertEqualObjects([NSSet setWithArray:[a.flows allKeys]],
		[NSSet setWithArray:[b.flows allKeys]]);
	for (NSString *nodeId in a.nodes) {
		WFFlowNode *other = [b nodeWithId:nodeId];
		if (other != nil) {
			[self assertNode:[a nodeWithId:nodeId] matches:other];
		}
	}
	for (NSString *flowId in a.flows) {
		WFSequenceFlow *x = [a flowWithId:flowId];
		WFSequenceFlow *y = [b flowWithId:flowId];
		XCTAssertEqualObjects(x.sourceId, y.sourceId, @"%@", flowId);
		XCTAssertEqualObjects(x.targetId, y.targetId, @"%@", flowId);
		XCTAssertEqualObjects(x.name, y.name, @"%@", flowId);
		XCTAssertEqualObjects([x.condition expressionString], [y.condition expressionString],
			@"%@", flowId);
	}
}

@end

/* What FreeCoreData's SQL stores answer, declared here so that this file
 * needs none of their headers: only the backends' files do. */
@protocol WFServerStore
+ (BOOL)destroyStoreAtURL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error;
@end

@implementation WFServerTestCase {
	NSMutableArray *_schemas;
}

- (Class)storeClass
{
	[self doesNotRecognizeSelector:_cmd];
	return Nil;
}

- (NSString *)storeType
{
	[self doesNotRecognizeSelector:_cmd];
	return nil;
}

- (NSString *)schemaNameOptionKey
{
	[self doesNotRecognizeSelector:_cmd];
	return nil;
}

- (NSString *)URLEnvironmentVariableName
{
	[self doesNotRecognizeSelector:_cmd];
	return nil;
}

/* The bundle has this backend's classes only when it was built with the
 * server's URL (see the GNUmakefile), so running it without one is a
 * mistake, not a machine without a server. */
- (NSURL *)serverURL
{
	NSString *name = [self URLEnvironmentVariableName];
	NSString *text = [[[NSProcessInfo processInfo] environment] objectForKey:name];
	if ([text length] == 0) {
		[NSException raise:NSInternalInconsistencyException
		            format:@"%@ is not set, but the bundle was built to test against it", name];
	}
	return [NSURL URLWithString:text];
}

- (void)setUp
{
	[super setUp];
	[self serverURL];
}

- (void)tearDown
{
	[super tearDown];
	for (NSDictionary *options in _schemas) {
		NSError *error = nil;
		XCTAssertTrue([(Class<WFServerStore>)[self storeClass] destroyStoreAtURL:[self serverURL]
		                                                                 options:options
		                                                                   error:&error],
			@"%@", error);
	}
}

/* Named after the URL, so that a second engine at the same URL finds the
 * same schema; dropped after the test. */
- (NSDictionary *)optionsForURL:(NSURL *)url
{
	NSString *schema = [[[[(url ?: [self temporaryStoreURL]) lastPathComponent]
		stringByDeletingPathExtension]
		stringByReplacingOccurrencesOfString:@"-" withString:@"_"] lowercaseString];
	NSDictionary *options = @{ [self schemaNameOptionKey]: schema };
	if (_schemas == nil) {
		_schemas = [NSMutableArray array];
	}
	if (![_schemas containsObject:options]) {
		[_schemas addObject:options];
	}
	return options;
}

- (WFStore *)storeAtURL:(NSURL *)url
{
	NSError *error = nil;
	WFStore *store = [[WFStore alloc] initWithStoreType:[self storeType]
	                                               URL:[self serverURL]
	                                           options:[self optionsForURL:url]
	                                             error:&error];
	XCTAssertNotNil(store, @"%@", error);
	return store;
}

/* The schema is altered in place, as the store migrates it up. */
- (void)downgradeStoreAtURL:(NSURL *)url toModel:(NSManagedObjectModel *)model
{
	NSMutableDictionary *options = [[self optionsForURL:url] mutableCopy];
	[options setObject:@YES forKey:@"CDSQLStoreMigrateSchema"];
	[options setObject:@YES forKey:NSIgnorePersistentStoreVersioningOption];
	NSError *error = nil;
	@autoreleasepool {
		NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc]
			initWithManagedObjectModel:model];
		XCTAssertNotNil([coordinator addPersistentStoreWithType:[self storeType] configuration:nil
		                                                    URL:[self serverURL] options:options
		                                                  error:&error], @"%@", error);
	}
}

- (BOOL)opensWithoutMigrationStoreAtURL:(NSURL *)url
{
	@autoreleasepool {
		NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc]
			initWithManagedObjectModel:[WFStore model]];
		return [coordinator addPersistentStoreWithType:[self storeType] configuration:nil
		                                           URL:[self serverURL]
		                                       options:[self optionsForURL:url]
		                                         error:NULL] != nil;
	}
}

@end
