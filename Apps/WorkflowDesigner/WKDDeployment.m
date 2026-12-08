#import "WKDDeployment.h"
#import "WKDDecisions.h"
#import "WKDModel.h"
#import "WKDXML.h"
#if __has_include(<WorkflowKit/WorkflowKit.h>)
#import <WorkflowKit/WorkflowKit.h>
#else
#import "WorkflowKit.h"
#endif

/* The ids of the decisions a DMN file defines. */
static NSArray<NSString *> *
WKDDecisionsIn(NSString *text)
{
	NSXMLDocument *document = [[NSXMLDocument alloc] initWithXMLString:text options:0 error:NULL];
	NSMutableArray *ids = [NSMutableArray array];
	for (NSXMLNode *child in [[document rootElement] children]) {
		if ([child kind] == NSXMLElementKind && [[child localName] isEqualToString:@"decision"]) {
			NSString *decisionId = WKDAttribute((NSXMLElement *)child, @"id");
			if (decisionId != nil) {
				[ids addObject:decisionId];
			}
		}
	}
	return ids;
}

static BOOL
WKDWriteDocument(NSXMLDocument *document, NSURL *url, NSError **error)
{
	return [[document XMLDataWithOptions:NSXMLNodePrettyPrint | NSXMLNodeCompactEmptyElement]
	           writeToURL:url options:NSDataWritingAtomic error:error];
}

@implementation WKDDeployment
{
	NSDictionary<NSString *, NSString *> *_edited;
}

- (instancetype)initWithModel:(WKDModel *)model
                    directory:(NSURL *)directory
                       edited:(NSDictionary<NSString *, NSString *> *)edited
{
	if ((self = [super init])) {
		_model = model;
		_directory = directory;
		_edited = [edited copy] ?: @{};
	}
	return self;
}

- (NSArray<NSString *> *)embeddedForms
{
	NSMutableArray *forms = [NSMutableArray array];
	for (WKDNode *node in _model.nodes) {
		NSString *name = node.embeddedForm;
		if (name != nil && ![forms containsObject:name]) {
			[forms addObject:name];
		}
	}
	return forms;
}

- (NSArray<NSString *> *)decisionKeys
{
	NSMutableArray *keys = [NSMutableArray array];
	for (WKDNode *node in _model.nodes) {
		NSString *key = node.elementType.evaluatesDecision ? node.decisionKey : nil;
		if (key != nil && ![keys containsObject:key]) {
			[keys addObject:key];
		}
	}
	return keys;
}

/* The text of a file beside it, as an editor has it if one does. */
- (NSString *)textOf:(NSString *)name
{
	NSString *text = [_edited objectForKey:name];
	return text != nil || _directory == nil ? text
		: [NSString stringWithContentsOfURL:[_directory URLByAppendingPathComponent:name]
		                           encoding:NSUTF8StringEncoding error:NULL];
}

/* The DMN files beside it, name to text. */
- (NSDictionary<NSString *, NSString *> *)decisionFiles
{
	NSMutableSet *names = [NSMutableSet setWithArray:[_edited allKeys]];
	if (_directory != nil) {
		[names addObjectsFromArray:[[NSFileManager defaultManager] contentsOfDirectoryAtPath:[_directory path]
		                                                                                error:NULL]];
	}
	NSMutableDictionary *files = [NSMutableDictionary dictionary];
	for (NSString *name in names) {
		NSString *text = [[name pathExtension] isEqualToString:@"dmn"] ? [self textOf:name] : nil;
		if (text != nil) {
			[files setObject:text forKey:name];
		}
	}
	return files;
}

- (NSString *)fileDefiningDecision:(NSString *)key
{
	NSDictionary *files = [self decisionFiles];
	for (NSString *name in [[files allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		if ([WKDDecisionsIn([files objectForKey:name]) containsObject:key]) {
			return name;
		}
	}
	return nil;
}

- (NSDictionary<NSString *, NSString *> *)resourcesNamed:(NSString *)fileName missing:(NSArray<NSString *> **)missing
{
	NSMutableDictionary *resources = [NSMutableDictionary dictionary];
	[resources setObject:[_model.document XMLStringWithOptions:NSXMLNodePrettyPrint] forKey:fileName];
	NSMutableArray *absent = [NSMutableArray array];
	for (NSString *form in [self embeddedForms]) {
		NSString *text = [self textOf:form];
		if (text != nil) {
			[resources setObject:text forKey:form];
		} else {
			[absent addObject:form];
		}
	}
	NSArray *keys = [self decisionKeys];
	if ([keys count] > 0) {
		NSDictionary *files = [self decisionFiles];
		for (NSString *name in files) {
			for (NSString *decisionId in WKDDecisionsIn([files objectForKey:name])) {
				if ([keys containsObject:decisionId]) {
					[resources setObject:[files objectForKey:name] forKey:name];
				}
			}
		}
	}
	if (missing != NULL) {
		*missing = absent;
	}
	return [absent count] == 0 ? resources : nil;
}

- (NSDictionary<NSString *, NSData *> *)formsBeside
{
	NSMutableDictionary *forms = [NSMutableDictionary dictionary];
	NSArray *names = [[self embeddedForms] arrayByAddingObjectsFromArray:
		[WFModelForms importsOfProcess:[_model.document XMLData]]];
	for (NSString *name in _directory != nil ? names : @[]) {
		NSData *bytes = [NSData dataWithContentsOfURL:[_directory URLByAppendingPathComponent:name]];
		if (bytes != nil) {
			[forms setObject:bytes forKey:name];
		}
	}
	return forms;
}

- (NSXMLDocument *)formGeneratedFor:(NSString *)elementId error:(NSError **)error
{
	WFProcessDefinition *definition = [WFBpmnReader definitionFromXMLString:[_model.document XMLString] error:error];
	if (definition == nil) {
		return nil;
	}
	WFFormDefinition *form = [[definition flowNodeWithId:elementId] form]
		?: [WFFormDefinition formWithKey:nil fields:@[] businessKeyFieldId:nil];
	return [form XFormsDocument];
}

- (NSURL *)formFileOf:(WKDNode *)node error:(NSError **)error
{
	NSString *name = node.embeddedForm ?: [node.elementId stringByAppendingPathExtension:@"xhtml"];
	NSURL *url = [_directory URLByAppendingPathComponent:name];
	if (![[NSFileManager defaultManager] fileExistsAtPath:[url path]]) {
		NSXMLDocument *made = [self formGeneratedFor:node.elementId error:error];
		if (made == nil || !WKDWriteDocument(made, url, error)) {
			return nil;
		}
	}
	return url;
}

- (NSURL *)decisionFileOf:(WKDNode *)node key:(NSString *)key error:(NSError **)error
{
	NSString *name = [self fileDefiningDecision:key] ?: [key stringByAppendingPathExtension:@"dmn"];
	NSURL *url = [_directory URLByAppendingPathComponent:name];
	if (![[NSFileManager defaultManager] fileExistsAtPath:[url path]]
	    && !WKDWriteDocument([WKDDmnEditor newDecisionsDocumentWithDecision:key named:node.name], url, error)) {
		return nil;
	}
	return url;
}

@end
