#import "WFEntities.h"
#include <string.h>

NSString * const WFEventTypeMessage = @"message";
NSString * const WFEventTypeSignal = @"signal";
NSString * const WFEventTypeConditional = @"conditional";
NSString * const WFEventTypeTimerStart = @"timer-start";
NSString * const WFEventTypeCompensate = @"compensate";
NSString * const WFEventTypeCompensating = @"compensating";
NSString * const WFJobTypeTimerName = @"timer";
NSString * const WFJobTypeTimerStartName = @"timer-start";
NSString * const WFJobTypeAsyncBeforeName = @"async-before";
NSString * const WFJobTypeAsyncAfterName = @"async-after";
NSString * const WFJobTypeCaseTimerName = @"case-timer";
NSString * const WFIncidentTypeFailedJobName = @"failedJob";
NSString * const WFIncidentTypeFailedExternalTaskName = @"failedExternalTask";
NSString * const WFHistoricStateActive = @"ACTIVE";
NSString * const WFHistoricStateCompleted = @"COMPLETED";
NSString * const WFHistoricStateInternallyTerminated = @"INTERNALLY_TERMINATED";
NSString * const WFHistoricStateExternallyTerminated = @"EXTERNALLY_TERMINATED";

@implementation WFExecutionEntity

- (BOOL)isProcessInstance
{
	return self.parent == nil && self.eventScopeParent == nil;
}

- (WFExecutionEntity *)processInstance
{
	WFExecutionEntity *execution = self;
	while (execution.parent != nil) {
		execution = execution.parent;
	}
	return execution;
}

- (WFExecutionEntity *)scopeExecution
{
	WFExecutionEntity *execution = self;
	while (!execution.isScope && execution.parent != nil) {
		execution = execution.parent;
	}
	return execution;
}

- (NSArray<WFExecutionEntity *> *)concurrentChildren
{
	NSMutableArray *result = [NSMutableArray array];
	for (WFExecutionEntity *child in self.children) {
		/* A deleted child stays in the set until pending changes are
		 * processed. */
		if (child.isConcurrent && ![child isDeleted]) {
			[result addObject:child];
		}
	}
	/* A stable order, so behaviour does not depend on set iteration. */
	[result sortUsingDescriptors:@[ [NSSortDescriptor
		sortDescriptorWithKey:@"executionId" ascending:YES] ]];
	return result;
}

- (WFVariableEntity *)localVariableNamed:(NSString *)name
{
	for (WFVariableEntity *variable in self.variables) {
		if (![variable isDeleted] && [variable.name isEqualToString:name]) {
			return variable;
		}
	}
	return nil;
}

- (NSDictionary<NSString *, id> *)localVariables
{
	NSMutableDictionary *local = [NSMutableDictionary dictionary];
	for (WFVariableEntity *variable in self.variables) {
		if (![variable isDeleted]) {
			[local setObject:[variable wf_value] ?: [NSNull null] forKey:variable.name];
		}
	}
	return local;
}

- (NSArray<WFExecutionEntity *> *)subtree
{
	NSMutableArray *all = [NSMutableArray array];
	NSMutableArray *pending = [NSMutableArray arrayWithObject:self];
	while ([pending count] > 0) {
		WFExecutionEntity *execution = [pending lastObject];
		[pending removeLastObject];
		if ([execution isDeleted] || [execution managedObjectContext] == nil) {
			continue;
		}
		[all addObject:execution];
		[pending addObjectsFromArray:[execution.children allObjects]];
	}
	return all;
}

- (WFExecutionEntity *)executionOfActivityInstance:(NSString *)activityInstanceId
{
	for (WFExecutionEntity *execution in [self subtree]) {
		if (execution.activityId != nil && [execution.activityInstanceId isEqualToString:activityInstanceId]
		    && ![execution.parent.activityInstanceId isEqualToString:activityInstanceId]) {
			return execution;
		}
	}
	return nil;
}

- (BOOL)isInstanceOf:(NSString *)activityId
{
	return self.isScope && self.parent.isMultiInstanceBody && [self.parent.activityId isEqualToString:activityId];
}

- (NSArray<WFEventSubscriptionEntity *> *)subscriptionsOfType:(NSString *)eventType
{
	NSMutableArray *found = [NSMutableArray array];
	for (WFEventSubscriptionEntity *subscription in self.eventSubscriptions) {
		if (![subscription isDeleted] && [subscription.eventType isEqualToString:eventType]) {
			[found addObject:subscription];
		}
	}
	return [found sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"sequence"
	                                                                            ascending:NO] ]];
}

- (WFExecutionEntity *)eventScopeWithId:(NSString *)executionId
{
	for (WFExecutionEntity *at = self; at != nil; at = at.parent) {
		for (WFExecutionEntity *eventScope in at.eventScopes) {
			if (![eventScope isDeleted] && [eventScope.executionId isEqualToString:executionId]) {
				return eventScope;
			}
		}
	}
	return nil;
}

- (BOOL)isWaitingFor:(NSString *)activityId
{
	for (WFEventSubscriptionEntity *subscription in self.eventSubscriptions) {
		if (![subscription isDeleted] && [subscription.activityId isEqualToString:activityId]) {
			return YES;
		}
	}
	for (WFJobEntity *job in self.jobs) {
		if (![job isDeleted] && [job.jobType isEqualToString:WFJobTypeTimer]
		    && [job.activityId isEqualToString:activityId]) {
			return YES;
		}
	}
	return NO;
}

- (BOOL)isUnderActivityInstance:(NSString *)activityInstanceId
{
	for (WFExecutionEntity *scope = self; scope != nil; scope = scope.parent) {
		if ([scope.activityInstanceId isEqualToString:activityInstanceId]) {
			return YES;
		}
	}
	return NO;
}

@end

BOOL
WFIsBooleanNumber(NSNumber *number)
{
	/* true and false: NSNumber's two shared instances, or a number made from
	 * a BOOL or a char, told by its type -- except where BOOL is an int
	 * (Windows), whose type is every int's: there only the instances are. */
	if (number == (id)@YES || number == (id)@NO) {
		return YES;
	}
	const char *type = [number objCType];
	return (strcmp(@encode(BOOL), @encode(int)) != 0 && strcmp(type, @encode(BOOL)) == 0)
		|| strcmp(type, @encode(char)) == 0 || strcmp(type, "B") == 0;
}

BOOL
WFIsIntegerNumber(NSNumber *number)
{
	const char *type = [number objCType];
	return strcmp(type, @encode(double)) != 0 && strcmp(type, @encode(float)) != 0;
}

@implementation NSManagedObject (WFTypedValue)

- (id)wf_value
{
	switch ([[self valueForKey:@"type"] shortValue]) {
	case WFVariableTypeString:
		return [self valueForKey:@"textValue"];
	case WFVariableTypeBoolean:
		return [NSNumber numberWithBool:[[self valueForKey:@"truthValue"] boolValue]];
	case WFVariableTypeInteger:
		return [NSNumber numberWithLongLong:[[self valueForKey:@"wholeNumber"] longLongValue]];
	case WFVariableTypeDouble:
		return [NSNumber numberWithDouble:[[self valueForKey:@"realNumber"] doubleValue]];
	case WFVariableTypeDate:
		return [self valueForKey:@"dateTime"];
	case WFVariableTypeBytes:
		return [self valueForKey:@"bytesValue"];
	case WFVariableTypeJSON: {
		NSData *data = [[self valueForKey:@"jsonText"] dataUsingEncoding:NSUTF8StringEncoding];
		return data == nil ? nil
			: [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
	}
	default:
		return [NSNull null];
	}
}

- (BOOL)wf_setValue:(id)value
{
	WFVariableType type = WFVariableTypeNull;
	NSString *text = nil;
	NSString *json = nil;
	NSNumber *wholeNumber = nil;
	NSNumber *realNumber = nil;
	NSNumber *truth = nil;
	NSDate *date = nil;
	NSData *bytes = nil;
	if (value == nil || value == [NSNull null]) {
		type = WFVariableTypeNull;
	} else if ([value isKindOfClass:[NSString class]]) {
		type = WFVariableTypeString;
		text = value;
	} else if ([value isKindOfClass:[NSNumber class]]) {
		if (WFIsBooleanNumber(value)) {
			type = WFVariableTypeBoolean;
			truth = [NSNumber numberWithBool:[value boolValue]];
		} else if (WFIsIntegerNumber(value)) {
			/* Exact in one column, and a number like any other in the one
			 * every number is compared in. */
			type = WFVariableTypeInteger;
			wholeNumber = [NSNumber numberWithLongLong:[value longLongValue]];
			realNumber = [NSNumber numberWithDouble:[value doubleValue]];
		} else {
			type = WFVariableTypeDouble;
			realNumber = [NSNumber numberWithDouble:[value doubleValue]];
		}
	} else if ([value isKindOfClass:[NSDate class]]) {
		type = WFVariableTypeDate;
		date = value;
	} else if ([value isKindOfClass:[NSData class]]) {
		type = WFVariableTypeBytes;
		bytes = value;
	} else if (([value isKindOfClass:[NSArray class]]
	            || [value isKindOfClass:[NSDictionary class]])
	           && [NSJSONSerialization isValidJSONObject:value]) {
		type = WFVariableTypeJSON;
		NSData *data = [NSJSONSerialization dataWithJSONObject:value options:0 error:NULL];
		if (data == nil) {
			return NO;
		}
		json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
	} else {
		return NO;
	}
	[self setValue:[NSNumber numberWithShort:type] forKey:@"type"];
	[self setValue:text forKey:@"textValue"];
	[self setValue:json forKey:@"jsonText"];
	[self setValue:wholeNumber forKey:@"wholeNumber"];
	[self setValue:realNumber forKey:@"realNumber"];
	[self setValue:truth forKey:@"truthValue"];
	[self setValue:date forKey:@"dateTime"];
	[self setValue:bytes forKey:@"bytesValue"];
	return YES;
}

@end

NSString * const WFIdentityLinkCandidate = @"candidate";
NSString * const WFIdentityLinkStarter = @"starter";

