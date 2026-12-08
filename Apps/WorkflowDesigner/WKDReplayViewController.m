#import "WKDReplayViewController.h"
#import "WKDReplay.h"

/* How long each step is shown while playing. */
static const NSTimeInterval WKDReplayPace = 0.8;

@implementation WKDReplayViewController
{
	NSTimer *_timer;
}

- (instancetype)initWithProcessEditor:(WKDProcessEditor *)processEditor
{
	if ((self = [super initWithNibName:@"WKDReplay" bundle:[NSBundle bundleForClass:[WKDReplayViewController class]]])) {
		_processEditor = processEditor;
	}
	return self;
}

- (void)dealloc
{
	[_timer invalidate];
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)loadView
{
	[super loadView];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(replayDidBeginOrEnd:)
	                                             name:WKDProcessEditorReplayDidChangeNotification
	                                           object:_processEditor];
	[self replayDidBeginOrEnd:nil];
}

- (void)replayDidBeginOrEnd:(NSNotification *)notification
{
	[self pause];
	NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
	[center removeObserver:self name:WKDReplayDidChangeNotification object:nil];
	if (_processEditor.replay != nil) {
		[center addObserver:self selector:@selector(replayDidStep:) name:WKDReplayDidChangeNotification
		             object:_processEditor.replay];
	}
	[self replayDidStep:nil];
}

- (void)replayDidStep:(NSNotification *)notification
{
	WKDReplay *replay = _processEditor.replay;
	[self.summaryField setStringValue:[replay summary] ?: @""];
	[self.summaryField setToolTip:[replay summary]];
	[self.backButton setEnabled:replay != nil && !replay.atStart];
	[self.forwardButton setEnabled:replay != nil && !replay.atEnd];
	[self.playButton setEnabled:replay != nil];
	[self.playButton setTitle:self.playing ? @"Pause" : @"Play"];
}

- (IBAction)stepBack:(id)sender
{
	[self pause];
	[_processEditor.replay stepBack];
}

- (IBAction)stepForward:(id)sender
{
	[self pause];
	[_processEditor.replay stepForward];
}

- (IBAction)play:(id)sender
{
	WKDReplay *replay = _processEditor.replay;
	if (self.playing || replay == nil) {
		[self pause];
		return;
	}
	if (replay.atEnd) {
		replay.index = 0;
	}
	_playing = YES;
	_timer = [NSTimer scheduledTimerWithTimeInterval:WKDReplayPace target:self selector:@selector(tick:)
	                                        userInfo:nil repeats:YES];
	[self replayDidStep:nil];
}

- (void)tick:(NSTimer *)timer
{
	[_processEditor.replay stepForward];
	if (_processEditor.replay == nil || _processEditor.replay.atEnd) {
		[self pause];
	}
}

- (void)pause
{
	[_timer invalidate];
	_timer = nil;
	if (_playing) {
		_playing = NO;
		[self replayDidStep:nil];
	}
}

- (IBAction)done:(id)sender
{
	[_processEditor endReplay];
}

@end
