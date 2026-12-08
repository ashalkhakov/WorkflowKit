/*
 * FEEL's temporal values (DMN 1.3, section 10.3.2.3): dates, times of
 * day, dates and times, and the two kinds of duration, years and months
 * and days and time. A date and time is an NSDate, the type variables
 * already hold, when it was written with Z or without an offset (taken as
 * UTC); one written with another offset or a time zone (@Europe/Paris)
 * keeps it, for its properties and its text. Calendar work is Gregorian,
 * in UTC unless a value has a zone of its own.
 */
#import "WFFeelInternal.h"
#include <math.h>

static NSCalendar *
WFFeelCalendarIn(NSTimeZone *zone)
{
	NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
	[calendar setTimeZone:zone ?: [NSTimeZone timeZoneForSecondsFromGMT:0]];
	return calendar;
}

static NSCalendar *
WFFeelCalendar(void)
{
	return WFFeelCalendarIn(nil);
}

/* 10:30:00, 10:30:05.25: a clock's text for seconds since midnight. */
static NSString *
WFClockText(double seconds)
{
	long long whole = (long long)floor(seconds);
	long long millis = (long long)llround((seconds - (double)whole) * 1000);
	if (millis >= 1000) {
		whole += 1;
		millis = 0;
	}
	NSMutableString *text = [NSMutableString stringWithFormat:@"%02lld:%02lld:%02lld",
		whole / 3600 % 24, whole % 3600 / 60, whole % 60];
	if (millis > 0) {
		NSString *fraction = [NSString stringWithFormat:@"%03lld", millis];
		while ([fraction hasSuffix:@"0"]) {
			fraction = [fraction substringToIndex:[fraction length] - 1];
		}
		[text appendFormat:@".%@", fraction];
	}
	return text;
}

/* +02:00, -05:30; Z for none. */
static NSString *
WFOffsetText(NSInteger offset)
{
	if (offset == 0) {
		return @"Z";
	}
	NSInteger magnitude = labs((long)offset);
	return [NSString stringWithFormat:@"%@%02ld:%02ld", offset < 0 ? @"-" : @"+",
		(long)(magnitude / 3600), (long)(magnitude % 3600 / 60)];
}

@implementation WFFeelTimeValue

+ (instancetype)seconds:(double)seconds offset:(NSNumber *)offset zoneName:(NSString *)zoneName
{
	if (seconds != seconds || seconds < 0 || seconds >= 86400) {
		return nil;
	}
	if (zoneName != nil && offset == nil) {
		NSTimeZone *zone = [NSTimeZone timeZoneWithName:zoneName];
		if (zone == nil) {
			return nil;
		}
		offset = [NSNumber numberWithInteger:[zone secondsFromGMT]];
	}
	WFFeelTimeValue *time = [[self alloc] init];
	time->_seconds = seconds;
	time->_offset = offset;
	time->_zoneName = [zoneName copy];
	return time;
}

- (double)utcSeconds
{
	return self.seconds - [self.offset doubleValue];
}

- (NSString *)description
{
	NSString *clock = WFClockText(self.seconds);
	if (self.zoneName != nil) {
		return [NSString stringWithFormat:@"%@@%@", clock, self.zoneName];
	}
	return self.offset != nil ? [clock stringByAppendingString:WFOffsetText([self.offset integerValue])] : clock;
}

- (BOOL)isEqual:(id)other
{
	return [other isKindOfClass:[WFFeelTimeValue class]] && [other utcSeconds] == [self utcSeconds];
}

- (NSUInteger)hash
{
	return (NSUInteger)(long long)[self utcSeconds];
}

@end

@implementation WFFeelZonedDateTime

+ (instancetype)instant:(NSDate *)instant zone:(NSTimeZone *)zone zoneName:(NSString *)zoneName
{
	if (instant == nil || zone == nil) {
		return nil;
	}
	WFFeelZonedDateTime *value = [[self alloc] init];
	value->_instant = instant;
	value->_zone = zone;
	value->_zoneName = [zoneName copy];
	return value;
}

- (NSString *)description
{
	NSDateComponents *c = [WFFeelCalendarIn(self.zone) components:NSCalendarUnitYear | NSCalendarUnitMonth
		| NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond
		fromDate:self.instant];
	double seconds = [self.instant timeIntervalSinceReferenceDate];
	double fraction = seconds - floor(seconds);
	NSString *clock = WFClockText((double)([c hour] * 3600 + [c minute] * 60 + [c second]) + fraction);
	NSString *suffix = self.zoneName != nil ? [@"@" stringByAppendingString:self.zoneName]
		: WFOffsetText([self.zone secondsFromGMTForDate:self.instant]);
	return [NSString stringWithFormat:@"%04ld-%02ld-%02ldT%@%@", (long)[c year], (long)[c month],
		(long)[c day], clock, suffix];
}

- (BOOL)isEqual:(id)other
{
	return [other isKindOfClass:[WFFeelZonedDateTime class]] && [[other instant] isEqual:self.instant];
}

- (NSUInteger)hash
{
	return [self.instant hash];
}

@end

NSDate *
WFFeelInstant(id value)
{
	if ([value isKindOfClass:[NSDate class]]) {
		return value;
	}
	return [value isKindOfClass:[WFFeelZonedDateTime class]] ? [value instant] : nil;
}

BOOL
WFFeelIsDateTime(id value)
{
	return WFFeelInstant(value) != nil;
}

/* The zone a date and time's calendar work is in: UTC for an NSDate. */
static NSTimeZone *
WFZoneOf(id dateTime)
{
	return [dateTime isKindOfClass:[WFFeelZonedDateTime class]] ? ((WFFeelZonedDateTime *)dateTime).zone
		: [NSTimeZone timeZoneForSecondsFromGMT:0];
}

/* The same zone as the original, at another instant. */
static id
WFSameZone(id original, NSDate *instant)
{
	if (instant == nil) {
		return [NSNull null];
	}
	if ([original isKindOfClass:[WFFeelZonedDateTime class]]) {
		return [WFFeelZonedDateTime instant:instant zone:((WFFeelZonedDateTime *)original).zone zoneName:[original zoneName]];
	}
	return instant;
}

@implementation WFFeelDateValue

+ (instancetype)year:(NSInteger)year month:(NSInteger)month day:(NSInteger)day
{
	/* Only a day the calendar has: 2021-02-30 is none. */
	NSDateComponents *components = [[NSDateComponents alloc] init];
	[components setYear:year];
	[components setMonth:month];
	[components setDay:day];
	NSCalendar *calendar = WFFeelCalendar();
	NSDate *date = [calendar dateFromComponents:components];
	if (date == nil || month < 1 || month > 12 || day < 1) {
		return nil;
	}
	NSDateComponents *back = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay
	                                     fromDate:date];
	if ([back year] != year || [back month] != month || [back day] != day) {
		return nil;
	}
	WFFeelDateValue *value = [[self alloc] init];
	value->_year = year;
	value->_month = month;
	value->_day = day;
	return value;
}

+ (instancetype)dateOf:(NSDate *)date
{
	NSDateComponents *c = [WFFeelCalendar() components:NSCalendarUnitYear | NSCalendarUnitMonth
		| NSCalendarUnitDay fromDate:date];
	return [self year:[c year] month:[c month] day:[c day]];
}

- (NSDate *)startOfDay
{
	NSDateComponents *components = [[NSDateComponents alloc] init];
	[components setYear:self.year];
	[components setMonth:self.month];
	[components setDay:self.day];
	return [WFFeelCalendar() dateFromComponents:components];
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"%04ld-%02ld-%02ld", (long)self.year, (long)self.month, (long)self.day];
}

- (BOOL)isEqual:(id)other
{
	return [other isKindOfClass:[WFFeelDateValue class]] && [other year] == self.year
		&& [other month] == self.month && [other day] == self.day;
}

- (NSUInteger)hash
{
	return (NSUInteger)(self.year * 400 + self.month * 32 + self.day);
}

@end

@implementation WFFeelDuration

+ (instancetype)months:(long long)months
{
	WFFeelDuration *duration = [[self alloc] init];
	duration->_yearsAndMonths = YES;
	duration->_months = months;
	return duration;
}

+ (instancetype)seconds:(double)seconds
{
	if (seconds != seconds || fabs(seconds) > 1e15) {
		return nil;
	}
	WFFeelDuration *duration = [[self alloc] init];
	duration->_seconds = seconds;
	return duration;
}

- (NSString *)description
{
	if (self.yearsAndMonths) {
		long long months = llabs(self.months);
		NSMutableString *text = [NSMutableString stringWithString:self.months < 0 ? @"-P" : @"P"];
		if (months >= 12) {
			[text appendFormat:@"%lldY", months / 12];
		}
		if (months % 12 != 0 || months == 0) {
			[text appendFormat:@"%lldM", months % 12];
		}
		return text;
	}
	double total = fabs(self.seconds);
	long long whole = (long long)floor(total);
	double fraction = total - (double)whole;
	long long days = whole / 86400, hours = whole % 86400 / 3600, minutes = whole % 3600 / 60;
	double seconds = (double)(whole % 60) + fraction;
	NSMutableString *text = [NSMutableString stringWithString:self.seconds < 0 ? @"-P" : @"P"];
	if (days > 0) {
		[text appendFormat:@"%lldD", days];
	}
	if (hours > 0 || minutes > 0 || seconds > 0 || days == 0) {
		[text appendString:@"T"];
		if (hours > 0) {
			[text appendFormat:@"%lldH", hours];
		}
		if (minutes > 0) {
			[text appendFormat:@"%lldM", minutes];
		}
		if (seconds > 0 || (hours == 0 && minutes == 0)) {
			[text appendFormat:@"%@S", [[NSNumber numberWithDouble:round(seconds * 1000) / 1000] stringValue]];
		}
	}
	return text;
}

- (BOOL)isEqual:(id)other
{
	return [other isKindOfClass:[WFFeelDuration class]] && [other yearsAndMonths] == self.yearsAndMonths
		&& [other months] == self.months && [other seconds] == self.seconds;
}

- (NSUInteger)hash
{
	return (NSUInteger)(self.months * 31 + (long long)self.seconds);
}

@end

#pragma mark - Reading ISO-8601

/* Digits at i, exactly count of them, as a number; -1 when they are not. */
static NSInteger
WFDigits(NSString *text, NSUInteger i, NSUInteger count)
{
	if (i + count > [text length]) {
		return -1;
	}
	NSInteger value = 0;
	for (NSUInteger k = 0; k < count; k++) {
		unichar c = [text characterAtIndex:i + k];
		if (c < '0' || c > '9') {
			return -1;
		}
		value = value * 10 + (c - '0');
	}
	return value;
}

WFFeelDateValue *
WFFeelParseDate(NSString *text)
{
	if ([text length] != 10 || [text characterAtIndex:4] != '-' || [text characterAtIndex:7] != '-') {
		return nil;
	}
	NSInteger year = WFDigits(text, 0, 4), month = WFDigits(text, 5, 2), day = WFDigits(text, 8, 2);
	if (year < 0 || month < 0 || day < 0) {
		return nil;
	}
	return [WFFeelDateValue year:year month:month day:day];
}

/* At i, to the end of the text: 10:30:00, with .fraction, and Z, an
 * offset or @Europe/Paris if there. NO when it is not one. */
static BOOL
WFParseClock(NSString *text, NSUInteger at, double *clock, NSNumber **offsetOut, NSString **zoneOut)
{
	*offsetOut = nil;
	*zoneOut = nil;
	if ([text length] < at + 8) {
		return NO;
	}
	NSInteger hour = WFDigits(text, at, 2), minute = WFDigits(text, at + 3, 2), second = WFDigits(text, at + 6, 2);
	if (hour < 0 || hour > 23 || minute < 0 || minute > 59 || second < 0 || second > 59
	    || [text characterAtIndex:at + 2] != ':' || [text characterAtIndex:at + 5] != ':') {
		return NO;
	}
	NSUInteger i = at + 8;
	double fraction = 0;
	if (i < [text length] && [text characterAtIndex:i] == '.') {
		double scale = 0.1;
		i++;
		NSUInteger start = i;
		while (i < [text length] && [text characterAtIndex:i] >= '0' && [text characterAtIndex:i] <= '9') {
			fraction += scale * ([text characterAtIndex:i] - '0');
			scale /= 10;
			i++;
		}
		if (i == start) {
			return NO;
		}
	}
	if (i < [text length]) {
		unichar sign = [text characterAtIndex:i];
		if (sign == 'Z' && i + 1 == [text length]) {
			*offsetOut = [NSNumber numberWithInteger:0];
		} else if ((sign == '+' || sign == '-') && i + 6 == [text length]
		           && [text characterAtIndex:i + 3] == ':') {
			NSInteger hours = WFDigits(text, i + 1, 2), minutes = WFDigits(text, i + 4, 2);
			if (hours < 0 || hours > 18 || minutes < 0 || minutes > 59) {
				return NO;
			}
			*offsetOut = [NSNumber numberWithInteger:(hours * 3600 + minutes * 60) * (sign == '-' ? -1 : 1)];
		} else if (sign == '@' && i + 1 < [text length]) {
			NSString *name = [text substringFromIndex:i + 1];
			if ([NSTimeZone timeZoneWithName:name] == nil) {
				return NO;
			}
			*zoneOut = name;
		} else {
			return NO;
		}
	}
	*clock = (double)(hour * 3600 + minute * 60 + second) + fraction;
	return YES;
}

/* The date and time at a clock reading on a day, in a time zone. */
static NSDate *
WFInstantInZone(WFFeelDateValue *date, double clock, NSTimeZone *zone)
{
	NSDateComponents *components = [[NSDateComponents alloc] init];
	long long whole = (long long)floor(clock);
	[components setYear:date.year];
	[components setMonth:date.month];
	[components setDay:date.day];
	[components setHour:(NSInteger)(whole / 3600)];
	[components setMinute:(NSInteger)(whole % 3600 / 60)];
	[components setSecond:(NSInteger)(whole % 60)];
	NSDate *instant = [WFFeelCalendarIn(zone) dateFromComponents:components];
	return [instant dateByAddingTimeInterval:clock - (double)whole];
}

id
WFFeelCombineDateTime(WFFeelDateValue *date, WFFeelTimeValue *time)
{
	if (date == nil || time == nil) {
		return nil;
	}
	if (time.zoneName != nil) {
		NSTimeZone *zone = [NSTimeZone timeZoneWithName:time.zoneName];
		return [WFFeelZonedDateTime instant:WFInstantInZone(date, time.seconds, zone) zone:zone
		                           zoneName:time.zoneName];
	}
	NSInteger offset = [time.offset integerValue];
	NSDate *instant = [[date startOfDay] dateByAddingTimeInterval:time.seconds - (double)offset];
	if (offset == 0) {
		return instant;
	}
	return [WFFeelZonedDateTime instant:instant zone:[NSTimeZone timeZoneForSecondsFromGMT:offset] zoneName:nil];
}

/* 2020-01-02T10:30:00, with .fraction and Z, an offset or a time zone if
 * there; UTC without one. */
id
WFFeelParseDateTimeValue(NSString *text)
{
	if ([text length] < 19 || [text characterAtIndex:10] != 'T') {
		return nil;
	}
	WFFeelDateValue *date = WFFeelParseDate([text substringToIndex:10]);
	double clock = 0;
	NSNumber *offset = nil;
	NSString *zoneName = nil;
	if (date == nil || !WFParseClock(text, 11, &clock, &offset, &zoneName)) {
		return nil;
	}
	return WFFeelCombineDateTime(date, [WFFeelTimeValue seconds:clock offset:offset zoneName:zoneName]);
}

NSDate *
WFFeelParseDateTime(NSString *text)
{
	return WFFeelInstant(WFFeelParseDateTimeValue(text));
}

WFFeelTimeValue *
WFFeelParseTime(NSString *text)
{
	double clock = 0;
	NSNumber *offset = nil;
	NSString *zoneName = nil;
	if (!WFParseClock(text, 0, &clock, &offset, &zoneName)) {
		return nil;
	}
	return [WFFeelTimeValue seconds:clock offset:offset zoneName:zoneName];
}

WFFeelTimeValue *
WFFeelTimeOf(id dateTime)
{
	NSDate *instant = WFFeelInstant(dateTime);
	if (instant == nil) {
		return nil;
	}
	NSTimeZone *zone = WFZoneOf(dateTime);
	NSDateComponents *c = [WFFeelCalendarIn(zone) components:NSCalendarUnitHour | NSCalendarUnitMinute
		| NSCalendarUnitSecond fromDate:instant];
	double seconds = [instant timeIntervalSinceReferenceDate];
	double clock = (double)([c hour] * 3600 + [c minute] * 60 + [c second]) + (seconds - floor(seconds));
	BOOL zoned = [dateTime isKindOfClass:[WFFeelZonedDateTime class]];
	NSNumber *offset = zoned ? [NSNumber numberWithInteger:[zone secondsFromGMTForDate:instant]] : nil;
	return [WFFeelTimeValue seconds:clock offset:offset zoneName:zoned ? [dateTime zoneName] : nil];
}

WFFeelDateValue *
WFFeelDateOfDateTime(id dateTime)
{
	NSDate *instant = WFFeelInstant(dateTime);
	if (instant == nil) {
		return nil;
	}
	NSDateComponents *c = [WFFeelCalendarIn(WFZoneOf(dateTime)) components:NSCalendarUnitYear
		| NSCalendarUnitMonth | NSCalendarUnitDay fromDate:instant];
	return [WFFeelDateValue year:[c year] month:[c month] day:[c day]];
}

/* P1Y2M, or P1DT2H30M5.5S, with a leading - for a negative one. A
 * duration that mixes the two kinds is none in FEEL. */
WFFeelDuration *
WFFeelParseDuration(NSString *text)
{
	BOOL negative = [text hasPrefix:@"-"];
	NSString *rest = negative ? [text substringFromIndex:1] : text;
	if (![rest hasPrefix:@"P"] || [rest length] < 3) {
		return nil;
	}
	NSScanner *scanner = [NSScanner scannerWithString:[rest substringFromIndex:1]];
	[scanner setCharactersToBeSkipped:nil];
	long long months = 0;
	double seconds = 0;
	BOOL yearMonth = NO, dayTime = NO, inTime = NO;
	NSString *order = @"YMD";
	NSUInteger position = 0;
	while (![scanner isAtEnd]) {
		if ([scanner scanString:@"T" intoString:NULL]) {
			if (inTime) {
				return nil;
			}
			inTime = YES;
			order = @"HMS";
			position = 0;
			continue;
		}
		double number = 0;
		NSUInteger before = [scanner scanLocation];
		if (![scanner scanDouble:&number] || number < 0
		    || [[[scanner string] substringWithRange:NSMakeRange(before, 1)] isEqualToString:@"+"]) {
			return nil;
		}
		NSString *unit = nil;
		if ([scanner isAtEnd]) {
			return nil;
		}
		unit = [[scanner string] substringWithRange:NSMakeRange([scanner scanLocation], 1)];
		[scanner setScanLocation:[scanner scanLocation] + 1];
		NSRange at = [order rangeOfString:unit];
		if (at.location == NSNotFound || at.location < position) {
			return nil;
		}
		position = at.location + 1;
		BOOL whole = number == floor(number);
		if (!inTime && [unit isEqualToString:@"Y"] && whole) {
			months += (long long)number * 12;
			yearMonth = YES;
		} else if (!inTime && [unit isEqualToString:@"M"] && whole) {
			months += (long long)number;
			yearMonth = YES;
		} else if (!inTime && [unit isEqualToString:@"D"] && whole) {
			seconds += number * 86400;
			dayTime = YES;
		} else if (inTime && [unit isEqualToString:@"H"]) {
			seconds += number * 3600;
			dayTime = YES;
		} else if (inTime && [unit isEqualToString:@"M"]) {
			seconds += number * 60;
			dayTime = YES;
		} else if (inTime && [unit isEqualToString:@"S"]) {
			seconds += number;
			dayTime = YES;
		} else {
			return nil;
		}
	}
	if (yearMonth == dayTime) {
		return nil;
	}
	return yearMonth ? [WFFeelDuration months:negative ? -months : months]
		: [WFFeelDuration seconds:negative ? -seconds : seconds];
}

id
WFFeelParseTemporal(NSString *text)
{
	return WFFeelParseDateTimeValue(text) ?: WFFeelParseDate(text) ?: WFFeelParseTime(text)
		?: WFFeelParseDuration(text);
}

NSString *
WFFeelTemporalText(id value)
{
	if ([value isKindOfClass:[NSDate class]]) {
		NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
		[formatter setLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
		[formatter setTimeZone:[NSTimeZone timeZoneForSecondsFromGMT:0]];
		double seconds = [value timeIntervalSinceReferenceDate];
		BOOL fractional = seconds != floor(seconds);
		[formatter setDateFormat:fractional ? @"yyyy-MM-dd'T'HH:mm:ss.SSS'Z'" : @"yyyy-MM-dd'T'HH:mm:ss'Z'"];
		return [formatter stringFromDate:value];
	}
	if ([value isKindOfClass:[WFFeelDateValue class]] || [value isKindOfClass:[WFFeelDuration class]]
	    || [value isKindOfClass:[WFFeelTimeValue class]] || [value isKindOfClass:[WFFeelZonedDateTime class]]) {
		return [value description];
	}
	return nil;
}

BOOL
WFFeelIsTemporal(id value)
{
	return WFFeelIsDateTime(value) || [value isKindOfClass:[WFFeelDateValue class]]
		|| [value isKindOfClass:[WFFeelDuration class]] || [value isKindOfClass:[WFFeelTimeValue class]];
}

#pragma mark - Order and arithmetic

BOOL
WFFeelTemporalOrder(id a, id b, NSComparisonResult *result)
{
	if (WFFeelIsDateTime(a) && WFFeelIsDateTime(b)) {
		*result = [WFFeelInstant(a) compare:WFFeelInstant(b)];
		return YES;
	}
	if ([a isKindOfClass:[WFFeelTimeValue class]] && [b isKindOfClass:[WFFeelTimeValue class]]) {
		double x = [a utcSeconds], y = [b utcSeconds];
		*result = x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
		return YES;
	}
	if ([a isKindOfClass:[WFFeelDateValue class]] && [b isKindOfClass:[WFFeelDateValue class]]) {
		*result = [[a startOfDay] compare:[b startOfDay]];
		return YES;
	}
	if ([a isKindOfClass:[WFFeelDuration class]] && [b isKindOfClass:[WFFeelDuration class]]
	    && [a yearsAndMonths] == [b yearsAndMonths]) {
		double x = [a yearsAndMonths] ? (double)[a months] : [a seconds];
		double y = [b yearsAndMonths] ? (double)[b months] : [b seconds];
		*result = x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
		return YES;
	}
	return NO;
}

static NSDate *
WFAddMonths(NSDate *date, long long months, NSTimeZone *zone)
{
	NSDateComponents *components = [[NSDateComponents alloc] init];
	[components setMonth:(NSInteger)months];
	return [WFFeelCalendarIn(zone) dateByAddingComponents:components toDate:date options:0];
}

static id
WFShift(id when, WFFeelDuration *by, BOOL add)
{
	if ([when isKindOfClass:[WFFeelTimeValue class]]) {
		/* Round the clock: a time moves by days and time only. */
		if (by.yearsAndMonths) {
			return [NSNull null];
		}
		double clock = fmod([when seconds] + (add ? by.seconds : -by.seconds), 86400);
		if (clock < 0) {
			clock += 86400;
		}
		return [WFFeelTimeValue seconds:clock offset:[when offset] zoneName:[when zoneName]] ?: (id)[NSNull null];
	}
	if (by.yearsAndMonths) {
		long long months = add ? by.months : -by.months;
		if (WFFeelIsDateTime(when)) {
			return WFSameZone(when, WFAddMonths(WFFeelInstant(when), months, WFZoneOf(when)));
		}
		NSDate *shifted = WFAddMonths([when startOfDay], months, nil);
		return shifted != nil ? [WFFeelDateValue dateOf:shifted] : (id)[NSNull null];
	}
	double seconds = add ? by.seconds : -by.seconds;
	if (WFFeelIsDateTime(when)) {
		return WFSameZone(when, [WFFeelInstant(when) dateByAddingTimeInterval:seconds]);
	}
	/* A date moves by whole days. */
	return [WFFeelDateValue dateOf:[[when startOfDay] dateByAddingTimeInterval:trunc(seconds / 86400) * 86400]];
}

/* What a duration moves: a date, a date and time, a time of day. */
static BOOL
WFIsWhen(id value)
{
	return WFFeelIsDateTime(value) || [value isKindOfClass:[WFFeelDateValue class]]
		|| [value isKindOfClass:[WFFeelTimeValue class]];
}

/* The temporal cases of + - * /; nil when neither side is temporal. */
id
WFFeelTemporalArithmetic(WFFeelOperator op, id a, id b)
{
	if (!WFFeelIsTemporal(a) && !WFFeelIsTemporal(b)) {
		return nil;
	}
	BOOL durationA = [a isKindOfClass:[WFFeelDuration class]];
	BOOL durationB = [b isKindOfClass:[WFFeelDuration class]];
	switch (op) {
	case WFFeelOperatorAdd:
		if (WFIsWhen(a) && durationB) {
			return WFShift(a, b, YES);
		}
		if (durationA && WFIsWhen(b)) {
			return WFShift(b, a, YES);
		}
		/* Fall through to durations. */
	case WFFeelOperatorSubtract:
		if (op == WFFeelOperatorSubtract && WFIsWhen(a) && durationB) {
			return WFShift(a, b, NO);
		}
		if (op == WFFeelOperatorSubtract && WFFeelIsDateTime(a) && WFFeelIsDateTime(b)) {
			return [WFFeelDuration seconds:[WFFeelInstant(a) timeIntervalSinceDate:WFFeelInstant(b)]]
				?: (id)[NSNull null];
		}
		if (op == WFFeelOperatorSubtract && [a isKindOfClass:[WFFeelDateValue class]]
		    && [b isKindOfClass:[WFFeelDateValue class]]) {
			return [WFFeelDuration seconds:[[a startOfDay] timeIntervalSinceDate:[b startOfDay]]]
				?: (id)[NSNull null];
		}
		if (op == WFFeelOperatorSubtract && [a isKindOfClass:[WFFeelTimeValue class]]
		    && [b isKindOfClass:[WFFeelTimeValue class]]) {
			return [WFFeelDuration seconds:[a utcSeconds] - [b utcSeconds]] ?: (id)[NSNull null];
		}
		if (durationA && durationB && [a yearsAndMonths] == [b yearsAndMonths]) {
			int sign = op == WFFeelOperatorAdd ? 1 : -1;
			if ([a yearsAndMonths]) {
				return [WFFeelDuration months:[a months] + sign * [b months]];
			}
			return [WFFeelDuration seconds:[a seconds] + sign * [b seconds]] ?: (id)[NSNull null];
		}
		return [NSNull null];
	case WFFeelOperatorMultiply:
	case WFFeelOperatorDivide: {
		if (durationA && durationB && op == WFFeelOperatorDivide && [a yearsAndMonths] == [b yearsAndMonths]) {
			double x = [a yearsAndMonths] ? (double)[a months] : [a seconds];
			double y = [b yearsAndMonths] ? (double)[b months] : [b seconds];
			return y == 0 ? (id)[NSNull null] : WFFeelNumberResult(WFFeelDecimal([NSNumber numberWithDouble:x / y]));
		}
		WFFeelDuration *duration = durationA ? a : (durationB && op == WFFeelOperatorMultiply ? b : nil);
		id factor = duration == a ? b : a;
		if (duration == nil || !WFFeelIsNumber(factor)) {
			return [NSNull null];
		}
		double f = [factor doubleValue];
		if (op == WFFeelOperatorDivide) {
			if (f == 0) {
				return [NSNull null];
			}
			f = 1 / f;
		}
		if (duration.yearsAndMonths) {
			return [WFFeelDuration months:(long long)floor((double)duration.months * f)];
		}
		return [WFFeelDuration seconds:duration.seconds * f] ?: (id)[NSNull null];
	}
	default:
		return [NSNull null];
	}
}

id
WFFeelTemporalNegate(id value)
{
	if (![value isKindOfClass:[WFFeelDuration class]]) {
		return nil;
	}
	WFFeelDuration *duration = value;
	return duration.yearsAndMonths ? [WFFeelDuration months:-duration.months]
		: [WFFeelDuration seconds:-duration.seconds];
}

#pragma mark - Properties

static NSDecimalNumber *
WFWholeNumber(long long value)
{
	return [NSDecimalNumber decimalNumberWithMantissa:(unsigned long long)llabs(value) exponent:0
	                                       isNegative:value < 0];
}

/* date.year, instant.hour, duration.days: the property, or nil when the
 * value has none of that name. */
id
WFFeelTemporalProperty(id value, NSString *name)
{
	if ([value isKindOfClass:[WFFeelDuration class]]) {
		WFFeelDuration *d = value;
		if (d.yearsAndMonths) {
			NSDictionary *parts = @{ @"years": WFWholeNumber(d.months / 12), @"months": WFWholeNumber(d.months % 12) };
			return [parts objectForKey:name];
		}
		long long whole = (long long)trunc(d.seconds);
		NSDictionary *parts = @{
			@"days": WFWholeNumber(whole / 86400),
			@"hours": WFWholeNumber(whole % 86400 / 3600),
			@"minutes": WFWholeNumber(whole % 3600 / 60),
			@"seconds": WFWholeNumber(whole % 60),
		};
		return [parts objectForKey:name];
	}
	if ([value isKindOfClass:[WFFeelTimeValue class]]) {
		WFFeelTimeValue *t = value;
		long long whole = (long long)floor(t.seconds);
		if ([name isEqualToString:@"time offset"]) {
			return t.offset != nil ? [WFFeelDuration seconds:[t.offset doubleValue]] : (id)[NSNull null];
		}
		if ([name isEqualToString:@"timezone"]) {
			return t.zoneName ?: (id)[NSNull null];
		}
		NSDictionary *parts = @{
			@"hour": WFWholeNumber(whole / 3600),
			@"minute": WFWholeNumber(whole % 3600 / 60),
			@"second": WFWholeNumber(whole % 60),
		};
		return [parts objectForKey:name];
	}
	if (!WFIsWhen(value)) {
		return nil;
	}
	BOOL zoned = [value isKindOfClass:[WFFeelZonedDateTime class]];
	if (zoned && [name isEqualToString:@"time offset"]) {
		return [WFFeelDuration seconds:(double)[((WFFeelZonedDateTime *)value).zone secondsFromGMTForDate:[value instant]]];
	}
	if ([name isEqualToString:@"time offset"] || [name isEqualToString:@"timezone"]) {
		return zoned ? ([value zoneName] ?: (id)[NSNull null]) : (WFFeelIsDateTime(value) ? (id)[NSNull null] : nil);
	}
	NSDate *date = WFFeelIsDateTime(value) ? WFFeelInstant(value) : [value startOfDay];
	NSCalendar *calendar = WFFeelCalendarIn(WFFeelIsDateTime(value) ? WFZoneOf(value) : nil);
	/* ISO weekdays: 1 Monday to 7 Sunday. */
	NSCalendarUnit units = NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay
		| NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond | NSCalendarUnitWeekday;
	NSDateComponents *c = [calendar components:units fromDate:date];
	NSMutableDictionary *parts = [NSMutableDictionary dictionaryWithDictionary:@{
		@"year": WFWholeNumber([c year]),
		@"month": WFWholeNumber([c month]),
		@"day": WFWholeNumber([c day]),
		@"weekday": WFWholeNumber(([c weekday] + 5) % 7 + 1),
	}];
	if (WFFeelIsDateTime(value)) {
		[parts addEntriesFromDictionary:@{
			@"hour": WFWholeNumber([c hour]),
			@"minute": WFWholeNumber([c minute]),
			@"second": WFWholeNumber([c second]),
		}];
	}
	return [parts objectForKey:name];
}

#pragma mark - Functions

WFFeelDateValue *
WFFeelToday(void)
{
	return [WFFeelDateValue dateOf:[NSDate date]];
}

/* What the public API hands out: an NSDate for a date (its midnight, in
 * UTC) and for a date and time with a zone, and ISO-8601 text for a
 * duration and a time of day, in lists and contexts too. */
id
WFFeelPublicValue(id value)
{
	if ([value isKindOfClass:[WFFeelDateValue class]]) {
		return [value startOfDay];
	}
	if ([value isKindOfClass:[WFFeelDuration class]] || [value isKindOfClass:[WFFeelTimeValue class]]) {
		return [value description];
	}
	if ([value isKindOfClass:[WFFeelZonedDateTime class]]) {
		return [value instant];
	}
	if ([value isKindOfClass:[WFFeelRange class]] || [value isKindOfClass:[WFFeelFunctionValue class]]) {
		return value;
	}
	if ([value isKindOfClass:[NSArray class]]) {
		NSMutableArray *items = [NSMutableArray array];
		for (id item in value) {
			[items addObject:WFFeelPublicValue(item)];
		}
		return items;
	}
	if ([value isKindOfClass:[NSDictionary class]]) {
		NSMutableDictionary *entries = [NSMutableDictionary dictionary];
		for (id key in value) {
			[entries setObject:WFFeelPublicValue([value objectForKey:key]) forKey:key];
		}
		return entries;
	}
	return value;
}
