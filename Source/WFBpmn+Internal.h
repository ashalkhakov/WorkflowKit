#import "WFBpmn.h"
#import "WFDeployment+Internal.h"
#import "WFFlowElements.h"
#import "WFCondition.h"
#import "WFDuration.h"
#import "WFTimers.h"
#import "WFFeelInternal.h"
#include <math.h>

/* What the BPMN reader and writer share. */

/* The expression Camunda models write to pass the business key on. */
static NSString * const WFBusinessKeyExpression = @"#{execution.processBusinessKey}";

static inline NSError *
WFBpmnError(NSString *format, ...)
{
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	return [NSError errorWithDomain:WFErrorDomain
	                           code:WFErrorInvalidBpmn
	                       userInfo:@{ NSLocalizedDescriptionKey: message }];
}

static inline WFAttributeKind
WFFormAttributeKind(WFFormFieldType type)
{
	switch (type) {
	case WFFormFieldTypeLong:
		return WFAttributeKindNumber;
	case WFFormFieldTypeDate:
		return WFAttributeKindDate;
	default:
		return WFAttributeKindString;
	}
}
