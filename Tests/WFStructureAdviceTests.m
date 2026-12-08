#import <XCTest/XCTest.h>
#import "WorkflowKit.h"

/* The checker's advice on a process's structure: where it is not
 * well-formed (WFStructureAdvisor.h), as warnings that do not stop a
 * deployment. */
@interface WFStructureAdviceTests : XCTestCase
@end

@implementation WFStructureAdviceTests

static NSString *
WFProcess(NSString *body)
{
	return [NSString stringWithFormat:
		@"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
		@"<definitions xmlns=\"http://www.omg.org/spec/BPMN/20100524/MODEL\"\n"
		@"    xmlns:camunda=\"http://camunda.org/schema/1.0/bpmn\" id=\"d\">\n"
		@"  <process id=\"order\" isExecutable=\"true\">\n%@  </process>\n</definitions>\n", body];
}

/* Flows written "a>b c>d", each with an id of its own. */
static NSString *
WFFlows(NSString *flows)
{
	NSMutableString *xml = [NSMutableString string];
	NSUInteger n = 0;
	for (NSString *flow in [flows componentsSeparatedByString:@" "]) {
		NSArray *ends = [flow componentsSeparatedByString:@">"];
		[xml appendFormat:@"    <sequenceFlow id=\"flow%lu\" sourceRef=\"%@\" targetRef=\"%@\"/>\n", (unsigned long)++n,
			[ends objectAtIndex:0], [ends objectAtIndex:1]];
	}
	return xml;
}

- (NSArray<WFProblem *> *)adviceOn:(NSString *)xml
{
	NSArray *problems = [WFDeploymentChecker problemsInResources:@{
		@"order.bpmn": [xml dataUsingEncoding:NSUTF8StringEncoding] } advice:YES];
	for (WFProblem *problem in problems) {
		XCTAssertTrue(problem.isAdvice, @"refused: %@", problem);
	}
	return problems;
}

/* Each piece of advice as "element: what it says", for comparing. */
- (NSArray<NSString *> *)messagesOf:(NSString *)xml
{
	return [[self adviceOn:xml] valueForKey:@"message"];
}

- (void)assertAdviceOn:(NSString *)xml contains:(NSString *)elementId saying:(NSString *)part
{
	for (NSString *message in [self messagesOf:xml]) {
		if ([message hasPrefix:[elementId stringByAppendingString:@": "]] && [message rangeOfString:part].location
		    != NSNotFound) {
			return;
		}
	}
	XCTFail(@"no advice on %@ saying \"%@\" in %@", elementId, part, [self messagesOf:xml]);
}

- (NSString *)example:(NSString *)path
{
	NSString *here = [[NSString stringWithUTF8String:__FILE__] stringByDeletingLastPathComponent];
	return [NSString stringWithContentsOfFile:[here stringByAppendingPathComponent:
		[@"../Examples/Processes" stringByAppendingPathComponent:path]] encoding:NSUTF8StringEncoding error:NULL];
}

/* The paper's own example is well-formed: a block of a parallel split and
 * join, decisions closed by merges, and two loops. */
- (void)testTheReleaseBaselineIsWellFormed
{
	NSString *xml = [self example:@"release-baseline/release-baseline.bpmn"];
	XCTAssertNotNil(xml);
	XCTAssertEqualObjects([self messagesOf:xml], @[]);
}

- (void)testAWellFormedProcessHasNoAdvice
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><userTask id=\"a\"/><exclusiveGateway id=\"x\"/>\n"
		@"    <userTask id=\"b\"/><userTask id=\"c\"/><exclusiveGateway id=\"m\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>a a>x x>b x>c b>m c>m m>e")]);
	XCTAssertEqualObjects([self messagesOf:xml], @[]);
}

/* Definition 4 (1): one end event in each scope (the engine itself takes
 * one start event, or one instantiating receive task); and one flow into
 * an activity. */
- (void)testOneEndEvent
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><parallelGateway id=\"p\"/><userTask id=\"b\"/><userTask id=\"c\"/>\n"
		@"    <userTask id=\"a\"/><exclusiveGateway id=\"x\"/><endEvent id=\"e1\"/><endEvent id=\"e2\"/>\n"
		stringByAppendingString:WFFlows(@"s>p p>b p>c b>a c>a a>x x>e1 x>e2")]);
	[self assertAdviceOn:xml contains:@"order" saying:@"2 end events (e1, e2)"];
	[self assertAdviceOn:xml contains:@"a" saying:@"is reached by 2 flows"];
	[self assertAdviceOn:xml contains:@"p" saying:@"opens no block"];
}

/* Definitions 3 and 4 (2-4): an activity splits and joins through
 * gateways, and a gateway either splits or merges. */
- (void)testFlowsSplitAndMergeAtGateways
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><userTask id=\"a\"/><userTask id=\"b\"/><userTask id=\"c\"/>\n"
		@"    <exclusiveGateway id=\"both\"/><userTask id=\"d\"/><userTask id=\"f\"/><exclusiveGateway id=\"m\"/>\n"
		@"    <exclusiveGateway id=\"idle\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>a a>b a>c b>both c>both both>d both>f d>m f>m m>idle idle>e")]);
	[self assertAdviceOn:xml contains:@"a" saying:@"leaves by 2 flows"];
	[self assertAdviceOn:xml contains:@"both" saying:@"merges 2 flows and splits into 2"];
	[self assertAdviceOn:xml contains:@"idle" saying:@"neither splits nor merges"];
}

/* Definition 4 (5): a split's branches meet at a merge of its kind. */
- (void)testASplitIsClosedByAMergeOfItsKind
{
	NSString *mismatched = WFProcess([@"    <startEvent id=\"s\"/><parallelGateway id=\"fork\"/><userTask id=\"a\"/>\n"
		@"    <userTask id=\"b\"/><exclusiveGateway id=\"join\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>fork fork>a fork>b a>join b>join join>e")]);
	[self assertAdviceOn:mismatched contains:@"fork" saying:@"is parallel, and its branches meet at join, which is exclusive"];

	NSString *open = WFProcess([@"    <startEvent id=\"s\"/><exclusiveGateway id=\"x\"/><userTask id=\"a\"/>\n"
		@"    <userTask id=\"b\"/><userTask id=\"c\"/><exclusiveGateway id=\"m\"/><endEvent id=\"e\"/>\n"
		@"    <exclusiveGateway id=\"y\"/>\n"
		stringByAppendingString:WFFlows(@"s>x x>a x>y y>b y>c a>m b>m c>m m>e")]);
	[self assertAdviceOn:open contains:@"y" saying:@"opens no block"];
}

/* A decision looping back to an exclusive merge before it is a loop, as
 * the paper allows; one looping back to a parallel join is not. */
- (void)testExclusiveLoopsAreWellFormed
{
	NSString *loop = WFProcess([@"    <startEvent id=\"s\"/><exclusiveGateway id=\"again\"/><userTask id=\"a\"/>\n"
		@"    <exclusiveGateway id=\"more\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>again again>a a>more more>again more>e")]);
	XCTAssertEqualObjects([self messagesOf:loop], @[]);
	/* Back through a task, and from an event-based gateway, as customer
	 * onboarding's weekly reminder comes back. */
	NSString *through = WFProcess([@"    <startEvent id=\"s\"/><exclusiveGateway id=\"again\"/><userTask id=\"a\"/>\n"
		@"    <exclusiveGateway id=\"more\"/><userTask id=\"remind\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>again again>a a>more more>remind remind>again more>e")]);
	XCTAssertEqualObjects([self messagesOf:through], @[]);
	NSString *wrong = [loop stringByReplacingOccurrencesOfString:@"<exclusiveGateway id=\"again\"/>"
	                                                  withString:@"<parallelGateway id=\"again\"/>"];
	[self assertAdviceOn:wrong contains:@"again" saying:@"merges flows that no parallel gateway split"];
}

/* An interrupting boundary event's flow merges back at an exclusive
 * gateway; one that ends on its own is advised, a non-interrupting one is
 * not held to it. */
- (void)testABoundaryEventsFlowMergesBack
{
	NSString *merged = WFProcess([@"    <startEvent id=\"s\"/><userTask id=\"a\"/>\n"
		@"    <boundaryEvent id=\"late\" attachedToRef=\"a\"><timerEventDefinition><timeDuration>PT1H</timeDuration>"
		@"</timerEventDefinition></boundaryEvent>\n"
		@"    <userTask id=\"chase\"/><exclusiveGateway id=\"m\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>a a>m late>chase chase>m m>e")]);
	XCTAssertEqualObjects([self messagesOf:merged], @[]);

	NSString *apart = WFProcess([@"    <startEvent id=\"s\"/><userTask id=\"a\"/>\n"
		@"    <boundaryEvent id=\"late\" attachedToRef=\"a\"><timerEventDefinition><timeDuration>PT1H</timeDuration>"
		@"</timerEventDefinition></boundaryEvent>\n"
		@"    <userTask id=\"chase\"/><endEvent id=\"e\"/><endEvent id=\"gaveUp\"/>\n"
		stringByAppendingString:WFFlows(@"s>a a>e late>chase chase>gaveUp")]);
	[self assertAdviceOn:apart contains:@"a" saying:@"does not merge back"];
	/* A non-interrupting one is a thread beside the flow: inside a block, it
	 * leaves the block as it is, and its end is not one of the flow's. */
	NSString *alongside = WFProcess([@"    <startEvent id=\"s\"/><parallelGateway id=\"fork\"/><userTask id=\"a\"/>\n"
		@"    <boundaryEvent id=\"late\" attachedToRef=\"a\" cancelActivity=\"false\"><timerEventDefinition>"
		@"<timeDuration>PT1H</timeDuration></timerEventDefinition></boundaryEvent>\n"
		@"    <userTask id=\"b\"/><userTask id=\"chase\"/><parallelGateway id=\"join\"/><endEvent id=\"e\"/>\n"
		@"    <endEvent id=\"chased\"/>\n"
		stringByAppendingString:WFFlows(@"s>fork fork>a fork>b a>join b>join join>e late>chase chase>chased")]);
	XCTAssertEqualObjects([self messagesOf:alongside], @[]);
}

/* Definition 4 (6): every element on a path from the start to the end. */
- (void)testEveryElementIsOnAPathFromStartToEnd
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><userTask id=\"a\"/><endEvent id=\"e\"/>\n"
		@"    <userTask id=\"orphan\"/><userTask id=\"other\"/><exclusiveGateway id=\"x\"/>\n"
		@"    <userTask id=\"forever\"/><exclusiveGateway id=\"round\"/><exclusiveGateway id=\"m\"/>\n"
		stringByAppendingString:WFFlows(@"s>x x>a x>round round>forever forever>round a>m other>orphan orphan>other "
		                                @"other>m m>e")]);
	[self assertAdviceOn:xml contains:@"orphan" saying:@"no path from a start event reaches it"];
	[self assertAdviceOn:xml contains:@"forever" saying:@"no path from it reaches an end event"];
}

/* A subprocess is a scope of its own; an ad-hoc one's inside is free. */
- (void)testSubprocessesAreScopesOfTheirOwn
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/>\n"
		@"    <subProcess id=\"sub\"><startEvent id=\"ss\"/><parallelGateway id=\"fork\"/><endEvent id=\"se1\"/>"
		@"<endEvent id=\"se2\"/><sequenceFlow id=\"i1\" sourceRef=\"ss\" targetRef=\"fork\"/>"
		@"<sequenceFlow id=\"i2\" sourceRef=\"fork\" targetRef=\"se1\"/>"
		@"<sequenceFlow id=\"i3\" sourceRef=\"fork\" targetRef=\"se2\"/></subProcess>\n"
		@"    <endEvent id=\"e\"/>\n" stringByAppendingString:WFFlows(@"s>sub sub>e")]);
	[self assertAdviceOn:xml contains:@"sub" saying:@"2 end events (se1, se2)"];
	NSString *adHoc = WFProcess([@"    <startEvent id=\"s\"/>\n"
		@"    <adHocSubProcess id=\"sub\"><userTask id=\"one\"/><userTask id=\"two\"/><userTask id=\"three\"/>"
		@"<sequenceFlow id=\"i1\" sourceRef=\"one\" targetRef=\"two\"/>"
		@"<sequenceFlow id=\"i2\" sourceRef=\"one\" targetRef=\"three\"/></adHocSubProcess>\n"
		@"    <endEvent id=\"e\"/>\n" stringByAppendingString:WFFlows(@"s>sub sub>e")]);
	XCTAssertEqualObjects([self messagesOf:adHoc], @[]);
}

/* Advice only when asked for, after the refusals, as warnings; none for a
 * file the engine refuses; and a deployment is built with it. */
- (void)testAdviceIsAskedForAndStopsNothing
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><userTask id=\"a\"/><endEvent id=\"e1\"/><endEvent id=\"e2\"/>\n"
		stringByAppendingString:WFFlows(@"s>a a>e1 a>e2")]);
	NSDictionary *resources = @{ @"order.bpmn": [xml dataUsingEncoding:NSUTF8StringEncoding] };
	XCTAssertEqualObjects([WFDeploymentChecker problemsInResources:resources], @[]);
	NSArray<WFProblem *> *advice = [WFDeploymentChecker problemsInResources:resources advice:YES];
	XCTAssertEqual([advice count], (NSUInteger)2, @"%@", advice);
	WFProblem *first = [advice firstObject];
	XCTAssertTrue(first.isAdvice);
	XCTAssertEqualObjects(first.elementId, @"order");
	XCTAssertEqual(first.line, (NSUInteger)4);
	XCTAssertTrue([[first description] hasPrefix:@"order.bpmn:4:3: warning: order: "], @"%@", [first description]);
	NSArray *problems = nil;
	XCTAssertNotNil([WFBuiltDeployment deploymentNamed:@"orders" resources:resources problems:&problems]);
	XCTAssertEqualObjects(problems, @[]);

	NSString *refused = [xml stringByReplacingOccurrencesOfString:@"<userTask id=\"a\"/>"
	                                                   withString:@"<userTask id=\"a\"/><choreographyTask id=\"odd\"/>"];
	NSArray<WFProblem *> *found = [WFDeploymentChecker problemsInResources:@{
		@"order.bpmn": [refused dataUsingEncoding:NSUTF8StringEncoding] } advice:YES];
	XCTAssertGreaterThan([found count], 0u);
	for (WFProblem *problem in found) {
		XCTAssertFalse(problem.isAdvice, @"no advice on a file refused: %@", problem);
	}
}

/* camunda: settings the engine passes over are advised on, not refused;
 * the modeller's own, and what it reads, are not. */
- (void)testIgnoredCamundaSettingsAreAdvisedOn
{
	NSString *xml = WFProcess(
		@"    <startEvent id=\"start\" camunda:initiator=\"who\" camunda:modelerTemplate=\"t\"/>\n"
		@"    <serviceTask id=\"book\" camunda:type=\"external\" camunda:topic=\"book\" camunda:async=\"true\">\n"
		@"      <extensionElements><camunda:properties><camunda:property name=\"ui\" value=\"wide\"/></camunda:properties>"
		@"<camunda:inputOutput><camunda:inputParameter name=\"x\">1</camunda:inputParameter></camunda:inputOutput>"
		@"</extensionElements>\n"
		@"    </serviceTask>\n"
		@"    <intermediateThrowEvent id=\"tell\"><extensionElements><camunda:in variables=\"all\"/></extensionElements>"
		@"<signalEventDefinition signalRef=\"s\"/></intermediateThrowEvent>\n"
		@"    <endEvent id=\"end\"/>\n"
		@"    <sequenceFlow id=\"f1\" sourceRef=\"start\" targetRef=\"book\"/>\n"
		@"    <sequenceFlow id=\"f2\" sourceRef=\"book\" targetRef=\"tell\"/>\n"
		@"    <sequenceFlow id=\"f3\" sourceRef=\"tell\" targetRef=\"end\"/>\n");
	xml = [xml stringByReplacingOccurrencesOfString:@"isExecutable=\"true\">"
		withString:@"isExecutable=\"true\" camunda:isStartableInTasklist=\"true\">"];
	xml = [xml stringByReplacingOccurrencesOfString:@"id=\"d\">" withString:@"id=\"d\"><signal id=\"s\" name=\"s\"/>"];
	NSArray *messages = [self messagesOf:xml];
	XCTAssertTrue([messages containsObject:@"book: camunda:async is not used by the engine and has no effect"], @"%@", messages);
	XCTAssertTrue([messages containsObject:@"book: camunda:properties is not read by the engine and has no effect"], @"%@", messages);
	XCTAssertTrue([messages containsObject:@"tell: camunda:in is not read by the engine and has no effect"], @"%@", messages);
	for (NSString *message in messages) {
		XCTAssertTrue([message rangeOfString:@"modelerTemplate"].location == NSNotFound
			&& [message rangeOfString:@"initiator"].location == NSNotFound
			&& [message rangeOfString:@"inputOutput"].location == NSNotFound
			&& [message rangeOfString:@"isStartableInTasklist"].location == NSNotFound, @"%@", message);
	}
	XCTAssertTrue([[self messagesOf:[xml stringByReplacingOccurrencesOfString:@"isStartableInTasklist=\"true\""
		withString:@"isStartableInTasklist=\"false\""]] containsObject:
		@"order: camunda:isStartableInTasklist is not used by the engine and has no effect"]);
}

/* A connector is refused, saying so. */
- (void)testConnectorsAreRefused
{
	NSString *xml = WFProcess(
		@"    <startEvent id=\"start\"/>\n"
		@"    <serviceTask id=\"call\"><extensionElements><camunda:connector><camunda:connectorId>http-connector"
		@"</camunda:connectorId></camunda:connector></extensionElements></serviceTask>\n"
		@"    <endEvent id=\"end\"/>\n"
		@"    <sequenceFlow id=\"f1\" sourceRef=\"start\" targetRef=\"call\"/>\n"
		@"    <sequenceFlow id=\"f2\" sourceRef=\"call\" targetRef=\"end\"/>\n");
	NSArray<WFProblem *> *found = [WFDeploymentChecker problemsInResources:@{
		@"order.bpmn": [xml dataUsingEncoding:NSUTF8StringEncoding] } advice:YES];
	XCTAssertEqual([found count], (NSUInteger)1, @"%@", found);
	XCTAssertFalse([[found firstObject] isAdvice]);
	XCTAssertTrue([[[found firstObject] message] hasPrefix:@"call: camunda:connector is not supported"], @"%@", found);
}

/* Every example is read and advised on; the advice is printed, not
 * asserted, but for the release baseline's above. */
- (void)testEveryExampleIsAdvisedOn
{
	NSString *here = [[NSString stringWithUTF8String:__FILE__] stringByDeletingLastPathComponent];
	NSString *examples = [here stringByAppendingPathComponent:@"../Examples/Processes"];
	NSUInteger files = 0;
	NSFileManager *manager = [NSFileManager defaultManager];
	for (NSString *name in [manager contentsOfDirectoryAtPath:examples error:NULL]) {
		NSString *directory = [examples stringByAppendingPathComponent:name];
		NSMutableDictionary *resources = [NSMutableDictionary dictionary];
		for (NSString *file in [manager contentsOfDirectoryAtPath:directory error:NULL]) {
			if (![file hasPrefix:@"."]) {
				[resources setObject:[NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:file]]
				              forKey:file];
				files += [[file pathExtension] isEqualToString:@"bpmn"] ? 1 : 0;
			}
		}
		for (WFProblem *problem in [WFDeploymentChecker problemsInResources:resources advice:YES]) {
			XCTAssertTrue(problem.isAdvice, @"%@", problem);
			NSLog(@"%@", problem);
		}
	}
	XCTAssertGreaterThan(files, 10u);
}

@end
