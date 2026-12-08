#import <XCTest/XCTest.h>
#import "WorkflowKit.h"

/* The checker's findings on whether a process is sound
 * (WFSoundnessChecker.h), found by exploring its states, as warnings that
 * do not stop a deployment. */
@interface WFSoundnessTests : XCTestCase
@end

@implementation WFSoundnessTests

static NSString *WFCollaboration(NSString *buyer, NSString *supplier, NSString *messages);

static NSString *
WFProcess(NSString *body)
{
	return [NSString stringWithFormat:
		@"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
		@"<definitions xmlns=\"http://www.omg.org/spec/BPMN/20100524/MODEL\"\n"
		@"    xmlns:camunda=\"http://camunda.org/schema/1.0/bpmn\" id=\"d\">\n"
		@"  <process id=\"order\" isExecutable=\"true\">\n%@  </process>\n</definitions>\n", body];
}

/* Flows written "a>b c>d", each with an id of its own: flow1, flow2, ... */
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

/* What only the soundness check says. */
static NSArray<NSString *> *
WFSoundnessPhrases(void)
{
	return @[@"can never run", @"two tokens can be on it", @"waits for ever", @"a token stops here",
		@"never received", @"messages can be waiting",
		@"for ever without ending", @"is reached twice", @"states to explore"];
}

- (NSArray<NSString *> *)findingsInResources:(NSDictionary<NSString *, NSData *> *)resources
{
	NSMutableArray *findings = [NSMutableArray array];
	for (WFProblem *problem in [WFDeploymentChecker problemsInResources:resources advice:YES]) {
		XCTAssertTrue(problem.isAdvice, @"refused: %@", problem);
		for (NSString *phrase in WFSoundnessPhrases()) {
			if ([problem.message rangeOfString:phrase].location != NSNotFound) {
				[findings addObject:problem.message];
				break;
			}
		}
	}
	return findings;
}

- (NSArray<NSString *> *)findingsOn:(NSString *)xml
{
	return [self findingsInResources:@{ @"order.bpmn": [xml dataUsingEncoding:NSUTF8StringEncoding] }];
}

- (void)assertFindingsOn:(NSString *)xml contain:(NSString *)elementId saying:(NSString *)part
{
	NSArray *findings = [self findingsOn:xml];
	for (NSString *message in findings) {
		if ([message hasPrefix:[elementId stringByAppendingString:@": "]] && [message rangeOfString:part].location
		    != NSNotFound) {
			return;
		}
	}
	XCTFail(@"no finding on %@ saying \"%@\" in %@", elementId, part, findings);
}

- (NSString *)example:(NSString *)path
{
	NSString *here = [[NSString stringWithUTF8String:__FILE__] stringByDeletingLastPathComponent];
	return [NSString stringWithContentsOfFile:[here stringByAppendingPathComponent:
		[@"../Examples/Processes" stringByAppendingPathComponent:path]] encoding:NSUTF8StringEncoding error:NULL];
}

/* The paper's own example is sound (BM-FA 2014, Section 5). */
- (void)testTheReleaseBaselineIsSound
{
	NSString *xml = [self example:@"release-baseline/release-baseline.bpmn"];
	XCTAssertNotNil(xml);
	XCTAssertEqualObjects([self findingsOn:xml], @[]);
}

- (void)testBlocksAndLoopsAreSound
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><exclusiveGateway id=\"again\"/><parallelGateway id=\"fork\"/>\n"
		@"    <userTask id=\"a\"/><userTask id=\"b\"/><parallelGateway id=\"join\"/><exclusiveGateway id=\"x\"/>\n"
		@"    <endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>again again>fork fork>a fork>b a>join b>join join>x x>again x>e")]);
	XCTAssertEqualObjects([self findingsOn:xml], @[]);
}

/* Definition 6 (i), the option to complete: a parallel join after a
 * decision waits for the branch not taken. */
- (void)testAJoinAfterADecisionWaitsForEver
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><exclusiveGateway id=\"x\"/><userTask id=\"a\"/>\n"
		@"    <userTask id=\"b\"/><parallelGateway id=\"join\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>x x>a x>b a>join b>join join>e")]);
	[self assertFindingsOn:xml contain:@"join" saying:@"waits for ever for a flow no token comes down (after s, x, "];
	[self assertFindingsOn:xml contain:@"e" saying:@"can never run"];
}

/* A finding carries an instance that shows it, each state's tokens by
 * the ids of what holds them, for replaying it. */
- (void)testAFindingCarriesTheInstanceThatShowsIt
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><exclusiveGateway id=\"x\"/><userTask id=\"a\"/>\n"
		@"    <userTask id=\"b\"/><parallelGateway id=\"join\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>x x>a x>b a>join b>join join>e")]);
	NSArray *problems = [WFDeploymentChecker problemsInResources:@{
		@"order.bpmn": [xml dataUsingEncoding:NSUTF8StringEncoding] } advice:YES];
	WFProblem *stuck = nil, *dead = nil;
	for (WFProblem *problem in problems) {
		if ([problem.message hasPrefix:@"join: waits"]) {
			stuck = problem;
		} else if ([problem.message hasPrefix:@"e: can never run"]) {
			dead = problem;
		}
	}
	XCTAssertNotNil(stuck, @"%@", problems);
	XCTAssertEqual([stuck.trace count], 4u, @"%@", stuck.trace);
	WFTraceStep *first = [stuck.trace firstObject], *last = [stuck.trace lastObject];
	XCTAssertNil(first.elementId);
	XCTAssertEqualObjects(first.tokens, @[@"s"]);
	XCTAssertEqualObjects([[stuck.trace objectAtIndex:1] elementId], @"s");
	XCTAssertEqualObjects([[stuck.trace objectAtIndex:1] tokens], @[@"flow1"]);
	XCTAssertEqualObjects([[stuck.trace objectAtIndex:2] elementId], @"x");
	XCTAssertEqual([last.tokens count], 1u);
	NSArray *intoTheJoin = @[@"flow4", @"flow5"];
	XCTAssertTrue([intoTheJoin containsObject:[last.tokens firstObject]], @"%@", last);
	XCTAssertNil(dead.trace, @"no instance shows what never runs");
}

/* Two tokens on one flow: the last state shows both. */
- (void)testAnUnsafeFindingEndsWithTheTwoTokens
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><parallelGateway id=\"fork\"/><userTask id=\"a\"/>\n"
		@"    <userTask id=\"b\"/><exclusiveGateway id=\"merge\"/><userTask id=\"c\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>fork fork>a fork>b a>merge b>merge merge>c c>e")]);
	NSDictionary *resources = @{ @"order.bpmn": [xml dataUsingEncoding:NSUTF8StringEncoding] };
	for (WFProblem *problem in [WFDeploymentChecker problemsInResources:resources advice:YES]) {
		if ([problem.message hasPrefix:@"flow6: two tokens"]) {
			NSArray *tokens = [[problem.trace lastObject] tokens];
			XCTAssertEqual([[[NSCountedSet alloc] initWithArray:tokens] countForObject:@"flow6"], 2u, @"%@", tokens);
			return;
		}
	}
	XCTFail(@"no finding on flow6");
}

/* A fork that loops back starts ever more tokens. */
- (void)testAForkThatLoopsBackIsUnsafe
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><exclusiveGateway id=\"m\"/><userTask id=\"a\"/>\n"
		@"    <parallelGateway id=\"fork\"/><userTask id=\"b\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>m m>a a>fork fork>m fork>b b>e")]);
	NSArray *findings = [self findingsOn:xml];
	XCTAssertTrue([[findings componentsJoinedByString:@"\n"] rangeOfString:@"two tokens can be on it at once"].location
		!= NSNotFound, @"%@", findings);
}

- (void)testALoopThatCannotLeaveGoesOnForEver
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><parallelGateway id=\"fork\"/><exclusiveGateway id=\"m\"/>\n"
		@"    <userTask id=\"a\"/><userTask id=\"b\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>fork fork>m m>a a>m fork>b b>e")]);
	[self assertFindingsOn:xml contain:@"order" saying:@"can go on for ever without ending"];
}

/* Safeness: a parallel split's branches merged at an exclusive gateway
 * run what follows twice (lack of synchronisation). */
- (void)testAnExclusiveMergeAfterAForkIsUnsafe
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><parallelGateway id=\"fork\"/><userTask id=\"a\"/>\n"
		@"    <userTask id=\"b\"/><exclusiveGateway id=\"merge\"/><userTask id=\"c\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>fork fork>a fork>b a>merge b>merge merge>c c>e")]);
	[self assertFindingsOn:xml contain:@"flow6" saying:@"two tokens can be on it at once"];
}

/* Definition 6 (ii), proper completion: one end event reached by both of
 * a fork's branches. */
- (void)testAnEndReachedTwiceIsNotProperCompletion
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><parallelGateway id=\"fork\"/><userTask id=\"a\"/>\n"
		@"    <userTask id=\"b\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>fork fork>a fork>b a>e b>e")]);
	[self assertFindingsOn:xml contain:@"e" saying:@"is reached twice in one instance"];
}

/* Two end events, one for each of a fork's branches, end properly. */
- (void)testEachBranchItsOwnEndIsSound
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><parallelGateway id=\"fork\"/><userTask id=\"a\"/>\n"
		@"    <userTask id=\"b\"/><endEvent id=\"e1\"/><endEvent id=\"e2\"/>\n"
		stringByAppendingString:WFFlows(@"s>fork fork>a fork>b a>e1 b>e2")]);
	XCTAssertEqualObjects([self findingsOn:xml], @[]);
}

/* Inclusive joins fire once nothing more can come; a terminate end event
 * ends the others' tokens. */
- (void)testInclusiveBlocksAndTerminationAreSound
{
	NSString *xml = WFProcess(@"    <startEvent id=\"s\"/><inclusiveGateway id=\"or\" default=\"flow4\"/>\n"
		@"    <userTask id=\"a\"/><userTask id=\"b\"/><userTask id=\"c\"/><inclusiveGateway id=\"join\"/>\n"
		@"    <parallelGateway id=\"fork\"/><userTask id=\"d\"/><endEvent id=\"stop\"><terminateEventDefinition/></endEvent>\n"
		@"    <userTask id=\"f\"/><endEvent id=\"e\"/>\n"
		@"    <sequenceFlow id=\"flow1\" sourceRef=\"s\" targetRef=\"or\"/>\n"
		@"    <sequenceFlow id=\"flow2\" sourceRef=\"or\" targetRef=\"a\"><conditionExpression>x</conditionExpression></sequenceFlow>\n"
		@"    <sequenceFlow id=\"flow3\" sourceRef=\"or\" targetRef=\"b\"><conditionExpression>y</conditionExpression></sequenceFlow>\n"
		@"    <sequenceFlow id=\"flow4\" sourceRef=\"or\" targetRef=\"c\"/>\n"
		@"    <sequenceFlow id=\"flow5\" sourceRef=\"a\" targetRef=\"join\"/>\n"
		@"    <sequenceFlow id=\"flow6\" sourceRef=\"b\" targetRef=\"join\"/>\n"
		@"    <sequenceFlow id=\"flow7\" sourceRef=\"c\" targetRef=\"join\"/>\n"
		@"    <sequenceFlow id=\"flow8\" sourceRef=\"join\" targetRef=\"fork\"/>\n"
		@"    <sequenceFlow id=\"flow9\" sourceRef=\"fork\" targetRef=\"d\"/>\n"
		@"    <sequenceFlow id=\"flow10\" sourceRef=\"fork\" targetRef=\"f\"/>\n"
		@"    <sequenceFlow id=\"flow11\" sourceRef=\"d\" targetRef=\"stop\"/>\n"
		@"    <sequenceFlow id=\"flow12\" sourceRef=\"f\" targetRef=\"e\"/>\n");
	XCTAssertEqualObjects([self findingsOn:xml], @[]);
}

/* Boundary events: an interrupting one leaves instead of the activity, a
 * non-interrupting one beside it; a thread it starts ends on its own. */
- (void)testBoundaryEventsAreSound
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><userTask id=\"a\"/>\n"
		@"    <boundaryEvent id=\"late\" attachedToRef=\"a\"><timerEventDefinition><timeDuration>PT1H</timeDuration>"
		@"</timerEventDefinition></boundaryEvent>\n"
		@"    <boundaryEvent id=\"nudge\" attachedToRef=\"a\" cancelActivity=\"false\"><timerEventDefinition>"
		@"<timeDuration>PT1M</timeDuration></timerEventDefinition></boundaryEvent>\n"
		@"    <userTask id=\"remind\"/><endEvent id=\"reminded\"/><userTask id=\"escalate\"/>\n"
		@"    <exclusiveGateway id=\"m\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>a a>m late>escalate escalate>m m>e nudge>remind remind>reminded")]);
	XCTAssertEqualObjects([self findingsOn:xml], @[]);
}

/* A branch of a fork that may end early leaves the join waiting. */
- (void)testABranchEndingEarlyLeavesItsJoinWaiting
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><parallelGateway id=\"fork\"/><userTask id=\"a\"/>\n"
		@"    <userTask id=\"b\"/><parallelGateway id=\"join\"/><userTask id=\"c\"/><endEvent id=\"e\"/>\n"
		@"    <exclusiveGateway id=\"x\"/><endEvent id=\"other\"/>\n"
		stringByAppendingString:WFFlows(@"s>fork fork>a fork>x x>b x>other a>join b>join join>c c>e")]);
	[self assertFindingsOn:xml contain:@"join" saying:@"waits for ever"];
	XCTAssertEqual([[self findingsOn:xml] count], 1u, @"%@", [self findingsOn:xml]);
}

- (void)testSubprocessesAreScopesOfTheirOwn
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><subProcess id=\"inner\">\n"
		@"      <startEvent id=\"is\"/><exclusiveGateway id=\"ix\"/><userTask id=\"ia\"/><userTask id=\"ib\"/>\n"
		@"      <parallelGateway id=\"ijoin\"/><endEvent id=\"ie\"/>\n"
		@"      <sequenceFlow id=\"i1\" sourceRef=\"is\" targetRef=\"ix\"/>\n"
		@"      <sequenceFlow id=\"i2\" sourceRef=\"ix\" targetRef=\"ia\"/>\n"
		@"      <sequenceFlow id=\"i3\" sourceRef=\"ix\" targetRef=\"ib\"/>\n"
		@"      <sequenceFlow id=\"i4\" sourceRef=\"ia\" targetRef=\"ijoin\"/>\n"
		@"      <sequenceFlow id=\"i5\" sourceRef=\"ib\" targetRef=\"ijoin\"/>\n"
		@"      <sequenceFlow id=\"i6\" sourceRef=\"ijoin\" targetRef=\"ie\"/>\n"
		@"    </subProcess><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>inner inner>e")]);
	[self assertFindingsOn:xml contain:@"ijoin" saying:@"waits for ever for a flow no token comes down (after s, inner, is, ix, "];
	[self assertFindingsOn:xml contain:@"ie" saying:@"can never run"];
	[self assertFindingsOn:xml contain:@"e" saying:@"can never run"];
	XCTAssertEqual([[self findingsOn:xml] count], 3u, @"its inside holds the process up: %@", [self findingsOn:xml]);
}

/* A subprocess's inside with its boundary events: an error end caught by
 * an error boundary event; a timer that interrupts what runs inside. */
- (void)testSubprocessesBoundaryEventsAreSound
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><subProcess id=\"inner\">\n"
		@"      <startEvent id=\"is\"/><userTask id=\"check\"/><exclusiveGateway id=\"ok\"/>\n"
		@"      <endEvent id=\"fine\"/><endEvent id=\"bad\"><errorEventDefinition/></endEvent>\n"
		@"      <sequenceFlow id=\"i1\" sourceRef=\"is\" targetRef=\"check\"/>\n"
		@"      <sequenceFlow id=\"i2\" sourceRef=\"check\" targetRef=\"ok\"/>\n"
		@"      <sequenceFlow id=\"i3\" sourceRef=\"ok\" targetRef=\"fine\"/>\n"
		@"      <sequenceFlow id=\"i4\" sourceRef=\"ok\" targetRef=\"bad\"/>\n"
		@"    </subProcess>\n"
		@"    <boundaryEvent id=\"failed\" attachedToRef=\"inner\"><errorEventDefinition/></boundaryEvent>\n"
		@"    <boundaryEvent id=\"late\" attachedToRef=\"inner\"><timerEventDefinition><timeDuration>P1D</timeDuration>"
		@"</timerEventDefinition></boundaryEvent>\n"
		@"    <userTask id=\"repair\"/><exclusiveGateway id=\"m\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>inner inner>m failed>repair repair>m late>m m>e")]);
	XCTAssertEqualObjects([self findingsOn:xml], @[]);
}

/* An error boundary event on a subprocess nothing inside can throw from:
 * it never fires. */
- (void)testAnErrorNothingThrowsNeverComes
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><subProcess id=\"inner\">\n"
		@"      <startEvent id=\"is\"/><userTask id=\"check\"/><endEvent id=\"ie\"/>\n"
		@"      <sequenceFlow id=\"i1\" sourceRef=\"is\" targetRef=\"check\"/>\n"
		@"      <sequenceFlow id=\"i2\" sourceRef=\"check\" targetRef=\"ie\"/>\n"
		@"    </subProcess>\n"
		@"    <boundaryEvent id=\"failed\" attachedToRef=\"inner\"><errorEventDefinition/></boundaryEvent>\n"
		@"    <userTask id=\"repair\"/><exclusiveGateway id=\"m\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>inner inner>m failed>repair repair>m m>e")]);
	[self assertFindingsOn:xml contain:@"failed" saying:@"can never run"];
	NSString *throwing = [xml stringByReplacingOccurrencesOfString:@"<userTask id=\"check\"/>"
	                                                    withString:@"<serviceTask id=\"check\" camunda:type=\"external\" camunda:topic=\"t\"/>"];
	XCTAssertEqualObjects([self findingsOn:throwing], @[], @"a service task may throw one");
}

/* Event subprocesses run inside their scope: a non-interrupting one
 * beside it, an interrupting one instead of what runs there; an error
 * event subprocess catches an error end event. */
- (void)testEventSubprocessesAreSound
{
	NSString *xml = WFProcess([@"    <startEvent id=\"s\"/><userTask id=\"work\"/><exclusiveGateway id=\"ok\"/>\n"
		@"    <endEvent id=\"e\"/><endEvent id=\"bad\"><errorEventDefinition/></endEvent>\n"
		@"    <subProcess id=\"remind\" triggeredByEvent=\"true\">\n"
		@"      <startEvent id=\"rs\" isInterrupting=\"false\"><timerEventDefinition><timeDuration>PT1H</timeDuration>"
		@"</timerEventDefinition></startEvent><userTask id=\"nudge\"/><endEvent id=\"re\"/>\n"
		@"      <sequenceFlow id=\"r1\" sourceRef=\"rs\" targetRef=\"nudge\"/>\n"
		@"      <sequenceFlow id=\"r2\" sourceRef=\"nudge\" targetRef=\"re\"/>\n"
		@"    </subProcess>\n"
		@"    <subProcess id=\"recover\" triggeredByEvent=\"true\">\n"
		@"      <startEvent id=\"es\"><errorEventDefinition/></startEvent><userTask id=\"fix\"/><endEvent id=\"ee\"/>\n"
		@"      <sequenceFlow id=\"e1\" sourceRef=\"es\" targetRef=\"fix\"/>\n"
		@"      <sequenceFlow id=\"e2\" sourceRef=\"fix\" targetRef=\"ee\"/>\n"
		@"    </subProcess>\n"
		stringByAppendingString:WFFlows(@"s>work work>ok ok>e ok>bad")]);
	XCTAssertEqualObjects([self findingsOn:xml], @[]);
}

/* More messages waiting on one flow than are counted: said, not passed
 * over. */
- (void)testTooManyMessagesWaitingIsSaid
{
	NSString *xml = WFCollaboration(
		[@"    <startEvent id=\"s\"/><exclusiveGateway id=\"again\"/><sendTask id=\"order\" messageRef=\"Order\"/>"
			@"<exclusiveGateway id=\"more\"/><endEvent id=\"e\"/>\n"
			stringByAppendingString:WFFlows(@"s>again again>order order>more more>again more>e")],
		[@"    <startEvent id=\"t\"/><userTask id=\"slow\"/><receiveTask id=\"get\" messageRef=\"Order\"/>"
			@"<endEvent id=\"done\"/>\n"
			stringByAppendingString:[WFFlows(@"t>slow slow>get get>done")
				stringByReplacingOccurrencesOfString:@"flow" withString:@"sflow"]],
		@"order>get");
	[self assertFindingsOn:xml contain:@"message1" saying:@"more than two of its messages can be waiting at once"];
}

/* A message received inside a subprocess: the other pool's send is
 * followed in. */
- (void)testMessagesReachInsideSubprocesses
{
	NSString *xml = WFCollaboration(
		[@"    <startEvent id=\"s\"/><sendTask id=\"order\" messageRef=\"Order\"/><subProcess id=\"await\">"
			@"<startEvent id=\"as\"/><receiveTask id=\"wait\" messageRef=\"Answer\"/><endEvent id=\"ae\"/>"
			@"<sequenceFlow id=\"a1\" sourceRef=\"as\" targetRef=\"wait\"/>"
			@"<sequenceFlow id=\"a2\" sourceRef=\"wait\" targetRef=\"ae\"/></subProcess><endEvent id=\"e\"/>\n"
			stringByAppendingString:WFFlows(@"s>order order>await await>e")],
		[@"    <startEvent id=\"got\"><messageEventDefinition messageRef=\"Order\"/></startEvent>"
			@"<exclusiveGateway id=\"x\"/><sendTask id=\"answer\" messageRef=\"Answer\"/>"
			@"<exclusiveGateway id=\"m\"/><endEvent id=\"done\"/>\n"
			stringByAppendingString:[WFFlows(@"got>x x>answer x>m answer>m m>done")
				stringByReplacingOccurrencesOfString:@"flow" withString:@"sflow"]],
		@"order>got answer>wait");
	[self assertFindingsOn:xml contain:@"wait" saying:@"waits for ever for a message that is not sent"];
}

/* Two pools, a buyer and a supplier, joined by the message flows given:
 * each written "source>target". */
static NSString *
WFCollaboration(NSString *buyer, NSString *supplier, NSString *messages)
{
	NSMutableString *flows = [NSMutableString string];
	NSUInteger n = 0;
	for (NSString *message in [messages componentsSeparatedByString:@" "]) {
		NSArray *ends = [message componentsSeparatedByString:@">"];
		[flows appendFormat:@"    <messageFlow id=\"message%lu\" sourceRef=\"%@\" targetRef=\"%@\"/>\n",
			(unsigned long)++n, [ends objectAtIndex:0], [ends objectAtIndex:1]];
	}
	return [NSString stringWithFormat:
		@"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
		@"<definitions xmlns=\"http://www.omg.org/spec/BPMN/20100524/MODEL\" id=\"d\">\n"
		@"  <message id=\"Order\" name=\"Order\"/><message id=\"Answer\" name=\"Answer\"/>\n"
		@"  <message id=\"Refusal\" name=\"Refusal\"/>\n"
		@"  <collaboration id=\"c\">\n"
		@"    <participant id=\"buyerPool\" processRef=\"buyer\"/>\n"
		@"    <participant id=\"supplierPool\" processRef=\"supplier\"/>\n%@  </collaboration>\n"
		@"  <process id=\"buyer\" isExecutable=\"true\">\n%@  </process>\n"
		@"  <process id=\"supplier\" isExecutable=\"true\">\n%@  </process>\n"
		@"</definitions>\n", flows, buyer, supplier];
}

/* The pools of a collaboration explored together: an order sent, a
 * message start, an answer awaited and sent. */
- (void)testAConversationIsSound
{
	NSString *xml = WFCollaboration(
		[@"    <startEvent id=\"s\"/><sendTask id=\"order\" messageRef=\"Order\"/>"
			@"<receiveTask id=\"wait\" messageRef=\"Answer\"/><endEvent id=\"e\"/>\n"
			stringByAppendingString:WFFlows(@"s>order order>wait wait>e")],
		[@"    <startEvent id=\"got\"><messageEventDefinition messageRef=\"Order\"/></startEvent>"
			@"<userTask id=\"check\"/><endEvent id=\"answered\"><messageEventDefinition messageRef=\"Answer\"/></endEvent>\n"
			stringByAppendingString:[WFFlows(@"got>check check>answered")
				stringByReplacingOccurrencesOfString:@"flow" withString:@"sflow"]],
		@"order>got answered>wait");
	XCTAssertEqualObjects([self findingsOn:xml], @[]);
}

/* A process with two message starts: whichever message comes starts it. */
- (void)testEachMessageStartBeginsItsProcess
{
	NSString *xml = WFCollaboration(
		[@"    <startEvent id=\"s\"/><exclusiveGateway id=\"x\"/><sendTask id=\"order\" messageRef=\"Order\"/>"
			@"<receiveTask id=\"wait\" messageRef=\"Answer\"/><endEvent id=\"e\"/>"
			@"<sendTask id=\"refuse\" messageRef=\"Refusal\"/><endEvent id=\"e2\"/>\n"
			stringByAppendingString:WFFlows(@"s>x x>order order>wait wait>e x>refuse refuse>e2")],
		[@"    <startEvent id=\"got\"><messageEventDefinition messageRef=\"Order\"/></startEvent>"
			@"<userTask id=\"check\"/><endEvent id=\"answered\"><messageEventDefinition messageRef=\"Answer\"/></endEvent>"
			@"<startEvent id=\"refused\"><messageEventDefinition messageRef=\"Refusal\"/></startEvent>"
			@"<userTask id=\"file\"/><endEvent id=\"filed\"/>\n"
			stringByAppendingString:[WFFlows(@"got>check check>answered refused>file file>filed")
				stringByReplacingOccurrencesOfString:@"flow" withString:@"sflow"]],
		@"order>got answered>wait refuse>refused");
	XCTAssertEqualObjects([self findingsOn:xml], @[]);
}

/* An answer sent on one branch only: the buyer may wait for ever. */
- (void)testAReceiverWaitsForAMessageThatIsNotSent
{
	NSString *xml = WFCollaboration(
		[@"    <startEvent id=\"s\"/><sendTask id=\"order\" messageRef=\"Order\"/>"
			@"<receiveTask id=\"wait\" messageRef=\"Answer\"/><endEvent id=\"e\"/>\n"
			stringByAppendingString:WFFlows(@"s>order order>wait wait>e")],
		[@"    <startEvent id=\"got\"><messageEventDefinition messageRef=\"Order\"/></startEvent>"
			@"<exclusiveGateway id=\"x\"/><sendTask id=\"answer\" messageRef=\"Answer\"/>"
			@"<exclusiveGateway id=\"m\"/><endEvent id=\"done\"/>\n"
			stringByAppendingString:[WFFlows(@"got>x x>answer x>m answer>m m>done")
				stringByReplacingOccurrencesOfString:@"flow" withString:@"sflow"]],
		@"order>got answer>wait");
	[self assertFindingsOn:xml contain:@"wait" saying:@"waits for ever for a message that is not sent (after s, order, got, x"];
}

/* Each waiting for the other first: neither moves. */
- (void)testPoolsWaitingForEachOtherAreStuck
{
	NSString *xml = WFCollaboration(
		[@"    <startEvent id=\"s\"/><receiveTask id=\"wait\" messageRef=\"Answer\"/>"
			@"<sendTask id=\"order\" messageRef=\"Order\"/><endEvent id=\"e\"/>\n"
			stringByAppendingString:WFFlows(@"s>wait wait>order order>e")],
		[@"    <startEvent id=\"t\"/><receiveTask id=\"get\" messageRef=\"Order\"/>"
			@"<sendTask id=\"answer\" messageRef=\"Answer\"/><endEvent id=\"done\"/>\n"
			stringByAppendingString:[WFFlows(@"t>get get>answer answer>done")
				stringByReplacingOccurrencesOfString:@"flow" withString:@"sflow"]],
		@"order>get answer>wait");
	[self assertFindingsOn:xml contain:@"wait" saying:@"waits for ever for a message"];
	[self assertFindingsOn:xml contain:@"get" saying:@"waits for ever for a message"];
}

/* An event-based gateway waits for whichever message comes; a timer that
 * wins leaves the answer unreceived. */
- (void)testAnEventBasedGatewayWaitsForTheMessageThatComes
{
	NSString *supplier = [@"    <startEvent id=\"got\"><messageEventDefinition messageRef=\"Order\"/></startEvent>"
		@"<exclusiveGateway id=\"x\"/><sendTask id=\"accept\" messageRef=\"Answer\"/>"
		@"<sendTask id=\"refuse\" messageRef=\"Refusal\"/><exclusiveGateway id=\"m\"/><endEvent id=\"done\"/>\n"
		stringByAppendingString:[WFFlows(@"got>x x>accept x>refuse accept>m refuse>m m>done")
			stringByReplacingOccurrencesOfString:@"flow" withString:@"sflow"]];
	NSString *buyer = [@"    <startEvent id=\"s\"/><sendTask id=\"order\" messageRef=\"Order\"/>"
		@"<eventBasedGateway id=\"which\"/>"
		@"<intermediateCatchEvent id=\"accepted\"><messageEventDefinition messageRef=\"Answer\"/></intermediateCatchEvent>"
		@"<intermediateCatchEvent id=\"refused\"><messageEventDefinition messageRef=\"Refusal\"/></intermediateCatchEvent>"
		@"<exclusiveGateway id=\"bm\"/><endEvent id=\"e\"/>\n"
		stringByAppendingString:WFFlows(@"s>order order>which which>accepted which>refused accepted>bm refused>bm bm>e")];
	XCTAssertEqualObjects([self findingsOn:WFCollaboration(buyer, supplier,
		@"order>got accept>accepted refuse>refused")], @[]);

	/* A buyer that stops waiting after a day: the answer may come to no one. */
	NSString *impatient = [buyer stringByReplacingOccurrencesOfString:
		@"<messageEventDefinition messageRef=\"Refusal\"/></intermediateCatchEvent>"
		withString:@"<timerEventDefinition><timeDuration>P1D</timeDuration></timerEventDefinition></intermediateCatchEvent>"];
	NSString *accepting = [@"    <startEvent id=\"got\"><messageEventDefinition messageRef=\"Order\"/></startEvent>"
		@"<sendTask id=\"accept\" messageRef=\"Answer\"/><endEvent id=\"done\"/>\n"
		stringByAppendingString:[WFFlows(@"got>accept accept>done")
			stringByReplacingOccurrencesOfString:@"flow" withString:@"sflow"]];
	[self assertFindingsOn:WFCollaboration(impatient, accepting, @"order>got accept>accepted")
	               contain:@"message2" saying:@"is sent but never received"];
}

/* Custom properties (Kräuter et al.): a distribution of tokens some run
 * reaches, with the shortest such run, or that none ever does. */
- (void)testCustomPropertiesAskWhereTokensCanBe
{
	NSString *(^process)(NSString *) = ^NSString *(NSString *split) {
		return WFProcess([NSString stringWithFormat:
			@"    <startEvent id=\"start\"/>\n    <%@ id=\"split\"/>\n    <task id=\"a\"/>\n    <task id=\"b\"/>\n"
			@"    <%@ id=\"join\"/>\n    <endEvent id=\"end\"/>\n%@", split, split,
			WFFlows(@"start>split split>a split>b a>join b>join join>end")]);
	};
	NSData *parallel = [process(@"parallelGateway") dataUsingEncoding:NSUTF8StringEncoding];
	NSData *exclusive = [process(@"exclusiveGateway") dataUsingEncoding:NSUTF8StringEncoding];
	NSError *error = nil;
	NSDictionary *both = @{ @"flow2": @1, @"flow3": @1 }, *twice = @{ @"flow6": @2 };
	NSDictionary *halfJoined = @{ @"flow4": @1, @"flow3": @0, @"flow5": @0 }, *oneDone = @{ @"flow4": @1, @"flow3": @1 };
	/* Both branches at once: after the parallel split. */
	NSArray<WFTraceStep *> *run = [WFDeploymentChecker traceToTokens:both inResource:parallel error:&error];
	XCTAssertNil(error);
	XCTAssertEqualObjects([[run lastObject] tokens], (@[ @"flow2", @"flow3" ]), @"%@", run);
	XCTAssertEqualObjects([[run lastObject] elementId], @"split");
	/* Never after an exclusive one; nor two tokens on one flow. */
	XCTAssertNil([WFDeploymentChecker traceToTokens:both inResource:exclusive error:&error]);
	XCTAssertNil(error);
	XCTAssertNil([WFDeploymentChecker traceToTokens:twice inResource:parallel error:&error]);
	XCTAssertNil(error);
	/* A token on one branch with none on the other: one waits at the join. */
	run = [WFDeploymentChecker traceToTokens:halfJoined inResource:parallel error:&error];
	XCTAssertNil(run, @"the other is still on its way or waits too: %@", run);
	run = [WFDeploymentChecker traceToTokens:oneDone inResource:parallel error:&error];
	XCTAssertEqual([run count], (NSUInteger)4, @"start, split, a: %@", run);
	/* What no token can be on. */
	NSDictionary *nowhere = @{ @"nowhere": @1 };
	XCTAssertNil([WFDeploymentChecker traceToTokens:nowhere inResource:parallel error:&error]);
	XCTAssertEqual([error code], WFErrorUnknownElement, @"%@", error);
}

/* Every example deployment is sound. */
- (void)testEveryExampleIsSound
{
	NSString *here = [[NSString stringWithUTF8String:__FILE__] stringByDeletingLastPathComponent];
	NSString *examples = [here stringByAppendingPathComponent:@"../Examples/Processes"];
	NSFileManager *manager = [NSFileManager defaultManager];
	NSUInteger directories = 0;
	for (NSString *name in [manager contentsOfDirectoryAtPath:examples error:NULL]) {
		NSString *directory = [examples stringByAppendingPathComponent:name];
		NSMutableDictionary *resources = [NSMutableDictionary dictionary];
		for (NSString *file in [manager contentsOfDirectoryAtPath:directory error:NULL]) {
			if (![file hasPrefix:@"."]) {
				[resources setObject:[NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:file]]
				              forKey:file];
			}
		}
		if ([resources count] > 0) {
			directories++;
			XCTAssertEqualObjects([self findingsInResources:resources], @[], @"%@", name);
		}
	}
	XCTAssertGreaterThan(directories, 10u);
}

@end
