#import "WKDSettings.h"
#import "WKDTables.h"
#import "WKDModel.h"
#import "WKDXML.h"

@interface WKDSetting ()
@property (nonatomic, readwrite, copy) NSString *key;
@property (nonatomic, readwrite) WKDSettingPlace place;
@property (nonatomic, readwrite, copy) NSString *local;
@property (nonatomic, readwrite) BOOL isFlag;
@property (nonatomic, readwrite) BOOL flagDefault;
@property (nonatomic, readwrite, copy) NSString *holder;
@end

static WKDSetting *
WKDMake(NSString *key, WKDSettingPlace place, NSString *local)
{
	WKDSetting *setting = [[WKDSetting alloc] init];
	setting.key = key;
	setting.place = place;
	setting.local = local;
	setting.xmlName = place == WKDSettingCamunda ? [@"camunda:" stringByAppendingString:local]
		: place == WKDSettingAttribute ? local : nil;
	return setting;
}

static WKDSetting *
WKDFlag(NSString *key, WKDSettingPlace place, NSString *local, BOOL byDefault)
{
	WKDSetting *setting = WKDMake(key, place, local);
	setting.isFlag = YES;
	setting.flagDefault = byDefault;
	return setting;
}

/* The setting, kept in the bpmn child. */
static WKDSetting *
WKDHeld(NSString *holder, WKDSetting *setting)
{
	setting.holder = holder;
	return setting;
}

static WKDBlockSetting *
WKDBlock(NSString *key, id (^reads)(NSXMLElement *, NSXMLDocument *), void (^writes)(NSXMLElement *, id, NSXMLDocument *))
{
	WKDBlockSetting *setting = [[WKDBlockSetting alloc] initWithKey:key];
	setting.reads = reads;
	setting.writes = writes;
	return setting;
}

static NSString * const WKDMultiInstance = @"multiInstanceLoopCharacteristics";
static NSString * const WKDStandardLoop = @"standardLoopCharacteristics";
static NSString * const WKDTimer = @"timerEventDefinition";

/* The loop: parallel or sequential instances, standard, or nil. Made, or
 * changed, it is the characteristics of its kind and not the other's. */
static WKDSetting *
WKDLoop(void)
{
	return WKDBlock(@"loop", ^id(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *characteristics = WKDChild(element, WKDBpmnNamespace, WKDMultiInstance);
		if (characteristics != nil) {
			return [WKDAttribute(characteristics, @"isSequential") isEqualToString:@"true"] ? @"sequential" : @"parallel";
		}
		return WKDChild(element, WKDBpmnNamespace, WKDStandardLoop) != nil ? @"standard" : nil;
	}, ^(NSXMLElement *element, id loop, NSXMLDocument *document) {
		BOOL standard = [loop isEqualToString:@"standard"];
		[WKDChild(element, WKDBpmnNamespace, standard ? WKDMultiInstance : WKDStandardLoop) detach];
		if (loop == nil) {
			[WKDChild(element, WKDBpmnNamespace, WKDMultiInstance) detach];
		} else if (standard) {
			WKDEnsureChild(document, element, WKDBpmnNamespace, WKDStandardLoop);
		} else {
			WKDSetAttribute(WKDEnsureChild(document, element, WKDBpmnNamespace, WKDMultiInstance), @"isSequential",
			                [loop isEqualToString:@"sequential"] ? @"true" : nil);
		}
	});
}

/* A timer's kind and text: the definition's timeDuration, timeDate or
 * timeCycle -- a duration where it has none. A kind chosen before its
 * text is kept, an empty element. */
static NSString *
WKDTimerKind(NSXMLElement *timer)
{
	for (NSString *kind in @[ @"timeDuration", @"timeDate", @"timeCycle" ]) {
		if (WKDChild(timer, WKDBpmnNamespace, kind) != nil) {
			return kind;
		}
	}
	return @"timeDuration";
}

static void
WKDSetTimer(NSXMLDocument *document, NSXMLElement *timer, NSString *kind, NSString *text)
{
	NSXMLElement *child = WKDChild(timer, WKDBpmnNamespace, kind);
	if (child == nil) {
		child = WKDEnsureChild(document, timer, WKDBpmnNamespace, kind);
		WKDSetQualifiedAttribute(document, child, WKDXSINamespace, @"type", @"bpmn:tFormalExpression");
	}
	WKDSetText(child, text);
}

static NSArray<WKDSetting *> *
WKDTimerSettings(void)
{
	WKDSetting *kind = WKDHeld(WKDTimer, WKDBlock(@"timerKind", ^id(NSXMLElement *timer, NSXMLDocument *document) {
		return WKDTimerKind(timer);
	}, ^(NSXMLElement *timer, id kind, NSXMLDocument *document) {
		NSString *was = WKDTimerKind(timer);
		if (kind == nil || [kind isEqualToString:was]) {
			return;
		}
		/* The same element under the kind's name, as it was. */
		NSXMLElement *old = WKDChild(timer, WKDBpmnNamespace, was);
		if (old == nil) {
			WKDSetTimer(document, timer, kind, nil);
			return;
		}
		NSString *prefix = [old prefix];
		WKDSetName(old, [prefix length] > 0 ? [NSString stringWithFormat:@"%@:%@", prefix, kind] : kind);
	}));
	WKDSetting *text = WKDHeld(WKDTimer, WKDBlock(@"timerValue", ^id(NSXMLElement *timer, NSXMLDocument *document) {
		NSString *value = [WKDChild(timer, WKDBpmnNamespace, WKDTimerKind(timer)) stringValue];
		return [value length] > 0 ? value : nil;
	}, ^(NSXMLElement *timer, id text, NSXMLDocument *document) {
		NSString *kind = WKDTimerKind(timer);
		if (text != nil || WKDChild(timer, WKDBpmnNamespace, kind) != nil) {
			WKDSetTimer(document, timer, kind, text);
		}
	}));
	return @[ kind, text ];
}

/* A multi-instance loop's output element: outputDataItem's name. */
static WKDSetting *
WKDOutputElement(void)
{
	return WKDHeld(WKDMultiInstance, WKDBlock(@"outputElement", ^id(NSXMLElement *characteristics, NSXMLDocument *document) {
		NSXMLElement *item = WKDChild(characteristics, WKDBpmnNamespace, @"outputDataItem");
		return WKDAttribute(item, @"name") ?: WKDAttribute(item, @"id");
	}, ^(NSXMLElement *characteristics, id name, NSXMLDocument *document) {
		if (name == nil) {
			[WKDChild(characteristics, WKDBpmnNamespace, @"outputDataItem") detach];
			return;
		}
		NSXMLElement *item = WKDEnsureChild(document, characteristics, WKDBpmnNamespace, @"outputDataItem");
		WKDSetAttribute(item, @"id", nil);
		WKDSetAttribute(item, @"name", name);
	}));
}

/* camunda:<key>, under its own name. */
static NSArray<WKDSetting *> *
WKDCamundaSettings(NSArray<NSString *> *keys)
{
	NSMutableArray *settings = [NSMutableArray array];
	for (NSString *key in keys) {
		[settings addObject:WKDMake(key, WKDSettingCamunda, key)];
	}
	return settings;
}

@implementation WKDSetting

- (instancetype)initWithKey:(NSString *)key
{
	if ((self = [super init])) {
		_key = [key copy];
		_place = WKDSettingOther;
	}
	return self;
}

+ (NSArray<WKDSetting *> *)settingsOf:(WKDModelElement *)element
{
	return [self settingsOfClass:[element class]];
}

+ (NSArray<WKDSetting *> *)settingsOfClass:(Class)elementClass
{
	static NSArray *nodes, *flows, *processes, *definitions, *others;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		WKDSetting *documentation = WKDMake(@"documentation", WKDSettingChildText, @"documentation");
		NSMutableArray *node = [NSMutableArray arrayWithObject:documentation];
		/* A user task's assignment and form. */
		[node addObjectsFromArray:WKDCamundaSettings(@[ @"assignee", @"candidateUsers", @"candidateGroups",
			@"dueDate", @"followUpDate", @"priority", @"formKey", @"formHandlerClass" ])];
		/* How a service or send task runs. */
		[node addObject:WKDMake(@"camundaType", WKDSettingCamunda, @"type")];
		[node addObject:WKDMake(@"delegateClass", WKDSettingCamunda, @"class")];
		[node addObjectsFromArray:WKDCamundaSettings(@[ @"topic", @"delegateExpression", @"taskPriority" ])];
		/* A business rule task's decision. */
		[node addObjectsFromArray:WKDCamundaSettings(@[ @"decisionRef", @"decisionRefBinding", @"decisionRefVersion",
			@"decisionRefVersionTag", @"decisionRefTenantId", @"resultVariable", @"mapDecisionResult" ])];
		/* A call activity's process or case. */
		[node addObject:WKDMake(@"calledElement", WKDSettingAttribute, @"calledElement")];
		[node addObjectsFromArray:WKDCamundaSettings(@[ @"calledElementBinding", @"calledElementVersion",
			@"calledElementVersionTag", @"calledElementTenantId", @"variableMappingClass",
			@"variableMappingDelegateExpression", @"caseRef", @"caseBinding", @"caseVersion", @"caseTenantId" ])];
		[node addObject:WKDMake(@"scriptAction", WKDSettingExtension, @"action")];
		[node addObject:WKDFlag(@"instantiate", WKDSettingAttribute, @"instantiate", NO)];
		/* Its continuations. */
		[node addObject:WKDFlag(@"asyncBefore", WKDSettingCamunda, @"asyncBefore", NO)];
		[node addObject:WKDFlag(@"asyncAfter", WKDSettingCamunda, @"asyncAfter", NO)];
		[node addObject:WKDFlag(@"exclusive", WKDSettingCamunda, @"exclusive", YES)];
		[node addObject:WKDMake(@"retryTimeCycle", WKDSettingExtensionText, @"failedJobRetryTimeCycle")];
		/* A complex gateway's activation, an ad-hoc subprocess's order and
		 * completion. */
		[node addObject:WKDMake(@"activationCondition", WKDSettingExpression, @"activationCondition")];
		[node addObject:WKDMake(@"ordering", WKDSettingAttribute, @"ordering")];
		[node addObject:WKDFlag(@"cancelRemainingInstances", WKDSettingAttribute, @"cancelRemainingInstances", YES)];
		[node addObject:WKDMake(@"completionCondition", WKDSettingExpression, @"completionCondition")];
		/* Its loop, and what each kind holds. */
		[node addObject:WKDLoop()];
		[node addObject:WKDHeld(WKDMultiInstance, WKDMake(@"collection", WKDSettingCamunda, @"collection"))];
		[node addObject:WKDHeld(WKDMultiInstance, WKDMake(@"elementVariable", WKDSettingCamunda, @"elementVariable"))];
		[node addObject:WKDHeld(WKDMultiInstance, WKDMake(@"loopCardinality", WKDSettingExpression, @"loopCardinality"))];
		[node addObject:WKDHeld(WKDMultiInstance, WKDMake(@"instancesCompletion", WKDSettingExpression, @"completionCondition"))];
		[node addObject:WKDHeld(WKDMultiInstance, WKDMake(@"loopDataOutputRef", WKDSettingChildText, @"loopDataOutputRef"))];
		[node addObject:WKDOutputElement()];
		[node addObject:WKDHeld(WKDMultiInstance, WKDMake(@"behavior", WKDSettingAttribute, @"behavior"))];
		[node addObject:WKDHeld(WKDMultiInstance, WKDFlag(@"bodyAsyncBefore", WKDSettingCamunda, @"asyncBefore", NO))];
		[node addObject:WKDHeld(WKDMultiInstance, WKDFlag(@"bodyAsyncAfter", WKDSettingCamunda, @"asyncAfter", NO))];
		[node addObject:WKDHeld(WKDMultiInstance, WKDFlag(@"bodyExclusive", WKDSettingCamunda, @"exclusive", YES))];
		[node addObject:WKDHeld(WKDStandardLoop, WKDMake(@"loopCondition", WKDSettingExpression, @"loopCondition"))];
		[node addObject:WKDHeld(WKDStandardLoop, WKDFlag(@"testBefore", WKDSettingAttribute, @"testBefore", NO))];
		[node addObject:WKDHeld(WKDStandardLoop, WKDMake(@"loopMaximum", WKDSettingAttribute, @"loopMaximum"))];
		/* What its event definition says, besides what it refers to. */
		[node addObjectsFromArray:WKDTimerSettings()];
		[node addObject:WKDHeld(@"errorEventDefinition", WKDMake(@"errorCodeVariable", WKDSettingCamunda, @"errorCodeVariable"))];
		NSString *conditional = @"conditionalEventDefinition", *compensation = @"compensateEventDefinition";
		[node addObject:WKDHeld(conditional, WKDMake(@"eventCondition", WKDSettingExpression, @"condition"))];
		[node addObject:WKDHeld(conditional, WKDMake(@"variableName", WKDSettingCamunda, @"variableName"))];
		[node addObject:WKDHeld(conditional, WKDMake(@"variableEvents", WKDSettingCamunda, @"variableEvents"))];
		[node addObject:WKDHeld(@"linkEventDefinition", WKDMake(@"linkName", WKDSettingAttribute, @"name"))];
		[node addObject:WKDHeld(compensation, WKDMake(@"compensatedActivity", WKDSettingAttribute, @"activityRef"))];
		[node addObject:WKDHeld(compensation, WKDFlag(@"waitForCompletion", WKDSettingAttribute, @"waitForCompletion", YES))];
		/* The definitions it refers to: a message task's message is its own
		 * attribute, a message event's its definition's. */
		WKDSetting *messageRef = WKDBlock(@"messageRef", ^id(NSXMLElement *element, NSXMLDocument *document) {
			NSXMLElement *definition = WKDChild(element, WKDBpmnNamespace, @"messageEventDefinition");
			return WKDAttribute(definition ?: element, @"messageRef");
		}, ^(NSXMLElement *element, id ref, NSXMLDocument *document) {
			NSXMLElement *definition = WKDChild(element, WKDBpmnNamespace, @"messageEventDefinition");
			WKDSetAttribute(definition ?: element, @"messageRef", ref);
		});
		messageRef.xmlName = @"messageRef";
		[node addObject:messageRef];
		[node addObject:WKDHeld(@"signalEventDefinition", WKDMake(@"signalRef", WKDSettingAttribute, @"signalRef"))];
		[node addObject:WKDHeld(@"errorEventDefinition", WKDMake(@"errorRef", WKDSettingAttribute, @"errorRef"))];
		[node addObject:WKDHeld(@"escalationEventDefinition", WKDMake(@"escalationRef", WKDSettingAttribute, @"escalationRef"))];
		[node addObject:WKDMake(@"dataObjectRef", WKDSettingAttribute, @"dataObjectRef")];
		[node addObjectsFromArray:WKDNodeTables()];
		nodes = [node copy];
		flows = [@[ documentation, WKDMake(@"condition", WKDSettingExpression, @"conditionExpression"),
		            WKDMake(@"messageRef", WKDSettingAttribute, @"messageRef") ]
			arrayByAddingObjectsFromArray:WKDFlowTables()];
		/* An error's or an escalation's code. */
		definitions = @[ WKDBlock(@"code", ^id(NSXMLElement *element, NSXMLDocument *document) {
			return WKDAttribute(element, [[element localName] stringByAppendingString:@"Code"]);
		}, ^(NSXMLElement *element, id code, NSXMLDocument *document) {
			if ([@[ @"error", @"escalation" ] containsObject:[element localName]]) {
				WKDSetAttribute(element, [[element localName] stringByAppendingString:@"Code"], code);
			}
		}) ];
		NSMutableArray *process = [NSMutableArray arrayWithObjects:documentation,
			WKDFlag(@"isExecutable", WKDSettingAttribute, @"isExecutable", NO), nil];
		[process addObjectsFromArray:WKDCamundaSettings(@[ @"versionTag", @"candidateStarterGroups",
			@"candidateStarterUsers", @"historyTimeToLive", @"taskPriority" ])];
		[process addObjectsFromArray:WKDProcessTables()];
		processes = [process copy];
		others = @[ documentation ];
	});
	/* A text annotation's text is its name, not a setting. */
	if ([elementClass isSubclassOfClass:[WKDNode class]]) {
		return nodes;
	}
	if ([elementClass isSubclassOfClass:[WKDFlow class]]) {
		return flows;
	}
	if ([elementClass isSubclassOfClass:[WKDProcess class]]) {
		return processes;
	}
	if ([elementClass isSubclassOfClass:[WKDDefinition class]]) {
		return definitions;
	}
	return others;
}

- (NSString *)textIn:(NSXMLElement *)element document:(NSXMLDocument *)document
{
	switch (self.place) {
	case WKDSettingAttribute:
		return WKDAttribute(element, self.local);
	case WKDSettingCamunda:
		return WKDQualifiedAttribute(document, element, WKDCamundaNamespace, self.local);
	case WKDSettingExtension:
		return WKDQualifiedAttribute(document, element, WKDExtensionNamespace, self.local);
	case WKDSettingChildText:
	case WKDSettingExpression:
		return WKDChildText(element, WKDBpmnNamespace, self.local);
	case WKDSettingExtensionText:
		return WKDChildText(WKDChild(element, WKDBpmnNamespace, @"extensionElements"), WKDCamundaNamespace, self.local);
	case WKDSettingOther:
		break;
	}
	return nil;
}

- (id)emptyValue
{
	return self.isFlag ? [NSNumber numberWithBool:self.flagDefault] : nil;
}

- (NSXMLElement *)holderIn:(NSXMLElement *)element
{
	return self.holder != nil ? WKDChild(element, WKDBpmnNamespace, self.holder) : element;
}

- (id)readFrom:(NSXMLElement *)element document:(NSXMLDocument *)document
{
	NSXMLElement *holder = [self holderIn:element];
	return holder != nil ? [self readIn:holder document:document] : [self emptyValue];
}

- (void)write:(id)value to:(NSXMLElement *)element document:(NSXMLDocument *)document
{
	NSXMLElement *holder = [self holderIn:element];
	if (holder != nil) {
		[self write:value into:holder document:document];
	}
}

- (id)readIn:(NSXMLElement *)element document:(NSXMLDocument *)document
{
	NSString *text = [self textIn:element document:document];
	if (self.isFlag) {
		BOOL set = [text isEqualToString:@"true"] ? YES : [text isEqualToString:@"false"] ? NO : self.flagDefault;
		return [NSNumber numberWithBool:set];
	}
	return text;
}

- (void)write:(id)value into:(NSXMLElement *)element document:(NSXMLDocument *)document
{
	NSString *text = value;
	if (self.isFlag) {
		BOOL set = [value boolValue];
		text = set == self.flagDefault ? nil : set ? @"true" : @"false";
	}
	if ([text length] == 0) {
		text = nil;
	}
	switch (self.place) {
	case WKDSettingAttribute:
		WKDSetAttribute(element, self.local, text);
		break;
	case WKDSettingCamunda:
		WKDSetQualifiedAttribute(document, element, WKDCamundaNamespace, self.local, text);
		break;
	case WKDSettingExtension:
		WKDSetQualifiedAttribute(document, element, WKDExtensionNamespace, self.local, text);
		break;
	case WKDSettingChildText:
		WKDSetChildText(document, element, WKDBpmnNamespace, self.local, text);
		break;
	case WKDSettingExpression:
		WKDSetExpression(document, element, self.local, text);
		break;
	case WKDSettingExtensionText: {
		NSXMLElement *extensions = WKDChild(element, WKDBpmnNamespace, @"extensionElements");
		if (text == nil) {
			[WKDChild(extensions, WKDCamundaNamespace, self.local) detach];
			if (extensions != nil && [[extensions children] count] == 0) {
				[extensions detach];
			}
			break;
		}
		extensions = WKDEnsureChild(document, element, WKDBpmnNamespace, @"extensionElements");
		WKDSetChildText(document, extensions, WKDCamundaNamespace, self.local, text);
		break;
	}
	case WKDSettingOther:
		break;
	}
}

@end

@implementation WKDBlockSetting

- (id)readIn:(NSXMLElement *)element document:(NSXMLDocument *)document
{
	return self.reads(element, document);
}

- (void)write:(id)value into:(NSXMLElement *)element document:(NSXMLDocument *)document
{
	self.writes(element, [value length] > 0 ? value : nil, document);
}

@end
