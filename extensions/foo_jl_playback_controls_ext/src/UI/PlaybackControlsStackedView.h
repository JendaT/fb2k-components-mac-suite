//
//  PlaybackControlsStackedView.h
//  foo_jl_playback_controls_ext
//
//  The stacked layout, used when JL Shell hosts Playback Controls in its bar
//  or top band (jl_slot bar or top): the track name as a row of its own
//  across the full width, and below it Previous, Stop, Play/Pause and Next,
//  the time and the volume. It draws no background, so the shell's surface
//  shows through, and it has no edit mode, button order, display mode or
//  context menu of its own. A right-click goes on up to the host.
//
//  Measurements: core/playback_controls/StackedLayout.h.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "PlaybackControlsDisplay.h"
#include "playback_controls/VolumeMemory.h"

NS_ASSUME_NONNULL_BEGIN

@interface PlaybackControlsStackedView : NSView <PlaybackControlsDisplay>

@property (nonatomic, weak, nullable) id<PlaybackControlsViewDelegate> delegate;

// The memory has to outlive the view
- (instancetype)initWithMemory:(jl::playback_controls::VolumeMemory &)memory;

- (void)updatePlayPauseState:(BOOL)isPlaying isPaused:(BOOL)isPaused;
- (void)updateVolume:(float)volumeDB;
- (void)updateStepVolume:(int)value canStepDown:(BOOL)canStepDown canStepUp:(BOOL)canStepUp
             deviceMuted:(nullable NSNumber *)deviceMuted;
- (void)updateTrackInfoWithTopRow:(NSString *)topRow bottomRow:(NSString *)bottomRow;

@end

NS_ASSUME_NONNULL_END
