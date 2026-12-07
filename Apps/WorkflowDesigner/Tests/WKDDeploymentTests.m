#import <XCTest/XCTest.h>
#import "WKDDeployment.h"
#import "WKDModel.h"
#import "WKDXML.h"
#import "WKDFixtures.h"

@interface WKDDeploymentTests : XCTestCase
@end

@implementation WKDDeploymentTests
{
	NSURL *_directory;
}

- (void)setUp
{
	[super setUp];
	_directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
		[[NSProcessInfo processInfo] globallyUniqueString]] isDirectory:YES];
	[[NSFileManager defaultManager] createDirectoryAtURL:_directory withIntermediateDirectories:YES attributes:nil
	                                               error:NULL];
}

- (WKDDeployment *)deploymentOf:(NSXMLDocument *)document in:(NSURL *)directory edited:(NSDictionary *)edited
{
	return [[WKDDeployment alloc] initWithModel:[WKDModel modelOfDocument:document] directory:directory edited:edited];
}

- (void)tearDown
{
	[[NSFileManager defaultManager] removeItemAtURL:_directory error:NULL];
	[super tearDown];
}

/* The modeller file with forms: one embedded twice, and a key the
 * application resolves, which is not the deployment's business. */
- (NSXMLDocument *)documentWithForms
{
	NSXMLDocument *document = WKDParse(WKDModellerFile);
	NSXMLElement *process = WKDChild([document rootElement], WKDBpmnNamespace, @"process");
	NSDictionary *keys = @{ @"start": @"embedded:deployment:order.xhtml", @"review": @"embedded:deployment:review.xhtml",
	                        @"pack": @"app:packing" };
	for (NSXMLElement *element in WKDDescendants(process, WKDBpmnNamespace, nil)) {
		NSString *key = [keys objectForKey:WKDAttribute(element, @"id") ?: @""];
		if (key != nil) {
			WKDSetQualifiedAttribute(document, element, WKDCamundaNamespace, @"formKey", key);
		}
	}
	return document;
}

- (void)testTheFormsAProcessEmbeds
{
	XCTAssertEqualObjects([self deploymentOf:[self documentWithForms] in:nil edited:nil].embeddedForms, (@[ @"order.xhtml", @"review.xhtml" ]));
	XCTAssertEqualObjects([self deploymentOf:WKDParse(WKDModellerFile) in:nil edited:nil].embeddedForms, @[]);
}

- (void)testTheProcessGoesWithItsForms
{
	[@"<order/>" writeToURL:[_directory URLByAppendingPathComponent:@"order.xhtml"] atomically:YES
	              encoding:NSUTF8StringEncoding error:NULL];
	[@"<review/>" writeToURL:[_directory URLByAppendingPathComponent:@"review.xhtml"] atomically:YES
	               encoding:NSUTF8StringEncoding error:NULL];
	NSArray *missing = nil;
	NSDictionary *resources = [[self deploymentOf:[self documentWithForms] in:_directory edited:nil]
		resourcesNamed:@"order.bpmn" missing:&missing];
	XCTAssertEqualObjects([[resources allKeys] sortedArrayUsingSelector:@selector(compare:)],
	                      (@[ @"order.bpmn", @"order.xhtml", @"review.xhtml" ]));
	XCTAssertEqualObjects([resources objectForKey:@"review.xhtml"], @"<review/>");
	XCTAssertTrue([[resources objectForKey:@"order.bpmn"] rangeOfString:@"embedded:deployment:order.xhtml"].location
	              != NSNotFound);
	XCTAssertEqualObjects(missing, @[]);

	/* A form open in the form editor goes as it is there, saved or not. */
	resources = [[self deploymentOf:[self documentWithForms] in:_directory
	                                   edited:@{ @"review.xhtml": @"<review>edited</review>" }]
		resourcesNamed:@"order.bpmn" missing:&missing];
	XCTAssertEqualObjects([resources objectForKey:@"review.xhtml"], @"<review>edited</review>");
	XCTAssertEqualObjects([resources objectForKey:@"order.xhtml"], @"<order/>");
	resources = [[self deploymentOf:[self documentWithForms] in:nil
	                                   edited:@{ @"order.xhtml": @"<order/>", @"review.xhtml": @"<review/>" }]
		resourcesNamed:@"order.bpmn" missing:&missing];
	XCTAssertNotNil(resources, @"all open: no directory needed");
}

/* The DMN files beside that define its business rule tasks' decisions:
 * not other files', nor a decision an expression names. */
- (void)testTheProcessGoesWithItsDecisions
{
	NSXMLDocument *document = WKDParse(WKDModellerFile);
	NSXMLElement *process = WKDChild([document rootElement], WKDBpmnNamespace, @"process");
	NSXMLElement *rules = WKDNewElement(document, WKDBpmnNamespace, @"businessRuleTask");
	WKDSetAttribute(rules, @"id", @"rules");
	WKDSetQualifiedAttribute(document, rules, WKDCamundaNamespace, @"decisionRef", @"dish");
	[process addChild:rules];
	NSXMLElement *dynamic = WKDNewElement(document, WKDBpmnNamespace, @"businessRuleTask");
	WKDSetAttribute(dynamic, @"id", @"dynamic");
	WKDSetQualifiedAttribute(document, dynamic, WKDCamundaNamespace, @"decisionRef", @"${which}");
	[process addChild:dynamic];
	NSArray *refs = @[ @"dish" ];
	XCTAssertEqualObjects([self deploymentOf:document in:nil edited:nil].decisionKeys, refs);

	[WKDDecisionsFile writeToURL:[_directory URLByAppendingPathComponent:@"dishes.dmn"] atomically:YES
	                    encoding:NSUTF8StringEncoding error:NULL];
	NSString *other = [WKDDecisionsFile stringByReplacingOccurrencesOfString:@"\"dish\"" withString:@"\"plate\""];
	[other writeToURL:[_directory URLByAppendingPathComponent:@"other.dmn"] atomically:YES
	         encoding:NSUTF8StringEncoding error:NULL];
	XCTAssertEqualObjects([[self deploymentOf:document in:_directory edited:nil] fileDefiningDecision:@"dish"], @"dishes.dmn");
	XCTAssertNil([[self deploymentOf:document in:_directory edited:nil] fileDefiningDecision:@"dessert"]);
	NSDictionary *resources = [[self deploymentOf:document in:_directory edited:nil] resourcesNamed:@"order.bpmn" missing:NULL];
	NSArray *names = @[ @"dishes.dmn", @"order.bpmn" ];
	XCTAssertEqualObjects([[resources allKeys] sortedArrayUsingSelector:@selector(compare:)], names);
	/* As the decision editor has it, saved or not. */
	resources = [[self deploymentOf:document in:_directory edited:@{ @"dishes.dmn": WKDDecisionsFile }]
		resourcesNamed:@"order.bpmn" missing:NULL];
	XCTAssertEqualObjects([resources objectForKey:@"dishes.dmn"], WKDDecisionsFile);
	[[NSFileManager defaultManager] removeItemAtURL:[_directory URLByAppendingPathComponent:@"dishes.dmn"] error:NULL];
	resources = [[self deploymentOf:document in:_directory edited:nil] resourcesNamed:@"order.bpmn" missing:NULL];
	XCTAssertNotNil(resources, @"a decision deployed on its own is not missing");
	XCTAssertNil([resources objectForKey:@"other.dmn"]);
}

- (void)testAMissingFormStopsTheDeployment
{
	[@"<order/>" writeToURL:[_directory URLByAppendingPathComponent:@"order.xhtml"] atomically:YES
	              encoding:NSUTF8StringEncoding error:NULL];
	NSArray *missing = nil;
	XCTAssertNil([[self deploymentOf:[self documentWithForms] in:_directory edited:nil] resourcesNamed:@"order.bpmn" missing:&missing]);
	XCTAssertEqualObjects(missing, @[ @"review.xhtml" ]);
	XCTAssertNil([[self deploymentOf:[self documentWithForms] in:nil edited:nil] resourcesNamed:@"order.bpmn" missing:&missing],
	             @"a document never saved has nowhere to find them");
	XCTAssertEqual([missing count], (NSUInteger)2);
	XCTAssertNotNil([[self deploymentOf:WKDParse(WKDModellerFile) in:nil edited:nil] resourcesNamed:@"order.bpmn" missing:&missing],
	                @"one without forms needs no directory");
}

/* A form to start from: the fields, as the engine makes their form. */
- (void)testAFormIsMadeFromItsFields
{
	NSXMLDocument *document = WKDParse(WKDModellerFile);
	NSXMLElement *extensions = WKDEnsureChild(document, WKDElementWithId(document, @"review"), WKDBpmnNamespace,
	                                          @"extensionElements");
	NSXMLElement *data = WKDNewElement(document, WKDCamundaNamespace, @"formData");
	NSXMLElement *field = WKDNewElement(document, WKDCamundaNamespace, @"formField");
	WKDSetAttribute(field, @"id", @"amount");
	WKDSetAttribute(field, @"label", @"Amount");
	WKDSetAttribute(field, @"type", @"long");
	NSXMLElement *validation = WKDNewElement(document, WKDCamundaNamespace, @"validation");
	NSXMLElement *required = WKDNewElement(document, WKDCamundaNamespace, @"constraint");
	WKDSetAttribute(required, @"name", @"required");
	[validation addChild:required];
	[field addChild:validation];
	[data addChild:field];
	[extensions addChild:data];
	XCTAssertNil([[WKDModel modelOfDocument:document] nodeWithId:@"review"].embeddedForm);
	NSError *error = nil;
	NSXMLDocument *form = [[self deploymentOf:document in:nil edited:nil] formGeneratedFor:@"review" error:&error];
	XCTAssertNotNil(form, @"%@", error);
	NSString *text = [form XMLString];
	XCTAssertTrue([text rangeOfString:@"<amount"].location != NSNotFound, @"the instance: %@", text);
	XCTAssertTrue([text rangeOfString:@"required"].location != NSNotFound, @"the bind: %@", text);
	XCTAssertTrue([text rangeOfString:@"Amount"].location != NSNotFound, @"the control's label: %@", text);
	NSXMLElement *review = WKDElementWithId(document, @"review");
	WKDSetQualifiedAttribute(document, review, WKDCamundaNamespace, @"formKey", @"embedded:deployment:review.xhtml");
	XCTAssertEqualObjects([[WKDModel modelOfDocument:document] nodeWithId:@"review"].embeddedForm, @"review.xhtml");
	WKDSetQualifiedAttribute(document, review, WKDCamundaNamespace, @"formKey", @"app:review");
	XCTAssertNil([[WKDModel modelOfDocument:document] nodeWithId:@"review"].embeddedForm, @"a key the application resolves");
}

/* A node's form and decision are kept beside the process: made when there
 * is no file yet, the one there when there is. */
- (void)testFilesAreMadeForAFormAndADecision
{
	NSXMLDocument *document = WKDParse(WKDModellerFile);
	WKDDeployment *deployment = [self deploymentOf:document in:_directory edited:nil];
	NSError *error = nil;
	NSURL *form = [deployment formFileOf:[deployment.model nodeWithId:@"review"] error:&error];
	XCTAssertEqualObjects([form lastPathComponent], @"review.xhtml", @"%@", error);
	XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:[form path]]);
	NSXMLElement *process = WKDChild([document rootElement], WKDBpmnNamespace, @"process");
	NSXMLElement *rules = WKDNewElement(document, WKDBpmnNamespace, @"businessRuleTask");
	WKDSetAttribute(rules, @"id", @"rules");
	WKDSetAttribute(rules, @"name", @"Choose a dish");
	[process addChild:rules];
	deployment = [self deploymentOf:document in:_directory edited:nil];
	NSURL *decision = [deployment decisionFileOf:[deployment.model nodeWithId:@"rules"] key:@"dish" error:&error];
	XCTAssertEqualObjects([decision lastPathComponent], @"dish.dmn", @"%@", error);
	XCTAssertEqualObjects([deployment fileDefiningDecision:@"dish"], @"dish.dmn");
	NSString *text = [NSString stringWithContentsOfURL:decision encoding:NSUTF8StringEncoding error:NULL];
	XCTAssertTrue([text rangeOfString:@"Choose a dish"].location != NSNotFound, @"named as the task: %@", text);
	[WKDDecisionsFile writeToURL:[_directory URLByAppendingPathComponent:@"dishes.dmn"] atomically:YES
	                    encoding:NSUTF8StringEncoding error:NULL];
	[[NSFileManager defaultManager] removeItemAtURL:decision error:NULL];
	decision = [deployment decisionFileOf:[deployment.model nodeWithId:@"rules"] key:@"dish" error:&error];
	XCTAssertEqualObjects([decision lastPathComponent], @"dishes.dmn", @"the file that defines it");
}

@end
