//
//  PlaybackControlsDisplay.h
//  foo_jl_playback_controls_ext
//
//  What the controller needs from either view: the classic PlaybackControlsView
//  or, in JL Shell's bar and top band, PlaybackControlsStackedView. Both report
//  taps and volume changes through PlaybackControlsViewDelegate.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@protocol PlaybackControlsViewDelegate;

@protocol PlaybackControlsDisplay <NSObject>

@property (nonatomic, weak, nullable) id<PlaybackControlsViewDelegate> delegate;

- (void)updatePlayPauseState:(BOOL)isPlaying isPaused:(BOOL)isPaused;
// The dB slider
- (void)updateVolume:(float)volumeDB;
// "-" value "+" in place of the slider, for an output with custom volume
- (void)updateStepVolume:(int)value canStepDown:(BOOL)canStepDown canStepUp:(BOOL)canStepUp
             deviceMuted:(nullable NSNumber *)deviceMuted;
- (void)updateTrackInfoWithTopRow:(NSString *)topRow bottomRow:(NSString *)bottomRow;

@end

NS_ASSUME_NONNULL_END
