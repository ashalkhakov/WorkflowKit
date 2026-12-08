#import "WFProcessEngine+Internal.h"
#import "WFCommandContext.h"
#import "WFMigration.h"
#import "WFModification.h"
#import "WFEntities.h"
#import "WFTaskQuery+Internal.h"
#import "WFFlowElements.h"
#import "WFProcessDefinition.h"
#import "WFServiceValues.h"

static NSError *
WFServiceError(WFErrorCode code, NSString *message)
{
	return [NSError errorWithDomain:WFErrorDomain
	                           code:code
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}

#pragma mark - Management service

@interface WFJob ()
@property (nonatomic, readwrite, copy) NSString *jobId;
@property (nonatomic, readwrite, copy) NSString *jobType;
@property (nonatomic, readwrite, copy) NSString *activityId;
@property (nonatomic, readwrite, copy) NSString *processInstanceId;
@property (nonatomic, readwrite, copy) NSString *caseExecutionId;
@property (nonatomic, readwrite, copy) NSString *definitionId;
@property (nonatomic, readwrite, copy) NSDate *dueDate;
@property (nonatomic, readwrite) NSInteger retries;
@property (nonatomic, readwrite, copy) NSString *exceptionMessage;
@property (nonatomic, readwrite, getter=isExclusive) BOOL exclusive;
@property (nonatomic, readwrite) int64_t priority;
@property (nonatomic, readwrite, getter=isSuspended) BOOL suspended;
@end

@implementation WFJob

+ (instancetype)wf_jobWithEntity:(WFJobEntity *)entity
{
	WFJob *job = [[WFJob alloc] init];
	job.jobId = entity.jobId;
	job.jobType = entity.jobType;
	job.activityId = entity.activityId;
	job.processInstanceId = entity.processInstanceId;
	job.caseExecutionId = entity.caseExecutionId;
	job.definitionId = entity.definitionId ?: entity.execution.definitionId;
	job.dueDate = entity.dueDate;
	job.retries = entity.retries;
	job.exceptionMessage = entity.exceptionMessage;
	job.exclusive = entity.exclusive;
	job.priority = entity.priority;
	job.suspended = entity.suspended;
	return job;
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<WFJob %@ %@ at %@, %ld left>",
		self.jobType, self.jobId, self.activityId, (long)self.retries];
}

@end

@interface WFIncident ()
@property (nonatomic, readwrite, copy) NSString *incidentId;
@property (nonatomic, readwrite, copy) NSString *incidentType;
@property (nonatomic, readwrite, copy) NSString *message;
@property (nonatomic, readwrite, copy) NSString *activityId;
@property (nonatomic, readwrite, copy) NSString *processInstanceId;
@property (nonatomic, readwrite, copy) NSString *configuration;
@property (nonatomic, readwrite, copy) NSDate *createdAt;
@end

@implementation WFIncident

+ (instancetype)wf_incidentWithEntity:(WFIncidentEntity *)entity
{
	WFIncident *incident = [[WFIncident alloc] init];
	incident.incidentId = entity.incidentId;
	incident.incidentType = entity.incidentType;
	incident.message = entity.message;
	incident.activityId = entity.activityId;
	incident.processInstanceId = entity.processInstanceId;
	incident.configuration = entity.configuration;
	incident.createdAt = entity.createdAt;
	return incident;
}

@end

@implementation WFManagementService
{
	__weak WFProcessEngine *_engine;
}

- (instancetype)initWithProcessEngine:(WFProcessEngine *)engine
{
	self = [super init];
	if (self) {
		_engine = engine;
	}
	return self;
}

- (NSArray<WFJob *> *)jobsMatching:(NSPredicate *)predicate
{
	NSMutableArray *jobs = [NSMutableArray array];
	[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **error) {
		(void)error;
		for (WFJobEntity *entity in [command fetch:@"WFJob"
		                                 predicate:predicate
		                                      sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"dueDate"
		                                                                              ascending:YES] ]
		                                     limit:0]) {
			[jobs addObject:[WFJob wf_jobWithEntity:entity]];
		}
		return YES;
	} error:NULL];
	return jobs;
}

- (NSArray<WFJob *> *)jobsForProcessInstance:(NSString *)processInstanceId
{
	return [self jobsMatching:[NSPredicate predicateWithFormat:@"processInstanceId == %@",
		processInstanceId]];
}

- (NSArray<WFJob *> *)jobsForDefinition:(NSString *)definitionId
{
	return [self jobsMatching:[NSPredicate predicateWithFormat:@"definitionId == %@",
		definitionId]];
}

- (NSArray<WFJob *> *)jobsForCaseExecution:(NSString *)caseExecutionId
{
	return [self jobsMatching:[NSPredicate predicateWithFormat:@"caseExecutionId == %@",
		caseExecutionId ?: @""]];
}

- (WFJob *)jobWithId:(NSString *)jobId
{
	return [[self jobsMatching:[NSPredicate predicateWithFormat:@"jobId == %@", jobId]] lastObject];
}

- (NSError *)noJob:(NSString *)jobId
{
	return WFServiceError(WFErrorUnknownElement,
		[NSString stringWithFormat:@"no job %@", jobId]);
}

- (BOOL)executeJob:(NSString *)jobId error:(NSError **)error
{
	WFJob *job = jobId == nil ? nil : [self jobWithId:jobId];
	if (job == nil) {
		if (error != NULL) {
			*error = [self noJob:jobId];
		}
		return NO;
	}
	if (job.isSuspended) {
		if (error != NULL) {
			*error = WFServiceError(WFErrorSuspended,
				[NSString stringWithFormat:@"job %@ is suspended", jobId]);
		}
		return NO;
	}
	WFProcessEngine *engine = _engine;
	__block BOOL ok = NO;
	__block NSError *localError = nil;
	/* On the instance's queue, so it does not run beside the instance's
	 * other work. */
	dispatch_sync([engine wf_queueFor:job.processInstanceId ?: job.jobId], ^{
		NSError *jobError = nil;
		ok = [engine wf_runJob:jobId force:YES error:&jobError];
		localError = jobError;
	});
	if (!ok && error != NULL) {
		*error = localError;
	}
	return ok;
}

- (BOOL)setRetries:(NSInteger)retries forJob:(NSString *)jobId error:(NSError **)error
{
	WFProcessEngine *engine = _engine;
	return [engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		WFJobEntity *job = [[command fetch:@"WFJob"
		                         predicate:[NSPredicate predicateWithFormat:@"jobId == %@", jobId ?: @""]
		                              sort:nil
		                             limit:1] lastObject];
		if (job == nil) {
			if (commandError != NULL) {
				*commandError = [self noJob:jobId];
			}
			return NO;
		}
		job.retries = (int32_t)MAX(retries, 0);
		if (retries > 0) {
			[command resolveIncidentsFor:jobId];
		}
		NSString *processInstanceId = job.processInstanceId;
		NSDate *due = job.dueDate;
		BOOL exclusive = job.exclusive;
		[command afterCommit:^{
			[engine wf_jobCreated:jobId processInstanceId:processInstanceId
			              dueDate:due exclusive:exclusive];
		}];
		return YES;
	} error:error];
}

- (NSArray<WFIncident *> *)incidentsForProcessInstance:(NSString *)processInstanceId
{
	NSMutableArray *incidents = [NSMutableArray array];
	[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **error) {
		(void)error;
		for (WFIncidentEntity *entity in [command fetch:@"WFIncident"
		                                      predicate:[NSPredicate predicateWithFormat:
		                                          @"processInstanceId == %@", processInstanceId]
		                                           sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"createdAt"
		                                                                                   ascending:YES] ]
		                                          limit:0]) {
			[incidents addObject:[WFIncident wf_incidentWithEntity:entity]];
		}
		return YES;
	} error:NULL];
	return incidents;
}

@end
