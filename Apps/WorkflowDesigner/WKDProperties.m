#import "WKDProperties.h"
#import "WKDModel.h"
#import "WKDEditor.h"
#import "WKDXML.h"
#if __has_include(<WorkflowKit/WFModelForms.h>)
#import <WorkflowKit/WFModelForms.h>
#else
#import "WFModelForms.h"
#endif

/* NO, with why, when it cannot be written. */
typedef BOOL (^WKDWrite)(WKDEditor *editor, NSString *elementId, NSString *value, NSString **reason);

@interface WKDProperty ()
@property (nonatomic, copy) WKDWrite write;
/* A table's rows, of this class (WKDTables.h); a detail's master table,
 * whose rows' values hold its rows under its key. */
@property (nonatomic, strong) Class entryClass;
@property (nonatomic, weak) WKDProperty *masterTable;
/* The model element's setting it shows and sets (WKDSettings.h), in place
 * of reading and writing the XML; and what shows for none. */
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *defaultValue;
/* Or what it shows, read from the model some other way. */
@property (nonatomic, copy) NSString *(^reads)(WKDEditor *editor, NSString *elementId);
@end

@implementation WKDColumn
- (instancetype)init
{
	if ((self = [super init])) {
		_share = 1;
	}
	return self;
}

- (NSString *)problemWithText:(NSString *)text
{
	return self.holdsExpression ? [[WFFeelExpression problemInText:text ?: @"" place:self.place] localizedDescription] : nil;
}

@end

@implementation WKDRow
+ (instancetype)rowWithValues:(NSArray<NSString *> *)values
{
	WKDRow *row = [[self alloc] init];
	row.source = NSNotFound;
	row.values = values;
	return row;
}
@end

@implementation WKDProperty

- (NSString *)valueIn:(WKDEditor *)editor of:(NSString *)elementId
{
	if (self.reads != nil) {
		return self.reads(editor, elementId) ?: @"";
	}
	if (self.key != nil) {
		id value = [[editor settingsHolder:elementId] setting:self.key];
		if ([value isKindOfClass:[NSNumber class]]) {
			return [value boolValue] ? @"true" : @"false";
		}
		return [value length] > 0 ? value : self.defaultValue ?: @"";
	}
	return @"";
}

- (BOOL)setValue:(NSString *)value in:(WKDEditor *)editor of:(NSString *)elementId error:(NSString **)reason
{
	NSString *trimmed = self.kind == WKDPropertyLongText ? value
		: [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([trimmed isEqualToString:[self valueIn:editor of:elementId]]) {
		return YES;
	}
	if (self.key != nil) {
		id value = self.kind == WKDPropertyCheck ? [NSNumber numberWithBool:[trimmed isEqualToString:@"true"]]
			: [trimmed isEqualToString:self.defaultValue] ? nil : trimmed;
		return [editor setSetting:self.key to:value of:elementId action:self.label];
	}
	return self.write(editor, elementId, trimmed ?: @"", reason);
}

- (void)setDetails:(NSArray<WKDProperty *> *)details
{
	_details = [details copy];
	for (WKDProperty *detail in details) {
		detail.masterTable = self;
	}
}

/* The table's values: the element's, or a master row's details. */
- (NSArray<WKDValue *> *)valuesIn:(WKDEditor *)editor of:(NSString *)elementId master:(NSUInteger)master
{
	if (self.masterTable == nil || master == NSNotFound) {
		return [[editor settingsHolder:elementId] setting:self.key] ?: @[];
	}
	NSArray *masters = [self.masterTable valuesIn:editor of:elementId master:NSNotFound];
	return master < [masters count] ? [[masters objectAtIndex:master] valueForKey:self.key] : @[];
}

- (NSArray<WKDRow *> *)rowsIn:(WKDEditor *)editor of:(NSString *)elementId master:(NSUInteger)master
{
	NSMutableArray *rows = [NSMutableArray array];
	NSArray *values = [self valuesIn:editor of:elementId master:master];
	for (NSUInteger i = 0; i < [values count]; i++) {
		WKDRow *row = [WKDRow rowWithValues:[(WKDValue *)[values objectAtIndex:i] row]];
		row.source = i;
		[rows addObject:row];
	}
	return rows;
}

static NSArray<NSString *> *
WKDTrimmed(NSArray<NSString *> *values)
{
	NSMutableArray *trimmed = [NSMutableArray array];
	for (NSString *value in values) {
		[trimmed addObject:[value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
	}
	return trimmed;
}

- (BOOL)setRows:(NSArray<WKDRow *> *)rows in:(WKDEditor *)editor of:(NSString *)elementId
         master:(NSUInteger)master error:(NSString **)reason
{
	NSArray<WKDRow *> *before = [self rowsIn:editor of:elementId master:master];
	BOOL same = [before count] == [rows count];
	for (NSUInteger i = 0; same && i < [rows count]; i++) {
		WKDRow *was = [before objectAtIndex:i], *now = [rows objectAtIndex:i];
		same = was.source == now.source && [was.values isEqualToArray:WKDTrimmed(now.values)];
	}
	if (same) {
		return YES;
	}
	/* Each row its value's, details kept, a new one's made. */
	NSArray *was = [self valuesIn:editor of:elementId master:master];
	NSMutableArray *values = [NSMutableArray array];
	for (WKDRow *row in rows) {
		WKDValue *value = row.source < [was count] ? [was objectAtIndex:row.source] : [[self.entryClass alloc] init];
		[values addObject:[value valueWithRow:WKDTrimmed(row.values)]];
	}
	if (self.masterTable == nil || master == NSNotFound) {
		return [editor setSetting:self.key to:values of:elementId action:self.label];
	}
	NSMutableArray *masters = [[self.masterTable valuesIn:editor of:elementId master:NSNotFound] mutableCopy];
	if (master >= [masters count]) {
		return YES;
	}
	[masters replaceObjectAtIndex:master withObject:[[masters objectAtIndex:master] valueWithDetail:values forKey:self.key]];
	return [editor setSetting:self.masterTable.key to:masters of:elementId action:self.label];
}


- (NSString *)problemWithText:(NSString *)text
{
	return self.holdsExpression ? [[WFFeelExpression problemInText:text ?: @"" place:self.place] localizedDescription] : nil;
}

@end

@implementation WKDSection
@end

@interface WKDProperty (WKDMaking)
+ (WKDProperty *)labelled:(NSString *)label key:(NSString *)key;
+ (WKDProperty *)checkLabelled:(NSString *)label key:(NSString *)key;
+ (WKDProperty *)propertyLabelled:(NSString *)label kind:(WKDPropertyKind)kind write:(WKDWrite)write;
+ (WKDProperty *)labelled:(NSString *)label reference:(NSString *)refKey to:(NSString *)local by:(NSString *)by;
+ (WKDProperty *)tableLabelled:(NSString *)label key:(NSString *)key entryClass:(Class)entryClass
                       columns:(NSArray<WKDColumn *> *)columns blankRow:(NSArray<NSString *> *)blankRow;
- (WKDProperty *)choosingFrom:(NSArray *)values titled:(NSArray *)titles;
- (WKDProperty *)holdingExpressionAt:(WFExpressionPlace)place;
@end

@interface WKDColumn (WKDMaking)
+ (WKDColumn *)textColumn:(NSString *)title share:(double)share;
+ (WKDColumn *)valueColumn:(NSString *)title share:(double)share;
+ (WKDColumn *)choiceColumn:(NSString *)title values:(NSArray *)values titles:(NSArray *)titles share:(double)share;
@end

@interface WKDSection (WKDMaking)
+ (WKDSection *)sectionTitled:(NSString *)title properties:(NSArray *)properties;
@end

#pragma mark Reading and writing the XML

/* What the inspector shows an element as: its BPMN type's local name. */
static NSString *
WKDTypeOf(WKDModelElement *element)
{
	if ([element isKindOfClass:[WKDProcess class]]) {
		return @"process";
	}
	if ([element isKindOfClass:[WKDNode class]]) {
		return ((WKDNode *)element).type;
	}
	if ([element isKindOfClass:[WKDFlow class]]) {
		WKDFlow *flow = (WKDFlow *)element;
		return flow.isMessageFlow ? @"messageFlow" : flow.isAssociation ? @"association" : @"sequenceFlow";
	}
	if ([element isKindOfClass:[WKDLane class]]) {
		return ((WKDLane *)element).isPool ? @"participant" : @"lane";
	}
	if ([element isKindOfClass:[WKDDefinition class]]) {
		return ((WKDDefinition *)element).kind;
	}
	return element != nil ? @"dataAssociation" : nil;
}

@implementation WKDProperty (WKDMaking)

/* A setting of the model's element, as text. */
+ (WKDProperty *)labelled:(NSString *)label key:(NSString *)key
{
	WKDProperty *property = [[WKDProperty alloc] init];
	property.label = label;
	property.kind = WKDPropertyText;
	property.key = key;
	return property;
}

/* A flag of the model's element, as a check box. */
+ (WKDProperty *)checkLabelled:(NSString *)label key:(NSString *)key
{
	WKDProperty *property = [self labelled:label key:key];
	property.kind = WKDPropertyCheck;
	return property;
}

+ (WKDProperty *)propertyLabelled:(NSString *)label kind:(WKDPropertyKind)kind write:(WKDWrite)write
{
	WKDProperty *property = [[WKDProperty alloc] init];
	property.label = label;
	property.kind = kind;
	property.write = write;
	return property;
}

/* A reference to a top-level definition, by what the engine reads it by:
 * a message or a signal by its name, an error or an escalation by its code. */
+ (WKDProperty *)labelled:(NSString *)label reference:(NSString *)refKey to:(NSString *)local by:(NSString *)by
{
	WKDProperty *property = [self propertyLabelled:label kind:WKDPropertyText
	                                         write:^BOOL(WKDEditor *editor, NSString *elementId, NSString *value, NSString **reason) {
		return [editor setReference:refKey to:value of:elementId kind:local by:by action:label];
	}];
	property.reads = ^NSString *(WKDEditor *editor, NSString *elementId) {
		WKDDefinition *definition = [editor.model definitionWithId:[[editor settingsHolder:elementId] setting:refKey]];
		return [by isEqualToString:@"name"] ? definition.name : definition.code;
	};
	return property;
}

/* A table of the model's element, its rows values of the class. */
+ (WKDProperty *)tableLabelled:(NSString *)label key:(NSString *)key entryClass:(Class)entryClass
                       columns:(NSArray<WKDColumn *> *)columns blankRow:(NSArray<NSString *> *)blankRow
{
	WKDProperty *property = [[WKDProperty alloc] init];
	property.label = label;
	property.kind = WKDPropertyTable;
	property.columns = columns;
	property.blankRow = blankRow;
	property.key = key;
	property.entryClass = entryClass;
	return property;
}

- (WKDProperty *)choosingFrom:(NSArray *)values titled:(NSArray *)titles
{
	self.kind = WKDPropertyChoice;
	self.values = values;
	self.titles = titles;
	return self;
}

/* An expression, or literal text that may be one, the engine reads. */
- (WKDProperty *)holdingExpressionAt:(WFExpressionPlace)place
{
	self.holdsExpression = YES;
	self.place = place;
	return self;
}

@end

@implementation WKDColumn (WKDMaking)

+ (WKDColumn *)textColumn:(NSString *)title share:(double)share
{
	WKDColumn *column = [[WKDColumn alloc] init];
	column.title = title;
	column.kind = WKDPropertyText;
	column.share = share;
	return column;
}

/* Text the engine reads as literal unless it is ${...} or =FEEL. */
+ (WKDColumn *)valueColumn:(NSString *)title share:(double)share
{
	WKDColumn *column = [self textColumn:title share:share];
	column.holdsExpression = YES;
	column.place = WFExpressionPlaceAttribute;
	return column;
}

+ (WKDColumn *)choiceColumn:(NSString *)title values:(NSArray *)values titles:(NSArray *)titles share:(double)share
{
	WKDColumn *column = [self textColumn:title share:share];
	column.kind = WKDPropertyChoice;
	column.values = values;
	column.titles = titles;
	return column;
}

@end

@implementation WKDSection (WKDMaking)

+ (WKDSection *)sectionTitled:(NSString *)title properties:(NSArray *)properties
{
	WKDSection *section = [[WKDSection alloc] init];
	section.title = title;
	section.properties = properties;
	return section;
}

@end

@implementation WKDInspection

+ (WKDProperty *)identifier
{
	WKDProperty *property = [WKDProperty propertyLabelled:@"Id" kind:WKDPropertyText
	                                                write:^BOOL(WKDEditor *editor, NSString *elementId, NSString *value, NSString **reason) {
		return [editor renameElement:elementId to:value error:reason];
	}];
	property.reads = ^NSString *(WKDEditor *editor, NSString *elementId) {
		return elementId;
	};
	property.identifies = YES;
	property.refusal = ^NSString *(WKDEditor *editor, NSString *elementId, NSString *value) {
		return [editor refusalToRename:elementId to:value];
	};
	return property;
}

+ (WKDProperty *)nameOf:(NSString *)type
{
	/* A text annotation's text is its name. */
	if ([type isEqualToString:@"textAnnotation"]) {
		WKDProperty *text = [WKDProperty labelled:@"Text" key:@"name"];
		text.kind = WKDPropertyLongText;
		return text;
	}
	return [WKDProperty labelled:@"Name" key:@"name"];
}

+ (WKDProperty *)documentation
{
	WKDProperty *documentation = [WKDProperty labelled:@"Documentation" key:@"documentation"];
	documentation.kind = WKDPropertyLongText;
	return documentation;
}

+ (NSArray *)flowSections
{
	WKDProperty *condition = [WKDProperty labelled:@"Condition" key:@"condition"];
	condition.placeholder = @"amount > 100";
	[condition holdingExpressionAt:WFExpressionPlaceExpression];
	/* The source's default: written on the source, not the flow. */
	WKDProperty *isDefault = [WKDProperty propertyLabelled:@"Default flow" kind:WKDPropertyCheck
	                                                 write:^BOOL(WKDEditor *editor, NSString *elementId, NSString *value, NSString **reason) {
		return [editor setFlow:elementId isDefault:[value isEqualToString:@"true"]];
	}];
	isDefault.reads = ^NSString *(WKDEditor *editor, NSString *elementId) {
		WKDFlow *flow = [editor.model flowWithId:elementId];
		return flow != nil && flow.source.defaultFlow == flow ? @"true" : @"false";
	};
	return @[ [WKDSection sectionTitled:@"Flow" properties:@[ condition, isDefault ]] ];
}

/* A complex gateway's activationCondition, which sees the tokens waiting
 * at it as activationCount and activationCounts. */
+ (WKDProperty *)activationCondition
{
	WKDProperty *condition = [WKDProperty labelled:@"Activation condition" key:@"activationCondition"];
	condition.placeholder = @"activationCount >= 2";
	return [condition holdingExpressionAt:WFExpressionPlaceExpression];
}

/* An ad-hoc subprocess's ordering, whether what still runs is canceled
 * when it completes, and its completion condition. */
+ (NSArray *)adHoc
{
	WKDProperty *ordering = [[WKDProperty labelled:@"Ordering" key:@"ordering"]
		choosingFrom:@[ @"Parallel", @"Sequential" ] titled:@[ @"Parallel", @"Sequential: one at a time" ]];
	ordering.defaultValue = @"Parallel";
	WKDProperty *condition = [WKDProperty labelled:@"Completion condition" key:@"completionCondition"];
	condition.placeholder = @"done";
	return @[ ordering, [WKDProperty checkLabelled:@"Cancel remaining instances" key:@"cancelRemainingInstances"],
	          [condition holdingExpressionAt:WFExpressionPlaceExpression] ];
}

+ (NSArray *)userTask
{
	NSMutableArray *properties = [NSMutableArray array];
	for (NSArray *pair in @[ @[ @"Assignee", @"assignee" ], @[ @"Candidate users", @"candidateUsers" ],
	                          @[ @"Candidate groups", @"candidateGroups" ], @[ @"Due date", @"dueDate" ],
	                          @[ @"Follow-up date", @"followUpDate" ], @[ @"Priority", @"priority" ] ]) {
		[properties addObject:[[WKDProperty labelled:pair[0] key:pair[1]] holdingExpressionAt:WFExpressionPlaceAttribute]];
	}
	((WKDProperty *)properties[2]).placeholder = @"managers, department:purchasing";
	((WKDProperty *)properties[0]).placeholder = @"ann, ${owner}, =reviewer";
	return properties;
}

/* A form or a flow of a model the process imports (ORMKit's: WFModelForms),
 * by its form key: a choice of those beside the process, or none. A key
 * naming one the process no longer imports is offered as it is, and said. */
+ (WKDProperty *)modelFormIn:(WKDEditor *)editor
{
	NSDictionary *beside = editor.resourcesBeside != nil ? editor.resourcesBeside() ?: @{} : @{};
	NSArray<WFModelForm *> *forms = [WFModelForms formsImportedBy:[editor.document XMLData] resources:beside];
	NSMutableArray *values = [NSMutableArray arrayWithObject:@""], *titles = [NSMutableArray arrayWithObject:@"None"];
	for (WFModelForm *form in forms) {
		[values addObject:form.formKey];
		[titles addObject:form.title];
	}
	WKDProperty *property = [WKDProperty propertyLabelled:@"Model form" kind:WKDPropertyChoice
	                                                write:^BOOL(WKDEditor *editor, NSString *elementId, NSString *value, NSString **reason) {
		NSString *key = [[editor settingsHolder:elementId] setting:@"formKey"];
		if ([value length] == 0 && ![key hasPrefix:@"ormkit:"]) {
			return YES;
		}
		return [editor setSetting:@"formKey" to:value of:elementId action:@"Model form"];
	}];
	property.reads = ^NSString *(WKDEditor *editor, NSString *elementId) {
		NSString *key = [[editor settingsHolder:elementId] setting:@"formKey"];
		return [key hasPrefix:@"ormkit:"] ? key : @"";
	};
	return [property choosingFrom:values titled:titles];
}

+ (NSArray *)form
{
	WKDProperty *key = [WKDProperty labelled:@"Form key" key:@"formKey"];
	key.placeholder = @"embedded:deployment:order.xhtml";
	/* The form beside the process, in the form designer: made from the
	 * fields first when there is none. */
	WKDProperty *edit = [[WKDProperty alloc] init];
	edit.label = @"Edit Form…";
	edit.kind = WKDPropertyButton;
	edit.actionName = @"editForm:";
	return @[ key, [WKDProperty labelled:@"Form handler" key:@"formHandlerClass"], edit ];
}

/* How a service or send task runs: by a worker on a topic, or a delegate
 * the host registers, by class name or expression. */
+ (NSArray *)implementation
{
	WKDProperty *kind = [WKDProperty labelled:@"Implementation" key:@"implementation"];
	kind.kind = WKDPropertyChoice;
	kind.values = @[ @"", @"external", @"class", @"expression" ];
	kind.titles = @[ @"None", @"External task", @"Delegate class", @"Delegate expression" ];
	WKDProperty *topic = [WKDProperty labelled:@"Topic" key:@"topic"];
	topic.placeholder = @"For an external task";
	WKDProperty *class = [WKDProperty labelled:@"Delegate class" key:@"delegateClass"];
	WKDProperty *expression = [WKDProperty labelled:@"Delegate expression" key:@"delegateExpression"];
	expression.placeholder = @"${mailer}";
	[expression holdingExpressionAt:WFExpressionPlaceAttribute];
	return @[ kind, topic, class, expression, [WKDProperty labelled:@"Task priority" key:@"taskPriority"] ];
}

+ (NSArray *)bindings
{
	return @[ @[ @"", @"deployment", @"version", @"versionTag" ],
	          @[ @"Latest", @"Same deployment", @"Version", @"Version tag" ] ];
}

+ (NSArray *)businessRule
{
	NSArray *binding = [self bindings];
	WKDProperty *tenant = [WKDProperty labelled:@"Tenant" key:@"decisionRefTenantId"];
	tenant.placeholder = @"The process's tenant; a tenant id, or ${expression}";
	/* The decision, in the decision editor: a file of its own made for it
	 * when no DMN file beside the process defines it. */
	WKDProperty *edit = [[WKDProperty alloc] init];
	edit.label = @"Edit Decision…";
	edit.kind = WKDPropertyButton;
	edit.actionName = @"editDecision:";
	return @[ [WKDProperty labelled:@"Decision" key:@"decisionRef"], edit,
	          [[WKDProperty labelled:@"Binding" key:@"decisionRefBinding"] choosingFrom:binding[0] titled:binding[1]],
	          [WKDProperty labelled:@"Version" key:@"decisionRefVersion"],
	          [WKDProperty labelled:@"Version tag" key:@"decisionRefVersionTag"], tenant,
	          [WKDProperty labelled:@"Result variable" key:@"resultVariable"],
	          [[WKDProperty labelled:@"Map result" key:@"mapDecisionResult"] choosingFrom:@[ @"", @"singleResult", @"singleEntry", @"collectEntries" ] titled:@[ @"Result list", @"Single result", @"Single entry", @"Collect entries" ]] ];
}

+ (NSArray *)callActivity
{
	NSArray *binding = [self bindings];
	/* A call activity calls a process or a case: naming one forgets the
	 * other (-[WKDNode setSetting:to:]). */
	WKDProperty *called = [WKDProperty labelled:@"Called process" key:@"calledElement"];
	called.placeholder = @"A process key, or ${expression}";
	WKDProperty *calledCase = [WKDProperty labelled:@"Called case" key:@"caseRef"];
	calledCase.placeholder = @"Or a CMMN case key, or ${expression}";
	WKDProperty *mapping = [WKDProperty labelled:@"Mapping delegate" key:@"variableMappingDelegateExpression"];
	mapping.placeholder = @"${mapper}";
	WKDProperty *tenant = [WKDProperty labelled:@"Tenant" key:@"calledElementTenantId"];
	tenant.placeholder = @"The process's tenant; a tenant id, or ${expression}";
	WKDProperty *caseTenant = [WKDProperty labelled:@"Case tenant" key:@"caseTenantId"];
	caseTenant.placeholder = @"The process's tenant; a tenant id, or ${expression}";
	return @[ called,
	          [[WKDProperty labelled:@"Binding" key:@"calledElementBinding"] choosingFrom:binding[0] titled:binding[1]],
	          [WKDProperty labelled:@"Version" key:@"calledElementVersion"],
	          [WKDProperty labelled:@"Version tag" key:@"calledElementVersionTag"], tenant,
	          [WKDProperty labelled:@"Mapping class" key:@"variableMappingClass"], mapping,
	          calledCase,
	          [[WKDProperty labelled:@"Case binding" key:@"caseBinding"] choosingFrom:@[ @"", @"deployment", @"version" ] titled:@[ @"Latest", @"Same deployment", @"Version" ]],
	          [WKDProperty labelled:@"Case version" key:@"caseVersion"], caseTenant ];
}

+ (WKDProperty *)scriptAction
{
	WKDProperty *action = [WKDProperty labelled:@"Action" key:@"scriptAction"];
	action.placeholder = @"The service handler's action key";
	return action;
}

/* The retry cycle: camunda:failedJobRetryTimeCycle among the extensions. */
+ (WKDProperty *)retryCycle
{
	WKDProperty *retry = [WKDProperty labelled:@"Retry cycle" key:@"retryTimeCycle"];
	retry.placeholder = @"R3/PT10M";
	return retry;
}

+ (NSArray *)asyncOfActivity:(BOOL)activity
{
	NSMutableArray *properties = [NSMutableArray arrayWithObjects:
		[WKDProperty checkLabelled:@"Asynchronous before" key:@"asyncBefore"],
		[WKDProperty checkLabelled:@"Asynchronous after" key:@"asyncAfter"],
		[WKDProperty checkLabelled:@"Exclusive" key:@"exclusive"], nil];
	if (activity) {
		[properties addObject:[self retryCycle]];
	}
	return properties;
}

/* The loop: none, multi-instance -- parallel or sequential, and what it
 * runs over -- or a standard loop, with its condition and maximum. Only
 * the node's kind of loop shows its fields. */
+ (NSArray *)loopOf:(WKDNode *)activity
{
	WKDProperty *loop = [[WKDProperty labelled:@"Loop" key:@"loop"]
		choosingFrom:@[ @"", @"parallel", @"sequential", @"standard" ]
		titled:@[ @"None", @"Parallel instances", @"Sequential instances", @"Standard loop" ]];
	if ([activity.loop isEqualToString:@"standard"]) {
		WKDProperty *condition = [[WKDProperty labelled:@"Loop condition" key:@"loopCondition"]
			holdingExpressionAt:WFExpressionPlaceExpression];
		condition.placeholder = @"not(approved)";
		WKDProperty *maximum = [WKDProperty labelled:@"Loop maximum" key:@"loopMaximum"];
		maximum.placeholder = @"10";
		return @[ loop, condition, [WKDProperty checkLabelled:@"Test before" key:@"testBefore"], maximum ];
	}
	if (activity.loop == nil) {
		return @[ loop ];
	}
	WKDProperty *collection = [[WKDProperty labelled:@"Collection" key:@"collection"]
		holdingExpressionAt:WFExpressionPlaceExpression];
	collection.placeholder = @"reviewers";
	/* loopDataOutputRef, a variable's name, and outputDataItem's name. */
	WKDProperty *outputs = [WKDProperty labelled:@"Output collection" key:@"loopDataOutputRef"];
	outputs.placeholder = @"verdicts";
	WKDProperty *output = [WKDProperty labelled:@"Output element" key:@"outputElement"];
	output.placeholder = @"verdict";
	/* Which events the body throws as instances complete; their events
	 * and complex behavior definitions are edited in the text. */
	WKDProperty *behavior = [[WKDProperty labelled:@"Behavior" key:@"behavior"]
		choosingFrom:@[ @"All", @"None", @"One", @"Complex" ]
		titled:@[ @"All: no events", @"None: an event each time", @"One: an event the first time", @"Complex: by condition" ]];
	behavior.defaultValue = @"All";
	return @[ loop, collection,
	          [WKDProperty labelled:@"Element variable" key:@"elementVariable"],
	          [[WKDProperty labelled:@"Cardinality" key:@"loopCardinality"] holdingExpressionAt:WFExpressionPlaceExpression],
	          [[WKDProperty labelled:@"Completion" key:@"instancesCompletion"] holdingExpressionAt:WFExpressionPlaceExpression],
	          outputs, output, behavior,
	          [WKDProperty checkLabelled:@"Body asynchronous before" key:@"bodyAsyncBefore"],
	          [WKDProperty checkLabelled:@"Body asynchronous after" key:@"bodyAsyncAfter"],
	          [WKDProperty checkLabelled:@"Body exclusive" key:@"bodyExclusive"] ];
}

/* A timer's kind -- a date, a duration, a cycle -- and its text. */
+ (NSArray *)timer
{
	WKDProperty *kind = [[WKDProperty labelled:@"Timer" key:@"timerKind"]
		choosingFrom:@[ @"timeDuration", @"timeDate", @"timeCycle" ] titled:@[ @"Duration", @"Date", @"Cycle" ]];
	WKDProperty *value = [[WKDProperty labelled:@"When" key:@"timerValue"] holdingExpressionAt:WFExpressionPlaceAttribute];
	value.placeholder = @"PT1H, 2026-12-31T09:00, R3/PT10M";
	return @[ kind, value ];
}

+ (NSArray *)eventOf:(WKDNode *)node
{
	NSString *type = node.type;
	NSString *definition = node.eventDefinition;
	NSMutableArray *properties = [NSMutableArray array];
	if ([definition isEqualToString:@"timerEventDefinition"]) {
		[properties addObjectsFromArray:[self timer]];
	} else if ([definition isEqualToString:@"messageEventDefinition"]) {
		[properties addObject:[WKDProperty labelled:@"Message" reference:@"messageRef" to:@"message" by:@"name"]];
	} else if ([definition isEqualToString:@"signalEventDefinition"]) {
		[properties addObject:[WKDProperty labelled:@"Signal" reference:@"signalRef" to:@"signal" by:@"name"]];
	} else if ([definition isEqualToString:@"errorEventDefinition"]) {
		[properties addObject:[WKDProperty labelled:@"Error code" reference:@"errorRef" to:@"error" by:@"errorCode"]];
		if (![type isEqualToString:@"endEvent"]) {
			[properties addObject:[WKDProperty labelled:@"Code variable" key:@"errorCodeVariable"]];
		}
	} else if ([definition isEqualToString:@"escalationEventDefinition"]) {
		[properties addObject:[WKDProperty labelled:@"Escalation code" reference:@"escalationRef" to:@"escalation" by:@"escalationCode"]];
	} else if ([definition isEqualToString:@"conditionalEventDefinition"]) {
		[properties addObject:[[WKDProperty labelled:@"Condition" key:@"eventCondition"] holdingExpressionAt:WFExpressionPlaceExpression]];
		[properties addObject:[WKDProperty labelled:@"Variable" key:@"variableName"]];
		[properties addObject:[WKDProperty labelled:@"Variable events" key:@"variableEvents"]];
	} else if ([definition isEqualToString:@"linkEventDefinition"]) {
		[properties addObject:[WKDProperty labelled:@"Link" key:@"linkName"]];
	} else if ([definition isEqualToString:@"compensateEventDefinition"]
	           && ([type isEqualToString:@"intermediateThrowEvent"] || [type isEqualToString:@"endEvent"])) {
		/* What a compensation throw compensates, and whether it waits. */
		WKDProperty *activity = [WKDProperty labelled:@"Activity" key:@"compensatedActivity"];
		activity.placeholder = @"Every completed activity";
		[properties addObject:activity];
		[properties addObject:[WKDProperty checkLabelled:@"Wait for completion" key:@"waitForCompletion"]];
	}
	if ([type isEqualToString:@"boundaryEvent"]) {
		[properties addObject:[WKDProperty checkLabelled:@"Interrupting" key:@"interrupting"]];
	}
	return properties;
}

+ (NSArray *)processSections
{
	WKDProperty *groups = [WKDProperty labelled:@"Starter groups" key:@"candidateStarterGroups"];
	groups.placeholder = @"Anyone may start it";
	return @[ [WKDSection sectionTitled:@"Process" properties:@[ [self identifier], [WKDProperty labelled:@"Name" key:@"name"],
	                                        [WKDProperty checkLabelled:@"Executable" key:@"isExecutable"],
	                                        [WKDProperty labelled:@"Version tag" key:@"versionTag"],
	                                        [self documentation] ]],
	          [WKDSection sectionTitled:@"Starting" properties:@[ groups, [WKDProperty labelled:@"Starter users" key:@"candidateStarterUsers"] ]],
	          [WKDSection sectionTitled:@"Running" properties:@[ [WKDProperty labelled:@"History days" key:@"historyTimeToLive"],
	                                        [WKDProperty labelled:@"Task priority" key:@"taskPriority"] ]] ];
}

+ (WKDProperty *)parametersAsInputs:(BOOL)inputs
{
	WKDProperty *table = [WKDProperty tableLabelled:inputs ? @"Inputs" : @"Outputs"
	                                            key:inputs ? @"inputParameters" : @"outputParameters"
	                                     entryClass:[WKDParameter class]
	                                        columns:@[ [WKDColumn textColumn:@"Variable" share:1], [WKDColumn valueColumn:@"Value" share:1.6] ]
	                                       blankRow:@[ @"", @"" ]];
	table.placeholder = inputs ? @"Local variables, set as the activity is entered"
		: @"Variables set where the activity is, as it completes";
	return table;
}

/* camunda:field, on a delegate or a listener: a name, and text or an
 * expression. */
+ (WKDProperty *)fields
{
	WKDProperty *table = [WKDProperty tableLabelled:@"Fields" key:@"fields" entryClass:[WKDField class]
	                                        columns:@[ [WKDColumn textColumn:@"Field" share:1],
		[WKDColumn choiceColumn:@"As" values:@[ @"string", @"expression" ] titles:@[ @"Text", @"Expression" ] share:0.9],
		[WKDColumn valueColumn:@"Value" share:1.4] ] blankRow:@[ @"", @"string", @"" ]];
	table.placeholder = @"Set on the delegate by key-value coding";
	return table;
}

/* camunda:executionListener or camunda:taskListener: when, and the delegate
 * it calls, by class or by name, with its fields. */
+ (WKDProperty *)listenersOfTask:(BOOL)task events:(NSArray *)events
{
	NSDictionary *titles = @{ @"start": @"Start", @"end": @"End", @"take": @"Take", @"create": @"Create",
	                          @"assignment": @"Assignment", @"complete": @"Complete", @"delete": @"Delete" };
	NSMutableArray *eventTitles = [NSMutableArray array];
	for (NSString *event in events) {
		[eventTitles addObject:[titles objectForKey:event]];
	}
	WKDProperty *table = [WKDProperty tableLabelled:task ? @"Task listeners" : @"Execution listeners"
	                                            key:task ? @"taskListeners" : @"executionListeners"
	                                     entryClass:[WKDListener class]
	                                        columns:@[ [WKDColumn choiceColumn:@"On" values:events titles:eventTitles share:0.9],
		[WKDColumn choiceColumn:@"By" values:@[ @"class", @"delegateExpression" ] titles:@[ @"Class", @"Name" ] share:0.8],
		[WKDColumn valueColumn:@"Delegate" share:1.5] ] blankRow:@[ [events firstObject], @"delegateExpression", @"" ]];
	table.details = @[ [self fields] ];
	table.placeholder = @"Host code, as a delegate is found: a class, or ${name} registered";
	return table;
}

/* A call activity's camunda:in or camunda:out: a variable by name, an
 * expression's value (sourceExpression), every variable, or the business
 * key passed on; read from the activity's own variables or all it sees
 * (local), or set on it or where the variable is. */
+ (WKDProperty *)callVariablesAsInputs:(BOOL)inputs
{
	NSArray *kinds = inputs ? @[ @"variable", @"expression", @"all", @"businessKey" ]
		: @[ @"variable", @"expression", @"all" ];
	NSArray *kindTitles = inputs ? @[ @"Variable", @"Expression", @"All", @"Business key" ]
		: @[ @"Variable", @"Expression", @"All" ];
	WKDProperty *table = [WKDProperty tableLabelled:inputs ? @"Passed in" : @"Passed back"
	                                            key:inputs ? @"inVariables" : @"outVariables"
	                                     entryClass:[WKDCallVariable class]
	                                        columns:@[ [WKDColumn choiceColumn:@"What" values:kinds titles:kindTitles share:1.35],
		[WKDColumn textColumn:@"From" share:1], [WKDColumn textColumn:@"To" share:1],
		[WKDColumn choiceColumn:inputs ? @"Reads" : @"Sets" values:@[ @"", @"local" ]
		                 titles:inputs ? @[ @"All it sees", @"Its own" ] : @[ @"Where it is", @"Its own" ] share:1.1] ]
	                                       blankRow:@[ @"variable", @"", @"", @"" ]];
	table.placeholder = inputs ? @"Variables of this instance the called one starts with"
		: @"Variables of the called instance this one takes back";
	return table;
}

/* A form field's constraints other than required and readonly, which are
 * its own columns: a name and its configuration. */
+ (WKDProperty *)fieldConstraints
{
	NSArray *names = @[ @"minlength", @"maxlength", @"min", @"max" ];
	WKDProperty *table = [WKDProperty tableLabelled:@"Constraints" key:@"constraints" entryClass:[WKDFieldConstraint class]
	                                        columns:@[ [WKDColumn choiceColumn:@"Constraint" values:names
		titles:@[ @"Shortest", @"Longest", @"Least", @"Most" ] share:1], [WKDColumn textColumn:@"Value" share:1] ]
	                                       blankRow:@[ @"minlength", @"" ]];
	table.placeholder = @"A text's length, a number's or a date's bounds";
	return table;
}

/* An enum field's values: an id, what is stored, and its name, what is shown. */
+ (WKDProperty *)fieldValues
{
	WKDProperty *table = [WKDProperty tableLabelled:@"Values" key:@"values" entryClass:[WKDFieldValue class]
	                                        columns:@[ [WKDColumn textColumn:@"Id" share:1], [WKDColumn textColumn:@"Name" share:1.4] ]
	                                       blankRow:@[ @"", @"" ]];
	table.placeholder = @"An enum field's choices";
	return table;
}

/* A field's camunda:properties: what the form's renderer is told. */
+ (WKDProperty *)fieldProperties
{
	WKDProperty *table = [WKDProperty tableLabelled:@"Properties" key:@"properties" entryClass:[WKDFieldProperty class]
	                                        columns:@[ [WKDColumn textColumn:@"Property" share:1], [WKDColumn textColumn:@"Value" share:1.4] ]
	                                       blankRow:@[ @"", @"" ]];
	table.placeholder = @"Hints for the form, by name";
	return table;
}

/* camunda:formData's fields: the form the engine makes, a control each. */
+ (WKDProperty *)formFields
{
	NSArray *types = @[ @"string", @"long", @"boolean", @"date", @"enum" ];
	/* Short titles: the columns are narrow. */
	WKDColumn *required = [WKDColumn textColumn:@"Req." share:0.55];
	required.kind = WKDPropertyCheck;
	WKDColumn *readonly = [WKDColumn textColumn:@"R/O" share:0.55];
	readonly.kind = WKDPropertyCheck;
	WKDColumn *defaultValue = [WKDColumn valueColumn:@"Default" share:1];
	WKDProperty *table = [WKDProperty tableLabelled:@"Fields" key:@"formFields" entryClass:[WKDFormField class]
	                                        columns:@[ [WKDColumn textColumn:@"Field" share:1], [WKDColumn textColumn:@"Label" share:1.1],
		[WKDColumn choiceColumn:@"Type" values:types titles:@[ @"Text", @"Number", @"Yes/No", @"Date", @"Choice" ] share:0.95],
		defaultValue, required, readonly ] blankRow:@[ @"", @"", @"string", @"", @"false", @"false" ]];
	table.details = @[ [self fieldConstraints], [self fieldValues], [self fieldProperties] ];
	table.placeholder = @"The engine makes the form: a control each, the field's variable bound";
	return table;
}

/* A start form's field whose value is the new instance's business key. */
+ (WKDProperty *)businessKeyField
{
	WKDProperty *property = [WKDProperty labelled:@"Business key" key:@"businessKeyField"];
	property.placeholder = @"The field that names the instance";
	return property;
}

/* The object-role models and flows the process imports (ORMKit's), a row
 * each by its place beside the process. */
+ (WKDProperty *)imports
{
	WKDColumn *location = [WKDColumn textColumn:@"File beside the process" share:1];
	location.placeholder = @"Logbook.orm, Records.flow";
	return [WKDProperty tableLabelled:@"Imported models and flows" key:@"imports" entryClass:[WKDImport class]
	                          columns:@[ location ] blankRow:@[ @"" ]];
}

+ (NSArray<WKDSection *> *)sectionsIn:(WKDEditor *)editor of:(NSString *)elementId
{
	WKDModelElement *element = [editor settingsHolder:elementId];
	NSString *type = WKDTypeOf(element);
	if (type == nil) {
		return @[];
	}
	WKDNode *node = [element isKindOfClass:[WKDNode class]] ? (WKDNode *)element : nil;
	if ([type isEqualToString:@"process"]) {
		return [[[self processSections] arrayByAddingObject:[WKDSection sectionTitled:@"Models" properties:@[ [self imports] ]]] arrayByAddingObject:
			[WKDSection sectionTitled:@"Listeners" properties:@[ [self listenersOfTask:NO events:@[ @"start", @"end" ]] ]]];
	}
	NSMutableArray *sections = [NSMutableArray arrayWithObject:[WKDSection sectionTitled:@"General" properties:@[
		[self identifier], [self nameOf:type], [self documentation] ]]];
	if ([type isEqualToString:@"sequenceFlow"]) {
		[sections addObjectsFromArray:[self flowSections]];
		[sections addObject:[WKDSection sectionTitled:@"Listeners" properties:@[ [self listenersOfTask:NO events:@[ @"take" ]] ]]];
		return sections;
	}
	if ([type isEqualToString:@"messageFlow"]) {
		/* The message it carries, which its target waits for by name. */
		[sections addObject:[WKDSection sectionTitled:@"Message" properties:@[
			[WKDProperty labelled:@"Message" reference:@"messageRef" to:@"message" by:@"name"] ]]];
		return sections;
	}
	WKDElementType *elementType = [WKDElementType named:type];
	WKDShapeKind kind = elementType.kind;
	if ([type isEqualToString:@"userTask"]) {
		[sections addObject:[WKDSection sectionTitled:@"Assignment" properties:[self userTask]]];
		[sections addObject:[WKDSection sectionTitled:@"Form" properties:[[@[ [self modelFormIn:editor] ] arrayByAddingObjectsFromArray:[self form]]
			arrayByAddingObject:[self formFields]]]];
	} else if ([type isEqualToString:@"serviceTask"] || [type isEqualToString:@"sendTask"]) {
		/* A send task sends its message as it completes: at once without
		 * an implementation. */
		if ([type isEqualToString:@"sendTask"]) {
			[sections addObject:[WKDSection sectionTitled:@"Message" properties:@[
				[WKDProperty labelled:@"Message" reference:@"messageRef" to:@"message" by:@"name"] ]]];
		}
		[sections addObject:[WKDSection sectionTitled:@"Implementation" properties:[[self implementation] arrayByAddingObject:[self fields]]]];
	} else if ([type isEqualToString:@"businessRuleTask"]) {
		[sections addObject:[WKDSection sectionTitled:@"Decision" properties:[self businessRule]]];
	} else if ([type isEqualToString:@"scriptTask"]) {
		[sections addObject:[WKDSection sectionTitled:@"Script" properties:@[ [self scriptAction] ]]];
	} else if ([type isEqualToString:@"callActivity"]) {
		[sections addObject:[WKDSection sectionTitled:@"Called Process" properties:[[self callActivity] arrayByAddingObjectsFromArray:
			@[ [self callVariablesAsInputs:YES], [self callVariablesAsInputs:NO] ]]]];
	} else if ([type isEqualToString:@"receiveTask"]) {
		[sections addObject:[WKDSection sectionTitled:@"Message" properties:@[ [WKDProperty labelled:@"Message" reference:@"messageRef" to:@"message" by:@"name"],
		                                                  [WKDProperty checkLabelled:@"Starts the process" key:@"instantiate"] ]]];
	} else if ([type isEqualToString:@"complexGateway"]) {
		[sections addObject:[WKDSection sectionTitled:@"Activation" properties:@[ [self activationCondition] ]]];
	} else if ([type isEqualToString:@"adHocSubProcess"]) {
		[sections addObject:[WKDSection sectionTitled:@"Ad-hoc" properties:[self adHoc]]];
	} else if (elementType.isContainer) {
		[sections addObject:[WKDSection sectionTitled:@"Subprocess" properties:@[ [WKDProperty checkLabelled:@"Event subprocess" key:@"eventSubProcess"] ]]];
	}
	if (kind == WKDShapeEvent) {
		NSArray *event = [self eventOf:node];
		if ([event count] > 0) {
			[sections addObject:[WKDSection sectionTitled:@"Event" properties:event]];
		}
		if ([type isEqualToString:@"startEvent"] && node.eventDefinition == nil) {
			[sections addObject:[WKDSection sectionTitled:@"Form" properties:[[self form] arrayByAddingObjectsFromArray:
				@[ [self businessKeyField], [self formFields] ]]]];
		}
	}
	if (kind == WKDShapeEvent) {
		/* An event's data: a catch event's outputs, from what fired it;
		 * a message or signal throw's inputs, what it carries. */
		NSString *definition = node.eventDefinition;
		BOOL fired = [@[ @"messageEventDefinition", @"signalEventDefinition" ] containsObject:definition ?: @""];
		BOOL catching = [@[ @"startEvent", @"intermediateCatchEvent", @"boundaryEvent" ] containsObject:type]
			&& (fired || [@[ @"timerEventDefinition", @"conditionalEventDefinition" ] containsObject:definition ?: @""]);
		BOOL throwing = [@[ @"intermediateThrowEvent", @"endEvent" ] containsObject:type] && fired;
		if (catching || throwing) {
			[sections addObject:[WKDSection sectionTitled:@"Input/Output" properties:@[ [self parametersAsInputs:throwing] ]]];
		}
	}
	if (kind == WKDShapeActivity) {
		[sections addObject:[WKDSection sectionTitled:@"Input/Output" properties:@[ [self parametersAsInputs:YES], [self parametersAsInputs:NO] ]]];
		[sections addObject:[WKDSection sectionTitled:@"Loop" properties:[self loopOf:(WKDNode *)[editor settingsHolder:elementId]]]];
	}
	if (elementType.isNode && kind != WKDShapeArtifact) {
		NSMutableArray *listeners = [NSMutableArray arrayWithObject:[self listenersOfTask:NO events:@[ @"start", @"end" ]]];
		if ([type isEqualToString:@"userTask"]) {
			[listeners addObject:[self listenersOfTask:YES events:@[ @"create", @"assignment", @"complete", @"delete" ]]];
		}
		[sections addObject:[WKDSection sectionTitled:@"Listeners" properties:listeners]];
		[sections addObject:[WKDSection sectionTitled:@"Continuation" properties:[self asyncOfActivity:kind == WKDShapeActivity]]];
	}
	return sections;
}

@end
