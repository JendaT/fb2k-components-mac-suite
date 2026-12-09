//
//  PlaybackPlayButton.h
//  foo_jl_playback_controls_ext
//
//  The stacked layout's Play/Pause button: a filled circle in the label colour
//  with the play or pause symbol cut out of it in the control background
//  colour. Both follow the window's appearance.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface PlaybackPlayButton : NSButton

// YES shows pause (playing), NO shows play (stopped or paused).
// Also sets the accessibility label to "Pause" or "Play".
@property (nonatomic, assign) BOOL showsPause;

// diameter: the circle's size in points; the button is that size square
- (instancetype)initWithDiameter:(CGFloat)diameter target:(nullable id)target action:(nullable SEL)action;

@end

NS_ASSUME_NONNULL_END
