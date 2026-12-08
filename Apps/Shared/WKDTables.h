#import "WKDSettings.h"

/*
 * The rows of an element's tables, as the model holds them: values,
 * compared by what they hold, never changed once made -- a changed row is
 * a new value. Each kind's columns are its row, in order, a flag as "true"
 * or "false"; a row may hold tables of its own, its details (a listener's
 * fields, a form field's constraints).
 */
@interface WKDValue : NSObject <NSCopying>
/* The keys its row shows, in order; and those that are flags. */
+ (NSArray<NSString *> *)rowKeys;
+ (NSSet<NSString *> *)flagKeys;
/* The keys of its details, each an array of values. */
+ (NSArray<NSString *> *)detailKeys;
+ (instancetype)valueWithRow:(NSArray<NSString *> *)row;
- (NSArray<NSString *> *)row;
/* This one with the row's values, its details kept; with one detail's rows. */
- (instancetype)valueWithRow:(NSArray<NSString *> *)row;
- (instancetype)valueWithDetail:(NSArray<WKDValue *> *)rows forKey:(NSString *)key;
@end

/* camunda:inputParameter or outputParameter: a variable and its value as
 * text -- a camunda:list or map as the FEEL the engine reads it as. */
@interface WKDParameter : WKDValue
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *value;
@end

/* camunda:field: a name, as string or expression, and the text. */
@interface WKDField : WKDValue
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *kind;
@property (nonatomic, readonly, copy) NSString *value;
@end

/* camunda:executionListener or taskListener: when, by class or by
 * delegateExpression, the delegate, and its fields. */
@interface WKDListener : WKDValue
@property (nonatomic, readonly, copy) NSString *event;
@property (nonatomic, readonly, copy) NSString *kind;
@property (nonatomic, readonly, copy) NSString *delegate;
@property (nonatomic, readonly, copy) NSArray<WKDField *> *fields;
@end

/* A call activity's camunda:in or out: what (variable, expression, all,
 * businessKey), from and to, and "local" or not. */
@interface WKDCallVariable : WKDValue
@property (nonatomic, readonly, copy) NSString *kind;
@property (nonatomic, readonly, copy) NSString *source;
@property (nonatomic, readonly, copy) NSString *target;
@property (nonatomic, readonly, copy) NSString *scope;
@end

/* A form field's constraint other than required and readonly. */
@interface WKDFieldConstraint : WKDValue
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *config;
@end

/* An enum field's value: its id and the name shown. */
@interface WKDFieldValue : WKDValue
@property (nonatomic, readonly, copy) NSString *valueId;
@property (nonatomic, readonly, copy) NSString *name;
@end

/* A form field's camunda:property. */
@interface WKDFieldProperty : WKDValue
@property (nonatomic, readonly, copy) NSString *propertyId;
@property (nonatomic, readonly, copy) NSString *value;
@end

/* camunda:formField. */
@interface WKDFormField : WKDValue
@property (nonatomic, readonly, copy) NSString *fieldId;
@property (nonatomic, readonly, copy) NSString *label;
@property (nonatomic, readonly, copy) NSString *type;
@property (nonatomic, readonly, copy) NSString *defaultValue;
@property (nonatomic, readonly) BOOL required;
@property (nonatomic, readonly) BOOL readOnly;
@property (nonatomic, readonly, copy) NSArray<WKDFieldConstraint *> *constraints;
@property (nonatomic, readonly, copy) NSArray<WKDFieldValue *> *values;
@property (nonatomic, readonly, copy) NSArray<WKDFieldProperty *> *properties;
@end

/* An ORMKit model or flow the process imports, by its place beside it. */
@interface WKDImport : WKDValue
@property (nonatomic, readonly, copy) NSString *location;
@end

/* The tables -- and the settings held in what holds them -- of nodes,
 * flows and processes, for WKDSetting. */
NSArray<WKDSetting *> *WKDNodeTables(void);
NSArray<WKDSetting *> *WKDFlowTables(void);
NSArray<WKDSetting *> *WKDProcessTables(void);
