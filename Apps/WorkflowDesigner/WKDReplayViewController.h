#import <AppKit/AppKit.h>
#import "WKDProcessEditor.h"

/*
 * The replay bar, from WKDReplay.xib: steps the process editor's replay
 * (WKDReplay) back and forward, or plays it a step at a time, says where
 * it is, and ends it (Done). Shown by its host while there is a replay.
 */
@interface WKDReplayViewController : NSViewController

- (instancetype)initWithProcessEditor:(WKDProcessEditor *)processEditor;
@property (nonatomic, readonly, strong) WKDProcessEditor *processEditor;

@property (nonatomic, weak) IBOutlet NSTextField *summaryField;
@property (nonatomic, weak) IBOutlet NSButton *backButton;
@property (nonatomic, weak) IBOutlet NSButton *forwardButton;
@property (nonatomic, weak) IBOutlet NSButton *playButton;
/* Stepping on by itself, until the last step. */
@property (nonatomic, readonly, getter=isPlaying) BOOL playing;

- (IBAction)stepBack:(id)sender;
- (IBAction)stepForward:(id)sender;
/* Plays from where it is, from the first step at the last; or pauses. */
- (IBAction)play:(id)sender;
- (IBAction)done:(id)sender;

@end
