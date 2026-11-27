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
- (void)updateVolume:(float)volumeDB;
- (void)updateTrackInfoWithTopRow:(NSString *)topRow bottomRow:(NSString *)bottomRow;

@end

NS_ASSUME_NONNULL_END
