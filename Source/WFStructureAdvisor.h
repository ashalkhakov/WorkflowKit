#import <Foundation/Foundation.h>

@class WFProcessDefinition;

/*
 * Advice on a process's structure: where it is not well-formed, as El-Saber
 * and Boronat define a well-formed BPMN model (BM-FA 2014, Definitions 3
 * and 4), checked for the process and for each subprocess as a scope of
 * its own. The engine runs a process that is not well-formed; the advice
 * is what makes one easier to read and to check:
 *
 * 1. one start event and one end event;
 * 2. a start event or a boundary event leaves by one flow, and an end
 *    event is reached by one;
 * 3. an activity or an intermediate event has one flow in and one out;
 * 4. a gateway either splits one flow (fork, decision) or merges several
 *    into one (join, merge);
 * 5. a split's branches meet again at a merge of its kind, the two making
 *    a block with one way in and one way out; an exclusive merge that a
 *    decision after it loops back to is a loop, and an interrupting
 *    boundary event's flow merges back at an exclusive gateway;
 * 6. every element is on a path from a start event to an end event.
 *
 * An ad-hoc subprocess's inside, event subprocesses' triggers and
 * compensation handlers stand apart from the flow and are not held to it.
 * Each piece of advice is an error naming its element, with a message
 * that begins with the element's id, as the reader's refusals do.
 */
@interface WFStructureAdvisor : NSObject
+ (NSArray<NSError *> *)adviceOn:(WFProcessDefinition *)definition;
@end
