/*
 * UDCode's BPMN and DMN extension -- the engine's problems with a document
 * as its issues (see WKUIssues.h).
 *
 * Copyright (C) 2026 the WorkflowKit contributors. GNU LGPL 2.1.
 */
#import "WKUIssues.h"
#import <UDCodeKit/UDCodeDocument.h>
#import <UDPieceTable/UDTextModel.h>
#if __has_include(<WorkflowKit/WorkflowKit.h>)
#import <WorkflowKit/WorkflowKit.h>
#else
#import "WorkflowKit.h"
#endif

@implementation WKUIssues
{
	__weak UDCodeDocument *_document;
	UDDiagnosticSource _source;
	/* Each issue's element, by its diagnostic's line and message. */
	NSMutableDictionary<NSString *, NSString *> *_elements;
	/* Each issue's problem, the same way. */
	NSMutableDictionary<NSString *, WFProblem *> *_problems;
}

- (instancetype)initWithDocument:(UDCodeDocument *)document source:(UDDiagnosticSource)source
{
	if ((self = [super init])) {
		_document = document;
		_source = [source copy];
		_elements = [NSMutableDictionary dictionary];
		_problems = [NSMutableDictionary dictionary];
	}
	return self;
}

static NSString *
WKUIssueKey(NSInteger line, NSString *message)
{
	return [NSString stringWithFormat:@"%ld %@", (long)line, message];
}

- (void)showProblems:(NSArray<WFProblem *> *)problems fileName:(NSString *)fileName
{
	UDCodeDocument *document = _document;
	NSMutableArray *items = [NSMutableArray array];
	[_elements removeAllObjects];
	[_problems removeAllObjects];
	NSString *text = [document.textModel getValue] ?: @"";
	for (WFProblem *problem in problems) {
		NSInteger line = MAX((NSInteger)problem.line, 1);
		NSRange at = problem.elementId != nil
			? [text rangeOfString:[NSString stringWithFormat:@"id=\"%@\"", problem.elementId]]
			: NSMakeRange(NSNotFound, 0);
		if (at.location != NSNotFound) {
			line = [document.textModel getPositionAt:(NSInteger)at.location].line;
		}
		NSString *message = problem.resourceName != nil && fileName != nil
		                    && ![problem.resourceName isEqualToString:fileName]
			? [NSString stringWithFormat:@"%@: %@", problem.resourceName, problem.message] : problem.message;
		[items addObject:[[UDDiagnosticItem alloc] initWithLine:line column:0 message:message
		                                               severity:problem.isAdvice ? UDDiagnosticSeverityWarning
		                                                                          : UDDiagnosticSeverityError
		                                                 source:_source]];
		if (problem.elementId != nil) {
			[_elements setObject:problem.elementId forKey:WKUIssueKey(line, message)];
		}
		[_problems setObject:problem forKey:WKUIssueKey(line, message)];
	}
	[document.diagnosticStore setDiagnostics:items forSource:_source];
}

- (NSString *)elementIdOf:(UDDiagnosticItem *)diagnostic
{
	return [_elements objectForKey:WKUIssueKey(diagnostic.line, diagnostic.message)];
}

- (WFProblem *)problemOf:(UDDiagnosticItem *)diagnostic
{
	return [_problems objectForKey:WKUIssueKey(diagnostic.line, diagnostic.message)];
}

@end
