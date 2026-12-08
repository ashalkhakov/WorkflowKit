/*
 * DMN's boxed expressions besides the decision table and the literal
 * expression -- context, invocation, list, relation, function definition,
 * and DMN 1.4's conditional, filter, for, some and every -- each an object
 * that knows its value over a scope; and the business knowledge models and
 * decision services that decisions call as functions.
 */
#import "WFDmnInternal.h"

@implementation WFDmnBoxed

- (id)valueIn:(NSDictionary *)scope
{
	return [NSNull null];
}

@end

static NSDictionary *
WFScopeWith(NSDictionary *scope, NSDictionary *more)
{
	NSMutableDictionary *merged = [NSMutableDictionary dictionaryWithDictionary:scope ?: @{}];
	[merged addEntriesFromDictionary:more];
	return merged;
}

#pragma mark - The boxed expressions

/* A literal expression: FEEL. */
@interface WFDmnLiteral : WFDmnBoxed
@property (nonatomic, strong) WFFeelExpression *expression;
@end

@implementation WFDmnLiteral

- (id)valueIn:(NSDictionary *)scope
{
	return [self.expression feelValueWithVariables:scope];
}

@end

/* A decision table inside another expression or a knowledge model: its
 * value as DMN has it, null when it fails. */
@interface WFDmnTableExpression : WFDmnBoxed
@property (nonatomic, strong) WFDecisionDefinition *holder;
@end

@implementation WFDmnTableExpression

- (id)valueIn:(NSDictionary *)scope
{
	WFDecisionResult *result = [self.holder evaluateTable:self.holder.table variables:scope inputs:nil error:NULL];
	return result != nil ? [self.holder valueOfResult:result] : [NSNull null];
}

@end

/* A context: entries in order, each seeing the ones before; its value the
 * entry without a name if there is one, else the entries. */
@interface WFDmnContext : WFDmnBoxed
@property (nonatomic, copy) NSArray<NSString *> *names;
@property (nonatomic, copy) NSArray<WFDmnBoxed *> *entries;
@property (nonatomic, strong) WFDmnBoxed *result;
@end

@implementation WFDmnContext

- (id)valueIn:(NSDictionary *)scope
{
	NSMutableDictionary *entries = [NSMutableDictionary dictionary];
	for (NSUInteger i = 0; i < [self.entries count]; i++) {
		id value = [[self.entries objectAtIndex:i] valueIn:WFScopeWith(scope, entries)];
		[entries setObject:value ?: [NSNull null] forKey:[self.names objectAtIndex:i]];
	}
	return self.result != nil ? [self.result valueIn:WFScopeWith(scope, entries)] : [entries copy];
}

@end

/* An invocation: a function, by name, with its parameters bound. */
@interface WFDmnInvocation : WFDmnBoxed
@property (nonatomic, strong) WFFeelExpression *callee;
@property (nonatomic, copy) NSArray<NSString *> *parameters;
/* NSNull for a binding without an expression. */
@property (nonatomic, copy) NSArray *bindings;
@end

@implementation WFDmnInvocation

- (id)valueIn:(NSDictionary *)scope
{
	id function = [self.callee feelValueWithVariables:scope];
	NSMutableArray *arguments = [NSMutableArray array];
	for (id binding in self.bindings) {
		[arguments addObject:binding == [NSNull null] ? binding : [binding valueIn:scope]];
	}
	return WFFeelApply(function, arguments, self.parameters);
}

@end

@interface WFDmnList : WFDmnBoxed
@property (nonatomic, copy) NSArray<WFDmnBoxed *> *items;
@end

@implementation WFDmnList

- (id)valueIn:(NSDictionary *)scope
{
	NSMutableArray *values = [NSMutableArray array];
	for (WFDmnBoxed *item in self.items) {
		[values addObject:[item valueIn:scope]];
	}
	return values;
}

@end

/* A relation: a list of contexts, one per row, keyed by the columns. */
@interface WFDmnRelation : WFDmnBoxed
@property (nonatomic, copy) NSArray<NSString *> *columns;
@property (nonatomic, copy) NSArray<NSArray<WFDmnBoxed *> *> *rows;
@end

@implementation WFDmnRelation

- (id)valueIn:(NSDictionary *)scope
{
	NSMutableArray *rows = [NSMutableArray array];
	for (NSArray *row in self.rows) {
		NSMutableDictionary *values = [NSMutableDictionary dictionary];
		for (NSUInteger i = 0; i < [row count]; i++) {
			[values setObject:[[row objectAtIndex:i] valueIn:scope] forKey:[self.columns objectAtIndex:i]];
		}
		[rows addObject:values];
	}
	return rows;
}

@end

/* A function definition: a function value whose body sees its parameters
 * and the scope where it is defined. */
@interface WFDmnFunctionDefinition : WFDmnBoxed
@property (nonatomic, copy) NSArray<NSString *> *parameters;
@property (nonatomic, strong) WFDmnBoxed *body;
@end

@implementation WFDmnFunctionDefinition

- (id)valueIn:(NSDictionary *)scope
{
	NSArray *parameters = self.parameters;
	WFDmnBoxed *body = self.body;
	return [WFFeelFunctionValue functionWithParameters:parameters body:^id(NSArray *arguments) {
		return [body valueIn:WFScopeWith(scope, [NSDictionary dictionaryWithObjects:arguments forKeys:parameters])];
	}];
}

@end

@interface WFDmnConditional : WFDmnBoxed
@property (nonatomic, strong) WFDmnBoxed *condition;
@property (nonatomic, strong) WFDmnBoxed *then;
@property (nonatomic, strong) WFDmnBoxed *otherwise;
@end

@implementation WFDmnConditional

- (id)valueIn:(NSDictionary *)scope
{
	id condition = [self.condition valueIn:scope];
	BOOL holds = WFFeelIsBoolean(condition) && [condition boolValue];
	return [holds ? self.then : self.otherwise valueIn:scope];
}

@end

/* What a filter or an iteration goes through: a list, or one value as a
 * list of one; nil for null. */
static NSArray *
WFDmnItems(id value)
{
	if (WFFeelIsNull(value)) {
		return nil;
	}
	return [value isKindOfClass:[NSArray class]] ? value : @[ value ];
}

/* A filter: the items of a list the match holds for, each seen as item
 * and, for a context, its entries. */
@interface WFDmnFilter : WFDmnBoxed
@property (nonatomic, strong) WFDmnBoxed *list;
@property (nonatomic, strong) WFDmnBoxed *match;
@end

@implementation WFDmnFilter

- (id)valueIn:(NSDictionary *)scope
{
	NSArray *items = WFDmnItems([self.list valueIn:scope]);
	if (items == nil) {
		return [NSNull null];
	}
	NSMutableArray *kept = [NSMutableArray array];
	for (id item in items) {
		NSMutableDictionary *inner = [NSMutableDictionary dictionaryWithDictionary:scope];
		if ([item isKindOfClass:[NSDictionary class]]) {
			[inner addEntriesFromDictionary:item];
		}
		[inner setObject:item forKey:@"item"];
		id match = [self.match valueIn:inner];
		if (WFFeelIsBoolean(match) && [match boolValue]) {
			[kept addObject:item];
		}
	}
	return kept;
}

@end

typedef NS_ENUM(NSInteger, WFDmnIterationKind) {
	WFDmnIterationFor,
	WFDmnIterationSome,
	WFDmnIterationEvery
};

/* for, some and every over one collection. */
@interface WFDmnIteration : WFDmnBoxed
@property (nonatomic) WFDmnIterationKind kind;
@property (nonatomic, copy) NSString *variable;
@property (nonatomic, strong) WFDmnBoxed *collection;
@property (nonatomic, strong) WFDmnBoxed *body;
@end

@implementation WFDmnIteration

- (id)valueIn:(NSDictionary *)scope
{
	NSArray *items = WFDmnItems([self.collection valueIn:scope]);
	if (items == nil) {
		return [NSNull null];
	}
	NSMutableArray *results = [NSMutableArray array];
	for (id item in items) {
		id value = [self.body valueIn:WFScopeWith(scope, @{ self.variable: item })];
		if (self.kind == WFDmnIterationFor) {
			[results addObject:value];
			continue;
		}
		BOOL satisfied = WFFeelIsBoolean(value) && [value boolValue];
		if (satisfied == (self.kind == WFDmnIterationSome)) {
			return [NSNumber numberWithBool:satisfied];
		}
	}
	return self.kind == WFDmnIterationFor ? (id)results : [NSNumber numberWithBool:self.kind == WFDmnIterationEvery];
}

@end

#pragma mark - Knowledge

NSDictionary *
WFDmnScopeWithKnowledge(NSDictionary *scope, NSArray<WFDmnKnowledge *> *knowledge)
{
	if ([knowledge count] == 0) {
		return scope;
	}
	NSMutableDictionary *merged = [NSMutableDictionary dictionaryWithDictionary:scope ?: @{}];
	for (WFDmnKnowledge *each in knowledge) {
		[merged setObject:[each function] forKey:each.variableName];
	}
	return merged;
}

@implementation WFDmnKnowledge

- (WFFeelFunctionValue *)function
{
	WFDmnKnowledge *knowledge = self;
	return [WFFeelFunctionValue functionWithParameters:self.parameters body:^id(NSArray *arguments) {
		NSDictionary *bound = [NSDictionary dictionaryWithObjects:arguments forKeys:knowledge.parameters];
		if (knowledge.isService) {
			NSDictionary *outputs = [knowledge serviceOutputs:bound error:NULL];
			if (outputs == nil) {
				return [NSNull null];
			}
			/* One output decision: its value; several: a context of them. */
			return [outputs count] == 1 ? [[outputs allValues] firstObject] : outputs;
		}
		/* A business knowledge model sees its parameters and the knowledge
		 * it requires, nothing else. */
		return [knowledge.body valueIn:WFDmnScopeWithKnowledge(bound, knowledge.requiredKnowledge)];
	}];
}

- (NSDictionary *)serviceOutputs:(NSDictionary *)arguments error:(NSError **)error
{
	NSSet *given = [NSSet setWithArray:[self.inputDecisions valueForKey:@"key"]];
	NSMutableDictionary *outputs = [NSMutableDictionary dictionary];
	for (WFDecisionDefinition *decision in self.outputDecisions) {
		WFDecisionResult *result = [decision evaluateWithVariables:arguments given:given inputs:nil error:error];
		if (result == nil) {
			return nil;
		}
		[outputs setObject:WFFeelPublicValue([decision valueOfResult:result]) forKey:decision.variableName];
	}
	return outputs;
}

@end

#pragma mark - Reading

@implementation WFDmnReader (WFBoxed)

+ (BOOL)isBoxed:(NSXMLElement *)element
{
	static NSSet *names = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		names = [NSSet setWithObjects:@"literalExpression", @"decisionTable", @"context", @"invocation", @"list",
			@"relation", @"functionDefinition", @"conditional", @"filter", @"for", @"some", @"every", nil];
	});
	return [names containsObject:[element localName]];
}

+ (WFDmnBoxed *)boxedIn:(NSXMLElement *)wrapper what:(NSString *)what context:(WFDmnReadContext *)context
{
	for (NSXMLElement *child in [self children:wrapper context:context]) {
		if ([self isBoxed:child]) {
			return [self boxed:child what:what context:context];
		}
	}
	return nil;
}

/* A wrapper's expression, which must be there. */
+ (WFDmnBoxed *)required:(NSString *)wrapperName of:(NSXMLElement *)element what:(NSString *)what
                 context:(WFDmnReadContext *)context
{
	NSXMLElement *wrapper = [self child:element named:wrapperName context:context];
	WFDmnBoxed *boxed = wrapper != nil ? [self boxedIn:wrapper what:what context:context] : nil;
	if (boxed == nil && context.error == nil) {
		[self fail:context message:@"%@: %@ has no %@ expression", what, [element localName], wrapperName];
	}
	return boxed;
}

/* A variable's or a parameter's name. */
+ (NSString *)nameOf:(NSXMLElement *)element named:(NSString *)childName context:(WFDmnReadContext *)context
{
	return [self attr:@"name" of:[self child:element named:childName context:context]];
}

+ (WFDmnBoxed *)boxed:(NSXMLElement *)element what:(NSString *)what context:(WFDmnReadContext *)context
{
	NSString *kind = [element localName];
	if ([kind isEqualToString:@"literalExpression"]) {
		NSString *text = [self textOf:element context:context];
		if (text == nil) {
			return [self fail:context message:@"%@: a literal expression is empty", what];
		}
		WFDmnLiteral *literal = [[WFDmnLiteral alloc] init];
		literal.expression = [self expression:text of:element what:what unaryTests:NO context:context];
		return literal.expression != nil ? literal : nil;
	}
	if ([kind isEqualToString:@"decisionTable"]) {
		WFDecisionDefinition *holder = [[WFDecisionDefinition alloc] initEmpty];
		holder.key = what;
		holder.table = [self table:element decision:what context:context];
		if (holder.table == nil) {
			return nil;
		}
		WFDmnTableExpression *table = [[WFDmnTableExpression alloc] init];
		table.holder = holder;
		return table;
	}
	if ([kind isEqualToString:@"context"]) {
		WFDmnContext *boxed = [[WFDmnContext alloc] init];
		NSMutableArray *names = [NSMutableArray array];
		NSMutableArray *entries = [NSMutableArray array];
		for (NSXMLElement *entry in [self children:element context:context]) {
			if (![[entry localName] isEqualToString:@"contextEntry"]) {
				continue;
			}
			NSString *name = [self nameOf:entry named:@"variable" context:context];
			WFDmnBoxed *value = [self boxedIn:entry what:[NSString stringWithFormat:@"%@: %@", what, name ?: @"result"]
			                          context:context];
			if (value == nil) {
				return context.error != nil ? nil
					: [self fail:context message:@"%@: context entry %@ has no expression", what, name ?: @"result"];
			}
			if (name == nil) {
				if (boxed.result != nil) {
					return [self fail:context message:@"%@: a context has two result entries", what];
				}
				boxed.result = value;
			} else {
				[names addObject:name];
				[entries addObject:value];
			}
		}
		boxed.names = names;
		boxed.entries = entries;
		return boxed;
	}
	if ([kind isEqualToString:@"invocation"]) {
		WFDmnInvocation *invocation = [[WFDmnInvocation alloc] init];
		NSXMLElement *callee = nil;
		for (NSXMLElement *child in [self children:element context:context]) {
			if ([[child localName] isEqualToString:@"literalExpression"]) {
				callee = child;
				break;
			}
		}
		NSString *name = callee != nil ? [self textOf:callee context:context] : nil;
		if (name == nil) {
			return [self fail:context message:@"%@: an invocation names no function", what];
		}
		invocation.callee = [self expression:name of:callee what:what unaryTests:NO context:context];
		if (invocation.callee == nil) {
			return nil;
		}
		NSMutableArray *parameters = [NSMutableArray array];
		NSMutableArray *bindings = [NSMutableArray array];
		for (NSXMLElement *binding in [self children:element context:context]) {
			if (![[binding localName] isEqualToString:@"binding"]) {
				continue;
			}
			NSString *parameter = [self nameOf:binding named:@"parameter" context:context];
			if (parameter == nil) {
				return [self fail:context message:@"%@: a binding names no parameter", what];
			}
			WFDmnBoxed *value = [self boxedIn:binding what:[NSString stringWithFormat:@"%@: %@", what, parameter]
			                          context:context];
			if (value == nil && context.error != nil) {
				return nil;
			}
			[parameters addObject:parameter];
			[bindings addObject:value ?: (id)[NSNull null]];
		}
		invocation.parameters = parameters;
		invocation.bindings = bindings;
		return invocation;
	}
	if ([kind isEqualToString:@"list"]) {
		WFDmnList *list = [[WFDmnList alloc] init];
		NSMutableArray *items = [NSMutableArray array];
		for (NSXMLElement *child in [self children:element context:context]) {
			if ([self isBoxed:child]) {
				WFDmnBoxed *item = [self boxed:child what:what context:context];
				if (item == nil) {
					return nil;
				}
				[items addObject:item];
			}
		}
		list.items = items;
		return list;
	}
	if ([kind isEqualToString:@"relation"]) {
		WFDmnRelation *relation = [[WFDmnRelation alloc] init];
		NSMutableArray *columns = [NSMutableArray array];
		NSMutableArray *rows = [NSMutableArray array];
		for (NSXMLElement *child in [self children:element context:context]) {
			if ([[child localName] isEqualToString:@"column"]) {
				NSString *column = [self attr:@"name" of:child];
				if (column == nil) {
					return [self fail:context message:@"%@: a relation's column has no name", what];
				}
				[columns addObject:column];
			} else if ([[child localName] isEqualToString:@"row"]) {
				NSMutableArray *cells = [NSMutableArray array];
				for (NSXMLElement *cell in [self children:child context:context]) {
					if ([self isBoxed:cell]) {
						WFDmnBoxed *value = [self boxed:cell what:what context:context];
						if (value == nil) {
							return nil;
						}
						[cells addObject:value];
					}
				}
				[rows addObject:cells];
			}
		}
		for (NSArray *row in rows) {
			if ([row count] != [columns count]) {
				return [self fail:context message:@"%@: a relation's row has %lu cells for %lu columns", what,
					(unsigned long)[row count], (unsigned long)[columns count]];
			}
		}
		relation.columns = columns;
		relation.rows = rows;
		return relation;
	}
	if ([kind isEqualToString:@"functionDefinition"]) {
		NSString *language = [self attr:@"kind" of:element];
		if (language != nil && ![language isEqualToString:@"FEEL"]) {
			return [self fail:context message:@"%@: %@ functions are not run; only FEEL ones", what, language];
		}
		WFDmnFunctionDefinition *function = [[WFDmnFunctionDefinition alloc] init];
		NSMutableArray *parameters = [NSMutableArray array];
		for (NSXMLElement *child in [self children:element context:context]) {
			if ([[child localName] isEqualToString:@"formalParameter"]) {
				NSString *parameter = [self attr:@"name" of:child];
				if (parameter == nil) {
					return [self fail:context message:@"%@: a parameter has no name", what];
				}
				[parameters addObject:parameter];
			}
		}
		function.parameters = parameters;
		function.body = [self boxedIn:element what:what context:context];
		if (function.body == nil) {
			return context.error != nil ? nil : [self fail:context message:@"%@: a function has no body", what];
		}
		return function;
	}
	if ([kind isEqualToString:@"conditional"]) {
		WFDmnConditional *conditional = [[WFDmnConditional alloc] init];
		conditional.condition = [self required:@"if" of:element what:what context:context];
		conditional.then = [self required:@"then" of:element what:what context:context];
		conditional.otherwise = [self required:@"else" of:element what:what context:context];
		return context.error == nil ? conditional : nil;
	}
	if ([kind isEqualToString:@"filter"]) {
		WFDmnFilter *filter = [[WFDmnFilter alloc] init];
		filter.list = [self required:@"in" of:element what:what context:context];
		filter.match = [self required:@"match" of:element what:what context:context];
		return context.error == nil ? filter : nil;
	}
	if ([kind isEqualToString:@"for"] || [kind isEqualToString:@"some"] || [kind isEqualToString:@"every"]) {
		WFDmnIteration *iteration = [[WFDmnIteration alloc] init];
		iteration.kind = [kind isEqualToString:@"for"] ? WFDmnIterationFor
			: [kind isEqualToString:@"some"] ? WFDmnIterationSome : WFDmnIterationEvery;
		iteration.variable = [self attr:@"iteratorVariable" of:element];
		if (iteration.variable == nil) {
			return [self fail:context message:@"%@: %@ has no iteratorVariable", what, kind];
		}
		iteration.collection = [self required:@"in" of:element what:what context:context];
		iteration.body = [self required:iteration.kind == WFDmnIterationFor ? @"return" : @"satisfies"
		                             of:element what:what context:context];
		return context.error == nil ? iteration : nil;
	}
	return [self fail:context message:@"%@: %@ is not supported", what, kind];
}

/* The ids of an element's children of that name, by their hrefs; for a
 * requirement, its child's. */
+ (NSArray<NSString *> *)hrefs:(NSXMLElement *)element named:(NSString *)name
                         inside:(NSString *)requirement context:(WFDmnReadContext *)context
{
	NSMutableArray *ids = [NSMutableArray array];
	for (NSXMLElement *child in [self children:element context:context]) {
		NSXMLElement *reference = child;
		if (requirement != nil) {
			if (![[child localName] isEqualToString:requirement]) {
				continue;
			}
			reference = [self child:child named:name context:context];
		} else if (![[child localName] isEqualToString:name]) {
			continue;
		}
		NSString *href = [self attr:@"href" of:reference];
		if (href != nil) {
			[ids addObject:[self idOfHref:href]];
		}
	}
	return ids;
}

+ (WFDmnKnowledge *)knowledge:(NSXMLElement *)element context:(WFDmnReadContext *)context
{
	WFDmnKnowledge *knowledge = [[WFDmnKnowledge alloc] init];
	knowledge.knowledgeId = [self attr:@"id" of:element];
	if (knowledge.knowledgeId == nil) {
		return [self fail:context message:@"a %@ has no id", [element localName]];
	}
	knowledge.variableName = [self nameOf:element named:@"variable" context:context]
		?: [self attr:@"name" of:element] ?: knowledge.knowledgeId;
	NSString *what = [NSString stringWithFormat:@"%@ %@", [element localName], knowledge.knowledgeId];
	knowledge.requiredKnowledgeIds = [self hrefs:element named:@"requiredKnowledge" inside:@"knowledgeRequirement"
	                                     context:context];
	if ([[element localName] isEqualToString:@"decisionService"]) {
		knowledge.isService = YES;
		knowledge.outputDecisionIds = [self hrefs:element named:@"outputDecision" inside:nil context:context];
		knowledge.inputDecisionIds = [self hrefs:element named:@"inputDecision" inside:nil context:context];
		knowledge.inputDataIds = [self hrefs:element named:@"inputData" inside:nil context:context];
		if ([knowledge.outputDecisionIds count] == 0) {
			return [self fail:context message:@"%@ has no output decision", what];
		}
		return knowledge;
	}
	NSXMLElement *logic = [self child:element named:@"encapsulatedLogic" context:context];
	if (logic == nil) {
		return [self fail:context message:@"%@ has no encapsulated logic", what];
	}
	NSString *language = [self attr:@"kind" of:logic];
	if (language != nil && ![language isEqualToString:@"FEEL"]) {
		return [self fail:context message:@"%@: %@ functions are not run; only FEEL ones", what, language];
	}
	NSMutableArray *parameters = [NSMutableArray array];
	for (NSXMLElement *child in [self children:logic context:context]) {
		if ([[child localName] isEqualToString:@"formalParameter"]) {
			NSString *parameter = [self attr:@"name" of:child];
			if (parameter == nil) {
				return [self fail:context message:@"%@: a parameter has no name", what];
			}
			[parameters addObject:parameter];
		}
	}
	knowledge.parameters = parameters;
	knowledge.body = [self boxedIn:logic what:what context:context];
	if (knowledge.body == nil) {
		return context.error != nil ? nil : [self fail:context message:@"%@ has no body", what];
	}
	return knowledge;
}

@end
