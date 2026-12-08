#import <Foundation/Foundation.h>

@class WFProblem, WFTraceStep;

/* Posted, by a replay, when it moves to another step. */
extern NSString * const WKDReplayDidChangeNotification;

/*
 * An instance that shows a soundness problem (WFProblem.trace), stepped
 * through: where its tokens are at each step, what has run so far, and
 * what ran last. What the canvas draws and the replay bar steps.
 */
@interface WKDReplay : NSObject

/* nil for a problem without a trace. At its first step. */
- (instancetype)initWithProblem:(WFProblem *)problem;

@property (nonatomic, readonly, strong) WFProblem *problem;
@property (nonatomic, readonly, copy) NSArray<WFTraceStep *> *steps;
/* The step shown, from 0; set, it is kept within the steps. */
@property (nonatomic) NSUInteger index;
@property (nonatomic, readonly) BOOL atStart;
@property (nonatomic, readonly) BOOL atEnd;

/* The ids holding a token at the step, each as often as it has one. */
- (NSCountedSet<NSString *> *)tokens;
/* What ran to reach the step, nil at the first. */
- (NSString *)stepElementId;
/* Everything that has run up to the step, the step's own included. */
- (NSSet<NSString *> *)ran;
/* "Step 3 of 7: approve ran" -- what the bar says. */
- (NSString *)summary;

- (void)stepForward;
- (void)stepBack;

@end
