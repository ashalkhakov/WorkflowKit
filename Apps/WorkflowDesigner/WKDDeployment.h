#import <Foundation/Foundation.h>

@class WKDModel;
@class WKDNode;

/*
 * A process file and what is beside it: what deploying it sends -- the
 * BPMN under its name, every form it names as
 * `camunda:formKey="embedded:deployment:<name>"`, which the engine refuses
 * a deployment without, and the DMN files that define the decisions its
 * business rule tasks name, so that a binding to the same deployment finds
 * them -- and where a node's form or decision is kept. A file open in an
 * editor counts as that editor has it, saved or not.
 */
@interface WKDDeployment : NSObject

/* The process, its file in `directory` -- nil for one never saved;
 * `edited` the files open in an editor, name to text. */
- (instancetype)initWithModel:(WKDModel *)model
                    directory:(NSURL *)directory
                       edited:(NSDictionary<NSString *, NSString *> *)edited;

@property (nonatomic, readonly, strong) WKDModel *model;
@property (nonatomic, readonly, strong) NSURL *directory;

/* The forms the process names, as deployment resources: order.xhtml. */
@property (nonatomic, readonly) NSArray<NSString *> *embeddedForms;
/* The decisions its business rule tasks name by key: not those named by an
 * expression, which are known only as it runs. */
@property (nonatomic, readonly) NSArray<NSString *> *decisionKeys;
/* The DMN file beside it that defines the decision; nil when none does. */
- (NSString *)fileDefiningDecision:(NSString *)key;

/* The resources, name to text: the process as `fileName`, its forms and the
 * DMN files defining its decisions. nil, with the forms there are not,
 * when one is missing or there is no directory to look in. A decision no
 * file beside defines is not missing: it may have been deployed on its
 * own. */
- (NSDictionary<NSString *, NSString *> *)resourcesNamed:(NSString *)fileName missing:(NSArray<NSString *> **)missing;
/* The files beside it it is checked with, name to bytes: the forms it
 * names and the models and flows it imports (WFModelForms). */
- (NSDictionary<NSString *, NSData *> *)formsBeside;

/* An XForms document for the node's form, as the engine makes one from its
 * camunda:formData fields -- a model with an instance and a bind per
 * field, a control per field -- for a form designer to start from; an
 * empty form when it has no fields. nil, with an error, when the engine
 * cannot read the process. */
- (NSXMLDocument *)formGeneratedFor:(NSString *)elementId error:(NSError **)error;
/* The file of the node's form beside the process: the one it names, else
 * one named for it. Made from its fields when there is none yet; nil, with
 * an error, when it cannot be. */
- (NSURL *)formFileOf:(WKDNode *)node error:(NSError **)error;
/* The file defining the decision a business rule task evaluates, by key:
 * the one beside that does, else one named for it, made with the decision
 * as its table, named as the node is. nil, with an error, when it cannot
 * be made. */
- (NSURL *)decisionFileOf:(WKDNode *)node key:(NSString *)key error:(NSError **)error;

@end
