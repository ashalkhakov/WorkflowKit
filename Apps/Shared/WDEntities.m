#import "WDEntities.h"
#import "WDSession.h"
#import "WDForm.h"
#if __has_include(<ODataIncrementalStore/ODataIncrementalStore.h>)
#import <ODataIncrementalStore/ODataIncrementalStore.h>
#else
#import "ODataIncrementalStore.h"
#endif

NSDictionary *
WDEntityClasses(void)
{
	return @{ @"WFVariable": @"WDVariable", @"WFHistoricVariableUpdate": @"WDVariable",
	          @"WFHistoricVariable": @"WDVariable",
	          @"WFDefinitionRecord": @"WDDefinition", @"WFExecution": @"WDExecution",
	          @"WFHistoricProcessInstance": @"WDHistoricInstance",
	          @"WFIncident": @"WDIncident", @"WFHistoricIncident": @"WDIncident",
	          @"WFJob": @"WDJob", @"WFTask": @"WDTask" };
}

static NSError *
WDError(NSString *message)
{
	return [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}

/* The rows of the entity the predicate picks. */
static void
WDFetch(WDSession *session, NSString *entity, NSPredicate *predicate, WDRows completion)
{
	NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:entity];
	[fetch setPredicate:predicate];
	[session fetch:fetch completion:completion];
}

/* The API's operation on the row, or unbound with row nil. */
static void
WDInvoke(WDSession *session, NSString *operation, NSManagedObject *row, NSDictionary *parameters, WDDone done)
{
	[session invoke:operation on:row parameters:parameters completion:^(id result, NSError *error) {
		done(error);
	}];
}

#pragma mark - Variables

@implementation WDVariable

+ (NSSet *)keyPathsForValuesAffectingDisplayValue
{
	return [NSSet setWithObjects:@"textValue", @"jsonText", @"realNumber", @"wholeNumber", @"truthValue",
		@"dateTime", @"bytesValue", nil];
}

- (id)displayValue
{
	for (NSString *key in @[ @"textValue", @"jsonText", @"wholeNumber", @"realNumber", @"dateTime" ]) {
		id value = [self valueForKey:key];
		if (value != nil) {
			return value;
		}
	}
	id truth = [self valueForKey:@"truthValue"];
	if (truth != nil) {
		return [truth boolValue] ? @"true" : @"false";
	}
	NSData *bytes = [self valueForKey:@"bytesValue"];
	return bytes != nil ? [NSString stringWithFormat:@"%lu bytes", (unsigned long)[bytes length]] : nil;
}

+ (NSArray<WDVariable *> *)lastValuesOf:(NSArray<WDVariable *> *)updates
{
	NSMutableDictionary *last = [NSMutableDictionary dictionary];
	for (WDVariable *update in updates) {
		NSString *name = [update valueForKey:@"name"];
		WDVariable *known = name != nil ? [last objectForKey:name] : nil;
		if (name != nil && (known == nil || [[update valueForKey:@"sequence"] compare:[known valueForKey:@"sequence"]]
		                                      == NSOrderedDescending)) {
			[last setObject:update forKey:name];
		}
	}
	return [last allValues];
}

@end

#pragma mark - Details and marks

@implementation WDInstanceDetails

+ (void)readOf:(NSString *)processInstanceId
       running:(BOOL)running
            in:(WDSession *)session
    completion:(void (^)(WDInstanceDetails *details))completion
{
	WDInstanceDetails *details = [[WDInstanceDetails alloc] init];
	NSArray *lists = running
		? @[ @[ @"variables", @"WFVariable" ], @[ @"activities", @"WFHistoricActivityInstance" ],
		     @[ @"incidents", @"WFIncident" ], @[ @"jobs", @"WFJob" ] ]
		: @[ @[ @"variables", @"WFHistoricVariableUpdate" ], @[ @"activities", @"WFHistoricActivityInstance" ],
		     @[ @"incidents", @"WFHistoricIncident" ] ];
	if (!running) {
		details->_jobs = @[];
	}
	NSPredicate *predicate = [NSPredicate predicateWithFormat:@"processInstanceId == %@", processInstanceId];
	__block NSUInteger pending = [lists count];
	for (NSArray *list in lists) {
		NSString *key = [list firstObject];
		WDFetch(session, [list lastObject], predicate, ^(NSArray *rows, NSError *error) {
			if (rows == nil && details->_unread == nil) {
				details->_unread = key;
				details->_error = error;
			}
			if ([[list lastObject] isEqualToString:@"WFHistoricVariableUpdate"]) {
				rows = [WDVariable lastValuesOf:rows];
			}
			[details setValue:rows ?: @[] forKey:key];
			if (--pending == 0) {
				completion(details);
			}
		});
	}
}

- (void)setValue:(id)value forKey:(NSString *)key
{
	if ([key isEqualToString:@"variables"]) {
		_variables = [value copy];
	} else if ([key isEqualToString:@"activities"]) {
		_activities = [value copy];
	} else if ([key isEqualToString:@"incidents"]) {
		_incidents = [value copy];
	} else if ([key isEqualToString:@"jobs"]) {
		_jobs = [value copy];
	} else {
		[super setValue:value forKey:key];
	}
}

@end

@implementation WDMarks

+ (instancetype)marksOfActivities:(NSArray *)activities incidents:(NSArray *)incidents
{
	WDMarks *marks = [[WDMarks alloc] init];
	NSCountedSet *active = [NSCountedSet set], *failing = [NSCountedSet set];
	NSMutableSet *finished = [NSMutableSet set];
	for (NSManagedObject *activity in activities) {
		NSString *activityId = [activity valueForKey:@"activityId"];
		if (activityId == nil) {
			continue;
		}
		if ([activity valueForKey:@"endTime"] == nil) {
			[active addObject:activityId];
		} else if (![[activity valueForKey:@"canceled"] boolValue]) {
			[finished addObject:activityId];
		}
	}
	for (NSManagedObject *incident in incidents) {
		if ([incident valueForKey:@"activityId"] != nil) {
			[failing addObject:[incident valueForKey:@"activityId"]];
		}
	}
	marks->_active = active;
	marks->_finished = finished;
	marks->_incidents = failing;
	return marks;
}

@end

#pragma mark - Definitions and instances

@implementation WDSuspendable

+ (NSSet *)keyPathsForValuesAffectingState
{
	return [NSSet setWithObject:@"suspended"];
}

- (NSString *)state
{
	return [[self valueForKey:@"suspended"] boolValue] ? @"Suspended" : @"Active";
}

- (NSDate *)startTime
{
	return nil;
}

- (NSDate *)endTime
{
	return nil;
}

/* What suspending or activating it passes the API. */
- (NSDictionary *)suspensionParameters
{
	return nil;
}

- (void)suspendIn:(WDSession *)session done:(WDDone)done
{
	WDInvoke(session, @"Suspend", self, [self suspensionParameters], done);
}

- (void)activateIn:(WDSession *)session done:(WDDone)done
{
	WDInvoke(session, @"Activate", self, [self suspensionParameters], done);
}

@end

@implementation WDDefinition

- (NSString *)displayName
{
	return [self valueForKey:@"name"] ?: [self valueForKey:@"key"];
}

- (NSDictionary *)suspensionParameters
{
	return @{ @"IncludeInstances": @YES };
}

+ (void)allIn:(WDSession *)session completion:(WDRows)completion
{
	WDFetch(session, @"WFDefinitionRecord", nil, completion);
}

+ (NSArray<WDDefinition *> *)latestOf:(NSArray<WDDefinition *> *)definitions
{
	NSMutableDictionary *latest = [NSMutableDictionary dictionary];
	for (WDDefinition *definition in definitions) {
		NSString *key = [definition valueForKey:@"key"];
		WDDefinition *seen = [latest objectForKey:key];
		if (seen == nil || [[seen valueForKey:@"version"] compare:[definition valueForKey:@"version"]] == NSOrderedAscending) {
			[latest setObject:definition forKey:key];
		}
	}
	return [latest allValues];
}

+ (void)deploy:(NSDictionary<NSString *, NSString *> *)resources
         named:(NSString *)name
            in:(WDSession *)session
    completion:(void (^)(id deployment, NSError *error))completion
{
	[session invoke:@"Deploy" on:nil parameters:@{ @"Name": name ?: @"deployment", @"Resources": resources }
	     completion:completion];
}

- (void)instancesIn:(WDSession *)session shown:(WDInstancesShown)shown completion:(WDRows)completion
{
	NSString *definitionId = [self valueForKey:@"definitionId"];
	WDFetch(session, shown == WDInstancesRunning ? @"WFExecution" : @"WFHistoricProcessInstance",
	        shown == WDInstancesFinished
	            ? [NSPredicate predicateWithFormat:@"definitionId == %@ AND endTime != nil", definitionId]
	            : [NSPredicate predicateWithFormat:@"definitionId == %@", definitionId],
	        completion);
}

- (void)bpmnIn:(WDSession *)session completion:(void (^)(NSXMLDocument *bpmn, NSError *error))completion
{
	[session invoke:@"Bpmn" on:self parameters:nil completion:^(id result, NSError *error) {
		NSXMLDocument *document = [result isKindOfClass:[NSString class]]
			? [[NSXMLDocument alloc] initWithXMLString:result options:0 error:&error] : nil;
		completion(document, document != nil ? nil : error ?: WDError(@"the server sent no BPMN"));
	}];
}

- (void)marksOfRunningIn:(WDSession *)session completion:(void (^)(WDMarks *marks, NSError *error))completion
{
	WDFetch(session, @"WFExecution", [NSPredicate predicateWithFormat:@"definitionId == %@",
		[self valueForKey:@"definitionId"]], ^(NSArray *executions, NSError *executionsError) {
		NSArray *ids = [executions valueForKey:@"executionId"];
		if ([ids count] == 0) {
			completion([WDMarks marksOfActivities:@[] incidents:@[]], executionsError);
			return;
		}
		WDFetch(session, @"WFHistoricActivityInstance",
		        [NSPredicate predicateWithFormat:@"processInstanceId IN %@ AND endTime == nil", ids],
		        ^(NSArray *activities, NSError *activitiesError) {
			WDFetch(session, @"WFIncident", [NSPredicate predicateWithFormat:@"processInstanceId IN %@", ids],
			        ^(NSArray *incidents, NSError *incidentsError) {
				completion([WDMarks marksOfActivities:activities ?: @[] incidents:incidents ?: @[]],
				           activitiesError ?: incidentsError);
			});
		});
	});
}

- (void)startFormIn:(WDSession *)session completion:(void (^)(WDForm *form, NSError *error))completion
{
	NSString *definitionId = [self valueForKey:@"definitionId"];
	NSString *key = [self valueForKey:@"key"];
	[session perform:^id(NSManagedObjectContext *context, NSError **error) {
		NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:@"WFFormRecord"];
		[fetch setPredicate:[NSPredicate predicateWithFormat:@"definitionId == %@ AND startForm == %@",
			definitionId, @YES]];
		[fetch setFetchLimit:1];
		NSArray *forms = [context executeFetchRequest:fetch error:error];
		if (forms == nil) {
			return nil;
		}
		NSString *document = [[forms firstObject] valueForKey:@"document"];
		if (document == nil) {
			return [NSNull null];
		}
		ODataOperationCall *call = [ODataOperationCall callOfOperation:@"StartFormInstance" inContext:context];
		call.parameters = @{ @"Key": key };
		id instance = [call invoke:error];
		return instance != nil
			? [[WDForm alloc] initWithDocument:document instance:[instance isKindOfClass:[NSString class]] ? instance : @""]
			: nil;
	} completion:^(id form, NSError *error) {
		completion([form isKindOfClass:[WDForm class]] ? form : nil, error);
	}];
}

- (void)startIn:(WDSession *)session
    businessKey:(NSString *)businessKey
   formInstance:(NSString *)instance
           done:(WDDone)done
{
	NSMutableDictionary *parameters = [NSMutableDictionary dictionaryWithObject:[self valueForKey:@"key"]
	                                                                     forKey:@"Key"];
	if ([businessKey length] > 0) {
		[parameters setObject:businessKey forKey:@"BusinessKey"];
	}
	if (instance != nil) {
		[parameters setObject:instance forKey:@"Instance"];
	}
	WDInvoke(session, instance != nil ? @"SubmitStartForm" : @"StartProcessInstance", nil, parameters, done);
}

@end

/* Its details as an instance running or not reads them. */
static void
WDReadDetails(id<WDInstance> instance, WDSession *session, void (^completion)(WDInstanceDetails *))
{
	[WDInstanceDetails readOf:instance.executionId running:instance.isRunning in:session completion:completion];
}

@implementation WDExecution

/* The model's own attribute, read as Core Data would. */
- (NSString *)executionId
{
	[self willAccessValueForKey:@"executionId"];
	NSString *executionId = [self primitiveValueForKey:@"executionId"];
	[self didAccessValueForKey:@"executionId"];
	return executionId;
}

- (NSString *)displayName
{
	return [self valueForKey:@"businessKey"] ?: [self executionId];
}

- (BOOL)isRunning
{
	return YES;
}

- (void)executionIn:(WDSession *)session completion:(void (^)(WDExecution *execution, NSError *error))completion
{
	completion(self, nil);
}

- (void)detailsIn:(WDSession *)session completion:(void (^)(WDInstanceDetails *details))completion
{
	WDReadDetails(self, session, completion);
}

- (void)cancelIn:(WDSession *)session reason:(NSString *)reason done:(WDDone)done
{
	WDInvoke(session, @"Cancel", self, reason != nil ? @{ @"Reason": reason } : nil, done);
}

@end

@implementation WDHistoricInstance

+ (NSSet *)keyPathsForValuesAffectingExecutionId
{
	return [NSSet setWithObject:@"processInstanceId"];
}

- (NSString *)executionId
{
	return [self valueForKey:@"processInstanceId"];
}

- (NSString *)displayName
{
	return [self valueForKey:@"businessKey"] ?: [self executionId];
}

- (NSString *)state
{
	[self willAccessValueForKey:@"state"];
	NSString *raw = [self primitiveValueForKey:@"state"];
	[self didAccessValueForKey:@"state"];
	NSDictionary *words = @{ @"ACTIVE": @"Active", @"SUSPENDED": @"Suspended", @"COMPLETED": @"Completed",
	                         @"EXTERNALLY_TERMINATED": @"Canceled", @"INTERNALLY_TERMINATED": @"Terminated" };
	return [words objectForKey:raw ?: @""] ?: [raw capitalizedString];
}

- (BOOL)isRunning
{
	return [self valueForKey:@"endTime"] == nil;
}

- (void)executionIn:(WDSession *)session completion:(void (^)(WDExecution *execution, NSError *error))completion
{
	if (![self isRunning]) {
		completion(nil, WDError(@"The instance is no longer running."));
		return;
	}
	WDFetch(session, @"WFExecution", [NSPredicate predicateWithFormat:@"executionId == %@", [self executionId]],
	        ^(NSArray *rows, NSError *error) {
		WDExecution *execution = [rows firstObject];
		completion(execution, execution != nil ? nil : error ?: WDError(@"The instance is no longer running."));
	});
}

- (void)detailsIn:(WDSession *)session completion:(void (^)(WDInstanceDetails *details))completion
{
	WDReadDetails(self, session, completion);
}

@end

#pragma mark - Incidents and jobs

@implementation WDIncident

- (BOOL)isRetryable
{
	NSString *type = [self valueForKey:@"incidentType"];
	return [[[self entity] name] isEqualToString:@"WFIncident"]
		&& ([type isEqualToString:@"failedJob"] || [type isEqualToString:@"failedExternalTask"]);
}

/* The incident names what failed by its id: a job's, or an external
 * task's. */
- (void)retryIn:(WDSession *)session done:(WDDone)done
{
	NSString *failed = [self valueForKey:@"configuration"];
	if (![self isRetryable] || failed == nil) {
		done(WDError(@"The incident cannot be retried."));
		return;
	}
	BOOL job = [[self valueForKey:@"incidentType"] isEqualToString:@"failedJob"];
	WDFetch(session, job ? @"WFJob" : @"WFExternalTask",
	        [NSPredicate predicateWithFormat:job ? @"jobId == %@" : @"externalTaskId == %@", failed],
	        ^(NSArray *rows, NSError *error) {
		NSManagedObject *target = [rows firstObject];
		if (target == nil) {
			done(error ?: WDError(job ? @"The job is no longer there." : @"The external task is no longer there."));
			return;
		}
		WDInvoke(session, @"SetRetries", target, @{ @"Retries": @1 }, done);
	});
}

@end

@implementation WDJob

- (void)retryIn:(WDSession *)session done:(WDDone)done
{
	WDInvoke(session, @"SetRetries", self, @{ @"Retries": @1 }, done);
}

@end

#pragma mark - Tasks

@implementation WDTask

+ (NSSet *)keyPathsForValuesAffectingIsClaimed
{
	return [NSSet setWithObject:@"assignee"];
}

- (NSString *)displayName
{
	return [self valueForKey:@"name"] ?: [self valueForKey:@"taskDefinitionKey"];
}

- (BOOL)isClaimed
{
	return [self valueForKey:@"assignee"] != nil;
}

+ (void)allIn:(WDSession *)session completion:(WDRows)completion
{
	NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:@"WFTask"];
	[fetch setRelationshipKeyPathsForPrefetching:@[ @"processInstance" ]];
	[session fetch:fetch completion:completion];
}

- (void)claimIn:(WDSession *)session done:(WDDone)done
{
	WDInvoke(session, @"Claim", self, nil, done);
}

- (void)unclaimIn:(WDSession *)session done:(WDDone)done
{
	WDInvoke(session, @"Unclaim", self, nil, done);
}

- (void)completeIn:(WDSession *)session done:(WDDone)done
{
	WDInvoke(session, @"Complete", self, nil, done);
}

- (void)formIn:(WDSession *)session completion:(void (^)(WDForm *form, NSError *error))completion
{
	NSManagedObjectID *taskID = [self objectID];
	[session perform:^id(NSManagedObjectContext *context, NSError **error) {
		NSManagedObject *row = [context existingObjectWithID:taskID error:error];
		if (row == nil) {
			return nil;
		}
		NSString *document = [[row valueForKey:@"form"] valueForKey:@"document"];
		if (document == nil) {
			return [NSNull null];
		}
		id instance = [[ODataOperationCall callOfOperation:@"FormInstance" onObject:row] invoke:error];
		return instance != nil
			? [[WDForm alloc] initWithDocument:document instance:[instance isKindOfClass:[NSString class]] ? instance : @""]
			: nil;
	} completion:^(id form, NSError *error) {
		completion([form isKindOfClass:[WDForm class]] ? form : nil, error);
	}];
}

- (void)submitForm:(NSString *)instance in:(WDSession *)session done:(WDDone)done
{
	WDInvoke(session, @"SubmitForm", self, @{ @"Instance": instance }, done);
}

@end
