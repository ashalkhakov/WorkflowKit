#import <Foundation/Foundation.h>

/*
 * A form as the server gives it: its XForms document, as deployed or as
 * the engine wrote it for a form of fields, and apart from it the
 * instance the form opens with, the task's own.
 */
@interface WDForm : NSObject

- (instancetype)initWithDocument:(NSString *)document instance:(NSString *)instance;

@property (nonatomic, readonly, copy) NSString *document;
@property (nonatomic, readonly, copy) NSString *instance;

/* What the form view runs: the document with the instance in place of its
 * first model's default one; nil, with the error, when either is not one
 * the form view can run. */
- (NSString *)documentToShow:(NSError **)error;

@end

extern NSString * const WDXFormsNamespace;
