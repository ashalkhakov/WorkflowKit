#import <Foundation/Foundation.h>

/*
 * Advice on what a BPMN file says that the engine passes over: a camunda:
 * attribute it does not use, or a camunda: extension element it does not
 * read (camunda:properties, camunda:in on an event, ...). The process runs
 * as if they were not there; the advice says so rather than letting them
 * look like they take effect. What the engine refuses instead -- a
 * connector, a script listener, ... -- the reader says. The modelling
 * tool's own (camunda:modelerTemplate, ...) is not advised on, nor
 * camunda:isStartableInTasklist unless it is "false".
 *
 * Each piece of advice is an error naming the nearest element with an
 * id, its message beginning with that id.
 */
@interface WFExtensionAdvisor : NSObject
+ (NSArray<NSError *> *)adviceOnData:(NSData *)data;
@end
