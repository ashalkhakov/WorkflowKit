#import "WKDProperties.h"
#import "WKDModel.h"
#import "WKDEditor.h"
#import "WKDXML.h"
#if __has_include(<WorkflowKit/WFModelForms.h>)
#import <WorkflowKit/WFModelForms.h>
#else
#import "WFModelForms.h"
#endif

typedef NSString *(^WKDRead)(NSXMLElement *element, NSXMLDocument *document);
/* NO, with why, when it cannot be written. */
typedef BOOL (^WKDWrite)(WKDEditor *editor, NSString *elementId, NSString *value, NSString **reason);

/* A table's entries in what holds them -- the element, or a master row's
 * entry -- each read as a row, written from one, made, and what is left
 * empty when they go tidied away. */
typedef NSArray<NSXMLElement *> *(^WKDEntries)(NSXMLElement *container);
typedef NSArray<NSString *> *(^WKDReadRow)(NSXMLElement *entry, NSXMLDocument *document);
typedef void (^WKDWriteRow)(NSXMLElement *entry, NSArray<NSString *> *values, NSXMLDocument *document);
typedef NSXMLElement *(^WKDMakeEntry)(NSXMLElement *container, NSXMLDocument *document);
typedef void (^WKDTidy)(NSXMLElement *container);

@interface WKDProperty ()
@property (nonatomic, copy) WKDRead read;
@property (nonatomic, copy) WKDWrite write;
@property (nonatomic, copy) WKDEntries entries;
@property (nonatomic, copy) WKDReadRow readRow;
@property (nonatomic, copy) WKDWriteRow writeRow;
@property (nonatomic, copy) WKDMakeEntry makeEntry;
@property (nonatomic, copy) WKDTidy tidy;
/* A detail's table, whose rows' entries hold its entries. */
@property (nonatomic, weak) WKDProperty *masterTable;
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
	NSXMLElement *element = [editor elementWithId:elementId];
	return element != nil ? self.read(element, editor.document) ?: @"" : @"";
}

- (BOOL)setValue:(NSString *)value in:(WKDEditor *)editor of:(NSString *)elementId error:(NSString **)reason
{
	NSString *trimmed = self.kind == WKDPropertyLongText ? value
		: [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([trimmed isEqualToString:[self valueIn:editor of:elementId]]) {
		return YES;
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

/* What holds the table's entries: the element, or a master row's entry. */
- (NSXMLElement *)containerIn:(NSXMLElement *)element master:(NSUInteger)master
{
	if (master == NSNotFound || self.masterTable == nil) {
		return element;
	}
	NSArray *masters = self.masterTable.entries(element);
	return master < [masters count] ? [masters objectAtIndex:master] : nil;
}

- (NSArray<WKDRow *> *)rowsIn:(WKDEditor *)editor of:(NSString *)elementId master:(NSUInteger)master
{
	NSXMLElement *element = [editor elementWithId:elementId];
	NSXMLElement *container = element != nil ? [self containerIn:element master:master] : nil;
	if (container == nil || self.entries == nil) {
		return @[];
	}
	NSMutableArray *rows = [NSMutableArray array];
	NSArray *entries = self.entries(container);
	for (NSUInteger i = 0; i < [entries count]; i++) {
		WKDRow *row = [WKDRow rowWithValues:self.readRow([entries objectAtIndex:i], editor.document)];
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
	return [editor edit:elementId action:self.label with:^(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *container = [self containerIn:element master:master];
		if (container == nil) {
			return;
		}
		NSArray *existing = self.entries(container);
		NSMutableArray *kept = [NSMutableArray array];
		for (WKDRow *row in rows) {
			NSXMLElement *entry = row.source < [existing count] ? [existing objectAtIndex:row.source]
				: self.makeEntry(container, document);
			NSArray *values = WKDTrimmed(row.values);
			if (![self.readRow(entry, document) isEqualToArray:values]) {
				self.writeRow(entry, values, document);
			}
			[kept addObject:entry];
		}
		for (NSXMLElement *entry in existing) {
			if ([kept indexOfObjectIdenticalTo:entry] == NSNotFound) {
				[entry detach];
			}
		}
		if (self.tidy != nil) {
			self.tidy(container);
		}
	}];
}


- (NSString *)problemWithText:(NSString *)text
{
	return self.holdsExpression ? [[WFFeelExpression problemInText:text ?: @"" place:self.place] localizedDescription] : nil;
}

@end

@implementation WKDSection
@end

@interface WKDProperty (WKDMaking)
+ (WKDProperty *)propertyLabelled:(NSString *)label kind:(WKDPropertyKind)kind read:(WKDRead)read write:(WKDWrite)write;
+ (WKDProperty *)labelled:(NSString *)label attribute:(NSString *)attribute;
+ (WKDProperty *)labelled:(NSString *)label camunda:(NSString *)local;
+ (WKDProperty *)checkLabelled:(NSString *)label namespace:(NSString *)uri attribute:(NSString *)local byDefault:(BOOL)byDefault;
+ (WKDProperty *)labelled:(NSString *)label expressionIn:(NSString *)outer child:(NSString *)inner formal:(BOOL)formal;
+ (WKDProperty *)labelled:(NSString *)label in:(NSString *)outer camunda:(NSString *)local;
+ (WKDProperty *)checkLabelled:(NSString *)label in:(NSString *)outer camunda:(NSString *)local byDefault:(BOOL)byDefault;
+ (WKDProperty *)labelled:(NSString *)label in:(NSString *)holder reference:(NSString *)attribute to:(NSString *)local key:(NSString *)key;
+ (WKDProperty *)tableLabelled:(NSString *)label
                       columns:(NSArray<WKDColumn *> *)columns
                      blankRow:(NSArray<NSString *> *)blankRow
                       entries:(WKDEntries)entries
                       readRow:(WKDReadRow)read
                      writeRow:(WKDWriteRow)write
                     makeEntry:(WKDMakeEntry)make
                          tidy:(WKDTidy)tidy;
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

/* A change to the element itself, named for the property. */
static WKDWrite
WKDEditing(NSString *label, void (^edit)(NSXMLElement *element, NSXMLDocument *document, NSString *value,
                                         WKDEditor *editor))
{
	return ^BOOL(WKDEditor *editor, NSString *elementId, NSString *value, NSString **reason) {
		__weak WKDEditor *weakEditor = editor;
		return [editor edit:elementId action:label with:^(NSXMLElement *element, NSXMLDocument *document) {
			edit(element, document, value, weakEditor);
		}];
	};
}

/* An expression as BPMN writes one: a child element of type
 * tFormalExpression. */
static void
WKDSetExpression(NSXMLDocument *document, NSXMLElement *parent, NSString *local, NSString *value)
{
	NSXMLElement *child = WKDSetChildText(document, parent, WKDBpmnNamespace, local, value);
	if (child != nil && WKDQualifiedAttribute(document, child, WKDXSINamespace, @"type") == nil) {
		WKDSetQualifiedAttribute(document, child, WKDXSINamespace, @"type", @"bpmn:tFormalExpression");
	}
}

/* The definition child's local name, if the event has one. */
static NSString *
WKDDefinitionOf(NSXMLElement *element)
{
	for (NSXMLElement *child in WKDChildren(element, WKDBpmnNamespace, nil)) {
		if ([[child localName] hasSuffix:@"EventDefinition"]) {
			return [child localName];
		}
	}
	return nil;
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

@implementation WKDProperty (WKDMaking)

+ (WKDProperty *)propertyLabelled:(NSString *)label kind:(WKDPropertyKind)kind read:(WKDRead)read write:(WKDWrite)write
{
	WKDProperty *property = [[WKDProperty alloc] init];
	property.label = label;
	property.kind = kind;
	property.read = read;
	property.write = write;
	return property;
}

+ (WKDProperty *)labelled:(NSString *)label attribute:(NSString *)attribute
{
	return [self propertyLabelled:label kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDAttribute(element, attribute);
	} write:WKDEditing(label, ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetAttribute(element, attribute, [value length] > 0 ? value : nil);
	})];
}

/* camunda:<local>. */
+ (WKDProperty *)labelled:(NSString *)label camunda:(NSString *)local
{
	return [self propertyLabelled:label kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDQualifiedAttribute(document, element, WKDCamundaNamespace, local);
	} write:WKDEditing(label, ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetQualifiedAttribute(document, element, WKDCamundaNamespace, local, value);
	})];
}

/* A check box over a true/false attribute: unset is the default, and
 * writing the default unsets it. */
+ (WKDProperty *)checkLabelled:(NSString *)label namespace:(NSString *)uri attribute:(NSString *)local byDefault:(BOOL)byDefault
{
	NSString *fallback = byDefault ? @"true" : @"false";
	return [self propertyLabelled:label kind:WKDPropertyCheck read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		NSString *value = uri != nil ? WKDQualifiedAttribute(document, element, uri, local) : WKDAttribute(element, local);
		return [value isEqualToString:@"true"] || [value isEqualToString:@"false"] ? value : fallback;
	} write:WKDEditing(label, ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		NSString *written = [value isEqualToString:fallback] ? nil : value;
		if (uri != nil) {
			WKDSetQualifiedAttribute(document, element, uri, local, written);
		} else {
			WKDSetAttribute(element, local, written);
		}
	})];
}

/* The text of a child of the element's child: an event definition's timer,
 * the loop's cardinality. */
+ (WKDProperty *)labelled:(NSString *)label expressionIn:(NSString *)outer child:(NSString *)inner formal:(BOOL)formal
{
	return [[self propertyLabelled:label kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDChildText(WKDChild(element, WKDBpmnNamespace, outer), WKDBpmnNamespace, inner);
	} write:WKDEditing(label, ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		NSXMLElement *container = WKDEnsureChild(document, element, WKDBpmnNamespace, outer);
		if (formal) {
			WKDSetExpression(document, container, inner, value);
		} else {
			WKDSetChildText(document, container, WKDBpmnNamespace, inner, value);
		}
	})] holdingExpressionAt:WFExpressionPlaceExpression];
}

/* An attribute of the element's child: the loop's camunda:collection. */
+ (WKDProperty *)labelled:(NSString *)label in:(NSString *)outer camunda:(NSString *)local
{
	return [self propertyLabelled:label kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *child = WKDChild(element, WKDBpmnNamespace, outer);
		return child != nil ? WKDQualifiedAttribute(document, child, WKDCamundaNamespace, local) : nil;
	} write:WKDEditing(label, ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		NSXMLElement *child = WKDEnsureChild(document, element, WKDBpmnNamespace, outer);
		WKDSetQualifiedAttribute(document, child, WKDCamundaNamespace, local, value);
	})];
}

/* A camunda flag on the element's child: the loop's camunda:asyncBefore. */
+ (WKDProperty *)checkLabelled:(NSString *)label in:(NSString *)outer camunda:(NSString *)local byDefault:(BOOL)byDefault
{
	NSString *fallback = byDefault ? @"true" : @"false";
	return [self propertyLabelled:label kind:WKDPropertyCheck read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *child = WKDChild(element, WKDBpmnNamespace, outer);
		NSString *value = child != nil ? WKDQualifiedAttribute(document, child, WKDCamundaNamespace, local) : nil;
		return [value isEqualToString:@"true"] || [value isEqualToString:@"false"] ? value : fallback;
	} write:WKDEditing(label, ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		NSXMLElement *child = WKDEnsureChild(document, element, WKDBpmnNamespace, outer);
		WKDSetQualifiedAttribute(document, child, WKDCamundaNamespace, local,
		                         [value isEqualToString:fallback] ? nil : value);
	})];
}

/* A reference to a top-level definition, by what the engine reads it by:
 * a message or a signal by its name, an error or an escalation by its code. */
+ (WKDProperty *)labelled:(NSString *)label in:(NSString *)holder reference:(NSString *)attribute to:(NSString *)local key:(NSString *)key
{
	WKDRead locate = ^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *target = holder != nil ? WKDChild(element, WKDBpmnNamespace, holder) : element;
		NSXMLElement *definition = WKDElementWithId(document, WKDAttribute(target, attribute));
		return definition != nil ? WKDAttribute(definition, key) : nil;
	};
	return [self propertyLabelled:label kind:WKDPropertyText read:locate write:^BOOL(WKDEditor *editor, NSString *elementId, NSString *value,
	                                                    NSString **reason) {
		__weak WKDEditor *weakEditor = editor;
		return [editor edit:elementId action:label with:^(NSXMLElement *element, NSXMLDocument *document) {
			NSXMLElement *target = holder != nil ? WKDEnsureChild(document, element, WKDBpmnNamespace, holder) : element;
			NSString *definitionId = [value length] > 0 ? [weakEditor definitionOf:local key:key value:value] : nil;
			WKDSetAttribute(target, attribute, definitionId);
		}];
	}];
}

+ (WKDProperty *)tableLabelled:(NSString *)label
                       columns:(NSArray<WKDColumn *> *)columns
                      blankRow:(NSArray<NSString *> *)blankRow
                       entries:(WKDEntries)entries
                       readRow:(WKDReadRow)read
                      writeRow:(WKDWriteRow)write
                     makeEntry:(WKDMakeEntry)make
                          tidy:(WKDTidy)tidy
{
	WKDProperty *property = [[WKDProperty alloc] init];
	property.label = label;
	property.kind = WKDPropertyTable;
	property.columns = columns;
	property.blankRow = blankRow;
	property.entries = entries;
	property.readRow = read;
	property.writeRow = write;
	property.makeEntry = make;
	property.tidy = tidy;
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
	WKDProperty *property = [WKDProperty propertyLabelled:@"Id" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDAttribute(element, @"id");
	} write:^BOOL(WKDEditor *editor, NSString *elementId, NSString *value, NSString **reason) {
		return [editor renameElement:elementId to:value error:reason];
	}];
	property.identifies = YES;
	property.refusal = ^NSString *(WKDEditor *editor, NSString *elementId, NSString *value) {
		return [editor refusalToRename:elementId to:value];
	};
	return property;
}

+ (WKDProperty *)nameOf:(NSString *)type
{
	if ([type isEqualToString:@"textAnnotation"]) {
		WKDProperty *text = [WKDProperty propertyLabelled:@"Text" kind:WKDPropertyLongText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
			return WKDChildText(element, WKDBpmnNamespace, @"text");
		} write:WKDEditing(@"Text", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
			WKDSetChildText(document, element, WKDBpmnNamespace, @"text", value);
		})];
		return text;
	}
	return [WKDProperty labelled:@"Name" attribute:@"name"];
}

+ (WKDProperty *)documentation
{
	return [WKDProperty propertyLabelled:@"Documentation" kind:WKDPropertyLongText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDChildText(element, WKDBpmnNamespace, @"documentation");
	} write:WKDEditing(@"Documentation", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetChildText(document, element, WKDBpmnNamespace, @"documentation", value);
	})];
}

+ (NSArray *)flowSections
{
	WKDProperty *condition = [WKDProperty propertyLabelled:@"Condition" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDChildText(element, WKDBpmnNamespace, @"conditionExpression");
	} write:WKDEditing(@"Condition", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetExpression(document, element, @"conditionExpression", value);
	})];
	condition.placeholder = @"amount > 100";
	[condition holdingExpressionAt:WFExpressionPlaceExpression];
	/* The source's default: written on the source, not the flow. */
	WKDProperty *isDefault = [WKDProperty propertyLabelled:@"Default flow" kind:WKDPropertyCheck read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *source = WKDElementWithId(document, WKDAttribute(element, @"sourceRef"));
		return [WKDAttribute(source, @"default") isEqualToString:WKDAttribute(element, @"id")] ? @"true" : @"false";
	} write:^BOOL(WKDEditor *editor, NSString *elementId, NSString *value, NSString **reason) {
		NSXMLElement *flow = [editor elementWithId:elementId];
		NSString *sourceId = WKDAttribute(flow, @"sourceRef");
		return [editor edit:sourceId action:@"Default Flow" with:^(NSXMLElement *source, NSXMLDocument *document) {
			if ([value isEqualToString:@"true"]) {
				WKDSetAttribute(source, @"default", elementId);
			} else if ([WKDAttribute(source, @"default") isEqualToString:elementId]) {
				WKDSetAttribute(source, @"default", nil);
			}
		}];
	}];
	return @[ [WKDSection sectionTitled:@"Flow" properties:@[ condition, isDefault ]] ];
}

/* A complex gateway's activationCondition, which sees the tokens waiting
 * at it as activationCount and activationCounts. */
+ (WKDProperty *)activationCondition
{
	WKDProperty *condition = [WKDProperty propertyLabelled:@"Activation condition" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDChildText(element, WKDBpmnNamespace, @"activationCondition");
	} write:WKDEditing(@"Activation condition", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetExpression(document, element, @"activationCondition", value);
	})];
	condition.placeholder = @"activationCount >= 2";
	return [condition holdingExpressionAt:WFExpressionPlaceExpression];
}

/* An ad-hoc subprocess's ordering, whether what still runs is canceled
 * when it completes, and its completion condition. */
+ (NSArray *)adHoc
{
	WKDProperty *ordering = [WKDProperty propertyLabelled:@"Ordering" kind:WKDPropertyChoice read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDAttribute(element, @"ordering") ?: @"Parallel";
	} write:WKDEditing(@"Ordering", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetAttribute(element, @"ordering", [value isEqualToString:@"Parallel"] ? nil : value);
	})];
	ordering.values = @[ @"Parallel", @"Sequential" ];
	ordering.titles = @[ @"Parallel", @"Sequential: one at a time" ];
	WKDProperty *condition = [WKDProperty propertyLabelled:@"Completion condition" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDChildText(element, WKDBpmnNamespace, @"completionCondition");
	} write:WKDEditing(@"Completion condition", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetExpression(document, element, @"completionCondition", value);
	})];
	condition.placeholder = @"done";
	return @[ ordering, [WKDProperty checkLabelled:@"Cancel remaining instances" namespace:nil attribute:@"cancelRemainingInstances" byDefault:YES],
	          [condition holdingExpressionAt:WFExpressionPlaceExpression] ];
}

+ (NSArray *)userTask
{
	NSMutableArray *properties = [NSMutableArray array];
	for (NSArray *pair in @[ @[ @"Assignee", @"assignee" ], @[ @"Candidate users", @"candidateUsers" ],
	                          @[ @"Candidate groups", @"candidateGroups" ], @[ @"Due date", @"dueDate" ],
	                          @[ @"Follow-up date", @"followUpDate" ], @[ @"Priority", @"priority" ] ]) {
		[properties addObject:[[WKDProperty labelled:pair[0] camunda:pair[1]] holdingExpressionAt:WFExpressionPlaceAttribute]];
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
	WKDProperty *property = [WKDProperty propertyLabelled:@"Model form" kind:WKDPropertyChoice read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		NSString *key = WKDQualifiedAttribute(document, element, WKDCamundaNamespace, @"formKey");
		return [key hasPrefix:@"ormkit:"] ? key : @"";
	} write:WKDEditing(@"Model form", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *weakEditor) {
		NSString *key = WKDQualifiedAttribute(document, element, WKDCamundaNamespace, @"formKey");
		if ([value length] > 0 || [key hasPrefix:@"ormkit:"]) {
			WKDSetQualifiedAttribute(document, element, WKDCamundaNamespace, @"formKey", [value length] > 0 ? value : nil);
		}
	})];
	return [property choosingFrom:values titled:titles];
}

+ (NSArray *)form
{
	WKDProperty *key = [WKDProperty labelled:@"Form key" camunda:@"formKey"];
	key.placeholder = @"embedded:deployment:order.xhtml";
	/* The form beside the process, in the form designer: made from the
	 * fields first when there is none. */
	WKDProperty *edit = [[WKDProperty alloc] init];
	edit.label = @"Edit Form…";
	edit.kind = WKDPropertyButton;
	edit.actionName = @"editForm:";
	return @[ key, [WKDProperty labelled:@"Form handler" camunda:@"formHandlerClass"], edit ];
}

/* How a service or send task runs: by a worker on a topic, or a delegate
 * the host registers, by class name or expression. */
+ (NSArray *)implementation
{
	WKDProperty *kind = [WKDProperty propertyLabelled:@"Implementation" kind:WKDPropertyChoice read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		if ([WKDQualifiedAttribute(document, element, WKDCamundaNamespace, @"type") isEqualToString:@"external"]) {
			return @"external";
		}
		if (WKDQualifiedAttribute(document, element, WKDCamundaNamespace, @"class") != nil) {
			return @"class";
		}
		if (WKDQualifiedAttribute(document, element, WKDCamundaNamespace, @"delegateExpression") != nil) {
			return @"expression";
		}
		return @"";
	} write:WKDEditing(@"Implementation", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		NSDictionary *kept = @{ @"external": @[ @"type", @"topic" ], @"class": @[ @"class" ],
		                        @"expression": @[ @"delegateExpression" ] };
		for (NSString *local in @[ @"type", @"topic", @"class", @"delegateExpression" ]) {
			if (![[kept objectForKey:value] containsObject:local]) {
				WKDSetQualifiedAttribute(document, element, WKDCamundaNamespace, local, nil);
			}
		}
		if ([value isEqualToString:@"external"]) {
			WKDSetQualifiedAttribute(document, element, WKDCamundaNamespace, @"type", @"external");
		}
	})];
	kind.values = @[ @"", @"external", @"class", @"expression" ];
	kind.titles = @[ @"None", @"External task", @"Delegate class", @"Delegate expression" ];
	WKDProperty *topic = [WKDProperty labelled:@"Topic" camunda:@"topic"];
	topic.placeholder = @"For an external task";
	WKDProperty *class = [WKDProperty labelled:@"Delegate class" camunda:@"class"];
	WKDProperty *expression = [WKDProperty labelled:@"Delegate expression" camunda:@"delegateExpression"];
	expression.placeholder = @"${mailer}";
	[expression holdingExpressionAt:WFExpressionPlaceAttribute];
	return @[ kind, topic, class, expression, [WKDProperty labelled:@"Task priority" camunda:@"taskPriority"] ];
}

+ (NSArray *)bindings
{
	return @[ @[ @"", @"deployment", @"version", @"versionTag" ],
	          @[ @"Latest", @"Same deployment", @"Version", @"Version tag" ] ];
}

+ (NSArray *)businessRule
{
	NSArray *binding = [self bindings];
	WKDProperty *tenant = [WKDProperty labelled:@"Tenant" camunda:@"decisionRefTenantId"];
	tenant.placeholder = @"The process's tenant; a tenant id, or ${expression}";
	/* The decision, in the decision editor: a file of its own made for it
	 * when no DMN file beside the process defines it. */
	WKDProperty *edit = [[WKDProperty alloc] init];
	edit.label = @"Edit Decision…";
	edit.kind = WKDPropertyButton;
	edit.actionName = @"editDecision:";
	return @[ [WKDProperty labelled:@"Decision" camunda:@"decisionRef"], edit,
	          [[WKDProperty labelled:@"Binding" camunda:@"decisionRefBinding"] choosingFrom:binding[0] titled:binding[1]],
	          [WKDProperty labelled:@"Version" camunda:@"decisionRefVersion"],
	          [WKDProperty labelled:@"Version tag" camunda:@"decisionRefVersionTag"], tenant,
	          [WKDProperty labelled:@"Result variable" camunda:@"resultVariable"],
	          [[WKDProperty labelled:@"Map result" camunda:@"mapDecisionResult"] choosingFrom:@[ @"", @"singleResult", @"singleEntry", @"collectEntries" ] titled:@[ @"Result list", @"Single result", @"Single entry", @"Collect entries" ]] ];
}

+ (NSArray *)callActivity
{
	NSArray *binding = [self bindings];
	/* A call activity calls a process or a case: naming one forgets the
	 * other. */
	WKDProperty *called = [WKDProperty propertyLabelled:@"Called process" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDAttribute(element, @"calledElement");
	} write:WKDEditing(@"Called Process", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetAttribute(element, @"calledElement", [value length] > 0 ? value : nil);
		if ([value length] > 0) {
			WKDSetQualifiedAttribute(document, element, WKDCamundaNamespace, @"caseRef", nil);
		}
	})];
	called.placeholder = @"A process key, or ${expression}";
	WKDProperty *calledCase = [WKDProperty propertyLabelled:@"Called case" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDQualifiedAttribute(document, element, WKDCamundaNamespace, @"caseRef");
	} write:WKDEditing(@"Called Case", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetQualifiedAttribute(document, element, WKDCamundaNamespace, @"caseRef", [value length] > 0 ? value : nil);
		if ([value length] > 0) {
			WKDSetAttribute(element, @"calledElement", nil);
		}
	})];
	calledCase.placeholder = @"Or a CMMN case key, or ${expression}";
	WKDProperty *mapping = [WKDProperty labelled:@"Mapping delegate" camunda:@"variableMappingDelegateExpression"];
	mapping.placeholder = @"${mapper}";
	WKDProperty *tenant = [WKDProperty labelled:@"Tenant" camunda:@"calledElementTenantId"];
	tenant.placeholder = @"The process's tenant; a tenant id, or ${expression}";
	WKDProperty *caseTenant = [WKDProperty labelled:@"Case tenant" camunda:@"caseTenantId"];
	caseTenant.placeholder = @"The process's tenant; a tenant id, or ${expression}";
	return @[ called,
	          [[WKDProperty labelled:@"Binding" camunda:@"calledElementBinding"] choosingFrom:binding[0] titled:binding[1]],
	          [WKDProperty labelled:@"Version" camunda:@"calledElementVersion"],
	          [WKDProperty labelled:@"Version tag" camunda:@"calledElementVersionTag"], tenant,
	          [WKDProperty labelled:@"Mapping class" camunda:@"variableMappingClass"], mapping,
	          calledCase,
	          [[WKDProperty labelled:@"Case binding" camunda:@"caseBinding"] choosingFrom:@[ @"", @"deployment", @"version" ] titled:@[ @"Latest", @"Same deployment", @"Version" ]],
	          [WKDProperty labelled:@"Case version" camunda:@"caseVersion"], caseTenant ];
}

+ (WKDProperty *)scriptAction
{
	WKDProperty *action = [WKDProperty propertyLabelled:@"Action" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDQualifiedAttribute(document, element, WKDExtensionNamespace, @"action");
	} write:WKDEditing(@"Action", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetQualifiedAttribute(document, element, WKDExtensionNamespace, @"action", value);
	})];
	action.placeholder = @"The service handler's action key";
	return action;
}

/* The retry cycle: camunda:failedJobRetryTimeCycle among the extensions. */
+ (WKDProperty *)retryCycle
{
	WKDProperty *retry = [WKDProperty propertyLabelled:@"Retry cycle" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *extensions = WKDChild(element, WKDBpmnNamespace, @"extensionElements");
		return WKDChildText(extensions, WKDCamundaNamespace, @"failedJobRetryTimeCycle");
	} write:WKDEditing(@"Retry Cycle", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		NSXMLElement *extensions = WKDChild(element, WKDBpmnNamespace, @"extensionElements");
		if ([value length] == 0) {
			[WKDChild(extensions, WKDCamundaNamespace, @"failedJobRetryTimeCycle") detach];
			if (extensions != nil && [[extensions children] count] == 0) {
				[extensions detach];
			}
			return;
		}
		extensions = WKDEnsureChild(document, element, WKDBpmnNamespace, @"extensionElements");
		WKDSetChildText(document, extensions, WKDCamundaNamespace, @"failedJobRetryTimeCycle", value);
	})];
	retry.placeholder = @"R3/PT10M";
	return retry;
}

+ (NSArray *)asyncOfActivity:(BOOL)activity
{
	NSMutableArray *properties = [NSMutableArray arrayWithObjects:
		[WKDProperty checkLabelled:@"Asynchronous before" namespace:WKDCamundaNamespace attribute:@"asyncBefore" byDefault:NO],
		[WKDProperty checkLabelled:@"Asynchronous after" namespace:WKDCamundaNamespace attribute:@"asyncAfter" byDefault:NO],
		[WKDProperty checkLabelled:@"Exclusive" namespace:WKDCamundaNamespace attribute:@"exclusive" byDefault:YES], nil];
	if (activity) {
		[properties addObject:[self retryCycle]];
	}
	return properties;
}

/* The loop: none, multi-instance -- parallel or sequential, and what it
 * runs over -- or a standard loop, with its condition and maximum. Only
 * the element's kind of loop shows its fields. */
+ (NSArray *)loopOf:(NSXMLElement *)activity
{
	WKDProperty *loop = [WKDProperty propertyLabelled:@"Loop" kind:WKDPropertyChoice read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		if (WKDChild(element, WKDBpmnNamespace, @"standardLoopCharacteristics") != nil) {
			return @"standard";
		}
		NSXMLElement *characteristics = WKDChild(element, WKDBpmnNamespace, @"multiInstanceLoopCharacteristics");
		if (characteristics == nil) {
			return @"";
		}
		return [WKDAttribute(characteristics, @"isSequential") isEqualToString:@"true"] ? @"sequential" : @"parallel";
	} write:WKDEditing(@"Loop", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		BOOL standard = [value isEqualToString:@"standard"];
		/* An activity has one loop or the other. */
		[WKDChild(element, WKDBpmnNamespace, standard ? @"multiInstanceLoopCharacteristics"
		                                              : @"standardLoopCharacteristics") detach];
		if ([value length] == 0) {
			[WKDChild(element, WKDBpmnNamespace, @"multiInstanceLoopCharacteristics") detach];
			return;
		}
		if (standard) {
			WKDEnsureChild(document, element, WKDBpmnNamespace, @"standardLoopCharacteristics");
			return;
		}
		NSXMLElement *characteristics = WKDEnsureChild(document, element, WKDBpmnNamespace,
		                                               @"multiInstanceLoopCharacteristics");
		WKDSetAttribute(characteristics, @"isSequential", [value isEqualToString:@"sequential"] ? @"true" : nil);
	})];
	loop.values = @[ @"", @"parallel", @"sequential", @"standard" ];
	loop.titles = @[ @"None", @"Parallel instances", @"Sequential instances", @"Standard loop" ];
	WKDProperty *condition = [WKDProperty labelled:@"Loop condition" expressionIn:@"standardLoopCharacteristics" child:@"loopCondition" formal:YES];
	condition.placeholder = @"not(approved)";
	WKDProperty *testBefore = [WKDProperty propertyLabelled:@"Test before" kind:WKDPropertyCheck read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *standard = WKDChild(element, WKDBpmnNamespace, @"standardLoopCharacteristics");
		return [WKDAttribute(standard, @"testBefore") isEqualToString:@"true"] ? @"true" : @"false";
	} write:WKDEditing(@"Test before", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetAttribute(WKDEnsureChild(document, element, WKDBpmnNamespace, @"standardLoopCharacteristics"),
		                @"testBefore", [value isEqualToString:@"true"] ? @"true" : nil);
	})];
	WKDProperty *maximum = [WKDProperty propertyLabelled:@"Loop maximum" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDAttribute(WKDChild(element, WKDBpmnNamespace, @"standardLoopCharacteristics"), @"loopMaximum");
	} write:WKDEditing(@"Loop maximum", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetAttribute(WKDEnsureChild(document, element, WKDBpmnNamespace, @"standardLoopCharacteristics"),
		                @"loopMaximum", [value length] > 0 ? value : nil);
	})];
	maximum.placeholder = @"10";
	if (WKDChild(activity, WKDBpmnNamespace, @"standardLoopCharacteristics") != nil) {
		return @[ loop, condition, testBefore, maximum ];
	}
	if (WKDChild(activity, WKDBpmnNamespace, @"multiInstanceLoopCharacteristics") == nil) {
		return @[ loop ];
	}
	WKDProperty *collection = [WKDProperty labelled:@"Collection" in:@"multiInstanceLoopCharacteristics" camunda:@"collection"];
	collection.placeholder = @"reviewers";
	[collection holdingExpressionAt:WFExpressionPlaceExpression];
	/* loopDataOutputRef, a variable's name, and outputDataItem's name. */
	WKDProperty *outputs = [WKDProperty propertyLabelled:@"Output collection" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDChildText(WKDChild(element, WKDBpmnNamespace, @"multiInstanceLoopCharacteristics"),
		                    WKDBpmnNamespace, @"loopDataOutputRef");
	} write:WKDEditing(@"Output collection", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetChildText(document, WKDEnsureChild(document, element, WKDBpmnNamespace, @"multiInstanceLoopCharacteristics"),
		                WKDBpmnNamespace, @"loopDataOutputRef", value);
	})];
	outputs.placeholder = @"verdicts";
	WKDProperty *output = [WKDProperty propertyLabelled:@"Output element" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *item = WKDChild(WKDChild(element, WKDBpmnNamespace, @"multiInstanceLoopCharacteristics"),
		                              WKDBpmnNamespace, @"outputDataItem");
		return WKDAttribute(item, @"name") ?: WKDAttribute(item, @"id");
	} write:WKDEditing(@"Output element", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		NSXMLElement *characteristics = WKDEnsureChild(document, element, WKDBpmnNamespace,
		                                               @"multiInstanceLoopCharacteristics");
		if ([value length] == 0) {
			[WKDChild(characteristics, WKDBpmnNamespace, @"outputDataItem") detach];
			return;
		}
		WKDSetAttribute(WKDEnsureChild(document, characteristics, WKDBpmnNamespace, @"outputDataItem"), @"name", value);
	})];
	output.placeholder = @"verdict";
	/* Which events the body throws as instances complete; their events
	 * and complex behavior definitions are edited in the text. */
	WKDProperty *behavior = [WKDProperty propertyLabelled:@"Behavior" kind:WKDPropertyChoice read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDAttribute(WKDChild(element, WKDBpmnNamespace, @"multiInstanceLoopCharacteristics"), @"behavior")
			?: @"All";
	} write:WKDEditing(@"Behavior", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		WKDSetAttribute(WKDEnsureChild(document, element, WKDBpmnNamespace, @"multiInstanceLoopCharacteristics"),
		                @"behavior", [value isEqualToString:@"All"] ? nil : value);
	})];
	behavior.values = @[ @"All", @"None", @"One", @"Complex" ];
	behavior.titles = @[ @"All: no events", @"None: an event each time", @"One: an event the first time",
	                     @"Complex: by condition" ];
	return @[ loop, collection,
	          [WKDProperty labelled:@"Element variable" in:@"multiInstanceLoopCharacteristics" camunda:@"elementVariable"],
	          [WKDProperty labelled:@"Cardinality" expressionIn:@"multiInstanceLoopCharacteristics" child:@"loopCardinality" formal:YES],
	          [WKDProperty labelled:@"Completion" expressionIn:@"multiInstanceLoopCharacteristics" child:@"completionCondition" formal:YES],
	          outputs, output, behavior,
	          [WKDProperty checkLabelled:@"Body asynchronous before" in:@"multiInstanceLoopCharacteristics" camunda:@"asyncBefore" byDefault:NO],
	          [WKDProperty checkLabelled:@"Body asynchronous after" in:@"multiInstanceLoopCharacteristics" camunda:@"asyncAfter" byDefault:NO],
	          [WKDProperty checkLabelled:@"Body exclusive" in:@"multiInstanceLoopCharacteristics" camunda:@"exclusive" byDefault:YES] ];
}

/* A timer's kind -- a date, a duration, a cycle -- and its text. */
+ (NSArray *)timer
{
	NSArray *kinds = @[ @"timeDuration", @"timeDate", @"timeCycle" ];
	WKDRead currentKind = ^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *timer = WKDChild(element, WKDBpmnNamespace, @"timerEventDefinition");
		for (NSString *kind in kinds) {
			if (WKDChild(timer, WKDBpmnNamespace, kind) != nil) {
				return kind;
			}
		}
		return @"timeDuration";
	};
	WKDProperty *kind = [WKDProperty propertyLabelled:@"Timer" kind:WKDPropertyChoice read:currentKind write:WKDEditing(@"Timer", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
			NSXMLElement *timer = WKDEnsureChild(document, element, WKDBpmnNamespace, @"timerEventDefinition");
			NSString *text = nil;
			for (NSString *other in kinds) {
				NSXMLElement *child = WKDChild(timer, WKDBpmnNamespace, other);
				if (child != nil) {
					text = [child stringValue];
					[child detach];
				}
			}
			WKDSetExpression(document, timer, value, text ?: @"");
		})];
	kind.values = kinds;
	kind.titles = @[ @"Duration", @"Date", @"Cycle" ];
	WKDProperty *value = [WKDProperty propertyLabelled:@"When" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		NSXMLElement *timer = WKDChild(element, WKDBpmnNamespace, @"timerEventDefinition");
		return WKDChildText(timer, WKDBpmnNamespace, currentKind(element, document));
	} write:WKDEditing(@"Timer", ^(NSXMLElement *element, NSXMLDocument *document, NSString *text, WKDEditor *editor) {
		NSXMLElement *timer = WKDEnsureChild(document, element, WKDBpmnNamespace, @"timerEventDefinition");
		WKDSetExpression(document, timer, currentKind(element, document), text);
	})];
	value.placeholder = @"PT1H, 2026-12-31T09:00, R3/PT10M";
	[value holdingExpressionAt:WFExpressionPlaceAttribute];
	return @[ kind, value ];
}

+ (NSArray *)eventOf:(NSXMLElement *)element
{
	NSString *type = [element localName];
	NSString *definition = WKDDefinitionOf(element);
	NSMutableArray *properties = [NSMutableArray array];
	if ([definition isEqualToString:@"timerEventDefinition"]) {
		[properties addObjectsFromArray:[self timer]];
	} else if ([definition isEqualToString:@"messageEventDefinition"]) {
		[properties addObject:[WKDProperty labelled:@"Message" in:definition reference:@"messageRef" to:@"message" key:@"name"]];
	} else if ([definition isEqualToString:@"signalEventDefinition"]) {
		[properties addObject:[WKDProperty labelled:@"Signal" in:definition reference:@"signalRef" to:@"signal" key:@"name"]];
	} else if ([definition isEqualToString:@"errorEventDefinition"]) {
		[properties addObject:[WKDProperty labelled:@"Error code" in:definition reference:@"errorRef" to:@"error" key:@"errorCode"]];
		if (![type isEqualToString:@"endEvent"]) {
			[properties addObject:[WKDProperty labelled:@"Code variable" in:definition camunda:@"errorCodeVariable"]];
		}
	} else if ([definition isEqualToString:@"escalationEventDefinition"]) {
		[properties addObject:[WKDProperty labelled:@"Escalation code" in:definition reference:@"escalationRef" to:@"escalation" key:@"escalationCode"]];
	} else if ([definition isEqualToString:@"conditionalEventDefinition"]) {
		[properties addObject:[WKDProperty labelled:@"Condition" expressionIn:definition child:@"condition" formal:YES]];
		[properties addObject:[WKDProperty labelled:@"Variable" in:definition camunda:@"variableName"]];
		[properties addObject:[WKDProperty labelled:@"Variable events" in:definition camunda:@"variableEvents"]];
	} else if ([definition isEqualToString:@"linkEventDefinition"]) {
		WKDProperty *link = [WKDProperty propertyLabelled:@"Link" kind:WKDPropertyText read:^NSString *(NSXMLElement *e, NSXMLDocument *d) {
			return WKDAttribute(WKDChild(e, WKDBpmnNamespace, @"linkEventDefinition"), @"name");
		} write:WKDEditing(@"Link", ^(NSXMLElement *e, NSXMLDocument *d, NSString *value, WKDEditor *editor) {
			WKDSetAttribute(WKDEnsureChild(d, e, WKDBpmnNamespace, @"linkEventDefinition"), @"name",
			                [value length] > 0 ? value : nil);
		})];
		[properties addObject:link];
	} else if ([definition isEqualToString:@"compensateEventDefinition"]
	           && ([type isEqualToString:@"intermediateThrowEvent"] || [type isEqualToString:@"endEvent"])) {
		/* What a compensation throw compensates, and whether it waits. */
		WKDProperty *activity = [WKDProperty propertyLabelled:@"Activity" kind:WKDPropertyText read:^NSString *(NSXMLElement *e, NSXMLDocument *d) {
			return WKDAttribute(WKDChild(e, WKDBpmnNamespace, definition), @"activityRef");
		} write:WKDEditing(@"Activity", ^(NSXMLElement *e, NSXMLDocument *d, NSString *value, WKDEditor *editor) {
			WKDSetAttribute(WKDEnsureChild(d, e, WKDBpmnNamespace, definition), @"activityRef",
			                [value length] > 0 ? value : nil);
		})];
		activity.placeholder = @"Every completed activity";
		WKDProperty *waits = [WKDProperty propertyLabelled:@"Wait for completion" kind:WKDPropertyCheck read:^NSString *(NSXMLElement *e, NSXMLDocument *d) {
			NSString *value = WKDAttribute(WKDChild(e, WKDBpmnNamespace, definition), @"waitForCompletion");
			return [value isEqualToString:@"false"] ? @"false" : @"true";
		} write:WKDEditing(@"Wait for completion", ^(NSXMLElement *e, NSXMLDocument *d, NSString *value, WKDEditor *editor) {
			WKDSetAttribute(WKDEnsureChild(d, e, WKDBpmnNamespace, definition), @"waitForCompletion",
			                [value isEqualToString:@"false"] ? @"false" : nil);
		})];
		[properties addObject:activity];
		[properties addObject:waits];
	}
	if ([type isEqualToString:@"boundaryEvent"]) {
		[properties addObject:[WKDProperty checkLabelled:@"Interrupting" namespace:nil attribute:@"cancelActivity" byDefault:YES]];
	}
	return properties;
}

+ (NSArray *)processSections
{
	WKDProperty *groups = [WKDProperty labelled:@"Starter groups" camunda:@"candidateStarterGroups"];
	groups.placeholder = @"Anyone may start it";
	return @[ [WKDSection sectionTitled:@"Process" properties:@[ [self identifier], [WKDProperty labelled:@"Name" attribute:@"name"],
	                                        [WKDProperty checkLabelled:@"Executable" namespace:nil attribute:@"isExecutable" byDefault:NO],
	                                        [WKDProperty labelled:@"Version tag" camunda:@"versionTag"],
	                                        [self documentation] ]],
	          [WKDSection sectionTitled:@"Starting" properties:@[ groups, [WKDProperty labelled:@"Starter users" camunda:@"candidateStarterUsers"] ]],
	          [WKDSection sectionTitled:@"Running" properties:@[ [WKDProperty labelled:@"History days" camunda:@"historyTimeToLive"],
	                                        [WKDProperty labelled:@"Task priority" camunda:@"taskPriority"] ]] ];
}

/* camunda:inputOutput's input or output parameters: a name and a value,
 * literal, ${...} or =FEEL. */
+ (WKDProperty *)parametersAsInputs:(BOOL)inputs
{
	NSString *local = inputs ? @"inputParameter" : @"outputParameter";
	WKDEntries entries = ^NSArray *(NSXMLElement *element) {
		NSXMLElement *holder = WKDChild(WKDExtensions(element), WKDCamundaNamespace, @"inputOutput");
		return holder != nil ? WKDChildren(holder, WKDCamundaNamespace, local) : @[];
	};
	WKDReadRow read = ^NSArray *(NSXMLElement *entry, NSXMLDocument *document) {
		return @[ WKDAttribute(entry, @"name") ?: @"", WKDParameterText(entry) ];
	};
	WKDWriteRow write = ^(NSXMLElement *entry, NSArray *values, NSXMLDocument *document) {
		WKDSetAttribute(entry, @"name", [values[0] length] > 0 ? values[0] : nil);
		if (![values[1] isEqualToString:WKDParameterText(entry)]) {
			[entry setStringValue:values[1]];
		}
	};
	WKDMakeEntry make = ^NSXMLElement *(NSXMLElement *element, NSXMLDocument *document) {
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
	};
	WKDProperty *table = [WKDProperty tableLabelled:inputs ? @"Inputs" : @"Outputs" columns:@[ [WKDColumn textColumn:@"Variable" share:1], [WKDColumn valueColumn:@"Value" share:1.6] ] blankRow:@[ @"", @"" ] entries:entries readRow:read writeRow:write makeEntry:make tidy:^(NSXMLElement *element) {
			WKDTidyExtensions(element, @"inputOutput");
		}];
	table.placeholder = inputs ? @"Local variables, set as the activity is entered"
		: @"Variables set where the activity is, as it completes";
	return table;
}

/* camunda:field, on a delegate or a listener: a name, and text or an
 * expression. */
+ (WKDProperty *)fieldsInExtensions:(BOOL)inExtensions
{
	WKDEntries entries = ^NSArray *(NSXMLElement *container) {
		NSXMLElement *holder = inExtensions ? WKDExtensions(container) : container;
		return holder != nil ? WKDChildren(holder, WKDCamundaNamespace, @"field") : @[];
	};
	WKDReadRow read = ^NSArray *(NSXMLElement *field, NSXMLDocument *document) {
		NSString *expression = WKDAttribute(field, @"expression")
			?: WKDChildText(field, WKDCamundaNamespace, @"expression");
		NSString *text = WKDAttribute(field, @"stringValue") ?: WKDChildText(field, WKDCamundaNamespace, @"string");
		return @[ WKDAttribute(field, @"name") ?: @"", expression != nil ? @"expression" : @"string",
		          expression ?: text ?: @"" ];
	};
	WKDWriteRow write = ^(NSXMLElement *field, NSArray *values, NSXMLDocument *document) {
		WKDSetAttribute(field, @"name", [values[0] length] > 0 ? values[0] : nil);
		WKDSetAttribute(field, @"stringValue", nil);
		WKDSetAttribute(field, @"expression", nil);
		for (NSXMLElement *child in WKDChildren(field, WKDCamundaNamespace, nil)) {
			[child detach];
		}
		WKDSetAttribute(field, [values[1] isEqualToString:@"expression"] ? @"expression" : @"stringValue", values[2]);
	};
	WKDMakeEntry make = ^NSXMLElement *(NSXMLElement *container, NSXMLDocument *document) {
		NSXMLElement *holder = inExtensions
			? WKDEnsureChild(document, container, WKDBpmnNamespace, @"extensionElements") : container;
		return WKDAppendCamunda(document, holder, @"field");
	};
	WKDProperty *table = [WKDProperty tableLabelled:@"Fields" columns:@[ [WKDColumn textColumn:@"Field" share:1], [WKDColumn choiceColumn:@"As" values:@[ @"string", @"expression" ] titles:@[ @"Text", @"Expression" ] share:0.9],
		   [WKDColumn valueColumn:@"Value" share:1.4] ] blankRow:@[ @"", @"string", @"" ] entries:entries readRow:read writeRow:write makeEntry:make tidy:inExtensions ? ^(NSXMLElement *element) { WKDTidyExtensions(element, nil); } : nil];
	table.placeholder = @"Set on the delegate by key-value coding";
	return table;
}

/* camunda:executionListener or camunda:taskListener: when, and the delegate
 * it calls, by class or by name, with its fields. */
+ (WKDProperty *)listenersOfTask:(BOOL)task events:(NSArray *)events
{
	NSString *local = task ? @"taskListener" : @"executionListener";
	WKDEntries entries = ^NSArray *(NSXMLElement *element) {
		NSXMLElement *extensions = WKDExtensions(element);
		return extensions != nil ? WKDChildren(extensions, WKDCamundaNamespace, local) : @[];
	};
	WKDReadRow read = ^NSArray *(NSXMLElement *listener, NSXMLDocument *document) {
		NSString *expression = WKDAttribute(listener, @"delegateExpression");
		return @[ WKDAttribute(listener, @"event") ?: [events firstObject],
		          expression != nil ? @"delegateExpression" : @"class",
		          expression ?: WKDAttribute(listener, @"class") ?: @"" ];
	};
	WKDWriteRow write = ^(NSXMLElement *listener, NSArray *values, NSXMLDocument *document) {
		WKDSetAttribute(listener, @"event", values[0]);
		WKDSetAttribute(listener, @"class", nil);
		WKDSetAttribute(listener, @"delegateExpression", nil);
		/* Even empty: which it is to be is kept until it is filled in. */
		WKDSetAttribute(listener, values[1], values[2]);
	};
	WKDMakeEntry make = ^NSXMLElement *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDAppendCamunda(document, WKDEnsureChild(document, element, WKDBpmnNamespace, @"extensionElements"), local);
	};
	NSDictionary *titles = @{ @"start": @"Start", @"end": @"End", @"take": @"Take", @"create": @"Create",
	                          @"assignment": @"Assignment", @"complete": @"Complete", @"delete": @"Delete" };
	NSMutableArray *eventTitles = [NSMutableArray array];
	for (NSString *event in events) {
		[eventTitles addObject:[titles objectForKey:event]];
	}
	WKDProperty *table = [WKDProperty tableLabelled:task ? @"Task listeners" : @"Execution listeners" columns:@[ [WKDColumn choiceColumn:@"On" values:events titles:eventTitles share:0.9],
		   [WKDColumn choiceColumn:@"By" values:@[ @"class", @"delegateExpression" ] titles:@[ @"Class", @"Name" ] share:0.8],
		   [WKDColumn valueColumn:@"Delegate" share:1.5] ] blankRow:@[ [events firstObject], @"delegateExpression", @"" ] entries:entries readRow:read writeRow:write makeEntry:make tidy:^(NSXMLElement *element) {
			WKDTidyExtensions(element, nil);
		}];
	table.details = @[ [self fieldsInExtensions:NO] ];
	table.placeholder = @"Host code, as a delegate is found: a class, or ${name} registered";
	return table;
}

/* A call activity's camunda:in or camunda:out: a variable by name, an
 * expression's value (sourceExpression), every variable, or the business
 * key passed on; read from the activity's own variables or all it sees
 * (local), or set on it or where the variable is. */
+ (WKDProperty *)callVariablesAsInputs:(BOOL)inputs
{
	NSString *local = inputs ? @"in" : @"out";
	NSArray *kinds = inputs ? @[ @"variable", @"expression", @"all", @"businessKey" ]
		: @[ @"variable", @"expression", @"all" ];
	NSArray *kindTitles = inputs ? @[ @"Variable", @"Expression", @"All", @"Business key" ]
		: @[ @"Variable", @"Expression", @"All" ];
	WKDEntries entries = ^NSArray *(NSXMLElement *element) {
		NSXMLElement *extensions = WKDExtensions(element);
		return extensions != nil ? WKDChildren(extensions, WKDCamundaNamespace, local) : @[];
	};
	WKDReadRow read = ^NSArray *(NSXMLElement *mapping, NSXMLDocument *document) {
		NSString *scope = [WKDAttribute(mapping, @"local") isEqualToString:@"true"] ? @"local" : @"";
		if (WKDAttribute(mapping, @"businessKey") != nil) {
			return @[ @"businessKey", @"", @"", @"" ];
		}
		if ([WKDAttribute(mapping, @"variables") isEqualToString:@"all"]) {
			return @[ @"all", @"", @"", scope ];
		}
		if (WKDAttribute(mapping, @"sourceExpression") != nil) {
			return @[ @"expression", WKDAttribute(mapping, @"sourceExpression"),
			          WKDAttribute(mapping, @"target") ?: @"", scope ];
		}
		return @[ @"variable", WKDAttribute(mapping, @"source") ?: @"", WKDAttribute(mapping, @"target") ?: @"",
		          scope ];
	};
	WKDWriteRow write = ^(NSXMLElement *mapping, NSArray *values, NSXMLDocument *document) {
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
	};
	WKDMakeEntry make = ^NSXMLElement *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDAppendCamunda(document, WKDEnsureChild(document, element, WKDBpmnNamespace, @"extensionElements"), local);
	};
	WKDProperty *table = [WKDProperty tableLabelled:inputs ? @"Passed in" : @"Passed back" columns:@[ [WKDColumn choiceColumn:@"What" values:kinds titles:kindTitles share:1.35], [WKDColumn textColumn:@"From" share:1], [WKDColumn textColumn:@"To" share:1],
		   [WKDColumn choiceColumn:inputs ? @"Reads" : @"Sets" values:@[ @"", @"local" ] titles:inputs ? @[ @"All it sees", @"Its own" ] : @[ @"Where it is", @"Its own" ] share:1.1] ] blankRow:@[ @"variable", @"", @"", @"" ] entries:entries readRow:read writeRow:write makeEntry:make tidy:^(NSXMLElement *element) {
			WKDTidyExtensions(element, nil);
		}];
	table.placeholder = inputs ? @"Variables of this instance the called one starts with"
		: @"Variables of the called instance this one takes back";
	return table;
}

/* A form field's constraints other than required and readonly, which are
 * its own columns: a name and its configuration. */
+ (WKDProperty *)fieldConstraints
{
	NSSet *flags = [NSSet setWithObjects:@"required", @"readonly", nil];
	WKDEntries entries = ^NSArray *(NSXMLElement *field) {
		NSMutableArray *found = [NSMutableArray array];
		for (NSXMLElement *constraint in WKDChildren(WKDChild(field, WKDCamundaNamespace, @"validation"),
		                                             WKDCamundaNamespace, @"constraint")) {
			if (![flags containsObject:WKDAttribute(constraint, @"name") ?: @""]) {
				[found addObject:constraint];
			}
		}
		return found;
	};
	NSArray *names = @[ @"minlength", @"maxlength", @"min", @"max" ];
	WKDProperty *table = [WKDProperty tableLabelled:@"Constraints" columns:@[ [WKDColumn choiceColumn:@"Constraint" values:names titles:@[ @"Shortest", @"Longest", @"Least", @"Most" ] share:1],
		   [WKDColumn textColumn:@"Value" share:1] ] blankRow:@[ @"minlength", @"" ] entries:entries readRow:^NSArray *(NSXMLElement *constraint, NSXMLDocument *document) {
			return @[ WKDAttribute(constraint, @"name") ?: @"", WKDAttribute(constraint, @"config") ?: @"" ];
		} writeRow:^(NSXMLElement *constraint, NSArray *values, NSXMLDocument *document) {
			WKDSetAttribute(constraint, @"name", values[0]);
			WKDSetAttribute(constraint, @"config", [values[1] length] > 0 ? values[1] : nil);
		} makeEntry:^NSXMLElement *(NSXMLElement *field, NSXMLDocument *document) {
			return WKDAppendCamunda(document, WKDEnsureChild(document, field, WKDCamundaNamespace, @"validation"),
			                        @"constraint");
		} tidy:^(NSXMLElement *field) {
			WKDTidyField(field);
		}];
	table.placeholder = @"A text's length, a number's or a date's bounds";
	return table;
}

/* An enum field's values: an id, what is stored, and its name, what is shown. */
+ (WKDProperty *)fieldValues
{
	WKDProperty *table = [WKDProperty tableLabelled:@"Values" columns:@[ [WKDColumn textColumn:@"Id" share:1], [WKDColumn textColumn:@"Name" share:1.4] ] blankRow:@[ @"", @"" ] entries:^NSArray *(NSXMLElement *field) {
			return WKDChildren(field, WKDCamundaNamespace, @"value");
		} readRow:^NSArray *(NSXMLElement *value, NSXMLDocument *document) {
			return @[ WKDAttribute(value, @"id") ?: @"", WKDAttribute(value, @"name") ?: @"" ];
		} writeRow:^(NSXMLElement *value, NSArray *values, NSXMLDocument *document) {
			WKDSetAttribute(value, @"id", values[0]);
			WKDSetAttribute(value, @"name", [values[1] length] > 0 ? values[1] : nil);
		} makeEntry:^NSXMLElement *(NSXMLElement *field, NSXMLDocument *document) {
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
		} tidy:nil];
	table.placeholder = @"An enum field's choices";
	return table;
}

/* A field's camunda:properties: what the form's renderer is told. */
+ (WKDProperty *)fieldProperties
{
	WKDProperty *table = [WKDProperty tableLabelled:@"Properties" columns:@[ [WKDColumn textColumn:@"Property" share:1], [WKDColumn textColumn:@"Value" share:1.4] ] blankRow:@[ @"", @"" ] entries:^NSArray *(NSXMLElement *field) {
			return WKDChildren(WKDChild(field, WKDCamundaNamespace, @"properties"), WKDCamundaNamespace, @"property");
		} readRow:^NSArray *(NSXMLElement *property, NSXMLDocument *document) {
			return @[ WKDAttribute(property, @"id") ?: @"", WKDAttribute(property, @"value") ?: @"" ];
		} writeRow:^(NSXMLElement *property, NSArray *values, NSXMLDocument *document) {
			WKDSetAttribute(property, @"id", values[0]);
			WKDSetAttribute(property, @"value", values[1]);
		} makeEntry:^NSXMLElement *(NSXMLElement *field, NSXMLDocument *document) {
			return WKDAppendCamunda(document, WKDEnsureChild(document, field, WKDCamundaNamespace, @"properties"),
			                        @"property");
		} tidy:^(NSXMLElement *field) {
			WKDTidyField(field);
		}];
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
	WKDProperty *table = [WKDProperty tableLabelled:@"Fields" columns:@[ [WKDColumn textColumn:@"Field" share:1], [WKDColumn textColumn:@"Label" share:1.1],
		   [WKDColumn choiceColumn:@"Type" values:types titles:@[ @"Text", @"Number", @"Yes/No", @"Date", @"Choice" ] share:0.95],
		   defaultValue, required, readonly ] blankRow:@[ @"", @"", @"string", @"", @"false", @"false" ] entries:^NSArray *(NSXMLElement *element) {
			return WKDChildren(WKDFormData(element), WKDCamundaNamespace, @"formField");
		} readRow:^NSArray *(NSXMLElement *field, NSXMLDocument *document) {
			return @[ WKDAttribute(field, @"id") ?: @"", WKDAttribute(field, @"label") ?: @"",
			          WKDAttribute(field, @"type") ?: @"string", WKDAttribute(field, @"defaultValue") ?: @"",
			          WKDConstraint(field, @"required") != nil ? @"true" : @"false",
			          WKDConstraint(field, @"readonly") != nil ? @"true" : @"false" ];
		} writeRow:^(NSXMLElement *field, NSArray *values, NSXMLDocument *document) {
			WKDSetAttribute(field, @"id", values[0]);
			WKDSetAttribute(field, @"label", [values[1] length] > 0 ? values[1] : nil);
			WKDSetAttribute(field, @"type", values[2]);
			WKDSetAttribute(field, @"defaultValue", [values[3] length] > 0 ? values[3] : nil);
			WKDSetFlagConstraint(document, field, @"required", [values[4] isEqualToString:@"true"]);
			WKDSetFlagConstraint(document, field, @"readonly", [values[5] isEqualToString:@"true"]);
			WKDTidyField(field);
		} makeEntry:^NSXMLElement *(NSXMLElement *element, NSXMLDocument *document) {
			NSXMLElement *extensions = WKDEnsureChild(document, element, WKDBpmnNamespace, @"extensionElements");
			return WKDAppendCamunda(document, WKDEnsureChild(document, extensions, WKDCamundaNamespace, @"formData"),
			                        @"formField");
		} tidy:^(NSXMLElement *element) {
			NSXMLElement *data = WKDFormData(element);
			if (data != nil && !WKDHoldsElements(data) && WKDAttribute(data, @"businessKey") == nil) {
				[data detach];
			}
			WKDTidyExtensions(element, nil);
		}];
	table.details = @[ [self fieldConstraints], [self fieldValues], [self fieldProperties] ];
	table.placeholder = @"The engine makes the form: a control each, the field's variable bound";
	return table;
}

/* A start form's field whose value is the new instance's business key. */
+ (WKDProperty *)businessKeyField
{
	WKDProperty *property = [WKDProperty propertyLabelled:@"Business key" kind:WKDPropertyText read:^NSString *(NSXMLElement *element, NSXMLDocument *document) {
		return WKDAttribute(WKDFormData(element), @"businessKey");
	} write:WKDEditing(@"Business key", ^(NSXMLElement *element, NSXMLDocument *document, NSString *value, WKDEditor *editor) {
		if ([value length] > 0) {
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
	})];
	property.placeholder = @"The field that names the instance";
	return property;
}

/* The object-role models and flows the process imports (ORMKit's), a row
 * each by its place beside the process: bpmn:imports of its definitions,
 * first among them, as BPMN has them, typed by the file's kind. */
+ (WKDProperty *)imports
{
	WKDColumn *location = [WKDColumn textColumn:@"File beside the process" share:1];
	location.placeholder = @"Logbook.orm, Records.flow";
	NSArray *types = @[ WFModelFormsORMImportType, WFModelFormsFlowImportType ];
	return [WKDProperty tableLabelled:@"Imported models and flows" columns:@[ location ] blankRow:@[ @"" ] entries:^NSArray<NSXMLElement *> *(NSXMLElement *process) {
		NSMutableArray *imports = [NSMutableArray array];
		for (NSXMLElement *each in WKDChildren((NSXMLElement *)[process parent], WKDBpmnNamespace, @"import")) {
			if ([types containsObject:WKDAttribute(each, @"importType") ?: @""]) {
				[imports addObject:each];
			}
		}
		return imports;
	} readRow:^NSArray<NSString *> *(NSXMLElement *entry, NSXMLDocument *document) {
		return @[ WKDAttribute(entry, @"location") ?: @"" ];
	} writeRow:^(NSXMLElement *entry, NSArray<NSString *> *values, NSXMLDocument *document) {
		NSString *place = [values firstObject] ?: @"";
		WKDSetAttribute(entry, @"location", [place length] > 0 ? place : nil);
		WKDSetAttribute(entry, @"importType", [[place pathExtension] isEqualToString:@"flow"] ? WFModelFormsFlowImportType
		                                                                                    : WFModelFormsORMImportType);
		WKDSetAttribute(entry, @"namespace", [place length] > 0 ? [place stringByDeletingPathExtension] : nil);
	} makeEntry:^NSXMLElement *(NSXMLElement *process, NSXMLDocument *document) {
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
	} tidy:nil];
}

+ (NSArray<WKDSection *> *)sectionsIn:(WKDEditor *)editor of:(NSString *)elementId
{
	NSXMLElement *element = [editor elementWithId:elementId];
	if (element == nil) {
		return @[];
	}
	NSString *type = [element localName];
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
	WKDElementType *elementType = [WKDElementType named:type];
	WKDShapeKind kind = elementType.kind;
	if ([type isEqualToString:@"userTask"]) {
		[sections addObject:[WKDSection sectionTitled:@"Assignment" properties:[self userTask]]];
		[sections addObject:[WKDSection sectionTitled:@"Form" properties:[[@[ [self modelFormIn:editor] ] arrayByAddingObjectsFromArray:[self form]]
			arrayByAddingObject:[self formFields]]]];
	} else if ([type isEqualToString:@"serviceTask"] || [type isEqualToString:@"sendTask"]) {
		[sections addObject:[WKDSection sectionTitled:@"Implementation" properties:[[self implementation] arrayByAddingObject:[self fieldsInExtensions:YES]]]];
	} else if ([type isEqualToString:@"businessRuleTask"]) {
		[sections addObject:[WKDSection sectionTitled:@"Decision" properties:[self businessRule]]];
	} else if ([type isEqualToString:@"scriptTask"]) {
		[sections addObject:[WKDSection sectionTitled:@"Script" properties:@[ [self scriptAction] ]]];
	} else if ([type isEqualToString:@"callActivity"]) {
		[sections addObject:[WKDSection sectionTitled:@"Called Process" properties:[[self callActivity] arrayByAddingObjectsFromArray:
			@[ [self callVariablesAsInputs:YES], [self callVariablesAsInputs:NO] ]]]];
	} else if ([type isEqualToString:@"receiveTask"]) {
		[sections addObject:[WKDSection sectionTitled:@"Message" properties:@[ [WKDProperty labelled:@"Message" in:nil reference:@"messageRef" to:@"message" key:@"name"],
		                                                  [WKDProperty checkLabelled:@"Starts the process" namespace:nil attribute:@"instantiate" byDefault:NO] ]]];
	} else if ([type isEqualToString:@"complexGateway"]) {
		[sections addObject:[WKDSection sectionTitled:@"Activation" properties:@[ [self activationCondition] ]]];
	} else if ([type isEqualToString:@"adHocSubProcess"]) {
		[sections addObject:[WKDSection sectionTitled:@"Ad-hoc" properties:[self adHoc]]];
	} else if (elementType.isContainer) {
		[sections addObject:[WKDSection sectionTitled:@"Subprocess" properties:@[ [WKDProperty checkLabelled:@"Event subprocess" namespace:nil attribute:@"triggeredByEvent" byDefault:NO] ]]];
	}
	if (kind == WKDShapeEvent) {
		NSArray *event = [self eventOf:element];
		if ([event count] > 0) {
			[sections addObject:[WKDSection sectionTitled:@"Event" properties:event]];
		}
		if ([type isEqualToString:@"startEvent"] && WKDDefinitionOf(element) == nil) {
			[sections addObject:[WKDSection sectionTitled:@"Form" properties:[[self form] arrayByAddingObjectsFromArray:
				@[ [self businessKeyField], [self formFields] ]]]];
		}
	}
	if (kind == WKDShapeEvent) {
		/* An event's data: a catch event's outputs, from what fired it;
		 * a message or signal throw's inputs, what it carries. */
		NSString *definition = WKDDefinitionOf(element);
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
		[sections addObject:[WKDSection sectionTitled:@"Loop" properties:[self loopOf:element]]];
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
