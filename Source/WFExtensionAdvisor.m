#import "WFExtensionAdvisor.h"
#import "WFBpmn.h"
#import "WFTypes.h"

/* The camunda: attributes the reader uses, on whichever element. */
static NSSet *
WFUsedAttributes(void)
{
	static NSSet *names = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		names = [NSSet setWithArray:@[
			@"asyncAfter", @"asyncBefore", @"exclusive",
			@"jobPriority", @"taskPriority", @"historyTimeToLive", @"versionTag",
			@"candidateStarterUsers", @"candidateStarterGroups", @"initiator",
			@"assignee", @"candidateUsers", @"candidateGroups", @"dueDate", @"followUpDate", @"priority",
			@"formKey", @"formRef", @"formHandlerClass",
			@"class", @"delegateExpression", @"expression", @"resultVariable", @"type", @"topic",
			@"calledElementBinding", @"calledElementVersion", @"calledElementVersionTag",
			@"calledElementTenantId", @"variableMappingClass", @"variableMappingDelegateExpression",
			@"caseRef", @"caseBinding", @"caseVersion", @"caseTenantId",
			@"decisionRef", @"decisionRefBinding", @"decisionRefVersion", @"decisionRefVersionTag",
			@"decisionRefTenantId", @"mapDecisionResult",
			@"collection", @"elementVariable",
			@"errorCodeVariable", @"escalationCodeVariable",
			@"variableName", @"variableEvents" ]];
	});
	return names;
}

/* The modelling tool's own, which say nothing about running. */
static NSSet *
WFToolAttributes(void)
{
	static NSSet *names = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		names = [NSSet setWithArray:@[ @"modelerTemplate", @"modelerTemplateVersion", @"diagramRelationId" ]];
	});
	return names;
}

/* The camunda: extension elements the reader reads, directly in an
 * element's extensionElements; what is inside them the reader reads, or
 * refuses, with them. camunda:in and camunda:out only on a call
 * activity. */
static NSSet *
WFReadExtensions(void)
{
	static NSSet *names = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		names = [NSSet setWithArray:@[ @"inputOutput", @"failedJobRetryTimeCycle", @"formData",
			@"executionListener", @"taskListener", @"field", @"in", @"out" ]];
	});
	return names;
}

@implementation WFExtensionAdvisor

+ (void)say:(NSString *)elementId text:(NSString *)text into:(NSMutableArray *)advice
{
	NSMutableDictionary *info = [NSMutableDictionary dictionary];
	[info setObject:elementId != nil ? [NSString stringWithFormat:@"%@: %@", elementId, text] : text
	         forKey:NSLocalizedDescriptionKey];
	if (elementId != nil) {
		[info setObject:elementId forKey:WFErrorElementIdKey];
	}
	[advice addObject:[NSError errorWithDomain:WFErrorDomain code:WFErrorInvalidDefinition userInfo:info]];
}

+ (void)advise:(NSXMLElement *)element owner:(NSString *)owner into:(NSMutableArray *)advice
{
	NSString *elementId = [[element attributeForName:@"id"] stringValue] ?: owner;
	for (NSXMLNode *attribute in [element attributes]) {
		if (![[attribute URI] isEqualToString:WFCamundaNamespace]) {
			continue;
		}
		NSString *name = [attribute localName];
		if ([WFUsedAttributes() containsObject:name] || [WFToolAttributes() containsObject:name]
		    || ([name isEqualToString:@"isStartableInTasklist"] && ![[attribute stringValue] isEqualToString:@"false"])) {
			continue;
		}
		[self say:elementId text:[NSString stringWithFormat:@"camunda:%@ is not used by the engine and has no effect",
			name] into:advice];
	}
	for (NSXMLNode *node in [element children]) {
		if ([node kind] != NSXMLElementKind || ![[node URI] isEqualToString:WFBpmnNamespace]) {
			continue;
		}
		NSXMLElement *child = (NSXMLElement *)node;
		if ([[child localName] isEqualToString:@"extensionElements"]) {
			for (NSXMLNode *extension in [child children]) {
				if ([extension kind] != NSXMLElementKind || ![[extension URI] isEqualToString:WFCamundaNamespace]) {
					continue;
				}
				NSString *name = [extension localName];
				BOOL mapping = [name isEqualToString:@"in"] || [name isEqualToString:@"out"];
				if ([WFReadExtensions() containsObject:name]
				    && (!mapping || [[element localName] isEqualToString:@"callActivity"])) {
					continue;
				}
				[self say:elementId text:[NSString stringWithFormat:
					@"camunda:%@ is not read by the engine and has no effect", name] into:advice];
			}
			continue;
		}
		[self advise:child owner:elementId into:advice];
	}
}

+ (NSArray<NSError *> *)adviceOnData:(NSData *)data
{
	NSXMLDocument *document = [[NSXMLDocument alloc] initWithData:data options:0 error:NULL];
	NSMutableArray *advice = [NSMutableArray array];
	NSXMLElement *root = [document rootElement];
	if (root != nil) {
		[self advise:root owner:nil into:advice];
	}
	return advice;
}

@end
