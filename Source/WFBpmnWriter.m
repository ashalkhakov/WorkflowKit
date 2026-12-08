#import "WFBpmn+Internal.h"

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
	WFSet(process, @"camunda:jobPriority", [definition.defaultJobPriority stringValue]);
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
			if (event.initiatorVariable != nil) {
				[attributes addObject:@[ @"camunda:initiator", event.initiatorVariable ]];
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
			if (task.kind != WFTaskKindSend || task.actionKey != nil) {
				[attributes addObject:@[ @"camunda:type", @"external" ]];
				[attributes addObject:@[ @"camunda:topic", task.actionKey ?: @"" ]];
			}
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
		if (task.kind == WFTaskKindSend && task.messageName != nil) {
			[attributes addObject:@[ @"messageRef",
				[self idFor:task.messageName prefix:@"Message_" in:context.messages] ]];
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
	WFSet(element, @"camunda:jobPriority", [node.jobPriority stringValue]);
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
