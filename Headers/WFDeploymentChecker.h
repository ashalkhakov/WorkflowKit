#import <Foundation/Foundation.h>

/* WorkflowKit's own: exported where it is built for Windows (the GNUmakefile),
   imported everywhere else, as FOUNDATION_EXPORT. */
#ifndef WORKFLOWKIT_EXPORT
#define WORKFLOWKIT_EXPORT FOUNDATION_EXPORT
#endif

/* One state on the way to a soundness finding (WFProblem.trace): the
 * element that ran to reach it, nil for where the instance begins, and
 * where its tokens are -- the ids of the flows they are on, of the
 * activities running and of the nodes a scope begins at, one id per token. */
@interface WFTraceStep : NSObject
+ (instancetype)stepWithElementId:(NSString *)elementId tokens:(NSArray<NSString *> *)tokens;
@property (nonatomic, readonly, copy) NSString *elementId;
@property (nonatomic, readonly, copy) NSArray<NSString *> *tokens;
@end

/* Something the engine would refuse a deployment for -- or, as advice,
 * something about a process's structure that it runs as it is: in which
 * resource, about which element, where in the file it is. */
@interface WFProblem : NSObject
/* The resource it is in; nil for the deployment as a whole (a process
 * defined twice). */
@property (nonatomic, readonly, copy) NSString *resourceName;
/* The element it is about; nil for the resource as a whole. */
@property (nonatomic, readonly, copy) NSString *elementId;
/* What the engine says, as deploying would. */
@property (nonatomic, readonly, copy) NSString *message;
/* Where the element's start tag is in the resource, from 1; 0 when the
 * problem is not an element's or the element is not found. */
@property (nonatomic, readonly) NSUInteger line;
@property (nonatomic, readonly) NSUInteger column;
/* Advice rather than a refusal: where a process is not well-formed
 * (WFStructureAdvisor's conditions: one start and one end event, splits
 * and merges in blocks, ...), not sound (WFSoundnessChecker's), or says
 * what the engine passes over (a camunda: attribute or extension it does
 * not use: WFExtensionAdvisor's). It does not stop a deployment. */
@property (nonatomic, readonly) BOOL isAdvice;
/* For advice that a process is not sound: an instance that shows it, from
 * where it begins to the state the advice is about; nil for other
 * problems. */
@property (nonatomic, readonly, copy) NSArray<WFTraceStep *> *trace;
/* As compilers say it: "order.bpmn:12:5: error: ship: no outgoing flow",
 * and "warning:" for advice. */
@property (nonatomic, readonly, copy) NSString *description;
@end

/*
 * What deploying the resources would find wrong, all of it, without a
 * store: each BPMN resource's processes read and checked, each DMN
 * resource's decisions, the forms the processes name, keys defined twice.
 * An empty list is a deployment the repository takes. For the designer's
 * problems and for building processes with an application (wf-build).
 * With advice, each process the repository would take is also checked for
 * being well-formed and sound, and its file for camunda: settings the
 * engine passes over; what is found comes after the refusals as advice,
 * which a deployment is taken with.
 */
@interface WFDeploymentChecker : NSObject
+ (NSArray<WFProblem *> *)problemsInResources:(NSDictionary<NSString *, NSData *> *)resources;
+ (NSArray<WFProblem *> *)problemsInResources:(NSDictionary<NSString *, NSData *> *)resources advice:(BOOL)advice;
/*
 * A custom property of a BPMN file's processes, as Kräuter et al. state
 * one: a distribution of tokens -- how many are where, by the id of a
 * sequence flow, an activity running or a message flow; the elements not
 * named may hold any -- that some run reaches, or that none ever does.
 * The processes the elements are in are explored, with those message
 * flows join them to, as the soundness advice explores them. Answers the
 * states of a shortest run that reaches it, from where the instance
 * begins; nil when none does -- the property "never" holds -- with no
 * error; nil with an error when the file is refused, an id is not a place
 * a token can be, or there are too many states to explore them all.
 */
+ (NSArray<WFTraceStep *> *)traceToTokens:(NSDictionary<NSString *, NSNumber *> *)tokens
                               inResource:(NSData *)bpmn
                                    error:(NSError **)error;
@end
