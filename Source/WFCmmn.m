#import "WFCase.h"
#import "WFCase+Repository.h"
#import "WFFeel.h"
#import "WFFlowElements.h"
#import "WFIdentity.h"
#import "WFProcessDefinition.h"
#import "WFTimers.h"
#import "WFDelegation.h"
#import "WFFeelInternal.h"
#import "WFForm.h"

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
@property (nonatomic, readwrite, getter=isCaseFileItemPart) BOOL caseFileItemPart;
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
@property (nonatomic, readwrite, copy) NSString *ruleId;
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite, strong) WFFeelExpression *condition;
@property (nonatomic, readwrite, copy) NSString *repeatOnStandardEvent;
@end

@implementation WFCaseRule
@end

@interface WFCaseListener ()
@property (nonatomic, readwrite, copy) NSString *event;
@property (nonatomic, readwrite, getter=isVariableListener) BOOL variableListener;
@property (nonatomic, readwrite, strong) WFDelegateReference *delegate;
- (instancetype)initListener;
@end

@implementation WFCaseListener

- (instancetype)initListener
{
	return [super init];
}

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
@property (nonatomic, readwrite, getter=isDiscretionary) BOOL discretionary;
@property (nonatomic, readwrite, copy) NSArray<WFCasePlanItem *> *discretionaryItems;
@property (nonatomic, readwrite, copy) NSArray<WFCaseRule *> *applicabilityRules;
@property (nonatomic, readwrite, strong) WFTimer *timer;
@property (nonatomic, readwrite, strong) WFCaseOnPart *timerStart;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *authorizedRoles;
/* The roles of each of its tables' and its own authorizedRoleRefs that
 * name any: one of each must be held. */
@property (nonatomic, copy) NSArray<NSArray<NSString *> *> *roleRequirements;
@property (nonatomic, readwrite, copy) NSString *performer;
@property (nonatomic, readwrite, copy) NSArray<WFVariableMapping *> *decisionInputs;
@property (nonatomic, readwrite, copy) NSArray<WFCaseListener *> *listeners;
@end

@implementation WFCasePlanItem

- (NSArray<WFCaseListener *> *)listenersOn:(NSString *)event variable:(BOOL)variable
{
	NSMutableArray *found = [NSMutableArray array];
	for (WFCaseListener *listener in self.listeners) {
		if (listener.isVariableListener == variable && [listener.event isEqualToString:event]) {
			[found addObject:listener];
		}
	}
	return found;
}

- (BOOL)isAuthorizedFor:(WFIdentity *)identity
{
	if (identity == nil) {
		return YES;
	}
	for (NSArray<NSString *> *roles in self.roleRequirements) {
		BOOL held = NO;
		for (NSString *role in roles) {
			held = held || [identity isInGroup:role];
		}
		if (!held) {
			return NO;
		}
	}
	return YES;
}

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
@property (nonatomic, readwrite, copy) NSDictionary<NSString *, NSString *> *caseFileItems;
@property (nonatomic, readwrite, copy) NSDictionary<NSString *, NSString *> *roles;
@property (nonatomic, readwrite, copy) NSDictionary<NSString *, NSString *> *inputs;
@property (nonatomic, readwrite, copy) NSDictionary<NSString *, NSString *> *outputs;
/* A case file item's parent item, and the items it references, by id. */
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *caseFileItemParents;
@property (nonatomic, copy) NSDictionary<NSString *, NSArray<NSString *> *> *caseFileItemReferences;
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

- (NSDictionary *)variablesFromInputs:(NSDictionary *)variables
{
	NSMutableDictionary *bound = [NSMutableDictionary dictionaryWithCapacity:[variables count]];
	for (NSString *name in variables) {
		[bound setObject:[variables objectForKey:name] forKey:[self.inputs objectForKey:name] ?: name];
	}
	return bound;
}

- (NSDictionary *)outputsOfVariables:(NSDictionary *)variables
{
	NSMutableDictionary *outputs = [variables mutableCopy];
	for (NSString *name in self.outputs) {
		id value = [variables objectForKey:[self.outputs objectForKey:name]];
		if (value != nil) {
			[outputs setObject:value forKey:name];
		}
	}
	return outputs;
}

- (NSArray<NSArray<NSString *> *> *)caseFileEventsOfVariable:(NSString *)name created:(BOOL)created
{
	NSString *itemId = [[self.caseFileItems allKeysForObject:name] lastObject];
	if (itemId == nil) {
		return @[];
	}
	NSMutableArray *events = [NSMutableArray array];
	NSString *parent = [self.caseFileItemParents objectForKey:itemId];
	if (parent != nil) {
		[events addObject:@[ [self.caseFileItems objectForKey:parent], created ? @"addChild" : @"removeChild" ]];
	}
	for (NSString *source in [[self.caseFileItemReferences allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		if ([[self.caseFileItemReferences objectForKey:source] containsObject:itemId]) {
			[events addObject:@[ [self.caseFileItems objectForKey:source],
			                     created ? @"addReference" : @"removeReference" ]];
		}
	}
	return events;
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
	copy.caseFileItems = self.caseFileItems;
	copy.roles = self.roles;
	copy.inputs = self.inputs;
	copy.outputs = self.outputs;
	copy.caseFileItemParents = self.caseFileItemParents;
	copy.caseFileItemReferences = self.caseFileItemReferences;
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
/* The parameters of the document's cases, processes and decisions: id to
 * name, for a parameter mapping's other side. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *parameters;
/* The case being read: its plan item definitions and sentries by id,
 * wherever in it they are, and the plan items read so far. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSXMLElement *> *definitions;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSXMLElement *> *sentries;
@property (nonatomic, strong) NSMutableDictionary<NSString *, WFCasePlanItem *> *planItems;
@property (nonatomic, strong) NSMutableArray<WFCasePlanItem *> *orderedPlanItems;
@property (nonatomic, strong) NSMutableSet<NSString *> *usedStages;
/* The case file's items: id to name; and the planning tables'
 * applicability rules by id. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *caseFileItems;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSXMLElement *> *applicabilityRules;
/* Each case file item's parent and the items it references; and the
 * case's roles, id to name. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *caseFileItemParents;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSString *> *> *caseFileItemReferences;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *roles;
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
	context.parameters = [NSMutableDictionary dictionary];
	for (NSXMLElement *element in [self children:root of:WFCmmnNamespace]) {
		NSString *name = [element localName];
		NSString *elementId = [self attr:@"id" of:element];
		if (([name isEqualToString:@"process"] || [name isEqualToString:@"decision"]) && elementId != nil) {
			[context.externalRefs setObject:[self attr:@"externalRef" of:element] ?: elementId forKey:elementId];
		}
		if (![@[ @"case", @"process", @"decision" ] containsObject:name]) {
			continue;
		}
		for (NSXMLElement *parameter in [[self children:element named:@"input"]
		                                    arrayByAddingObjectsFromArray:[self children:element named:@"output"]]) {
			NSString *parameterId = [self attr:@"id" of:parameter];
			if (parameterId != nil) {
				[context.parameters setObject:[self attr:@"name" of:parameter] ?: parameterId forKey:parameterId];
			}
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
		} else if ([name isEqualToString:@"humanTask"]) {
			for (NSXMLElement *table in [self children:child named:@"planningTable"]) {
				[self collect:table context:context];
			}
		} else if ([name isEqualToString:@"planningTable"]) {
			[self collect:child context:context];
		} else if ([name isEqualToString:@"applicabilityRule"] && childId != nil) {
			[context.applicabilityRules setObject:child forKey:childId];
		}
	}
}

/* The case file's items, and their children's, by id: each a case
 * variable of its name, its parent item's child; and the items each
 * references (targetRefs). */
+ (BOOL)readCaseFileItems:(NSXMLElement *)parent
                   parent:(NSString *)parentId
                  context:(WFCmmnReadContext *)context
{
	for (NSXMLElement *element in [self children:parent named:@"caseFileItem"]) {
		NSString *itemId = [self attr:@"id" of:element];
		NSString *name = [self attr:@"name" of:element];
		if ([itemId length] == 0 || [name length] == 0) {
			[self fail:context message:@"a case file item needs an id and a name, the case variable it is"];
			return NO;
		}
		if ([context.caseFileItems objectForKey:itemId] != nil) {
			[self fail:context message:@"%@: the id is used twice", itemId];
			return NO;
		}
		if ([[context.caseFileItems allValues] containsObject:name]) {
			[self fail:context message:@"%@: another case file item is named %@: each is the case variable of its name",
				itemId, name];
			return NO;
		}
		[context.caseFileItems setObject:name forKey:itemId];
		if (parentId != nil) {
			[context.caseFileItemParents setObject:parentId forKey:itemId];
		}
		NSArray *targets = [self idsIn:[self attr:@"targetRefs" of:element]];
		if ([targets count] > 0) {
			[context.caseFileItemReferences setObject:targets forKey:itemId];
		}
		for (NSXMLElement *children in [self children:element named:@"children"]) {
			if (![self readCaseFileItems:children parent:itemId context:context]) {
				return NO;
			}
		}
	}
	return YES;
}

/* An IDREFS attribute's ids. */
+ (NSArray<NSString *> *)idsIn:(NSString *)text
{
	NSMutableArray *ids = [NSMutableArray array];
	for (NSString *ref in [text ?: @"" componentsSeparatedByCharactersInSet:
	                         [NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
		if ([ref length] > 0) {
			[ids addObject:ref];
		}
	}
	return ids;
}

/* The case's roles (caseRoles, CMMN 1.1's role elements in it, or 1.0's
 * caseRoles each a role), id to name. */
+ (BOOL)readRoles:(NSXMLElement *)element context:(WFCmmnReadContext *)context
{
	for (NSXMLElement *caseRoles in [self children:element named:@"caseRoles"]) {
		NSArray *roles = [self children:caseRoles named:@"role"];
		for (NSXMLElement *role in [roles count] > 0 ? roles : @[ caseRoles ]) {
			NSString *roleId = [self attr:@"id" of:role];
			NSString *name = [self attr:@"name" of:role];
			if ([roleId length] == 0 || [name length] == 0) {
				[self fail:context message:@"a case role needs an id and a name, the group that holds it"];
				return NO;
			}
			[context.roles setObject:name forKey:roleId];
		}
	}
	return YES;
}

/* The names of the roles an authorizedRoleRefs names; nil, with context
 * failed, for one that is no role of the case. */
+ (NSArray<NSString *> *)rolesNamedBy:(NSXMLElement *)element what:(NSString *)what context:(WFCmmnReadContext *)context
{
	NSMutableArray *names = [NSMutableArray array];
	for (NSString *ref in [self idsIn:[self attr:@"authorizedRoleRefs" of:element]]) {
		NSString *name = [context.roles objectForKey:ref];
		if (name == nil) {
			return [self fail:context message:@"%@: authorizedRoleRefs %@ names no role of the case", what, ref];
		}
		[names addObject:name];
	}
	return names;
}

/* The camunda extension elements of a definition that are not listeners,
 * for what reads it to take or refuse. */
+ (NSArray<NSXMLElement *> *)extensionsOf:(NSXMLElement *)definition
{
	NSMutableArray *others = [NSMutableArray array];
	for (NSXMLElement *extension in [self children:[self child:definition named:@"extensionElements"]
	                                           of:WFCamundaCmmnNamespace]) {
		if (![@[ @"caseExecutionListener", @"variableListener", @"taskListener" ] containsObject:[extension localName]]) {
			[others addObject:extension];
		}
	}
	return others;
}

/* A listener's delegate: camunda:class or camunda:delegateExpression,
 * ${name}, with its camunda:field elements. */
+ (WFDelegateReference *)delegateOf:(NSXMLElement *)listener what:(NSString *)what context:(WFCmmnReadContext *)context
{
	NSString *kind = [listener localName];
	BOOL script = NO;
	for (NSXMLElement *child in [self children:listener of:WFCamundaCmmnNamespace]) {
		script = script || [[child localName] isEqualToString:@"script"];
	}
	if (script || [self camunda:@"expression" of:listener] != nil || [self attr:@"expression" of:listener] != nil) {
		return [self fail:context message:@"%@: a camunda:%@ that runs a script or calls a method (expression) is "
			@"not supported; use camunda:class or camunda:delegateExpression", what, kind];
	}
	NSString *className = [self camunda:@"class" of:listener] ?: [self attr:@"class" of:listener];
	NSString *expression = [self camunda:@"delegateExpression" of:listener] ?: [self attr:@"delegateExpression" of:listener];
	if ([className length] == 0 && [expression length] == 0) {
		return [self fail:context message:@"%@: a camunda:%@ needs camunda:class or camunda:delegateExpression", what,
			kind];
	}
	NSString *delegateName = nil;
	if (className == nil) {
		NSString *text = expression;
		if (([text hasPrefix:@"${"] || [text hasPrefix:@"#{"]) && [text hasSuffix:@"}"]) {
			text = [[text substringWithRange:NSMakeRange(2, [text length] - 3)]
				stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		}
		NSCharacterSet *nameCharacters = [NSCharacterSet characterSetWithCharactersInString:
			@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_."];
		if ([text length] == 0 || [[text stringByTrimmingCharactersInSet:nameCharacters] length] > 0) {
			return [self fail:context message:@"%@: camunda:delegateExpression \"%@\" is not a name; register the "
				@"delegate under a name", what, expression];
		}
		delegateName = text;
	}
	NSMutableArray *fields = [NSMutableArray array];
	for (NSXMLElement *field in [self children:listener of:WFCamundaCmmnNamespace]) {
		if (![[field localName] isEqualToString:@"field"]) {
			continue;
		}
		NSString *fieldName = [self attr:@"name" of:field];
		NSString *literal = [[field attributeForName:@"stringValue"] stringValue];
		NSString *source = [self attr:@"expression" of:field];
		for (NSXMLElement *child in [self children:field of:WFCamundaCmmnNamespace]) {
			if ([[child localName] isEqualToString:@"string"]) {
				literal = [child stringValue];
			} else if ([[child localName] isEqualToString:@"expression"]) {
				source = [child stringValue];
			}
		}
		if ([fieldName length] == 0 || (literal == nil && source == nil)) {
			return [self fail:context message:@"%@: a camunda:field needs a name and a value", what];
		}
		WFFeelExpression *value = source != nil
			? [self expression:source language:nil
			              what:[NSString stringWithFormat:@"%@: field %@", what, fieldName] context:context]
			: [WFFeelExpression expressionWithString:WFFeelLiteralText(literal) error:NULL];
		if (value == nil) {
			return nil;
		}
		[fields addObject:[WFParameter parameter:fieldName expression:value]];
	}
	return className != nil ? [WFDelegateReference referenceToClass:className fields:fields]
		: [WFDelegateReference referenceToDelegate:delegateName fields:fields];
}

/* A plan item definition's camunda:caseExecutionListener and
 * camunda:variableListener elements; a camunda:taskListener only on a
 * human task, whose work reads it. */
+ (BOOL)readListenersOf:(NSXMLElement *)definition item:(WFCasePlanItem *)item context:(WFCmmnReadContext *)context
{
	NSMutableArray *listeners = [NSMutableArray array];
	NSArray *caseEvents = @[ @"create", @"enable", @"disable", @"reenable", @"start", @"manualStart", @"complete",
		@"terminate", @"exit", @"parentTerminate", @"occur", @"close" ];
	for (NSXMLElement *extension in [self children:[self child:definition named:@"extensionElements"]
	                                           of:WFCamundaCmmnNamespace]) {
		NSString *kind = [extension localName];
		if ([kind isEqualToString:@"taskListener"] && item.kind != WFCasePlanItemKindHumanTask) {
			[self fail:context message:@"%@: a camunda:taskListener is on a human task", item.planItemId];
			return NO;
		}
		BOOL variable = [kind isEqualToString:@"variableListener"];
		if (!variable && ![kind isEqualToString:@"caseExecutionListener"]) {
			continue;
		}
		NSString *event = [self attr:@"event" of:extension];
		NSArray *events = variable ? @[ @"create", @"update", @"delete" ] : caseEvents;
		if (![events containsObject:event ?: @""]) {
			[self fail:context message:@"%@: camunda:%@ event \"%@\" is not supported; it is one of %@", item.planItemId,
				kind, event ?: @"", [events componentsJoinedByString:@", "]];
			return NO;
		}
		if ([event isEqualToString:@"close"] && item.parent != nil) {
			[self fail:context message:@"%@: only the case plan model is closed", item.planItemId];
			return NO;
		}
		WFDelegateReference *delegate = [self delegateOf:extension what:item.planItemId context:context];
		if (delegate == nil) {
			return NO;
		}
		WFCaseListener *listener = [[WFCaseListener alloc] initListener];
		listener.event = event;
		listener.variableListener = variable;
		listener.delegate = delegate;
		[listeners addObject:listener];
	}
	item.listeners = listeners;
	return YES;
}

/* A human task's camunda:taskListener elements, on its work. */
+ (BOOL)readTaskListenersOf:(NSXMLElement *)definition item:(WFCasePlanItem *)item context:(WFCmmnReadContext *)context
{
	NSDictionary *events = @{ @"create": @(WFListenerEventCreate), @"assignment": @(WFListenerEventAssignment),
		@"complete": @(WFListenerEventComplete), @"delete": @(WFListenerEventDelete) };
	for (NSXMLElement *extension in [self children:[self child:definition named:@"extensionElements"]
	                                           of:WFCamundaCmmnNamespace]) {
		if (![[extension localName] isEqualToString:@"taskListener"]) {
			continue;
		}
		NSString *event = [self attr:@"event" of:extension];
		NSNumber *value = [events objectForKey:event ?: @""];
		if (value == nil) {
			[self fail:context message:@"%@: camunda:taskListener event \"%@\" is not supported; it is one of "
				@"create, assignment, complete, delete", item.planItemId, event ?: @""];
			return NO;
		}
		WFDelegateReference *delegate = [self delegateOf:extension what:item.planItemId context:context];
		if (delegate == nil) {
			return NO;
		}
		[context.work addListener:[WFListener listenerOn:(WFListenerEvent)[value integerValue] delegate:delegate]
		               forElement:item.planItemId];
	}
	return YES;
}

/* A case's or a task's input or output parameters: name to the variable
 * of the case file item each binds to (bindingRef), or to its own name. */
+ (NSDictionary<NSString *, NSString *> *)parameters:(NSString *)kind
                                                  of:(NSXMLElement *)element
                                                what:(NSString *)what
                                             context:(WFCmmnReadContext *)context
{
	NSMutableDictionary *parameters = [NSMutableDictionary dictionary];
	for (NSXMLElement *parameter in [self children:element named:kind]) {
		NSString *name = [self attr:@"name" of:parameter] ?: [self attr:@"id" of:parameter];
		if ([name length] == 0) {
			return [self fail:context message:@"%@: an %@ parameter needs a name", what, kind];
		}
		if ([self child:parameter named:@"bindingRefinement"] != nil) {
			return [self fail:context message:@"%@: %@ parameter %@: a bindingRefinement is not supported; "
				@"bind to the case file item", what, kind, name];
		}
		NSString *binding = [self attr:@"bindingRef" of:parameter];
		NSString *variable = name;
		if (binding != nil) {
			variable = [context.caseFileItems objectForKey:binding];
			if (variable == nil) {
				return [self fail:context message:@"%@: %@ parameter %@: bindingRef %@ is no case file item of the case",
					what, kind, name, binding];
			}
		}
		if ([parameters objectForKey:name] != nil) {
			return [self fail:context message:@"%@: two %@ parameters are named %@", what, kind, name];
		}
		[parameters setObject:variable forKey:name];
	}
	return parameters;
}

/* A process, case or decision task's parameter mappings (CMMN 1.1 5.4.10):
 * from one of its inputs to a parameter of what it calls, the input's
 * variable passed on under that parameter's name; from a parameter of
 * what it calls to one of its outputs, the called instance's variable of
 * that name set as the output's. A transformation's value is passed in
 * place of the variable: an input's over the case's variables, an
 * output's over the called instance's. Outputs nil: it has none. */
+ (BOOL)readParameterMappingsOf:(NSXMLElement *)definition
                           item:(WFCasePlanItem *)item
                         inputs:(NSMutableArray<WFVariableMapping *> *)inputs
                        outputs:(NSMutableArray<WFVariableMapping *> *)outputs
                        context:(WFCmmnReadContext *)context
{
	NSString *itemId = item.planItemId;
	NSMutableDictionary *own = [NSMutableDictionary dictionary];
	NSMutableSet *ownOutputs = [NSMutableSet set];
	for (NSString *kind in @[ @"input", @"output" ]) {
		NSDictionary *byName = [self parameters:kind of:definition what:itemId context:context];
		if (byName == nil) {
			return NO;
		}
		for (NSXMLElement *parameter in [self children:definition named:kind]) {
			NSString *parameterId = [self attr:@"id" of:parameter];
			NSString *name = [self attr:@"name" of:parameter] ?: parameterId;
			if (parameterId != nil) {
				[own setObject:[byName objectForKey:name] forKey:parameterId];
				if ([kind isEqualToString:@"output"]) {
					[ownOutputs addObject:parameterId];
				}
			}
		}
	}
	for (NSXMLElement *mapping in [self children:definition named:@"parameterMapping"]) {
		NSString *source = [self attr:@"sourceRef" of:mapping];
		NSString *target = [self attr:@"targetRef" of:mapping];
		BOOL input = source != nil && [own objectForKey:source] != nil && ![ownOutputs containsObject:source];
		BOOL output = target != nil && [ownOutputs containsObject:target];
		if (input == output) {
			[self fail:context message:@"%@: a parameterMapping goes from one of the task's inputs or to one of "
				@"its outputs (sourceRef %@, targetRef %@)", itemId, source ?: @"none", target ?: @"none"];
			return NO;
		}
		if (output && outputs == nil) {
			[self fail:context message:@"%@: a %@ has no outputs to map; its result goes to camunda:resultVariable",
				itemId, item.activityType];
			return NO;
		}
		NSString *from = input ? [own objectForKey:source] : [context.parameters objectForKey:source] ?: source;
		NSString *to = input ? [context.parameters objectForKey:target] ?: target : [own objectForKey:target];
		if ([to length] == 0 || [from length] == 0) {
			[self fail:context message:@"%@: a parameterMapping needs a sourceRef and a targetRef", itemId];
			return NO;
		}
		NSXMLElement *transformation = [self child:mapping named:@"transformation"];
		WFVariableMapping *value = nil;
		if (transformation != nil) {
			NSXMLElement *body = [self child:transformation named:@"body"];
			WFFeelExpression *expression = [self expression:[(body ?: transformation) stringValue]
			                                        language:[self attr:@"language" of:transformation]
			                                            what:[NSString stringWithFormat:
			                                                @"%@: the transformation to %@", itemId, to]
			                                         context:context];
			if (expression == nil) {
				return NO;
			}
			value = [WFVariableMapping mappingFromExpression:expression to:to];
		} else {
			value = [WFVariableMapping mappingFrom:from to:to];
		}
		[input ? inputs : outputs addObject:value];
	}
	return YES;
}

+ (WFCaseDefinition *)caseFrom:(NSXMLElement *)element context:(WFCmmnReadContext *)context
{
	NSString *key = [self attr:@"id" of:element];
	if ([key length] == 0) {
		return [self fail:context message:@"a case needs an id"];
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
	context.caseFileItems = [NSMutableDictionary dictionary];
	context.applicabilityRules = [NSMutableDictionary dictionary];
	context.caseFileItemParents = [NSMutableDictionary dictionary];
	context.caseFileItemReferences = [NSMutableDictionary dictionary];
	context.roles = [NSMutableDictionary dictionary];
	context.work = [WFDefinitionBuilder process:key name:[self attr:@"name" of:element] ?: key];
	context.work.adHoc = YES;
	[self collect:model context:context];
	for (NSXMLElement *file in [self children:element named:@"caseFileModel"]) {
		if (![self readCaseFileItems:file parent:nil context:context]) {
			return nil;
		}
	}
	for (NSString *source in context.caseFileItemReferences) {
		for (NSString *target in [context.caseFileItemReferences objectForKey:source]) {
			if ([context.caseFileItems objectForKey:target] == nil) {
				return [self fail:context message:@"%@: targetRefs %@ is no case file item of the case", source, target];
			}
		}
	}
	if (![self readRoles:element context:context]) {
		return nil;
	}
	NSDictionary *inputs = [self parameters:@"input" of:element what:key context:context];
	NSDictionary *outputs = [self parameters:@"output" of:element what:key context:context];
	if (inputs == nil || outputs == nil) {
		return nil;
	}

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
	if (![self readListenersOf:model item:planModel context:context]) {
		return nil;
	}
	if (![self readStage:model into:planModel context:context]) {
		return nil;
	}
	planModel.exitCriteria = [self criteria:@"exitCriterion" of:model item:modelId context:context];
	if (planModel.exitCriteria == nil) {
		return nil;
	}
	/* Every sentry's plan item on parts, and every timer's start, name
	 * plan items of the case. */
	for (WFCasePlanItem *item in context.orderedPlanItems) {
		NSMutableArray *parts = [NSMutableArray array];
		NSMutableArray *owners = [NSMutableArray array];
		for (WFCaseSentry *sentry in [item.entryCriteria arrayByAddingObjectsFromArray:item.exitCriteria]) {
			[parts addObjectsFromArray:sentry.onParts];
			for (NSUInteger i = 0; i < [sentry.onParts count]; i++) {
				[owners addObject:sentry.sentryId];
			}
		}
		if (item.timerStart != nil) {
			[parts addObject:item.timerStart];
			[owners addObject:item.planItemId];
		}
		for (NSUInteger i = 0; i < [parts count]; i++) {
			WFCaseOnPart *part = [parts objectAtIndex:i];
			if (part.sourceRef == nil || part.isCaseFileItemPart) {
				continue;
			}
			WFCasePlanItem *source = [context.planItems objectForKey:part.sourceRef];
			if (source == nil) {
				return [self fail:context message:@"%@: sourceRef %@ is no plan item of the case",
					[owners objectAtIndex:i], part.sourceRef];
			}
			if (![self event:part.standardEvent isOf:source]) {
				return [self fail:context message:@"%@: a %@ has no standard event %@",
					[owners objectAtIndex:i], source.activityType, part.standardEvent];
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
	definition.caseFileItems = context.caseFileItems;
	definition.roles = context.roles;
	definition.inputs = inputs;
	definition.outputs = outputs;
	definition.caseFileItemParents = context.caseFileItemParents;
	definition.caseFileItemReferences = context.caseFileItemReferences;
	definition.planItems = context.planItems;
	definition.orderedPlanItems = context.orderedPlanItems;
	return definition;
}

/* The transitions of a task's or a stage's lifecycle, and of a
 * milestone's, that an on part can wait for. */
+ (BOOL)event:(NSString *)event isOf:(WFCasePlanItem *)item
{
	if (item.kind == WFCasePlanItemKindPlanFragment) {
		return NO;
	}
	if (item.kind == WFCasePlanItemKindMilestone || item.kind == WFCasePlanItemKindEventListener) {
		return [@[ @"create", @"occur", @"terminate", @"parentTerminate" ] containsObject:event];
	}
	return [@[ @"create", @"enable", @"disable", @"reenable", @"start", @"manualStart", @"complete",
	           @"terminate", @"exit" ] containsObject:event];
}

/* A stage's plan items, read into it. */
+ (BOOL)readStage:(NSXMLElement *)stage into:(WFCasePlanItem *)item context:(WFCmmnReadContext *)context
{
	for (NSXMLElement *extension in [self extensionsOf:stage]) {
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
	NSMutableArray *discretionary = [NSMutableArray array];
	for (NSXMLElement *table in [self children:stage named:@"planningTable"]) {
		if (![self readTable:table into:discretionary stage:item rules:@[] roles:@[] context:context]) {
			return NO;
		}
	}
	item.discretionaryItems = discretionary;
	return YES;
}

/* A discretionary plan fragment (CMMN 1.1, 5.4.9): planned, its plan
 * items and their sentries join the stage, each a plan item of its own;
 * the fragment has no lifecycle. */
+ (WFCasePlanItem *)planFragment:(NSXMLElement *)element
                      definition:(NSXMLElement *)definition
                           stage:(WFCasePlanItem *)stage
                         context:(WFCmmnReadContext *)context
{
	NSString *itemId = [self attr:@"id" of:element];
	if ([itemId length] == 0) {
		return [self fail:context message:@"%@: a discretionary item needs an id", stage.planItemId];
	}
	if ([context.planItems objectForKey:itemId] != nil || [context.sentries objectForKey:itemId] != nil) {
		return [self fail:context message:@"%@: the id is used twice", itemId];
	}
	for (NSString *name in @[ @"itemControl", @"entryCriterion", @"exitCriterion" ]) {
		if ([self child:element named:name] != nil) {
			return [self fail:context message:@"%@: a plan fragment has no %@: its plan items have their own",
				itemId, name];
		}
	}
	if ([self child:definition named:@"defaultControl"] != nil) {
		return [self fail:context message:@"%@: a plan fragment has no defaultControl: its plan items have their own",
			itemId];
	}
	NSString *ref = [self attr:@"id" of:definition];
	if ([context.usedStages containsObject:ref]) {
		return [self fail:context message:@"%@: plan fragment %@ is the definition of two discretionary items",
			itemId, ref];
	}
	[context.usedStages addObject:ref];
	WFCasePlanItem *item = [[WFCasePlanItem alloc] init];
	item.planItemId = itemId;
	item.definitionRef = ref;
	item.kind = WFCasePlanItemKindPlanFragment;
	item.activityType = @"planFragment";
	item.name = [self attr:@"name" of:element] ?: [self attr:@"name" of:definition];
	item.parent = stage;
	item.blocking = YES;
	item.entryCriteria = @[];
	item.exitCriteria = @[];
	[context.planItems setObject:item forKey:itemId];
	[context.orderedPlanItems addObject:item];
	NSMutableArray *children = [NSMutableArray array];
	for (NSXMLElement *child in [self children:definition named:@"planItem"]) {
		WFCasePlanItem *planned = [self planItem:child parent:stage context:context];
		if (planned == nil) {
			return nil;
		}
		[children addObject:planned];
	}
	if ([children count] == 0) {
		return [self fail:context message:@"%@: plan fragment %@ has no plan items", itemId, ref];
	}
	item.children = children;
	return item;
}

/* The applicability rules a table item names (applicabilityRuleRefs). */
+ (NSArray<WFCaseRule *> *)applicabilityRulesOf:(NSXMLElement *)element
                                           what:(NSString *)what
                                        context:(WFCmmnReadContext *)context
{
	NSMutableArray *rules = [NSMutableArray array];
	for (NSString *ref in [[self attr:@"applicabilityRuleRefs" of:element] ?: @""
	                        componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
		if ([ref length] == 0) {
			continue;
		}
		NSXMLElement *ruleElement = [context.applicabilityRules objectForKey:ref];
		if (ruleElement == nil) {
			return [self fail:context message:@"%@: applicabilityRuleRefs %@ names no applicability rule of the case",
				what, ref];
		}
		WFCaseRule *rule = [[WFCaseRule alloc] init];
		rule.ruleId = ref;
		rule.name = [self attr:@"name" of:ruleElement];
		if ([self child:ruleElement named:@"condition"] != nil) {
			rule.condition = [self conditionOf:ruleElement what:[NSString stringWithFormat:@"%@: applicability rule %@",
			                                                     what, ref]
			                           context:context];
			if (rule.condition == nil) {
				return nil;
			}
		}
		[rules addObject:rule];
	}
	return rules;
}

/* A planning table's discretionary items, its nested tables' too, planned
 * into the stage; each applicable while its own rules and its tables'
 * hold. */
+ (BOOL)readTable:(NSXMLElement *)table
             into:(NSMutableArray<WFCasePlanItem *> *)items
            stage:(WFCasePlanItem *)stage
            rules:(NSArray<WFCaseRule *> *)outer
            roles:(NSArray<NSArray<NSString *> *> *)outerRoles
          context:(WFCmmnReadContext *)context
{
	NSString *tableId = [self attr:@"id" of:table] ?: stage.planItemId;
	NSArray *tableRoles = [self rolesNamedBy:table what:tableId context:context];
	NSArray *own = tableRoles != nil ? [self applicabilityRulesOf:table what:tableId context:context] : nil;
	if (own == nil) {
		return NO;
	}
	NSArray *rules = [outer arrayByAddingObjectsFromArray:own];
	NSArray *requirements = [tableRoles count] > 0 ? [outerRoles arrayByAddingObject:tableRoles] : outerRoles;
	for (NSXMLElement *child in [self children:table of:WFCmmnNamespace]) {
		NSString *name = [child localName];
		if ([name isEqualToString:@"planningTable"]) {
			if (![self readTable:child into:items stage:stage rules:rules roles:requirements context:context]) {
				return NO;
			}
		} else if ([name isEqualToString:@"discretionaryItem"]) {
			NSString *itemId = [self attr:@"id" of:child] ?: tableId;
			NSArray *itemRoles = [self rolesNamedBy:child what:itemId context:context];
			NSArray *itemRules = itemRoles != nil ? [self applicabilityRulesOf:child what:itemId context:context] : nil;
			NSXMLElement *definition = [context.definitions objectForKey:[self attr:@"definitionRef" of:child] ?: @""];
			WFCasePlanItem *item = itemRules == nil ? nil
				: [[definition localName] isEqualToString:@"planFragment"]
				? [self planFragment:child definition:definition stage:stage context:context]
				: [self planItem:child parent:stage context:context];
			if (item == nil) {
				return NO;
			}
			item.authorizedRoles = itemRoles;
			item.roleRequirements = [itemRoles count] > 0 ? [requirements arrayByAddingObject:itemRoles] : requirements;
			if (item.kind == WFCasePlanItemKindMilestone || item.kind == WFCasePlanItemKindEventListener) {
				[self fail:context message:@"%@: a discretionary item is a task or a stage, not a %@", itemId,
					item.activityType];
				return NO;
			}
			item.discretionary = YES;
			item.applicabilityRules = [rules arrayByAddingObjectsFromArray:itemRules];
			[items addObject:item];
		}
	}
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
	for (NSXMLElement *onPart in [self children:element named:@"caseFileItemOnPart"]) {
		WFCaseOnPart *part = [self caseFileItemPart:onPart what:sentryId context:context];
		if (part == nil) {
			return nil;
		}
		[parts addObject:part];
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

/* A case file item's on part, or start trigger: the case variable of
 * its name, created, updated (replace too) or deleted. */
+ (WFCaseOnPart *)caseFileItemPart:(NSXMLElement *)element what:(NSString *)what context:(WFCmmnReadContext *)context
{
	NSString *source = [self attr:@"sourceRef" of:element];
	NSString *event = [[[self child:element named:@"standardEvent"] stringValue]
		stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	NSString *name = source != nil ? [context.caseFileItems objectForKey:source] : nil;
	if (name == nil) {
		return [self fail:context message:@"%@: sourceRef %@ is no case file item of the case", what,
			source ?: @"(none)"];
	}
	NSDictionary *events = @{ @"create": @"create", @"update": @"update", @"replace": @"update", @"delete": @"delete",
		@"addChild": @"addChild", @"removeChild": @"removeChild", @"addReference": @"addReference",
		@"removeReference": @"removeReference" };
	NSString *variableEvent = event != nil ? [events objectForKey:event] : nil;
	if (variableEvent == nil) {
		return [self fail:context message:@"%@: a case file item has no standard event %@", what,
			[event length] > 0 ? event : @"(missing)"];
	}
	if ([event hasSuffix:@"Child"] && [[context.caseFileItemParents allKeysForObject:source] count] == 0) {
		return [self fail:context message:@"%@: case file item %@ has no children, so no %@", what, source, event];
	}
	if ([event hasSuffix:@"Reference"] && [context.caseFileItemReferences objectForKey:source] == nil) {
		return [self fail:context message:@"%@: case file item %@ references no other (targetRefs), so no %@", what,
			source, event];
	}
	WFCaseOnPart *part = [[WFCaseOnPart alloc] init];
	part.sourceRef = source;
	part.standardEvent = event;
	part.caseFileItemPart = YES;
	part.variableName = name;
	part.variableEvent = variableEvent;
	return part;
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
	if ([type isEqualToString:@"planFragment"]) {
		return [self fail:context message:@"%@: a plan fragment is planned, as a discretionary item, not a plan item",
			itemId];
	}
	NSDictionary *kinds = @{ @"stage": @(WFCasePlanItemKindStage), @"humanTask": @(WFCasePlanItemKindHumanTask),
		@"processTask": @(WFCasePlanItemKindProcessTask), @"caseTask": @(WFCasePlanItemKindCaseTask),
		@"decisionTask": @(WFCasePlanItemKindDecisionTask), @"task": @(WFCasePlanItemKindTask),
		@"milestone": @(WFCasePlanItemKindMilestone), @"eventListener": @(WFCasePlanItemKindEventListener),
		@"userEventListener": @(WFCasePlanItemKindEventListener),
		@"timerEventListener": @(WFCasePlanItemKindEventListener) };
	NSNumber *kind = [kinds objectForKey:type];
	if (kind == nil) {
		return [self fail:context message:@"%@: %@ is not supported", itemId, type];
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
	if (![self readListenersOf:definition item:item context:context]) {
		return nil;
	}

	NSXMLElement *control = [self child:element named:@"itemControl"] ?: [self child:definition named:@"defaultControl"];
	if (item.kind == WFCasePlanItemKindEventListener) {
		return [self readListener:definition element:element control:control item:item context:context] ? item : nil;
	}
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
		for (NSXMLElement *extension in [self extensionsOf:definition]) {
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

/* An event listener: waits, available, until it occurs. It has no
 * criteria or item control (CMMN 1.1, 5.4.7). */
+ (BOOL)readListener:(NSXMLElement *)definition
             element:(NSXMLElement *)element
             control:(NSXMLElement *)control
                item:(WFCasePlanItem *)item
             context:(WFCmmnReadContext *)context
{
	NSString *itemId = item.planItemId;
	if ([[self children:element named:@"entryCriterion"] count] > 0
	    || [[self children:element named:@"exitCriterion"] count] > 0) {
		[self fail:context message:@"%@: an event listener has no entry or exit criteria", itemId];
		return NO;
	}
	if ([[self children:control of:WFCmmnNamespace] count] > 0) {
		[self fail:context message:@"%@: an event listener has no item control", itemId];
		return NO;
	}
	item.entryCriteria = @[];
	item.exitCriteria = @[];
	if (![item.activityType isEqualToString:@"timerEventListener"]) {
		/* A user event listener's authorized roles (CMMN 1.1, 5.4.7.3). */
		NSArray *roles = [self rolesNamedBy:definition what:itemId context:context];
		item.authorizedRoles = roles;
		item.roleRequirements = [roles count] > 0 ? @[ roles ] : @[];
		return roles != nil;
	}
	NSXMLElement *expression = [self child:definition named:@"timerExpression"];
	NSXMLElement *body = [self child:expression named:@"body"];
	NSString *text = [[(body ?: expression) stringValue]
		stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([text length] == 0) {
		[self fail:context message:@"%@: a timer event listener needs a timerExpression", itemId];
		return NO;
	}
	if (WFIsCmmnExpressionText(text)) {
		WFFeelExpression *computed = [self expression:text language:[self attr:@"language" of:expression]
		                                         what:[NSString stringWithFormat:@"%@: timerExpression", itemId]
		                                      context:context];
		if (computed == nil) {
			return NO;
		}
		/* A duration, or else a date or a cycle, as the value turns out. */
		item.timer = [[WFTimer alloc] initWithKind:WFTimerKindDuration expression:computed];
	} else {
		item.timer = [WFTimer timerWithKind:WFTimerKindDuration text:text]
			?: [WFTimer timerWithKind:WFTimerKindDate text:text]
			?: [WFTimer timerWithKind:WFTimerKindCycle text:text];
		if (item.timer == nil) {
			[self fail:context message:@"%@: timerExpression %@ is not an ISO-8601 duration, date or cycle", itemId,
				text];
			return NO;
		}
	}
	NSXMLElement *start = [self child:definition named:@"planItemStartTrigger"];
	NSXMLElement *fileStart = [self child:definition named:@"caseFileItemStartTrigger"];
	if (start != nil) {
		NSString *source = [self attr:@"sourceRef" of:start];
		NSString *event = [[[self child:start named:@"standardEvent"] stringValue]
			stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if ([source length] == 0 || [event length] == 0) {
			[self fail:context message:@"%@: a planItemStartTrigger needs a sourceRef and a standardEvent", itemId];
			return NO;
		}
		WFCaseOnPart *part = [[WFCaseOnPart alloc] init];
		part.sourceRef = source;
		part.standardEvent = event;
		item.timerStart = part;
	} else if (fileStart != nil) {
		item.timerStart = [self caseFileItemPart:fileStart what:itemId context:context];
		if (item.timerStart == nil) {
			return NO;
		}
	}
	return YES;
}

+ (BOOL)readHumanTask:(NSXMLElement *)definition item:(WFCasePlanItem *)item context:(WFCmmnReadContext *)context
{
	NSString *performerRef = [self attr:@"performerRef" of:definition];
	if (performerRef != nil) {
		item.performer = [context.roles objectForKey:performerRef];
		if (item.performer == nil) {
			[self fail:context message:@"%@: performerRef %@ names no role of the case", item.planItemId, performerRef];
			return NO;
		}
	}
	NSMutableArray *discretionary = [NSMutableArray array];
	for (NSXMLElement *table in [self children:definition named:@"planningTable"]) {
		if (![self readTable:table into:discretionary stage:item.parent rules:@[] roles:@[] context:context]) {
			return NO;
		}
	}
	item.discretionaryItems = discretionary;
	if ([self camunda:@"formRef" of:definition] != nil) {
		[self fail:context message:@"%@: camunda:formRef is not supported; forms are XForms", item.planItemId];
		return NO;
	}
	for (NSXMLElement *extension in [self extensionsOf:definition]) {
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
	if (item.performer != nil) {
		/* Its performer's holders are candidates, beside the groups named. */
		NSString *groups = [assignment objectForKey:@"candidateGroups"];
		if (groups != nil && WFIsCmmnExpressionText(groups)) {
			[self fail:context message:@"%@: a performerRef beside computed camunda:candidateGroups is not supported",
				item.planItemId];
			return NO;
		}
		[assignment setObject:groups != nil ? [NSString stringWithFormat:@"%@, %@", groups, item.performer]
		                                    : item.performer
		               forKey:@"candidateGroups"];
	}
	[context.work addUserTask:item.planItemId name:item.name ?: item.planItemId assignee:nil];
	if ([assignment count] > 0) {
		[context.work setAssignment:assignment forElement:item.planItemId];
	}
	NSString *formKey = [self camunda:@"formKey" of:definition];
	if ([formKey length] > 0) {
		[context.work setForm:[WFFormDefinition formWithKey:formKey fields:@[] businessKeyFieldId:nil handler:nil]
		           forElement:item.planItemId];
	}
	return [self readTaskListenersOf:definition item:item context:context];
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

/* A task's reference, the key it names: its attribute (processRef,
 * caseRef, decisionRef) or the expression element beside it
 * (processRefExpression, ...), whose value is the key. */
+ (BOOL)readReference:(NSString *)attribute
                   of:(NSXMLElement *)definition
                 item:(WFCasePlanItem *)item
              literal:(NSString **)literal
           expression:(WFFeelExpression **)expression
              context:(WFCmmnReadContext *)context
{
	NSString *elementName = [attribute stringByAppendingString:@"Expression"];
	NSXMLElement *element = [self child:definition named:elementName];
	NSString *text = [self attr:attribute of:definition];
	if (element == nil) {
		return [self readKey:text attribute:attribute item:item literal:literal expression:expression
		             context:context];
	}
	if (text != nil) {
		[self fail:context message:@"%@: %@ or %@, not both", item.planItemId, attribute, elementName];
		return NO;
	}
	NSXMLElement *body = [self child:element named:@"body"];
	*expression = [self expression:[(body ?: element) stringValue] language:[self attr:@"language" of:element]
	                          what:[NSString stringWithFormat:@"%@: %@", item.planItemId, elementName]
	                       context:context];
	return *expression != nil;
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
	NSMutableArray *mappedInputs = [NSMutableArray array], *mappedOutputs = [NSMutableArray array];
	if (![self readParameterMappingsOf:definition item:item inputs:mappedInputs outputs:mappedOutputs
	                           context:context]) {
		return NO;
	}
	NSString *literal = nil;
	WFFeelExpression *expression = nil;
	if (![self readReference:refName of:definition item:item literal:&literal expression:&expression
	                 context:context]) {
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
	for (WFVariableMapping *mapping in mappedInputs) {
		[work addInput:mapping forElement:itemId];
	}
	for (WFVariableMapping *mapping in mappedOutputs) {
		[work addOutput:mapping forElement:itemId];
	}
	for (NSXMLElement *extension in [self extensionsOf:definition]) {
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
	NSMutableArray *mappedInputs = [NSMutableArray array];
	if (![self readParameterMappingsOf:definition item:item inputs:mappedInputs outputs:nil context:context]) {
		return NO;
	}
	item.decisionInputs = mappedInputs;
	if ([[self extensionsOf:definition] count] > 0) {
		[self fail:context message:@"%@: a decision task has no camunda:in or camunda:out; it sees the case's variables",
			item.planItemId];
		return NO;
	}
	NSString *literal = nil;
	WFFeelExpression *expression = nil;
	if (![self readReference:@"decisionRef" of:definition item:item literal:&literal expression:&expression
	                 context:context]) {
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
