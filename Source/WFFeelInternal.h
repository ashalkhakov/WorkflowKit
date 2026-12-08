/*
 * The FEEL engine's parts, internal to the library: a lexer that turns the
 * text into tokens, a recursive descent parser with one method per
 * precedence level (DMN 1.3, section 10.3.1), the tree it builds, and an
 * evaluator that walks the tree. WFFeelExpression, in WFFeel.h, is the way
 * in from the rest of the engine.
 *
 * Every node describes itself as canonical FEEL, with parentheses only
 * where precedence needs them, so parsing what a node describes gives the
 * same tree back.
 */
#import "WFFeel.h"

typedef NS_ENUM(NSInteger, WFFeelTokenKind) {
	WFFeelTokenEnd = 0,
	WFFeelTokenName,        /* amount, if, and, string -- keywords are names */
	WFFeelTokenNumber,      /* 12, 1.5, .5 (text as written) */
	WFFeelTokenString,      /* "text" (text unescaped) */
	WFFeelTokenLParen,
	WFFeelTokenRParen,
	WFFeelTokenLBracket,
	WFFeelTokenRBracket,
	WFFeelTokenLBrace,
	WFFeelTokenRBrace,
	WFFeelTokenComma,
	WFFeelTokenDot,
	WFFeelTokenDotDot,
	WFFeelTokenColon,
	WFFeelTokenPlus,
	WFFeelTokenMinus,
	WFFeelTokenStar,
	WFFeelTokenStarStar,
	WFFeelTokenSlash,
	WFFeelTokenEqual,       /* =, and == in Camunda 7 */
	WFFeelTokenNotEqual,
	WFFeelTokenLess,
	WFFeelTokenLessOrEqual,
	WFFeelTokenGreater,
	WFFeelTokenGreaterOrEqual,
	WFFeelTokenAndAnd,      /* Camunda 7 only */
	WFFeelTokenOrOr,        /* Camunda 7 only */
	WFFeelTokenBang,        /* Camunda 7 only */
	WFFeelTokenAt,          /* @, before a temporal literal's string */
	WFFeelTokenInvalid      /* a character that begins no token */
};

@interface WFFeelToken : NSObject
@property (nonatomic) WFFeelTokenKind kind;
@property (nonatomic, copy) NSString *text;
/* In the source, for errors. */
@property (nonatomic) NSRange range;
@end

@interface WFFeelLexer : NSObject
/* camunda7: the `${...}` syntax, whose strings may be single-quoted and
 * whose operators include == && || and !. */
- (instancetype)initWithString:(NSString *)string camunda7:(BOOL)camunda7;
/* Every token, the end token last. */
- (NSArray<WFFeelToken *> *)tokens;
@end

typedef NS_ENUM(NSInteger, WFFeelNodeKind) {
	WFFeelNodeLiteral,      /* value: NSNull, a boolean NSNumber, an NSDecimalNumber, an NSString */
	WFFeelNodeName,         /* name */
	WFFeelNodePath,         /* name, of children[0] */
	WFFeelNodeFilter,       /* children[0][children[1]] */
	WFFeelNodeCall,         /* name (a built-in); children the arguments */
	WFFeelNodeNegate,       /* -children[0] */
	WFFeelNodeBinary,       /* op; children[0] op children[1] */
	WFFeelNodeBetween,      /* children[0] between children[1] and children[2] */
	WFFeelNodeIn,           /* children[0] in the tests children[1...] */
	WFFeelNodeUnaryTest,    /* op (a comparison) and children[0]: < 10; op Equal: a value to match */
	WFFeelNodeList,         /* children */
	WFFeelNodeRange,        /* children[0]..children[1]; startIncluded, endIncluded */
	WFFeelNodeContext,      /* names the keys, children their values */
	WFFeelNodeIf,           /* if children[0] then children[1] else children[2] */
	WFFeelNodeFor,          /* for names[i] in children[i] ... return children.lastObject */
	WFFeelNodeSome,         /* some names[i] in children[i] ... satisfies children.lastObject */
	WFFeelNodeEvery,        /* every ... likewise */
	WFFeelNodeFunction,     /* function(names...) children[0] */
	WFFeelNodeInvoke,       /* children[0](children[1...]); names the arguments' when named */
	WFFeelNodeInstanceOf    /* children[0] instance of name (a type) */
};

typedef NS_ENUM(NSInteger, WFFeelOperator) {
	WFFeelOperatorNone = 0,
	WFFeelOperatorOr,
	WFFeelOperatorAnd,
	WFFeelOperatorEqual,
	WFFeelOperatorNotEqual,
	WFFeelOperatorLess,
	WFFeelOperatorLessOrEqual,
	WFFeelOperatorGreater,
	WFFeelOperatorGreaterOrEqual,
	WFFeelOperatorAdd,
	WFFeelOperatorSubtract,
	WFFeelOperatorMultiply,
	WFFeelOperatorDivide,
	WFFeelOperatorModulo,   /* modulo(a, b); FEEL has no operator for it */
	WFFeelOperatorPower
};

@interface WFFeelNode : NSObject
@property (nonatomic) WFFeelNodeKind kind;
@property (nonatomic) WFFeelOperator op;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) id value;
@property (nonatomic, copy) NSArray<WFFeelNode *> *children;
/* An iteration's variables, a context's keys, a function's parameters, a
 * call's argument names when they are named (nil when positional). */
@property (nonatomic, copy) NSArray<NSString *> *names;
@property (nonatomic) BOOL startIncluded;
@property (nonatomic) BOOL endIncluded;
+ (instancetype)node:(WFFeelNodeKind)kind;
+ (instancetype)literal:(id)value;
+ (instancetype)binary:(WFFeelOperator)op left:(WFFeelNode *)left right:(WFFeelNode *)right;
/* How tightly it binds, for printing: 1, the textual forms, to 9, a
 * primary. */
- (NSInteger)precedence;
/* The node as canonical FEEL. */
- (NSString *)description;
@end

/* In a parse error: what was expected and found, without where -- for an
 * editor, which shows where itself. */
#define WFFeelExpectedKey @"WFFeelExpected"

/* Parses FEEL, or the Camunda 7 subset: literals, names and paths,
 * + - * /, comparisons, && || ! and their word forms, parentheses. nil, with an
 * error saying where, for text that is neither. */
WFFeelNode *WFFeelParse(NSString *text, BOOL camunda7, NSError **error);
/* FEEL with names the caller knows, read as one name wherever they are
 * written -- names with spaces, with words FEEL reserves, or with
 * characters such as - and / (DMN's input data and decisions). Words
 * that follow each other are one name anyway (Customer Age). */
WFFeelNode *WFFeelParseWithNames(NSString *text, NSArray<NSString *> *knownNames, NSError **error);

/* A DMN input entry: the tests the input value, the variable named ?, is
 * checked against -- a comparison (< 10), a range ([1..10], (1..10]), a
 * value, several of them separated by commas, not(...) of them, or - for
 * any value at all -- as `? in (tests)`. */
WFFeelNode *WFFeelParseUnaryTests(NSString *text, NSError **error);
WFFeelNode *WFFeelParseUnaryTestsWithNames(NSString *text, NSArray<NSString *> *knownNames, NSError **error);

/* The node's value over the variables: FEEL's null is NSNull. Never nil. */
id WFFeelEvaluate(WFFeelNode *node, NSDictionary *variables);

/* Whether a built-in function of that name exists, and the multi-word
 * names among them, longest first. */
BOOL WFFeelIsBuiltin(NSString *name);
NSArray<NSString *> *WFFeelMultiWordBuiltins(void);

@interface WFFeelExpression (WFInternal)
- (WFFeelNode *)root;
+ (instancetype)expressionWithRoot:(WFFeelNode *)root;
/* The value as FEEL has it, not as the public API gives it out. */
- (id)feelValueWithVariables:(NSDictionary *)variables;
/* An input entry, as WFFeelParseUnaryTests reads it, or else a boolean
 * expression over the variables and the input variable: evaluated with
 * the input value under ?, it is true when the value passes. */
+ (instancetype)unaryTestsWithString:(NSString *)text error:(NSError **)error;
+ (instancetype)unaryTestsWithString:(NSString *)text knownNames:(NSArray<NSString *> *)names
                               error:(NSError **)error;
@end

/* A function value: one a FEEL function definition makes, a built-in's,
 * or DMN's business knowledge model. Called with its arguments in the
 * order of its parameters, each missing one null. */
@interface WFFeelFunctionValue : NSObject
@property (nonatomic, copy, readonly) NSArray<NSString *> *parameters;
+ (instancetype)functionWithParameters:(NSArray<NSString *> *)parameters
                                  body:(id (^)(NSArray *arguments))body;
- (id)applyTo:(NSArray *)arguments;
@end

/* Calls a function value: positional arguments, or named ones when names
 * is not nil. Null when the value is not a function, or the arguments do
 * not fit its parameters. */
id WFFeelApply(id function, NSArray *arguments, NSArray<NSString *> *names);

/* A range's value: [1..10], (0..1], x between a and b. */
@interface WFFeelRange : NSObject
@property (nonatomic, strong) id start;
@property (nonatomic, strong) id end;
@property (nonatomic) BOOL startIncluded;
@property (nonatomic) BOOL endIncluded;
@end

/* A date without a time. */
@interface WFFeelDateValue : NSObject
@property (nonatomic, readonly) NSInteger year;
@property (nonatomic, readonly) NSInteger month;
@property (nonatomic, readonly) NSInteger day;
/* nil for a day the calendar does not have. */
+ (instancetype)year:(NSInteger)year month:(NSInteger)month day:(NSInteger)day;
/* The date of that instant, in UTC. */
+ (instancetype)dateOf:(NSDate *)date;
- (NSDate *)startOfDay;
@end

/* A years-and-months duration (in months) or a days-and-time one (in
 * seconds); FEEL keeps the two apart. */
@interface WFFeelDuration : NSObject
@property (nonatomic, readonly) BOOL yearsAndMonths;
@property (nonatomic, readonly) long long months;
@property (nonatomic, readonly) double seconds;
+ (instancetype)months:(long long)months;
+ (instancetype)seconds:(double)seconds;
@end

/* A time of day without a date: seconds since midnight, with the offset
 * from UTC or the time zone it was written with, if any. Without either
 * it is taken as UTC where it meets one that has. */
@interface WFFeelTimeValue : NSObject
@property (nonatomic, readonly) double seconds;
/* Seconds east of UTC, nil when the time has none. For a time zone, its
 * offset now. */
@property (nonatomic, readonly) NSNumber *offset;
/* Europe/Paris, nil when the time has none. */
@property (nonatomic, readonly) NSString *zoneName;
/* nil for a time of day there is not. */
+ (instancetype)seconds:(double)seconds offset:(NSNumber *)offset zoneName:(NSString *)zoneName;
/* Its seconds since midnight in UTC, maybe out of 0..86400. */
- (double)utcSeconds;
@end

/* A date and time written with an offset or a time zone, which its
 * properties and text keep: one written with Z or neither is an NSDate,
 * in UTC. */
@interface WFFeelZonedDateTime : NSObject
@property (nonatomic, strong, readonly) NSDate *instant;
@property (nonatomic, strong, readonly) NSTimeZone *zone;
/* Europe/Paris; nil for a fixed offset. */
@property (nonatomic, copy, readonly) NSString *zoneName;
+ (instancetype)instant:(NSDate *)instant zone:(NSTimeZone *)zone zoneName:(NSString *)zoneName;
@end

/* An NSDate's or a zoned date and time's instant; nil for anything else. */
NSDate *WFFeelInstant(id value);
/* Whether the value is a date and time, zoned or not. */
BOOL WFFeelIsDateTime(id value);

/* ISO-8601 text as FEEL reads it: nil when it is not one. */
WFFeelDateValue *WFFeelParseDate(NSString *text);
/* The instant of a date and time: 2020-01-02T10:30:00, with Z, an offset
 * or @Europe/Paris. */
NSDate *WFFeelParseDateTime(NSString *text);
/* The same as FEEL's value: an NSDate, or a WFFeelZonedDateTime for one
 * with an offset other than Z or a time zone. */
id WFFeelParseDateTimeValue(NSString *text);
/* 10:30:00, with .fraction and Z, an offset or @Europe/Paris if there. */
WFFeelTimeValue *WFFeelParseTime(NSString *text);
/* The date and time of a date and a time of day. */
id WFFeelCombineDateTime(WFFeelDateValue *date, WFFeelTimeValue *time);
/* The time of day of a date and time, in its zone. */
WFFeelTimeValue *WFFeelTimeOf(id dateTime);
/* The date a date and time falls on, in its zone. */
WFFeelDateValue *WFFeelDateOfDateTime(id dateTime);
WFFeelDuration *WFFeelParseDuration(NSString *text);
/* A date and time, a date, or a duration. */
id WFFeelParseTemporal(NSString *text);
/* Its ISO-8601 text; nil for a value that is not temporal. */
NSString *WFFeelTemporalText(id value);
BOOL WFFeelIsTemporal(id value);
BOOL WFFeelTemporalOrder(id a, id b, NSComparisonResult *result);
/* nil when neither operand is temporal. */
id WFFeelTemporalArithmetic(WFFeelOperator op, id a, id b);
id WFFeelTemporalNegate(id value);
id WFFeelTemporalProperty(id value, NSString *name);
WFFeelDateValue *WFFeelToday(void);
/* A value as the public API gives it out. */
id WFFeelPublicValue(id value);

/* Between the evaluator and the built-in functions: positional
 * arguments, or named ones when names is not nil. */
id WFFeelCall(NSString *name, NSArray *arguments);
id WFFeelCallNamed(NSString *name, NSArray *arguments, NSArray<NSString *> *names);
/* Whether the value is of the FEEL type: number, string, boolean, date,
 * time, date and time, days and time duration, years and months duration,
 * list, context, range, function, Any, Null, or list<T>. */
BOOL WFFeelIsInstanceOf(id value, NSString *type);
/* Whether the text is a type instance of takes. */
BOOL WFFeelIsTypeName(NSString *type);
/* A comparison: a boolean NSNumber, or NSNull when the values do not
 * compare. */
id WFFeelCompareValues(WFFeelOperator op, id a, id b);
id WFFeelValuesEqual(id a, id b);
/* + - * / ** and modulo over numbers (and + over strings); NSNull
 * otherwise. */
id WFFeelArithmetic(WFFeelOperator op, id a, id b);
/* The decimal, or NSNull when it is not a number. */
id WFFeelNumberResult(NSDecimalNumber *number);

/* What a Camunda attribute's literal text is: a user, users or groups
 * separated by commas, a date, a number. */
typedef NS_ENUM(NSInteger, WFAttributeKind) {
	WFAttributeKindString = 0,
	WFAttributeKindList,
	WFAttributeKindDate,
	WFAttributeKindNumber
};

/* A Camunda attribute's value as an expression: ${...} or #{...} is the
 * Camunda 7 subset, =... FEEL, and anything else literal text of the
 * kind. nil, with an error, for text that is none of these. */
WFFeelExpression *WFAttributeExpression(NSString *text, WFAttributeKind kind, NSError **error);
/* The expression back as attribute text: a literal as its plain text, a
 * computed value as =FEEL. */
NSString *WFAttributeText(WFFeelExpression *expression, WFAttributeKind kind);

/* FEEL's view of a value. */
BOOL WFFeelIsNull(id value);
BOOL WFFeelIsBoolean(id value);
BOOL WFFeelIsNumber(id value);
/* A number as the decimal FEEL computes with. */
NSDecimalNumber *WFFeelDecimal(NSNumber *number);
/* A literal as FEEL writes it. */
NSString *WFFeelLiteralText(id value);
