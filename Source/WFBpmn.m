#import "WFBpmn.h"
#import "WFDeployment+Internal.h"
#import "WFFlowElements.h"
#import "WFCondition.h"
#import "WFDuration.h"
#import "WFTimers.h"
#import "WFFeelInternal.h"
#include <math.h>

NSString * const WFBpmnNamespace =
	@"http://www.omg.org/spec/BPMN/20100524/MODEL";
NSString * const WFBpmnDINamespace =
	@"http://www.omg.org/spec/BPMN/20100524/DI";
NSString * const WFBpmnDCNamespace =
	@"http://www.omg.org/spec/DD/20100524/DC";
NSString * const WFBpmnDINodesNamespace =
	@"http://www.omg.org/spec/DD/20100524/DI";
NSString * const WFCamundaNamespace =
	@"http://camunda.org/schema/1.0/bpmn";
NSString * const WFBpmnExtensionNamespace =
	@"https://workflowkit.local/bpmn";
NSString * const WFFeelLanguage =
	@"https://www.omg.org/spec/DMN/20191111/FEEL/";

static NSString * const WFXPathLanguage = @"http://www.w3.org/1999/XPath";

static NSError *
WFBpmnError(NSString *format, ...)
{
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	return [NSError errorWithDomain:WFErrorDomain
	                           code:WFErrorInvalidBpmn
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}

/* An XML id for a name that may contain anything. */
static NSString *
WFXMLId(NSString *prefix, NSString *name)
{
	NSMutableString *id = [NSMutableString stringWithString:prefix];
	NSCharacterSet *ok = [NSCharacterSet characterSetWithCharactersInString:
		@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-."];
	for (NSUInteger i = 0; i < [name length]; i++) {
		unichar c = [name characterAtIndex:i];
		if (![ok characterIsMember:c]) {
			c = '_';
		}
		[id appendFormat:@"%C", c];
	}
	return id;
}

static NSString *
WFNumber(double value)
{
	if (value == floor(value) && fabs(value) < 1e15) {
		return [NSString stringWithFormat:@"%lld", (long long)value];
	}
	return [NSString stringWithFormat:@"%.3f", value];
}

/* A whole number, possibly negative, and nothing else. */
static BOOL
WFParseWhole(NSString *text, long long *value)
{
	NSScanner *scanner = [NSScanner scannerWithString:
		[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
	return [scanner scanLongLong:value] && [scanner isAtEnd];
}

#pragma mark - Writer

static NSString * const WFXSINamespace = @"http://www.w3.org/2001/XMLSchema-instance";

/* An element by its qualified name -- bpmn:task, camunda:in, dc:Bounds --
 * whose prefix the document's root declares. (A URI of its own would have
 * gnustep-base declare the namespace again on every element.) */
static NSXMLElement *
WFElement(NSString *qualifiedName)
{
	return [NSXMLElement elementWithName:qualifiedName];
}

/* Sets the attribute, unless there is no value to give it; a prefixed
 * name's prefix is one the root declares. */
static void
WFSet(NSXMLElement *element, NSString *name, NSString *value)
{
	if (value == nil || [value length] == 0) {
		return;
	}
	[element addAttribute:[NSXMLNode attributeWithName:name stringValue:value]];
}

/* The literal a form field's default value is written as. */
static WFAttributeKind
WFFormAttributeKind(WFFormFieldType type)
{
	switch (type) {
	case WFFormFieldTypeLong:
		return WFAttributeKindNumber;
	case WFFormFieldTypeDate:
		return WFAttributeKindDate;
	default:
		return WFAttributeKindString;
	}
}

/* <bpmn:name xsi:type="bpmn:tFormalExpression">text</bpmn:name>: an
 * expression as BPMN holds one. */
static NSXMLElement *
WFFormalExpression(NSString *qualifiedName, NSString *text)
{
	NSXMLElement *element = WFElement(qualifiedName);
	WFSet(element, @"xsi:type", @"bpmn:tFormalExpression");
	[element setStringValue:text];
	return element;
}

@interface WFBpmnWriteContext : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *messages;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *errors;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *signals;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *escalations;
/* The data stores nodes read or write, by name, as the ids of their
 * references in the process. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *dataStores;
/* Event definitions of the definitions' own: the none and one
 * behaviors' events. */
@property (nonatomic, strong) NSMutableArray<NSXMLElement *> *eventDefinitions;
/* The diagram's plane, which shapes and edges go into as their elements
 * are written. */
@property (nonatomic, strong) NSXMLElement *plane;
@end

@implementation WFBpmnWriteContext
@end

/* The expression Camunda models write to pass the business key on. */
static NSString * const WFBusinessKeyExpression = @"#{execution.processBusinessKey}";

@implementation WFBpmnWriter

/* The id of the top-level element a name or code is written as, made the
 * first time it is asked for. */
+ (NSString *)idFor:(NSString *)name
             prefix:(NSString *)prefix
                 in:(NSMutableDictionary<NSString *, NSString *> *)ids
{
	NSString *id = [ids objectForKey:name];
	if (id == nil) {
		id = WFXMLId(prefix, name);
		[ids setObject:id forKey:name];
	}
	return id;
}

/* The reference to the data store, for a node that reads or writes it. */
+ (NSString *)idForDataStore:(NSString *)name in:(WFBpmnWriteContext *)context
{
	NSString *id = [context.dataStores objectForKey:name];
	if (id == nil) {
		id = WFXMLId(@"DataStoreReference_", name);
		[context.dataStores setObject:id forKey:name];
	}
	return id;
}

+ (NSXMLDocument *)documentFromDefinition:(WFProcessDefinition *)definition
                                    error:(NSError **)error
{
	if (definition == nil) {
		if (error != NULL) {
			*error = WFBpmnError(@"no definition to export");
		}
		return nil;
	}
	WFBpmnWriteContext *context = [[WFBpmnWriteContext alloc] init];
	context.messages = [NSMutableDictionary dictionary];
	context.errors = [NSMutableDictionary dictionary];
	context.signals = [NSMutableDictionary dictionary];
	context.escalations = [NSMutableDictionary dictionary];
	context.dataStores = [NSMutableDictionary dictionary];
	context.eventDefinitions = [NSMutableArray array];
	context.plane = WFElement(@"bpmndi:BPMNPlane");
	WFSet(context.plane, @"id", WFXMLId(@"Plane_", definition.processId));
	WFSet(context.plane, @"bpmnElement", definition.processId);

	NSXMLElement *process = WFElement(@"bpmn:process");
	WFSet(process, @"id", definition.processId);
	if (![definition.name isEqualToString:definition.processId]) {
		WFSet(process, @"name", definition.name);
	}
	WFSet(process, @"isExecutable", @"true");
	WFSet(process, @"camunda:taskPriority", [definition.defaultTaskPriority stringValue]);
	WFSet(process, @"camunda:historyTimeToLive", [definition.historyTimeToLive stringValue]);
	WFSet(process, @"camunda:versionTag", definition.versionTag);
	WFSet(process, @"camunda:candidateStarterUsers", [definition.candidateStarterUsers componentsJoinedByString:@","]);
	WFSet(process, @"camunda:candidateStarterGroups", [definition.candidateStarterGroups componentsJoinedByString:@","]);
	if ([definition.executionListeners count] > 0) {
		NSXMLElement *extensions = WFElement(@"bpmn:extensionElements");
		for (WFListener *listener in definition.executionListeners) {
			[extensions addChild:[self listener:listener named:@"camunda:executionListener"]];
		}
		[process addChild:extensions];
	}
	if (![self appendScope:definition to:process context:context error:error]) {
		return nil;
	}
	NSArray *storeNames = [[context.dataStores allKeys] sortedArrayUsingSelector:@selector(compare:)];
	for (NSString *name in storeNames) {
		NSXMLElement *reference = WFElement(@"bpmn:dataStoreReference");
		WFSet(reference, @"id", [context.dataStores objectForKey:name]);
		WFSet(reference, @"dataStoreRef", WFXMLId(@"DataStore_", name));
		[process addChild:reference];
	}

	NSXMLElement *root = WFElement(@"bpmn:definitions");
	NSDictionary *prefixes = @{ @"bpmn": WFBpmnNamespace, @"bpmndi": WFBpmnDINamespace,
		@"dc": WFBpmnDCNamespace, @"di": WFBpmnDINodesNamespace, @"camunda": WFCamundaNamespace,
		@"wf": WFBpmnExtensionNamespace, @"xsi": WFXSINamespace };
	for (NSString *prefix in @[ @"bpmn", @"bpmndi", @"dc", @"di", @"camunda", @"wf", @"xsi" ]) {
		[root addNamespace:[NSXMLNode namespaceWithName:prefix stringValue:[prefixes objectForKey:prefix]]];
	}
	WFSet(root, @"id", WFXMLId(@"Definitions_", definition.processId));
	WFSet(root, @"targetNamespace", WFBpmnExtensionNamespace);
	WFSet(root, @"expressionLanguage", WFFeelLanguage);
	WFSet(root, @"exporter", @"WorkflowKit");
	/* What events refer to, sorted so the same definition writes the same
	 * document. */
	NSArray *references = @[
		@[ @"bpmn:message", context.messages, @"name" ],
		@[ @"bpmn:signal", context.signals, @"name" ],
		@[ @"bpmn:error", context.errors, @"errorCode" ],
		@[ @"bpmn:escalation", context.escalations, @"escalationCode" ],
	];
	for (NSString *name in storeNames) {
		NSXMLElement *store = WFElement(@"bpmn:dataStore");
		WFSet(store, @"id", WFXMLId(@"DataStore_", name));
		WFSet(store, @"name", name);
		[root addChild:store];
	}
	for (NSArray *kind in references) {
		NSDictionary *ids = [kind objectAtIndex:1];
		for (NSString *name in [[ids allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
			NSXMLElement *element = WFElement([kind objectAtIndex:0]);
			WFSet(element, @"id", [ids objectForKey:name]);
			WFSet(element, @"name", name);
			if (![[kind objectAtIndex:2] isEqualToString:@"name"]) {
				WFSet(element, [kind objectAtIndex:2], name);
			}
			[root addChild:element];
		}
	}
	for (NSXMLElement *eventDefinition in context.eventDefinitions) {
		[root addChild:eventDefinition];
	}
	[root addChild:process];
	if ([context.plane childCount] > 0) {
		NSXMLElement *diagram = WFElement(@"bpmndi:BPMNDiagram");
		WFSet(diagram, @"id", WFXMLId(@"Diagram_", definition.processId));
		[diagram addChild:context.plane];
		[root addChild:diagram];
	}

	NSXMLDocument *document = [[NSXMLDocument alloc] initWithRootElement:root];
	[document setVersion:@"1.0"];
	[document setCharacterEncoding:@"UTF-8"];
	return document;
}

+ (NSString *)XMLStringFromDefinition:(WFProcessDefinition *)definition
                                error:(NSError **)error
{
	NSXMLDocument *document = [self documentFromDefinition:definition error:error];
	return [document XMLStringWithOptions:NSXMLNodePrettyPrint | NSXMLNodeCompactEmptyElement];
}

+ (BOOL)appendScope:(WFProcessDefinition *)scope
                 to:(NSXMLElement *)parent
            context:(WFBpmnWriteContext *)context
              error:(NSError **)error
{
	for (NSString *variable in scope.dataObjects) {
		NSXMLElement *object = WFElement(@"bpmn:dataObject");
		WFSet(object, @"id", WFXMLId(@"DataObject_", variable));
		WFSet(object, @"name", variable);
		[parent addChild:object];
	}
	NSArray *nodeIds = [[scope.nodes allKeys] sortedArrayUsingSelector:@selector(compare:)];
	for (NSString *nodeId in nodeIds) {
		if (![self appendNode:[scope nodeWithId:nodeId] to:parent context:context error:error]) {
			return NO;
		}
	}
	for (NSString *flowId in scope.flowOrder) {
		if (![self appendFlow:[scope flowWithId:flowId] scope:scope to:parent context:context error:error]) {
			return NO;
		}
	}
	/* A compensation boundary event reaches its handler through an
	 * association, not a flow. */
	for (NSString *nodeId in nodeIds) {
		WFFlowNode *node = [scope nodeWithId:nodeId];
		NSString *handler = [node isKindOfClass:[WFEvent class]] ? [(WFEvent *)node compensationHandlerId] : nil;
		if (handler != nil) {
			NSXMLElement *association = WFElement(@"bpmn:association");
			WFSet(association, @"id", WFXMLId(@"Association_", nodeId));
			WFSet(association, @"associationDirection", @"One");
			WFSet(association, @"sourceRef", nodeId);
			WFSet(association, @"targetRef", handler);
			[parent addChild:association];
		}
	}
	return YES;
}

/* A catch's code: nil for one that catches any. */
static NSString *
WFCaughtCode(NSString *code)
{
	return code == nil || [code length] == 0 || [code isEqualToString:@"*"] ? nil : code;
}

+ (NSXMLElement *)eventDefinitionFor:(WFEvent *)event context:(WFBpmnWriteContext *)context
{
	NSXMLElement *definition = nil;
	switch (event.trigger) {
	case WFEventTriggerMessage:
		definition = WFElement(@"bpmn:messageEventDefinition");
		WFSet(definition, @"messageRef",
			[self idFor:event.messageName prefix:@"Message_" in:context.messages]);
		break;
	case WFEventTriggerError: {
		definition = WFElement(@"bpmn:errorEventDefinition");
		NSString *code = WFCaughtCode(event.errorRef);
		if (code != nil) {
			WFSet(definition, @"errorRef", [self idFor:code prefix:@"Error_" in:context.errors]);
		}
		WFSet(definition, @"camunda:errorCodeVariable", event.codeVariable);
		break;
	}
	case WFEventTriggerEscalation: {
		definition = WFElement(@"bpmn:escalationEventDefinition");
		NSString *code = WFCaughtCode(event.escalationCode);
		if (code != nil) {
			WFSet(definition, @"escalationRef", [self idFor:code prefix:@"Escalation_" in:context.escalations]);
		}
		WFSet(definition, @"camunda:escalationCodeVariable", event.codeVariable);
		break;
	}
	case WFEventTriggerCompensation:
		definition = WFElement(@"bpmn:compensateEventDefinition");
		WFSet(definition, @"activityRef", event.activityRef);
		WFSet(definition, @"waitForCompletion", event.waitsForCompletion ? nil : @"false");
		break;
	case WFEventTriggerSignal:
		definition = WFElement(@"bpmn:signalEventDefinition");
		WFSet(definition, @"signalRef", [self idFor:event.signalName prefix:@"Signal_" in:context.signals]);
		break;
	case WFEventTriggerTerminate:
		definition = WFElement(@"bpmn:terminateEventDefinition");
		break;
	case WFEventTriggerCancel:
		definition = WFElement(@"bpmn:cancelEventDefinition");
		break;
	case WFEventTriggerTimer: {
		/* A literal as ISO-8601 text, which any modeler reads; a computed
		 * timer as its FEEL. */
		definition = WFElement(@"bpmn:timerEventDefinition");
		NSArray *tags = @[ @"bpmn:timeDate", @"bpmn:timeDuration", @"bpmn:timeCycle" ];
		NSString *text = WFTimerText(event.timer) ?: [event.timer.expression expressionString];
		[definition addChild:WFFormalExpression([tags objectAtIndex:(NSUInteger)event.timer.kind], text)];
		break;
	}
	case WFEventTriggerLink:
		definition = WFElement(@"bpmn:linkEventDefinition");
		WFSet(definition, @"name", event.linkName);
		break;
	case WFEventTriggerConditional: {
		WFEventCondition *condition = event.condition;
		definition = WFElement(@"bpmn:conditionalEventDefinition");
		WFSet(definition, @"camunda:variableName", condition.variableName);
		if ([condition.variableEvents count] > 0) {
			WFSet(definition, @"camunda:variableEvents", [condition.variableEvents componentsJoinedByString:@", "]);
		}
		[definition addChild:WFFormalExpression(@"bpmn:condition", [condition.expression expressionString])];
		break;
	}
	case WFEventTriggerNone:
	case WFEventTriggerMultiple:
		break;
	}
	return definition;
}

+ (NSXMLElement *)loopFor:(WFMultiInstance *)loop activity:(NSString *)elementId context:(WFBpmnWriteContext *)context
{
	if ([loop isKindOfClass:[WFStandardLoop class]]) {
		WFStandardLoop *standard = (WFStandardLoop *)loop;
		NSXMLElement *element = WFElement(@"bpmn:standardLoopCharacteristics");
		if (standard.isTestBefore) {
			WFSet(element, @"testBefore", @"true");
		}
		WFSet(element, @"loopMaximum", [standard.loopMaximum stringValue]);
		if (standard.loopCondition != nil) {
			[element addChild:WFFormalExpression(@"bpmn:loopCondition", [standard.loopCondition expressionString])];
		}
		return element;
	}
	NSXMLElement *element = WFElement(@"bpmn:multiInstanceLoopCharacteristics");
	if (loop.isSequential) {
		WFSet(element, @"isSequential", @"true");
	}
	WFSet(element, @"camunda:collection", [loop.collection expressionString]);
	WFSet(element, @"camunda:elementVariable", loop.elementVariable);
	if (loop.isAsyncBefore) {
		WFSet(element, @"camunda:asyncBefore", @"true");
	}
	if (loop.isAsyncAfter) {
		WFSet(element, @"camunda:asyncAfter", @"true");
	}
	if (!loop.isExclusive) {
		WFSet(element, @"camunda:exclusive", @"false");
	}
	if (loop.behavior != WFMultiInstanceBehaviorAll) {
		WFSet(element, @"behavior", [@[ @"All", @"None", @"One", @"Complex" ] objectAtIndex:(NSUInteger)loop.behavior]);
	}
	if (loop.behaviorEvent != nil) {
		NSXMLElement *definition = [self eventDefinitionFor:loop.behaviorEvent context:context];
		NSString *definitionId = WFXMLId(@"EventDefinition_", elementId);
		WFSet(definition, @"id", definitionId);
		[context.eventDefinitions addObject:definition];
		WFSet(element, loop.behavior == WFMultiInstanceBehaviorOne ? @"oneBehaviorEventRef" : @"noneBehaviorEventRef",
			definitionId);
	}
	if (loop.loopCardinality != nil) {
		[element addChild:WFFormalExpression(@"bpmn:loopCardinality", [loop.loopCardinality expressionString])];
	}
	/* In the schema's order: loopDataOutputRef, then outputDataItem. */
	if (loop.outputCollection != nil) {
		NSXMLElement *ref = WFElement(@"bpmn:loopDataOutputRef");
		[ref setStringValue:loop.outputCollection];
		[element addChild:ref];
		NSXMLElement *item = WFElement(@"bpmn:outputDataItem");
		WFSet(item, @"name", loop.outputElement);
		[element addChild:item];
	}
	NSUInteger i = 0;
	for (WFComplexBehavior *complex in loop.complexBehaviors) {
		NSXMLElement *definition = WFElement(@"bpmn:complexBehaviorDefinition");
		WFSet(definition, @"id", WFXMLId(@"ComplexBehavior_", [NSString stringWithFormat:@"%@_%lu", elementId,
			(unsigned long)i++]));
		[definition addChild:WFFormalExpression(@"bpmn:condition", [complex.condition expressionString])];
		/* Written as the throw event it is, then named for its place. */
		NSXMLElement *holder = WFElement(@"bpmn:holder");
		[self appendNode:complex.event to:holder context:context error:NULL];
		NSXMLElement *event = (NSXMLElement *)[holder childAtIndex:0];
		[event detach];
		[event setName:@"bpmn:event"];
		[event removeAttributeForName:@"id"];
		WFSet(event, @"id", WFXMLId(@"", complex.event.elementId));
		[definition addChild:event];
		[element addChild:definition];
	}
	if (loop.completionCondition != nil) {
		[element addChild:WFFormalExpression(@"bpmn:completionCondition",
			[loop.completionCondition expressionString])];
	}
	return element;
}

/* A parameter's value into the element: a list as camunda:list, a
 * context as camunda:map, text as itself, anything else as =FEEL. */
+ (void)value:(WFFeelNode *)node into:(NSXMLElement *)element
{
	if (node == nil) {
		return;
	}
	if (node.kind == WFFeelNodeList) {
		NSXMLElement *list = WFElement(@"camunda:list");
		for (WFFeelNode *item in node.children) {
			NSXMLElement *value = WFElement(@"camunda:value");
			[self value:item into:value];
			[list addChild:value];
		}
		[element addChild:list];
		return;
	}
	if (node.kind == WFFeelNodeContext) {
		NSXMLElement *map = WFElement(@"camunda:map");
		for (NSUInteger i = 0; i < [node.children count]; i++) {
			NSXMLElement *entry = WFElement(@"camunda:entry");
			WFSet(entry, @"key", [node.names objectAtIndex:i]);
			[self value:[node.children objectAtIndex:i] into:entry];
			[map addChild:entry];
		}
		[element addChild:map];
		return;
	}
	if (node.kind == WFFeelNodeLiteral && [node.value isKindOfClass:[NSString class]]) {
		[element setStringValue:node.value];
		return;
	}
	[element setStringValue:[@"=" stringByAppendingString:[node description]]];
}

+ (NSXMLElement *)parameter:(WFParameter *)parameter named:(NSString *)name
{
	NSXMLElement *element = WFElement(name);
	WFSet(element, @"name", parameter.name);
	[self value:[parameter.expression root] into:element];
	return element;
}

+ (NSXMLElement *)mapping:(WFVariableMapping *)mapping named:(NSString *)name
{
	NSXMLElement *element = WFElement(name);
	if (mapping.isAllVariables) {
		WFSet(element, @"variables", @"all");
	} else if (mapping.isBusinessKey) {
		WFSet(element, @"businessKey", WFBusinessKeyExpression);
	} else if (mapping.sourceExpression != nil) {
		WFSet(element, @"sourceExpression", [@"=" stringByAppendingString:[mapping.sourceExpression expressionString]]);
		WFSet(element, @"target", mapping.target);
	} else {
		WFSet(element, @"source", mapping.source);
		WFSet(element, @"target", mapping.target);
	}
	if (mapping.isLocal) {
		WFSet(element, @"local", @"true");
	}
	return element;
}

/* camunda:class or camunda:delegateExpression, as attributes. */
+ (NSArray *)attributesOf:(WFDelegateReference *)delegate
{
	return delegate.className != nil ? @[ @[ @"camunda:class", delegate.className ] ]
		: @[ @[ @"camunda:delegateExpression", [NSString stringWithFormat:@"${%@}", delegate.delegateName] ] ];
}

/* A delegate's fields: literal text as camunda:string, anything else as
 * camunda:expression holding =FEEL. */
+ (void)appendFieldsOf:(WFDelegateReference *)delegate to:(NSXMLElement *)container
{
	for (WFParameter *field in delegate.fields) {
		NSXMLElement *element = WFElement(@"camunda:field");
		WFSet(element, @"name", field.name);
		WFFeelNode *root = [field.expression root];
		NSXMLElement *value = nil;
		if (root.kind == WFFeelNodeLiteral && [root.value isKindOfClass:[NSString class]]) {
			value = WFElement(@"camunda:string");
			[value setStringValue:root.value];
		} else {
			value = WFElement(@"camunda:expression");
			[value setStringValue:[@"=" stringByAppendingString:[field.expression expressionString]]];
		}
		[element addChild:value];
		[container addChild:element];
	}
}

/* camunda:formData: the fields, each with its values, constraints and
 * properties. */
+ (NSXMLElement *)formData:(WFFormDefinition *)form
{
	NSXMLElement *data = WFElement(@"camunda:formData");
	WFSet(data, @"businessKey", form.businessKeyFieldId);
	for (WFFormField *field in form.fields) {
		NSXMLElement *element = WFElement(@"camunda:formField");
		WFSet(element, @"id", field.fieldId);
		WFSet(element, @"label", field.label);
		WFSet(element, @"type", [WFFormField nameOfType:field.type]);
		if (field.defaultValue != nil) {
			WFSet(element, @"defaultValue", WFAttributeText(field.defaultValue, WFFormAttributeKind(field.type)));
		}
		if ([field.properties count] > 0) {
			NSXMLElement *properties = WFElement(@"camunda:properties");
			for (NSString *name in [[field.properties allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
				NSXMLElement *property = WFElement(@"camunda:property");
				WFSet(property, @"id", name);
				[property addAttribute:[NSXMLNode attributeWithName:@"value"
				                                        stringValue:[field.properties objectForKey:name]]];
				[properties addChild:property];
			}
			[element addChild:properties];
		}
		if ([field.constraints count] > 0) {
			NSXMLElement *validation = WFElement(@"camunda:validation");
			for (WFFormConstraint *constraint in field.constraints) {
				NSXMLElement *child = WFElement(@"camunda:constraint");
				WFSet(child, @"name", constraint.name);
				WFSet(child, @"config", constraint.configuration);
				[validation addChild:child];
			}
			[element addChild:validation];
		}
		for (WFFormFieldValue *value in field.values) {
			NSXMLElement *child = WFElement(@"camunda:value");
			WFSet(child, @"id", value.valueId);
			WFSet(child, @"name", value.name);
			[element addChild:child];
		}
		[data addChild:element];
	}
	return data;
}

+ (NSXMLElement *)listener:(WFListener *)listener named:(NSString *)name
{
	NSXMLElement *element = WFElement(name);
	WFSet(element, @"event", [WFListener nameOfEvent:listener.event]);
	for (NSArray *attribute in [self attributesOf:listener.delegate]) {
		WFSet(element, [attribute objectAtIndex:0], [attribute objectAtIndex:1]);
	}
	[self appendFieldsOf:listener.delegate to:element];
	return element;
}

+ (BOOL)appendNode:(WFFlowNode *)node
                to:(NSXMLElement *)parent
           context:(WFBpmnWriteContext *)context
             error:(NSError **)error
{
	NSString *tag = nil;
	/* Attributes in the order they are written. */
	NSMutableArray *attributes = [NSMutableArray array];
	NSMutableArray<NSXMLElement *> *eventDefinitions = [NSMutableArray array];
	WFProcessDefinition *scope = nil;

	if ([node isKindOfClass:[WFEvent class]]) {
		WFEvent *event = (WFEvent *)node;
		switch (event.kind) {
		case WFEventKindStart:
			tag = @"bpmn:startEvent";
			if (!event.isInterrupting) {
				[attributes addObject:@[ @"isInterrupting", @"false" ]];
			}
			break;
		case WFEventKindEnd: tag = @"bpmn:endEvent"; break;
		case WFEventKindIntermediateCatch: tag = @"bpmn:intermediateCatchEvent"; break;
		case WFEventKindIntermediateThrow: tag = @"bpmn:intermediateThrowEvent"; break;
		case WFEventKindBoundary:
			tag = @"bpmn:boundaryEvent";
			[attributes addObject:@[ @"attachedToRef", event.attachedToId ?: @"" ]];
			if (!event.isInterrupting) {
				[attributes addObject:@[ @"cancelActivity", @"false" ]];
			}
			break;
		}
		if (event.isParallelMultiple) {
			[attributes addObject:@[ @"parallelMultiple", @"true" ]];
		}
		for (WFEvent *part in event.trigger == WFEventTriggerMultiple ? event.parts : @[ event ]) {
			NSXMLElement *definition = [self eventDefinitionFor:part context:context];
			if (definition != nil) {
				[eventDefinitions addObject:definition];
			}
		}
	} else if ([node isKindOfClass:[WFTask class]]) {
		WFTask *task = (WFTask *)node;
		if (task.kind == WFTaskKindUser) {
			tag = @"bpmn:userTask";
			NSArray *assignment = @[
				@[ @"camunda:assignee", task.assigneeExpression ?: [NSNull null], @(WFAttributeKindString) ],
				@[ @"camunda:candidateUsers", task.candidateUsers ?: [NSNull null], @(WFAttributeKindList) ],
				@[ @"camunda:candidateGroups", task.candidateGroups ?: [NSNull null], @(WFAttributeKindList) ],
				@[ @"camunda:dueDate", task.dueDate ?: [NSNull null], @(WFAttributeKindDate) ],
				@[ @"camunda:followUpDate", task.followUpDate ?: [NSNull null], @(WFAttributeKindDate) ],
				@[ @"camunda:priority", task.priority ?: [NSNull null], @(WFAttributeKindNumber) ],
			];
			for (NSArray *attribute in assignment) {
				id expression = [attribute objectAtIndex:1];
				if (expression != [NSNull null]) {
					[attributes addObject:@[ [attribute objectAtIndex:0],
						WFAttributeText(expression, (WFAttributeKind)[[attribute objectAtIndex:2] integerValue]) ]];
				}
			}
		} else if (task.kind == WFTaskKindBusinessRule
		           && (task.decisionRef != nil || task.decisionRefExpression != nil)) {
			tag = @"bpmn:businessRuleTask";
			[attributes addObject:@[ @"camunda:decisionRef", task.decisionRefExpression != nil
				? [@"=" stringByAppendingString:[task.decisionRefExpression expressionString]] : task.decisionRef ]];
			if (task.decisionBinding == WFCalledElementBindingDeployment) {
				[attributes addObject:@[ @"camunda:decisionRefBinding", @"deployment" ]];
			} else if (task.decisionBinding == WFCalledElementBindingVersion) {
				[attributes addObject:@[ @"camunda:decisionRefBinding", @"version" ]];
				[attributes addObject:@[ @"camunda:decisionRefVersion",
					[NSString stringWithFormat:@"%ld", (long)task.decisionVersion] ]];
			} else if (task.decisionBinding == WFCalledElementBindingVersionTag) {
				[attributes addObject:@[ @"camunda:decisionRefBinding", @"versionTag" ]];
				[attributes addObject:@[ @"camunda:decisionRefVersionTag", task.decisionVersionTag ?: @"" ]];
			}
			if (task.decisionRefTenantId != nil || task.decisionRefTenantIdExpression != nil) {
				[attributes addObject:@[ @"camunda:decisionRefTenantId", task.decisionRefTenantIdExpression != nil
					? [@"=" stringByAppendingString:[task.decisionRefTenantIdExpression expressionString]]
					: task.decisionRefTenantId ]];
			}
			if (task.resultVariable != nil) {
				[attributes addObject:@[ @"camunda:resultVariable", task.resultVariable ]];
			}
			NSArray *mappings = @[ @"resultList", @"singleEntry", @"singleResult", @"collectEntries" ];
			if (task.mapDecisionResult != WFDecisionResultMappingResultList) {
				[attributes addObject:@[ @"camunda:mapDecisionResult",
					[mappings objectAtIndex:(NSUInteger)task.mapDecisionResult] ]];
			}
		} else if (task.delegate != nil) {
			tag = task.kind == WFTaskKindService ? @"bpmn:serviceTask"
				: task.kind == WFTaskKindSend ? @"bpmn:sendTask" : @"bpmn:businessRuleTask";
			[attributes addObjectsFromArray:[self attributesOf:task.delegate]];
		} else if (task.kind == WFTaskKindService || task.kind == WFTaskKindSend
		           || task.kind == WFTaskKindBusinessRule) {
			tag = task.kind == WFTaskKindService ? @"bpmn:serviceTask"
				: task.kind == WFTaskKindSend ? @"bpmn:sendTask" : @"bpmn:businessRuleTask";
			[attributes addObject:@[ @"camunda:type", @"external" ]];
			[attributes addObject:@[ @"camunda:topic", task.actionKey ?: @"" ]];
		} else if (task.kind == WFTaskKindReceive) {
			tag = @"bpmn:receiveTask";
			[attributes addObject:@[ @"messageRef",
				[self idFor:task.messageName prefix:@"Message_" in:context.messages] ]];
			if (task.isInstantiate) {
				[attributes addObject:@[ @"instantiate", @"true" ]];
			}
		} else if (task.kind == WFTaskKindManual) {
			tag = @"bpmn:manualTask";
		} else if (task.kind == WFTaskKindNone) {
			tag = @"bpmn:task";
		} else {
			/* Camunda script tasks run script text; ours run an action by
			 * key, which only our own attribute can say. */
			tag = @"bpmn:scriptTask";
			[attributes addObject:@[ @"wf:action", task.actionKey ?: @"" ]];
		}
	} else if ([node isKindOfClass:[WFGateway class]]) {
		WFGateway *gateway = (WFGateway *)node;
		switch (gateway.kind) {
		case WFGatewayKindExclusive: tag = @"bpmn:exclusiveGateway"; break;
		case WFGatewayKindInclusive: tag = @"bpmn:inclusiveGateway"; break;
		case WFGatewayKindParallel: tag = @"bpmn:parallelGateway"; break;
		case WFGatewayKindEventBased: tag = @"bpmn:eventBasedGateway"; break;
		case WFGatewayKindComplex: tag = @"bpmn:complexGateway"; break;
		}
		[attributes addObject:@[ @"default", gateway.defaultFlowId ?: @"" ]];
	} else if ([node isKindOfClass:[WFCallActivity class]]) {
		WFCallActivity *call = (WFCallActivity *)node;
		tag = @"bpmn:callActivity";
		/* A case's attributes are Camunda's case ones. */
		NSString *prefix = call.callsCase ? @"camunda:case" : @"camunda:calledElement";
		[attributes addObject:@[ call.callsCase ? @"camunda:caseRef" : @"calledElement",
			call.calledElementExpression != nil
			? [@"=" stringByAppendingString:[call.calledElementExpression expressionString]]
			: call.calledElement ?: @"" ]];
		if (call.binding == WFCalledElementBindingDeployment) {
			[attributes addObject:@[ [prefix stringByAppendingString:@"Binding"], @"deployment" ]];
		} else if (call.binding == WFCalledElementBindingVersion) {
			[attributes addObject:@[ [prefix stringByAppendingString:@"Binding"], @"version" ]];
			[attributes addObject:@[ [prefix stringByAppendingString:@"Version"],
				[NSString stringWithFormat:@"%ld", (long)call.calledElementVersion] ]];
		} else if (call.binding == WFCalledElementBindingVersionTag) {
			[attributes addObject:@[ @"camunda:calledElementBinding", @"versionTag" ]];
			[attributes addObject:@[ @"camunda:calledElementVersionTag", call.calledElementVersionTag ?: @"" ]];
		}
		if (call.calledElementTenantId != nil || call.calledElementTenantIdExpression != nil) {
			[attributes addObject:@[ [prefix stringByAppendingString:@"TenantId"], call.calledElementTenantIdExpression != nil
				? [@"=" stringByAppendingString:[call.calledElementTenantIdExpression expressionString]]
				: call.calledElementTenantId ]];
		}
		if (call.variableMapping.className != nil) {
			[attributes addObject:@[ @"camunda:variableMappingClass", call.variableMapping.className ]];
		} else if (call.variableMapping != nil) {
			[attributes addObject:@[ @"camunda:variableMappingDelegateExpression",
				[NSString stringWithFormat:@"${%@}", call.variableMapping.delegateName] ]];
		}
	} else if ([node isKindOfClass:[WFSubProcess class]]) {
		WFSubProcess *sub = (WFSubProcess *)node;
		tag = sub.isTransaction ? @"bpmn:transaction" : sub.isAdHoc ? @"bpmn:adHocSubProcess" : @"bpmn:subProcess";
		if (sub.isTriggeredByEvent) {
			[attributes addObject:@[ @"triggeredByEvent", @"true" ]];
		}
		if (sub.isAdHoc && sub.isSequential) {
			[attributes addObject:@[ @"ordering", @"Sequential" ]];
		}
		if (sub.isAdHoc && !sub.cancelRemainingInstances) {
			[attributes addObject:@[ @"cancelRemainingInstances", @"false" ]];
		}
		/* Its flow elements go in after the wiring, which BPMN puts first. */
		scope = [(WFSubProcess *)node innerDefinition];
	} else {
		if (error != NULL) {
			*error = WFBpmnError(@"%@ cannot be written as BPMN", node.elementId);
		}
		return NO;
	}

	NSXMLElement *element = WFElement(tag);
	WFSet(element, @"id", node.elementId);
	if (node.name != nil && ![node.name isEqualToString:node.elementId]) {
		WFSet(element, @"name", node.name);
	}
	for (NSArray *attribute in attributes) {
		WFSet(element, [attribute objectAtIndex:0], [attribute objectAtIndex:1]);
	}
	if (node.isForCompensation) {
		WFSet(element, @"isForCompensation", @"true");
	}
	if (node.isAsyncBefore) {
		WFSet(element, @"camunda:asyncBefore", @"true");
	}
	if (node.isAsyncAfter) {
		WFSet(element, @"camunda:asyncAfter", @"true");
	}
	if (!node.isExclusive) {
		WFSet(element, @"camunda:exclusive", @"false");
	}
	WFSet(element, @"camunda:taskPriority", [node.taskPriority stringValue]);
	WFSet(element, @"camunda:formKey", node.form.formKey);
	WFSet(element, @"camunda:formHandlerClass", node.form.formHandlerName);

	/* BPMN puts extension elements, then incoming and outgoing, then an
	 * activity's loop characteristics or an event's definition, before
	 * everything else -- a subprocess's flow elements included. */
	NSXMLElement *extensions = WFElement(@"bpmn:extensionElements");
	if (node.retryTimeCycle != nil) {
		NSXMLElement *cycle = WFElement(@"camunda:failedJobRetryTimeCycle");
		[cycle setStringValue:node.retryTimeCycle];
		[extensions addChild:cycle];
	}
	if ([node.inputParameters count] > 0 || [node.outputParameters count] > 0) {
		NSXMLElement *inputOutput = WFElement(@"camunda:inputOutput");
		for (WFParameter *parameter in node.inputParameters) {
			[inputOutput addChild:[self parameter:parameter named:@"camunda:inputParameter"]];
		}
		for (WFParameter *parameter in node.outputParameters) {
			[inputOutput addChild:[self parameter:parameter named:@"camunda:outputParameter"]];
		}
		[extensions addChild:inputOutput];
	}
	if ([node.form.fields count] > 0) {
		[extensions addChild:[self formData:node.form]];
	}
	if ([node isKindOfClass:[WFTask class]]) {
		WFTask *task = (WFTask *)node;
		[self appendFieldsOf:task.delegate to:extensions];
		for (WFListener *listener in task.taskListeners) {
			[extensions addChild:[self listener:listener named:@"camunda:taskListener"]];
		}
	}
	for (WFListener *listener in node.executionListeners) {
		[extensions addChild:[self listener:listener named:@"camunda:executionListener"]];
	}
	if ([node isKindOfClass:[WFCallActivity class]]) {
		WFCallActivity *call = (WFCallActivity *)node;
		for (WFVariableMapping *mapping in call.inputs) {
			[extensions addChild:[self mapping:mapping named:@"camunda:in"]];
		}
		for (WFVariableMapping *mapping in call.outputs) {
			[extensions addChild:[self mapping:mapping named:@"camunda:out"]];
		}
	}
	if ([extensions childCount] > 0) {
		[element addChild:extensions];
	}
	for (NSString *flowId in node.incomingFlowIds) {
		NSXMLElement *incoming = WFElement(@"bpmn:incoming");
		[incoming setStringValue:flowId];
		[element addChild:incoming];
	}
	for (NSString *flowId in node.outgoingFlowIds) {
		NSXMLElement *outgoing = WFElement(@"bpmn:outgoing");
		[outgoing setStringValue:flowId];
		[element addChild:outgoing];
	}
	if (node.multiInstance != nil) {
		[element addChild:[self loopFor:node.multiInstance activity:node.elementId context:context]];
	}
	for (NSXMLElement *eventDefinition in eventDefinitions) {
		[element addChild:eventDefinition];
	}
	WFFeelExpression *activation = [node isKindOfClass:[WFGateway class]]
		? [(WFGateway *)node activationCondition] : nil;
	if (activation != nil) {
		[element addChild:WFFormalExpression(@"bpmn:activationCondition", [activation expressionString])];
	}
	/* The data stores it reads or writes, as associations that copy
	 * nothing: its parameters do the copying. */
	for (NSString *name in node.dataStores) {
		NSXMLElement *association = WFElement(@"bpmn:dataOutputAssociation");
		WFSet(association, @"id", WFXMLId(@"DataStoreAssociation_", [NSString stringWithFormat:@"%@_%@",
			node.elementId, name]));
		NSXMLElement *target = WFElement(@"bpmn:targetRef");
		[target setStringValue:[self idForDataStore:name in:context]];
		[association addChild:target];
		[element addChild:association];
	}
	[parent addChild:element];
	if (scope != nil && ![self appendScope:scope to:element context:context error:error]) {
		return NO;
	}
	WFFeelExpression *completion = [node isKindOfClass:[WFSubProcess class]]
		? [(WFSubProcess *)node completionCondition] : nil;
	if (completion != nil) {
		/* After its flow elements, as BPMN's schema has it. */
		[element addChild:WFFormalExpression(@"bpmn:completionCondition", [completion expressionString])];
	}

	if (node.boundsWidth > 0 || node.boundsHeight > 0) {
		NSXMLElement *shape = WFElement(@"bpmndi:BPMNShape");
		WFSet(shape, @"id", WFXMLId(@"Shape_", node.elementId));
		WFSet(shape, @"bpmnElement", node.elementId);
		if ([node isKindOfClass:[WFSubProcess class]]) {
			WFSet(shape, @"isExpanded", @"true");
		}
		NSXMLElement *bounds = WFElement(@"dc:Bounds");
		WFSet(bounds, @"x", WFNumber(node.boundsX));
		WFSet(bounds, @"y", WFNumber(node.boundsY));
		WFSet(bounds, @"width", WFNumber(node.boundsWidth));
		WFSet(bounds, @"height", WFNumber(node.boundsHeight));
		[shape addChild:bounds];
		[context.plane addChild:shape];
	}
	return YES;
}

+ (BOOL)appendFlow:(WFSequenceFlow *)flow
             scope:(WFProcessDefinition *)scope
                to:(NSXMLElement *)parent
           context:(WFBpmnWriteContext *)context
             error:(NSError **)error
{
	NSXMLElement *element = WFElement(@"bpmn:sequenceFlow");
	WFSet(element, @"id", flow.elementId);
	if (flow.name != nil && ![flow.name isEqualToString:flow.elementId]) {
		WFSet(element, @"name", flow.name);
	}
	WFSet(element, @"sourceRef", flow.sourceId);
	WFSet(element, @"targetRef", flow.targetId);
	if ([flow.listeners count] > 0) {
		NSXMLElement *extensions = WFElement(@"bpmn:extensionElements");
		for (WFListener *listener in flow.listeners) {
			[extensions addChild:[self listener:listener named:@"camunda:executionListener"]];
		}
		[element addChild:extensions];
	}
	id condition = flow.condition;
	if (condition != nil) {
		if (![condition conformsToProtocol:@protocol(WFCondition)]) {
			if (error != NULL) {
				*error = WFBpmnError(@"the condition on %@ cannot be written as BPMN", flow.elementId);
			}
			return NO;
		}
		[element addChild:WFFormalExpression(@"bpmn:conditionExpression", [condition expressionString])];
	}
	[parent addChild:element];

	/* The flow's own route, or else a straight edge between the shapes'
	 * centres: the diagram needs an edge to show the flow at all. */
	NSArray<NSValue *> *points = flow.waypoints;
	if ([points count] < 2) {
		WFFlowNode *source = [scope nodeWithId:flow.sourceId];
		WFFlowNode *target = [scope nodeWithId:flow.targetId];
		points = nil;
		if (source.boundsWidth > 0 && target.boundsWidth > 0) {
			points = @[
				[NSValue valueWithPoint:NSMakePoint(source.boundsX + source.boundsWidth / 2,
					source.boundsY + source.boundsHeight / 2)],
				[NSValue valueWithPoint:NSMakePoint(target.boundsX + target.boundsWidth / 2,
					target.boundsY + target.boundsHeight / 2)] ];
		}
	}
	if (points != nil) {
		NSXMLElement *edge = WFElement(@"bpmndi:BPMNEdge");
		WFSet(edge, @"id", WFXMLId(@"Edge_", flow.elementId));
		WFSet(edge, @"bpmnElement", flow.elementId);
		for (NSValue *point in points) {
			NSXMLElement *waypoint = WFElement(@"di:waypoint");
			WFSet(waypoint, @"x", WFNumber([point pointValue].x));
			WFSet(waypoint, @"y", WFNumber([point pointValue].y));
			[edge addChild:waypoint];
		}
		[context.plane addChild:edge];
	}
	return YES;
}

+ (BOOL)writeDefinition:(WFProcessDefinition *)definition
                  toURL:(NSURL *)url
                  error:(NSError **)error
{
	NSXMLDocument *document = [self documentFromDefinition:definition error:error];
	if (document == nil) {
		return NO;
	}
	return [[document XMLDataWithOptions:NSXMLNodePrettyPrint | NSXMLNodeCompactEmptyElement]
		writeToURL:url options:NSDataWritingAtomic
	                                                                 error:error];
}

@end

#pragma mark - Reader

/* The property bpmn-js gives an activity as the target of a data input
 * association it draws: it shows the data the activity reads, and copies
 * nothing. */
static NSString * const WFPlaceholderProperty = @"__targetRef_placeholder";

/* Children of a process or subprocess that are not flow elements of it. */
static NSSet *
WFIgnoredElements(void)
{
	static NSSet *names = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		names = [NSSet setWithObjects:@"documentation", @"extensionElements",
			@"laneSet", @"textAnnotation", @"association", @"group",
			@"dataObjectReference", @"dataStoreReference",
			@"ioSpecification", @"dataInputAssociation",
			@"dataOutputAssociation", @"incoming", @"outgoing",
			/* A subprocess's own loop, read with the subprocess. */
			@"multiInstanceLoopCharacteristics", @"standardLoopCharacteristics",
			/* An ad-hoc subprocess's, read with it. */
			@"completionCondition", nil];
	});
	return names;
}

@interface WFBpmnReadContext : NSObject
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *messages;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *errors;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *signals;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *escalations;
@property (nonatomic, strong) NSDictionary<NSString *, NSXMLElement *> *shapes;
/* Each flow's BPMNEdge, by the flow's id; and how many sequence flows
 * have each id, as an edge names one by its id. */
@property (nonatomic, strong) NSDictionary<NSString *, NSXMLElement *> *edges;
@property (nonatomic, strong) NSCountedSet<NSString *> *flowIds;
/* Every item-aware element by id -- data objects and references to them,
 * properties, data inputs and outputs -- as the variable it is; data
 * stores and references to them as the store's name. */
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *items;
/* Which of the items are data stores. */
@property (nonatomic, strong) NSSet<NSString *> *stores;
@property (nonatomic, copy) NSString *expressionLanguage;
@property (nonatomic, strong) NSError *error;
/* Every problem, the first the error, and the elements they are about:
 * not read, so what follows from their absence is not a problem too. */
@property (nonatomic, strong) NSMutableArray<NSError *> *problems;
@property (nonatomic, strong) NSMutableSet<NSString *> *unread;
/* Reading an event subprocess's own elements, whose start event may be an
 * error start. */
@property (nonatomic) BOOL inEventSubProcess;
/* Reading a transaction's own elements, where a cancel end event may be. */
@property (nonatomic) BOOL inTransaction;
/* Reading an embedded subprocess's own elements (a transaction's too),
 * where a compensation event subprocess may be. */
@property (nonatomic) BOOL inEmbeddedSubProcess;
@end

@implementation WFBpmnReadContext
@end

@implementation WFBpmnReader

+ (NSArray<NSXMLElement *> *)children:(NSXMLElement *)element
                                   of:(NSString *)namespace
{
	NSMutableArray *result = [NSMutableArray array];
	for (NSXMLNode *child in [element children]) {
		if ([child kind] == NSXMLElementKind
		    && [[child URI] isEqualToString:namespace]) {
			[result addObject:child];
		}
	}
	return result;
}

+ (NSXMLElement *)child:(NSXMLElement *)element named:(NSString *)name
{
	for (NSXMLElement *child in [self children:element of:WFBpmnNamespace]) {
		if ([[child localName] isEqualToString:name]) {
			return child;
		}
	}
	return nil;
}

+ (NSString *)attr:(NSString *)name of:(NSXMLElement *)element
{
	return [[element attributeForName:name] stringValue];
}

+ (NSString *)attr:(NSString *)name namespace:(NSString *)namespace of:(NSXMLElement *)element
{
	return [[element attributeForLocalName:name URI:namespace] stringValue];
}

+ (NSString *)trimmed:(NSString *)text
{
	return [text stringByTrimmingCharactersInSet:
		[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

+ (void)collectShapes:(NSXMLElement *)element into:(NSMutableDictionary *)shapes
                edges:(NSMutableDictionary *)edges
              flowIds:(NSCountedSet *)flowIds
{
	for (NSXMLNode *child in [element children]) {
		if ([child kind] != NSXMLElementKind) {
			continue;
		}
		NSXMLElement *e = (NSXMLElement *)child;
		if ([[e URI] isEqualToString:WFBpmnDINamespace]
		    && [[e localName] isEqualToString:@"BPMNShape"]) {
			NSString *ref = [self attr:@"bpmnElement" of:e];
			for (NSXMLElement *bounds in [self children:e of:WFBpmnDCNamespace]) {
				if (ref != nil && [[bounds localName] isEqualToString:@"Bounds"]) {
					[shapes setObject:bounds forKey:ref];
				}
			}
		}
		if ([[e URI] isEqualToString:WFBpmnDINamespace]
		    && [[e localName] isEqualToString:@"BPMNEdge"]) {
			NSString *ref = [self attr:@"bpmnElement" of:e];
			if (ref != nil) {
				[edges setObject:e forKey:ref];
			}
		}
		if ([[e URI] isEqualToString:WFBpmnNamespace]
		    && [[e localName] isEqualToString:@"sequenceFlow"]) {
			NSString *flowId = [self attr:@"id" of:e];
			if (flowId != nil) {
				[flowIds addObject:flowId];
			}
		}
		[self collectShapes:e into:shapes edges:edges flowIds:flowIds];
	}
}

+ (void)collectItems:(NSXMLElement *)element
                into:(NSMutableDictionary *)items
          references:(NSMutableDictionary *)references
              stores:(NSMutableSet *)stores
{
	for (NSXMLElement *e in [self children:element of:WFBpmnNamespace]) {
		NSString *name = [e localName];
		NSString *itemId = [self attr:@"id" of:e];
		if (itemId != nil) {
			if ([name isEqualToString:@"dataObject"] || [name isEqualToString:@"property"]
			    || [name isEqualToString:@"dataInput"] || [name isEqualToString:@"dataOutput"]
			    || [name isEqualToString:@"dataStore"]) {
				[items setObject:[self attr:@"name" of:e] ?: itemId forKey:itemId];
				if ([name isEqualToString:@"dataStore"]) {
					[stores addObject:itemId];
				}
			} else if ([name isEqualToString:@"dataObjectReference"] || [name isEqualToString:@"dataStoreReference"]) {
				NSString *object = [self attr:[name isEqualToString:@"dataObjectReference"] ? @"dataObjectRef"
					: @"dataStoreRef" of:e];
				if (object != nil) {
					[references setObject:object forKey:itemId];
				} else if ([name isEqualToString:@"dataStoreReference"]) {
					/* A store of its own, named for the reference. */
					[items setObject:[self attr:@"name" of:e] ?: itemId forKey:itemId];
					[stores addObject:itemId];
				}
			}
		}
		[self collectItems:e into:items references:references stores:stores];
	}
}

+ (NSArray<WFProcessDefinition *> *)definitionsFromData:(NSData *)data
                                                  error:(NSError **)error
{
	NSMutableArray *problems = [NSMutableArray array];
	NSArray *definitions = [self definitionsFromData:data problems:problems];
	if ([problems count] > 0) {
		if (error != NULL) {
			*error = [problems firstObject];
		}
		return nil;
	}
	return definitions;
}

+ (NSArray<WFProcessDefinition *> *)definitionsFromData:(NSData *)data problems:(NSMutableArray<NSError *> *)problems
{
	NSUInteger before = [problems count];
	NSError *xmlError = nil;
	NSXMLDocument *document = data == nil ? nil
		: [[NSXMLDocument alloc] initWithData:data options:0 error:&xmlError];
	NSXMLElement *root = [document rootElement];
	if (root == nil) {
		[problems addObject:xmlError ?: WFBpmnError(@"empty BPMN document")];
		return @[];
	}
	if (![[root URI] isEqualToString:WFBpmnNamespace]
	    || ![[root localName] isEqualToString:@"definitions"]) {
		[problems addObject:WFBpmnError(@"not a BPMN 2.0 document: the root is %@", [root name])];
		return @[];
	}

	WFBpmnReadContext *context = [[WFBpmnReadContext alloc] init];
	context.problems = problems;
	context.unread = [NSMutableSet set];
	context.expressionLanguage = [self attr:@"expressionLanguage" of:root];
	NSMutableDictionary *messages = [NSMutableDictionary dictionary];
	NSMutableDictionary *errors = [NSMutableDictionary dictionary];
	NSMutableDictionary *signals = [NSMutableDictionary dictionary];
	NSMutableDictionary *escalations = [NSMutableDictionary dictionary];
	NSMutableArray *processes = [NSMutableArray array];
	for (NSXMLElement *element in [self children:root of:WFBpmnNamespace]) {
		NSString *name = [element localName];
		NSString *elementId = [self attr:@"id" of:element];
		if ([name isEqualToString:@"message"] && elementId != nil) {
			[messages setObject:[self attr:@"name" of:element] ?: elementId
			             forKey:elementId];
		} else if ([name isEqualToString:@"signal"] && elementId != nil) {
			[signals setObject:[self attr:@"name" of:element] ?: elementId forKey:elementId];
		} else if ([name isEqualToString:@"escalation"] && elementId != nil) {
			[escalations setObject:[self attr:@"escalationCode" of:element]
				?: [self attr:@"name" of:element] ?: elementId
			                forKey:elementId];
		} else if ([name isEqualToString:@"error"] && elementId != nil) {
			[errors setObject:[self attr:@"errorCode" of:element]
				?: [self attr:@"name" of:element] ?: elementId
			           forKey:elementId];
		} else if ([name isEqualToString:@"process"]
		           && [[self attr:@"isExecutable" of:element] isEqualToString:@"true"]) {
			[processes addObject:element];
		}
	}
	context.messages = messages;
	context.errors = errors;
	context.signals = signals;
	context.escalations = escalations;
	NSMutableDictionary *shapes = [NSMutableDictionary dictionary];
	NSMutableDictionary *edges = [NSMutableDictionary dictionary];
	NSCountedSet *flowIds = [NSCountedSet set];
	[self collectShapes:root into:shapes edges:edges flowIds:flowIds];
	context.shapes = shapes;
	context.edges = edges;
	context.flowIds = flowIds;
	NSMutableDictionary *items = [NSMutableDictionary dictionary];
	NSMutableDictionary *references = [NSMutableDictionary dictionary];
	NSMutableSet *stores = [NSMutableSet set];
	[self collectItems:root into:items references:references stores:stores];
	for (NSString *referenceId in references) {
		NSString *variable = [items objectForKey:[references objectForKey:referenceId]];
		if (variable != nil) {
			[items setObject:variable forKey:referenceId];
		}
		if ([stores containsObject:[references objectForKey:referenceId]]) {
			[stores addObject:referenceId];
		}
	}
	context.items = items;
	context.stores = stores;

	if ([processes count] == 0) {
		[problems addObject:WFBpmnError(@"no executable process (isExecutable=\"true\")")];
		return @[];
	}
	NSMutableArray *definitions = [NSMutableArray array];
	for (NSXMLElement *process in processes) {
		NSString *processId = [self attr:@"id" of:process];
		if (processId == nil) {
			[problems addObject:WFBpmnError(@"a process has no id")];
			continue;
		}
		WFDefinitionBuilder *builder =
			[WFDefinitionBuilder process:processId
			                        name:[self attr:@"name" of:process] ?: processId];
		NSString *priority = [self attr:@"taskPriority" namespace:WFCamundaNamespace of:process];
		if (priority != nil) {
			long long value = 0;
			if (!WFParseWhole(priority, &value)) {
				[self fail:context error:WFBpmnError(
					@"%@: camunda:taskPriority \"%@\" is not a whole number; expressions are not supported yet",
					processId, priority)];
			}
			[builder setDefaultTaskPriority:(NSInteger)value];
		}
		NSString *ttl = [self attr:@"historyTimeToLive" namespace:WFCamundaNamespace of:process];
		if ([ttl length] > 0) {
			long long days = 0;
			if (!WFParseWhole(ttl, &days)) {
				NSTimeInterval seconds = WFParseISODuration(ttl);
				days = seconds >= 0 && fmod(seconds, 86400) == 0 ? (long long)(seconds / 86400) : -1;
			}
			if (days < 0) {
				[self fail:context error:WFBpmnError(
					@"%@: camunda:historyTimeToLive \"%@\" is neither days nor an ISO-8601 duration in whole days",
					processId, ttl)];
			}
			[builder setHistoryTimeToLive:(NSInteger)days];
		}
		NSArray *(^list)(NSString *) = ^NSArray *(NSString *name) {
			NSMutableArray *names = [NSMutableArray array];
			for (NSString *part in [[self attr:name namespace:WFCamundaNamespace of:process] ?: @""
			         componentsSeparatedByString:@","]) {
				NSString *trimmed = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
				if ([trimmed length] > 0) {
					[names addObject:trimmed];
				}
			}
			return names;
		};
		[builder setCandidateStarterUsers:list(@"candidateStarterUsers") groups:list(@"candidateStarterGroups")];
		[builder setProcessVersionTag:[self attr:@"versionTag" namespace:WFCamundaNamespace of:process]];
		[self readScope:process into:builder context:context];
		[self readListenersOf:process id:processId into:builder context:context];
		WFProcessDefinition *definition = [builder buildCollecting:problems unread:context.unread];
		if (definition != nil) {
			[definitions addObject:definition];
		}
	}
	for (NSUInteger i = before; i < [problems count]; i++) {
		[problems replaceObjectAtIndex:i withObject:WFErrorNamingElement([problems objectAtIndex:i])];
	}
	return definitions;
}

+ (void)fail:(WFBpmnReadContext *)context error:(NSError *)error
{
	error = WFErrorNamingElement(error);
	if (context.error == nil) {
		context.error = error;
	}
	[context.problems addObject:error];
	NSString *elementId = [[error userInfo] objectForKey:WFErrorElementIdKey];
	if (elementId != nil) {
		[context.unread addObject:elementId];
	}
}

+ (void)readScope:(NSXMLElement *)scope
             into:(WFDefinitionBuilder *)builder
          context:(WFBpmnReadContext *)context
{
	NSMutableArray *associations = [NSMutableArray array];
	[self readElementsOf:scope into:builder associations:associations context:context];
	for (NSXMLElement *association in associations) {
		NSString *source = [self attr:@"sourceRef" of:association];
		NSString *target = [self attr:@"targetRef" of:association];
		if (source != nil && target != nil) {
			[builder setCompensationHandler:target forBoundary:source];
		}
	}
}

+ (void)readElementsOf:(NSXMLElement *)scope
                  into:(WFDefinitionBuilder *)builder
          associations:(NSMutableArray *)associations
               context:(WFBpmnReadContext *)context
{
	for (NSXMLElement *element in [self children:scope of:WFBpmnNamespace]) {
		NSString *name = [element localName];
		if ([name isEqualToString:@"association"]) {
			/* A compensation boundary event's link to its handler; any
			 * other association is an annotation's, and ignored. */
			[associations addObject:element];
			continue;
		}
		if ([name isEqualToString:@"dataObject"] || [name isEqualToString:@"property"]) {
			/* The process's or subprocess's: a variable of its scope. */
			NSString *variable = [context.items objectForKey:[self attr:@"id" of:element] ?: @""];
			if (variable != nil && ![variable isEqualToString:WFPlaceholderProperty]) {
				[builder addDataObject:variable];
			}
			continue;
		}
		if ([WFIgnoredElements() containsObject:name]) {
			continue;
		}
		NSString *elementId = [self attr:@"id" of:element];
		if (elementId == nil) {
			[self fail:context error:WFBpmnError(@"a %@ has no id", name)];
			continue;
		}
		if ([name isEqualToString:@"sequenceFlow"]) {
			[self readFlow:element id:elementId into:builder context:context];
			continue;
		}
		NSXMLElement *standardLoop = [self child:element named:@"standardLoopCharacteristics"];
		NSXMLElement *loop = [self child:element named:@"multiInstanceLoopCharacteristics"];
		if (standardLoop != nil && loop != nil) {
			[self fail:context error:WFBpmnError(@"%@: an activity has one loop, standard or multi-instance", elementId)];
			continue;
		}
		if (![self readNode:element name:name id:elementId into:builder context:context]) {
			continue;
		}
		if (loop != nil && ![self readLoop:loop id:elementId into:builder context:context]) {
			continue;
		}
		if (standardLoop != nil && ![self readStandardLoop:standardLoop id:elementId into:builder context:context]) {
			continue;
		}
		NSString *label = [self attr:@"name" of:element];
		if (label != nil) {
			[builder setName:label forElement:elementId];
		}
		if ([[self attr:@"isForCompensation" of:element] isEqualToString:@"true"]) {
			[builder setForCompensation:YES forElement:elementId];
		}
		for (NSString *definitionName in @[ @"errorEventDefinition", @"escalationEventDefinition" ]) {
			NSXMLElement *definition = [self child:element named:definitionName];
			NSString *variable = [self attr:[definitionName hasPrefix:@"error"] ? @"errorCodeVariable"
				: @"escalationCodeVariable" namespace:WFCamundaNamespace of:definition];
			if (variable != nil) {
				[builder setCodeVariable:variable forElement:elementId];
			}
		}
		[self readJobSettings:element id:elementId into:builder context:context];
		[self readDataOf:element name:name id:elementId into:builder context:context];
		NSXMLElement *bounds = [context.shapes objectForKey:elementId];
		if (bounds != nil) {
			[builder setBoundsFor:elementId
			                    x:[[self attr:@"x" of:bounds] doubleValue]
			                    y:[[self attr:@"y" of:bounds] doubleValue]
			                width:[[self attr:@"width" of:bounds] doubleValue]
			               height:[[self attr:@"height" of:bounds] doubleValue]];
		}
	}
}

/* BPMN's data on an activity: its properties are variables of its own,
 * and its data inputs and outputs, with their associations, are input and
 * output parameters -- an input association gives its data input the
 * source's value, an output association sets its target data object to
 * the data output's. A transformation, or an assignment to the target,
 * gives the value instead. An association that copies nothing -- to a
 * __targetRef_placeholder property, or from no source, as bpmn-js draws a
 * data object read or written -- only shows the data the activity uses.
 * On an event the same: a catch event's data outputs, what fired it, go
 * out by its output associations; a throw event's data inputs, given by
 * its input associations, are what it throws. */
+ (void)readDataOf:(NSXMLElement *)element
              name:(NSString *)name
                id:(NSString *)elementId
              into:(WFDefinitionBuilder *)builder
           context:(WFBpmnReadContext *)context
{
	BOOL activity = [@[ @"task", @"userTask", @"serviceTask", @"sendTask", @"receiveTask", @"scriptTask",
	                    @"businessRuleTask", @"manualTask", @"subProcess", @"transaction", @"adHocSubProcess",
	                    @"callActivity" ]
		containsObject:name];
	BOOL scope = [name isEqualToString:@"subProcess"] || [name isEqualToString:@"transaction"]
		|| [name isEqualToString:@"adHocSubProcess"];
	BOOL catching = [@[ @"startEvent", @"intermediateCatchEvent", @"boundaryEvent" ] containsObject:name];
	BOOL throwing = [@[ @"intermediateThrowEvent", @"endEvent" ] containsObject:name];
	NSMutableArray *inputs = [NSMutableArray array];
	NSMutableDictionary *inputValues = [NSMutableDictionary dictionary];
	NSMutableArray *outputs = [NSMutableArray array];
	if (activity && !scope) {
		for (NSXMLElement *property in [self children:element of:WFBpmnNamespace]) {
			NSString *variable = [[property localName] isEqualToString:@"property"]
				? [context.items objectForKey:[self attr:@"id" of:property] ?: @""] : nil;
			if (variable != nil && ![variable isEqualToString:WFPlaceholderProperty]) {
				[inputs addObject:variable];
			}
		}
	}
	NSXMLElement *specification = throwing ? element : [self child:element named:@"ioSpecification"];
	for (NSXMLElement *input in [self children:specification of:WFBpmnNamespace]) {
		if ([[input localName] isEqualToString:@"dataInput"]) {
			[inputs addObject:[context.items objectForKey:[self attr:@"id" of:input] ?: @""] ?: @""];
		}
	}
	for (NSXMLElement *association in [self children:element of:WFBpmnNamespace]) {
		BOOL input = [[association localName] isEqualToString:@"dataInputAssociation"];
		if (!input && ![[association localName] isEqualToString:@"dataOutputAssociation"]) {
			continue;
		}
		NSString *targetId = [self trimmed:[[self child:association named:@"targetRef"] stringValue]];
		NSString *target = [context.items objectForKey:targetId ?: @""];
		NSMutableArray *sources = [NSMutableArray array];
		for (NSXMLElement *ref in [self children:association of:WFBpmnNamespace]) {
			if ([[ref localName] isEqualToString:@"sourceRef"]) {
				[sources addObject:[self trimmed:[ref stringValue]]];
			}
		}
		NSXMLElement *transformation = [self child:association named:@"transformation"];
		NSXMLElement *assignment = [self child:association named:@"assignment"];
		/* A data store it reads or writes, even where nothing is copied:
		 * its value is the element's to see. */
		for (NSString *itemId in [sources arrayByAddingObject:targetId ?: @""]) {
			if ([context.stores containsObject:itemId]) {
				[builder addDataStore:[context.items objectForKey:itemId] forElement:elementId];
			}
		}
		if ((input && [target isEqualToString:WFPlaceholderProperty])
		    || ([sources count] == 0 && transformation == nil && assignment == nil)) {
			continue;
		}
		if (!activity && !(catching && !input) && !(throwing && input)) {
			[self fail:context error:WFBpmnError(catching || throwing
				? @"%@: a catch event has data output associations, and a throw event data input ones"
				: @"%@: data associations are read on activities and events only", elementId)];
			return;
		}
		for (NSString *itemId in [sources arrayByAddingObject:targetId ?: @""]) {
			NSString *item = [context.items objectForKey:itemId];
			if (item == nil) {
				[self fail:context error:WFBpmnError(
					@"%@: a data association refers to %@, which is not a data object, property, data input or output",
					elementId, itemId)];
				return;
			}
			if ([context.stores containsObject:itemId] && ([itemId isEqualToString:targetId ?: @""] ? input : !input)) {
				[self fail:context error:WFBpmnError(
					@"%@: a data store is read by an input association, and written by an output one", elementId)];
				return;
			}
		}
		if ([sources count] > 1) {
			[self fail:context error:WFBpmnError(@"%@: a data association with more than one source is not supported",
				elementId)];
			return;
		}
		WFFeelExpression *value = nil;
		if (transformation != nil) {
			value = [self expressionFrom:[transformation stringValue]
			                    language:[self attr:@"language" of:transformation]
			                        what:[NSString stringWithFormat:@"%@: transformation", elementId]
			                     context:context];
		} else if (assignment != nil) {
			NSXMLElement *from = [self child:assignment named:@"from"];
			NSString *to = [self trimmed:[[self child:assignment named:@"to"] stringValue]];
			if ([to length] > 0 && ![to isEqualToString:target] && ![to isEqualToString:targetId]) {
				[self fail:context error:WFBpmnError(
					@"%@: an assignment sets the whole target; \"%@\" is not %@", elementId, to, target)];
				return;
			}
			value = [self expressionFrom:[from stringValue] language:[self attr:@"language" of:from]
			                        what:[NSString stringWithFormat:@"%@: assignment", elementId] context:context];
		} else {
			NSString *source = [context.items objectForKey:[sources firstObject]];
			NSError *error = nil;
			value = [WFFeelExpression expressionWithString:source error:&error];
			if (value == nil || ![[value expressionString] isEqualToString:source]) {
				[self fail:context error:WFBpmnError(
					@"%@: %@ cannot be read as a variable: give it a name of letters, digits and _", elementId, source)];
				return;
			}
		}
		if (value == nil) {
			return;
		}
		if (input) {
			[inputValues setObject:value forKey:target];
			if (![inputs containsObject:target]) {
				[inputs addObject:target];
			}
		} else {
			[outputs addObject:@[ target, value ]];
		}
	}
	for (NSString *variable in inputs) {
		if ([variable length] > 0) {
			[builder addInputParameter:variable expression:[inputValues objectForKey:variable] forElement:elementId];
		}
	}
	for (NSArray *output in outputs) {
		[builder addOutputParameter:[output objectAtIndex:0] expression:[output objectAtIndex:1] forElement:elementId];
	}
}

+ (void)readJobSettings:(NSXMLElement *)element
                     id:(NSString *)elementId
                   into:(WFDefinitionBuilder *)builder
                context:(WFBpmnReadContext *)context
{
	BOOL before = [[self attr:@"asyncBefore" namespace:WFCamundaNamespace of:element]
		isEqualToString:@"true"];
	BOOL after = [[self attr:@"asyncAfter" namespace:WFCamundaNamespace of:element]
		isEqualToString:@"true"];
	NSString *exclusive = [self attr:@"exclusive" namespace:WFCamundaNamespace of:element];
	if (before || after || exclusive != nil) {
		[builder setAsyncBefore:before
		             asyncAfter:after
		              exclusive:![exclusive isEqualToString:@"false"]
		             forElement:elementId];
	}
	NSString *priority = [self attr:@"taskPriority" namespace:WFCamundaNamespace of:element];
	if (priority != nil) {
		long long value = 0;
		if (WFParseWhole(priority, &value)) {
			[builder setTaskPriority:(NSInteger)value forElement:elementId];
		} else {
			[self fail:context error:WFBpmnError(
				@"%@: camunda:taskPriority \"%@\" is not a whole number; expressions are not supported yet",
				elementId, priority)];
		}
	}
	NSXMLElement *extensions = [self child:element named:@"extensionElements"];
	for (NSXMLElement *extension in [self children:extensions of:WFCamundaNamespace]) {
		if ([[extension localName] isEqualToString:@"inputOutput"]) {
			[self readInputOutput:extension id:elementId into:builder context:context];
		}
		if ([[extension localName] isEqualToString:@"failedJobRetryTimeCycle"]) {
			NSString *cycle = [self trimmed:[extension stringValue]];
			if ([cycle length] > 0) {
				[builder setRetryTimeCycle:cycle forElement:elementId];
			}
		}
	}
	[self readListenersOf:element id:elementId into:builder context:context];
	[self readFormOf:element id:elementId into:builder context:context];
}

/* camunda:formKey and camunda:formData, on a user task or a start event
 * (the builder refuses them elsewhere). */
+ (void)readFormOf:(NSXMLElement *)element
                id:(NSString *)elementId
              into:(WFDefinitionBuilder *)builder
           context:(WFBpmnReadContext *)context
{
	if ([self attr:@"formRef" namespace:WFCamundaNamespace of:element] != nil) {
		[self fail:context error:WFBpmnError(@"%@: camunda:formRef is not supported; forms are XForms", elementId)];
		return;
	}
	NSString *formKey = [self attr:@"formKey" namespace:WFCamundaNamespace of:element];
	NSString *handler = [self attr:@"formHandlerClass" namespace:WFCamundaNamespace of:element];
	NSXMLElement *data = nil;
	NSXMLElement *extensions = [self child:element named:@"extensionElements"];
	for (NSXMLElement *extension in [self children:extensions of:WFCamundaNamespace]) {
		if ([[extension localName] isEqualToString:@"formData"]) {
			data = extension;
		}
	}
	if (formKey == nil && data == nil && handler == nil) {
		return;
	}
	NSMutableArray *fields = [NSMutableArray array];
	for (NSXMLElement *fieldElement in [self children:data of:WFCamundaNamespace]) {
		if (![[fieldElement localName] isEqualToString:@"formField"]) {
			continue;
		}
		NSString *fieldId = [self attr:@"id" of:fieldElement] ?: @"";
		NSString *typeName = [self attr:@"type" of:fieldElement] ?: @"string";
		NSNumber *type = [WFFormField typeNamed:typeName];
		if (type == nil) {
			[self fail:context error:WFBpmnError(@"%@: form field %@: type \"%@\" is not supported",
				elementId, fieldId, typeName)];
			return;
		}
		if ([self attr:@"datePattern" of:fieldElement] != nil) {
			[self fail:context error:WFBpmnError(
				@"%@: form field %@: datePattern is not supported; dates are ISO-8601", elementId, fieldId)];
			return;
		}
		WFFeelExpression *defaultValue = nil;
		NSString *defaultText = [self attr:@"defaultValue" of:fieldElement];
		if (defaultText != nil) {
			NSError *error = nil;
			defaultValue = WFAttributeExpression(defaultText, WFFormAttributeKind((WFFormFieldType)[type integerValue]),
			                                     &error);
			if (defaultValue == nil) {
				[self fail:context error:WFBpmnError(@"%@: form field %@: defaultValue: %@",
					elementId, fieldId, [error localizedDescription])];
				return;
			}
		}
		NSMutableArray *values = [NSMutableArray array];
		NSMutableArray *constraints = [NSMutableArray array];
		NSMutableDictionary *properties = [NSMutableDictionary dictionary];
		for (NSXMLElement *part in [self children:fieldElement of:WFCamundaNamespace]) {
			NSString *partName = [part localName];
			if ([partName isEqualToString:@"value"]) {
				[values addObject:[WFFormFieldValue valueWithId:[self attr:@"id" of:part] ?: @""
				                                          name:[self attr:@"name" of:part]]];
			} else if ([partName isEqualToString:@"validation"]) {
				for (NSXMLElement *constraint in [self children:part of:WFCamundaNamespace]) {
					[constraints addObject:[WFFormConstraint constraint:[self attr:@"name" of:constraint] ?: @""
					                                      configuration:[self attr:@"config" of:constraint]]];
				}
			} else if ([partName isEqualToString:@"properties"]) {
				for (NSXMLElement *property in [self children:part of:WFCamundaNamespace]) {
					NSString *propertyId = [self attr:@"id" of:property];
					if (propertyId != nil) {
						[properties setObject:[self attr:@"value" of:property] ?: @"" forKey:propertyId];
					}
				}
			}
		}
		[fields addObject:[WFFormField fieldWithId:fieldId
		                                    label:[self attr:@"label" of:fieldElement]
		                                     type:(WFFormFieldType)[type integerValue]
		                             defaultValue:defaultValue
		                                   values:values
		                              constraints:constraints
		                               properties:properties]];
	}
	[builder setForm:[WFFormDefinition formWithKey:formKey fields:fields
	                            businessKeyFieldId:[self attr:@"businessKey" of:data]
	                                       handler:handler]
	      forElement:elementId];
}

/* camunda:executionListener and camunda:taskListener in the element's
 * extensionElements. */
+ (void)readListenersOf:(NSXMLElement *)element
                     id:(NSString *)elementId
                   into:(WFDefinitionBuilder *)builder
                context:(WFBpmnReadContext *)context
{
	NSDictionary *events = @{ @"start": @(WFListenerEventStart), @"end": @(WFListenerEventEnd),
		@"take": @(WFListenerEventTake), @"create": @(WFListenerEventCreate),
		@"assignment": @(WFListenerEventAssignment), @"complete": @(WFListenerEventComplete),
		@"delete": @(WFListenerEventDelete) };
	NSXMLElement *extensions = [self child:element named:@"extensionElements"];
	for (NSXMLElement *extension in [self children:extensions of:WFCamundaNamespace]) {
		NSString *kind = [extension localName];
		if (![kind isEqualToString:@"executionListener"] && ![kind isEqualToString:@"taskListener"]) {
			continue;
		}
		BOOL isFlow = [[element localName] isEqualToString:@"sequenceFlow"];
		NSString *event = [self attr:@"event" of:extension] ?: (isFlow ? @"take" : nil);
		NSNumber *value = [events objectForKey:event ?: @""];
		BOOL taskEvent = [value integerValue] >= WFListenerEventCreate;
		if (value == nil || taskEvent != [kind isEqualToString:@"taskListener"]) {
			[self fail:context error:WFBpmnError(@"%@: camunda:%@ event \"%@\" is not supported",
				elementId, kind, event ?: @"")];
			return;
		}
		NSUInteger reported = [context.problems count];
		WFDelegateReference *delegate = [self delegateOf:extension fieldsIn:extension id:elementId context:context];
		if (delegate == nil) {
			if ([context.problems count] == reported) {
				[self fail:context error:WFBpmnError(
					@"%@: a camunda:%@ needs camunda:class or camunda:delegateExpression", elementId, kind)];
			}
			return;
		}
		[builder addListener:[WFListener listenerOn:(WFListenerEvent)[value integerValue] delegate:delegate]
		          forElement:elementId];
	}
}

/* camunda:class or camunda:delegateExpression="${name}" on the element,
 * with the camunda:field elements in container; nil when it has neither,
 * and nil with the read failed for what the engine does not take. */
/* The name a delegate expression, ${name}, looks a delegate up by. */
+ (NSString *)delegateNameIn:(NSString *)expression
                   attribute:(NSString *)attribute
                          id:(NSString *)elementId
                     context:(WFBpmnReadContext *)context
{
	NSString *text = [self trimmed:expression];
	if (([text hasPrefix:@"${"] || [text hasPrefix:@"#{"]) && [text hasSuffix:@"}"]) {
		text = [self trimmed:[text substringWithRange:NSMakeRange(2, [text length] - 3)]];
	}
	NSCharacterSet *name = [NSCharacterSet characterSetWithCharactersInString:
		@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_."];
	if ([text length] == 0 || [[text stringByTrimmingCharactersInSet:name] length] > 0) {
		[self fail:context error:WFBpmnError(
			@"%@: %@ \"%@\" is not a name; register the delegate under a name",
			elementId, attribute, expression)];
		return nil;
	}
	return text;
}

/* Whether an attribute's text is an expression: ${...}, #{...} or =FEEL. */
static BOOL
WFIsExpressionText(NSString *text)
{
	return [text rangeOfString:@"${"].location != NSNotFound || [text rangeOfString:@"#{"].location != NSNotFound
		|| [text hasPrefix:@"="];
}

+ (WFDelegateReference *)delegateOf:(NSXMLElement *)element
                           fieldsIn:(NSXMLElement *)container
                                 id:(NSString *)elementId
                            context:(WFBpmnReadContext *)context
{
	for (NSString *unsupported in @[ @"expression" ]) {
		if ([self attr:unsupported namespace:WFCamundaNamespace of:element] != nil
		    || [self attr:unsupported of:element] != nil) {
			[self fail:context error:WFBpmnError(
				@"%@: camunda:expression calls a method, which the engine cannot; use camunda:delegateExpression",
				elementId)];
			return nil;
		}
	}
	for (NSXMLElement *child in [self children:element of:WFCamundaNamespace]) {
		if ([[child localName] isEqualToString:@"script"]) {
			[self fail:context error:WFBpmnError(@"%@: script listeners are not supported", elementId)];
			return nil;
		}
	}
	NSString *className = [self attr:@"class" namespace:WFCamundaNamespace of:element]
		?: [self attr:@"class" of:element];
	NSString *expression = [self attr:@"delegateExpression" namespace:WFCamundaNamespace of:element]
		?: [self attr:@"delegateExpression" of:element];
	if (className == nil && expression == nil) {
		return nil;
	}
	NSString *delegateName = nil;
	if (expression != nil) {
		delegateName = [self delegateNameIn:expression attribute:@"camunda:delegateExpression"
		                                 id:elementId context:context];
		if (delegateName == nil) {
			return nil;
		}
	}
	NSMutableArray *fields = [NSMutableArray array];
	for (NSXMLElement *field in [self children:container of:WFCamundaNamespace]) {
		if (![[field localName] isEqualToString:@"field"]) {
			continue;
		}
		NSString *fieldName = [self attr:@"name" of:field];
		NSString *literal = [self attr:@"stringValue" of:field];
		NSString *source = [self attr:@"expression" of:field];
		for (NSXMLElement *child in [self children:field of:WFCamundaNamespace]) {
			if ([[child localName] isEqualToString:@"string"]) {
				literal = [child stringValue];
			} else if ([[child localName] isEqualToString:@"expression"]) {
				source = [child stringValue];
			}
		}
		WFFeelExpression *value = nil;
		NSUInteger reported = [context.problems count];
		if (source != nil) {
			value = [self expressionFrom:source language:nil
			                        what:[NSString stringWithFormat:@"%@: field %@", elementId, fieldName]
			                     context:context];
		} else {
			value = [WFFeelExpression expressionWithString:WFFeelLiteralText(literal ?: @"") error:NULL];
		}
		if (fieldName == nil || value == nil) {
			if ([context.problems count] == reported) {
				[self fail:context error:WFBpmnError(@"%@: a camunda:field needs a name and a value", elementId)];
			}
			return nil;
		}
		[fields addObject:[WFParameter parameter:fieldName expression:value]];
	}
	return className != nil ? [WFDelegateReference referenceToClass:className fields:fields]
		: [WFDelegateReference referenceToDelegate:delegateName fields:fields];
}

/* A parameter's value as FEEL text: a camunda:list or camunda:map, or the
 * element's text (literal, ${...} or =FEEL); nil for none, and nil with
 * the read failed for one the engine does not take. */
+ (NSString *)valueOf:(NSXMLElement *)element
                   id:(NSString *)elementId
              context:(WFBpmnReadContext *)context
               isNull:(BOOL *)isNull
{
	*isNull = NO;
	NSArray *children = [self children:element of:WFCamundaNamespace];
	NSXMLElement *structured = [children firstObject];
	if (structured != nil && [[structured localName] isEqualToString:@"list"]) {
		NSMutableArray *items = [NSMutableArray array];
		for (NSXMLElement *value in [self children:structured of:WFCamundaNamespace]) {
			BOOL none = NO;
			NSString *item = [self valueOf:value id:elementId context:context isNull:&none];
			if (item == nil && !none) {
				return nil;
			}
			[items addObject:none ? @"null" : item];
		}
		return [NSString stringWithFormat:@"[%@]", [items componentsJoinedByString:@", "]];
	}
	if (structured != nil && [[structured localName] isEqualToString:@"map"]) {
		NSMutableArray *entries = [NSMutableArray array];
		for (NSXMLElement *entry in [self children:structured of:WFCamundaNamespace]) {
			BOOL none = NO;
			NSString *value = [self valueOf:entry id:elementId context:context isNull:&none];
			if (value == nil && !none) {
				return nil;
			}
			[entries addObject:[NSString stringWithFormat:@"%@: %@",
				WFFeelLiteralText([self attr:@"key" of:entry] ?: @""), none ? @"null" : value]];
		}
		return [NSString stringWithFormat:@"{%@}", [entries componentsJoinedByString:@", "]];
	}
	if (structured != nil) {
		[self fail:context error:WFBpmnError(@"%@: camunda:%@ parameters are not supported; use an expression",
			elementId, [structured localName])];
		return nil;
	}
	NSString *text = [self trimmed:[element stringValue]];
	if ([text length] == 0) {
		*isNull = YES;
		return nil;
	}
	NSError *error = nil;
	WFFeelExpression *expression = WFAttributeExpression(text, WFAttributeKindString, &error);
	if (expression == nil) {
		[self fail:context error:WFBpmnError(@"%@: %@", elementId, [error localizedDescription])];
		return nil;
	}
	return [expression expressionString];
}

+ (void)readInputOutput:(NSXMLElement *)inputOutput
                     id:(NSString *)elementId
                   into:(WFDefinitionBuilder *)builder
                context:(WFBpmnReadContext *)context
{
	NSUInteger reported = [context.problems count];
	for (NSXMLElement *parameter in [self children:inputOutput of:WFCamundaNamespace]) {
		BOOL input = [[parameter localName] isEqualToString:@"inputParameter"];
		if (!input && ![[parameter localName] isEqualToString:@"outputParameter"]) {
			continue;
		}
		NSString *name = [self attr:@"name" of:parameter];
		BOOL none = NO;
		NSString *feel = [self valueOf:parameter id:elementId context:context isNull:&none];
		if ([context.problems count] > reported) {
			return;
		}
		NSError *error = nil;
		WFFeelExpression *expression = none ? nil : [WFFeelExpression expressionWithString:feel error:&error];
		if (!none && expression == nil) {
			[self fail:context error:WFBpmnError(@"%@: parameter %@: %@", elementId, name,
				[error localizedDescription])];
			return;
		}
		if (input) {
			[builder addInputParameter:name expression:expression forElement:elementId];
		} else {
			[builder addOutputParameter:name expression:expression forElement:elementId];
		}
	}
}

+ (NSArray<NSXMLElement *> *)eventDefinitionsOf:(NSXMLElement *)event
{
	NSMutableArray *found = [NSMutableArray array];
	for (NSXMLElement *child in [self children:event of:WFBpmnNamespace]) {
		if ([[child localName] hasSuffix:@"EventDefinition"]) {
			[found addObject:child];
		}
	}
	return found;
}

/* A multiple event: each definition is read as an event of its own, a
 * part, and the parts are combined under the event's id. */
+ (BOOL)readMultiple:(NSXMLElement *)element
                name:(NSString *)name
                  id:(NSString *)elementId
                into:(WFDefinitionBuilder *)builder
             context:(WFBpmnReadContext *)context
{
	BOOL catching = [name isEqualToString:@"intermediateCatchEvent"] || [name isEqualToString:@"boundaryEvent"]
		|| [name isEqualToString:@"startEvent"];
	NSArray *allowed = catching ? @[ @"messageEventDefinition", @"signalEventDefinition", @"timerEventDefinition" ]
		: @[ @"messageEventDefinition", @"signalEventDefinition" ];
	NSArray *definitions = [self eventDefinitionsOf:element];
	NSMutableArray *partIds = [NSMutableArray array];
	for (NSUInteger i = 0; i < [definitions count]; i++) {
		if (![allowed containsObject:[[definitions objectAtIndex:i] localName]]) {
			[self fail:context error:WFBpmnError(@"%@: a multiple event %@ messages, signals%@, not %@", elementId,
				catching ? @"catches" : @"throws", catching ? @" and timers" : @"",
				[[definitions objectAtIndex:i] localName])];
			return NO;
		}
		/* The event with this definition alone. */
		NSXMLElement *part = [element copy];
		NSArray *copies = [self eventDefinitionsOf:part];
		for (NSUInteger j = 0; j < [copies count]; j++) {
			if (j != i) {
				[[copies objectAtIndex:j] detach];
			}
		}
		NSString *partId = [NSString stringWithFormat:@"%@#%lu", elementId, (unsigned long)i];
		if (![self readNode:part name:name id:partId into:builder context:context]) {
			return NO;
		}
		[partIds addObject:partId];
	}
	[builder combineEvents:partIds asEvent:elementId
	              parallel:[[self attr:@"parallelMultiple" of:element] isEqualToString:@"true"]];
	return YES;
}

/* The one event definition an event carries: nil for a none event. Sets
 * *unsupported to the name of one the engine does not run. */
+ (NSXMLElement *)eventDefinitionOf:(NSXMLElement *)event
                        unsupported:(NSString **)unsupported
{
	NSXMLElement *found = nil;
	for (NSXMLElement *child in [self children:event of:WFBpmnNamespace]) {
		NSString *name = [child localName];
		if (![name hasSuffix:@"EventDefinition"]) {
			continue;
		}
		if (found != nil) {
			*unsupported = @"multiple event definitions";
			return nil;
		}
		if (![name isEqualToString:@"messageEventDefinition"]
		    && ![name isEqualToString:@"timerEventDefinition"]
		    && ![name isEqualToString:@"errorEventDefinition"]
		    && ![name isEqualToString:@"signalEventDefinition"]
		    && ![name isEqualToString:@"terminateEventDefinition"]
		    && ![name isEqualToString:@"escalationEventDefinition"]
		    && ![name isEqualToString:@"compensateEventDefinition"]
		    && ![name isEqualToString:@"linkEventDefinition"]
		    && ![name isEqualToString:@"conditionalEventDefinition"]
		    && ![name isEqualToString:@"cancelEventDefinition"]) {
			*unsupported = name;
			return nil;
		}
		found = child;
	}
	return found;
}

/* timeDate, timeDuration or timeCycle: ISO-8601 text as a literal, or an
 * expression -- ${...}, =..., or FEEL -- evaluated when the timer is
 * armed. */
+ (WFTimer *)timerOf:(NSXMLElement *)definition
                  id:(NSString *)elementId
             context:(WFBpmnReadContext *)context
{
	NSArray *tags = @[ @"timeDate", @"timeDuration", @"timeCycle" ];
	NSXMLElement *found = nil;
	WFTimerKind kind = WFTimerKindDuration;
	for (NSUInteger i = 0; i < [tags count]; i++) {
		NSXMLElement *child = [self child:definition named:[tags objectAtIndex:i]];
		if (child != nil) {
			if (found != nil) {
				[self fail:context error:WFBpmnError(@"%@: a timer has one of timeDate, timeDuration or timeCycle",
					elementId)];
				return nil;
			}
			found = child;
			kind = (WFTimerKind)i;
		}
	}
	if (found == nil) {
		[self fail:context error:WFBpmnError(@"%@: a timer needs timeDate, timeDuration or timeCycle", elementId)];
		return nil;
	}
	NSString *text = [self trimmed:[found stringValue]];
	WFTimer *literal = [WFTimer timerWithKind:kind text:text];
	if (literal != nil) {
		return literal;
	}
	if (kind == WFTimerKindCycle && [text length] > 0 && ![text hasPrefix:@"$"] && ![text hasPrefix:@"#"]
	    && ![text hasPrefix:@"="] && [text rangeOfString:@" "].location != NSNotFound) {
		[self fail:context error:WFBpmnError(
			@"%@: timer cycle \"%@\" is not R<n>/<duration>; cron expressions are not supported", elementId, text)];
		return nil;
	}
	WFFeelExpression *expression = [self expressionFrom:text
	                                           language:[self attr:@"language" of:found]
	                                               what:[NSString stringWithFormat:@"%@: %@",
	                                                   elementId, [tags objectAtIndex:(NSUInteger)kind]]
	                                            context:context];
	return expression != nil ? [[WFTimer alloc] initWithKind:kind expression:expression] : nil;
}

/* A conditionalEventDefinition's condition, and when it is evaluated:
 * camunda:variableName and camunda:variableEvents narrow the changes that
 * make it look again. */
+ (WFEventCondition *)conditionOf:(NSXMLElement *)definition
                               id:(NSString *)elementId
                          context:(WFBpmnReadContext *)context
{
	NSXMLElement *text = [self child:definition named:@"condition"];
	if ([[self trimmed:[text stringValue]] length] == 0) {
		[self fail:context error:WFBpmnError(@"%@: conditional event without a condition", elementId)];
		return nil;
	}
	WFFeelExpression *expression = [self expressionFrom:[text stringValue]
	                                           language:[self attr:@"language" of:text]
	                                               what:[NSString stringWithFormat:@"%@: condition", elementId]
	                                            context:context];
	if (expression == nil) {
		return nil;
	}
	NSString *variableName = [self trimmed:[self attr:@"variableName" namespace:WFCamundaNamespace
	                                                of:definition]];
	NSMutableArray *events = nil;
	NSString *list = [self attr:@"variableEvents" namespace:WFCamundaNamespace of:definition];
	for (NSString *item in [list componentsSeparatedByString:@","]) {
		NSString *kind = [self trimmed:item];
		if ([kind length] == 0) {
			continue;
		}
		if (![@[ @"create", @"update", @"delete" ] containsObject:kind]) {
			[self fail:context error:WFBpmnError(
				@"%@: variable event \"%@\" is none of create, update and delete", elementId, kind)];
			return nil;
		}
		events = events ?: [NSMutableArray array];
		[events addObject:kind];
	}
	return [[WFEventCondition alloc] initWithExpression:expression
	                                       variableName:[variableName length] > 0 ? variableName : nil
	                                     variableEvents:events];
}

+ (NSString *)messageNameOf:(NSXMLElement *)definition
                         id:(NSString *)elementId
                    context:(WFBpmnReadContext *)context
{
	NSString *ref = [self attr:@"messageRef" of:definition];
	if (ref == nil) {
		[self fail:context error:WFBpmnError(@"%@: message event without messageRef",
			elementId)];
		return nil;
	}
	return [context.messages objectForKey:ref] ?: ref;
}

/* A business rule task that evaluates a decision: camunda:decisionRef,
 * its binding, and where the result goes. */
+ (BOOL)readDecisionTask:(NSXMLElement *)element
                      id:(NSString *)elementId
                    into:(WFDefinitionBuilder *)builder
                 context:(WFBpmnReadContext *)context
{
	NSString *decisionRef = [self attr:@"decisionRef" namespace:WFCamundaNamespace of:element];
	WFFeelExpression *decisionExpression = nil;
	if (WFIsExpressionText(decisionRef)) {
		decisionExpression = [self expressionFrom:decisionRef language:nil
		                                     what:[NSString stringWithFormat:@"%@: camunda:decisionRef", elementId]
		                                  context:context];
		if (decisionExpression == nil) {
			return NO;
		}
	}
	NSDictionary *mappings = @{ @"resultList": @(WFDecisionResultMappingResultList),
		@"singleEntry": @(WFDecisionResultMappingSingleEntry),
		@"singleResult": @(WFDecisionResultMappingSingleResult),
		@"collectEntries": @(WFDecisionResultMappingCollectEntries) };
	NSString *mapping = [self attr:@"mapDecisionResult" namespace:WFCamundaNamespace of:element] ?: @"resultList";
	if ([mappings objectForKey:mapping] == nil) {
		[self fail:context error:WFBpmnError(@"%@: camunda:mapDecisionResult \"%@\" is not supported",
			elementId, mapping)];
		return NO;
	}
	NSString *resultVariable = [self attr:@"resultVariable" namespace:WFCamundaNamespace of:element];
	WFDecisionResultMapping resultMapping = (WFDecisionResultMapping)[[mappings objectForKey:mapping] integerValue];
	if (decisionExpression != nil) {
		[builder addBusinessRuleTask:elementId decisionExpression:decisionExpression
		              resultVariable:resultVariable mapping:resultMapping];
	} else {
		[builder addBusinessRuleTask:elementId decision:decisionRef
		              resultVariable:resultVariable mapping:resultMapping];
	}
	if (![self readTenantOf:element attribute:@"decisionRefTenantId" id:elementId into:builder context:context]) {
		return NO;
	}
	NSString *binding = [self attr:@"decisionRefBinding" namespace:WFCamundaNamespace of:element] ?: @"latest";
	NSString *version = [self attr:@"decisionRefVersion" namespace:WFCamundaNamespace of:element];
	long long number = 0;
	if ([binding isEqualToString:@"deployment"]) {
		[builder setDecisionBinding:WFCalledElementBindingDeployment version:0 forElement:elementId];
	} else if ([binding isEqualToString:@"version"] && WFParseWhole(version, &number) && number > 0) {
		[builder setDecisionBinding:WFCalledElementBindingVersion version:(NSInteger)number forElement:elementId];
	} else if ([binding isEqualToString:@"versionTag"]
	           && [[self attr:@"decisionRefVersionTag" namespace:WFCamundaNamespace of:element] length] > 0) {
		[builder setDecisionVersionTag:[self attr:@"decisionRefVersionTag" namespace:WFCamundaNamespace of:element]
		                    forElement:elementId];
	} else if (![binding isEqualToString:@"latest"]) {
		[self fail:context error:WFBpmnError(
			@"%@: camunda:decisionRefBinding \"%@\" is not supported; use latest, deployment, version with a whole camunda:decisionRefVersion, or versionTag with camunda:decisionRefVersionTag",
			elementId, binding)];
		return NO;
	}
	return YES;
}

/* camunda:calledElementTenantId or camunda:decisionRefTenantId: a tenant
 * id, or an expression. */
+ (BOOL)readTenantOf:(NSXMLElement *)element
           attribute:(NSString *)attribute
                  id:(NSString *)elementId
                into:(WFDefinitionBuilder *)builder
             context:(WFBpmnReadContext *)context
{
	NSString *tenant = [self trimmed:[self attr:attribute namespace:WFCamundaNamespace of:element]];
	if (tenant == nil) {
		return YES;
	}
	if ([tenant length] == 0) {
		[self fail:context error:WFBpmnError(@"%@: camunda:%@ is empty", elementId, attribute)];
		return NO;
	}
	WFFeelExpression *expression = nil;
	if (WFIsExpressionText(tenant)) {
		expression = [self expressionFrom:tenant language:nil
		                             what:[NSString stringWithFormat:@"%@: camunda:%@", elementId, attribute]
		                          context:context];
		if (expression == nil) {
			return NO;
		}
	}
	[builder setTenantId:expression != nil ? nil : tenant expression:expression forElement:elementId];
	return YES;
}

+ (BOOL)readCall:(NSXMLElement *)element
              id:(NSString *)elementId
            into:(WFDefinitionBuilder *)builder
         context:(WFBpmnReadContext *)context
{
	NSUInteger reported = [context.problems count];
	/* camunda:caseRef calls a case, with Camunda's case attributes in
	 * place of the process's. */
	NSString *caseRef = [self attr:@"caseRef" namespace:WFCamundaNamespace of:element];
	BOOL callsCase = caseRef != nil;
	if (callsCase && [self attr:@"calledElement" of:element] != nil) {
		[self fail:context error:WFBpmnError(
			@"%@: a call activity calls a process (calledElement) or a case (camunda:caseRef), not both", elementId)];
		return NO;
	}
	NSString *called = [self trimmed:callsCase ? caseRef : [self attr:@"calledElement" of:element]];
	if ([called length] == 0) {
		[self fail:context error:callsCase
			? WFBpmnError(@"%@: camunda:caseRef is empty", elementId)
			: WFBpmnError(@"%@: a call activity needs calledElement, the key of a process", elementId)];
		return NO;
	}
	NSString *what = callsCase ? @"camunda:caseRef" : @"calledElement";
	if (WFIsExpressionText(called)) {
		WFFeelExpression *expression = [self expressionFrom:called language:nil
		                                               what:[NSString stringWithFormat:@"%@: %@", elementId, what]
		                                            context:context];
		if (expression == nil) {
			return NO;
		}
		[builder addCallActivity:elementId calledElementExpression:expression];
	} else {
		[builder addCallActivity:elementId calledElement:called];
	}
	if (callsCase) {
		[builder setCallsCase:YES forElement:elementId];
	}
	if (![self readTenantOf:element attribute:callsCase ? @"caseTenantId" : @"calledElementTenantId" id:elementId
	                   into:builder context:context]) {
		return NO;
	}
	if (callsCase) {
		return [self readCaseCall:element id:elementId into:builder context:context]
			&& [context.problems count] == reported;
	}
	NSString *mappingClass = [self attr:@"variableMappingClass" namespace:WFCamundaNamespace of:element];
	NSString *mappingExpression = [self attr:@"variableMappingDelegateExpression" namespace:WFCamundaNamespace
	                                      of:element];
	if (mappingClass != nil) {
		[builder setVariableMapping:[WFDelegateReference referenceToClass:mappingClass fields:@[]]
		                 forElement:elementId];
	} else if (mappingExpression != nil) {
		NSString *name = [self delegateNameIn:mappingExpression attribute:@"camunda:variableMappingDelegateExpression"
		                                   id:elementId context:context];
		if (name == nil) {
			return NO;
		}
		[builder setVariableMapping:[WFDelegateReference referenceToDelegate:name fields:@[]] forElement:elementId];
	}

	NSString *binding = [self attr:@"calledElementBinding" namespace:WFCamundaNamespace of:element];
	if ([binding isEqualToString:@"deployment"]) {
		[builder setBinding:WFCalledElementBindingDeployment version:0 forElement:elementId];
	} else if ([binding isEqualToString:@"version"]) {
		NSString *text = [self attr:@"calledElementVersion" namespace:WFCamundaNamespace of:element];
		long long version = 0;
		if (text == nil || !WFParseWhole(text, &version) || version < 1) {
			[self fail:context error:WFBpmnError(
				@"%@: the version binding needs camunda:calledElementVersion, a version number",
				elementId)];
			return NO;
		}
		[builder setBinding:WFCalledElementBindingVersion version:(NSInteger)version
		         forElement:elementId];
	} else if ([binding isEqualToString:@"versionTag"]) {
		NSString *tag = [self attr:@"calledElementVersionTag" namespace:WFCamundaNamespace of:element];
		if ([tag length] == 0) {
			[self fail:context error:WFBpmnError(
				@"%@: the versionTag binding needs camunda:calledElementVersionTag", elementId)];
			return NO;
		}
		[builder setVersionTag:tag forElement:elementId];
	} else if (binding != nil && ![binding isEqualToString:@"latest"]) {
		[self fail:context error:WFBpmnError(
			@"%@: camunda:calledElementBinding \"%@\" is not supported", elementId, binding)];
		return NO;
	}

	NSXMLElement *extensions = [self child:element named:@"extensionElements"];
	for (NSXMLElement *extension in [self children:extensions of:WFCamundaNamespace]) {
		NSString *kind = [extension localName];
		BOOL input = [kind isEqualToString:@"in"];
		if (!input && ![kind isEqualToString:@"out"]) {
			continue;
		}
		WFVariableMapping *mapping = [self mappingFrom:extension input:input id:elementId
		                                       context:context];
		if (mapping == nil) {
			return NO;
		}
		if (input) {
			[builder addInput:mapping forElement:elementId];
		} else {
			[builder addOutput:mapping forElement:elementId];
		}
	}
	return [context.problems count] == reported;
}

/* A call activity calling a case: camunda:caseBinding and caseVersion,
 * and its camunda:in and camunda:out. */
+ (BOOL)readCaseCall:(NSXMLElement *)element
                  id:(NSString *)elementId
                into:(WFDefinitionBuilder *)builder
             context:(WFBpmnReadContext *)context
{
	for (NSString *processOnly in @[ @"variableMappingClass", @"variableMappingDelegateExpression",
	                                 @"calledElementBinding", @"calledElementVersion", @"calledElementVersionTag",
	                                 @"calledElementTenantId" ]) {
		if ([self attr:processOnly namespace:WFCamundaNamespace of:element] != nil) {
			[self fail:context error:WFBpmnError(@"%@: camunda:%@ is for calling a process, not a case",
				elementId, processOnly)];
			return NO;
		}
	}
	NSString *binding = [self attr:@"caseBinding" namespace:WFCamundaNamespace of:element];
	if ([binding isEqualToString:@"deployment"]) {
		[builder setBinding:WFCalledElementBindingDeployment version:0 forElement:elementId];
	} else if ([binding isEqualToString:@"version"]) {
		NSString *text = [self attr:@"caseVersion" namespace:WFCamundaNamespace of:element];
		long long version = 0;
		if (text == nil || !WFParseWhole(text, &version) || version < 1) {
			[self fail:context error:WFBpmnError(
				@"%@: the version binding needs camunda:caseVersion, a version number", elementId)];
			return NO;
		}
		[builder setBinding:WFCalledElementBindingVersion version:(NSInteger)version forElement:elementId];
	} else if (binding != nil && ![binding isEqualToString:@"latest"]) {
		[self fail:context error:WFBpmnError(@"%@: camunda:caseBinding \"%@\" is not supported", elementId, binding)];
		return NO;
	}
	NSXMLElement *extensions = [self child:element named:@"extensionElements"];
	for (NSXMLElement *extension in [self children:extensions of:WFCamundaNamespace]) {
		NSString *kind = [extension localName];
		BOOL input = [kind isEqualToString:@"in"];
		if (!input && ![kind isEqualToString:@"out"]) {
			continue;
		}
		WFVariableMapping *mapping = [self mappingFrom:extension input:input id:elementId context:context];
		if (mapping == nil) {
			return NO;
		}
		if (input) {
			[builder addInput:mapping forElement:elementId];
		} else {
			[builder addOutput:mapping forElement:elementId];
		}
	}
	return YES;
}

+ (WFVariableMapping *)mappingFrom:(NSXMLElement *)extension
                             input:(BOOL)input
                                id:(NSString *)elementId
                           context:(WFBpmnReadContext *)context
{
	WFVariableMapping *mapping = [self plainMappingFrom:extension input:input id:elementId context:context];
	return [[self attr:@"local" of:extension] isEqualToString:@"true"] ? [mapping localMapping] : mapping;
}

+ (WFVariableMapping *)plainMappingFrom:(NSXMLElement *)extension
                                  input:(BOOL)input
                                     id:(NSString *)elementId
                                context:(WFBpmnReadContext *)context
{
	NSString *kind = input ? @"camunda:in" : @"camunda:out";
	NSString *businessKey = [self attr:@"businessKey" of:extension];
	if (businessKey != nil) {
		NSString *compact = [[businessKey componentsSeparatedByCharactersInSet:
			[NSCharacterSet whitespaceAndNewlineCharacterSet]] componentsJoinedByString:@""];
		if (!input || !([compact isEqualToString:WFBusinessKeyExpression]
		                || [compact isEqualToString:@"${execution.processBusinessKey}"])) {
			[self fail:context error:WFBpmnError(
				@"%@: %@ businessKey can only pass the calling instance's business key on (%@)",
				elementId, kind, WFBusinessKeyExpression)];
			return nil;
		}
		return [WFVariableMapping businessKey];
	}
	if ([[self attr:@"variables" of:extension] isEqualToString:@"all"]) {
		return [WFVariableMapping allVariables];
	}
	NSString *source = [self attr:@"source" of:extension];
	NSString *sourceExpression = [self attr:@"sourceExpression" of:extension];
	NSString *target = [self attr:@"target" of:extension];
	if (([source length] == 0 && [sourceExpression length] == 0) || [target length] == 0) {
		[self fail:context error:WFBpmnError(
			@"%@: %@ needs source or sourceExpression and target, variables=\"all\" or businessKey",
			elementId, kind)];
		return nil;
	}
	if ([source length] == 0) {
		WFFeelExpression *expression = [self expressionFrom:sourceExpression language:nil
		                                               what:[NSString stringWithFormat:@"%@: %@ sourceExpression",
		                                                     elementId, kind]
		                                            context:context];
		return expression != nil ? [WFVariableMapping mappingFromExpression:expression to:target] : nil;
	}
	return [WFVariableMapping mappingFrom:source to:target];
}

+ (BOOL)readNode:(NSXMLElement *)element
            name:(NSString *)name
              id:(NSString *)elementId
            into:(WFDefinitionBuilder *)builder
         context:(WFBpmnReadContext *)context
{
	NSUInteger reported = [context.problems count];
	BOOL isEvent = [name hasSuffix:@"Event"];
	NSXMLElement *definition = nil;
	NSString *trigger = nil;
	if (isEvent && [[self eventDefinitionsOf:element] count] > 1) {
		return [self readMultiple:element name:name id:elementId into:builder context:context];
	}
	if (isEvent) {
		NSString *unsupported = nil;
		definition = [self eventDefinitionOf:element unsupported:&unsupported];
		if (unsupported != nil) {
			[self fail:context error:WFBpmnError(@"%@: %@ is not supported yet",
				elementId, unsupported)];
			return NO;
		}
		trigger = [definition localName];
	}
	BOOL message = [trigger isEqualToString:@"messageEventDefinition"];
	BOOL timer = [trigger isEqualToString:@"timerEventDefinition"];
	BOOL errorTrigger = [trigger isEqualToString:@"errorEventDefinition"];
	BOOL signal = [trigger isEqualToString:@"signalEventDefinition"];
	BOOL terminate = [trigger isEqualToString:@"terminateEventDefinition"];
	BOOL escalation = [trigger isEqualToString:@"escalationEventDefinition"];
	BOOL compensate = [trigger isEqualToString:@"compensateEventDefinition"];
	BOOL link = [trigger isEqualToString:@"linkEventDefinition"];
	BOOL cancel = [trigger isEqualToString:@"cancelEventDefinition"];
	NSString *linkName = link ? [self attr:@"name" of:definition] : nil;
	if (link && [linkName length] == 0) {
		[self fail:context error:WFBpmnError(@"%@: link event without a name", elementId)];
		return NO;
	}
	WFEventCondition *condition = nil;
	if ([trigger isEqualToString:@"conditionalEventDefinition"]) {
		condition = [self conditionOf:definition id:elementId context:context];
		if (condition == nil) {
			return NO;
		}
	}
	NSString *escalationCode = nil;
	if (escalation) {
		NSString *ref = [self attr:@"escalationRef" of:definition];
		escalationCode = ref == nil ? nil : ([context.escalations objectForKey:ref] ?: ref);
	}
	NSString *errorCode = nil;
	if (errorTrigger) {
		NSString *ref = [self attr:@"errorRef" of:definition];
		errorCode = ref == nil ? nil : ([context.errors objectForKey:ref] ?: ref);
	}
	BOOL goesOn = compensate && [[self attr:@"waitForCompletion" of:definition] isEqualToString:@"false"];
	NSString *signalName = nil;
	if (signal) {
		NSString *ref = [self attr:@"signalRef" of:definition];
		if (ref == nil) {
			[self fail:context error:WFBpmnError(@"%@: signal event without signalRef", elementId)];
			return NO;
		}
		signalName = [context.signals objectForKey:ref] ?: ref;
	}

	if ([name isEqualToString:@"startEvent"]) {
		if (message) {
			NSString *messageName = [self messageNameOf:definition id:elementId context:context];
			[builder addMessageStart:elementId message:messageName];
		} else if (timer) {
			[[builder addTimerStart:elementId duration:0]
				setTimer:[self timerOf:definition id:elementId context:context] forElement:elementId];
		} else if (signal) {
			[builder addSignalStart:elementId signal:signalName];
		} else if (errorTrigger) {
			if (!context.inEventSubProcess) {
				[self fail:context error:WFBpmnError(
					@"%@: an error start event can only start an event subprocess", elementId)];
				return NO;
			}
			[builder addErrorStart:elementId errorRef:errorCode];
		} else if (escalation) {
			if (!context.inEventSubProcess) {
				[self fail:context error:WFBpmnError(
					@"%@: an escalation start event can only start an event subprocess", elementId)];
				return NO;
			}
			[builder addEscalationStart:elementId code:escalationCode];
		} else if (compensate) {
			if (!context.inEventSubProcess) {
				[self fail:context error:WFBpmnError(
					@"%@: a compensation start event can only start an event subprocess", elementId)];
				return NO;
			}
			[builder addCompensationStart:elementId];
		} else if (condition != nil) {
			[[builder addConditionalStart:elementId condition:@"true"]
				setCondition:condition forElement:elementId];
		} else {
			[builder addStart:elementId];
		}
		if ([[self attr:@"isInterrupting" of:element] isEqualToString:@"false"]) {
			[builder setInterrupting:NO forElement:elementId];
		}
	} else if ([name isEqualToString:@"endEvent"]) {
		if (message) {
			[builder addMessageEnd:elementId
			               message:[self messageNameOf:definition id:elementId context:context]];
		} else if (signal) {
			[builder addSignalEnd:elementId signal:signalName];
		} else if (terminate) {
			[builder addTerminateEnd:elementId];
		} else if (errorTrigger) {
			[builder addErrorEnd:elementId errorRef:errorCode];
		} else if (escalation) {
			[builder addEscalationEnd:elementId code:escalationCode];
		} else if (compensate) {
			[builder addCompensationEnd:elementId activity:[self attr:@"activityRef" of:definition]];
			[builder setWaitForCompletion:!goesOn forElement:elementId];
		} else if (cancel) {
			if (!context.inTransaction) {
				[self fail:context error:WFBpmnError(
					@"%@: a cancel end event can only be in a transaction", elementId)];
				return NO;
			}
			[builder addCancelEnd:elementId];
		} else if (definition != nil) {
			[self fail:context error:WFBpmnError(
				@"%@: %@ end events are not supported yet", elementId, trigger)];
		} else {
			[builder addEnd:elementId];
		}
	} else if ([name isEqualToString:@"intermediateCatchEvent"]) {
		if (message) {
			[builder addMessageCatch:elementId
			                 message:[self messageNameOf:definition id:elementId context:context]];
		} else if (timer) {
			[[builder addTimerCatch:elementId duration:0]
				setTimer:[self timerOf:definition id:elementId context:context] forElement:elementId];
		} else if (signal) {
			[builder addSignalCatch:elementId signal:signalName];
		} else if (link) {
			[builder addLinkCatch:elementId link:linkName];
		} else if (condition != nil) {
			[[builder addConditionalCatch:elementId condition:@"true"]
				setCondition:condition forElement:elementId];
		} else {
			[self fail:context error:WFBpmnError(
				@"%@: a catch event needs a message, timer, signal, link or condition", elementId)];
		}
	} else if ([name isEqualToString:@"intermediateThrowEvent"]) {
		if (message) {
			[builder addMessageThrow:elementId
			                 message:[self messageNameOf:definition id:elementId context:context]];
		} else if (signal) {
			[builder addSignalThrow:elementId signal:signalName];
		} else if (escalation) {
			[builder addEscalationThrow:elementId code:escalationCode];
		} else if (compensate) {
			[builder addCompensationThrow:elementId activity:[self attr:@"activityRef" of:definition]];
			[builder setWaitForCompletion:!goesOn forElement:elementId];
		} else if (link) {
			[builder addLinkThrow:elementId link:linkName];
		} else if (definition == nil) {
			[builder addIntermediateThrow:elementId];
		} else {
			[self fail:context error:WFBpmnError(
				@"%@: only message, signal, escalation, compensation, link and none throw events are supported",
				elementId)];
		}
	} else if ([name isEqualToString:@"boundaryEvent"]) {
		NSString *host = [self attr:@"attachedToRef" of:element];
		BOOL interrupting = ![[self attr:@"cancelActivity" of:element]
			isEqualToString:@"false"];
		if (message) {
			[builder addBoundaryMessage:elementId
			                     onTask:host
			                    message:[self messageNameOf:definition id:elementId context:context]
			               interrupting:interrupting];
		} else if (timer) {
			[[builder addBoundaryTimer:elementId onTask:host duration:0 interrupting:interrupting]
				setTimer:[self timerOf:definition id:elementId context:context] forElement:elementId];
		} else if (signal) {
			[builder addBoundarySignal:elementId onTask:host signal:signalName
			              interrupting:interrupting];
		} else if (errorTrigger) {
			[builder addBoundaryError:elementId onTask:host errorRef:errorCode interrupting:YES];
		} else if (escalation) {
			[builder addBoundaryEscalation:elementId onTask:host code:escalationCode
			                  interrupting:interrupting];
		} else if (compensate) {
			/* Its handler comes from the association, read with the scope. */
			[builder addBoundaryCompensation:elementId onTask:host handler:nil];
		} else if (cancel) {
			[builder addBoundaryCancel:elementId onTask:host];
			if (!interrupting) {
				[builder setInterrupting:NO forElement:elementId];
			}
		} else if (condition != nil) {
			[[builder addBoundaryConditional:elementId onTask:host condition:@"true"
			                    interrupting:interrupting]
				setCondition:condition forElement:elementId];
		} else {
			[self fail:context error:WFBpmnError(
				@"%@: a boundary event needs a message, timer, signal, error, escalation, compensation, cancel or condition",
				elementId)];
		}
	} else if ([name isEqualToString:@"userTask"]) {
		[builder addUserTask:elementId name:[self attr:@"name" of:element] ?: elementId assignee:nil];
		NSMutableDictionary *assignment = [NSMutableDictionary dictionary];
		for (NSString *key in @[ @"assignee", @"candidateUsers", @"candidateGroups", @"dueDate",
		                         @"followUpDate", @"priority" ]) {
			NSString *value = [self attr:key namespace:WFCamundaNamespace of:element];
			if (value != nil) {
				[assignment setObject:value forKey:key];
			}
		}
		if ([assignment count] > 0) {
			[builder setAssignment:assignment forElement:elementId];
		}
	} else if (([name isEqualToString:@"serviceTask"] || [name isEqualToString:@"sendTask"]
	            || [name isEqualToString:@"businessRuleTask"])
	           && ([self attr:@"class" namespace:WFCamundaNamespace of:element] != nil
	               || [self attr:@"delegateExpression" namespace:WFCamundaNamespace of:element] != nil
	               || [self attr:@"expression" namespace:WFCamundaNamespace of:element] != nil)) {
		WFDelegateReference *delegate = [self delegateOf:element
		                                        fieldsIn:[self child:element named:@"extensionElements"]
		                                              id:elementId
		                                         context:context];
		if (delegate == nil) {
			return NO;
		}
		WFTaskKind kind = [name isEqualToString:@"serviceTask"] ? WFTaskKindService
			: [name isEqualToString:@"sendTask"] ? WFTaskKindSend : WFTaskKindBusinessRule;
		if (kind == WFTaskKindSend) {
			[builder addSendTask:elementId action:nil];
		} else if (kind == WFTaskKindBusinessRule) {
			[builder addBusinessRuleTask:elementId action:nil];
		} else {
			[builder addServiceTask:elementId action:nil];
		}
		[builder setDelegate:delegate forElement:elementId];
	} else if ([name isEqualToString:@"serviceTask"]) {
		NSString *type = [self attr:@"type" namespace:WFCamundaNamespace of:element];
		NSString *topic = [self attr:@"topic" namespace:WFCamundaNamespace of:element];
		if (![type isEqualToString:@"external"] || topic == nil) {
			[self fail:context error:WFBpmnError(
				@"%@: service tasks are external tasks (camunda:type=\"external\" with a camunda:topic) or run a delegate (camunda:class, camunda:delegateExpression)",
				elementId)];
			return NO;
		}
		[builder addServiceTask:elementId action:topic];
	} else if ([name isEqualToString:@"businessRuleTask"]
	           && [self attr:@"decisionRef" namespace:WFCamundaNamespace of:element] != nil) {
		return [self readDecisionTask:element id:elementId into:builder context:context];
	} else if ([name isEqualToString:@"sendTask"] || [name isEqualToString:@"businessRuleTask"]) {
		NSString *type = [self attr:@"type" namespace:WFCamundaNamespace of:element];
		NSString *topic = [self attr:@"topic" namespace:WFCamundaNamespace of:element];
		if (![type isEqualToString:@"external"] || topic == nil) {
			[self fail:context error:WFBpmnError(
				@"%@: %@ (camunda:type=\"external\" with a camunda:topic)", elementId,
				[name isEqualToString:@"sendTask"] ? @"send tasks must be external tasks"
					: @"business rule tasks call a decision (camunda:decisionRef) or are external tasks")];
			return NO;
		}
		if ([name isEqualToString:@"sendTask"]) {
			[builder addSendTask:elementId action:topic];
		} else {
			[builder addBusinessRuleTask:elementId action:topic];
		}
	} else if ([name isEqualToString:@"receiveTask"]) {
		NSString *messageName = [self messageNameOf:element id:elementId context:context];
		if (messageName == nil) {
			return NO;
		}
		[builder addReceiveTask:elementId message:messageName];
		if ([[self attr:@"instantiate" of:element] isEqualToString:@"true"]) {
			if (context.inEmbeddedSubProcess || context.inEventSubProcess) {
				[self fail:context error:WFBpmnError(
					@"%@: only a process's own receive task can instantiate it", elementId)];
				return NO;
			}
			[builder setInstantiate:YES forElement:elementId];
		}
	} else if ([name isEqualToString:@"manualTask"]) {
		[builder addManualTask:elementId];
	} else if ([name isEqualToString:@"task"]) {
		[builder addTask:elementId];
	} else if ([name isEqualToString:@"scriptTask"]) {
		NSString *action = [self attr:@"action" namespace:WFBpmnExtensionNamespace of:element];
		if (action == nil) {
			[self fail:context error:WFBpmnError(
				@"%@: script tasks run an action named by wf:action; script text is not supported",
				elementId)];
			return NO;
		}
		[builder addScriptTask:elementId action:action];
	} else if ([name isEqualToString:@"exclusiveGateway"]) {
		[builder addExclusive:elementId defaultFlow:[self attr:@"default" of:element]];
	} else if ([name isEqualToString:@"inclusiveGateway"]) {
		[builder addInclusive:elementId defaultFlow:[self attr:@"default" of:element]];
	} else if ([name isEqualToString:@"parallelGateway"]) {
		[builder addParallel:elementId];
	} else if ([name isEqualToString:@"eventBasedGateway"]) {
		[builder addEventBased:elementId];
	} else if ([name isEqualToString:@"complexGateway"]) {
		NSXMLElement *activation = [self child:element named:@"activationCondition"];
		WFFeelExpression *condition = nil;
		if (activation != nil && [[self trimmed:[activation stringValue]] length] > 0) {
			condition = [self expressionFrom:[activation stringValue] language:[self attr:@"language" of:activation]
			                            what:[NSString stringWithFormat:@"%@: activation condition", elementId]
			                         context:context];
			if (condition == nil) {
				return NO;
			}
		}
		[builder addComplex:elementId activationCondition:condition defaultFlow:[self attr:@"default" of:element]];
	} else if ([name isEqualToString:@"callActivity"]) {
		return [self readCall:element id:elementId into:builder context:context];
	} else if ([name isEqualToString:@"subProcess"] || [name isEqualToString:@"transaction"]
	           || [name isEqualToString:@"adHocSubProcess"]) {
		/* A transaction's method (#Compensate, #Store, #Image) is not read:
		 * it is always compensated. */
		BOOL transaction = [name isEqualToString:@"transaction"];
		BOOL triggered = !transaction && [[self attr:@"triggeredByEvent" of:element] isEqualToString:@"true"];
		WFDefinitionBuilder *inner =
			[WFDefinitionBuilder process:elementId
			                        name:[self attr:@"name" of:element] ?: elementId];
		inner.eventSubProcess = triggered;
		BOOL adHoc = [name isEqualToString:@"adHocSubProcess"];
		inner.adHoc = adHoc;
		BOOL outer = context.inEventSubProcess;
		BOOL outerTransaction = context.inTransaction;
		BOOL outerEmbedded = context.inEmbeddedSubProcess;
		context.inEventSubProcess = triggered;
		context.inTransaction = transaction;
		context.inEmbeddedSubProcess = !triggered;
		NSUInteger before = [context.problems count];
		[self readScope:element into:inner context:context];
		context.inEventSubProcess = outer;
		context.inTransaction = outerTransaction;
		context.inEmbeddedSubProcess = outerEmbedded;
		/* What is wrong inside it is said of what it is about. */
		WFProcessDefinition *scope = [context.problems count] == before
			? [inner buildCollecting:context.problems unread:context.unread] : nil;
		if (scope == nil) {
			context.error = context.error ?: [context.problems objectAtIndex:before];
			[context.unread addObject:elementId];
			return NO;
		}
		if (adHoc) {
			NSString *ordering = [self attr:@"ordering" of:element] ?: @"Parallel";
			if (![ordering isEqualToString:@"Parallel"] && ![ordering isEqualToString:@"Sequential"]) {
				[self fail:context error:WFBpmnError(@"%@: ordering \"%@\" is not Parallel or Sequential",
					elementId, ordering)];
				return NO;
			}
			NSXMLElement *conditionElement = [self child:element named:@"completionCondition"];
			WFFeelExpression *condition = nil;
			if (conditionElement != nil) {
				condition = [self expressionFrom:[conditionElement stringValue]
				                        language:[self attr:@"language" of:conditionElement]
				                            what:[NSString stringWithFormat:@"%@: completion condition", elementId]
				                         context:context];
				if (condition == nil) {
					return NO;
				}
			}
			[builder addAdHocSubProcess:elementId
			                       name:[self attr:@"name" of:element] ?: elementId
			                      inner:scope
			                 sequential:[ordering isEqualToString:@"Sequential"]
			   cancelRemainingInstances:![[self attr:@"cancelRemainingInstances" of:element] isEqualToString:@"false"]
			        completionCondition:condition];
		} else if (transaction) {
			[builder addTransaction:elementId
			                   name:[self attr:@"name" of:element] ?: elementId
			                  inner:scope];
		} else if (triggered) {
			[builder addEventSubProcess:elementId
			                       name:[self attr:@"name" of:element] ?: elementId
			                      inner:scope];
		} else {
			[builder addSubProcess:elementId
			                  name:[self attr:@"name" of:element] ?: elementId
			                 inner:scope];
		}
	} else {
		[self fail:context error:WFBpmnError(@"%@: %@ is not supported yet",
			elementId, name)];
		return NO;
	}
	return [context.problems count] == reported;
}

/*
 * An expression's language: `${...}` (or `#{...}`) is the Camunda 7
 * expression syntax, read as the subset WFFeelExpression takes, a
 * leading `=` marks FEEL as Camunda 8 writes it, and otherwise the
 * expression's own language attribute or the document's
 * expressionLanguage decides. A document that names none is read as FEEL:
 * the specification's default, XPath, is not supported. what says which
 * expression it is, for errors.
 */
+ (WFFeelExpression *)expressionFrom:(NSString *)source
                            language:(NSString *)language
                                what:(NSString *)what
                             context:(WFBpmnReadContext *)context
{
	NSString *text = [self trimmed:source];
	language = language ?: context.expressionLanguage;
	BOOL camunda7 = ([text hasPrefix:@"${"] || [text hasPrefix:@"#{"]) && [text hasSuffix:@"}"];
	if (camunda7) {
		text = [text substringWithRange:NSMakeRange(2, [text length] - 3)];
	} else if ([text hasPrefix:@"="]) {
		text = [text substringFromIndex:1];
	} else if ([language isEqualToString:WFXPathLanguage]) {
		[self fail:context error:WFBpmnError(@"%@: XPath is not supported", what)];
		return nil;
	}
	NSError *parseError = nil;
	WFFeelExpression *expression = camunda7
		? [WFFeelExpression expressionWithCamunda7String:text error:&parseError]
		: [WFFeelExpression expressionWithString:text error:&parseError];
	if (expression == nil) {
		[self fail:context error:WFBpmnError(@"%@ %@", what, [parseError localizedDescription])];
	}
	return expression;
}

+ (id<WFCondition>)conditionFrom:(NSXMLElement *)expression
                            flow:(NSString *)flowId
                         context:(WFBpmnReadContext *)context
{
	return [self expressionFrom:[expression stringValue]
	                   language:[self attr:@"language" of:expression]
	                       what:[NSString stringWithFormat:@"%@: condition", flowId]
	                    context:context];
}

+ (BOOL)readLoop:(NSXMLElement *)loop
              id:(NSString *)elementId
            into:(WFDefinitionBuilder *)builder
         context:(WFBpmnReadContext *)context
{
	NSUInteger reported = [context.problems count];
	/* BPMN's own form of the collection and the element variable, and the
	 * only form of the output: loopDataInputRef names the collection, and
	 * the data items name what an instance sees and gives. */
	NSString *inputRef = [self trimmed:[[self child:loop named:@"loopDataInputRef"] stringValue]];
	NSString *inputItem = [self dataItemName:[self child:loop named:@"inputDataItem"]];
	NSString *outputRef = [self trimmed:[[self child:loop named:@"loopDataOutputRef"] stringValue]];
	NSString *outputItem = [self dataItemName:[self child:loop named:@"outputDataItem"]];
	NSString *collectionText = [self attr:@"collection" namespace:WFCamundaNamespace of:loop];
	NSString *elementVariable = [self attr:@"elementVariable" namespace:WFCamundaNamespace of:loop];
	if (([inputRef length] > 0 && collectionText != nil) || (inputItem != nil && elementVariable != nil)) {
		[self fail:context error:WFBpmnError(
			@"%@: give the collection and the element variable as camunda:collection and camunda:elementVariable or as loopDataInputRef and inputDataItem, not both",
			elementId)];
		return NO;
	}
	if ([inputRef length] > 0) {
		collectionText = inputRef;
	}
	elementVariable = elementVariable ?: inputItem;
	WFFeelExpression *cardinality = nil;
	WFFeelExpression *collection = nil;
	WFFeelExpression *completion = nil;
	NSXMLElement *cardinalityElement = [self child:loop named:@"loopCardinality"];
	if (cardinalityElement != nil) {
		cardinality = [self expressionFrom:[cardinalityElement stringValue]
		                          language:[self attr:@"language" of:cardinalityElement]
		                              what:[NSString stringWithFormat:@"%@: loop cardinality", elementId]
		                           context:context];
	}
	if (collectionText != nil) {
		collection = [self expressionFrom:collectionText
		                         language:nil
		                             what:[NSString stringWithFormat:@"%@: collection", elementId]
		                          context:context];
	}
	NSXMLElement *completionElement = [self child:loop named:@"completionCondition"];
	if (completionElement != nil) {
		completion = [self expressionFrom:[completionElement stringValue]
		                         language:[self attr:@"language" of:completionElement]
		                             what:[NSString stringWithFormat:@"%@: completion condition", elementId]
		                          context:context];
	}
	if ([context.problems count] > reported) {
		return NO;
	}
	BOOL sequential = [[self attr:@"isSequential" of:loop] isEqualToString:@"true"];
	NSString *exclusive = [self attr:@"exclusive" namespace:WFCamundaNamespace of:loop];
	[builder setMultiInstance:[[WFMultiInstance alloc] initSequential:sequential
		loopCardinality:cardinality
		     collection:collection
		elementVariable:elementVariable
		completionCondition:completion
		outputCollection:[outputRef length] > 0 ? outputRef : nil
		   outputElement:outputItem
		     asyncBefore:[[self attr:@"asyncBefore" namespace:WFCamundaNamespace of:loop] isEqualToString:@"true"]
		      asyncAfter:[[self attr:@"asyncAfter" namespace:WFCamundaNamespace of:loop] isEqualToString:@"true"]
		       exclusive:exclusive == nil || [exclusive isEqualToString:@"true"]]
	               forElement:elementId];
	return [self readBehaviorOf:loop id:elementId into:builder context:context];
}

/* The element with that id in the document, if there is one. */
+ (NSXMLElement *)elementWithId:(NSString *)elementId under:(NSXMLElement *)element
{
	if ([[self attr:@"id" of:element] isEqualToString:elementId]) {
		return element;
	}
	for (NSXMLNode *child in [element children]) {
		if ([child kind] == NSXMLElementKind) {
			NSXMLElement *found = [self elementWithId:elementId under:(NSXMLElement *)child];
			if (found != nil) {
				return found;
			}
		}
	}
	return nil;
}

/* An implicit throw event -- a complex behavior's event, or a throw event
 * made of the none or one behavior's event definition -- read as a throw
 * event of that id. */
+ (BOOL)readImplicitEvent:(NSXMLElement *)event
                       id:(NSString *)eventId
                 activity:(NSString *)elementId
                     into:(WFDefinitionBuilder *)builder
                  context:(WFBpmnReadContext *)context
{
	NSArray *definitions = [self eventDefinitionsOf:event];
	NSString *kind = [[definitions firstObject] localName];
	if ([definitions count] != 1 || !([kind isEqualToString:@"signalEventDefinition"]
	                                  || [kind isEqualToString:@"messageEventDefinition"]
	                                  || [kind isEqualToString:@"escalationEventDefinition"])) {
		[self fail:context error:WFBpmnError(
			@"%@: a multi-instance activity's behavior throws a signal, message or escalation", elementId)];
		return NO;
	}
	return [self readNode:event name:@"intermediateThrowEvent" id:eventId into:builder context:context];
}

/* behavior, its event, and the complex behavior definitions. */
+ (BOOL)readBehaviorOf:(NSXMLElement *)loop
                    id:(NSString *)elementId
                  into:(WFDefinitionBuilder *)builder
               context:(WFBpmnReadContext *)context
{
	NSString *text = [self attr:@"behavior" of:loop] ?: @"All";
	NSArray *names = @[ @"All", @"None", @"One", @"Complex" ];
	NSUInteger index = [names indexOfObject:text];
	if (index == NSNotFound) {
		[self fail:context error:WFBpmnError(@"%@: behavior \"%@\" is not All, None, One or Complex", elementId, text)];
		return NO;
	}
	WFMultiInstanceBehavior behavior = (WFMultiInstanceBehavior)index;
	NSString *eventId = nil;
	NSString *ref = behavior == WFMultiInstanceBehaviorNone ? [self attr:@"noneBehaviorEventRef" of:loop]
		: behavior == WFMultiInstanceBehaviorOne ? [self attr:@"oneBehaviorEventRef" of:loop] : nil;
	if (ref != nil) {
		NSRange colon = [ref rangeOfString:@":"];
		NSString *localRef = colon.location == NSNotFound ? ref : [ref substringFromIndex:NSMaxRange(colon)];
		NSXMLElement *definition = [self elementWithId:localRef under:[[loop rootDocument] rootElement]];
		if (definition == nil || ![[definition localName] hasSuffix:@"EventDefinition"]) {
			[self fail:context error:WFBpmnError(@"%@: behavior event %@ is not an event definition", elementId, ref)];
			return NO;
		}
		NSXMLElement *event = [NSXMLElement elementWithName:@"bpmn:intermediateThrowEvent" URI:WFBpmnNamespace];
		[event addChild:[definition copy]];
		eventId = [NSString stringWithFormat:@"%@#behavior", elementId];
		if (![self readImplicitEvent:event id:eventId activity:elementId into:builder context:context]) {
			return NO;
		}
	}
	[builder setMultiInstanceBehavior:behavior event:eventId forElement:elementId];
	NSUInteger i = 0;
	for (NSXMLElement *complex in [self children:loop of:WFBpmnNamespace]) {
		if (![[complex localName] isEqualToString:@"complexBehaviorDefinition"]) {
			continue;
		}
		if (behavior != WFMultiInstanceBehaviorComplex) {
			[self fail:context error:WFBpmnError(
				@"%@: complexBehaviorDefinition is for behavior=\"Complex\"", elementId)];
			return NO;
		}
		NSXMLElement *conditionElement = [self child:complex named:@"condition"];
		NSXMLElement *event = [self child:complex named:@"event"];
		if (conditionElement == nil || event == nil) {
			[self fail:context error:WFBpmnError(
				@"%@: a complexBehaviorDefinition has a condition and an event", elementId)];
			return NO;
		}
		WFFeelExpression *condition = [self expressionFrom:[conditionElement stringValue]
		                                          language:[self attr:@"language" of:conditionElement]
		                                              what:[NSString stringWithFormat:@"%@: complex behavior condition",
		                                                       elementId]
		                                           context:context];
		if (condition == nil) {
			return NO;
		}
		NSString *complexId = [self attr:@"id" of:event]
			?: [NSString stringWithFormat:@"%@#complexBehavior%lu", elementId, (unsigned long)i];
		if (![self readImplicitEvent:event id:complexId activity:elementId into:builder context:context]) {
			return NO;
		}
		[builder addComplexBehavior:condition event:complexId forElement:elementId];
		i++;
	}
	return YES;
}

/* standardLoopCharacteristics: testBefore, loopMaximum and the
 * loopCondition. */
+ (BOOL)readStandardLoop:(NSXMLElement *)loop
                      id:(NSString *)elementId
                    into:(WFDefinitionBuilder *)builder
                 context:(WFBpmnReadContext *)context
{
	NSString *maximumText = [self attr:@"loopMaximum" of:loop];
	NSNumber *maximum = nil;
	if (maximumText != nil) {
		NSScanner *scanner = [NSScanner scannerWithString:maximumText];
		NSInteger value = 0;
		if (![scanner scanInteger:&value] || ![scanner isAtEnd] || value < 0) {
			[self fail:context error:WFBpmnError(@"%@: the loop maximum %@ is not a whole number of zero or more",
				elementId, maximumText)];
			return NO;
		}
		maximum = [NSNumber numberWithInteger:value];
	}
	WFFeelExpression *condition = nil;
	NSXMLElement *conditionElement = [self child:loop named:@"loopCondition"];
	if (conditionElement != nil && [[self trimmed:[conditionElement stringValue]] length] > 0) {
		condition = [self expressionFrom:[conditionElement stringValue]
		                        language:[self attr:@"language" of:conditionElement]
		                            what:[NSString stringWithFormat:@"%@: loop condition", elementId]
		                         context:context];
		if (condition == nil) {
			return NO;
		}
	}
	[builder setMultiInstance:[[WFStandardLoop alloc] initWithCondition:condition
		testBefore:[[self attr:@"testBefore" of:loop] isEqualToString:@"true"] maximum:maximum]
	               forElement:elementId];
	return YES;
}

/* A data input or output's name, or else its id. */
+ (NSString *)dataItemName:(NSXMLElement *)item
{
	return [self attr:@"name" of:item] ?: [self attr:@"id" of:item];
}

+ (void)readFlow:(NSXMLElement *)element
              id:(NSString *)flowId
            into:(WFDefinitionBuilder *)builder
         context:(WFBpmnReadContext *)context
{
	NSString *source = [self attr:@"sourceRef" of:element];
	NSString *target = [self attr:@"targetRef" of:element];
	if (source == nil || target == nil) {
		[self fail:context error:WFBpmnError(@"%@: sequence flow without source or target",
			flowId)];
		return;
	}
	id<WFCondition> condition = nil;
	NSXMLElement *expression = [self child:element named:@"conditionExpression"];
	if (expression != nil && [[self trimmed:[expression stringValue]] length] > 0) {
		condition = [self conditionFrom:expression flow:flowId context:context];
		if (condition == nil) {
			return;
		}
	}
	[builder connect:source to:target flowId:flowId condition:condition];
	[self readListenersOf:element id:flowId into:builder context:context];
	NSString *label = [self attr:@"name" of:element];
	if (label != nil) {
		[builder setName:label forElement:flowId];
	}
	/* An edge names its flow by id: when flows in different scopes share
	 * one, which edge is whose cannot be told. */
	NSXMLElement *edge = [context.flowIds countForObject:flowId] == 1 ? [context.edges objectForKey:flowId] : nil;
	NSMutableArray *waypoints = [NSMutableArray array];
	for (NSXMLElement *waypoint in [self children:edge of:WFBpmnDINodesNamespace]) {
		if ([[waypoint localName] isEqualToString:@"waypoint"]) {
			[waypoints addObject:[NSValue valueWithPoint:NSMakePoint(
				[[self attr:@"x" of:waypoint] doubleValue], [[self attr:@"y" of:waypoint] doubleValue])]];
		}
	}
	if ([waypoints count] >= 2) {
		[builder setWaypoints:waypoints forFlow:flowId];
	}
}

+ (WFProcessDefinition *)definitionFromXMLString:(NSString *)xml
                                           error:(NSError **)error
{
	NSArray *definitions = [self definitionsFromData:
			[xml dataUsingEncoding:NSUTF8StringEncoding]
		error:error];
	return [definitions firstObject];
}

+ (WFProcessDefinition *)definitionFromURL:(NSURL *)url
                                     error:(NSError **)error
{
	NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
	if (data == nil) {
		return nil;
	}
	return [[self definitionsFromData:data error:error] firstObject];
}

@end
