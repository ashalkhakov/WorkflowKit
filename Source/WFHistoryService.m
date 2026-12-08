#import "WFProcessEngine+Internal.h"
#import "WFCommandContext.h"
#import "WFMigration.h"
#import "WFModification.h"
#import "WFEntities.h"
#import "WFTaskQuery+Internal.h"
#import "WFFlowElements.h"
#import "WFProcessDefinition.h"
#import "WFServiceValues.h"

#pragma mark - History service

@interface WFHistoricActivityInstance ()
@property (nonatomic, readwrite, copy) NSString *activityInstanceId;
@property (nonatomic, readwrite, copy) NSString *activityId;
@property (nonatomic, readwrite, copy) NSString *activityName;
@property (nonatomic, readwrite, copy) NSString *activityType;
@property (nonatomic, readwrite, copy) NSString *processInstanceId;
@property (nonatomic, readwrite, copy) NSString *calledProcessInstanceId;
@property (nonatomic, readwrite, copy) NSDate *startTime;
@property (nonatomic, readwrite, copy) NSDate *endTime;
@property (nonatomic, readwrite, getter=isCanceled) BOOL canceled;
@end

@implementation WFHistoricActivityInstance
- (NSString *)description
{
	return [NSString stringWithFormat:@"<WFHistoricActivityInstance %@ %@%@>", self.activityType,
		self.activityId, self.canceled ? @" canceled" : self.endTime ? @"" : @" running"];
}
@end

@interface WFHistoricTaskInstance ()
@property (nonatomic, readwrite, copy) NSString *taskId;
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite, copy) NSString *taskDefinitionKey;
@property (nonatomic, readwrite, copy) NSString *assignee;
@property (nonatomic, readwrite, copy) NSString *processInstanceId;
@property (nonatomic, readwrite, copy) NSDate *startTime;
@property (nonatomic, readwrite, copy) NSDate *endTime;
@property (nonatomic, readwrite, copy) NSString *deleteReason;
@end

@implementation WFHistoricTaskInstance
@end

@interface WFHistoricVariableUpdate ()
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite, strong) id value;
@property (nonatomic, readwrite, copy) NSString *processInstanceId;
@property (nonatomic, readwrite, copy) NSDate *time;
@end

@implementation WFHistoricVariableUpdate
@end

@interface WFHistoricIncident ()
@property (nonatomic, readwrite, copy) NSString *incidentId;
@property (nonatomic, readwrite, copy) NSString *incidentType;
@property (nonatomic, readwrite, copy) NSString *message;
@property (nonatomic, readwrite, copy) NSString *activityId;
@property (nonatomic, readwrite, copy) NSString *processInstanceId;
@property (nonatomic, readwrite, copy) NSString *configuration;
@property (nonatomic, readwrite, copy) NSDate *createdAt;
@property (nonatomic, readwrite, copy) NSDate *endTime;
@property (nonatomic, readwrite, copy) NSString *state;
@end

@implementation WFHistoricIncident
@end

@interface WFHistoricJobLog ()
@property (nonatomic, readwrite, copy) NSString *jobId;
@property (nonatomic, readwrite, copy) NSString *jobType;
@property (nonatomic, readwrite, copy) NSString *activityId;
@property (nonatomic, readwrite, copy) NSString *processInstanceId;
@property (nonatomic, readwrite, copy) NSDate *timestamp;
@property (nonatomic, readwrite, copy) NSString *state;
@property (nonatomic, readwrite, copy) NSString *exceptionMessage;
@property (nonatomic, readwrite) NSInteger retries;
@end

@implementation WFHistoricJobLog
@end

@interface WFHistoricDecisionInstance ()
@property (nonatomic, readwrite, copy) NSString *decisionInstanceId;
@property (nonatomic, readwrite, copy) NSString *decisionDefinitionId;
@property (nonatomic, readwrite, copy) NSString *decisionKey;
@property (nonatomic, readwrite, copy) NSString *processInstanceId;
@property (nonatomic, readwrite, copy) NSString *activityId;
@property (nonatomic, readwrite, copy) NSString *activityInstanceId;
@property (nonatomic, readwrite, copy) NSDate *evaluationTime;
@property (nonatomic, readwrite, copy) NSDictionary *inputs;
@property (nonatomic, readwrite, copy) NSArray<NSDictionary *> *outputs;
@end

@implementation WFHistoricDecisionInstance
@end

@implementation WFHistoryService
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

- (WFProcessEngine *)wf_engine
{
	return _engine;
}

/* Rows of an entity for one instance, in order, each made into a value. */
- (NSArray *)rows:(NSString *)entity
       ofInstance:(NSString *)processInstanceId
             sort:(NSArray *)sort
            value:(id (^)(id row))value
{
	NSMutableArray *values = [NSMutableArray array];
	[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **error) {
		(void)error;
		for (id row in [command fetch:entity
		                    predicate:[NSPredicate predicateWithFormat:@"processInstanceId == %@",
		                        processInstanceId ?: @""]
		                         sort:sort
		                        limit:0]) {
			[values addObject:value(row)];
		}
		return YES;
	} error:NULL];
	return values;
}

- (WFHistoricProcessInstance *)historicProcessInstanceWithId:(NSString *)processInstanceId
{
	return [[self rows:@"WFHistoricProcessInstance" ofInstance:processInstanceId sort:nil
	             value:^id(WFHistoricProcessInstanceEntity *row) {
		return [WFHistoricProcessInstance wf_instanceWithEntity:row];
	}] lastObject];
}

- (NSArray<WFHistoricActivityInstance *> *)historicActivityInstancesForProcessInstance:(NSString *)processInstanceId
{
	return [self rows:@"WFHistoricActivityInstance" ofInstance:processInstanceId
	             sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"sequence" ascending:YES] ]
	            value:^id(WFHistoricActivityInstanceEntity *row) {
		WFHistoricActivityInstance *value = [[WFHistoricActivityInstance alloc] init];
		value.activityInstanceId = row.activityInstanceId;
		value.activityId = row.activityId;
		value.activityName = row.activityName;
		value.activityType = row.activityType;
		value.calledProcessInstanceId = row.calledProcessInstanceId;
		value.processInstanceId = row.processInstanceId;
		value.startTime = row.startTime;
		value.endTime = row.endTime;
		value.canceled = row.canceled;
		return value;
	}];
}

- (NSArray<WFHistoricTaskInstance *> *)historicTaskInstancesForProcessInstance:(NSString *)processInstanceId
{
	return [self rows:@"WFHistoricTaskInstance" ofInstance:processInstanceId
	             sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"startTime" ascending:YES] ]
	            value:^id(WFHistoricTaskInstanceEntity *row) {
		WFHistoricTaskInstance *value = [[WFHistoricTaskInstance alloc] init];
		value.taskId = row.taskId;
		value.name = row.name;
		value.taskDefinitionKey = row.taskDefinitionKey;
		value.assignee = row.assignee;
		value.processInstanceId = row.processInstanceId;
		value.startTime = row.startTime;
		value.endTime = row.endTime;
		value.deleteReason = row.deleteReason;
		return value;
	}];
}

- (NSDictionary *)historicVariablesForProcessInstance:(NSString *)processInstanceId
{
	NSMutableDictionary *variables = [NSMutableDictionary dictionary];
	NSArray *rows = [self rows:@"WFHistoricVariable" ofInstance:processInstanceId sort:nil
	                     value:^id(WFHistoricVariableEntity *row) {
		return @[ row.name, [row wf_value] ?: [NSNull null],
			[NSNumber numberWithBool:row.scopeIsProcessInstance] ];
	}];
	/* Local variables first, so process instance ones overwrite them. */
	for (int pass = 0; pass < 2; pass++) {
		for (NSArray *row in rows) {
			if ([[row objectAtIndex:2] boolValue] == (pass == 1)) {
				[variables setObject:[row objectAtIndex:1] forKey:[row objectAtIndex:0]];
			}
		}
	}
	return variables;
}

- (NSArray<WFHistoricVariableUpdate *> *)historicVariableUpdatesForProcessInstance:(NSString *)processInstanceId
{
	return [self rows:@"WFHistoricVariableUpdate" ofInstance:processInstanceId
	             sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"sequence" ascending:YES] ]
	            value:^id(WFHistoricVariableUpdateEntity *row) {
		WFHistoricVariableUpdate *value = [[WFHistoricVariableUpdate alloc] init];
		value.name = row.name;
		value.value = [row wf_value];
		value.processInstanceId = row.processInstanceId;
		value.time = row.time;
		return value;
	}];
}

- (NSArray<WFHistoricIncident *> *)historicIncidentsForProcessInstance:(NSString *)processInstanceId
{
	return [self rows:@"WFHistoricIncident" ofInstance:processInstanceId
	             sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"createdAt" ascending:YES] ]
	            value:^id(WFHistoricIncidentEntity *row) {
		WFHistoricIncident *value = [[WFHistoricIncident alloc] init];
		value.incidentId = row.incidentId;
		value.incidentType = row.incidentType;
		value.message = row.message;
		value.activityId = row.activityId;
		value.processInstanceId = row.processInstanceId;
		value.configuration = row.configuration;
		value.createdAt = row.createdAt;
		value.endTime = row.endTime;
		value.state = row.state;
		return value;
	}];
}

- (NSInteger)cleanUpHistory:(NSUInteger)batchSize error:(NSError **)error
{
	__block NSInteger removed = 0;
	NSDate *now = [NSDate date];
	BOOL ok = [_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **commandError) {
		(void)commandError;
		/* Time to live per definition, read once. */
		NSMutableDictionary *ttls = [NSMutableDictionary dictionary];
		NSArray *ended = [command fetch:@"WFHistoricProcessInstance"
		                      predicate:[NSPredicate predicateWithFormat:@"endTime != nil"]
		                           sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"endTime" ascending:YES] ]
		                          limit:0];
		for (WFHistoricProcessInstanceEntity *instance in ended) {
			if (batchSize > 0 && (NSUInteger)removed >= batchSize) {
				break;
			}
			id ttl = [ttls objectForKey:instance.definitionId];
			if (ttl == nil) {
				WFDefinitionRecordEntity *record = [[command fetch:@"WFDefinitionRecord"
				                                predicate:[NSPredicate predicateWithFormat:
				                                    @"definitionId == %@", instance.definitionId]
				                                     sort:nil
				                                    limit:1] lastObject];
				ttl = record.historyTimeToLive ?: (id)[NSNull null];
				[ttls setObject:ttl forKey:instance.definitionId];
			}
			if (ttl == [NSNull null]
			    || [[instance.endTime dateByAddingTimeInterval:[ttl doubleValue] * 86400] compare:now]
			       == NSOrderedDescending) {
				continue;
			}
			NSPredicate *mine = [NSPredicate predicateWithFormat:@"processInstanceId == %@",
				instance.processInstanceId];
			for (NSString *entity in @[ @"WFHistoricActivityInstance", @"WFHistoricTaskInstance",
			                            @"WFHistoricVariable", @"WFHistoricVariableUpdate",
			                            @"WFHistoricIncident", @"WFHistoricJobLog",
			                            @"WFHistoricDecisionInstance" ]) {
				for (NSManagedObject *row in [command fetch:entity predicate:mine sort:nil limit:0]) {
					[command.context deleteObject:row];
				}
			}
			[command.context deleteObject:instance];
			removed += 1;
		}
		return YES;
	} error:error];
	return ok ? removed : -1;
}

- (NSArray<WFHistoricDecisionInstance *> *)decisionInstances:(NSPredicate *)predicate
{
	NSMutableArray *values = [NSMutableArray array];
	[_engine wf_runCommand:_cmd of:self body:^BOOL(WFCommandContext *command, NSError **error) {
		(void)error;
		for (WFHistoricDecisionInstanceEntity *row in [command fetch:@"WFHistoricDecisionInstance"
		                                  predicate:predicate
		                                       sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"sequence" ascending:YES] ]
		                                      limit:0]) {
			WFHistoricDecisionInstance *value = [[WFHistoricDecisionInstance alloc] init];
			value.decisionInstanceId = row.decisionInstanceId;
			value.decisionDefinitionId = row.decisionDefinitionId;
			value.decisionKey = row.decisionKey;
			value.processInstanceId = row.processInstanceId;
			value.activityId = row.activityId;
			value.activityInstanceId = row.activityInstanceId;
			value.evaluationTime = row.evaluationTime;
			NSData *inputs = row.inputs;
			NSData *outputs = row.outputs;
			value.inputs = inputs != nil ? [NSJSONSerialization JSONObjectWithData:inputs options:0 error:NULL] : @{};
			value.outputs = outputs != nil ? [NSJSONSerialization JSONObjectWithData:outputs options:0 error:NULL] : @[];
			[values addObject:value];
		}
		return YES;
	} error:NULL];
	return values;
}

- (NSArray<WFHistoricDecisionInstance *> *)historicDecisionInstancesForProcessInstance:(NSString *)processInstanceId
{
	return [self decisionInstances:[NSPredicate predicateWithFormat:@"processInstanceId == %@",
		processInstanceId ?: @""]];
}

- (NSArray<WFHistoricDecisionInstance *> *)historicDecisionInstancesForDecisionKey:(NSString *)decisionKey
{
	return [self decisionInstances:[NSPredicate predicateWithFormat:@"decisionKey == %@", decisionKey ?: @""]];
}

- (NSArray<WFHistoricJobLog *> *)historicJobLogForProcessInstance:(NSString *)processInstanceId
{
	return [self rows:@"WFHistoricJobLog" ofInstance:processInstanceId
	             sort:@[ [NSSortDescriptor sortDescriptorWithKey:@"sequence" ascending:YES] ]
	            value:^id(WFHistoricJobLogEntity *row) {
		WFHistoricJobLog *value = [[WFHistoricJobLog alloc] init];
		value.jobId = row.jobId;
		value.jobType = row.jobType;
		value.activityId = row.activityId;
		value.processInstanceId = row.processInstanceId;
		value.timestamp = row.timestamp;
		value.state = row.state;
		value.exceptionMessage = row.exceptionMessage;
		value.retries = row.retries;
		return value;
	}];
}

@end
