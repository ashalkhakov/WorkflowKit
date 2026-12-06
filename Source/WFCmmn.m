#import "WFCase.h"
#import "WFCase+Repository.h"
#import "WFFeel.h"
#import "WFFlowElements.h"
#import "WFProcessDefinition.h"

NSString * const WFCaseStateAvailable = @"available";
NSString * const WFCaseStateEnabled = @"enabled";
NSString * const WFCaseStateDisabled = @"disabled";
NSString * const WFCaseStateActive = @"active";
NSString * const WFCaseStateCompleted = @"completed";
NSString * const WFCaseStateTerminated = @"terminated";
NSString * const WFCaseStateClosed = @"closed";

static NSString * const WFCmmnNamespace = @"http://www.omg.org/spec/CMMN/20151109/MODEL";
static NSString * const WFCamundaCmmnNamespace = @"http://camunda.org/schema/1.0/cmmn";
static NSString * const WFXPathLanguage = @"http://www.w3.org/1999/XPath";

static NSError *
WFCmmnError(NSString *format, ...)
{
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	return [NSError errorWithDomain:WFErrorDomain
	                           code:WFErrorInvalidCmmn
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}

#pragma mark - Model

@interface WFCaseOnPart ()
@property (nonatomic, readwrite, copy) NSString *sourceRef;
@property (nonatomic, readwrite, copy) NSString *standardEvent;
@property (nonatomic, readwrite, copy) NSString *variableName;
@property (nonatomic, readwrite, copy) NSString *variableEvent;
@end

@implementation WFCaseOnPart
@end

@interface WFCaseSentry ()
@property (nonatomic, readwrite, copy) NSString *sentryId;
@property (nonatomic, readwrite, copy) NSArray<WFCaseOnPart *> *onParts;
@property (nonatomic, readwrite, strong) WFFeelExpression *ifPart;
@end

@implementation WFCaseSentry
@end

@interface WFCaseRule ()
@property (nonatomic, readwrite, strong) WFFeelExpression *condition;
@property (nonatomic, readwrite, copy) NSString *repeatOnStandardEvent;
@end

@implementation WFCaseRule
@end

@interface WFCasePlanItem ()
@property (nonatomic, readwrite, copy) NSString *planItemId;
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite) WFCasePlanItemKind kind;
@property (nonatomic, readwrite, copy) NSString *definitionRef;
@property (nonatomic, readwrite, copy) NSString *activityType;
@property (nonatomic, readwrite, weak) WFCasePlanItem *parent;
@property (nonatomic, readwrite, copy) NSArray<WFCasePlanItem *> *children;
@property (nonatomic, readwrite) BOOL autoComplete;
@property (nonatomic, readwrite, getter=isBlocking) BOOL blocking;
@property (nonatomic, readwrite, copy) NSArray<WFCaseSentry *> *entryCriteria;
@property (nonatomic, readwrite, copy) NSArray<WFCaseSentry *> *exitCriteria;
@property (nonatomic, readwrite, strong) WFCaseRule *manualActivationRule;
@property (nonatomic, readwrite, strong) WFCaseRule *requiredRule;
@property (nonatomic, readwrite, strong) WFCaseRule *repetitionRule;
@property (nonatomic, readwrite, strong) WFFlowNode *work;
@end

@implementation WFCasePlanItem

- (NSString *)description
{
	return [NSString stringWithFormat:@"<%@ %@>", self.activityType, self.planItemId];
}

@end

@interface WFCaseDefinition ()
@property (nonatomic, readwrite, copy) NSString *key;
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite) NSInteger version;
@property (nonatomic, readwrite, copy) NSString *definitionId;
@property (nonatomic, readwrite, copy) NSString *deploymentId;
@property (nonatomic, readwrite, copy) NSString *resourceName;
@property (nonatomic, readwrite, copy) NSString *tenantId;
@property (nonatomic, readwrite, strong) WFCasePlanItem *planModel;
@property (nonatomic, copy) NSDictionary<NSString *, WFCasePlanItem *> *planItems;
@property (nonatomic, copy) NSArray<WFCasePlanItem *> *orderedPlanItems;
- (instancetype)initEmpty;
@end

@implementation WFCaseDefinition

- (instancetype)initEmpty
{
	return [super init];
}

- (WFCasePlanItem *)planItemWithId:(NSString *)planItemId
{
	return planItemId != nil ? [self.planItems objectForKey:planItemId] : nil;
}

- (NSArray<WFCasePlanItem *> *)wf_planItems
{
	return self.orderedPlanItems;
}

- (WFCaseDefinition *)wf_deployedCopyWithVersion:(NSInteger)version
                                    definitionId:(NSString *)definitionId
                                    deploymentId:(NSString *)deploymentId
                                    resourceName:(NSString *)resourceName
                                        tenantId:(NSString *)tenantId
{
	/* The plan items are immutable once read: the copy shares them. */
	WFCaseDefinition *copy = [[WFCaseDefinition alloc] initEmpty];
	copy.key = self.key;
	copy.name = self.name;
	copy.planModel = self.planModel;
	copy.planItems = self.planItems;
	copy.orderedPlanItems = self.orderedPlanItems;
	copy.version = version;
	copy.definitionId = definitionId;
	copy.deploymentId = deploymentId;
	copy.resourceName = resourceName;
	copy.tenantId = tenantId;
	return copy;
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<WFCaseDefinition %@ version %ld>", self.key, (long)self.version];
}

@end

#pragma mark - Reader

@interface WFCmmnReadContext : NSObject
@property (nonatomic, strong) NSError *error;
@property (nonatomic, copy) NSString *expressionLanguage;
/* The document's process and decision elements: id to the key they
 * name (externalRef), for processRef and decisionRef. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *externalRefs;
/* The case being read: its plan item definitions and sentries by id,
 * wherever in it they are, and the plan items read so far. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSXMLElement *> *definitions;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSXMLElement *> *sentries;
@property (nonatomic, strong) NSMutableDictionary<NSString *, WFCasePlanItem *> *planItems;
@property (nonatomic, strong) NSMutableArray<WFCasePlanItem *> *orderedPlanItems;
@property (nonatomic, strong) NSMutableSet<NSString *> *usedStages;
/* The tasks' work, as BPMN elements of an ad-hoc process. */
@property (nonatomic, strong) WFDefinitionBuilder *work;
@end

@implementation WFCmmnReadContext
@end

@implementation WFCmmnReader

+ (NSArray<WFCaseDefinition *> *)casesFromXMLString:(NSString *)xml error:(NSError **)error
{
	return [self casesFromData:[xml dataUsingEncoding:NSUTF8StringEncoding] error:error];
}

+ (NSArray<NSXMLElement *> *)children:(NSXMLElement *)element of:(NSString *)namespace
{
	NSMutableArray *found = [NSMutableArray array];
	for (NSXMLNode *child in [element children]) {
		if ([child kind] == NSXMLElementKind && [[child URI] isEqualToString:namespace]) {
			[found addObject:child];
		}
	}
	return found;
}

+ (NSArray<NSXMLElement *> *)children:(NSXMLElement *)element named:(NSString *)name
{
	NSMutableArray *found = [NSMutableArray array];
	for (NSXMLElement *child in [self children:element of:WFCmmnNamespace]) {
		if ([[child localName] isEqualToString:name]) {
			[found addObject:child];
		}
	}
	return found;
}

+ (NSXMLElement *)child:(NSXMLElement *)element named:(NSString *)name
{
	return [[self children:element named:name] firstObject];
}

+ (NSString *)attr:(NSString *)name of:(NSXMLElement *)element
{
	NSString *value = [[element attributeForName:name] stringValue];
	return [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

+ (NSString *)camunda:(NSString *)name of:(NSXMLElement *)element
{
	NSString *value = [[element attributeForLocalName:name URI:WFCamundaCmmnNamespace] stringValue];
	return [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

+ (id)fail:(WFCmmnReadContext *)context message:(NSString *)format, ...
{
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	if (context.error == nil) {
		context.error = WFCmmnError(@"%@", message);
	}
	return nil;
}

/* An expression as Camunda writes it: `${...}` or `#{...}` in Camunda 7's
 * syntax, `=...` FEEL, and anything else FEEL unless its language is
 * XPath, CMMN's default, which the engine does not have. */
+ (WFFeelExpression *)expression:(NSString *)source
                        language:(NSString *)language
                            what:(NSString *)what
                         context:(WFCmmnReadContext *)context
{
	NSString *text = [source stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([text length] == 0) {
		return [self fail:context message:@"%@ is empty", what];
	}
	language = language ?: context.expressionLanguage;
	BOOL camunda7 = ([text hasPrefix:@"${"] || [text hasPrefix:@"#{"]) && [text hasSuffix:@"}"];
	NSError *parseError = nil;
	WFFeelExpression *expression = nil;
	if (camunda7) {
		expression = [WFFeelExpression expressionWithCamunda7String:
			[text substringWithRange:NSMakeRange(2, [text length] - 3)] error:&parseError];
	} else if ([text hasPrefix:@"="]) {
		expression = [WFFeelExpression expressionWithString:[text substringFromIndex:1] error:&parseError];
	} else if ([language isEqualToString:WFXPathLanguage]) {
		return [self fail:context message:@"%@: XPath is not supported", what];
	} else {
		expression = [WFFeelExpression expressionWithString:text error:&parseError];
	}
	if (expression == nil) {
		return [self fail:context message:@"%@: %@", what, [parseError localizedDescription]];
	}
	return expression;
}

/* Whether an attribute's text is an expression rather than a key. */
static BOOL
WFIsCmmnExpressionText(NSString *text)
{
	return [text rangeOfString:@"${"].location != NSNotFound || [text rangeOfString:@"#{"].location != NSNotFound
		|| [text hasPrefix:@"="];
}

/* A condition element's expression: its body, or its text (CMMN 1.1
 * has the expression as the element's content). */
+ (WFFeelExpression *)conditionOf:(NSXMLElement *)element what:(NSString *)what context:(WFCmmnReadContext *)context
{
	NSXMLElement *condition = [self child:element named:@"condition"];
	if (condition == nil) {
		return nil;
	}
	NSXMLElement *body = [self child:condition named:@"body"];
	return [self expression:[(body ?: condition) stringValue] language:[self attr:@"language" of:condition]
	                   what:what context:context];
}

+ (NSArray<WFCaseDefinition *> *)casesFromData:(NSData *)data error:(NSError **)error
{
	NSError *xmlError = nil;
	NSXMLDocument *document = data == nil ? nil
		: [[NSXMLDocument alloc] initWithData:data options:0 error:&xmlError];
	NSXMLElement *root = [document rootElement];
	if (root == nil || ![[root URI] isEqualToString:WFCmmnNamespace]
	    || ![[root localName] isEqualToString:@"definitions"]) {
		if (error != NULL) {
			*error = root == nil && xmlError != nil ? xmlError
				: WFCmmnError(@"not a CMMN 1.1 document: the root is %@", [root name] ?: @"missing");
		}
		return nil;
	}
	WFCmmnReadContext *context = [[WFCmmnReadContext alloc] init];
	context.expressionLanguage = [self attr:@"expressionLanguage" of:root];
	context.externalRefs = [NSMutableDictionary dictionary];
	for (NSXMLElement *element in [self children:root of:WFCmmnNamespace]) {
		NSString *name = [element localName];
		NSString *elementId = [self attr:@"id" of:element];
		if (([name isEqualToString:@"process"] || [name isEqualToString:@"decision"]) && elementId != nil) {
			[context.externalRefs setObject:[self attr:@"externalRef" of:element] ?: elementId forKey:elementId];
		}
	}
	NSMutableArray *cases = [NSMutableArray array];
	NSMutableSet *keys = [NSMutableSet set];
	for (NSXMLElement *element in [self children:root named:@"case"]) {
		WFCaseDefinition *definition = [self caseFrom:element context:context];
		if (definition == nil) {
			break;
		}
		if ([keys containsObject:definition.key]) {
			[self fail:context message:@"case %@ is defined twice", definition.key];
			break;
		}
		[keys addObject:definition.key];
		[cases addObject:definition];
	}
	if (context.error == nil && [cases count] == 0) {
		[self fail:context message:@"the CMMN document defines no case"];
	}
	if (context.error != nil) {
		if (error != NULL) {
			*error = context.error;
		}
		return nil;
	}
	return cases;
}

/* Every element under one of the case's, stages' definitions included:
 * plan item definitions and sentries are found by id wherever they are. */
+ (void)collect:(NSXMLElement *)element context:(WFCmmnReadContext *)context
{
	NSSet *definitionNames = [NSSet setWithObjects:@"humanTask", @"processTask", @"caseTask", @"decisionTask",
		@"task", @"stage", @"milestone", @"eventListener", @"timerEventListener", @"userEventListener",
		@"planFragment", nil];
	for (NSXMLElement *child in [self children:element of:WFCmmnNamespace]) {
		NSString *name = [child localName];
		NSString *childId = [self attr:@"id" of:child];
		if ([definitionNames containsObject:name] && childId != nil) {
			[context.definitions setObject:child forKey:childId];
		} else if ([name isEqualToString:@"sentry"] && childId != nil) {
			[context.sentries setObject:child forKey:childId];
		}
		if ([name isEqualToString:@"stage"] || [name isEqualToString:@"planFragment"]) {
			[self collect:child context:context];
		}
	}
}

+ (WFCaseDefinition *)caseFrom:(NSXMLElement *)element context:(WFCmmnReadContext *)context
{
	NSString *key = [self attr:@"id" of:element];
	if ([key length] == 0) {
		return [self fail:context message:@"a case needs an id"];
	}
	for (NSString *unsupported in @[ @"input", @"output" ]) {
		if ([self child:element named:unsupported] != nil) {
			return [self fail:context message:@"%@: case parameters (%@) are not supported; pass variables",
				key, unsupported];
		}
	}
	NSXMLElement *model = [self child:element named:@"casePlanModel"];
	if (model == nil) {
		return [self fail:context message:@"case %@ has no casePlanModel", key];
	}
	context.definitions = [NSMutableDictionary dictionary];
	context.sentries = [NSMutableDictionary dictionary];
	context.planItems = [NSMutableDictionary dictionary];
	context.orderedPlanItems = [NSMutableArray array];
	context.usedStages = [NSMutableSet set];
	context.work = [WFDefinitionBuilder process:key name:[self attr:@"name" of:element] ?: key];
	context.work.adHoc = YES;
	[self collect:model context:context];

	NSString *modelId = [self attr:@"id" of:model];
	if ([modelId length] == 0) {
		return [self fail:context message:@"%@: the casePlanModel needs an id", key];
	}
	if ([[self children:model named:@"entryCriterion"] count] > 0) {
		return [self fail:context message:@"%@: a case plan model has no entry criteria", modelId];
	}
	WFCasePlanItem *planModel = [[WFCasePlanItem alloc] init];
	planModel.planItemId = modelId;
	planModel.definitionRef = modelId;
	planModel.name = [self attr:@"name" of:model] ?: [self attr:@"name" of:element];
	planModel.kind = WFCasePlanItemKindStage;
	planModel.activityType = @"casePlanModel";
	planModel.blocking = YES;
	planModel.autoComplete = [[self attr:@"autoComplete" of:model] isEqualToString:@"true"];
	[context.planItems setObject:planModel forKey:modelId];
	[context.orderedPlanItems addObject:planModel];
	if (![self readStage:model into:planModel context:context]) {
		return nil;
	}
	planModel.exitCriteria = [self criteria:@"exitCriterion" of:model item:modelId context:context];
	if (planModel.exitCriteria == nil) {
		return nil;
	}
	/* Every sentry's on parts name plan items of the case. */
	for (WFCasePlanItem *item in context.orderedPlanItems) {
		for (WFCaseSentry *sentry in [item.entryCriteria arrayByAddingObjectsFromArray:item.exitCriteria]) {
			for (WFCaseOnPart *part in sentry.onParts) {
				if (part.sourceRef == nil) {
					continue;
				}
				WFCasePlanItem *source = [context.planItems objectForKey:part.sourceRef];
				if (source == nil) {
					return [self fail:context message:@"%@: sourceRef %@ is no plan item of the case",
						sentry.sentryId, part.sourceRef];
				}
				if (![self event:part.standardEvent isOf:source]) {
					return [self fail:context message:@"%@: a %@ has no standard event %@",
						sentry.sentryId, source.activityType, part.standardEvent];
				}
			}
		}
	}
	/* Plain tasks, stages and milestones have no work to build. */
	BOOL hasWork = NO;
	for (WFCasePlanItem *item in context.orderedPlanItems) {
		hasWork = hasWork || item.kind == WFCasePlanItemKindHumanTask || item.kind == WFCasePlanItemKindProcessTask
			|| item.kind == WFCasePlanItemKindCaseTask || item.kind == WFCasePlanItemKindDecisionTask;
	}
	if (hasWork) {
		NSError *buildError = nil;
		WFProcessDefinition *work = [context.work build:&buildError];
		if (work == nil) {
			return [self fail:context message:@"%@", [buildError localizedDescription]];
		}
		for (WFCasePlanItem *item in context.orderedPlanItems) {
			item.work = [work.nodes objectForKey:item.planItemId];
		}
	}
	WFCaseDefinition *definition = [[WFCaseDefinition alloc] initEmpty];
	definition.key = key;
	definition.name = [self attr:@"name" of:element];
	definition.planModel = planModel;
	definition.planItems = context.planItems;
	definition.orderedPlanItems = context.orderedPlanItems;
	return definition;
}

/* The transitions of a task's or a stage's lifecycle, and of a
 * milestone's, that an on part can wait for. */
+ (BOOL)event:(NSString *)event isOf:(WFCasePlanItem *)item
{
	if (item.kind == WFCasePlanItemKindMilestone) {
		return [@[ @"create", @"occur", @"terminate", @"parentTerminate" ] containsObject:event];
	}
	return [@[ @"create", @"enable", @"disable", @"reenable", @"start", @"manualStart", @"complete",
	           @"terminate", @"exit" ] containsObject:event];
}

/* A stage's plan items, read into it. */
+ (BOOL)readStage:(NSXMLElement *)stage into:(WFCasePlanItem *)item context:(WFCmmnReadContext *)context
{
	for (NSXMLElement *child in [self children:stage of:WFCmmnNamespace]) {
		NSString *name = [child localName];
		if ([name isEqualToString:@"planningTable"] || [name isEqualToString:@"discretionaryItem"]) {
			[self fail:context message:@"%@: discretionary items and planning tables are not supported",
				item.planItemId];
			return NO;
		}
	}
	for (NSXMLElement *extension in [self children:[self child:stage named:@"extensionElements"]
	                                           of:WFCamundaCmmnNamespace]) {
		[self fail:context message:@"%@: camunda:%@ is not supported", item.planItemId, [extension localName]];
		return NO;
	}
	NSMutableArray *children = [NSMutableArray array];
	for (NSXMLElement *element in [self children:stage named:@"planItem"]) {
		WFCasePlanItem *child = [self planItem:element parent:item context:context];
		if (child == nil) {
			return NO;
		}
		[children addObject:child];
	}
	item.children = children;
	return YES;
}

+ (NSArray<WFCaseSentry *> *)criteria:(NSString *)kind
                                   of:(NSXMLElement *)element
                                 item:(NSString *)itemId
                              context:(WFCmmnReadContext *)context
{
	NSMutableArray *criteria = [NSMutableArray array];
	for (NSXMLElement *criterion in [self children:element named:kind]) {
		NSString *ref = [self attr:@"sentryRef" of:criterion];
		NSXMLElement *sentryElement = ref != nil ? [context.sentries objectForKey:ref] : nil;
		if (sentryElement == nil) {
			return [self fail:context message:@"%@: %@ %@ names no sentry of the case", itemId, kind,
				[self attr:@"id" of:criterion] ?: @""];
		}
		WFCaseSentry *sentry = [self sentry:sentryElement context:context];
		if (sentry == nil) {
			return nil;
		}
		[criteria addObject:sentry];
	}
	if ([self attr:[kind isEqualToString:@"entryCriterion"] ? @"entryCriteriaRefs" : @"exitCriteriaRefs"
	            of:element] != nil) {
		return [self fail:context message:@"%@: CMMN 1.0's criteria references are not supported; use %@",
			itemId, kind];
	}
	return criteria;
}

+ (WFCaseSentry *)sentry:(NSXMLElement *)element context:(WFCmmnReadContext *)context
{
	NSString *sentryId = [self attr:@"id" of:element];
	NSMutableArray *parts = [NSMutableArray array];
	if ([[self children:element named:@"caseFileItemOnPart"] count] > 0) {
		return [self fail:context message:@"%@: case file items are not supported", sentryId];
	}
	for (NSXMLElement *onPart in [self children:element named:@"planItemOnPart"]) {
		if ([self attr:@"sentryRef" of:onPart] != nil || [self child:onPart named:@"exitCriterionRef"] != nil
		    || [self attr:@"exitCriterionRef" of:onPart] != nil) {
			return [self fail:context message:@"%@: an on part's exit criterion reference is not supported",
				sentryId];
		}
		NSString *source = [self attr:@"sourceRef" of:onPart];
		NSString *event = [[[self child:onPart named:@"standardEvent"] stringValue]
			stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if ([source length] == 0 || [event length] == 0) {
			return [self fail:context message:@"%@: a plan item on part needs a sourceRef and a standardEvent",
				sentryId];
		}
		WFCaseOnPart *part = [[WFCaseOnPart alloc] init];
		part.sourceRef = source;
		part.standardEvent = event;
		[parts addObject:part];
	}
	for (NSXMLElement *extension in [self children:[self child:element named:@"extensionElements"]
	                                           of:WFCamundaCmmnNamespace]) {
		if (![[extension localName] isEqualToString:@"variableOnPart"]) {
			return [self fail:context message:@"%@: camunda:%@ is not supported", sentryId, [extension localName]];
		}
		NSString *variable = [self attr:@"variableName" of:extension];
		NSString *event = nil;
		for (NSXMLElement *child in [self children:extension of:WFCamundaCmmnNamespace]) {
			if ([[child localName] isEqualToString:@"variableEvent"]) {
				event = [[child stringValue] stringByTrimmingCharactersInSet:
					[NSCharacterSet whitespaceAndNewlineCharacterSet]];
			}
		}
		if ([variable length] == 0 || ![@[ @"create", @"update", @"delete" ] containsObject:event ?: @""]) {
			return [self fail:context message:
				@"%@: camunda:variableOnPart needs a variableName and a camunda:variableEvent of create, update or delete",
				sentryId];
		}
		WFCaseOnPart *part = [[WFCaseOnPart alloc] init];
		part.variableName = variable;
		part.variableEvent = event;
		[parts addObject:part];
	}
	WFFeelExpression *ifPart = nil;
	NSXMLElement *ifElement = [self child:element named:@"ifPart"];
	if (ifElement != nil) {
		ifPart = [self conditionOf:ifElement what:[NSString stringWithFormat:@"%@: ifPart", sentryId]
		                   context:context];
		if (ifPart == nil) {
			return context.error != nil ? nil
				: [self fail:context message:@"%@: an ifPart needs a condition", sentryId];
		}
	}
	if ([parts count] == 0 && ifPart == nil) {
		return [self fail:context message:@"%@: a sentry needs an on part or an if part", sentryId];
	}
	WFCaseSentry *sentry = [[WFCaseSentry alloc] init];
	sentry.sentryId = sentryId;
	sentry.onParts = parts;
	sentry.ifPart = ifPart;
	return sentry;
}

/* A rule of an item control: present with no condition, it holds. */
+ (WFCaseRule *)rule:(NSString *)name
                  in:(NSXMLElement *)control
                item:(NSString *)itemId
             context:(WFCmmnReadContext *)context
               found:(BOOL *)found
{
	NSXMLElement *element = [self child:control named:name];
	*found = element != nil;
	if (element == nil) {
		return nil;
	}
	WFCaseRule *rule = [[WFCaseRule alloc] init];
	if ([self child:element named:@"condition"] != nil) {
		rule.condition = [self conditionOf:element what:[NSString stringWithFormat:@"%@: %@", itemId, name]
		                           context:context];
		if (rule.condition == nil) {
			return nil;
		}
	}
	if ([name isEqualToString:@"repetitionRule"]) {
		NSString *event = [self camunda:@"repeatOnStandardEvent" of:element];
		rule.repeatOnStandardEvent = [event length] > 0 ? event : @"complete";
	}
	return rule;
}

+ (WFCasePlanItem *)planItem:(NSXMLElement *)element
                      parent:(WFCasePlanItem *)parent
                     context:(WFCmmnReadContext *)context
{
	NSString *itemId = [self attr:@"id" of:element];
	if ([itemId length] == 0) {
		return [self fail:context message:@"%@: a plan item needs an id", parent.planItemId];
	}
	if ([context.planItems objectForKey:itemId] != nil || [context.definitions objectForKey:itemId] != nil
	    || [context.sentries objectForKey:itemId] != nil) {
		return [self fail:context message:@"%@: the id is used twice", itemId];
	}
	NSString *ref = [self attr:@"definitionRef" of:element];
	NSXMLElement *definition = ref != nil ? [context.definitions objectForKey:ref] : nil;
	if (definition == nil) {
		return [self fail:context message:@"%@: definitionRef %@ names no plan item definition of the case",
			itemId, ref ?: @"(none)"];
	}
	NSString *type = [definition localName];
	NSDictionary *kinds = @{ @"stage": @(WFCasePlanItemKindStage), @"humanTask": @(WFCasePlanItemKindHumanTask),
		@"processTask": @(WFCasePlanItemKindProcessTask), @"caseTask": @(WFCasePlanItemKindCaseTask),
		@"decisionTask": @(WFCasePlanItemKindDecisionTask), @"task": @(WFCasePlanItemKindTask),
		@"milestone": @(WFCasePlanItemKindMilestone) };
	NSNumber *kind = [kinds objectForKey:type];
	if (kind == nil) {
		return [self fail:context message:@"%@: %@ is not supported", itemId,
			[type hasSuffix:@"Listener"] ? @"an event listener" : type];
	}
	WFCasePlanItem *item = [[WFCasePlanItem alloc] init];
	item.planItemId = itemId;
	item.definitionRef = ref;
	item.kind = (WFCasePlanItemKind)[kind integerValue];
	item.activityType = type;
	item.name = [self attr:@"name" of:element] ?: [self attr:@"name" of:definition];
	item.parent = parent;
	item.blocking = ![[self attr:@"isBlocking" of:definition] isEqualToString:@"false"];
	[context.planItems setObject:item forKey:itemId];
	[context.orderedPlanItems addObject:item];

	NSXMLElement *control = [self child:element named:@"itemControl"] ?: [self child:definition named:@"defaultControl"];
	BOOL found = NO;
	item.manualActivationRule = [self rule:@"manualActivationRule" in:control item:itemId context:context found:&found];
	if (found && item.kind == WFCasePlanItemKindMilestone) {
		return [self fail:context message:@"%@: a milestone has no manual activation rule", itemId];
	}
	item.requiredRule = [self rule:@"requiredRule" in:control item:itemId context:context found:&found];
	item.repetitionRule = [self rule:@"repetitionRule" in:control item:itemId context:context found:&found];
	if (context.error != nil) {
		return nil;
	}
	if (item.repetitionRule != nil
	    && ![@[ @"complete", @"terminate", @"exit", @"disable" ] containsObject:item.repetitionRule.repeatOnStandardEvent]) {
		return [self fail:context message:@"%@: camunda:repeatOnStandardEvent %@ is not supported", itemId,
			item.repetitionRule.repeatOnStandardEvent];
	}
	item.entryCriteria = [self criteria:@"entryCriterion" of:element item:itemId context:context];
	item.exitCriteria = [self criteria:@"exitCriterion" of:element item:itemId context:context];
	if (item.entryCriteria == nil || item.exitCriteria == nil) {
		return nil;
	}
	if (item.kind == WFCasePlanItemKindMilestone && [item.exitCriteria count] > 0) {
		return [self fail:context message:@"%@: a milestone has no exit criteria", itemId];
	}
	if (item.kind == WFCasePlanItemKindStage) {
		if ([context.usedStages containsObject:ref]) {
			return [self fail:context message:@"%@: stage %@ is the definition of two plan items", itemId, ref];
		}
		[context.usedStages addObject:ref];
		item.autoComplete = [[self attr:@"autoComplete" of:definition] isEqualToString:@"true"];
		return [self readStage:definition into:item context:context] ? item : nil;
	}
	if (item.kind != WFCasePlanItemKindMilestone && item.kind != WFCasePlanItemKindTask) {
		for (NSXMLElement *extension in [self children:[self child:definition named:@"extensionElements"]
		                                           of:WFCamundaCmmnNamespace]) {
			NSString *name = [extension localName];
			if (![name isEqualToString:@"in"] && ![name isEqualToString:@"out"]) {
				return [self fail:context message:@"%@: camunda:%@ is not supported", itemId, name];
			}
		}
	}
	switch (item.kind) {
	case WFCasePlanItemKindHumanTask:
		return [self readHumanTask:definition item:item context:context] ? item : nil;
	case WFCasePlanItemKindProcessTask:
	case WFCasePlanItemKindCaseTask:
		return [self readCallingTask:definition item:item context:context] ? item : nil;
	case WFCasePlanItemKindDecisionTask:
		return [self readDecisionTask:definition item:item context:context] ? item : nil;
	default:
		return item;
	}
}

+ (BOOL)readHumanTask:(NSXMLElement *)definition item:(WFCasePlanItem *)item context:(WFCmmnReadContext *)context
{
	if ([self attr:@"performerRef" of:definition] != nil) {
		[self fail:context message:@"%@: performerRef is not supported; use camunda:assignee or camunda:candidateGroups",
			item.planItemId];
		return NO;
	}
	if ([self child:definition named:@"planningTable"] != nil) {
		[self fail:context message:@"%@: discretionary items and planning tables are not supported", item.planItemId];
		return NO;
	}
	for (NSString *unsupported in @[ @"formKey", @"formRef" ]) {
		if ([self camunda:unsupported of:definition] != nil) {
			[self fail:context message:@"%@: camunda:%@ is not supported on a case's human task", item.planItemId,
				unsupported];
			return NO;
		}
	}
	for (NSXMLElement *extension in [self children:[self child:definition named:@"extensionElements"]
	                                           of:WFCamundaCmmnNamespace]) {
		[self fail:context message:@"%@: camunda:%@ is not supported", item.planItemId, [extension localName]];
		return NO;
	}
	NSMutableDictionary *assignment = [NSMutableDictionary dictionary];
	for (NSString *name in @[ @"assignee", @"candidateUsers", @"candidateGroups", @"dueDate", @"followUpDate",
	                          @"priority" ]) {
		NSString *value = [self camunda:name of:definition];
		if ([value length] > 0) {
			[assignment setObject:value forKey:name];
		}
	}
	[context.work addUserTask:item.planItemId name:item.name ?: item.planItemId assignee:nil];
	if ([assignment count] > 0) {
		[context.work setAssignment:assignment forElement:item.planItemId];
	}
	return YES;
}

/* camunda:in and camunda:out of a process or case task. */
+ (WFVariableMapping *)mappingFrom:(NSXMLElement *)extension
                             input:(BOOL)input
                              item:(NSString *)itemId
                           context:(WFCmmnReadContext *)context
{
	NSString *kind = input ? @"camunda:in" : @"camunda:out";
	if ([self attr:@"local" of:extension] != nil) {
		return [self fail:context message:@"%@: %@ local is not supported; a case's variables are its instance's",
			itemId, kind];
	}
	NSString *businessKey = [self attr:@"businessKey" of:extension];
	if (businessKey != nil) {
		NSString *compact = [[businessKey componentsSeparatedByCharactersInSet:
			[NSCharacterSet whitespaceAndNewlineCharacterSet]] componentsJoinedByString:@""];
		if (!input || !([compact isEqualToString:@"#{caseExecution.caseBusinessKey}"]
		                || [compact isEqualToString:@"${caseExecution.caseBusinessKey}"])) {
			return [self fail:context message:
				@"%@: %@ businessKey can only pass the case instance's business key on (#{caseExecution.caseBusinessKey})",
				itemId, kind];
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
		return [self fail:context message:
			@"%@: %@ needs source or sourceExpression and target, variables=\"all\" or businessKey", itemId, kind];
	}
	if ([source length] == 0) {
		WFFeelExpression *expression = [self expression:sourceExpression language:nil
		                                           what:[NSString stringWithFormat:@"%@: %@ sourceExpression",
		                                                 itemId, kind]
		                                        context:context];
		return expression != nil ? [WFVariableMapping mappingFromExpression:expression to:target] : nil;
	}
	return [WFVariableMapping mappingFrom:source to:target];
}

/* A key attribute's text, or an expression's: nil, with context failed,
 * for one that is not read. */
+ (BOOL)readKey:(NSString *)text
      attribute:(NSString *)attribute
           item:(WFCasePlanItem *)item
        literal:(NSString **)literal
     expression:(WFFeelExpression **)expression
        context:(WFCmmnReadContext *)context
{
	if ([text length] == 0) {
		[self fail:context message:@"%@: a %@ needs %@", item.planItemId, item.activityType, attribute];
		return NO;
	}
	if (WFIsCmmnExpressionText(text)) {
		*expression = [self expression:text language:nil
		                          what:[NSString stringWithFormat:@"%@: %@", item.planItemId, attribute]
		                       context:context];
		return *expression != nil;
	}
	*literal = [context.externalRefs objectForKey:text] ?: text;
	return YES;
}

/* A camunda tenant attribute: literal, or an expression. */
+ (BOOL)readTenant:(NSString *)attribute
                of:(NSXMLElement *)definition
              item:(WFCasePlanItem *)item
           context:(WFCmmnReadContext *)context
{
	NSString *tenant = [[definition attributeForLocalName:attribute URI:WFCamundaCmmnNamespace] stringValue];
	if (tenant == nil) {
		return YES;
	}
	tenant = [tenant stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([tenant length] == 0) {
		[self fail:context message:@"%@: camunda:%@ is empty", item.planItemId, attribute];
		return NO;
	}
	WFFeelExpression *expression = nil;
	if (WFIsCmmnExpressionText(tenant)) {
		expression = [self expression:tenant language:nil
		                         what:[NSString stringWithFormat:@"%@: camunda:%@", item.planItemId, attribute]
		                      context:context];
		if (expression == nil) {
			return NO;
		}
	}
	[context.work setTenantId:expression != nil ? nil : tenant expression:expression forElement:item.planItemId];
	return YES;
}

/* A binding (camunda:processBinding, caseBinding, decisionBinding) and
 * the version it names. */
+ (BOOL)readBinding:(NSString *)prefix
                 of:(NSXMLElement *)definition
               item:(WFCasePlanItem *)item
           versions:(BOOL)versionTags
              apply:(void (^)(WFCalledElementBinding binding, NSInteger version, NSString *tag))apply
            context:(WFCmmnReadContext *)context
{
	NSString *binding = [self camunda:[prefix stringByAppendingString:@"Binding"] of:definition] ?: @"latest";
	NSString *versionText = [self camunda:[prefix stringByAppendingString:@"Version"] of:definition];
	NSString *tag = [self camunda:[prefix stringByAppendingString:@"VersionTag"] of:definition];
	NSScanner *scanner = versionText != nil ? [NSScanner scannerWithString:versionText] : nil;
	long long version = 0;
	BOOL whole = scanner != nil && [scanner scanLongLong:&version] && [scanner isAtEnd] && version > 0;
	if ([binding isEqualToString:@"latest"]) {
		apply(WFCalledElementBindingLatest, 0, nil);
	} else if ([binding isEqualToString:@"deployment"]) {
		apply(WFCalledElementBindingDeployment, 0, nil);
	} else if ([binding isEqualToString:@"version"] && whole) {
		apply(WFCalledElementBindingVersion, (NSInteger)version, nil);
	} else if (versionTags && [binding isEqualToString:@"versionTag"] && [tag length] > 0) {
		apply(WFCalledElementBindingVersionTag, 0, tag);
	} else {
		[self fail:context message:@"%@: camunda:%@Binding \"%@\" is not supported; use latest, deployment%@ or version with a whole camunda:%@Version",
			item.planItemId, prefix, binding, versionTags ? [NSString stringWithFormat:
				@", versionTag with camunda:%@VersionTag", prefix] : @"", prefix];
		return NO;
	}
	return YES;
}

/* A process task or a case task: a call activity, of a process or of a
 * case. */
+ (BOOL)readCallingTask:(NSXMLElement *)definition item:(WFCasePlanItem *)item context:(WFCmmnReadContext *)context
{
	BOOL callsCase = item.kind == WFCasePlanItemKindCaseTask;
	NSString *refName = callsCase ? @"caseRef" : @"processRef";
	for (NSString *unsupported in @[ @"parameterMapping", @"processRefExpression", @"caseRefExpression" ]) {
		if ([self child:definition named:unsupported] != nil) {
			[self fail:context message:@"%@: %@ is not supported; use %@ and camunda:in and camunda:out",
				item.planItemId, unsupported, refName];
			return NO;
		}
	}
	NSString *literal = nil;
	WFFeelExpression *expression = nil;
	if (![self readKey:[self attr:refName of:definition] attribute:refName item:item literal:&literal
	        expression:&expression context:context]) {
		return NO;
	}
	WFDefinitionBuilder *work = context.work;
	NSString *itemId = item.planItemId;
	if (expression != nil) {
		[work addCallActivity:itemId calledElementExpression:expression];
	} else {
		[work addCallActivity:itemId calledElement:literal];
	}
	[work setCallsCase:callsCase forElement:itemId];
	NSString *prefix = callsCase ? @"case" : @"process";
	if (![self readBinding:prefix of:definition item:item versions:!callsCase
	                 apply:^(WFCalledElementBinding binding, NSInteger version, NSString *tag) {
		if (tag != nil) {
			[work setVersionTag:tag forElement:itemId];
		} else {
			[work setBinding:binding version:version forElement:itemId];
		}
	} context:context]) {
		return NO;
	}
	if (![self readTenant:[prefix stringByAppendingString:@"TenantId"] of:definition item:item context:context]) {
		return NO;
	}
	for (NSXMLElement *extension in [self children:[self child:definition named:@"extensionElements"]
	                                           of:WFCamundaCmmnNamespace]) {
		BOOL input = [[extension localName] isEqualToString:@"in"];
		WFVariableMapping *mapping = [self mappingFrom:extension input:input item:itemId context:context];
		if (mapping == nil) {
			return NO;
		}
		if (input) {
			[work addInput:mapping forElement:itemId];
		} else {
			[work addOutput:mapping forElement:itemId];
		}
	}
	return YES;
}

+ (BOOL)readDecisionTask:(NSXMLElement *)definition item:(WFCasePlanItem *)item context:(WFCmmnReadContext *)context
{
	if ([self child:definition named:@"decisionRefExpression"] != nil
	    || [self child:definition named:@"parameterMapping"] != nil) {
		[self fail:context message:@"%@: decisionRefExpression and parameterMapping are not supported; use decisionRef",
			item.planItemId];
		return NO;
	}
	if ([[self children:[self child:definition named:@"extensionElements"] of:WFCamundaCmmnNamespace] count] > 0) {
		[self fail:context message:@"%@: a decision task has no camunda:in or camunda:out; it sees the case's variables",
			item.planItemId];
		return NO;
	}
	NSString *literal = nil;
	WFFeelExpression *expression = nil;
	if (![self readKey:[self attr:@"decisionRef" of:definition] attribute:@"decisionRef" item:item literal:&literal
	        expression:&expression context:context]) {
		return NO;
	}
	NSDictionary *mappings = @{ @"resultList": @(WFDecisionResultMappingResultList),
		@"singleEntry": @(WFDecisionResultMappingSingleEntry),
		@"singleResult": @(WFDecisionResultMappingSingleResult),
		@"collectEntries": @(WFDecisionResultMappingCollectEntries) };
	NSString *mapping = [self camunda:@"mapDecisionResult" of:definition] ?: @"resultList";
	if ([mappings objectForKey:mapping] == nil) {
		[self fail:context message:@"%@: camunda:mapDecisionResult \"%@\" is not supported", item.planItemId, mapping];
		return NO;
	}
	NSString *resultVariable = [self camunda:@"resultVariable" of:definition];
	WFDecisionResultMapping resultMapping = (WFDecisionResultMapping)[[mappings objectForKey:mapping] integerValue];
	WFDefinitionBuilder *work = context.work;
	NSString *itemId = item.planItemId;
	if (expression != nil) {
		[work addBusinessRuleTask:itemId decisionExpression:expression resultVariable:resultVariable
		                  mapping:resultMapping];
	} else {
		[work addBusinessRuleTask:itemId decision:literal resultVariable:resultVariable mapping:resultMapping];
	}
	if (![self readBinding:@"decision" of:definition item:item versions:YES
	                 apply:^(WFCalledElementBinding binding, NSInteger version, NSString *tag) {
		if (tag != nil) {
			[work setDecisionVersionTag:tag forElement:itemId];
		} else {
			[work setDecisionBinding:binding version:version forElement:itemId];
		}
	} context:context]) {
		return NO;
	}
	return [self readTenant:@"decisionTenantId" of:definition item:item context:context];
}

@end
