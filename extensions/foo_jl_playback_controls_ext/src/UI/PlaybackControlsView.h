//
//  PlaybackControlsView.h
//  foo_jl_playback_controls_ext
//
//  Main container view with transport buttons, volume, and track info
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class PlaybackControlsView;

// The sender is the classic view or, in JL Shell's bar, PlaybackControlsStackedView.
@protocol PlaybackControlsViewDelegate <NSObject>
@optional
- (void)controlsViewDidTapPlayPause:(NSView *)view;
- (void)controlsViewDidTapStop:(NSView *)view;
- (void)controlsViewDidTapPrevious:(NSView *)view;
- (void)controlsViewDidTapNext:(NSView *)view;
- (void)controlsView:(NSView *)view didChangeVolume:(float)volume;
// direction is +1 for "+", -1 for "-" (custom volume)
- (void)controlsView:(NSView *)view didStepVolume:(int)direction;
- (void)controlsViewDidTapTrackInfo:(NSView *)view;
- (void)controlsViewDidRequestEditMode:(NSView *)view;
- (void)controlsViewDidChangeButtonOrder:(NSView *)view;
- (void)controlsViewDidRequestContextMenu:(NSView *)view atPoint:(NSPoint)point;
@end

// Button type identifiers
typedef NS_ENUM(NSInteger, PlaybackButtonType) {
    PlaybackButtonTypePrevious = 0,
    PlaybackButtonTypeStop = 1,
    PlaybackButtonTypePlayPause = 2,
    PlaybackButtonTypeNext = 3,
    PlaybackButtonTypeVolume = 4,
    PlaybackButtonTypeTrackInfo = 5
};

// Where the track info sits (values match playback_controls_config::TrackInfoPosition)
typedef NS_ENUM(NSInteger, PlaybackTrackInfoPosition) {
    PlaybackTrackInfoPositionInline = 0,
    PlaybackTrackInfoPositionTop = 1,
    PlaybackTrackInfoPositionBottom = 2,
    PlaybackTrackInfoPositionHidden = 3
};

@interface PlaybackControlsView : NSView <NSDraggingSource, NSDraggingDestination>

@property (nonatomic, weak, nullable) id<PlaybackControlsViewDelegate> delegate;
@property (nonatomic, assign, readonly) BOOL isCompactMode;
// Switches between compact and full in place (Display Mode menu)
- (void)setCompactMode:(BOOL)compact;
@property (nonatomic, assign, readonly) BOOL isEditingMode;
@property (nonatomic, assign) PlaybackTrackInfoPosition trackInfoPosition;
@property (nonatomic, assign) BOOL showsTime;
// When the panel is tall enough: title / buttons + time / volume on three lanes
@property (nonatomic, assign) BOOL expandsWhenTall;
@property (nonatomic, assign, readonly) BOOL isExpanded;
// Three lanes: time at the left end of the button lane instead of the right
@property (nonatomic, assign) BOOL laneTimeOnLeft;
// Three lanes: artist/title aligned to the right end of its lane instead of the left
@property (nonatomic, assign) BOOL laneTitleOnRight;
// Solid background fill; nil leaves the panel transparent (system look)
@property (nonatomic, strong, nullable) NSColor *backgroundFill;
// Volume slider fill; nil uses the system accent colour
@property (nonatomic, strong, nullable) NSColor *volumeFillColor;

// Initialize with display mode
- (instancetype)initWithCompactMode:(BOOL)compact;

// Update display state
- (void)updatePlayPauseState:(BOOL)isPlaying isPaused:(BOOL)isPaused;
- (void)updateVolume:(float)volumeDB;
- (void)updateStepVolume:(int)value canStepDown:(BOOL)canStepDown canStepUp:(BOOL)canStepUp;
- (void)updateTrackInfoWithTopRow:(NSString *)topRow bottomRow:(NSString *)bottomRow;

// Button ordering
- (NSArray<NSNumber *> *)buttonOrder;
- (void)setButtonOrder:(NSArray<NSNumber *> *)order;

// Editing mode
- (void)enterEditingMode;
- (void)exitEditingMode;

@end

NS_ASSUME_NONNULL_END
