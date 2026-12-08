#import "WFTestCase.h"

@interface WFFeelTests : WFTestCase
@end

@implementation WFFeelTests

- (WFFeelExpression *)parse:(NSString *)text
{
	NSError *error = nil;
	WFFeelExpression *expression = [WFFeelExpression expressionWithString:text error:&error];
	XCTAssertNotNil(expression, @"%@: %@", text, error);
	return expression;
}

/* The value of text over the variables is expected, both written in FEEL;
 * equal as FEEL's = has it, null only to null. */
- (void)check:(NSString *)text is:(NSString *)expected variables:(NSDictionary *)variables
{
	WFFeelExpression *expression = [self parse:text];
	if (expression == nil) {
		return;
	}
	id actual = [expression valueWithVariables:variables];
	id wanted = [[self parse:expected] valueWithVariables:@{}];
	WFFeelExpression *same = [self parse:@"actual = wanted"];
	id equal = [same valueWithVariables:@{ @"actual": actual, @"wanted": wanted }];
	XCTAssertEqualObjects(equal, @YES, @"%@ is %@, not %@", text, actual, expected);
}

- (void)check:(NSString *)text is:(NSString *)expected
{
	[self check:text is:expected variables:@{}];
}

- (void)testArithmeticIsDecimal
{
	[self check:@"1 + 2" is:@"3"];
	[self check:@"0.1 + 0.2" is:@"0.3"];
	XCTAssertEqualObjects([[[self parse:@"0.1 + 0.2"] valueWithVariables:@{}] description], @"0.3");
	[self check:@"10 / 4" is:@"2.5"];
	[self check:@"7 - 2 - 1" is:@"4"];
	[self check:@"2 * 3 + 4" is:@"10"];
	[self check:@"2 * (3 + 4)" is:@"14"];
	[self check:@"2 ** 10" is:@"1024"];
	[self check:@"2 ** -1" is:@"0.5"];
	[self check:@"-2 ** 2" is:@"-4"];
	[self check:@"(-2) ** 2" is:@"4"];
	[self check:@"amount * 2" is:@"42" variables:@{ @"amount": @21 }];
	[self check:@"rate * 3" is:@"0.3" variables:@{ @"rate": @0.1 }];
	[self check:@"\"a\" + \"b\"" is:@"\"ab\""];
	/* Errors are null. */
	[self check:@"1 / 0" is:@"null"];
	[self check:@"1 + \"a\"" is:@"null"];
	[self check:@"missing + 1" is:@"null"];
	[self check:@"-\"a\"" is:@"null"];
}

- (void)testComparisons
{
	[self check:@"1 < 2" is:@"true"];
	[self check:@"2 <= 2" is:@"true"];
	[self check:@"\"a\" < \"b\"" is:@"true"];
	[self check:@"amount > 1000" is:@"true" variables:@{ @"amount": @1500 }];
	[self check:@"1 = 1.0" is:@"true"];
	[self check:@"1 = \"1\"" is:@"null"];
	[self check:@"null = null" is:@"true"];
	[self check:@"missing = null" is:@"true"];
	[self check:@"1 != null" is:@"true"];
	[self check:@"1 < null" is:@"null"];
	[self check:@"true < false" is:@"null"];
	[self check:@"[1, 2] = [1, 2]" is:@"true"];
	[self check:@"[1, 2] = [2, 1]" is:@"false"];
	[self check:@"{a: 1} = {a: 1}" is:@"true"];
	NSDate *earlier = [NSDate dateWithTimeIntervalSince1970:0];
	[self check:@"a < b" is:@"true" variables:@{ @"a": earlier, @"b": [NSDate date] }];
}

- (void)testLogicHasThreeValues
{
	[self check:@"true and null" is:@"null"];
	[self check:@"false and null" is:@"false"];
	[self check:@"null and false" is:@"false"];
	[self check:@"true or null" is:@"true"];
	[self check:@"null or false" is:@"null"];
	[self check:@"true and 1" is:@"null"];
	[self check:@"not(true)" is:@"false"];
	[self check:@"not(1)" is:@"null"];
	[self check:@"a > 1 and b = \"x\"" is:@"true" variables:@{ @"a": @2, @"b": @"x" }];
}

- (void)testBetweenInAndRanges
{
	[self check:@"5 between 1 and 10" is:@"true"];
	[self check:@"11 between 1 and 10" is:@"false"];
	[self check:@"5 in [1..10]" is:@"true"];
	[self check:@"10 in [1..10)" is:@"false"];
	[self check:@"10 in [1..10[" is:@"false"];
	[self check:@"0 in (0..1]" is:@"false"];
	[self check:@"5 in (1..5)" is:@"false"];
	[self check:@"5 in ]1..5]" is:@"true"];
	[self check:@"3 in (1, 2, 3)" is:@"true"];
	[self check:@"3 in (< 2, > 2)" is:@"true"];
	[self check:@"3 in < 3" is:@"false"];
	[self check:@"\"b\" in [\"a\", \"b\"]" is:@"true"];
	[self check:@"\"c\" in [\"a\", \"b\"]" is:@"false"];
	[self check:@"x in [1..10]" is:@"null"];
}

- (void)testTextualForms
{
	[self check:@"if x > 1 then \"big\" else \"small\"" is:@"\"big\"" variables:@{ @"x": @2 }];
	[self check:@"if null then 1 else 2" is:@"2"];
	[self check:@"for i in [1, 2, 3] return i * 2" is:@"[2, 4, 6]"];
	[self check:@"for i in 1..3 return i" is:@"[1, 2, 3]"];
	[self check:@"for i in 3..1 return i" is:@"[3, 2, 1]"];
	[self check:@"for x in [1, 2], y in [10, 20] return x + y" is:@"[11, 21, 12, 22]"];
	[self check:@"some x in [1, 5] satisfies x > 4" is:@"true"];
	[self check:@"every x in [1, 5] satisfies x > 4" is:@"false"];
	[self check:@"every x in [] satisfies x > 4" is:@"true"];
}

- (void)testListsContextsPathsAndFilters
{
	[self check:@"[1, 2, 3][2]" is:@"2"];
	[self check:@"[1, 2, 3][-1]" is:@"3"];
	[self check:@"[1, 2, 3][5]" is:@"null"];
	[self check:@"[1, 2, 3, 4][item > 2]" is:@"[3, 4]"];
	[self check:@"{a: 1, b: a + 1}.b" is:@"2"];
	[self check:@"{\"first name\": \"Ann\"}.first" is:@"null"];
	[self check:@"[{a: 1}, {a: 2}].a" is:@"[1, 2]"];
	NSDictionary *order = @{
		@"customer": @{ @"address": @{ @"city": @"Almaty" } },
		@"lines": @[ @{ @"sku": @"a", @"amount": @5 }, @{ @"sku": @"b", @"amount": @50 } ]
	};
	[self check:@"customer.address.city" is:@"\"Almaty\"" variables:order];
	[self check:@"lines[amount > 10].sku" is:@"[\"b\"]" variables:order];
	[self check:@"sum(lines.amount)" is:@"55" variables:order];
	[self check:@"count(lines[amount > 100])" is:@"0" variables:order];
	[self check:@"customer.missing.city" is:@"null" variables:order];
}

- (void)testBuiltinFunctions
{
	[self check:@"string length(\"abc\")" is:@"3"];
	[self check:@"upper case(\"ab\")" is:@"\"AB\""];
	[self check:@"lower case(\"AB\")" is:@"\"ab\""];
	[self check:@"substring(\"hello\", 2, 3)" is:@"\"ell\""];
	[self check:@"substring(\"hello\", -2)" is:@"\"lo\""];
	[self check:@"substring before(\"a-b\", \"-\")" is:@"\"a\""];
	[self check:@"substring after(\"a-b\", \"-\")" is:@"\"b\""];
	[self check:@"contains(\"abc\", \"b\")" is:@"true"];
	[self check:@"starts with(\"abc\", \"ab\")" is:@"true"];
	[self check:@"ends with(\"abc\", \"ab\")" is:@"false"];
	[self check:@"string join([\"a\", \"b\"], \", \")" is:@"\"a, b\""];
	[self check:@"string(1.50)" is:@"\"1.5\""];
	[self check:@"number(\"1.5\") + 1" is:@"2.5"];
	[self check:@"number(\"x\")" is:@"null"];
	[self check:@"count([1, 2])" is:@"2"];
	[self check:@"sum([1, 2, 3])" is:@"6"];
	[self check:@"mean([1, 2, 3, 4])" is:@"2.5"];
	[self check:@"min(3, 1, 2)" is:@"1"];
	[self check:@"max([1, 3])" is:@"3"];
	[self check:@"product([2, 3])" is:@"6"];
	[self check:@"all([true, true])" is:@"true"];
	[self check:@"all([true, false, null])" is:@"false"];
	[self check:@"any([false, null])" is:@"null"];
	[self check:@"append([1], 2)" is:@"[1, 2]"];
	[self check:@"concatenate([1], [2, 3])" is:@"[1, 2, 3]"];
	[self check:@"list contains([1, 2], 2)" is:@"true"];
	[self check:@"index of([1, 2, 1], 1)" is:@"[1, 3]"];
	[self check:@"distinct values([1, 1, 2])" is:@"[1, 2]"];
	[self check:@"flatten([1, [2, [3]]])" is:@"[1, 2, 3]"];
	[self check:@"reverse([1, 2])" is:@"[2, 1]"];
	[self check:@"get value({a: 1}, \"a\")" is:@"1"];
	[self check:@"get value({a: 1}, \"b\")" is:@"null"];
	[self check:@"get value(m: {a: 1}, key: \"a\")" is:@"1"];
	[self check:@"get entries({b: 2, a: 1})" is:@"[{key: \"a\", value: 1}, {key: \"b\", value: 2}]"];
	[self check:@"context([{key: \"a\", value: 1}, {key: \"b\", value: 2}])" is:@"{a: 1, b: 2}"];
	[self check:@"context([{key: \"a\", value: 1}, {key: \"a\", value: 2}])" is:@"null"];
	[self check:@"context put({a: 1}, \"b\", 2)" is:@"{a: 1, b: 2}"];
	[self check:@"context put({a: 1, b: 2}, \"a\", 3)" is:@"{a: 3, b: 2}"];
	[self check:@"context put({a: {x: 1}}, [\"a\", \"y\"], 2)" is:@"{a: {x: 1, y: 2}}"];
	[self check:@"context put({a: 1}, [\"a\", \"y\"], 2)" is:@"null"];
	[self check:@"context merge([{a: 1}, {a: 2, b: 3}])" is:@"{a: 2, b: 3}"];
	[self check:@"sublist([1, 2, 3], 2)" is:@"[2, 3]"];
	[self check:@"floor(1.5)" is:@"1"];
	[self check:@"floor(-1.5)" is:@"-2"];
	[self check:@"ceiling(-1.5)" is:@"-1"];
	[self check:@"decimal(2.345, 2)" is:@"2.34"];
	[self check:@"abs(-3)" is:@"3"];
	[self check:@"modulo(-7, 3)" is:@"2"];
	[self check:@"modulo(7, -3)" is:@"-2"];
	[self check:@"odd(3)" is:@"true"];
	[self check:@"even(3)" is:@"false"];
	[self check:@"string length(1)" is:@"null"];
	XCTAssertTrue([[[self parse:@"now()"] valueWithVariables:@{}] isKindOfClass:[NSDate class]]);
}

- (void)testDatesAndDurations
{
	[self check:@"date(\"2024-02-28\") + duration(\"P1D\")" is:@"@\"2024-02-29\""];
	[self check:@"@\"2024-01-31\" + @\"P1M\"" is:@"@\"2024-02-29\""];
	[self check:@"@\"2024-03-01\" - @\"2024-02-01\"" is:@"@\"P29D\""];
	[self check:@"@\"2024-01-01T10:00:00Z\" + @\"PT90M\"" is:@"@\"2024-01-01T11:30:00Z\""];
	[self check:@"@\"2024-01-01T10:00:00+02:00\" = @\"2024-01-01T08:00:00Z\"" is:@"true"];
	[self check:@"@\"PT1H\" * 2" is:@"@\"PT2H\""];
	[self check:@"@\"P1D\" / @\"PT6H\"" is:@"4"];
	[self check:@"-@\"P1Y\"" is:@"@\"-P1Y\""];
	[self check:@"@\"P1Y\" + @\"P2M\"" is:@"@\"P1Y2M\""];
	[self check:@"@\"P1D\" > @\"PT23H\"" is:@"true"];
	/* The two kinds of duration, and dates and instants, do not mix. */
	[self check:@"@\"P1M\" > @\"P1D\"" is:@"null"];
	[self check:@"@\"2024-01-01\" = @\"2024-01-01T00:00:00Z\"" is:@"null"];
	[self check:@"@\"P1Y\" + @\"P1D\"" is:@"null"];
	[self check:@"duration(\"P1Y1D\")" is:@"null"];
	[self check:@"date(\"2021-02-30\")" is:@"null"];
	[self check:@"date(2024, 2, 29).weekday" is:@"4"];
	[self check:@"@\"2024-01-01T10:30:00Z\".hour" is:@"10"];
	[self check:@"@\"P1DT2H\".hours" is:@"2"];
	[self check:@"@\"P14M\".years" is:@"1"];
	[self check:@"day of week(date(\"2024-02-29\"))" is:@"\"Thursday\""];
	[self check:@"month of year(date(\"2024-02-29\"))" is:@"\"February\""];
	[self check:@"day of year(date(\"2024-02-29\"))" is:@"60"];
	[self check:@"week of year(date(\"2021-01-03\"))" is:@"53"];
	[self check:@"years and months duration(date(\"2020-01-15\"), date(\"2021-03-14\"))" is:@"@\"P1Y1M\""];
	[self check:@"string(@\"P1DT2H30M\")" is:@"\"P1DT2H30M\""];
	[self check:@"string(date(\"2024-02-29\"))" is:@"\"2024-02-29\""];
	[self check:@"date(due) < today()" is:@"true"
	  variables:@{ @"due": [NSDate dateWithTimeIntervalSince1970:0] }];
	[self check:@"due + @\"PT1S\" > due" is:@"true" variables:@{ @"due": [NSDate date] }];
	/* What the public API hands out. */
	XCTAssertEqualObjects([[self parse:@"@\"P1DT2H\""] valueWithVariables:@{}], @"P1DT2H");
	XCTAssertEqualObjects([[self parse:@"@\"2024-01-01T00:00:00Z\" + @\"P1D\""] valueWithVariables:@{}],
		[NSDate dateWithTimeIntervalSince1970:1704153600]);
	XCTAssertEqualObjects([[self parse:@"date(\"2024-01-02\")"] valueWithVariables:@{}],
		[NSDate dateWithTimeIntervalSince1970:1704153600]);
	XCTAssertNil([WFFeelExpression expressionWithString:@"@\"tomorrow\"" error:NULL]);
	XCTAssertEqualObjects([[self parse:@"@\"2024-01-01\" + @\"PT36H\""] expressionString],
		@"@\"2024-01-01\" + @\"P1DT12H\"");
}

- (void)testFunctionsAreValues
{
	[self check:@"(function(a, b) a + b)(1, 2)" is:@"3"];
	[self check:@"{add: function(a, b) a + b, r: add(2, 3)}.r" is:@"5"];
	/* Named arguments, in any order; a missing one is null. */
	[self check:@"{f: function(base, rate) base * rate, r: f(rate: 2, base: 5)}.r" is:@"10"];
	[self check:@"{f: function(a, b) b, r: f(a: 1)}.r" is:@"null"];
	[self check:@"{f: function(a) a, r: f(b: 1)}.r" is:@"null"];
	/* A function sees the names where it was defined, its own too. */
	[self check:@"{fact: function(n) if n <= 1 then 1 else n * fact(n - 1), r: fact(5)}.r" is:@"120"];
	[self check:@"{k: 10, f: function(x) x + k}.f(1)" is:@"11"];
	[self check:@"{loop: function(n) loop(n), r: loop(1)}.r" is:@"null"];
	[self check:@"tax(100)" is:@"null"];
	[self check:@"(function(a: number, b: list<number>) a)(7)" is:@"7"];
	/* The built-ins take named arguments as the specification names them. */
	[self check:@"substring(string: \"foobar\", start position: 4)" is:@"\"bar\""];
	[self check:@"substring(start position: 2, length: 3, string: \"foobar\")" is:@"\"oob\""];
	[self check:@"date(year: 2024, month: 2, day: 29)" is:@"@\"2024-02-29\""];
	[self check:@"sort([3, 1, 2])" is:@"[1, 2, 3]"];
	[self check:@"sort(list: [3, 1, 2], precedes: function(x, y) x > y)" is:@"[3, 2, 1]"];
	[self check:@"sort([{n: 2}, {n: 1}], function(x, y) x.n < y.n)[1].n" is:@"1"];
	[self check:@"sort([1, \"a\"])" is:@"null"];
}

- (void)testInstanceOf
{
	[self check:@"1 instance of number" is:@"true"];
	[self check:@"\"1\" instance of number" is:@"false"];
	[self check:@"@\"2024-01-01\" instance of date" is:@"true"];
	[self check:@"@\"10:00:00\" instance of time" is:@"true"];
	[self check:@"@\"2024-01-01T10:00:00Z\" instance of date and time" is:@"true"];
	[self check:@"@\"P1D\" instance of days and time duration" is:@"true"];
	[self check:@"@\"P1Y\" instance of days and time duration" is:@"false"];
	[self check:@"[1, 2] instance of list<number>" is:@"true"];
	[self check:@"[1, \"a\"] instance of list<number>" is:@"false"];
	[self check:@"{a: 1} instance of context" is:@"true"];
	[self check:@"null instance of Null" is:@"true"];
	[self check:@"(function(x) x) instance of function" is:@"true"];
	[self check:@"x instance of Any" is:@"true" variables:@{ @"x": @1 }];
}

- (void)testNamesMayHaveSpaces
{
	[self check:@"Customer Age + 1" is:@"31" variables:@{ @"Customer Age": @30 }];
	[self check:@"if Customer Age >= 18 then \"adult\" else \"minor\"" is:@"\"adult\""
	  variables:@{ @"Customer Age": @30 }];
	[self check:@"applicant.monthly income * 12" is:@"1200"
	  variables:@{ @"applicant": @{ @"monthly income": @100 } }];
	[self check:@"{monthly fee: 5, yearly fee: monthly fee * 12}.yearly fee" is:@"60"];
	/* Names with words FEEL reserves, or other characters, when known. */
	NSError *error = nil;
	WFFeelExpression *known = [WFFeelExpression expressionWithString:@"Loan-to-value > 0.8 and Age in Years < 30"
	                                                       knownNames:@[ @"Loan-to-value", @"Age in Years" ]
	                                                            error:&error];
	XCTAssertNotNil(known, @"%@", error);
	NSDictionary *applicant = @{ @"Loan-to-value": @0.9, @"Age in Years": @25 };
	XCTAssertEqualObjects([known valueWithVariables:applicant], @YES);
	XCTAssertEqualObjects([[self parse:@"Customer Age"] expressionString], @"Customer Age");
}

- (void)testTimesOfDay
{
	[self check:@"time(\"10:30:00\")" is:@"@\"10:30:00\""];
	[self check:@"time(10, 30, 0)" is:@"@\"10:30:00\""];
	[self check:@"time(10, 30, 0, duration(\"PT2H\")) = @\"08:30:00Z\"" is:@"true"];
	[self check:@"@\"10:30:00\" + @\"PT90M\"" is:@"@\"12:00:00\""];
	[self check:@"@\"23:00:00\" + @\"PT2H\"" is:@"@\"01:00:00\""];
	[self check:@"@\"01:00:00\" - @\"PT2H\"" is:@"@\"23:00:00\""];
	[self check:@"@\"12:00:00\" - @\"10:30:00\"" is:@"@\"PT1H30M\""];
	[self check:@"@\"10:00:00\" < @\"11:00:00\"" is:@"true"];
	[self check:@"@\"10:00:00+01:00\" = @\"09:00:00Z\"" is:@"true"];
	[self check:@"@\"10:30:15\".minute" is:@"30"];
	[self check:@"@\"10:30:15+02:00\".time offset" is:@"@\"PT2H\""];
	[self check:@"@\"10:30:15\".time offset" is:@"null"];
	[self check:@"time(@\"2024-01-01T10:30:00Z\")" is:@"@\"10:30:00\""];
	[self check:@"date and time(date(\"2024-01-01\"), time(\"10:30:00\"))" is:@"@\"2024-01-01T10:30:00Z\""];
	[self check:@"time(\"25:00:00\")" is:@"null"];
	[self check:@"@\"10:00:00\" + @\"P1M\"" is:@"null"];
	[self check:@"string(time(\"10:30:05.5\"))" is:@"\"10:30:05.5\""];
	XCTAssertEqualObjects([[self parse:@"@\"10:30:00\""] valueWithVariables:@{}], @"10:30:00");
	XCTAssertEqualObjects([[self parse:@"@\"10:30:00\""] expressionString], @"@\"10:30:00\"");
}

- (void)testTimeZones
{
	/* Paris is an hour ahead of UTC in winter, two in summer. */
	[self check:@"@\"2024-01-15T10:00:00@Europe/Paris\" = @\"2024-01-15T09:00:00Z\"" is:@"true"];
	[self check:@"@\"2024-07-15T10:00:00@Europe/Paris\" = @\"2024-07-15T08:00:00Z\"" is:@"true"];
	/* Its properties are in its zone. */
	[self check:@"@\"2024-07-15T10:00:00@Europe/Paris\".hour" is:@"10"];
	[self check:@"@\"2024-07-15T10:00:00@Europe/Paris\".timezone" is:@"\"Europe/Paris\""];
	[self check:@"@\"2024-07-15T10:00:00@Europe/Paris\".time offset" is:@"@\"PT2H\""];
	[self check:@"@\"2024-01-01T23:30:00+02:00\".hour" is:@"23"];
	[self check:@"date(@\"2024-01-01T01:00:00@Asia/Tokyo\")" is:@"@\"2024-01-01\""];
	/* A month later, at the same time of day there, across the change of
	 * offset. */
	[self check:@"string(@\"2024-03-15T10:00:00@Europe/Paris\" + @\"P1M\")"
	         is:@"\"2024-04-15T10:00:00@Europe/Paris\""];
	[self check:@"date and time(date(\"2024-07-15\"), time(\"10:00:00@Europe/Paris\")).hour" is:@"10"];
	[self check:@"date and time(\"2024-07-15T10:00:00@Nowhere/City\")" is:@"null"];
	XCTAssertEqualObjects([[self parse:@"@\"2024-07-15T10:00:00@Europe/Paris\""] valueWithVariables:@{}],
		[NSDate dateWithTimeIntervalSince1970:1721030400]);
	XCTAssertEqualObjects([[self parse:@"@\"2024-07-15T10:00:00@Europe/Paris\""] expressionString],
		@"@\"2024-07-15T10:00:00@Europe/Paris\"");
}

/* What an expression prints as, and that the printed text parses back to
 * the same thing. */
- (void)testExpressionsPrintAsCanonicalFeel
{
	NSDictionary *cases = @{
		@"(1 + 2) * 3": @"(1 + 2) * 3",
		@"1 + (2 * 3)": @"1 + 2 * 3",
		@"a - (b - c)": @"a - (b - c)",
		@"(a - b) - c": @"a - b - c",
		@"-(2 ** 2)": @"-2 ** 2",
		@"(-2) ** 2": @"(-2) ** 2",
		@"(a or b) and c": @"(a or b) and c",
		@"a or (b and c)": @"a or b and c",
		@"not(a)   or b": @"not(a) or b",
		@"x in (1..5)": @"x in (1..5)",
		@"x in ((1 + 1))": @"x in 1 + 1",
		@"x in (< 1, [2..3], \"a\")": @"x in (< 1, [2..3], \"a\")",
		@"x between 1 and 2": @"x between 1 and 2",
		@"if a then b else c": @"if a then b else c",
		@"for i in 1..3 return i": @"for i in [1..3] return i",
		@"some x in xs satisfies x > 1": @"some x in xs satisfies x > 1",
		@"[1,2][item>1]": @"[1, 2][item > 1]",
		@"{a:1, \"b c\": \"x\\\"y\"}": @"{a: 1, \"b c\": \"x\\\"y\"}",
		@"string length( \"x\" )": @"string length(\"x\")",
		@"customer.address.city // where it goes": @"customer.address.city",
		@"]1..2[": @"(1..2)",
		@"function(a,b) a+b": @"function(a, b) a + b",
		@"f(x: 1,y:2)": @"f(x: 1, y: 2)",
		@"x instance of list<number>": @"x instance of list<number>",
		@"sort(precedes: p, list: l)": @"sort(precedes: p, list: l)",
	};
	for (NSString *text in cases) {
		NSString *printed = [[self parse:text] expressionString];
		XCTAssertEqualObjects(printed, [cases objectForKey:text], @"%@", text);
		if (printed != nil) {
			XCTAssertEqualObjects([[self parse:printed] expressionString], printed, @"%@", text);
		}
	}
}

- (void)testCamunda7SubsetBecomesFeel
{
	NSDictionary *cases = @{
		@"amount > 1000 && approved": @"amount > 1000 and approved",
		@"a == 'x' || !b": @"a = \"x\" or not(b)",
		@"a eq 1 and b ne 2": @"a = 1 and b != 2",
		@"x gt 1 or not y": @"x > 1 or not(y)",
		@"customer.vip == true": @"customer.vip = true",
		@"nrOfCompletedInstances/nrOfInstances >= 0.6": @"nrOfCompletedInstances / nrOfInstances >= 0.6",
		@"(a + 1) * 2 - b": @"(a + 1) * 2 - b",
	};
	for (NSString *text in cases) {
		NSError *error = nil;
		WFFeelExpression *expression = [WFFeelExpression expressionWithCamunda7String:text error:&error];
		XCTAssertNotNil(expression, @"%@: %@", text, error);
		XCTAssertEqualObjects([expression expressionString], [cases objectForKey:text], @"%@", text);
	}
	WFFeelExpression *condition =
		[WFFeelExpression expressionWithCamunda7String:@"amount > 1000 && approved" error:NULL];
	NSDictionary *approved = @{ @"amount": @2000, @"approved": @YES };
	NSDictionary *declined = @{ @"amount": @2000, @"approved": @NO };
	XCTAssertTrue([condition evaluateWithVariables:approved error:NULL]);
	XCTAssertFalse([condition evaluateWithVariables:declined error:NULL]);
	XCTAssertEqualObjects([[WFFeelExpression expressionWithCamunda7String:@"3/5" error:NULL]
		valueWithVariables:@{}], [NSDecimalNumber decimalNumberWithString:@"0.6"
		locale:@{ NSDecimalSeparator: @"." }]);
	/* Only the subset: no lists, no textual forms, no calls, no %. */
	for (NSString *text in @[ @"[1, 2]", @"if a then b else c", @"size(list) > 1", @"a ? b : c",
	                          @"a % 2 == 0" ]) {
		XCTAssertNil([WFFeelExpression expressionWithCamunda7String:text error:NULL], @"%@", text);
	}
}

- (void)testMistakesAreReportedWithWhereTheyAre
{
	NSDictionary *cases = @{
		@"1 +": @"at 4",
		@"x instance of colour": @"a type FEEL has",
		@"f(a: 1, 2)": @"all named or all positional",
		@"(1": @"')'",
		@"\"abc": @"a value",
		@"a 1": @"the end",
		@"": @"an expression",
		@"if a then b": @"'else'",
		@"x in (1..": @"a value",
	};
	for (NSString *text in cases) {
		NSError *error = nil;
		XCTAssertNil([WFFeelExpression expressionWithString:text error:&error], @"%@", text);
		XCTAssertEqual([error code], (NSInteger)WFErrorCondition, @"%@", text);
		XCTAssertTrue([[error localizedDescription] rangeOfString:[cases objectForKey:text]].location
			!= NSNotFound, @"%@: %@", text, [error localizedDescription]);
	}
}

- (void)testConditionsNeedABoolean
{
	NSError *error = nil;
	WFFeelExpression *amount = [self parse:@"amount"];
	XCTAssertFalse([amount evaluateWithVariables:@{ @"amount": @5 } error:&error]);
	XCTAssertEqual([error code], (NSInteger)WFErrorCondition);
	error = nil;
	/* No truth is not an error: the flow is just not taken. */
	XCTAssertFalse([[self parse:@"amount > 5"] evaluateWithVariables:@{} error:&error]);
	XCTAssertNil(error);
}

@end
