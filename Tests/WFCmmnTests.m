#import "WFTestCase.h"

/* Cases read on their own: no engine, no store. */
@interface WFCmmnTests : WFTestCase
@end

/* A CMMN 1.1 document: outside goes into the definitions before the
 * case, body into its case plan model. */
static NSString *
WFCmmnDocument(NSString *outside, NSString *body)
{
	return [NSString stringWithFormat:
		@"<cmmn:definitions xmlns:cmmn=\"http://www.omg.org/spec/CMMN/20151109/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/cmmn\" id=\"d\" targetNamespace=\"t\">%@"
		 @"<cmmn:case id=\"claim\" name=\"Claim\"><cmmn:casePlanModel id=\"plan\" name=\"Plan\">%@"
		 @"</cmmn:casePlanModel></cmmn:case></cmmn:definitions>", outside, body];
}

/* The same, with a case file model of the items given. */
static NSString *
WFCmmnDocumentWithFile(NSString *file, NSString *body)
{
	return [NSString stringWithFormat:
		@"<cmmn:definitions xmlns:cmmn=\"http://www.omg.org/spec/CMMN/20151109/MODEL\" id=\"d\" targetNamespace=\"t\">"
		 @"<cmmn:case id=\"claim\"><cmmn:caseFileModel>%@</cmmn:caseFileModel>"
		 @"<cmmn:casePlanModel id=\"plan\">%@</cmmn:casePlanModel></cmmn:case></cmmn:definitions>", file, body];
}

@implementation WFCmmnTests

- (WFCaseDefinition *)read:(NSString *)outside body:(NSString *)body
{
	NSError *error = nil;
	NSArray *cases = [WFCmmnReader casesFromXMLString:WFCmmnDocument(outside, body) error:&error];
	XCTAssertEqual([cases count], (NSUInteger)1, @"%@", error);
	return [cases firstObject];
}

/* Plan items, their definitions' kinds and controls, sentries and the
 * work each task does. */
- (void)testReadsACase
{
	WFCaseDefinition *definition = [self read:@"<cmmn:process id=\"p\" externalRef=\"review\"/>" body:
		@"<cmmn:planItem id=\"PI_check\" definitionRef=\"check\"/>"
		 @"<cmmn:planItem id=\"PI_stage\" definitionRef=\"stage\">"
		 @"<cmmn:itemControl><cmmn:requiredRule/></cmmn:itemControl>"
		 @"<cmmn:entryCriterion sentryRef=\"afterCheck\"/></cmmn:planItem>"
		 @"<cmmn:planItem id=\"PI_done\" definitionRef=\"done\"><cmmn:entryCriterion sentryRef=\"rich\"/></cmmn:planItem>"
		 @"<cmmn:sentry id=\"afterCheck\"><cmmn:planItemOnPart sourceRef=\"PI_check\">"
		 @"<cmmn:standardEvent>complete</cmmn:standardEvent></cmmn:planItemOnPart></cmmn:sentry>"
		 @"<cmmn:sentry id=\"rich\"><cmmn:extensionElements><camunda:variableOnPart variableName=\"amount\">"
		 @"<camunda:variableEvent>update</camunda:variableEvent></camunda:variableOnPart></cmmn:extensionElements>"
		 @"<cmmn:ifPart><cmmn:condition>${amount &gt; 100}</cmmn:condition></cmmn:ifPart></cmmn:sentry>"
		 @"<cmmn:humanTask id=\"check\" name=\"Check\" camunda:assignee=\"ann\">"
		 @"<cmmn:defaultControl><cmmn:manualActivationRule><cmmn:condition>${big}</cmmn:condition>"
		 @"</cmmn:manualActivationRule></cmmn:defaultControl></cmmn:humanTask>"
		 @"<cmmn:stage id=\"stage\" name=\"Review\" autoComplete=\"true\">"
		 @"<cmmn:planItem id=\"PI_review\" definitionRef=\"review\"/>"
		 @"<cmmn:processTask id=\"review\" processRef=\"p\" isBlocking=\"false\">"
		 @"<cmmn:extensionElements><camunda:in source=\"amount\" target=\"sum\"/></cmmn:extensionElements>"
		 @"</cmmn:processTask></cmmn:stage>"
		 @"<cmmn:milestone id=\"done\" name=\"Done\"/>"];
	XCTAssertEqualObjects(definition.key, @"claim");
	XCTAssertEqualObjects(definition.name, @"Claim");
	WFCasePlanItem *plan = definition.planModel;
	XCTAssertEqualObjects(plan.planItemId, @"plan");
	XCTAssertEqualObjects(plan.activityType, @"casePlanModel");
	XCTAssertEqualObjects([plan.children valueForKey:@"planItemId"], (@[ @"PI_check", @"PI_stage", @"PI_done" ]));

	WFCasePlanItem *check = [definition planItemWithId:@"PI_check"];
	XCTAssertEqual(check.kind, WFCasePlanItemKindHumanTask);
	XCTAssertEqualObjects(check.name, @"Check");
	XCTAssertTrue(check.isBlocking);
	XCTAssertNotNil(check.manualActivationRule.condition);
	XCTAssertNil(check.requiredRule);
	XCTAssertTrue([check.work isKindOfClass:[WFTask class]]);
	XCTAssertEqual([(WFTask *)check.work kind], WFTaskKindUser);
	XCTAssertEqualObjects([(WFTask *)check.work assignee], @"ann");

	WFCasePlanItem *stage = [definition planItemWithId:@"PI_stage"];
	XCTAssertEqual(stage.kind, WFCasePlanItemKindStage);
	XCTAssertTrue(stage.autoComplete);
	XCTAssertNotNil(stage.requiredRule);
	XCTAssertNil(stage.requiredRule.condition);
	XCTAssertEqual([stage.entryCriteria count], (NSUInteger)1);
	WFCaseOnPart *part = [[[stage.entryCriteria firstObject] onParts] firstObject];
	XCTAssertEqualObjects(part.sourceRef, @"PI_check");
	XCTAssertEqualObjects(part.standardEvent, @"complete");

	WFCasePlanItem *review = [definition planItemWithId:@"PI_review"];
	XCTAssertEqual(review.parent, stage);
	XCTAssertFalse(review.isBlocking);
	WFCallActivity *call = (WFCallActivity *)review.work;
	XCTAssertTrue([call isKindOfClass:[WFCallActivity class]]);
	XCTAssertEqualObjects(call.calledElement, @"review", @"processRef resolves through the process's externalRef");
	XCTAssertFalse(call.callsCase);
	XCTAssertEqual([call.inputs count], (NSUInteger)1);

	WFCasePlanItem *done = [definition planItemWithId:@"PI_done"];
	XCTAssertEqual(done.kind, WFCasePlanItemKindMilestone);
	WFCaseSentry *rich = [done.entryCriteria firstObject];
	XCTAssertNotNil(rich.ifPart);
	XCTAssertEqualObjects([[rich.onParts firstObject] variableName], @"amount");
	XCTAssertEqualObjects([[rich.onParts firstObject] variableEvent], @"update");
}

- (void)testReadsCaseAndDecisionTasks
{
	WFCaseDefinition *definition = [self read:@"<cmmn:decision id=\"d1\" externalRef=\"rate\"/>" body:
		@"<cmmn:planItem id=\"PI_inner\" definitionRef=\"inner\"/>"
		 @"<cmmn:planItem id=\"PI_rate\" definitionRef=\"rate\"/>"
		 @"<cmmn:planItem id=\"PI_note\" definitionRef=\"note\">"
		 @"<cmmn:itemControl><cmmn:repetitionRule camunda:repeatOnStandardEvent=\"exit\"/></cmmn:itemControl>"
		 @"</cmmn:planItem>"
		 @"<cmmn:caseTask id=\"inner\" caseRef=\"other\" camunda:caseBinding=\"version\" camunda:caseVersion=\"2\">"
		 @"<cmmn:extensionElements><camunda:in businessKey=\"#{caseExecution.caseBusinessKey}\"/>"
		 @"<camunda:out variables=\"all\"/></cmmn:extensionElements></cmmn:caseTask>"
		 @"<cmmn:decisionTask id=\"rate\" decisionRef=\"d1\" camunda:resultVariable=\"rate\" "
		 @"camunda:mapDecisionResult=\"singleEntry\" camunda:decisionTenantId=\"a\"/>"
		 @"<cmmn:task id=\"note\" isBlocking=\"false\"/>"];
	WFCallActivity *inner = (WFCallActivity *)[definition planItemWithId:@"PI_inner"].work;
	XCTAssertTrue(inner.callsCase);
	XCTAssertEqualObjects(inner.calledElement, @"other");
	XCTAssertEqual(inner.binding, WFCalledElementBindingVersion);
	XCTAssertEqual(inner.calledElementVersion, (NSInteger)2);
	XCTAssertEqual([inner.inputs count], (NSUInteger)1);
	XCTAssertTrue([[inner.inputs firstObject] isBusinessKey]);

	WFTask *rate = (WFTask *)[definition planItemWithId:@"PI_rate"].work;
	XCTAssertEqual(rate.kind, WFTaskKindBusinessRule);
	XCTAssertEqualObjects(rate.decisionRef, @"rate");
	XCTAssertEqualObjects(rate.resultVariable, @"rate");
	XCTAssertEqual(rate.mapDecisionResult, WFDecisionResultMappingSingleEntry);
	XCTAssertEqualObjects(rate.decisionRefTenantId, @"a");

	WFCasePlanItem *note = [definition planItemWithId:@"PI_note"];
	XCTAssertEqual(note.kind, WFCasePlanItemKindTask);
	XCTAssertFalse(note.isBlocking);
	XCTAssertEqualObjects(note.repetitionRule.repeatOnStandardEvent, @"exit");
}

/* Event listeners, a stage's and a human task's planning tables with
 * their rules, and the case file's items as the variables of their
 * names. */
- (void)testReadsListenersPlanningTablesAndTheCaseFile
{
	NSError *error = nil;
	NSArray *cases = [WFCmmnReader casesFromXMLString:WFCmmnDocumentWithFile(
		@"<cmmn:caseFileItem id=\"CFI_claim\" name=\"claim\"><cmmn:children>"
		 @"<cmmn:caseFileItem id=\"CFI_photo\" name=\"photo\"/></cmmn:children></cmmn:caseFileItem>",
		@"<cmmn:planItem id=\"PI_go\" definitionRef=\"go\"/>"
		 @"<cmmn:planItem id=\"PI_late\" definitionRef=\"late\"/>"
		 @"<cmmn:planItem id=\"PI_review\" definitionRef=\"review\"><cmmn:entryCriterion sentryRef=\"s\"/></cmmn:planItem>"
		 @"<cmmn:sentry id=\"s\"><cmmn:caseFileItemOnPart sourceRef=\"CFI_photo\">"
		 @"<cmmn:standardEvent>replace</cmmn:standardEvent></cmmn:caseFileItemOnPart></cmmn:sentry>"
		 @"<cmmn:userEventListener id=\"go\"/>"
		 @"<cmmn:timerEventListener id=\"late\"><cmmn:timerExpression>P2D</cmmn:timerExpression>"
		 @"<cmmn:planItemStartTrigger sourceRef=\"PI_review\"><cmmn:standardEvent>start</cmmn:standardEvent>"
		 @"</cmmn:planItemStartTrigger></cmmn:timerEventListener>"
		 @"<cmmn:humanTask id=\"review\"><cmmn:planningTable id=\"reviewTable\">"
		 @"<cmmn:discretionaryItem id=\"DI_expert\" definitionRef=\"expert\" applicabilityRuleRefs=\"big\"/>"
		 @"<cmmn:applicabilityRule id=\"big\" name=\"Big\"><cmmn:condition>${amount &gt; 1000}</cmmn:condition>"
		 @"</cmmn:applicabilityRule></cmmn:planningTable></cmmn:humanTask>"
		 @"<cmmn:humanTask id=\"expert\"/><cmmn:task id=\"note\"/>"
		 @"<cmmn:planningTable id=\"top\" applicabilityRuleRefs=\"open\">"
		 @"<cmmn:planningTable id=\"inner\"><cmmn:discretionaryItem id=\"DI_note\" definitionRef=\"note\">"
		 @"<cmmn:entryCriterion sentryRef=\"afterReview\"/></cmmn:discretionaryItem></cmmn:planningTable>"
		 @"<cmmn:applicabilityRule id=\"open\"/></cmmn:planningTable>"
		 @"<cmmn:sentry id=\"afterReview\"><cmmn:planItemOnPart sourceRef=\"PI_review\">"
		 @"<cmmn:standardEvent>complete</cmmn:standardEvent></cmmn:planItemOnPart></cmmn:sentry>")
		                                            error:&error];
	XCTAssertEqual([cases count], (NSUInteger)1, @"%@", error);
	WFCaseDefinition *definition = [cases firstObject];
	XCTAssertEqualObjects(definition.caseFileItems, (@{ @"CFI_claim": @"claim", @"CFI_photo": @"photo" }));

	WFCasePlanItem *go = [definition planItemWithId:@"PI_go"];
	XCTAssertEqual(go.kind, WFCasePlanItemKindEventListener);
	XCTAssertEqualObjects(go.activityType, @"userEventListener");
	XCTAssertNil(go.timer);
	WFCasePlanItem *late = [definition planItemWithId:@"PI_late"];
	XCTAssertEqualObjects(late.activityType, @"timerEventListener");
	XCTAssertEqual(late.timer.kind, WFTimerKindDuration);
	XCTAssertEqualObjects(late.timerStart.sourceRef, @"PI_review");
	XCTAssertEqualObjects(late.timerStart.standardEvent, @"start");

	WFCaseOnPart *photo = [[[[definition planItemWithId:@"PI_review"] entryCriteria] firstObject] onParts].firstObject;
	XCTAssertTrue(photo.isCaseFileItemPart);
	XCTAssertEqualObjects(photo.sourceRef, @"CFI_photo");
	XCTAssertEqualObjects(photo.standardEvent, @"replace");
	XCTAssertEqualObjects(photo.variableName, @"photo");
	XCTAssertEqualObjects(photo.variableEvent, @"update");

	XCTAssertEqualObjects([definition.planModel.children valueForKey:@"planItemId"],
		(@[ @"PI_go", @"PI_late", @"PI_review" ]), @"discretionary items are no stage's children");
	WFCasePlanItem *note = [definition planItemWithId:@"DI_note"];
	XCTAssertEqualObjects(definition.planModel.discretionaryItems, @[ note ]);
	XCTAssertTrue(note.isDiscretionary);
	XCTAssertEqual(note.parent, definition.planModel);
	XCTAssertEqualObjects([note.applicabilityRules valueForKey:@"ruleId"], @[ @"open" ], @"its table's rules");
	XCTAssertNil([[note.applicabilityRules firstObject] condition], @"without a condition, it holds");
	XCTAssertEqual([note.entryCriteria count], (NSUInteger)1);

	WFCasePlanItem *expert = [definition planItemWithId:@"DI_expert"];
	XCTAssertEqualObjects([[definition planItemWithId:@"PI_review"] discretionaryItems], @[ expert ]);
	XCTAssertEqual(expert.parent, definition.planModel, @"planned into the human task's stage");
	XCTAssertEqual(expert.kind, WFCasePlanItemKindHumanTask);
	XCTAssertNotNil(expert.work, @"a human task does its work as a user task");
	WFCaseRule *big = [expert.applicabilityRules firstObject];
	XCTAssertEqualObjects(big.ruleId, @"big");
	XCTAssertEqualObjects(big.name, @"Big");
	XCTAssertNotNil(big.condition);
}

/* What the engine does not run is refused as the document is read, with
 * a message that says what. */
- (void)testRefusesWhatTheEngineDoesNotRun
{
	NSString *task = @"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\"/>";
	NSArray *cases = @[
		@[ (@"<cmmn:planItem id=\"PI_l\" definitionRef=\"l\"><cmmn:itemControl><cmmn:requiredRule/></cmmn:itemControl>"
		      @"</cmmn:planItem><cmmn:userEventListener id=\"l\"/>"), @"an event listener has no item control" ],
		@[ (@"<cmmn:planItem id=\"PI_l\" definitionRef=\"l\"><cmmn:entryCriterion sentryRef=\"s\"/></cmmn:planItem>"
		      @"<cmmn:sentry id=\"s\"><cmmn:ifPart><cmmn:condition>${true}</cmmn:condition></cmmn:ifPart></cmmn:sentry>"
		      @"<cmmn:eventListener id=\"l\"/>"), @"an event listener has no entry or exit criteria" ],
		@[ @"<cmmn:planItem id=\"PI_l\" definitionRef=\"l\"/><cmmn:userEventListener id=\"l\" authorizedRoleRefs=\"r\"/>",
		   @"no case roles" ],
		@[ @"<cmmn:planItem id=\"PI_l\" definitionRef=\"l\"/><cmmn:timerEventListener id=\"l\"/>",
		   @"needs a timerExpression" ],
		@[ (@"<cmmn:planItem id=\"PI_l\" definitionRef=\"l\"/><cmmn:timerEventListener id=\"l\">"
		      @"<cmmn:timerExpression>R3/PT1H</cmmn:timerExpression></cmmn:timerEventListener>"), @"it has no cycle" ],
		@[ (@"<cmmn:planItem id=\"PI_l\" definitionRef=\"l\"/><cmmn:timerEventListener id=\"l\">"
		      @"<cmmn:timerExpression>soon</cmmn:timerExpression></cmmn:timerEventListener>"), @"not an ISO-8601 duration" ],
		@[ (@"<cmmn:planItem id=\"PI_l\" definitionRef=\"l\"/><cmmn:timerEventListener id=\"l\">"
		      @"<cmmn:timerExpression>PT1H</cmmn:timerExpression><cmmn:planItemStartTrigger sourceRef=\"nobody\">"
		      @"<cmmn:standardEvent>start</cmmn:standardEvent></cmmn:planItemStartTrigger></cmmn:timerEventListener>"),
		   @"PI_l: sourceRef nobody is no plan item" ],
		@[ (@"<cmmn:planningTable id=\"pt\"><cmmn:discretionaryItem id=\"DI_m\" definitionRef=\"m\"/></cmmn:planningTable>"
		      @"<cmmn:milestone id=\"m\"/>"), @"a discretionary item is a task or a stage" ],
		@[ (@"<cmmn:planningTable id=\"pt\"><cmmn:discretionaryItem id=\"DI_t\" definitionRef=\"t\" "
		      @"applicabilityRuleRefs=\"nothing\"/></cmmn:planningTable><cmmn:task id=\"t\"/>"),
		   @"names no applicability rule" ],
		@[ (@"<cmmn:planningTable id=\"pt\" authorizedRoleRefs=\"r\"/>"), @"no case roles" ],
		@[ @"<cmmn:planItem id=\"PI_x\" definitionRef=\"nothing\"/>", @"names no plan item definition" ],
		@[ [task stringByAppendingString:@"<cmmn:humanTask id=\"t\" performerRef=\"r\"/>"], @"performerRef" ],
		@[ [task stringByAppendingString:@"<cmmn:humanTask id=\"t\" camunda:formKey=\"f\"/>"], @"formKey" ],
		@[ [task stringByAppendingString:@"<cmmn:humanTask id=\"t\"><cmmn:extensionElements>"
		      @"<camunda:taskListener event=\"create\"/></cmmn:extensionElements></cmmn:humanTask>"], @"taskListener" ],
		@[ [task stringByAppendingString:@"<cmmn:processTask id=\"t\"/>"], @"needs processRef" ],
		@[ [task stringByAppendingString:@"<cmmn:processTask id=\"t\" processRef=\"p\"><cmmn:extensionElements>"
		      @"<camunda:in source=\"a\" target=\"b\" local=\"true\"/></cmmn:extensionElements></cmmn:processTask>"],
		   @"local" ],
		@[ [task stringByAppendingString:@"<cmmn:processTask id=\"t\" processRef=\"p\"><cmmn:parameterMapping/>"
		      @"</cmmn:processTask>"], @"parameterMapping" ],
		@[ [task stringByAppendingString:@"<cmmn:caseTask id=\"t\" caseRef=\"c\" camunda:caseBinding=\"versionTag\"/>"],
		   @"caseBinding" ],
		@[ [task stringByAppendingString:@"<cmmn:decisionTask id=\"t\" decisionRef=\"d\"><cmmn:extensionElements>"
		      @"<camunda:in source=\"a\" target=\"b\"/></cmmn:extensionElements></cmmn:decisionTask>"], @"no camunda:in" ],
		@[ (@"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\"><cmmn:entryCriterion sentryRef=\"s\"/></cmmn:planItem>"
		      @"<cmmn:sentry id=\"s\"><cmmn:planItemOnPart sourceRef=\"nobody\"><cmmn:standardEvent>complete"
		      @"</cmmn:standardEvent></cmmn:planItemOnPart></cmmn:sentry><cmmn:task id=\"t\"/>"), @"no plan item of the case" ],
		@[ (@"<cmmn:planItem id=\"PI_m\" definitionRef=\"m\"/><cmmn:planItem id=\"PI_t\" definitionRef=\"t\">"
		      @"<cmmn:entryCriterion sentryRef=\"s\"/></cmmn:planItem><cmmn:sentry id=\"s\"><cmmn:planItemOnPart "
		      @"sourceRef=\"PI_m\"><cmmn:standardEvent>complete</cmmn:standardEvent></cmmn:planItemOnPart></cmmn:sentry>"
		      @"<cmmn:milestone id=\"m\"/><cmmn:task id=\"t\"/>"), @"a milestone has no standard event complete" ],
		@[ (@"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\"><cmmn:entryCriterion sentryRef=\"s\"/></cmmn:planItem>"
		      @"<cmmn:sentry id=\"s\"><cmmn:caseFileItemOnPart sourceRef=\"f\"/></cmmn:sentry><cmmn:task id=\"t\"/>"),
		   @"no case file item of the case" ],
		@[ (@"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\"><cmmn:entryCriterion sentryRef=\"s\"/></cmmn:planItem>"
		      @"<cmmn:sentry id=\"s\"/><cmmn:task id=\"t\"/>"), @"needs an on part or an if part" ],
		@[ (@"<cmmn:planItem id=\"PI_m\" definitionRef=\"m\"><cmmn:exitCriterion sentryRef=\"s\"/></cmmn:planItem>"
		      @"<cmmn:sentry id=\"s\"><cmmn:ifPart><cmmn:condition>${true}</cmmn:condition></cmmn:ifPart></cmmn:sentry>"
		      @"<cmmn:milestone id=\"m\"/>"), @"a milestone has no exit criteria" ],
		@[ (@"<cmmn:planItem id=\"PI_a\" definitionRef=\"s1\"/><cmmn:planItem id=\"PI_b\" definitionRef=\"s1\"/>"
		      @"<cmmn:stage id=\"s1\"/>"), @"the definition of two plan items" ],
		@[ (@"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\"><cmmn:itemControl><cmmn:repetitionRule "
		      @"camunda:repeatOnStandardEvent=\"start\"/></cmmn:itemControl></cmmn:planItem><cmmn:task id=\"t\"/>"),
		   @"repeatOnStandardEvent start" ],
		@[ (@"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\"><cmmn:itemControl><cmmn:requiredRule>"
		      @"<cmmn:condition language=\"http://www.w3.org/1999/XPath\">a</cmmn:condition></cmmn:requiredRule>"
		      @"</cmmn:itemControl></cmmn:planItem><cmmn:task id=\"t\"/>"), @"XPath" ],
		@[ @"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\" entryCriteriaRefs=\"s\"/><cmmn:task id=\"t\"/>",
		   @"CMMN 1.0" ],
	];
	for (NSArray *c in cases) {
		NSError *error = nil;
		XCTAssertNil([WFCmmnReader casesFromXMLString:WFCmmnDocument(@"", [c objectAtIndex:0]) error:&error],
			@"%@ was accepted", [c objectAtIndex:1]);
		XCTAssertEqual([error code], (NSInteger)WFErrorInvalidCmmn, @"%@", error);
		XCTAssertTrue([[error localizedDescription] rangeOfString:[c objectAtIndex:1]].location != NSNotFound,
			@"%@: %@", [c objectAtIndex:1], error);
	}

	NSError *error = nil;
	XCTAssertNil([WFCmmnReader casesFromXMLString:@"<definitions xmlns=\"http://www.omg.org/spec/BPMN/20100524/MODEL\"/>"
	                                        error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"not a CMMN 1.1 document"].location != NSNotFound,
		@"%@", error);
	XCTAssertNil([WFCmmnReader casesFromXMLString:
		@"<cmmn:definitions xmlns:cmmn=\"http://www.omg.org/spec/CMMN/20151109/MODEL\" id=\"d\"/>" error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"defines no case"].location != NSNotFound, @"%@", error);
	XCTAssertNil([WFCmmnReader casesFromXMLString:
		@"<cmmn:definitions xmlns:cmmn=\"http://www.omg.org/spec/CMMN/20151109/MODEL\" id=\"d\">"
		 @"<cmmn:case id=\"c\"><cmmn:input id=\"i\"/><cmmn:casePlanModel id=\"p\"/></cmmn:case></cmmn:definitions>"
		                                        error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"case parameters"].location != NSNotFound, @"%@", error);

	/* A case file item's children and references are no variable's. */
	NSString *onFile = @"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\"><cmmn:entryCriterion sentryRef=\"s\"/></cmmn:planItem>"
		@"<cmmn:sentry id=\"s\"><cmmn:caseFileItemOnPart sourceRef=\"CFI_a\"><cmmn:standardEvent>addChild"
		@"</cmmn:standardEvent></cmmn:caseFileItemOnPart></cmmn:sentry><cmmn:task id=\"t\"/>";
	XCTAssertNil([WFCmmnReader casesFromXMLString:WFCmmnDocumentWithFile(@"<cmmn:caseFileItem id=\"CFI_a\" name=\"a\"/>",
	                                                                      onFile) error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"addChild is not supported"].location != NSNotFound,
		@"%@", error);
	XCTAssertNil([WFCmmnReader casesFromXMLString:WFCmmnDocumentWithFile(
		@"<cmmn:caseFileItem id=\"CFI_a\" name=\"a\"/><cmmn:caseFileItem id=\"CFI_b\" name=\"a\"/>",
		@"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\"/><cmmn:task id=\"t\"/>") error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"another case file item is named a"].location != NSNotFound,
		@"%@", error);
}

@end
