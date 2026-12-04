#pragma once

#import <Cocoa/Cocoa.h>

@class TrackInfo;

NS_ASSUME_NONNULL_BEGIN

@protocol NowPlayingViewDelegate <NSObject>
- (void)nowPlayingViewDidPressPrevious;
- (void)nowPlayingViewDidPressPlayPause;
- (void)nowPlayingViewDidPressNext;
- (void)nowPlayingViewDidPressStop;
- (void)nowPlayingViewDidToggleShuffle;
- (void)nowPlayingViewDidCycleRepeat;
- (void)nowPlayingViewDidToggleMute;
- (void)nowPlayingViewDidSeekToPosition:(double)fraction;
- (void)nowPlayingViewDidChangeVolume:(float)volume;
- (void)nowPlayingViewDidReceiveDroppedPaths:(NSArray<NSString *> *)paths;
- (void)nowPlayingViewDidTapTrackInfoOnArtist:(BOOL)onArtist;   // NO: title / album
- (void)nowPlayingViewDidRequestSetRating:(NSInteger)rating;
- (void)nowPlayingViewDidPressUpNext;
- (void)nowPlayingViewDidPressArtView;
- (void)nowPlayingViewDidPressFullScreen;
- (void)nowPlayingViewDidPressVisualizer;
@end

@interface NowPlayingView : NSView

@property (nonatomic, weak, nullable) id<NowPlayingViewDelegate> delegate;
@property (nonatomic, strong, nullable) NSImage *artworkImage;
@property (nonatomic, strong, nullable) TrackInfo *trackInfo;
@property (nonatomic, assign) double playbackPosition;
@property (nonatomic, assign) double trackDuration;
@property (nonatomic, assign) BOOL isPlaying;
// "Loading…" while a song opens: spinner over the cover; replaces "Nothing queued" when no track is shown.
@property (nonatomic, copy, nullable) NSString *statusText;
@property (nonatomic, assign) BOOL isPaused;
@property (nonatomic, assign) float volume;
// 0=Default, 1=RepeatAll, 2=RepeatOne, 3=Random, 4=Shuffle(tracks), 5=Shuffle(albums), 6=Shuffle(folders)
@property (nonatomic, assign) NSInteger playbackOrder;
// Highlights the Up Next button while its popover is shown.
@property (nonatomic, assign) BOOL upNextActive;
// ShellVanced is in the layout: the Now Playing view button is offered (hidden otherwise).
@property (nonatomic, assign) BOOL artViewAvailable;
// Highlights the Now Playing view button while that page is shown.
@property (nonatomic, assign) BOOL artViewActive;
// The Visualizer page can be opened (ShellVanced running and MilkVanced installed).
@property (nonatomic, assign) BOOL visualizerAvailable;
// Highlights the Visualizer button while that page is shown.
@property (nonatomic, assign) BOOL visualizerActive;
// ShellVanced reports the Now Playing view in full screen: Full Screen button shows its exit state.
@property (nonatomic, assign) BOOL fullScreenActive;
// The Up Next button when visible, else nil (popover falls back to the bar).
@property (nonatomic, readonly, nullable) NSView *upNextAnchorView;
// Stopped only: Play has something to start (Now Playing has items).
// Ignored while playing/paused (Play/Pause is always enabled then).
@property (nonatomic, assign) BOOL canStartPlayback;

// A shortcut key was just used by PlayVanced's own key handling: hide the ⌘ hints.
- (void)interruptShortcutHints;

- (void)clearDisplay;
// Short accent pulse on the Up Next button plus a transient label beside it.
- (void)flashUpNextFeedback:(NSString *)text;

@end

NS_ASSUME_NONNULL_END
