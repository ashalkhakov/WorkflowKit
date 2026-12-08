#import "WFDecision.h"
#import "WFDecision+Repository.h"
#import "WFDmnInternal.h"

static NSString * const WFDmnNamespaces[] = {
	@"https://www.omg.org/spec/DMN/20230324/MODEL/",
	@"https://www.omg.org/spec/DMN/20211108/MODEL/",
	@"https://www.omg.org/spec/DMN/20191111/MODEL/",
	@"http://www.omg.org/spec/DMN/20180521/MODEL/",
	@"http://www.omg.org/spec/DMN/20151101/dmn.xsd",
};
static NSString * const WFCamundaDmnNamespace = @"http://camunda.org/schema/1.0/dmn";

NSError *
WFDmnError(WFErrorCode code, NSString *format, ...)
{
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	return [NSError errorWithDomain:WFErrorDomain
	                           code:code
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}

#pragma mark - Types

/* The value as the typeRef has it, or nil with an error when it cannot
 * be: numbers become whole numbers or doubles, text a date. Null stays
 * null, and a value with no typeRef stays as it is. */
static id
WFDmnCoerce(id value, NSString *typeRef, NSString *what, NSError **error)
{
	if ([typeRef length] == 0 || value == nil || value == [NSNull null]) {
		return value ?: [NSNull null];
	}
	BOOL isBoolean = WFFeelIsBoolean(value);
	BOOL isNumber = [value isKindOfClass:[NSNumber class]] && !isBoolean;
	NSString *type = [typeRef lowercaseString];
	if ([type isEqualToString:@"string"]) {
		if ([value isKindOfClass:[NSString class]]) {
			return value;
		}
		if (isBoolean) {
			return [value boolValue] ? @"true" : @"false";
		}
		if (isNumber) {
			return [value stringValue];
		}
	} else if ([type isEqualToString:@"boolean"]) {
		if (isBoolean) {
			return value;
		}
		if ([value isEqual:@"true"] || [value isEqual:@"false"]) {
			return [NSNumber numberWithBool:[value isEqual:@"true"]];
		}
	} else if ([type isEqualToString:@"integer"] || [type isEqualToString:@"long"]) {
		if (isNumber) {
			double number = [value doubleValue];
			if (number == floor(number)) {
				return [NSNumber numberWithLongLong:[value longLongValue]];
			}
		}
	} else if ([type isEqualToString:@"double"]) {
		if (isNumber) {
			return [NSNumber numberWithDouble:[value doubleValue]];
		}
	} else if ([type isEqualToString:@"date"]) {
		if ([value isKindOfClass:[NSDate class]]) {
			return value;
		}
		if ([value isKindOfClass:[NSString class]]) {
			id date = [[WFFeelExpression expressionWithString:@"date and time(text)" error:NULL]
				valueWithVariables:@{ @"text": value }];
			if ([date isKindOfClass:[NSDate class]]) {
				return date;
			}
		}
	} else {
		/* A type the engine does not know is taken as it comes. */
		return value;
	}
	if (error != NULL) {
		*error = WFDmnError(WFErrorDecision, @"%@ is %@, not a %@", what, value, typeRef);
	}
	return nil;
}

#pragma mark - Model

@interface WFDecisionInput ()
@property (nonatomic, readwrite, copy) NSString *inputId;
@property (nonatomic, readwrite, copy) NSString *label;
@property (nonatomic, readwrite, strong) WFFeelExpression *expression;
@property (nonatomic, readwrite, copy) NSString *typeRef;
@property (nonatomic, readwrite, copy) NSString *inputVariable;
@end

@implementation WFDecisionInput
@end

@interface WFDecisionOutput ()
@property (nonatomic, readwrite, copy) NSString *outputId;
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite, copy) NSString *label;
@property (nonatomic, readwrite, copy) NSString *typeRef;
@end

@implementation WFDecisionOutput
@end

@interface WFDecisionRule ()
@property (nonatomic, readwrite, copy) NSString *ruleId;
@property (nonatomic, readwrite, copy) NSArray *inputEntries;
@property (nonatomic, readwrite, copy) NSArray *outputEntries;
@end

@implementation WFDecisionRule
@end

@interface WFDecisionTable ()
@property (nonatomic, readwrite) WFHitPolicy hitPolicy;
@property (nonatomic, readwrite) WFCollectAggregation aggregation;
@property (nonatomic, readwrite, copy) NSArray<WFDecisionInput *> *inputs;
@property (nonatomic, readwrite, copy) NSArray<WFDecisionOutput *> *outputs;
@property (nonatomic, readwrite, copy) NSArray<WFDecisionRule *> *rules;
@end

@implementation WFDecisionTable
@end

@implementation WFDecisionResult

- (instancetype)initWithResultList:(NSArray<NSDictionary<NSString *, id> *> *)resultList
{
	self = [super init];
	if (self) {
		_resultList = [resultList copy] ?: @[];
	}
	return self;
}

- (NSDictionary<NSString *, id> *)singleResult:(NSError **)error
{
	if ([_resultList count] > 1) {
		if (error != NULL) {
			*error = WFDmnError(WFErrorDecision, @"the decision gave %lu results, not one",
				(unsigned long)[_resultList count]);
		}
		return nil;
	}
	return [_resultList firstObject];
}

- (id)singleEntry:(NSError **)error
{
	NSDictionary *result = [self singleResult:error];
	if ([result count] > 1) {
		if (error != NULL) {
			*error = WFDmnError(WFErrorDecision, @"the decision's result has %lu values, not one: %@",
				(unsigned long)[result count], [[result allKeys] componentsJoinedByString:@", "]);
		}
		return nil;
	}
	return [[result allValues] firstObject];
}

- (NSArray *)collectEntries:(NSString *)name
{
	NSMutableArray *entries = [NSMutableArray array];
	for (NSDictionary *result in _resultList) {
		id value = [result objectForKey:name];
		if (value != nil) {
			[entries addObject:value];
		}
	}
	return entries;
}

- (NSString *)description
{
	return [_resultList description];
}

@end

@implementation WFDecisionDefinition

- (instancetype)initEmpty
{
	return [super init];
}

- (WFDecisionDefinition *)wf_deployedCopyWithVersion:(NSInteger)version
                                        definitionId:(NSString *)definitionId
                                        deploymentId:(NSString *)deploymentId
                                        resourceName:(NSString *)resourceName
                                            tenantId:(NSString *)tenantId
{
	WFDecisionDefinition *copy = [[WFDecisionDefinition alloc] initEmpty];
	copy.key = self.key;
	copy.name = self.name;
	copy.versionTag = self.versionTag;
	copy.table = self.table;
	copy.literalExpression = self.literalExpression;
	copy.literalVariable = self.literalVariable;
	copy.literalTypeRef = self.literalTypeRef;
	copy.requiredDecisionKeys = self.requiredDecisionKeys;
	copy.requiredDecisions = self.requiredDecisions;
	copy.boxed = self.boxed;
	copy.boxedTypeRef = self.boxedTypeRef;
	copy.variableName = self.variableName;
	copy.requiredKnowledge = self.requiredKnowledge;
	copy.service = self.service;
	copy.version = version;
	copy.definitionId = definitionId;
	copy.deploymentId = deploymentId;
	copy.resourceName = resourceName;
	copy.tenantId = tenantId;
	return copy;
}

- (NSError *)failure:(NSString *)format, ...
{
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	return WFDmnError(WFErrorDecision, @"decision %@: %@", self.key, message);
}

/* The variables with what the required decisions give -- each output by
 * name, and the decision's value by its variable's name -- and the
 * functions of the knowledge it requires. A required decision whose key
 * is given is not evaluated: its value is a variable already. */
- (NSDictionary *)variablesWithRequired:(NSDictionary *)variables given:(NSSet *)givenKeys error:(NSError **)error
{
	if ([self.requiredDecisions count] == 0) {
		return WFDmnScopeWithKnowledge(variables, self.requiredKnowledge);
	}
	NSMutableDictionary *merged = [variables mutableCopy];
	for (WFDecisionDefinition *required in self.requiredDecisions) {
		if ([givenKeys containsObject:required.key]) {
			continue;
		}
		WFDecisionResult *result = [required evaluateWithVariables:variables given:givenKeys inputs:nil error:error];
		if (result == nil) {
			return nil;
		}
		if (required.variableName != nil && [result.resultList count] <= 1
		    && [[result.resultList firstObject] objectForKey:required.variableName] == nil) {
			[merged setObject:WFFeelPublicValue([required valueOfResult:result]) forKey:required.variableName];
		}
		if ([result.resultList count] == 1) {
			[merged addEntriesFromDictionary:[result.resultList firstObject]];
			continue;
		}
		NSMutableSet *names = [NSMutableSet set];
		for (NSDictionary *each in result.resultList) {
			[names addObjectsFromArray:[each allKeys]];
		}
		for (NSString *name in names) {
			[merged setObject:[result collectEntries:name] forKey:name];
		}
	}
	return WFDmnScopeWithKnowledge(merged, self.requiredKnowledge);
}

- (WFDecisionResult *)evaluateWithVariables:(NSDictionary *)variables
                                     inputs:(NSMutableDictionary *)inputs
                                      error:(NSError **)error
{
	return [self evaluateWithVariables:variables given:nil inputs:inputs error:error];
}

- (WFDecisionResult *)evaluateWithVariables:(NSDictionary *)variables
                                      given:(NSSet<NSString *> *)givenKeys
                                     inputs:(NSMutableDictionary *)inputs
                                      error:(NSError **)error
{
	if (self.service != nil) {
		/* A decision service: its parameters from the variables of their
		 * names, its output decisions' values its one result. */
		NSMutableDictionary *arguments = [NSMutableDictionary dictionary];
		for (NSString *parameter in self.service.parameters) {
			[arguments setObject:[variables objectForKey:parameter] ?: [NSNull null] forKey:parameter];
		}
		NSDictionary *outputs = [self.service serviceOutputs:arguments error:error];
		return outputs != nil ? [[WFDecisionResult alloc] initWithResultList:@[ outputs ]] : nil;
	}
	NSDictionary *scope = [self variablesWithRequired:variables ?: @{} given:givenKeys error:error];
	if (scope == nil) {
		return nil;
	}
	if (self.boxed != nil) {
		id value = WFDmnCoerce(WFFeelPublicValue([self.boxed valueIn:scope]), self.boxedTypeRef,
			[NSString stringWithFormat:@"decision %@: %@", self.key, self.variableName], error);
		return value != nil ? [[WFDecisionResult alloc] initWithResultList:@[ @{ self.variableName: value } ]] : nil;
	}
	if (self.table == nil) {
		id value = WFDmnCoerce([self.literalExpression valueWithVariables:scope], self.literalTypeRef,
			[NSString stringWithFormat:@"decision %@: %@", self.key, self.literalVariable], error);
		if (value == nil) {
			return nil;
		}
		return [[WFDecisionResult alloc] initWithResultList:@[ @{ self.literalVariable: value } ]];
	}
	return [self evaluateTable:self.table variables:scope inputs:inputs error:error];
}

- (WFDecisionResult *)evaluateTable:(WFDecisionTable *)table
                          variables:(NSDictionary *)variables
                             inputs:(NSMutableDictionary *)inputs
                              error:(NSError **)error
{
	NSMutableArray *values = [NSMutableArray array];
	for (WFDecisionInput *input in table.inputs) {
		id value = WFDmnCoerce([input.expression valueWithVariables:variables], input.typeRef,
			[NSString stringWithFormat:@"decision %@: input %@", self.key, input.label ?: input.inputId], error);
		if (value == nil) {
			return nil;
		}
		[values addObject:value];
		[inputs setObject:value forKey:input.inputId];
	}
	NSMutableArray *matchedRules = [NSMutableArray array];
	for (WFDecisionRule *rule in table.rules) {
		BOOL matches = YES;
		for (NSUInteger i = 0; i < [table.inputs count] && matches; i++) {
			id entry = [rule.inputEntries objectAtIndex:i];
			if (entry == [NSNull null]) {
				continue;
			}
			WFDecisionInput *input = [table.inputs objectAtIndex:i];
			NSMutableDictionary *cell = [variables mutableCopy];
			id value = [values objectAtIndex:i];
			[cell setObject:value forKey:@"?"];
			[cell setObject:value forKey:input.inputVariable ?: @"cellInput"];
			NSError *entryError = nil;
			matches = [entry evaluateWithVariables:cell error:&entryError];
			if (entryError != nil) {
				if (error != NULL) {
					*error = [self failure:@"rule %@: %@", rule.ruleId, [entryError localizedDescription]];
				}
				return nil;
			}
		}
		if (matches) {
			[matchedRules addObject:rule];
		}
	}
	/* Which rules give the result; only theirs are computed. */
	if (table.hitPolicy == WFHitPolicyUnique && [matchedRules count] > 1) {
		if (error != NULL) {
			*error = [self failure:@"rules %@ match, and at most one may (hit policy UNIQUE)",
				[[matchedRules valueForKey:@"ruleId"] componentsJoinedByString:@", "]];
		}
		return nil;
	}
	if (table.hitPolicy == WFHitPolicyFirst && [matchedRules count] > 1) {
		[matchedRules removeObjectsInRange:NSMakeRange(1, [matchedRules count] - 1)];
	}
	NSMutableArray *matched = [NSMutableArray array];
	for (WFDecisionRule *rule in matchedRules) {
		NSDictionary *outputs = [self outputsOf:rule table:table variables:variables error:error];
		if (outputs == nil) {
			return nil;
		}
		[matched addObject:outputs];
	}
	if (table.hitPolicy == WFHitPolicyAny) {
		for (NSDictionary *other in matched) {
			if (![other isEqual:[matched firstObject]]) {
				if (error != NULL) {
					*error = [self failure:@"rules %@ match with different outputs (hit policy ANY)",
						[[matchedRules valueForKey:@"ruleId"] componentsJoinedByString:@", "]];
				}
				return nil;
			}
		}
		if ([matched count] > 1) {
			[matched removeObjectsInRange:NSMakeRange(1, [matched count] - 1)];
		}
	}
	if (table.hitPolicy == WFHitPolicyCollect && table.aggregation != WFCollectAggregationNone) {
		return [self aggregate:table.aggregation of:matched output:[table.outputs firstObject] error:error];
	}
	if (table.hitPolicy == WFHitPolicyPriority || table.hitPolicy == WFHitPolicyOutputOrder) {
		[self sortByPriority:matched table:table];
		if (table.hitPolicy == WFHitPolicyPriority && [matched count] > 1) {
			[matched removeObjectsInRange:NSMakeRange(1, [matched count] - 1)];
		}
	}
	return [[WFDecisionResult alloc] initWithResultList:matched];
}

/* An output's priority: where its value is in the output's values, first
 * the highest; a value not among them after all that are. */
static NSUInteger
WFDmnRank(WFDecisionOutput *output, NSDictionary *result)
{
	id value = [result objectForKey:output.name ?: output.outputId];
	NSArray *values = output.outputValues;
	for (NSUInteger i = 0; i < [values count]; i++) {
		if ([WFFeelValuesEqual(value, [values objectAtIndex:i]) isEqual:@YES]) {
			return i;
		}
	}
	return [values count];
}

/* By the outputs' priorities, the first output's first: stable, so rules
 * of the same priority keep the table's order. */
- (void)sortByPriority:(NSMutableArray *)matched table:(WFDecisionTable *)table
{
	NSArray *sorted = [matched sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(id x, id y) {
		for (WFDecisionOutput *output in table.outputs) {
			NSUInteger a = WFDmnRank(output, x), b = WFDmnRank(output, y);
			if (a != b) {
				return a < b ? NSOrderedAscending : NSOrderedDescending;
			}
		}
		return NSOrderedSame;
	}];
	[matched setArray:sorted];
}

- (id)valueOfResult:(WFDecisionResult *)result
{
	NSArray *list = result.resultList;
	if (self.table == nil) {
		NSDictionary *only = [list firstObject];
		return [only count] == 1 ? [[only allValues] firstObject] : (only ?: (id)[NSNull null]);
	}
	NSMutableArray *values = [NSMutableArray array];
	for (NSDictionary *each in list) {
		[values addObject:[self.table.outputs count] == 1 ? ([[each allValues] firstObject] ?: [NSNull null]) : each];
	}
	WFHitPolicy policy = self.table.hitPolicy;
	BOOL single = policy == WFHitPolicyUnique || policy == WFHitPolicyFirst || policy == WFHitPolicyAny
		|| policy == WFHitPolicyPriority
		|| (policy == WFHitPolicyCollect && self.table.aggregation != WFCollectAggregationNone);
	if (single) {
		return [values firstObject] ?: [NSNull null];
	}
	return values;
}

/* A matching rule's outputs by name; an empty output entry gives none. */
- (NSDictionary *)outputsOf:(WFDecisionRule *)rule
                      table:(WFDecisionTable *)table
                  variables:(NSDictionary *)variables
                      error:(NSError **)error
{
	NSMutableDictionary *outputs = [NSMutableDictionary dictionary];
	for (NSUInteger i = 0; i < [table.outputs count]; i++) {
		id entry = [rule.outputEntries objectAtIndex:i];
		if (entry == [NSNull null]) {
			continue;
		}
		WFDecisionOutput *output = [table.outputs objectAtIndex:i];
		NSString *name = output.name ?: output.outputId;
		id value = WFDmnCoerce([entry valueWithVariables:variables], output.typeRef,
			[NSString stringWithFormat:@"decision %@: rule %@ output %@", self.key, rule.ruleId, name], error);
		if (value == nil) {
			return nil;
		}
		[outputs setObject:value forKey:name];
	}
	return outputs;
}

/* A COLLECT table's single output over the matching rules, as one value:
 * nothing when no rule gave one, except a count, which is then 0. */
- (WFDecisionResult *)aggregate:(WFCollectAggregation)aggregation
                             of:(NSArray *)matched
                         output:(WFDecisionOutput *)output
                          error:(NSError **)error
{
	NSString *name = output.name ?: output.outputId;
	NSMutableArray *values = [NSMutableArray array];
	for (NSDictionary *result in matched) {
		id value = [result objectForKey:name];
		if (value != nil && value != [NSNull null]) {
			[values addObject:value];
		}
	}
	if (aggregation == WFCollectAggregationCount) {
		return [[WFDecisionResult alloc] initWithResultList:@[
			@{ name: [NSNumber numberWithUnsignedInteger:[values count]] } ]];
	}
	if ([values count] == 0) {
		return [[WFDecisionResult alloc] initWithResultList:@[]];
	}
	NSString *function = aggregation == WFCollectAggregationSum ? @"sum"
		: aggregation == WFCollectAggregationMin ? @"min" : @"max";
	id value = [[WFFeelExpression expressionWithString:[function stringByAppendingString:@"(values)"] error:NULL]
		valueWithVariables:@{ @"values": values }];
	if (value == [NSNull null]) {
		if (error != NULL) {
			*error = [self failure:@"%@ of %@ is not defined: %@", function, name, values];
		}
		return nil;
	}
	value = WFDmnCoerce(value, output.typeRef, [NSString stringWithFormat:@"decision %@: %@", self.key, name], error);
	return value != nil ? [[WFDecisionResult alloc] initWithResultList:@[ @{ name: value } ]] : nil;
}

@end

#pragma mark - Reader

@implementation WFDmnReadContext
@end

@implementation WFDmnReader

+ (NSArray<WFDecisionDefinition *> *)decisionsFromXMLString:(NSString *)xml error:(NSError **)error
{
	return [self decisionsFromData:[xml dataUsingEncoding:NSUTF8StringEncoding] error:error];
}

+ (NSArray<NSXMLElement *> *)children:(NSXMLElement *)element context:(WFDmnReadContext *)context
{
	NSMutableArray *found = [NSMutableArray array];
	for (NSXMLNode *child in [element children]) {
		if ([child kind] == NSXMLElementKind && [[child URI] isEqualToString:context.namespace]) {
			[found addObject:child];
		}
	}
	return found;
}

+ (NSXMLElement *)child:(NSXMLElement *)element named:(NSString *)name context:(WFDmnReadContext *)context
{
	for (NSXMLElement *child in [self children:element context:context]) {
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

+ (NSString *)camunda:(NSString *)name of:(NSXMLElement *)element
{
	return [[element attributeForLocalName:name URI:WFCamundaDmnNamespace] stringValue];
}

+ (id)fail:(WFDmnReadContext *)context message:(NSString *)format, ...
{
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	if (context.error == nil) {
		context.error = WFDmnError(WFErrorInvalidDmn, @"%@", message);
	}
	return nil;
}

/* An element's <text>, trimmed; nil for none or empty. */
+ (NSString *)textOf:(NSXMLElement *)element context:(WFDmnReadContext *)context
{
	NSString *text = [[[self child:element named:@"text" context:context] stringValue]
		stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	return [text length] > 0 ? text : nil;
}

/* The language an element's expression is in: FEEL, whatever its
 * version's URI, unless the element or the document says otherwise. */
+ (BOOL)isFeel:(NSXMLElement *)element context:(WFDmnReadContext *)context
{
	NSString *language = [self attr:@"expressionLanguage" of:element] ?: context.expressionLanguage;
	return language == nil || [[language lowercaseString] rangeOfString:@"feel"].location != NSNotFound;
}

/* An expression: `${...}` as Camunda 7's subset, `=...` or anything else
 * as FEEL. unaryTests reads an input entry. */
+ (WFFeelExpression *)expression:(NSString *)text
                              of:(NSXMLElement *)element
                            what:(NSString *)what
                      unaryTests:(BOOL)unaryTests
                         context:(WFDmnReadContext *)context
{
	NSError *parseError = nil;
	WFFeelExpression *expression = nil;
	if (([text hasPrefix:@"${"] || [text hasPrefix:@"#{"]) && [text hasSuffix:@"}"]) {
		expression = [WFFeelExpression expressionWithCamunda7String:
			[text substringWithRange:NSMakeRange(2, [text length] - 3)] error:&parseError];
	} else if (![self isFeel:element context:context]) {
		return [self fail:context message:@"%@: expression language %@ is not supported; use FEEL",
			what, [self attr:@"expressionLanguage" of:element] ?: context.expressionLanguage];
	} else if (unaryTests) {
		expression = [WFFeelExpression unaryTestsWithString:text knownNames:context.knownNames error:&parseError];
	} else {
		expression = [WFFeelExpression expressionWithString:[text hasPrefix:@"="] ? [text substringFromIndex:1] : text
		                                         knownNames:context.knownNames
		                                              error:&parseError];
	}
	if (expression == nil) {
		return [self fail:context message:@"%@: %@", what, [parseError localizedDescription]];
	}
	return expression;
}

+ (NSArray<WFDecisionDefinition *> *)decisionsFromData:(NSData *)data error:(NSError **)error
{
	NSError *xmlError = nil;
	NSXMLDocument *document = data == nil ? nil
		: [[NSXMLDocument alloc] initWithData:data options:0 error:&xmlError];
	NSXMLElement *root = [document rootElement];
	WFDmnReadContext *context = [[WFDmnReadContext alloc] init];
	for (NSUInteger i = 0; i < sizeof(WFDmnNamespaces) / sizeof(WFDmnNamespaces[0]); i++) {
		if ([[root URI] isEqualToString:WFDmnNamespaces[i]]) {
			context.namespace = WFDmnNamespaces[i];
		}
	}
	if (root == nil || context.namespace == nil || ![[root localName] isEqualToString:@"definitions"]) {
		if (error != NULL) {
			*error = root == nil && xmlError != nil ? xmlError
				: WFDmnError(WFErrorInvalidDmn, @"not a DMN 1.1, 1.2 or 1.3 document: the root is %@",
					[root name] ?: @"missing");
		}
		return nil;
	}
	context.expressionLanguage = [self attr:@"expressionLanguage" of:root];
	context.knownNames = [self namesIn:root];

	NSMutableArray *decisions = [NSMutableArray array];
	NSMutableDictionary *byKey = [NSMutableDictionary dictionary];
	NSMutableDictionary *requirements = [NSMutableDictionary dictionary];
	NSMutableDictionary *knowledgeRequirements = [NSMutableDictionary dictionary];
	NSMutableDictionary *knowledgeById = [NSMutableDictionary dictionary];
	NSMutableDictionary *inputDataNames = [NSMutableDictionary dictionary];
	for (NSXMLElement *element in [self children:root context:context]) {
		NSString *name = [element localName];
		if ([name isEqualToString:@"inputData"] && [self attr:@"id" of:element] != nil) {
			[inputDataNames setObject:[self attr:@"name" of:[self child:element named:@"variable" context:context]]
				?: [self attr:@"name" of:element] ?: [self attr:@"id" of:element] forKey:[self attr:@"id" of:element]];
			continue;
		}
		if ([name isEqualToString:@"businessKnowledgeModel"] || [name isEqualToString:@"decisionService"]) {
			WFDmnKnowledge *knowledge = [self knowledge:element context:context];
			if (knowledge == nil) {
				break;
			}
			[knowledgeById setObject:knowledge forKey:knowledge.knowledgeId];
			continue;
		}
		if (![name isEqualToString:@"decision"]) {
			/* knowledgeSource, textAnnotation, association, ... */
			continue;
		}
		NSMutableArray *required = [NSMutableArray array];
		WFDecisionDefinition *decision = [self decision:element required:required context:context];
		if (decision == nil) {
			break;
		}
		if ([byKey objectForKey:decision.key] != nil) {
			[self fail:context message:@"decision %@ is defined twice", decision.key];
			break;
		}
		[decisions addObject:decision];
		[byKey setObject:decision forKey:decision.key];
		[requirements setObject:required forKey:decision.key];
		[knowledgeRequirements setObject:[self knowledgeIdsOf:element context:context] forKey:decision.key];
	}
	if (context.error == nil) {
		[self resolveKnowledge:knowledgeById decisions:byKey inputData:inputDataNames context:context];
	}
	for (WFDecisionDefinition *decision in decisions) {
		NSMutableArray *knowledge = [NSMutableArray array];
		for (NSString *knowledgeId in [knowledgeRequirements objectForKey:decision.key]) {
			WFDmnKnowledge *found = [knowledgeById objectForKey:knowledgeId];
			if (found == nil && context.error == nil) {
				[self fail:context message:@"decision %@ requires knowledge %@, which the file does not define",
					decision.key, knowledgeId];
			}
			if (found != nil) {
				[knowledge addObject:found];
			}
		}
		decision.requiredKnowledge = knowledge;
	}
	/* A decision service is a decision of its own too, by its id. */
	for (WFDmnKnowledge *knowledge in [knowledgeById allValues]) {
		if (knowledge.isService && context.error == nil) {
			if ([byKey objectForKey:knowledge.knowledgeId] != nil) {
				[self fail:context message:@"decision %@ is defined twice", knowledge.knowledgeId];
				break;
			}
			WFDecisionDefinition *service = [[WFDecisionDefinition alloc] initEmpty];
			service.key = knowledge.knowledgeId;
			service.name = knowledge.variableName;
			service.variableName = knowledge.variableName;
			service.service = knowledge;
			service.requiredDecisionKeys = @[];
			[decisions addObject:service];
		}
	}
	for (WFDecisionDefinition *decision in decisions) {
		if (context.error != nil) {
			break;
		}
		NSMutableArray *required = [NSMutableArray array];
		for (NSString *key in [requirements objectForKey:decision.key]) {
			WFDecisionDefinition *other = [byKey objectForKey:key];
			if (other == nil) {
				[self fail:context message:@"decision %@ requires %@, which the file does not define",
					decision.key, key];
				break;
			}
			[required addObject:other];
		}
		decision.requiredDecisionKeys = [requirements objectForKey:decision.key];
		decision.requiredDecisions = required;
	}
	for (WFDecisionDefinition *decision in decisions) {
		if (context.error == nil && [self requires:decision itself:decision seen:[NSMutableSet set]]) {
			[self fail:context message:@"decision %@ requires itself", decision.key];
		}
	}
	if (context.error == nil && [decisions count] == 0) {
		[self fail:context message:@"the DMN document defines no decision"];
	}
	if (context.error != nil) {
		if (error != NULL) {
			*error = context.error;
		}
		return nil;
	}
	return decisions;
}

+ (NSString *)idOfHref:(NSString *)href
{
	NSRange hash = [href rangeOfString:@"#" options:NSBackwardsSearch];
	return hash.location != NSNotFound ? [href substringFromIndex:NSMaxRange(hash)] : href;
}

/* Every name the file gives a variable, a parameter, an entry, a column or
 * an iterator. */
+ (NSArray<NSString *> *)namesIn:(NSXMLElement *)root
{
	NSMutableSet *names = [NSMutableSet set];
	NSMutableArray *pending = [NSMutableArray arrayWithObject:root];
	NSSet *named = [NSSet setWithObjects:@"variable", @"formalParameter", @"parameter", @"column", @"inputData",
		@"decision", @"businessKnowledgeModel", @"decisionService", nil];
	while ([pending count] > 0) {
		NSXMLElement *element = [pending lastObject];
		[pending removeLastObject];
		NSString *name = [element localName];
		if ([named containsObject:name] && [self attr:@"name" of:element] != nil) {
			[names addObject:[self attr:@"name" of:element]];
		}
		if ([self attr:@"iteratorVariable" of:element] != nil) {
			[names addObject:[self attr:@"iteratorVariable" of:element]];
		}
		for (NSXMLNode *child in [element children]) {
			if ([child kind] == NSXMLElementKind) {
				[pending addObject:child];
			}
		}
	}
	return [names allObjects];
}

+ (NSArray<NSString *> *)knowledgeIdsOf:(NSXMLElement *)element context:(WFDmnReadContext *)context
{
	NSMutableArray *ids = [NSMutableArray array];
	for (NSXMLElement *child in [self children:element context:context]) {
		if ([[child localName] isEqualToString:@"knowledgeRequirement"]) {
			NSString *href = [self attr:@"href" of:[self child:child named:@"requiredKnowledge" context:context]];
			if (href != nil) {
				[ids addObject:[self idOfHref:href]];
			}
		}
	}
	return ids;
}

/* Each knowledge model's requirements, and each decision service's
 * decisions and parameters: its input data's names, then its input
 * decisions' variables. */
+ (void)resolveKnowledge:(NSDictionary *)knowledgeById
               decisions:(NSDictionary *)decisionsByKey
               inputData:(NSDictionary *)inputDataNames
                 context:(WFDmnReadContext *)context
{
	for (WFDmnKnowledge *knowledge in [knowledgeById allValues]) {
		NSMutableArray *required = [NSMutableArray array];
		for (NSString *knowledgeId in knowledge.requiredKnowledgeIds) {
			WFDmnKnowledge *found = [knowledgeById objectForKey:knowledgeId];
			if (found == nil) {
				[self fail:context message:@"%@ requires knowledge %@, which the file does not define",
					knowledge.knowledgeId, knowledgeId];
				return;
			}
			[required addObject:found];
		}
		knowledge.requiredKnowledge = required;
		if (!knowledge.isService) {
			continue;
		}
		NSMutableArray *outputs = [NSMutableArray array];
		NSMutableArray *inputs = [NSMutableArray array];
		NSMutableArray *parameters = [NSMutableArray array];
		for (NSString *dataId in knowledge.inputDataIds) {
			NSString *name = [inputDataNames objectForKey:dataId];
			if (name == nil) {
				[self fail:context message:@"decision service %@: input data %@ is not in the file",
					knowledge.knowledgeId, dataId];
				return;
			}
			[parameters addObject:name];
		}
		for (NSArray *pair in @[ @[ knowledge.outputDecisionIds, outputs ], @[ knowledge.inputDecisionIds, inputs ] ]) {
			for (NSString *decisionId in [pair objectAtIndex:0]) {
				WFDecisionDefinition *decision = [decisionsByKey objectForKey:decisionId];
				if (decision == nil) {
					[self fail:context message:@"decision service %@: decision %@ is not in the file",
						knowledge.knowledgeId, decisionId];
					return;
				}
				[[pair objectAtIndex:1] addObject:decision];
			}
		}
		for (WFDecisionDefinition *input in inputs) {
			[parameters addObject:input.variableName];
		}
		knowledge.outputDecisions = outputs;
		knowledge.inputDecisions = inputs;
		knowledge.parameters = parameters;
	}
}

+ (BOOL)requires:(WFDecisionDefinition *)decision itself:(WFDecisionDefinition *)start seen:(NSMutableSet *)seen
{
	for (WFDecisionDefinition *required in decision.requiredDecisions) {
		if (required == start) {
			return YES;
		}
		if (![seen containsObject:required.key]) {
			[seen addObject:required.key];
			if ([self requires:required itself:start seen:seen]) {
				return YES;
			}
		}
	}
	return NO;
}

+ (WFDecisionDefinition *)decision:(NSXMLElement *)element
                          required:(NSMutableArray *)required
                           context:(WFDmnReadContext *)context
{
	NSString *key = [self attr:@"id" of:element];
	if ([key length] == 0) {
		return [self fail:context message:@"a decision has no id"];
	}
	WFDecisionDefinition *decision = [[WFDecisionDefinition alloc] initEmpty];
	decision.key = key;
	decision.name = [self attr:@"name" of:element] ?: key;
	decision.versionTag = [self camunda:@"versionTag" of:element];
	NSXMLElement *variableElement = [self child:element named:@"variable" context:context];
	decision.variableName = [self attr:@"name" of:variableElement] ?: decision.name;
	for (NSXMLElement *child in [self children:element context:context]) {
		NSString *name = [child localName];
		if ([name isEqualToString:@"informationRequirement"]) {
			NSXMLElement *requiredDecision = [self child:child named:@"requiredDecision" context:context];
			NSString *href = [self attr:@"href" of:requiredDecision];
			if (href != nil) {
				[required addObject:[href hasPrefix:@"#"] ? [href substringFromIndex:1] : href];
			}
		} else if ([name isEqualToString:@"decisionTable"]) {
			decision.table = [self table:child decision:key context:context];
			if (decision.table == nil) {
				return nil;
			}
		} else if ([name isEqualToString:@"literalExpression"]) {
			NSXMLElement *variable = [self child:element named:@"variable" context:context];
			NSString *text = [self textOf:child context:context];
			if (text == nil) {
				return [self fail:context message:@"decision %@: the literal expression is empty", key];
			}
			decision.literalExpression = [self expression:text of:child
			                                         what:[NSString stringWithFormat:@"decision %@", key]
			                                   unaryTests:NO context:context];
			decision.literalVariable = [self attr:@"name" of:variable] ?: key;
			decision.literalTypeRef = [self attr:@"typeRef" of:variable] ?: [self attr:@"typeRef" of:child];
			if (decision.literalExpression == nil) {
				return nil;
			}
		} else if ([self isBoxed:child]) {
			decision.boxed = [self boxed:child what:[NSString stringWithFormat:@"decision %@", key] context:context];
			decision.boxedTypeRef = [self attr:@"typeRef" of:variableElement] ?: [self attr:@"typeRef" of:child];
			if (decision.boxed == nil) {
				return nil;
			}
		}
	}
	if (decision.table == nil && decision.literalExpression == nil && decision.boxed == nil) {
		return [self fail:context message:@"decision %@ has no decision logic", key];
	}
	return decision;
}

+ (WFDecisionTable *)table:(NSXMLElement *)element decision:(NSString *)key context:(WFDmnReadContext *)context
{
	WFDecisionTable *table = [[WFDecisionTable alloc] init];
	NSDictionary *policies = @{ @"UNIQUE": @(WFHitPolicyUnique), @"FIRST": @(WFHitPolicyFirst),
		@"ANY": @(WFHitPolicyAny), @"RULE ORDER": @(WFHitPolicyRuleOrder), @"COLLECT": @(WFHitPolicyCollect),
		@"PRIORITY": @(WFHitPolicyPriority), @"OUTPUT ORDER": @(WFHitPolicyOutputOrder) };
	NSString *policy = [self attr:@"hitPolicy" of:element] ?: @"UNIQUE";
	if ([policies objectForKey:policy] == nil) {
		return [self fail:context message:@"decision %@: hit policy %@ is not supported", key, policy];
	}
	table.hitPolicy = (WFHitPolicy)[[policies objectForKey:policy] integerValue];
	NSString *aggregation = [self attr:@"aggregation" of:element];
	if (aggregation != nil) {
		NSDictionary *aggregations = @{ @"SUM": @(WFCollectAggregationSum), @"MIN": @(WFCollectAggregationMin),
			@"MAX": @(WFCollectAggregationMax), @"COUNT": @(WFCollectAggregationCount) };
		if (table.hitPolicy != WFHitPolicyCollect || [aggregations objectForKey:aggregation] == nil) {
			return [self fail:context message:@"decision %@: aggregation %@ is only SUM, MIN, MAX or COUNT, with COLLECT",
				key, aggregation];
		}
		table.aggregation = (WFCollectAggregation)[[aggregations objectForKey:aggregation] integerValue];
	}
	NSMutableArray *inputs = [NSMutableArray array];
	NSMutableArray *outputs = [NSMutableArray array];
	NSMutableArray *rules = [NSMutableArray array];
	for (NSXMLElement *child in [self children:element context:context]) {
		NSString *name = [child localName];
		NSString *childId = [self attr:@"id" of:child] ?: [NSString stringWithFormat:@"%@_%lu", name,
			(unsigned long)([inputs count] + [outputs count] + [rules count])];
		if ([name isEqualToString:@"input"]) {
			WFDecisionInput *input = [[WFDecisionInput alloc] init];
			input.inputId = childId;
			input.label = [self attr:@"label" of:child];
			input.inputVariable = [self camunda:@"inputVariable" of:child] ?: @"cellInput";
			NSXMLElement *inputExpression = [self child:child named:@"inputExpression" context:context];
			input.typeRef = [self attr:@"typeRef" of:inputExpression];
			NSString *text = [self textOf:inputExpression context:context];
			if (text == nil) {
				return [self fail:context message:@"decision %@: input %@ has no expression", key, childId];
			}
			input.expression = [self expression:text of:inputExpression
			                               what:[NSString stringWithFormat:@"decision %@: input %@", key, childId]
			                         unaryTests:NO context:context];
			if (input.expression == nil) {
				return nil;
			}
			[inputs addObject:input];
		} else if ([name isEqualToString:@"output"]) {
			WFDecisionOutput *output = [[WFDecisionOutput alloc] init];
			output.outputId = childId;
			output.name = [self attr:@"name" of:child];
			output.label = [self attr:@"label" of:child];
			output.typeRef = [self attr:@"typeRef" of:child];
			NSString *values = [self textOf:[self child:child named:@"outputValues" context:context] context:context];
			if (values != nil) {
				/* "high","medium","low": the values, highest priority first. */
				WFFeelExpression *list = [WFFeelExpression expressionWithString:
					[NSString stringWithFormat:@"[%@]", values] error:NULL];
				id parsed = [list valueWithVariables:@{}];
				if (![parsed isKindOfClass:[NSArray class]]) {
					return [self fail:context message:@"decision %@: output %@'s values are not a list of values: %@",
						key, childId, values];
				}
				output.outputValues = parsed;
			}
			[outputs addObject:output];
		} else if ([name isEqualToString:@"rule"]) {
			WFDecisionRule *rule = [self rule:child id:childId decision:key context:context];
			if (rule == nil) {
				return nil;
			}
			[rules addObject:rule];
		}
	}
	if ([outputs count] == 0) {
		return [self fail:context message:@"decision %@: the decision table has no output", key];
	}
	if ([outputs count] > 1) {
		for (WFDecisionOutput *output in outputs) {
			if ([output.name length] == 0) {
				return [self fail:context message:@"decision %@: output %@ needs a name, as the table has several",
					key, output.outputId];
			}
		}
	}
	if (table.hitPolicy == WFHitPolicyPriority || table.hitPolicy == WFHitPolicyOutputOrder) {
		BOOL ranked = NO;
		for (WFDecisionOutput *output in outputs) {
			ranked = ranked || output.outputValues != nil;
		}
		if (!ranked) {
			return [self fail:context message:@"decision %@: hit policy %@ needs an output's values to rank by",
				key, policy];
		}
	}
	if (table.aggregation != WFCollectAggregationNone && [outputs count] != 1) {
		return [self fail:context message:@"decision %@: an aggregation needs exactly one output", key];
	}
	for (WFDecisionRule *rule in rules) {
		if ([rule.inputEntries count] != [inputs count] || [rule.outputEntries count] != [outputs count]) {
			return [self fail:context message:@"decision %@: rule %@ has %lu input and %lu output entries, not %lu and %lu",
				key, rule.ruleId, (unsigned long)[rule.inputEntries count], (unsigned long)[rule.outputEntries count],
				(unsigned long)[inputs count], (unsigned long)[outputs count]];
		}
	}
	table.inputs = inputs;
	table.outputs = outputs;
	table.rules = rules;
	return table;
}

+ (WFDecisionRule *)rule:(NSXMLElement *)element
                      id:(NSString *)ruleId
                decision:(NSString *)key
                 context:(WFDmnReadContext *)context
{
	WFDecisionRule *rule = [[WFDecisionRule alloc] init];
	rule.ruleId = ruleId;
	NSMutableArray *inputEntries = [NSMutableArray array];
	NSMutableArray *outputEntries = [NSMutableArray array];
	for (NSXMLElement *child in [self children:element context:context]) {
		NSString *name = [child localName];
		BOOL input = [name isEqualToString:@"inputEntry"];
		if (!input && ![name isEqualToString:@"outputEntry"]) {
			/* description, annotationEntry */
			continue;
		}
		NSString *text = [self textOf:child context:context];
		NSMutableArray *entries = input ? inputEntries : outputEntries;
		if (text == nil || (input && [text isEqualToString:@"-"])) {
			[entries addObject:[NSNull null]];
			continue;
		}
		WFFeelExpression *expression = [self expression:text of:child
		                                           what:[NSString stringWithFormat:@"decision %@: rule %@", key, ruleId]
		                                     unaryTests:input context:context];
		if (expression == nil) {
			return nil;
		}
		[entries addObject:expression];
	}
	rule.inputEntries = inputEntries;
	rule.outputEntries = outputEntries;
	return rule;
}

@end
