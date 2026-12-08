#import <Foundation/Foundation.h>

@class WKDModelElement;

/* Where an element's XML keeps a setting. */
typedef NS_ENUM(NSInteger, WKDSettingPlace) {
	/* An attribute of its own: name, calledElement. */
	WKDSettingAttribute,
	/* camunda:<local>. */
	WKDSettingCamunda,
	/* An attribute in WorkflowKit's own namespace. */
	WKDSettingExtension,
	/* The text of a bpmn child: documentation. */
	WKDSettingChildText,
	/* A bpmn child written as an expression (tFormalExpression). */
	WKDSettingExpression,
	/* The text of a camunda element in its extensionElements. */
	WKDSettingExtensionText,
	/* Where a subclass says: a table (WKDTables.h). */
	WKDSettingOther,
};

/*
 * A value the model holds for an element -- one of its typed properties,
 * by key -- and where the element's XML keeps it: read into the model when
 * a document is opened, written back where it differs when the model is
 * written. A flag is an NSNumber holding a BOOL, its absence the default;
 * anything else a string, its absence nil.
 */
@interface WKDSetting : NSObject
@property (nonatomic, readonly, copy) NSString *key;
@property (nonatomic, readonly) WKDSettingPlace place;
@property (nonatomic, readonly, copy) NSString *local;
@property (nonatomic, readonly) BOOL isFlag;
@property (nonatomic, readonly) BOOL flagDefault;
/* The bpmn child it is kept in -- the loop's characteristics, the event's
 * definition -- or nil for the element itself. Without that child it is
 * empty, and it is written only where the child is. */
@property (nonatomic, readonly, copy) NSString *holder;
/* What an element type's own attributes and extensions call it
 * (WKDElementType): camunda:assignee, calledElement, formData, in. */
@property (nonatomic, copy) NSString *xmlName;

/* For a subclass, which reads and writes it itself. */
- (instancetype)initWithKey:(NSString *)key;

/* Those of each kind of element. */
+ (NSArray<WKDSetting *> *)settingsOf:(WKDModelElement *)element;
+ (NSArray<WKDSetting *> *)settingsOfClass:(Class)elementClass;

/* What an element without it has: nil, a flag's default, an empty table. */
- (id)emptyValue;
- (id)readFrom:(NSXMLElement *)element document:(NSXMLDocument *)document;
/* Written into the element: the default, nil or empty removes it. */
- (void)write:(id)value to:(NSXMLElement *)element document:(NSXMLDocument *)document;
/* For a subclass: read from and written to its place, its holder found. */
- (id)readIn:(NSXMLElement *)element document:(NSXMLDocument *)document;
- (void)write:(id)value into:(NSXMLElement *)element document:(NSXMLDocument *)document;
@end

/* A setting read and written by blocks, a string; nil for none. */
@interface WKDBlockSetting : WKDSetting
@property (nonatomic, copy) id (^reads)(NSXMLElement *element, NSXMLDocument *document);
@property (nonatomic, copy) void (^writes)(NSXMLElement *element, id value, NSXMLDocument *document);
@end
