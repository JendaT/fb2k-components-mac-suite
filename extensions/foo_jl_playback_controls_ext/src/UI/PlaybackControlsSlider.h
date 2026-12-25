//
//  PlaybackControlsSlider.h
//  foo_jl_playback_controls_ext
//
//  The slider of the volume and of the position. It tells when a drag begins
//  and ends, and with Option held at the press the knob goes at a quarter of
//  the mouse's speed, from where it is.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface PlaybackControlsSlider : NSSlider
@property (nonatomic, copy, nullable) void (^dragBegan)(void);
@property (nonatomic, copy, nullable) void (^dragEnded)(void);
// Where the middle of the knob can go. Horizontal sliders only.
@property (nonatomic, readonly) NSRect knobRange;
@end

NS_ASSUME_NONNULL_END
