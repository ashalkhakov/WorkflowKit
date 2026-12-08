#import <XCTest/XCTest.h>
#import "WDEntities.h"
#import "WDSession.h"

/* What the desk's rows decide for themselves, on rows of an in-memory
 * store: no server is needed. */
@interface WDEntitiesTests : XCTestCase
@end

@implementation WDEntitiesTests
{
	NSManagedObjectContext *_context;
}

- (void)setUp
{
	NSManagedObjectModel *model = [WDSession modelInBundle:[NSBundle bundleForClass:[self class]]];
	XCTAssertNotNil(model, @"the test bundle carries the engine's model");
	NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
	NSError *error = nil;
	XCTAssertNotNil([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil
	                                                options:nil error:&error], @"%@", error);
	_context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
	[_context setPersistentStoreCoordinator:coordinator];
}

- (id)row:(NSString *)entity values:(NSDictionary *)values
{
	NSManagedObject *row = [NSEntityDescription insertNewObjectForEntityForName:entity inManagedObjectContext:_context];
	[row setValuesForKeysWithDictionary:values];
	return row;
}

- (void)testRowsAreTheDesksClasses
{
	XCTAssertTrue([[self row:@"WFTask" values:@{}] isKindOfClass:[WDTask class]]);
	XCTAssertTrue([[self row:@"WFDefinitionRecord" values:@{}] isKindOfClass:[WDDefinition class]]);
	XCTAssertTrue([[self row:@"WFExecution" values:@{}] isKindOfClass:[WDExecution class]]);
	XCTAssertTrue([[self row:@"WFHistoricIncident" values:@{}] isKindOfClass:[WDIncident class]]);
	XCTAssertTrue([[self row:@"WFJob" values:@{}] isKindOfClass:[WDJob class]]);
}

- (void)testATaskIsClaimedWhenAssigned
{
	WDTask *task = [self row:@"WFTask" values:@{ @"taskDefinitionKey": @"approve" }];
	XCTAssertFalse(task.isClaimed);
	XCTAssertEqualObjects(task.displayName, @"approve");
	[task setValue:@"demo" forKey:@"assignee"];
	[task setValue:@"Approve" forKey:@"name"];
	XCTAssertTrue(task.isClaimed);
	XCTAssertEqualObjects(task.displayName, @"Approve");
}

- (void)testTheLatestVersionOfEachKey
{
	WDDefinition *a1 = [self row:@"WFDefinitionRecord" values:@{ @"key": @"a", @"version": @1 }];
	WDDefinition *a3 = [self row:@"WFDefinitionRecord" values:@{ @"key": @"a", @"version": @3 }];
	WDDefinition *a2 = [self row:@"WFDefinitionRecord" values:@{ @"key": @"a", @"version": @2 }];
	WDDefinition *b1 = [self row:@"WFDefinitionRecord" values:@{ @"key": @"b", @"version": @1, @"name": @"B" }];
	NSSet *latest = [NSSet setWithArray:[WDDefinition latestOf:@[ a1, a3, a2, b1 ]]];
	XCTAssertEqualObjects(latest, ([NSSet setWithObjects:a3, b1, nil]));
	XCTAssertEqualObjects(a1.displayName, @"a");
	XCTAssertEqualObjects(b1.displayName, @"B");
}

- (void)testEachVariablesLastValue
{
	WDVariable *first = [self row:@"WFHistoricVariableUpdate" values:@{ @"name": @"x", @"sequence": @1, @"textValue": @"old" }];
	WDVariable *last = [self row:@"WFHistoricVariableUpdate" values:@{ @"name": @"x", @"sequence": @5, @"textValue": @"new" }];
	WDVariable *other = [self row:@"WFHistoricVariableUpdate" values:@{ @"name": @"y", @"sequence": @3, @"wholeNumber": @7 }];
	NSSet *values = [NSSet setWithArray:[WDVariable lastValuesOf:@[ last, first, other ]]];
	XCTAssertEqualObjects(values, ([NSSet setWithObjects:last, other, nil]));
	XCTAssertEqualObjects(last.displayValue, @"new");
	XCTAssertEqualObjects(other.displayValue, @7);
}

- (void)testInstancesRunningOrNot
{
	WDExecution *execution = [self row:@"WFExecution" values:@{ @"executionId": @"e1", @"suspended": @YES }];
	XCTAssertTrue(execution.isRunning);
	XCTAssertEqualObjects(execution.displayName, @"e1");
	XCTAssertEqualObjects(execution.state, @"Suspended");
	WDHistoricInstance *ended = [self row:@"WFHistoricProcessInstance" values:@{
		@"processInstanceId": @"p1", @"businessKey": @"order-7", @"state": @"EXTERNALLY_TERMINATED",
		@"endTime": [NSDate date] }];
	XCTAssertFalse(ended.isRunning);
	XCTAssertEqualObjects(ended.executionId, @"p1");
	XCTAssertEqualObjects(ended.displayName, @"order-7");
	XCTAssertEqualObjects(ended.state, @"Canceled");
}

- (void)testOnlyOpenIncidentsOfFailuresAreRetryable
{
	WDIncident *job = [self row:@"WFIncident" values:@{ @"incidentType": @"failedJob" }];
	WDIncident *task = [self row:@"WFIncident" values:@{ @"incidentType": @"failedExternalTask" }];
	WDIncident *other = [self row:@"WFIncident" values:@{ @"incidentType": @"unresolvedReference" }];
	WDIncident *historic = [self row:@"WFHistoricIncident" values:@{ @"incidentType": @"failedJob" }];
	XCTAssertTrue(job.isRetryable);
	XCTAssertTrue(task.isRetryable);
	XCTAssertFalse(other.isRetryable);
	XCTAssertFalse(historic.isRetryable);
}

- (void)testMarksOfActivitiesAndIncidents
{
	NSArray *activities = @[
		[self row:@"WFHistoricActivityInstance" values:@{ @"activityId": @"start", @"endTime": [NSDate date] }],
		[self row:@"WFHistoricActivityInstance" values:@{ @"activityId": @"review" }],
		[self row:@"WFHistoricActivityInstance" values:@{ @"activityId": @"review" }],
		[self row:@"WFHistoricActivityInstance" values:@{ @"activityId": @"timer", @"endTime": [NSDate date],
		                                                   @"canceled": @YES }] ];
	NSArray *incidents = @[ [self row:@"WFIncident" values:@{ @"activityId": @"review" }] ];
	WDMarks *marks = [WDMarks marksOfActivities:activities incidents:incidents];
	XCTAssertEqual([marks.active countForObject:@"review"], (NSUInteger)2);
	XCTAssertEqualObjects(marks.finished, [NSSet setWithObject:@"start"]);
	XCTAssertEqual([marks.incidents countForObject:@"review"], (NSUInteger)1);
}

@end
