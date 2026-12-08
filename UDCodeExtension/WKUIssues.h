/*
 * UDCode's BPMN and DMN extension -- the engine's problems with a document
 * as its issues.
 *
 * Copyright (C) 2026 the WorkflowKit contributors. GNU LGPL 2.1.
 */
#import <Foundation/Foundation.h>
#import <UDCodeKit/UDDiagnosticStore.h>

@class UDCodeDocument;
@class WFProblem;

/*
 * A document's issues from the engine's problems with it, under one
 * source: each at the line its element's id is written on, or the
 * problem's own line when it is about no element the text has; and which
 * element an issue is about, for showing it.
 */
@interface WKUIssues : NSObject

- (instancetype)initWithDocument:(UDCodeDocument *)document source:(UDDiagnosticSource)source;

/* The problems, as the document's issues of the source. A problem with a
 * file other than `fileName` -- a form deployed with it -- says which. */
- (void)showProblems:(NSArray<WFProblem *> *)problems fileName:(NSString *)fileName;

/* The id of the element the issue is about; nil when it is about none. */
- (NSString *)elementIdOf:(UDDiagnosticItem *)diagnostic;
/* The problem the issue was made from; nil when it is not one of these. */
- (WFProblem *)problemOf:(UDDiagnosticItem *)diagnostic;

@end
