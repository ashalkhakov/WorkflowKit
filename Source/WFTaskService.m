#import "WFProcessEngine+Internal.h"
#import "WFCaseRuntime.h"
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

#pragma mark - Task service

@implementation WFTaskService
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

- (NSArray<WFWorkItem *> *)tasksMatching:(NSPredicate *)predicate
{
	NSMutableArray *tasks = [NSMutableArray array];
	[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **error) {
		(void)error;
		for (WFTaskEntity *entity in [command fetch:@"WFTask"
		                                  predicate:predicate
		                                       sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"createdAt"
		                                                                               ascending:YES] ]
		                                      limit:0]) {
			[tasks addObject:[WFWorkItem wf_workItemWithEntity:entity]];
		}
		return YES;
	} error:NULL];
	return tasks;
}

/* The query's fetch of WFTask rows, in the command; nil, with an error. */
- (NSFetchRequest *)fetchOf:(WFTaskQuery *)query command:(WFCommandContext *)command error:(NSError **)error
{
	NSArray *definitionIds = nil;
	NSString *key = query.wf_processDefinitionKey;
	if (key != nil) {
		definitionIds = [[command fetch:@"WFDefinitionRecord"
		                      predicate:[NSPredicate predicateWithFormat:@"key == %@", key]
		                           sort:nil
		                          limit:0] valueForKey:@"definitionId"];
	}
	NSPredicate *predicate = [query wf_predicateWithDefinitionIds:definitionIds error:error];
	if (predicate == nil) {
		return nil;
	}
	NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:@"WFTask"];
	[fetch setPredicate:predicate];
	[fetch setSortDescriptors:[query wf_sortDescriptors]];
	return fetch;
}

- (NSArray<WFWorkItem *> *)tasksMatching:(WFTaskQuery *)query
                                   first:(NSUInteger)first
                                     max:(NSUInteger)max
                                   error:(NSError **)error
{
	NSMutableArray *tasks = [NSMutableArray array];
	BOOL found = [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		NSFetchRequest *fetch = [self fetchOf:query command:command error:commandError];
		if (fetch == nil) {
			return NO;
		}
		[fetch setFetchOffset:first];
		[fetch setFetchLimit:max];
		NSArray *rows = [command.context executeFetchRequest:fetch error:commandError];
		if (rows == nil) {
			return NO;
		}
		for (WFTaskEntity *entity in rows) {
			[tasks addObject:[WFWorkItem wf_workItemWithEntity:entity]];
		}
		return YES;
	} error:error];
	return found ? tasks : nil;
}

- (NSUInteger)countOfTasksMatching:(WFTaskQuery *)query error:(NSError **)error
{
	__block NSUInteger count = NSNotFound;
	[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		NSFetchRequest *fetch = [self fetchOf:query command:command error:commandError];
		if (fetch == nil) {
			return NO;
		}
		[fetch setSortDescriptors:nil];
		count = [command.context countForFetchRequest:fetch error:commandError];
		return count != NSNotFound;
	} error:error];
	return count;
}

- (WFWorkItem *)taskWithId:(NSString *)taskId error:(NSError **)error
{
	WFWorkItem *task = [[self tasksMatching:[NSPredicate predicateWithFormat:@"taskId == %@", taskId]]
		lastObject];
	if (task == nil && error != NULL) {
		*error = WFServiceError(WFErrorUnknownElement,
			[NSString stringWithFormat:@"no open task %@", taskId]);
	}
	return task;
}

- (NSArray<WFWorkItem *> *)tasksForProcessInstance:(NSString *)processInstanceId
{
	return [self tasksMatching:[NSPredicate predicateWithFormat:@"processInstanceId == %@",
		processInstanceId]];
}

- (NSArray<WFWorkItem *> *)tasksForCaseInstance:(NSString *)caseInstanceId
{
	return [self tasksMatching:[NSPredicate predicateWithFormat:@"caseInstanceId == %@", caseInstanceId ?: @""]];
}

- (NSArray<WFWorkItem *> *)tasksForAssignee:(NSString *)assignee
{
	return [self tasksMatching:[NSPredicate predicateWithFormat:@"assignee == %@", assignee]];
}

/* Unclaimed tasks with a candidate link matching the predicate. */
- (NSArray<WFWorkItem *> *)unclaimedTasksLinked:(NSPredicate *)links
{
	NSMutableArray *tasks = [NSMutableArray array];
	[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **error) {
		(void)error;
		NSMutableSet *taskIds = [NSMutableSet set];
		for (WFIdentityLinkEntity *link in [command fetch:@"WFIdentityLink" predicate:links sort:nil limit:0]) {
			if (link.task.taskId != nil) {
				[taskIds addObject:link.task.taskId];
			}
		}
		if ([taskIds count] == 0) {
			return YES;
		}
		for (WFTaskEntity *entity in [command fetch:@"WFTask"
		                                  predicate:[NSPredicate predicateWithFormat:
		                                      @"taskId IN %@ AND assignee == nil", [taskIds allObjects]]
		                                       sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"createdAt"
		                                                                               ascending:YES] ]
		                                      limit:0]) {
			[tasks addObject:[WFWorkItem wf_workItemWithEntity:entity]];
		}
		return YES;
	} error:NULL];
	return tasks;
}

- (NSArray<WFWorkItem *> *)tasksForCandidateUser:(NSString *)userId groups:(NSArray<NSString *> *)groupIds
{
	return [self unclaimedTasksLinked:[NSPredicate predicateWithFormat:
		@"type == %@ AND (userId == %@ OR groupId IN %@)", WFIdentityLinkCandidate, userId ?: @"",
		groupIds ?: @[]]];
}

- (NSArray<WFWorkItem *> *)tasksForCandidateGroup:(NSString *)groupId
{
	return [self unclaimedTasksLinked:[NSPredicate predicateWithFormat:
		@"type == %@ AND groupId == %@", WFIdentityLinkCandidate, groupId ?: @""]];
}

/* Changes who has the open task; claiming fails when someone else does. */
- (BOOL)assign:(NSString *)userId task:(NSString *)taskId claim:(BOOL)claim error:(NSError **)error
{
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		WFTaskEntity *task = [[command fetch:@"WFTask"
		                           predicate:[NSPredicate predicateWithFormat:@"taskId == %@", taskId ?: @""]
		                                sort:nil
		                               limit:1] lastObject];
		NSError *problem = nil;
		if (task == nil) {
			problem = WFServiceError(WFErrorUnknownElement, [NSString stringWithFormat:@"no open task %@", taskId]);
		} else if (task.suspended) {
			problem = WFServiceError(WFErrorSuspended,
				[NSString stringWithFormat:@"task %@ belongs to a suspended process instance", taskId]);
		} else if (claim && task.assignee != nil && ![task.assignee isEqualToString:userId]) {
			problem = WFServiceError(WFErrorInvalidState,
				[NSString stringWithFormat:@"task %@ is claimed by %@", taskId, task.assignee]);
		}
		if (problem != nil) {
			if (commandError != NULL) {
				*commandError = problem;
			}
			return NO;
		}
		task.assignee = userId;
		[command.history task:task.taskId assignedTo:userId];
		return [command taskAssigned:task];
	} error:error];
}

- (BOOL)claimTask:(NSString *)taskId user:(NSString *)userId error:(NSError **)error
{
	return [self assign:userId task:taskId claim:YES error:error];
}

- (BOOL)unclaimTask:(NSString *)taskId error:(NSError **)error
{
	return [self assign:nil task:taskId claim:NO error:error];
}

- (BOOL)setAssignee:(NSString *)userId forTask:(NSString *)taskId error:(NSError **)error
{
	return [self assign:userId task:taskId claim:NO error:error];
}

- (BOOL)completeTask:(NSString *)taskId
           variables:(NSDictionary *)variables
               error:(NSError **)error
{
	if (![WFCommandContext areStorableVariables:variables error:error]) {
		return NO;
	}
	return [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		WFTaskEntity *task = [[command fetch:@"WFTask"
		                           predicate:[NSPredicate predicateWithFormat:@"taskId == %@", taskId]
		                                sort:nil
		                               limit:1] lastObject];
		if (task == nil) {
			if (commandError != NULL) {
				*commandError = WFServiceError(WFErrorUnknownElement,
					[NSString stringWithFormat:@"no open task %@", taskId]);
			}
			return NO;
		}
		if (task.suspended) {
			if (commandError != NULL) {
				*commandError = WFServiceError(WFErrorSuspended,
					[NSString stringWithFormat:@"task %@ belongs to a suspended process instance", taskId]);
			}
			return NO;
		}
		if (task.execution == nil && task.caseInstanceId != nil) {
			return [command.cases completeCaseTask:task variables:variables];
		}
		WFExecutionEntity *execution = task.execution;
		if (![command setVariables:variables from:execution] || ![command taskCompleting:task]) {
			return NO;
		}
		[command.history taskCompleted:task.taskId];
		[command.context deleteObject:task];
		[command completeActivity:execution];
		return YES;
	} error:error];
}

@end
