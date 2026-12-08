#import "WKDReplay.h"
#if __has_include(<WorkflowKit/WorkflowKit.h>)
#import <WorkflowKit/WorkflowKit.h>
#else
#import "WorkflowKit.h"
#endif

NSString * const WKDReplayDidChangeNotification = @"WKDReplayDidChange";

@implementation WKDReplay

- (instancetype)initWithProblem:(WFProblem *)problem
{
	if ([problem.trace count] == 0) {
		return nil;
	}
	if ((self = [super init])) {
		_problem = problem;
		_steps = [problem.trace copy];
	}
	return self;
}

- (void)setIndex:(NSUInteger)index
{
	index = MIN(index, [_steps count] - 1);
	if (index == _index) {
		return;
	}
	_index = index;
	[[NSNotificationCenter defaultCenter] postNotificationName:WKDReplayDidChangeNotification object:self];
}

- (BOOL)atStart
{
	return _index == 0;
}

- (BOOL)atEnd
{
	return _index + 1 >= [_steps count];
}

- (WFTraceStep *)step
{
	return [_steps objectAtIndex:_index];
}

- (NSCountedSet<NSString *> *)tokens
{
	return [[NSCountedSet alloc] initWithArray:[self step].tokens];
}

- (NSString *)stepElementId
{
	return [self step].elementId;
}

- (NSSet<NSString *> *)ran
{
	NSMutableSet *ran = [NSMutableSet set];
	for (NSUInteger i = 0; i <= _index; i++) {
		NSString *elementId = [[_steps objectAtIndex:i] elementId];
		if (elementId != nil) {
			[ran addObject:elementId];
		}
	}
	return ran;
}

- (NSString *)summary
{
	NSString *what = [self stepElementId] == nil ? @"it begins"
		: [NSString stringWithFormat:@"%@ ran", [self stepElementId]];
	NSString *summary = [NSString stringWithFormat:@"Step %lu of %lu: %@", (unsigned long)_index + 1,
		(unsigned long)[_steps count], what];
	return [self atEnd] ? [NSString stringWithFormat:@"%@ — %@", summary, self.problem.message] : summary;
}

- (void)stepForward
{
	self.index = _index + 1;
}

- (void)stepBack
{
	if (_index > 0) {
		self.index = _index - 1;
	}
}

@end
