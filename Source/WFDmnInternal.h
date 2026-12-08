/*
 * The DMN reader's and evaluator's parts, internal to the library: the
 * decision's private state, the read context, and the boxed expressions
 * and knowledge models (business knowledge models and decision services)
 * besides decision tables and literal expressions (WFDmnBoxed.m).
 */
#import "WFDecision.h"
#import "WFFeel.h"
#import "WFFeelInternal.h"

@class WFDmnBoxed, WFDmnKnowledge;

NSError *WFDmnError(WFErrorCode code, NSString *format, ...);

@interface WFDecisionOutput ()
/* outputValues: the values the output may have, in priority order, for
 * PRIORITY and OUTPUT ORDER; nil when not given. */
@property (nonatomic, readwrite, copy) NSArray *outputValues;
@end

@interface WFDecisionDefinition ()
@property (nonatomic, readwrite, copy) NSString *key;
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite, copy) NSString *versionTag;
@property (nonatomic, readwrite) NSInteger version;
@property (nonatomic, readwrite, copy) NSString *definitionId;
@property (nonatomic, readwrite, copy) NSString *deploymentId;
@property (nonatomic, readwrite, copy) NSString *resourceName;
@property (nonatomic, readwrite, copy) NSString *tenantId;
@property (nonatomic, readwrite, strong) WFDecisionTable *table;
@property (nonatomic, readwrite, strong) WFFeelExpression *literalExpression;
@property (nonatomic, readwrite, copy) NSString *literalVariable;
@property (nonatomic, readwrite, copy) NSString *literalTypeRef;
@property (nonatomic, readwrite, copy) NSArray<NSString *> *requiredDecisionKeys;
/* The decisions it requires themselves, from the same file. */
@property (nonatomic, copy) NSArray<WFDecisionDefinition *> *requiredDecisions;
/* Any other boxed expression: a context, an invocation, a list, ... */
@property (nonatomic, strong) WFDmnBoxed *boxed;
@property (nonatomic, copy) NSString *boxedTypeRef;
/* The name its value goes under where it is required: its variable's. */
@property (nonatomic, copy) NSString *variableName;
/* The business knowledge models and decision services it calls. */
@property (nonatomic, copy) NSArray<WFDmnKnowledge *> *requiredKnowledge;
/* A decision service's: what it is, deployed as a decision of its own. */
@property (nonatomic, strong) WFDmnKnowledge *service;
- (instancetype)initEmpty;
- (NSError *)failure:(NSString *)format, ...;
- (WFDecisionResult *)evaluateTable:(WFDecisionTable *)table
                          variables:(NSDictionary *)variables
                             inputs:(NSMutableDictionary *)inputs
                              error:(NSError **)error;
/* The decision over the variables, the required decisions whose keys are
 * given not evaluated but taken from the variables. */
- (WFDecisionResult *)evaluateWithVariables:(NSDictionary *)variables
                                      given:(NSSet<NSString *> *)givenKeys
                                     inputs:(NSMutableDictionary *)inputs
                                      error:(NSError **)error;
/* The decision's value, as DMN has it, from its result: a table's single
 * output's value, or its outputs as a context, or a list of those for a
 * table that gives several; a literal's or boxed expression's value. */
- (id)valueOfResult:(WFDecisionResult *)result;
@end

@interface WFDmnReadContext : NSObject
@property (nonatomic, copy) NSString *namespace;
@property (nonatomic, copy) NSString *expressionLanguage;
@property (nonatomic, strong) NSError *error;
/* Every name the file gives a variable, parameter or entry: read whole in
 * its expressions wherever written. */
@property (nonatomic, copy) NSArray<NSString *> *knownNames;
@end

@interface WFDmnReader (WFReading)
+ (NSArray<NSXMLElement *> *)children:(NSXMLElement *)element context:(WFDmnReadContext *)context;
+ (NSXMLElement *)child:(NSXMLElement *)element named:(NSString *)name context:(WFDmnReadContext *)context;
+ (NSString *)attr:(NSString *)name of:(NSXMLElement *)element;
+ (NSString *)textOf:(NSXMLElement *)element context:(WFDmnReadContext *)context;
+ (id)fail:(WFDmnReadContext *)context message:(NSString *)format, ...;
+ (WFFeelExpression *)expression:(NSString *)text
                              of:(NSXMLElement *)element
                            what:(NSString *)what
                      unaryTests:(BOOL)unaryTests
                         context:(WFDmnReadContext *)context;
+ (WFDecisionTable *)table:(NSXMLElement *)element decision:(NSString *)key context:(WFDmnReadContext *)context;
/* The id an href points at: #id, or what follows the #. */
+ (NSString *)idOfHref:(NSString *)href;
@end

/* A boxed expression (DMN 1.3, chapter 7; 1.4's conditional, filter and
 * iterators): evaluated over a scope to a FEEL value, null for what
 * cannot be. */
@interface WFDmnBoxed : NSObject
- (id)valueIn:(NSDictionary *)scope;
@end

@interface WFDmnReader (WFBoxed)
/* The boxed expression an element is, or nil, with the context's error,
 * for one the engine does not read. */
+ (WFDmnBoxed *)boxed:(NSXMLElement *)element what:(NSString *)what context:(WFDmnReadContext *)context;
/* The boxed expression inside a wrapper (contextEntry, binding, if, in,
 * ...): its first child that is one; nil for none. */
+ (WFDmnBoxed *)boxedIn:(NSXMLElement *)wrapper what:(NSString *)what context:(WFDmnReadContext *)context;
/* Whether the element's local name is that of a boxed expression. */
+ (BOOL)isBoxed:(NSXMLElement *)element;
/* The file's business knowledge model or decision service, unresolved. */
+ (WFDmnKnowledge *)knowledge:(NSXMLElement *)element context:(WFDmnReadContext *)context;
@end

/*
 * A business knowledge model or a decision service: a function, by its
 * variable's name, of the decisions that require it (knowledgeRequirement)
 * and of other knowledge models.
 */
@interface WFDmnKnowledge : NSObject
@property (nonatomic, copy) NSString *knowledgeId;
@property (nonatomic, copy) NSString *variableName;
@property (nonatomic) BOOL isService;
@property (nonatomic, copy) NSArray<NSString *> *parameters;
/* A business knowledge model's body. */
@property (nonatomic, strong) WFDmnBoxed *body;
/* By id, until the reader resolves them. */
@property (nonatomic, copy) NSArray<NSString *> *requiredKnowledgeIds;
@property (nonatomic, copy) NSArray<WFDmnKnowledge *> *requiredKnowledge;
/* A decision service's: its output and input decisions and input data. */
@property (nonatomic, copy) NSArray<NSString *> *outputDecisionIds;
@property (nonatomic, copy) NSArray<NSString *> *inputDecisionIds;
@property (nonatomic, copy) NSArray<NSString *> *inputDataIds;
@property (nonatomic, copy) NSArray<WFDecisionDefinition *> *outputDecisions;
@property (nonatomic, copy) NSArray<WFDecisionDefinition *> *inputDecisions;
/* The function value it is. */
- (WFFeelFunctionValue *)function;
/* A decision service's outputs over its parameters' values, by the output
 * decisions' variable names; nil with an error when one fails. */
- (NSDictionary *)serviceOutputs:(NSDictionary *)arguments error:(NSError **)error;
@end

/* The functions of the knowledge given, by their variables' names, added
 * to the scope. */
NSDictionary *WFDmnScopeWithKnowledge(NSDictionary *scope, NSArray<WFDmnKnowledge *> *knowledge);
