//
//  SpectrumView.h
//  foo_jl_spectrum_mac
//
//  Core Graphics view that renders frequency bars with falling peak caps.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class SpectrumView;

@protocol SpectrumViewDelegate <NSObject>
- (void)spectrumViewRequestsContextMenu:(SpectrumView *)view atPoint:(NSPoint)point;
@optional
// Sent on resize while the bar count follows the view ("Auto" bars, or Curve
// mode), with the count for the new size.
- (void)spectrumView:(SpectrumView *)view autoBarCountChanged:(NSInteger)count;
// Sent on a left double-click.
- (void)spectrumViewRequestsFullScreenToggle:(SpectrumView *)view;
// Sent on a plain left click (also the first click of a double-click).
- (void)spectrumViewRequestsPeakReset:(SpectrumView *)view;
// Sent when the view enters or leaves a window (view.window is already updated).
- (void)spectrumViewDidMoveToWindow:(SpectrumView *)view;
// Sent when the view or an ancestor is unhidden.
- (void)spectrumViewDidUnhide:(SpectrumView *)view;
@end

@interface SpectrumView : NSView

@property (nonatomic, weak, nullable) id<SpectrumViewDelegate> delegate;

// Whether audio is currently being displayed (affects the idle placeholder).
@property (nonatomic) BOOL playing;

// Set by the controller for a JL Shell slot before the first draw; a settings
// reload never changes them. hostTransparent: no background fill whatever
// Glass background says, so the shell's panel shows through.
// ignoresColourMode: the colour pair follows foobar2000's appearance whatever
// Use says.
@property (nonatomic) BOOL hostTransparent;
@property (nonatomic) BOOL ignoresColourMode;

// Re-read display settings (colors, style, gap, peak hold) from config.
- (void)reloadSettings;

// Zero every bar, shadow, peak and side value, keeping the count, so the next
// time the view is shown it starts from silence instead of an old frame.
- (void)clearBars;

// Bar count that follows the view size: in Curve mode one curve point per
// kCurvePointPitch points along the frequency axis, otherwise ("Auto" bars)
// one bar per kAutoBarPitch points.
- (NSInteger)autoBarCount;

// Sample rate of the audio shown. The analyzer stops at half of it, and so do
// the frequency grid, labels and readout.
- (void)setSampleRate:(double)rate;

// LED bars with an afterglow: a segment the level has left still glows. The
// view needs frames (new levels or not) until this turns NO.
- (BOOL)isGlowing;

// Provide the latest bar magnitudes, shadow fill, peak positions and, in
// Mid + side mode, the side channel (nil otherwise); each 0..1 with `count`
// entries. Redraws.
- (void)setBarsData:(const float *)bars
             shadow:(const float *)shadow
              peaks:(const float *)peaks
               side:(const float * _Nullable)side
              count:(NSInteger)count;

@end

NS_ASSUME_NONNULL_END
