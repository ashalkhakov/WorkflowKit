#import <CoreData/CoreData.h>

@class WDSession;
@class WDForm;
@class WDExecution;

/*
 * The rows of the engine's API as the desk works with them: each knows
 * what it says, decides what can be done with it, finds the rows it goes
 * with, and does through the session what the API does to it. The
 * windows present them and ask them; the API's operations are named only
 * here.
 */

typedef void (^WDDone)(NSError *error);
typedef void (^WDRows)(NSArray *rows, NSError *error);

/* The classes of the rows the desk has its own way, by entity name; the
 * rest are plain managed objects. */
NSDictionary *WDEntityClasses(void);

/* A process variable, or one of its historic values: one of a row's
 * columns holds it, as its type has it. */
@interface WDVariable : NSManagedObject
@property (nonatomic, readonly) id displayValue;
/* Of a finished instance's variable updates, each variable's last. */
+ (NSArray<WDVariable *> *)lastValuesOf:(NSArray<WDVariable *> *)updates;
@end

/* What an instance has, running or finished: its variables, the
 * activities it has been at, its incidents and its jobs. */
@interface WDInstanceDetails : NSObject
@property (nonatomic, readonly, copy) NSArray *variables;
@property (nonatomic, readonly, copy) NSArray *activities;
@property (nonatomic, readonly, copy) NSArray *incidents;
@property (nonatomic, readonly, copy) NSArray *jobs;
/* What could not be read, and why; nil when everything was. */
@property (nonatomic, readonly, copy) NSString *unread;
@property (nonatomic, readonly, strong) NSError *error;
/* A running instance's are the engine's own rows; a finished one's are
 * in its history, and it has no jobs. */
+ (void)readOf:(NSString *)processInstanceId
       running:(BOOL)running
            in:(WDSession *)session
    completion:(void (^)(WDInstanceDetails *details))completion;
@end

/* Where instances are on their process's diagram: the activities they are
 * at, those done, and those with incidents, each counted. */
@interface WDMarks : NSObject
@property (nonatomic, readonly, copy) NSCountedSet<NSString *> *active;
@property (nonatomic, readonly, copy) NSSet<NSString *> *finished;
@property (nonatomic, readonly, copy) NSCountedSet<NSString *> *incidents;
+ (instancetype)marksOfActivities:(NSArray *)activities incidents:(NSArray *)incidents;
@end

/* A process definition or a running instance: Active or Suspended. */
@interface WDSuspendable : NSManagedObject
@property (nonatomic, readonly) NSString *state;
/* When it started and ended, which an execution does not say: nil, so that
 * a list of instances shows running and historic ones alike. */
@property (nonatomic, readonly) NSDate *startTime;
@property (nonatomic, readonly) NSDate *endTime;
- (void)suspendIn:(WDSession *)session done:(WDDone)done;
- (void)activateIn:(WDSession *)session done:(WDDone)done;
@end

/* Which of a definition's instances a list shows. */
typedef NS_ENUM(NSInteger, WDInstancesShown) {
	WDInstancesRunning = 0,
	WDInstancesFinished = 1,
	WDInstancesAll = 2,
};

/* A deployed process definition, one version of its key. Suspending or
 * activating it does the same to its instances. */
@interface WDDefinition : WDSuspendable
@property (nonatomic, readonly) NSString *displayName;
+ (void)allIn:(WDSession *)session completion:(WDRows)completion;
/* Of the definitions, the latest version of each key: what a key starts. */
+ (NSArray<WDDefinition *> *)latestOf:(NSArray<WDDefinition *> *)definitions;
/* Deploys the resources, by file name, together. */
+ (void)deploy:(NSDictionary<NSString *, NSString *> *)resources
         named:(NSString *)name
            in:(WDSession *)session
    completion:(void (^)(id deployment, NSError *error))completion;
/* Its instances: running ones are executions, finished ones and all of
 * them come from the history. */
- (void)instancesIn:(WDSession *)session shown:(WDInstancesShown)shown completion:(WDRows)completion;
/* Its BPMN, as deployed. */
- (void)bpmnIn:(WDSession *)session completion:(void (^)(NSXMLDocument *bpmn, NSError *error))completion;
/* Where its running instances are. */
- (void)marksOfRunningIn:(WDSession *)session completion:(void (^)(WDMarks *marks, NSError *error))completion;
/* Its start form, with the instance it opens with; nil without error when
 * it has none. */
- (void)startFormIn:(WDSession *)session completion:(void (^)(WDForm *form, NSError *error))completion;
/* Starts an instance of its key, with the start form's instance as the
 * form left it, or without a form when that is nil. */
- (void)startIn:(WDSession *)session
    businessKey:(NSString *)businessKey
   formInstance:(NSString *)instance
           done:(WDDone)done;
@end

/* An instance as a list shows it: running or finished, by its id. */
@protocol WDInstance <NSObject>
@property (nonatomic, readonly) NSString *executionId;
@property (nonatomic, readonly) NSString *displayName;
@property (nonatomic, readonly) BOOL isRunning;
/* Its execution, which what can be done to a running instance is done
 * to; an error when it is no longer running. */
- (void)executionIn:(WDSession *)session completion:(void (^)(WDExecution *execution, NSError *error))completion;
- (void)detailsIn:(WDSession *)session completion:(void (^)(WDInstanceDetails *details))completion;
@end

/* A running instance. */
@interface WDExecution : WDSuspendable <WDInstance>
- (void)cancelIn:(WDSession *)session reason:(NSString *)reason done:(WDDone)done;
@end

/* An instance as its history keeps it, running or finished, shown in the
 * rows a running instance is: its id as executionId, and its state in
 * words -- Active, Suspended, Completed, Canceled -- rather than the
 * engine's ACTIVE, EXTERNALLY_TERMINATED. */
@interface WDHistoricInstance : NSManagedObject <WDInstance>
@property (nonatomic, readonly) NSString *state;
@end

/* An incident, open or in the history. */
@interface WDIncident : NSManagedObject
/* Open, and of what a retry can fix: a failed job or external task. */
@property (nonatomic, readonly) BOOL isRetryable;
/* What failed gets another attempt, which resolves the incident. */
- (void)retryIn:(WDSession *)session done:(WDDone)done;
@end

@interface WDJob : NSManagedObject
- (void)retryIn:(WDSession *)session done:(WDDone)done;
@end

/* A user task. */
@interface WDTask : NSManagedObject
@property (nonatomic, readonly) NSString *displayName;
@property (nonatomic, readonly) BOOL isClaimed;
/* Every task the signed-in user can see, with their instances. */
+ (void)allIn:(WDSession *)session completion:(WDRows)completion;
- (void)claimIn:(WDSession *)session done:(WDDone)done;
- (void)unclaimIn:(WDSession *)session done:(WDDone)done;
/* Done without a form. */
- (void)completeIn:(WDSession *)session done:(WDDone)done;
/* Its form, with its instance; nil without error when it has none. */
- (void)formIn:(WDSession *)session completion:(void (^)(WDForm *form, NSError *error))completion;
/* Done with its form's instance as the form left it. */
- (void)submitForm:(NSString *)instance in:(WDSession *)session done:(WDDone)done;
@end
