#import "WKDTables.h"
#import "WKDXML.h"

#pragma mark Values

@implementation WKDValue

+ (NSArray<NSString *> *)rowKeys
{
	return @[];
}

+ (NSSet<NSString *> *)flagKeys
{
	return [NSSet set];
}

+ (NSArray<NSString *> *)detailKeys
{
	return @[];
}

- (instancetype)init
{
	if ((self = [super init])) {
		for (NSString *key in [[self class] detailKeys]) {
			[self setValue:@[] forKey:key];
		}
	}
	return self;
}

+ (instancetype)valueWithRow:(NSArray<NSString *> *)row
{
	return [[[self alloc] init] valueWithRow:row];
}

- (NSArray<NSString *> *)row
{
	NSMutableArray *row = [NSMutableArray array];
	NSSet *flags = [[self class] flagKeys];
	for (NSString *key in [[self class] rowKeys]) {
		id value = [self valueForKey:key];
		[row addObject:[flags containsObject:key] ? ([value boolValue] ? @"true" : @"false") : value ?: @""];
	}
	return row;
}

- (id)copyWithZone:(NSZone *)zone
{
	WKDValue *copy = [[[self class] alloc] init];
	for (NSString *key in [[[self class] rowKeys] arrayByAddingObjectsFromArray:[[self class] detailKeys]]) {
		[copy setValue:[self valueForKey:key] forKey:key];
	}
	return copy;
}

- (instancetype)valueWithRow:(NSArray<NSString *> *)row
{
	WKDValue *made = [self copy];
	NSArray *keys = [[self class] rowKeys];
	NSSet *flags = [[self class] flagKeys];
	for (NSUInteger i = 0; i < [keys count]; i++) {
		NSString *text = i < [row count] ? [row objectAtIndex:i] : @"";
		NSString *key = [keys objectAtIndex:i];
		[made setValue:[flags containsObject:key] ? [NSNumber numberWithBool:[text isEqualToString:@"true"]] : text
		        forKey:key];
	}
	return made;
}

- (instancetype)valueWithDetail:(NSArray<WKDValue *> *)rows forKey:(NSString *)key
{
	WKDValue *made = [self copy];
	[made setValue:rows ?: @[] forKey:key];
	return made;
}

- (BOOL)isEqual:(id)other
{
	if (other == self) {
		return YES;
	}
	if (![other isKindOfClass:[self class]] || ![self isKindOfClass:[other class]]) {
		return NO;
	}
	for (NSString *key in [[[self class] rowKeys] arrayByAddingObjectsFromArray:[[self class] detailKeys]]) {
		id a = [self valueForKey:key], b = [other valueForKey:key];
		if (!(a == b || [a isEqual:b])) {
			return NO;
		}
	}
	return YES;
}

- (NSUInteger)hash
{
	return [[self row] hash];
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), [[self row] componentsJoinedByString:@", "]];
}

@end

@implementation WKDParameter
+ (NSArray *)rowKeys { return @[ @"name", @"value" ]; }
@end

@implementation WKDField
+ (NSArray *)rowKeys { return @[ @"name", @"kind", @"value" ]; }
@end

@implementation WKDListener
+ (NSArray *)rowKeys { return @[ @"event", @"kind", @"delegate" ]; }
+ (NSArray *)detailKeys { return @[ @"fields" ]; }
@end

@implementation WKDCallVariable
+ (NSArray *)rowKeys { return @[ @"kind", @"source", @"target", @"scope" ]; }
@end

@implementation WKDFieldConstraint
+ (NSArray *)rowKeys { return @[ @"name", @"config" ]; }
@end

@implementation WKDFieldValue
+ (NSArray *)rowKeys { return @[ @"valueId", @"name" ]; }
@end

@implementation WKDFieldProperty
+ (NSArray *)rowKeys { return @[ @"propertyId", @"value" ]; }
@end

@implementation WKDFormField
+ (NSArray *)rowKeys { return @[ @"fieldId", @"label", @"type", @"defaultValue", @"required", @"readOnly" ]; }
+ (NSSet *)flagKeys { return [NSSet setWithObjects:@"required", @"readOnly", nil]; }
+ (NSArray *)detailKeys { return @[ @"constraints", @"values", @"properties" ]; }
@end

@implementation WKDImport
+ (NSArray *)rowKeys { return @[ @"location" ]; }
@end

#pragma mark The XML of tables

typedef NSArray<NSXMLElement *> *(^WKDEntries)(NSXMLElement *container);
typedef NSArray<NSString *> *(^WKDReadRow)(NSXMLElement *entry, NSXMLDocument *document);
typedef void (^WKDWriteRow)(NSXMLElement *entry, NSArray<NSString *> *row, NSXMLDocument *document);
typedef NSXMLElement *(^WKDMakeEntry)(NSXMLElement *container, NSXMLDocument *document);
typedef void (^WKDTidy)(NSXMLElement *container);

/*
 * A table: its entries in what holds them -- the element, or a row's
 * entry for a detail -- each read as a row and written from one, made,
 * and what is left empty tidied away. Written, a row the XML has already
 * keeps its entry as it is; a changed row takes the next entry left over,
 * rewritten; the rest are made, or go; then they stand in the model's
 * order.
 */
@interface WKDTableSetting : WKDSetting
@property (nonatomic, strong) Class valueClass;
@property (nonatomic, copy) WKDEntries entries;
@property (nonatomic, copy) WKDReadRow readRow;
@property (nonatomic, copy) WKDWriteRow writeRow;
@property (nonatomic, copy) WKDMakeEntry makeEntry;
@property (nonatomic, copy) WKDTidy tidy;
/* Its rows' details, in the order of the value class's detailKeys. */
@property (nonatomic, copy) NSArray<WKDTableSetting *> *details;
@end

@implementation WKDTableSetting

- (id)emptyValue
{
	return @[];
}

- (WKDValue *)valueOf:(NSXMLElement *)entry document:(NSXMLDocument *)document
{
	WKDValue *value = [self.valueClass valueWithRow:self.readRow(entry, document)];
	NSArray *keys = [self.valueClass detailKeys];
	for (NSUInteger i = 0; i < [self.details count]; i++) {
		value = [value valueWithDetail:[[self.details objectAtIndex:i] readFrom:entry document:document]
		                        forKey:[keys objectAtIndex:i]];
	}
	return value;
}

- (id)readFrom:(NSXMLElement *)element document:(NSXMLDocument *)document
{
	NSMutableArray *values = [NSMutableArray array];
	for (NSXMLElement *entry in element != nil ? self.entries(element) : @[]) {
		[values addObject:[self valueOf:entry document:document]];
	}
	return values;
}

- (void)writeValue:(WKDValue *)value to:(NSXMLElement *)entry document:(NSXMLDocument *)document
{
	self.writeRow(entry, [value row], document);
	NSArray *keys = [self.valueClass detailKeys];
	for (NSUInteger i = 0; i < [self.details count]; i++) {
		[[self.details objectAtIndex:i] write:[value valueForKey:[keys objectAtIndex:i]] to:entry document:document];
	}
}

- (void)write:(id)values to:(NSXMLElement *)container document:(NSXMLDocument *)document
{
	NSArray *existing = self.entries(container);
	NSMutableArray *read = [NSMutableArray array];
	for (NSXMLElement *entry in existing) {
		[read addObject:[self valueOf:entry document:document]];
	}
	NSUInteger count = [values count];
	NSMutableArray *chosen = [NSMutableArray array];
	for (NSUInteger i = 0; i < count; i++) {
		[chosen addObject:[NSNull null]];
	}
	NSMutableIndexSet *used = [NSMutableIndexSet indexSet];
	for (NSUInteger i = 0; i < count; i++) {
		for (NSUInteger j = 0; j < [existing count]; j++) {
			if (![used containsIndex:j] && [[read objectAtIndex:j] isEqual:[values objectAtIndex:i]]) {
				[chosen replaceObjectAtIndex:i withObject:[existing objectAtIndex:j]];
				[used addIndex:j];
				break;
			}
		}
	}
	NSUInteger next = 0;
	for (NSUInteger i = 0; i < count; i++) {
		if ([chosen objectAtIndex:i] != [NSNull null]) {
			continue;
		}
		while (next < [existing count] && [used containsIndex:next]) {
			next++;
		}
		NSXMLElement *entry;
		if (next < [existing count]) {
			entry = [existing objectAtIndex:next];
			[used addIndex:next];
		} else {
			entry = self.makeEntry(container, document);
		}
		[self writeValue:[values objectAtIndex:i] to:entry document:document];
		[chosen replaceObjectAtIndex:i withObject:entry];
	}
	for (NSUInteger j = 0; j < [existing count]; j++) {
		if (![used containsIndex:j]) {
			[[existing objectAtIndex:j] detach];
		}
	}
	/* In the model's order, in the places they have between them. */
	NSXMLElement *parent = (NSXMLElement *)[[chosen firstObject] parent];
	BOOL together = parent != nil;
	NSMutableArray *places = [NSMutableArray array];
	for (NSXMLElement *entry in chosen) {
		together = together && [entry parent] == parent;
		[places addObject:[NSNumber numberWithUnsignedInteger:[entry index]]];
	}
	NSArray *sorted = [places sortedArrayUsingSelector:@selector(compare:)];
	if (together && ![sorted isEqualToArray:places]) {
		for (NSXMLElement *entry in chosen) {
			[entry detach];
		}
		for (NSUInteger i = 0; i < count; i++) {
			[parent insertChild:[chosen objectAtIndex:i] atIndex:[[sorted objectAtIndex:i] unsignedIntegerValue]];
		}
	}
	if (self.tidy != nil) {
		self.tidy(container);
	}
}

@end

static WKDTableSetting *
WKDTable(NSString *key, Class valueClass, WKDEntries entries, WKDReadRow read, WKDWriteRow write, WKDMakeEntry make,
         WKDTidy tidy)
{
	WKDTableSetting *table = [[WKDTableSetting alloc] initWithKey:key];
	table.valueClass = valueClass;
	table.entries = entries;
	table.readRow = read;
	table.writeRow = write;
	table.makeEntry = make;
	table.tidy = tidy;
	return table;
}

static NSXMLElement *
WKDExtensions(NSXMLElement *element)
{
	return WKDChild(element, WKDBpmnNamespace, @"extensionElements");
}

static BOOL
WKDHoldsElements(NSXMLElement *element)
{
	for (NSXMLNode *child in [element children]) {
		if ([child kind] == NSXMLElementKind) {
			return YES;
		}
	}
	return NO;
}

/* What is left empty goes: a wrapper with nothing in it, then the
 * extension elements. */
static void
WKDTidyExtensions(NSXMLElement *element, NSString *wrapper)
{
	NSXMLElement *extensions = WKDExtensions(element);
	if (wrapper != nil) {
		NSXMLElement *holder = WKDChild(extensions, WKDCamundaNamespace, wrapper);
		if (holder != nil && !WKDHoldsElements(holder)) {
			[holder detach];
		}
	}
	if (extensions != nil && !WKDHoldsElements(extensions)) {
		[extensions detach];
	}
}

/* A new camunda: element at the end of what holds it. */
static NSXMLElement *
WKDAppendCamunda(NSXMLDocument *document, NSXMLElement *holder, NSString *local)
{
	NSXMLElement *entry = WKDNewElement(document, WKDCamundaNamespace, local);
	[holder addChild:entry];
	return entry;
}

/* A parameter's value as text: the element's own, or a camunda:list or
 * camunda:map written as the FEEL the engine reads it as. */
static NSString *
WKDParameterText(NSXMLElement *parameter)
{
	NSXMLElement *structured = [WKDChildren(parameter, WKDCamundaNamespace, nil) firstObject];
	if (structured == nil) {
		return [[parameter stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	}
	NSString *(^item)(NSXMLElement *) = ^NSString *(NSXMLElement *value) {
		NSString *text = WKDParameterText(value);
		if ([text hasPrefix:@"="]) {
			return [text substringFromIndex:1];
		}
		if (([text hasPrefix:@"${"] || [text hasPrefix:@"#{"]) && [text hasSuffix:@"}"]) {
			return [text substringWithRange:NSMakeRange(2, [text length] - 3)];
		}
		return [NSString stringWithFormat:@"\"%@\"", [text stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]];
	};
	NSMutableArray *parts = [NSMutableArray array];
	if ([[structured localName] isEqualToString:@"list"]) {
		for (NSXMLElement *value in WKDChildren(structured, WKDCamundaNamespace, nil)) {
			[parts addObject:item(value)];
		}
		return [NSString stringWithFormat:@"=[%@]", [parts componentsJoinedByString:@", "]];
	}
	if ([[structured localName] isEqualToString:@"map"]) {
		for (NSXMLElement *entry in WKDChildren(structured, WKDCamundaNamespace, @"entry")) {
			[parts addObject:[NSString stringWithFormat:@"\"%@\": %@", WKDAttribute(entry, @"key") ?: @"", item(entry)]];
		}
		return [NSString stringWithFormat:@"={%@}", [parts componentsJoinedByString:@", "]];
	}
	return [NSString stringWithFormat:@"camunda:%@", [structured localName]];
}

static NSXMLElement *
WKDFormData(NSXMLElement *element)
{
	return WKDChild(WKDExtensions(element), WKDCamundaNamespace, @"formData");
}

/* The constraint of that name in the field's validation, or nil. */
static NSXMLElement *
WKDConstraint(NSXMLElement *field, NSString *name)
{
	for (NSXMLElement *constraint in WKDChildren(WKDChild(field, WKDCamundaNamespace, @"validation"),
	                                             WKDCamundaNamespace, @"constraint")) {
		if ([WKDAttribute(constraint, @"name") isEqualToString:name]) {
			return constraint;
		}
	}
	return nil;
}

static void
WKDTidyField(NSXMLElement *field)
{
	for (NSString *local in @[ @"validation", @"properties" ]) {
		NSXMLElement *holder = WKDChild(field, WKDCamundaNamespace, local);
		if (holder != nil && !WKDHoldsElements(holder)) {
			[holder detach];
		}
	}
}

/* A constraint with no configuration -- required, readonly -- there or not. */
static void
WKDSetFlagConstraint(NSXMLDocument *document, NSXMLElement *field, NSString *name, BOOL on)
{
	NSXMLElement *constraint = WKDConstraint(field, name);
	if (on && constraint == nil) {
		NSXMLElement *validation = WKDEnsureChild(document, field, WKDCamundaNamespace, @"validation");
		WKDSetAttribute(WKDAppendCamunda(document, validation, @"constraint"), @"name", name);
	} else if (!on) {
		[constraint detach];
	}
}

#pragma mark The tables

/* camunda:inputOutput's input or output parameters. */
static WKDTableSetting *
WKDParameters(BOOL inputs)
{
	NSString *local = inputs ? @"inputParameter" : @"outputParameter";
	return WKDTable(inputs ? @"inputParameters" : @"outputParameters", [WKDParameter class], ^NSArray *(NSXMLElement *element) {
		NSXMLElement *holder = WKDChild(WKDExtensions(element), WKDCamundaNamespace, @"inputOutput");
		return holder != nil ? WKDChildren(holder, WKDCamundaNamespace, local) : @[];
	}, ^NSArray *(NSXMLElement *entry, NSXMLDocument *document) {
		return @[ WKDAttribute(entry, @"name") ?: @"", WKDParameterText(entry) ];
	}, ^(NSXMLElement *entry, NSArray *values, NSXMLDocument *document) {
		WKDSetAttribute(entry, @"name", [values[0] length] > 0 ? values[0] : nil);
		if (![values[1] isEqualToString:WKDParameterText(entry)]) {
			[entry setStringValue:values[1]];
		}
	}, ^NSXMLElement *(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *extensions = WKDEnsureChild(document, element, WKDBpmnNamespace, @"extensionElements");
		NSXMLElement *holder = WKDEnsureChild(document, extensions, WKDCamundaNamespace, @"inputOutput");
		NSXMLElement *entry = WKDNewElement(document, WKDCamundaNamespace, local);
		/* Inputs before outputs, as the schema has them. */
		NSXMLElement *firstOutput = inputs ? WKDChild(holder, WKDCamundaNamespace, @"outputParameter") : nil;
		if (firstOutput != nil) {
			[holder insertChild:entry atIndex:[firstOutput index]];
		} else {
			[holder addChild:entry];
		}
		return entry;
	}, ^(NSXMLElement *element) {
		WKDTidyExtensions(element, @"inputOutput");
	});
}

/* camunda:field, on a delegate (in its extensions) or a listener. */
static WKDTableSetting *
WKDFields(BOOL inExtensions)
{
	return WKDTable(@"fields", [WKDField class], ^NSArray *(NSXMLElement *container) {
		NSXMLElement *holder = inExtensions ? WKDExtensions(container) : container;
		return holder != nil ? WKDChildren(holder, WKDCamundaNamespace, @"field") : @[];
	}, ^NSArray *(NSXMLElement *field, NSXMLDocument *document) {
		NSString *expression = WKDAttribute(field, @"expression") ?: WKDChildText(field, WKDCamundaNamespace, @"expression");
		NSString *text = WKDAttribute(field, @"stringValue") ?: WKDChildText(field, WKDCamundaNamespace, @"string");
		return @[ WKDAttribute(field, @"name") ?: @"", expression != nil ? @"expression" : @"string",
		          expression ?: text ?: @"" ];
	}, ^(NSXMLElement *field, NSArray *values, NSXMLDocument *document) {
		WKDSetAttribute(field, @"name", [values[0] length] > 0 ? values[0] : nil);
		WKDSetAttribute(field, @"stringValue", nil);
		WKDSetAttribute(field, @"expression", nil);
		for (NSXMLElement *child in WKDChildren(field, WKDCamundaNamespace, nil)) {
			[child detach];
		}
		WKDSetAttribute(field, [values[1] isEqualToString:@"expression"] ? @"expression" : @"stringValue", values[2]);
	}, ^NSXMLElement *(NSXMLElement *container, NSXMLDocument *document) {
		NSXMLElement *holder = inExtensions
			? WKDEnsureChild(document, container, WKDBpmnNamespace, @"extensionElements") : container;
		return WKDAppendCamunda(document, holder, @"field");
	}, inExtensions ? ^(NSXMLElement *element) { WKDTidyExtensions(element, nil); } : nil);
}

/* camunda:executionListener or taskListener, with its fields; one with no
 * event is on the first of the events. */
static WKDTableSetting *
WKDListeners(BOOL task, NSString *firstEvent)
{
	NSString *local = task ? @"taskListener" : @"executionListener";
	WKDTableSetting *table = WKDTable(task ? @"taskListeners" : @"executionListeners", [WKDListener class], ^NSArray *(NSXMLElement *element) {
		NSXMLElement *extensions = WKDExtensions(element);
		return extensions != nil ? WKDChildren(extensions, WKDCamundaNamespace, local) : @[];
	}, ^NSArray *(NSXMLElement *listener, NSXMLDocument *document) {
		NSString *expression = WKDAttribute(listener, @"delegateExpression");
		return @[ WKDAttribute(listener, @"event") ?: firstEvent, expression != nil ? @"delegateExpression" : @"class",
		          expression ?: WKDAttribute(listener, @"class") ?: @"" ];
	}, ^(NSXMLElement *listener, NSArray *values, NSXMLDocument *document) {
		WKDSetAttribute(listener, @"event", values[0]);
		WKDSetAttribute(listener, @"class", nil);
		WKDSetAttribute(listener, @"delegateExpression", nil);
		/* Even empty: which it is to be is kept until it is filled in. */
		WKDSetAttribute(listener, values[1], values[2]);
	}, ^NSXMLElement *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDAppendCamunda(document, WKDEnsureChild(document, element, WKDBpmnNamespace, @"extensionElements"), local);
	}, ^(NSXMLElement *element) {
		WKDTidyExtensions(element, nil);
	});
	table.details = @[ WKDFields(NO) ];
	return table;
}

/* A call activity's camunda:in or camunda:out. */
static WKDTableSetting *
WKDCallVariables(BOOL inputs)
{
	NSString *local = inputs ? @"in" : @"out";
	return WKDTable(inputs ? @"inVariables" : @"outVariables", [WKDCallVariable class], ^NSArray *(NSXMLElement *element) {
		NSXMLElement *extensions = WKDExtensions(element);
		return extensions != nil ? WKDChildren(extensions, WKDCamundaNamespace, local) : @[];
	}, ^NSArray *(NSXMLElement *mapping, NSXMLDocument *document) {
		NSString *scope = [WKDAttribute(mapping, @"local") isEqualToString:@"true"] ? @"local" : @"";
		if (WKDAttribute(mapping, @"businessKey") != nil) {
			return @[ @"businessKey", @"", @"", @"" ];
		}
		if ([WKDAttribute(mapping, @"variables") isEqualToString:@"all"]) {
			return @[ @"all", @"", @"", scope ];
		}
		if (WKDAttribute(mapping, @"sourceExpression") != nil) {
			return @[ @"expression", WKDAttribute(mapping, @"sourceExpression"), WKDAttribute(mapping, @"target") ?: @"",
			          scope ];
		}
		return @[ @"variable", WKDAttribute(mapping, @"source") ?: @"", WKDAttribute(mapping, @"target") ?: @"", scope ];
	}, ^(NSXMLElement *mapping, NSArray *values, NSXMLDocument *document) {
		for (NSString *attribute in @[ @"source", @"target", @"variables", @"businessKey", @"sourceExpression", @"local" ]) {
			WKDSetAttribute(mapping, attribute, nil);
		}
		if ([values[0] isEqualToString:@"businessKey"]) {
			WKDSetAttribute(mapping, @"businessKey", @"#{execution.processBusinessKey}");
			return;
		}
		if ([values[0] isEqualToString:@"all"]) {
			WKDSetAttribute(mapping, @"variables", @"all");
		} else {
			WKDSetAttribute(mapping, [values[0] isEqualToString:@"expression"] ? @"sourceExpression" : @"source",
			                [values[1] length] > 0 ? values[1] : nil);
			WKDSetAttribute(mapping, @"target", [values[2] length] > 0 ? values[2] : nil);
		}
		WKDSetAttribute(mapping, @"local", [values[3] isEqualToString:@"local"] ? @"true" : nil);
	}, ^NSXMLElement *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDAppendCamunda(document, WKDEnsureChild(document, element, WKDBpmnNamespace, @"extensionElements"), local);
	}, ^(NSXMLElement *element) {
		WKDTidyExtensions(element, nil);
	});
}

/* A form field's constraints other than required and readonly. */
static WKDTableSetting *
WKDFieldConstraints(void)
{
	NSSet *flags = [NSSet setWithObjects:@"required", @"readonly", nil];
	return WKDTable(@"constraints", [WKDFieldConstraint class], ^NSArray *(NSXMLElement *field) {
		NSMutableArray *found = [NSMutableArray array];
		for (NSXMLElement *constraint in WKDChildren(WKDChild(field, WKDCamundaNamespace, @"validation"),
		                                             WKDCamundaNamespace, @"constraint")) {
			if (![flags containsObject:WKDAttribute(constraint, @"name") ?: @""]) {
				[found addObject:constraint];
			}
		}
		return found;
	}, ^NSArray *(NSXMLElement *constraint, NSXMLDocument *document) {
		return @[ WKDAttribute(constraint, @"name") ?: @"", WKDAttribute(constraint, @"config") ?: @"" ];
	}, ^(NSXMLElement *constraint, NSArray *values, NSXMLDocument *document) {
		WKDSetAttribute(constraint, @"name", values[0]);
		WKDSetAttribute(constraint, @"config", [values[1] length] > 0 ? values[1] : nil);
	}, ^NSXMLElement *(NSXMLElement *field, NSXMLDocument *document) {
		return WKDAppendCamunda(document, WKDEnsureChild(document, field, WKDCamundaNamespace, @"validation"), @"constraint");
	}, ^(NSXMLElement *field) {
		WKDTidyField(field);
	});
}

/* An enum field's values. */
static WKDTableSetting *
WKDFieldValues(void)
{
	return WKDTable(@"values", [WKDFieldValue class], ^NSArray *(NSXMLElement *field) {
		return WKDChildren(field, WKDCamundaNamespace, @"value");
	}, ^NSArray *(NSXMLElement *value, NSXMLDocument *document) {
		return @[ WKDAttribute(value, @"id") ?: @"", WKDAttribute(value, @"name") ?: @"" ];
	}, ^(NSXMLElement *value, NSArray *values, NSXMLDocument *document) {
		WKDSetAttribute(value, @"id", values[0]);
		WKDSetAttribute(value, @"name", [values[1] length] > 0 ? values[1] : nil);
	}, ^NSXMLElement *(NSXMLElement *field, NSXMLDocument *document) {
		/* Values before validation and properties, as Modeler writes them. */
		NSXMLElement *value = WKDNewElement(document, WKDCamundaNamespace, @"value");
		NSXMLElement *after = WKDChild(field, WKDCamundaNamespace, @"validation")
			?: WKDChild(field, WKDCamundaNamespace, @"properties");
		NSArray *existing = WKDChildren(field, WKDCamundaNamespace, @"value");
		if ([existing count] > 0) {
			[field insertChild:value atIndex:[[existing lastObject] index] + 1];
		} else if (after != nil) {
			[field insertChild:value atIndex:[after index]];
		} else {
			[field addChild:value];
		}
		return value;
	}, nil);
}

/* A form field's camunda:properties. */
static WKDTableSetting *
WKDFieldProperties(void)
{
	return WKDTable(@"properties", [WKDFieldProperty class], ^NSArray *(NSXMLElement *field) {
		return WKDChildren(WKDChild(field, WKDCamundaNamespace, @"properties"), WKDCamundaNamespace, @"property");
	}, ^NSArray *(NSXMLElement *property, NSXMLDocument *document) {
		return @[ WKDAttribute(property, @"id") ?: @"", WKDAttribute(property, @"value") ?: @"" ];
	}, ^(NSXMLElement *property, NSArray *values, NSXMLDocument *document) {
		WKDSetAttribute(property, @"id", values[0]);
		WKDSetAttribute(property, @"value", values[1]);
	}, ^NSXMLElement *(NSXMLElement *field, NSXMLDocument *document) {
		return WKDAppendCamunda(document, WKDEnsureChild(document, field, WKDCamundaNamespace, @"properties"), @"property");
	}, ^(NSXMLElement *field) {
		WKDTidyField(field);
	});
}

/* camunda:formData's fields, with their details. */
static WKDTableSetting *
WKDFormFields(void)
{
	WKDTableSetting *table = WKDTable(@"formFields", [WKDFormField class], ^NSArray *(NSXMLElement *element) {
		return WKDChildren(WKDFormData(element), WKDCamundaNamespace, @"formField");
	}, ^NSArray *(NSXMLElement *field, NSXMLDocument *document) {
		return @[ WKDAttribute(field, @"id") ?: @"", WKDAttribute(field, @"label") ?: @"",
		          WKDAttribute(field, @"type") ?: @"string", WKDAttribute(field, @"defaultValue") ?: @"",
		          WKDConstraint(field, @"required") != nil ? @"true" : @"false",
		          WKDConstraint(field, @"readonly") != nil ? @"true" : @"false" ];
	}, ^(NSXMLElement *field, NSArray *values, NSXMLDocument *document) {
		WKDSetAttribute(field, @"id", values[0]);
		WKDSetAttribute(field, @"label", [values[1] length] > 0 ? values[1] : nil);
		WKDSetAttribute(field, @"type", values[2]);
		WKDSetAttribute(field, @"defaultValue", [values[3] length] > 0 ? values[3] : nil);
		WKDSetFlagConstraint(document, field, @"required", [values[4] isEqualToString:@"true"]);
		WKDSetFlagConstraint(document, field, @"readonly", [values[5] isEqualToString:@"true"]);
		WKDTidyField(field);
	}, ^NSXMLElement *(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *extensions = WKDEnsureChild(document, element, WKDBpmnNamespace, @"extensionElements");
		return WKDAppendCamunda(document, WKDEnsureChild(document, extensions, WKDCamundaNamespace, @"formData"),
		                        @"formField");
	}, ^(NSXMLElement *element) {
		NSXMLElement *data = WKDFormData(element);
		if (data != nil && !WKDHoldsElements(data) && WKDAttribute(data, @"businessKey") == nil) {
			[data detach];
		}
		WKDTidyExtensions(element, nil);
	});
	table.details = @[ WKDFieldConstraints(), WKDFieldValues(), WKDFieldProperties() ];
	return table;
}

/* A start form's field whose value is the new instance's business key. */
static WKDSetting *
WKDBusinessKey(void)
{
	WKDBlockSetting *setting = [[WKDBlockSetting alloc] initWithKey:@"businessKeyField"];
	setting.reads = ^id(NSXMLElement *element, NSXMLDocument *document) {
		return WKDAttribute(WKDFormData(element), @"businessKey");
	};
	setting.writes = ^(NSXMLElement *element, id value, NSXMLDocument *document) {
		if (value != nil) {
			NSXMLElement *extensions = WKDEnsureChild(document, element, WKDBpmnNamespace, @"extensionElements");
			WKDSetAttribute(WKDEnsureChild(document, extensions, WKDCamundaNamespace, @"formData"), @"businessKey", value);
		} else {
			NSXMLElement *data = WKDFormData(element);
			WKDSetAttribute(data, @"businessKey", nil);
			if (data != nil && !WKDHoldsElements(data)) {
				[data detach];
			}
			WKDTidyExtensions(element, nil);
		}
	};
	return setting;
}

/* The ORMKit models and flows the process imports: bpmn:imports of its
 * definitions, first among them, typed by the file's kind. */
static WKDTableSetting *
WKDImports(void)
{
	/* WFModelFormsORMImportType and WFModelFormsFlowImportType: the model
	 * does not link the engine. */
	NSArray *types = @[ @"http://schemas.neumont.edu/ORM/2006-04/ORMRoot", @"http://schemas.ormkit.org/2026-10/Flows" ];
	return WKDTable(@"imports", [WKDImport class], ^NSArray *(NSXMLElement *process) {
		NSMutableArray *imports = [NSMutableArray array];
		for (NSXMLElement *each in WKDChildren((NSXMLElement *)[process parent], WKDBpmnNamespace, @"import")) {
			if ([types containsObject:WKDAttribute(each, @"importType") ?: @""]) {
				[imports addObject:each];
			}
		}
		return imports;
	}, ^NSArray *(NSXMLElement *entry, NSXMLDocument *document) {
		return @[ WKDAttribute(entry, @"location") ?: @"" ];
	}, ^(NSXMLElement *entry, NSArray *values, NSXMLDocument *document) {
		NSString *place = [values firstObject] ?: @"";
		WKDSetAttribute(entry, @"location", [place length] > 0 ? place : nil);
		WKDSetAttribute(entry, @"importType", [[place pathExtension] isEqualToString:@"flow"] ? types[1] : types[0]);
		WKDSetAttribute(entry, @"namespace", [place length] > 0 ? [place stringByDeletingPathExtension] : nil);
	}, ^NSXMLElement *(NSXMLElement *process, NSXMLDocument *document) {
		NSXMLElement *definitions = (NSXMLElement *)[process parent];
		NSXMLElement *entry = WKDNewElement(document, WKDBpmnNamespace, @"import");
		/* Imports come first in definitions. */
		NSUInteger at = 0;
		for (NSXMLNode *child in [definitions children]) {
			if ([child kind] == NSXMLElementKind && ![[child localName] isEqualToString:@"import"]) {
				break;
			}
			at++;
		}
		[definitions insertChild:entry atIndex:at];
		return entry;
	}, nil);
}

/* The setting, called so by element types' own extensions. */
static WKDSetting *
WKDNamed(NSString *xmlName, WKDSetting *setting)
{
	setting.xmlName = xmlName;
	return setting;
}

NSArray<WKDSetting *> *
WKDNodeTables(void)
{
	return @[ WKDParameters(YES), WKDParameters(NO), WKDNamed(@"field", WKDFields(YES)), WKDListeners(NO, @"start"),
	          WKDNamed(@"taskListener", WKDListeners(YES, @"create")), WKDNamed(@"in", WKDCallVariables(YES)),
	          WKDNamed(@"out", WKDCallVariables(NO)), WKDNamed(@"formData", WKDFormFields()),
	          WKDNamed(@"formData", WKDBusinessKey()) ];
}

NSArray<WKDSetting *> *
WKDFlowTables(void)
{
	return @[ WKDListeners(NO, @"take") ];
}

NSArray<WKDSetting *> *
WKDProcessTables(void)
{
	return @[ WKDListeners(NO, @"start"), WKDImports() ];
}
