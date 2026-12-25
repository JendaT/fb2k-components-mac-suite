//
//  PlaybackControlsView.h
//  foo_jl_playback_controls_ext
//
//  Main container view with transport buttons, volume, and track info
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "playback_controls/ButtonOrder.h"
#include "playback_controls/VolumeMemory.h"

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
- (void)controlsViewDidToggleDeviceMute:(NSView *)view;
- (void)controlsViewDidTapTrackInfo:(NSView *)view;
- (void)controlsViewDidRequestEditMode:(NSView *)view;
- (void)controlsViewDidChangeButtonOrder:(NSView *)view;
- (void)controlsViewDidRequestContextMenu:(NSView *)view atPoint:(NSPoint)point;
@end

@interface PlaybackControlsView : NSView <NSDraggingSource, NSDraggingDestination>

@property (nonatomic, weak, nullable) id<PlaybackControlsViewDelegate> delegate;
@property (nonatomic, assign, readonly) BOOL isCompactMode;
@property (nonatomic, assign, readonly) BOOL isEditingMode;

// The order says whether the view is compact, too. A drop in edit mode changes it, then
// controlsViewDidChangeButtonOrder: follows. The memory has to outlive the view.
- (instancetype)initWithOrder:(std::shared_ptr<jl::playback_controls::ButtonOrder>)order
                       memory:(jl::playback_controls::VolumeMemory &)memory;

// Update display state
- (void)updatePlayPauseState:(BOOL)isPlaying isPaused:(BOOL)isPaused;
- (void)updateVolume:(float)volumeDB;
- (void)updateStepVolume:(int)value canStepDown:(BOOL)canStepDown canStepUp:(BOOL)canStepUp
             deviceMuted:(nullable NSNumber *)deviceMuted;
- (void)updateTrackInfoWithTopRow:(NSString *)topRow bottomRow:(NSString *)bottomRow;

// Editing mode
- (void)enterEditingMode;
- (void)exitEditingMode;

@end

NS_ASSUME_NONNULL_END
