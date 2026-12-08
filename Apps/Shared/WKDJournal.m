#import "WKDJournal.h"

@interface WKDJournalStep ()
@property (nonatomic, strong) NSMapTable<id<WKDJournalElement>, NSDictionary *> *before;
@property (nonatomic, strong) NSMapTable<id<WKDJournalElement>, NSDictionary *> *after;
@property (nonatomic, strong) NSMutableArray<id<WKDJournalElement>> *order;
@property (nonatomic, strong) NSDictionary *modelBefore;
@property (nonatomic, strong) NSDictionary *modelAfter;
@end

@implementation WKDJournalStep

- (instancetype)init
{
	if ((self = [super init])) {
		NSPointerFunctionsOptions keys = NSPointerFunctionsObjectPointerPersonality | NSPointerFunctionsStrongMemory;
		_before = [NSMapTable mapTableWithKeyOptions:keys valueOptions:NSPointerFunctionsStrongMemory];
		_after = [NSMapTable mapTableWithKeyOptions:keys valueOptions:NSPointerFunctionsStrongMemory];
		_order = [NSMutableArray array];
	}
	return self;
}

/* The step that takes this one back: the states the other way round. */
- (WKDJournalStep *)inverse
{
	WKDJournalStep *inverse = [[WKDJournalStep alloc] init];
	inverse.before = _after;
	inverse.after = _before;
	inverse.order = _order;
	inverse.modelBefore = _modelAfter;
	inverse.modelAfter = _modelBefore;
	return inverse;
}

@end

@implementation WKDJournal
{
	__weak id<WKDJournalModel> _model;
	WKDJournalStep *_step;
}

- (instancetype)initWithModel:(id<WKDJournalModel>)model
{
	if ((self = [super init])) {
		_model = model;
	}
	return self;
}

- (BOOL)isRecording
{
	return _step != nil;
}

- (void)begin
{
	_step = [[WKDJournalStep alloc] init];
}

- (WKDJournalStep *)end
{
	WKDJournalStep *step = _step;
	_step = nil;
	if ([step.order count] == 0 && step.modelBefore == nil) {
		return nil;
	}
	for (id<WKDJournalElement> element in step.order) {
		[step.after setObject:[element journalState] forKey:element];
	}
	if (step.modelBefore != nil) {
		step.modelAfter = [_model journalState];
	}
	return step;
}

- (void)willChange:(id<WKDJournalElement>)element
{
	if (_step == nil || element == nil || [_step.before objectForKey:element] != nil) {
		return;
	}
	[_step.before setObject:[element journalState] forKey:element];
	[_step.order addObject:element];
}

- (void)willChangeModel
{
	if (_step != nil && _step.modelBefore == nil) {
		_step.modelBefore = [_model journalState];
	}
}

- (void)merge:(WKDJournalStep *)later into:(WKDJournalStep *)earlier
{
	for (id<WKDJournalElement> element in later.order) {
		if ([earlier.before objectForKey:element] == nil) {
			[earlier.before setObject:[later.before objectForKey:element] forKey:element];
			[earlier.order addObject:element];
		}
		[earlier.after setObject:[later.after objectForKey:element] forKey:element];
	}
	if (later.modelBefore != nil) {
		if (earlier.modelBefore == nil) {
			earlier.modelBefore = later.modelBefore;
		}
		earlier.modelAfter = later.modelAfter;
	}
}

- (WKDJournalStep *)undo:(WKDJournalStep *)step
{
	WKDJournalStep *inverse = [step inverse];
	if (inverse.modelAfter != nil) {
		[_model restoreJournalState:inverse.modelAfter];
	}
	for (id<WKDJournalElement> element in inverse.order) {
		[element restoreJournalState:[inverse.after objectForKey:element]];
	}
	[_model journalDidRestore:inverse.order];
	return inverse;
}

@end
