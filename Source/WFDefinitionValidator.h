#import <Foundation/Foundation.h>

@class WFFlowNode;
@class WFSequenceFlow;

/*
 * Whether a process, or a subprocess's inside, is one the engine runs:
 * its starts and ends, its flows' ends, its link events, and each node by
 * its kind. It stops at the first problem, or, given somewhere to collect
 * them, finds every one; elements the reader could not read are left out,
 * and so is what follows from their absence.
 */
@interface WFDefinitionValidator : NSObject

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithNodes:(NSDictionary<NSString *, WFFlowNode *> *)nodes
                        flows:(NSDictionary<NSString *, WFSequenceFlow *> *)flows
                        adHoc:(BOOL)adHoc
              eventSubProcess:(BOOL)eventSubProcess
                       unread:(NSSet<NSString *> *)unread
                     problems:(NSMutableArray<NSError *> *)problems;

/* YES when it is valid; else NO, with the first problem. */
- (BOOL)validate:(NSError **)error;

@end
