#import <Foundation/Foundation.h>

/* What a journal keeps the record of: a model whose elements' states and
 * own lists it can take and put back. */
@protocol WKDJournalElement <NSObject>
- (NSDictionary *)journalState;
- (void)restoreJournalState:(NSDictionary *)state;
@end

@protocol WKDJournalModel <WKDJournalElement>
/* After an undo or a redo: the elements whose states were put back, to be
 * written at the next write -- those in the model now as changed, those no
 * longer in it as removed. */
- (void)journalDidRestore:(NSArray<id<WKDJournalElement>> *)elements;
@end

/*
 * What one editor operation changed, to undo and redo it: each element it
 * touched -- its values and links -- as it was before and after, recorded
 * the first time it is touched in the step, and the model's own lists. An
 * operation touches a few elements, so neither the step nor its undo costs
 * the size of the model. The XML is not the journal's: the writer writes
 * what the states say when the document is next asked for.
 */
@interface WKDJournalStep : NSObject
@end

@interface WKDJournal : NSObject

- (instancetype)initWithModel:(id<WKDJournalModel>)model;

/* A step begins; until it ends, what is touched is recorded. */
- (void)begin;
/* The step, with the model's state after it; nil when nothing changed. */
- (WKDJournalStep *)end;
@property (nonatomic, readonly) BOOL isRecording;

/* Before an element's values or links change. */
- (void)willChange:(id<WKDJournalElement>)element;
/* Before the model's own lists change: its nodes, flows, lanes. */
- (void)willChangeModel;

/* The step undone -- the model as it was before it -- and the step that
 * redoes it. */
- (WKDJournalStep *)undo:(WKDJournalStep *)step;

/* The later step's changes made part of the earlier: for a burst of nudges
 * undone at once. */
- (void)merge:(WKDJournalStep *)later into:(WKDJournalStep *)earlier;

@end
