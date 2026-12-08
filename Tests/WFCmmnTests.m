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

/* Case roles: who may plan a discretionary item -- each of its tables'
 * roles and its own -- or make a user event listener occur, and whose
 * holders a human task's performerRef makes its candidates. */
- (void)testReadsCaseRoles
{
	NSError *error = nil;
	NSString *xml =
		@"<cmmn:definitions xmlns:cmmn=\"http://www.omg.org/spec/CMMN/20151109/MODEL\" "
		 @"xmlns:camunda=\"http://camunda.org/schema/1.0/cmmn\" id=\"d\" targetNamespace=\"t\">"
		 @"<cmmn:case id=\"claim\"><cmmn:casePlanModel id=\"plan\">"
		 @"<cmmn:planItem id=\"PI_go\" definitionRef=\"go\"/>"
		 @"<cmmn:planItem id=\"PI_check\" definitionRef=\"check\"/>"
		 @"<cmmn:planningTable id=\"pt\" authorizedRoleRefs=\"R_clerk R_head\">"
		 @"<cmmn:discretionaryItem id=\"DI_note\" definitionRef=\"note\" authorizedRoleRefs=\"R_head\"/>"
		 @"<cmmn:discretionaryItem id=\"DI_call\" definitionRef=\"call\"/></cmmn:planningTable>"
		 @"<cmmn:userEventListener id=\"go\" authorizedRoleRefs=\"R_head\"/>"
		 @"<cmmn:humanTask id=\"check\" performerRef=\"R_clerk\" camunda:candidateGroups=\"audit\"/>"
		 @"<cmmn:task id=\"note\"/><cmmn:task id=\"call\"/>"
		 @"</cmmn:casePlanModel><cmmn:caseRoles id=\"roles\"><cmmn:role id=\"R_clerk\" name=\"clerk\"/>"
		 @"<cmmn:role id=\"R_head\" name=\"dept:head\"/></cmmn:caseRoles></cmmn:case></cmmn:definitions>";
	WFCaseDefinition *definition = [[WFCmmnReader casesFromXMLString:xml error:&error] firstObject];
	XCTAssertNotNil(definition, @"%@", error);
	XCTAssertEqualObjects(definition.roles, (@{ @"R_clerk": @"clerk", @"R_head": @"dept:head" }));
	WFIdentity *clerk = [WFIdentity identityWithUserId:@"ann" groups:@[ @"clerk" ] claims:nil];
	WFIdentity *head = [WFIdentity identityWithUserId:@"bob" groups:nil claims:@{ @"dept": @"head" }];
	WFIdentity *nobody = [WFIdentity identityWithUserId:@"cy" groups:@[ @"audit" ] claims:nil];
	WFCasePlanItem *note = [definition planItemWithId:@"DI_note"];
	WFCasePlanItem *call = [definition planItemWithId:@"DI_call"];
	WFCasePlanItem *go = [definition planItemWithId:@"PI_go"];
	XCTAssertEqualObjects(note.authorizedRoles, @[ @"dept:head" ]);
	XCTAssertEqualObjects(call.authorizedRoles, @[], @"only its table's");
	XCTAssertFalse([note isAuthorizedFor:clerk], @"the table's role, but not its own");
	XCTAssertTrue([note isAuthorizedFor:head]);
	XCTAssertTrue([call isAuthorizedFor:clerk]);
	XCTAssertFalse([call isAuthorizedFor:nobody]);
	XCTAssertTrue([call isAuthorizedFor:nil], @"a trusted caller");
	XCTAssertTrue([go isAuthorizedFor:head]);
	XCTAssertFalse([go isAuthorizedFor:clerk]);
	WFCasePlanItem *check = [definition planItemWithId:@"PI_check"];
	XCTAssertEqualObjects(check.performer, @"clerk");
	XCTAssertTrue([[[(WFTask *)check.work candidateGroups] expressionString] rangeOfString:@"clerk"].location
		!= NSNotFound, @"its holders are candidates: %@", [[(WFTask *)check.work candidateGroups] expressionString]);
}

/* A discretionary plan fragment: its plan items and sentries read as the
 * stage's, there once it is planned. A timer event listener's cycle. */
- (void)testReadsPlanFragmentsAndCycles
{
	WFCaseDefinition *definition = [self read:@"" body:
		@"<cmmn:planItem id=\"PI_tick\" definitionRef=\"tick\"/>"
		 @"<cmmn:planningTable id=\"pt\"><cmmn:discretionaryItem id=\"DI_audit\" definitionRef=\"audit\"/>"
		 @"</cmmn:planningTable>"
		 @"<cmmn:planFragment id=\"audit\" name=\"Audit\">"
		 @"<cmmn:planItem id=\"PI_collect\" definitionRef=\"collect\"/>"
		 @"<cmmn:planItem id=\"PI_sign\" definitionRef=\"sign\"><cmmn:entryCriterion sentryRef=\"collected\"/>"
		 @"</cmmn:planItem><cmmn:sentry id=\"collected\"><cmmn:planItemOnPart sourceRef=\"PI_collect\">"
		 @"<cmmn:standardEvent>complete</cmmn:standardEvent></cmmn:planItemOnPart></cmmn:sentry></cmmn:planFragment>"
		 @"<cmmn:task id=\"collect\"/><cmmn:humanTask id=\"sign\" camunda:assignee=\"ann\"/>"
		 @"<cmmn:timerEventListener id=\"tick\"><cmmn:timerExpression>R3/PT1H</cmmn:timerExpression>"
		 @"</cmmn:timerEventListener>"];
	WFCasePlanItem *audit = [definition planItemWithId:@"DI_audit"];
	XCTAssertEqual(audit.kind, WFCasePlanItemKindPlanFragment);
	XCTAssertEqualObjects(audit.name, @"Audit");
	XCTAssertTrue(audit.isDiscretionary);
	XCTAssertEqualObjects([audit.children valueForKey:@"planItemId"], (@[ @"PI_collect", @"PI_sign" ]));
	XCTAssertEqual([[audit.children lastObject] parent], definition.planModel, @"planned into the stage");
	XCTAssertEqual([[[audit.children lastObject] entryCriteria] count], (NSUInteger)1);
	XCTAssertNotNil([[audit.children lastObject] work]);
	XCTAssertEqualObjects([definition.planModel.discretionaryItems valueForKey:@"planItemId"], @[ @"DI_audit" ]);
	XCTAssertEqualObjects([definition.planModel.children valueForKey:@"planItemId"], @[ @"PI_tick" ]);
	XCTAssertEqual([definition planItemWithId:@"PI_tick"].timer.kind, WFTimerKindCycle);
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
		   @"PI_l: authorizedRoleRefs r names no role of the case" ],
		@[ @"<cmmn:planItem id=\"PI_l\" definitionRef=\"l\"/><cmmn:timerEventListener id=\"l\"/>",
		   @"needs a timerExpression" ],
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
		@[ (@"<cmmn:planningTable id=\"pt\" authorizedRoleRefs=\"r\"/>"), @"pt: authorizedRoleRefs r names no role" ],
		@[ (@"<cmmn:planItem id=\"PI_f\" definitionRef=\"f\"/><cmmn:planFragment id=\"f\">"
		      @"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\"/></cmmn:planFragment><cmmn:task id=\"t\"/>"),
		   @"a plan fragment is planned, as a discretionary item" ],
		@[ (@"<cmmn:planningTable id=\"pt\"><cmmn:discretionaryItem id=\"DI_f\" definitionRef=\"f\"/>"
		      @"</cmmn:planningTable><cmmn:planFragment id=\"f\"/>"), @"plan fragment f has no plan items" ],
		@[ (@"<cmmn:planningTable id=\"pt\"><cmmn:discretionaryItem id=\"DI_f\" definitionRef=\"f\">"
		      @"<cmmn:entryCriterion sentryRef=\"s\"/></cmmn:discretionaryItem></cmmn:planningTable>"
		      @"<cmmn:sentry id=\"s\"><cmmn:ifPart><cmmn:condition>${true}</cmmn:condition></cmmn:ifPart></cmmn:sentry>"
		      @"<cmmn:planFragment id=\"f\"><cmmn:planItem id=\"PI_t\" definitionRef=\"t\"/></cmmn:planFragment>"
		      @"<cmmn:task id=\"t\"/>"), @"a plan fragment has no entryCriterion" ],
		@[ @"<cmmn:planItem id=\"PI_x\" definitionRef=\"nothing\"/>", @"names no plan item definition" ],
		@[ [task stringByAppendingString:@"<cmmn:humanTask id=\"t\" performerRef=\"r\"/>"],
		   @"PI_t: performerRef r names no role of the case" ],
		@[ [task stringByAppendingString:@"<cmmn:humanTask id=\"t\" camunda:formRef=\"f\"/>"], @"formRef" ],
		@[ [task stringByAppendingString:@"<cmmn:humanTask id=\"t\"><cmmn:extensionElements>"
		      @"<camunda:taskListener event=\"create\"/></cmmn:extensionElements></cmmn:humanTask>"],
		   @"PI_t: a camunda:taskListener needs camunda:class or camunda:delegateExpression" ],
		@[ [task stringByAppendingString:@"<cmmn:humanTask id=\"t\"><cmmn:extensionElements>"
		      @"<camunda:taskListener event=\"timeout\" camunda:class=\"X\"/></cmmn:extensionElements></cmmn:humanTask>"],
		   @"camunda:taskListener event \"timeout\" is not supported" ],
		@[ [task stringByAppendingString:@"<cmmn:task id=\"t\"><cmmn:extensionElements>"
		      @"<camunda:taskListener event=\"create\" camunda:class=\"X\"/></cmmn:extensionElements></cmmn:task>"],
		   @"a camunda:taskListener is on a human task" ],
		@[ [task stringByAppendingString:@"<cmmn:task id=\"t\"><cmmn:extensionElements>"
		      @"<camunda:caseExecutionListener event=\"suspend\" camunda:class=\"X\"/></cmmn:extensionElements></cmmn:task>"],
		   @"camunda:caseExecutionListener event \"suspend\" is not supported" ],
		@[ [task stringByAppendingString:@"<cmmn:task id=\"t\"><cmmn:extensionElements>"
		      @"<camunda:caseExecutionListener event=\"close\" camunda:class=\"X\"/></cmmn:extensionElements></cmmn:task>"],
		   @"only the case plan model is closed" ],
		@[ [task stringByAppendingString:@"<cmmn:task id=\"t\"><cmmn:extensionElements>"
		      @"<camunda:variableListener event=\"create\"><camunda:script scriptFormat=\"js\">x</camunda:script>"
		      @"</camunda:variableListener></cmmn:extensionElements></cmmn:task>"], @"runs a script" ],
		@[ [task stringByAppendingString:@"<cmmn:processTask id=\"t\"/>"], @"needs processRef" ],
		@[ [task stringByAppendingString:@"<cmmn:processTask id=\"t\" processRef=\"p\"><cmmn:extensionElements>"
		      @"<camunda:in source=\"a\" target=\"b\" local=\"true\"/></cmmn:extensionElements></cmmn:processTask>"],
		   @"local" ],
		@[ [task stringByAppendingString:@"<cmmn:processTask id=\"t\" processRef=\"p\"><cmmn:parameterMapping/>"
		      @"</cmmn:processTask>"], @"a parameterMapping goes from one of the task's inputs or to one of its outputs" ],
		@[ [task stringByAppendingString:@"<cmmn:decisionTask id=\"t\" decisionRef=\"d\"><cmmn:output id=\"o\" name=\"o\"/>"
		      @"<cmmn:parameterMapping sourceRef=\"x\" targetRef=\"o\"/></cmmn:decisionTask>"],
		   @"a decisionTask has no outputs to map" ],
		@[ [task stringByAppendingString:@"<cmmn:processTask id=\"t\" processRefExpression=\"x\" processRef=\"p\">"
		      @"<cmmn:processRefExpression>${p}</cmmn:processRefExpression></cmmn:processTask>"],
		   @"processRef or processRefExpression, not both" ],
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
		 @"<cmmn:case id=\"c\"><cmmn:input id=\"i\" name=\"a\" bindingRef=\"x\"/><cmmn:casePlanModel id=\"p\"/>"
		 @"</cmmn:case></cmmn:definitions>"
		                                        error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"c: input parameter a: bindingRef x is no case file item"].location
		!= NSNotFound, @"%@", error);

	/* A case file item's child events need children, its reference
	 * events references. */
	NSString *onFile = @"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\"><cmmn:entryCriterion sentryRef=\"s\"/></cmmn:planItem>"
		@"<cmmn:sentry id=\"s\"><cmmn:caseFileItemOnPart sourceRef=\"CFI_a\"><cmmn:standardEvent>%@"
		@"</cmmn:standardEvent></cmmn:caseFileItemOnPart></cmmn:sentry><cmmn:task id=\"t\"/>";
	NSDictionary *fileRefusals = @{ @"addChild": @"case file item CFI_a has no children, so no addChild",
		@"removeReference": @"case file item CFI_a references no other (targetRefs), so no removeReference",
		@"rename": @"a case file item has no standard event rename" };
	for (NSString *event in fileRefusals) {
		XCTAssertNil([WFCmmnReader casesFromXMLString:WFCmmnDocumentWithFile(@"<cmmn:caseFileItem id=\"CFI_a\" name=\"a\"/>",
		                                                                      [NSString stringWithFormat:onFile, event])
		                                        error:&error]);
		XCTAssertTrue([[error localizedDescription] rangeOfString:[fileRefusals objectForKey:event]].location
			!= NSNotFound, @"%@", error);
	}
	XCTAssertNil([WFCmmnReader casesFromXMLString:WFCmmnDocumentWithFile(
		@"<cmmn:caseFileItem id=\"CFI_a\" name=\"a\" targetRefs=\"CFI_x\"/>",
		@"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\"/><cmmn:task id=\"t\"/>") error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"CFI_a: targetRefs CFI_x is no case file item"].location
		!= NSNotFound, @"%@", error);
	XCTAssertNil([WFCmmnReader casesFromXMLString:WFCmmnDocumentWithFile(
		@"<cmmn:caseFileItem id=\"CFI_a\" name=\"a\"/><cmmn:caseFileItem id=\"CFI_b\" name=\"a\"/>",
		@"<cmmn:planItem id=\"PI_t\" definitionRef=\"t\"/><cmmn:task id=\"t\"/>") error:&error]);
	XCTAssertTrue([[error localizedDescription] rangeOfString:@"another case file item is named a"].location != NSNotFound,
		@"%@", error);
}

@end
