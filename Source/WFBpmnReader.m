#import "WFBpmn+Internal.h"
#import "WFProcessDefinition+Structure.h"

static NSString * const WFXPathLanguage = @"http://www.w3.org/1999/XPath";

/* A whole number, possibly negative, and nothing else. */
static BOOL
WFParseWhole(NSString *text, long long *value)
{
	NSScanner *scanner = [NSScanner scannerWithString:
		[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
	return [scanner scanLongLong:value] && [scanner isAtEnd];
}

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

/* The camunda: extension element of the name in the element's
 * extensionElements; nil for none. */
+ (NSXMLElement *)camundaExtension:(NSString *)name of:(NSXMLElement *)element
{
	for (NSXMLElement *extension in [self children:[self child:element named:@"extensionElements"]
	                                             of:WFCamundaNamespace]) {
		if ([[extension localName] isEqualToString:name]) {
			return extension;
		}
	}
	return nil;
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
	NSMutableArray *collaborations = [NSMutableArray array];
	NSMutableDictionary *properties = [NSMutableDictionary dictionary];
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
		} else if ([name isEqualToString:@"collaboration"]) {
			[collaborations addObject:element];
		} else if ([name isEqualToString:@"correlationProperty"] && elementId != nil) {
			[properties setObject:element forKey:elementId];
		}
		/* Choreographies are accepted and not run. */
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
	NSDictionary *messageFlows = nil;
	NSDictionary *conversations = nil;
	[self readCollaborations:collaborations processes:processes properties:properties
	            messageFlows:&messageFlows conversations:&conversations context:context];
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
		NSString *jobPriority = [self attr:@"jobPriority" namespace:WFCamundaNamespace of:process];
		if (jobPriority != nil) {
			long long value = 0;
			if (!WFParseWhole(jobPriority, &value)) {
				[self fail:context error:WFBpmnError(
					@"%@: camunda:jobPriority \"%@\" is not a whole number; expressions are not supported yet",
					processId, jobPriority)];
			}
			[builder setDefaultJobPriority:(NSInteger)value];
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
		for (WFMessageFlow *flow in [messageFlows objectForKey:processId]) {
			[builder addMessageFlow:flow];
		}
		for (WFCorrelationProperty *property in [conversations objectForKey:processId]) {
			[builder addCorrelationProperty:property];
		}
		WFProcessDefinition *definition = [builder buildCollecting:problems unread:context.unread];
		if (definition != nil) {
			[definitions addObject:definition];
		}
	}
	[self checkMessageFlowsOf:definitions context:context];
	for (NSUInteger i = before; i < [problems count]; i++) {
		[problems replaceObjectAtIndex:i withObject:WFErrorNamingElement([problems objectAtIndex:i])];
	}
	return definitions;
}

#pragma mark - Collaborations

/* The ids of the element and of everything in it. */
+ (void)collectIdsIn:(NSXMLElement *)element into:(NSMutableSet<NSString *> *)ids
{
	for (NSXMLElement *child in [self children:element of:WFBpmnNamespace]) {
		NSString *childId = [self attr:@"id" of:child];
		if (childId != nil) {
			[ids addObject:childId];
		}
		[self collectIdsIn:child into:ids];
	}
}

/* The correlationKeys anywhere in the collaboration: in it, and in its
 * conversations. */
+ (void)collectKeysIn:(NSXMLElement *)element into:(NSMutableOrderedSet<NSString *> *)propertyIds
{
	for (NSXMLElement *child in [self children:element of:WFBpmnNamespace]) {
		if ([[child localName] isEqualToString:@"correlationKey"]) {
			for (NSXMLElement *ref in [self children:child of:WFBpmnNamespace]) {
				if ([[ref localName] isEqualToString:@"correlationPropertyRef"]) {
					[propertyIds addObject:[self trimmed:[ref stringValue]]];
				}
			}
		} else {
			[self collectKeysIn:child into:propertyIds];
		}
	}
}

/* A correlationProperty and its retrieval expressions, by message. */
+ (WFCorrelationProperty *)correlationProperty:(NSXMLElement *)element context:(WFBpmnReadContext *)context
{
	NSString *propertyId = [self attr:@"id" of:element];
	NSMutableDictionary *retrievals = [NSMutableDictionary dictionary];
	for (NSXMLElement *retrieval in [self children:element of:WFBpmnNamespace]) {
		if (![[retrieval localName] isEqualToString:@"correlationPropertyRetrievalExpression"]) {
			continue;
		}
		NSString *messageRef = [self attr:@"messageRef" of:retrieval];
		NSXMLElement *path = [self child:retrieval named:@"messagePath"];
		if (messageRef == nil || [[self trimmed:[path stringValue]] length] == 0) {
			[self fail:context error:WFBpmnError(
				@"%@: a correlation property's retrieval expression needs a messageRef and a messagePath", propertyId)];
			continue;
		}
		WFFeelExpression *expression = [self expressionFrom:[path stringValue]
		                                           language:[self attr:@"language" of:path]
		                                               what:[NSString stringWithFormat:@"%@: messagePath", propertyId]
		                                            context:context];
		if (expression != nil) {
			[retrievals setObject:expression forKey:[context.messages objectForKey:messageRef] ?: messageRef];
		}
	}
	return [[WFCorrelationProperty alloc] initWithName:[self attr:@"name" of:element] ?: propertyId
	                                        retrievals:retrievals];
}

/*
 * What the collaborations say of the executable processes: the message
 * flows from each one's elements to another's element or pool, and the
 * correlation properties of the conversations each takes part in. A flow
 * from a pool, or to one that is not an executable process of the file,
 * is not the engine's: the delegate hears of what is sent along it.
 */
+ (void)readCollaborations:(NSArray<NSXMLElement *> *)collaborations
                 processes:(NSArray<NSXMLElement *> *)processes
                properties:(NSDictionary<NSString *, NSXMLElement *> *)properties
              messageFlows:(NSDictionary **)messageFlows
             conversations:(NSDictionary **)conversations
                   context:(WFBpmnReadContext *)context
{
	NSMutableDictionary *flowsByProcess = [NSMutableDictionary dictionary];
	NSMutableDictionary *propertiesByProcess = [NSMutableDictionary dictionary];
	*messageFlows = flowsByProcess;
	*conversations = propertiesByProcess;
	if ([collaborations count] == 0) {
		return;
	}
	NSMutableDictionary *processOfElement = [NSMutableDictionary dictionary];
	for (NSXMLElement *process in processes) {
		NSString *processId = [self attr:@"id" of:process];
		NSMutableSet *ids = [NSMutableSet set];
		[self collectIdsIn:process into:ids];
		for (NSString *elementId in ids) {
			if (processId != nil) {
				[processOfElement setObject:processId forKey:elementId];
			}
		}
	}
	NSMutableSet *processIds = [NSMutableSet set];
	for (NSXMLElement *process in processes) {
		NSString *processId = [self attr:@"id" of:process];
		if (processId != nil) {
			[processIds addObject:processId];
		}
	}
	for (NSXMLElement *collaboration in collaborations) {
		NSMutableDictionary *pools = [NSMutableDictionary dictionary];
		for (NSXMLElement *child in [self children:collaboration of:WFBpmnNamespace]) {
			NSString *processRef = [self attr:@"processRef" of:child];
			NSString *childId = [self attr:@"id" of:child];
			if ([[child localName] isEqualToString:@"participant"] && childId != nil
			    && processRef != nil && [processIds containsObject:processRef]) {
				[pools setObject:processRef forKey:childId];
			}
		}
		for (NSXMLElement *child in [self children:collaboration of:WFBpmnNamespace]) {
			if (![[child localName] isEqualToString:@"messageFlow"]) {
				continue;
			}
			NSString *flowId = [self attr:@"id" of:child];
			NSString *sourceRef = [self attr:@"sourceRef" of:child];
			NSString *targetRef = [self attr:@"targetRef" of:child];
			NSString *sourceProcess = sourceRef != nil ? [processOfElement objectForKey:sourceRef] : nil;
			NSString *targetProcess = targetRef != nil
				? [processOfElement objectForKey:targetRef] ?: [pools objectForKey:targetRef] : nil;
			if (sourceProcess == nil || targetProcess == nil) {
				continue;
			}
			if ([sourceProcess isEqualToString:targetProcess]) {
				[self fail:context error:WFBpmnError(
					@"%@: a message flow goes between pools, not within one process", flowId ?: sourceRef)];
				continue;
			}
			NSString *messageRef = [self attr:@"messageRef" of:child];
			WFMessageFlow *flow = [[WFMessageFlow alloc]
				initWithId:flowId ?: [NSString stringWithFormat:@"%@->%@", sourceRef, targetRef]
				    source:sourceRef
			     targetProcess:targetProcess
				    target:[processOfElement objectForKey:targetRef] != nil ? targetRef : nil
				   message:messageRef != nil ? [context.messages objectForKey:messageRef] ?: messageRef : nil];
			NSMutableArray *flows = [flowsByProcess objectForKey:sourceProcess];
			if (flows == nil) {
				flows = [NSMutableArray array];
				[flowsByProcess setObject:flows forKey:sourceProcess];
			}
			[flows addObject:flow];
		}
		NSMutableOrderedSet *propertyIds = [NSMutableOrderedSet orderedSet];
		[self collectKeysIn:collaboration into:propertyIds];
		NSMutableArray *keys = [NSMutableArray array];
		for (NSString *propertyId in propertyIds) {
			NSXMLElement *element = [properties objectForKey:propertyId];
			if (element == nil) {
				[self fail:context error:WFBpmnError(
					@"%@: a correlation key names correlation property %@, which is not in the file",
					[self attr:@"id" of:collaboration] ?: @"collaboration", propertyId)];
				continue;
			}
			[keys addObject:[self correlationProperty:element context:context]];
		}
		for (NSString *processId in [NSSet setWithArray:[pools allValues]]) {
			NSMutableArray *list = [propertiesByProcess objectForKey:processId];
			if (list == nil) {
				list = [NSMutableArray array];
				[propertiesByProcess setObject:list forKey:processId];
			}
			[list addObjectsFromArray:keys];
		}
	}
}

/* A message flow the engine follows goes from what sends a message to
 * what waits for that message: an element of the target process, or,
 * for its pool, anything in it. A flow from an element that sends none
 * is left to the delegate. */
+ (void)checkMessageFlowsOf:(NSArray<WFProcessDefinition *> *)definitions context:(WFBpmnReadContext *)context
{
	NSMutableDictionary *byKey = [NSMutableDictionary dictionary];
	for (WFProcessDefinition *definition in definitions) {
		[byKey setObject:definition forKey:definition.processId];
	}
	for (WFProcessDefinition *definition in definitions) {
		for (WFMessageFlow *flow in definition.messageFlows) {
			WFProcessDefinition *target = [byKey objectForKey:flow.targetProcessKey];
			NSArray *sent = [[definition flowNodeWithId:flow.sourceId] wf_messagesSent];
			if (target == nil || [sent count] == 0) {
				continue;
			}
			if (flow.messageName != nil && ![sent containsObject:flow.messageName]) {
				[self fail:context error:WFBpmnError(@"%@: a message flow carries %@, which %@ does not send",
					flow.flowId, flow.messageName, flow.sourceId)];
				continue;
			}
			NSMutableSet *received = [NSMutableSet set];
			NSArray *nodes = flow.targetId != nil
				? ([target flowNodeWithId:flow.targetId] != nil ? @[ [target flowNodeWithId:flow.targetId] ] : @[])
				: [target wf_allFlowNodes];
			for (WFFlowNode *node in nodes) {
				[received addObjectsFromArray:[node wf_messagesReceived]];
			}
			for (NSString *message in flow.messageName != nil ? @[ flow.messageName ] : sent) {
				if (![received containsObject:message]) {
					[self fail:context error:WFBpmnError(@"%@: a message flow takes %@ to %@, which does not wait for it",
						flow.flowId, message, flow.targetId ?: flow.targetProcessKey)];
				}
			}
		}
	}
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
	NSString *jobPriority = [self attr:@"jobPriority" namespace:WFCamundaNamespace of:element];
	if (jobPriority != nil) {
		long long value = 0;
		if (WFParseWhole(jobPriority, &value)) {
			[builder setJobPriority:(NSInteger)value forElement:elementId];
		} else {
			[self fail:context error:WFBpmnError(
				@"%@: camunda:jobPriority \"%@\" is not a whole number; expressions are not supported yet",
				elementId, jobPriority)];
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
	BOOL ending = [name isEqualToString:@"endEvent"];
	NSArray *allowed = catching
		? @[ @"messageEventDefinition", @"signalEventDefinition", @"timerEventDefinition",
		     @"conditionalEventDefinition" ]
		: ending
		? @[ @"messageEventDefinition", @"signalEventDefinition", @"escalationEventDefinition",
		     @"compensateEventDefinition", @"errorEventDefinition", @"terminateEventDefinition",
		     @"cancelEventDefinition" ]
		: @[ @"messageEventDefinition", @"signalEventDefinition", @"escalationEventDefinition",
		     @"compensateEventDefinition" ];
	NSArray *definitions = [self eventDefinitionsOf:element];
	NSMutableArray *partIds = [NSMutableArray array];
	for (NSUInteger i = 0; i < [definitions count]; i++) {
		if (![allowed containsObject:[[definitions objectAtIndex:i] localName]]) {
			[self fail:context error:WFBpmnError(@"%@: a multiple %@ event %@, not %@", elementId,
				catching ? @"catching" : ending ? @"end" : @"throw",
				catching ? @"catches messages, signals, timers and conditions"
				: ending ? @"throws messages, signals, an escalation or compensation, or an error, terminate or cancel"
				: @"throws messages, signals, an escalation or compensation",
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
		[self fail:context error:WFBpmnError(@"%@: waits for or sends no message: it has no messageRef",
			elementId)];
		return nil;
	}
	return [context.messages objectForKey:ref] ?: ref;
}

/* A send task's messageRef, the message it sends as it completes. */
+ (void)readSentMessageOf:(NSXMLElement *)element
                       id:(NSString *)elementId
                     into:(WFDefinitionBuilder *)builder
                  context:(WFBpmnReadContext *)context
{
	if ([self attr:@"messageRef" of:element] != nil) {
		[builder setMessage:[self messageNameOf:element id:elementId context:context] forSendTask:elementId];
	}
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
		NSString *initiator = [self trimmed:[self attr:@"initiator" namespace:WFCamundaNamespace of:element]];
		if ([initiator length] > 0) {
			if (context.inEventSubProcess || context.inEmbeddedSubProcess) {
				[self fail:context error:WFBpmnError(
					@"%@: camunda:initiator is for a process's own start event", elementId)];
				return NO;
			}
			[builder setInitiatorVariable:initiator forElement:elementId];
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
	} else if ([@[ @"serviceTask", @"sendTask", @"businessRuleTask" ] containsObject:name]
	           && [self camundaExtension:@"connector" of:element] != nil) {
		[self fail:context error:WFBpmnError(
			@"%@: camunda:connector is not supported: the engine has no connectors; make it an external task or give it a delegate",
			elementId)];
		return NO;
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
			[self readSentMessageOf:element id:elementId into:builder context:context];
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
	} else if ([name isEqualToString:@"sendTask"] && [self attr:@"messageRef" of:element] != nil
	           && [self attr:@"type" namespace:WFCamundaNamespace of:element] == nil) {
		[builder addSendTask:elementId action:nil];
		[self readSentMessageOf:element id:elementId into:builder context:context];
	} else if ([name isEqualToString:@"sendTask"] || [name isEqualToString:@"businessRuleTask"]) {
		NSString *type = [self attr:@"type" namespace:WFCamundaNamespace of:element];
		NSString *topic = [self attr:@"topic" namespace:WFCamundaNamespace of:element];
		if (![type isEqualToString:@"external"] || topic == nil) {
			[self fail:context error:WFBpmnError(
				@"%@: %@ (camunda:type=\"external\" with a camunda:topic)", elementId,
				[name isEqualToString:@"sendTask"] ? @"a send task sends its messageRef, or is an external task"
					: @"business rule tasks call a decision (camunda:decisionRef) or are external tasks")];
			return NO;
		}
		if ([name isEqualToString:@"sendTask"]) {
			[builder addSendTask:elementId action:topic];
			[self readSentMessageOf:element id:elementId into:builder context:context];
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
