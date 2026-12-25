//
//  WaveformSeekbarView.h
//  foo_wave_seekbar_mac
//
//  Custom NSView for rendering the waveform seekbar
//

#pragma once

#import <Cocoa/Cocoa.h>
#ifdef __cplusplus
#include "wave_seekbar/SlotPresentation.h"
#endif

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
JL_COMPONENT_BEGIN(wave_seekbar)
class SeekbarScene;
JL_COMPONENT_END
#endif

@class WaveformSeekbarView;

// Delegate protocol for view events
@protocol WaveformSeekbarViewDelegate <NSObject>
@optional
- (void)waveformSeekbarViewRequestsContextMenu:(WaveformSeekbarView *)view atPoint:(NSPoint)point;
- (void)waveformSeekbarView:(WaveformSeekbarView *)view requestsSeekToTime:(double)time;
// The playback position in seconds, read now (beat jumps and loops start from it)
- (double)waveformSeekbarViewPlaybackTime:(WaveformSeekbarView *)view;
// For a GPU design below the view: a click or drag goes to `time`, whatever
// takes it there; the mouse in the view's coordinates, or that it left; other
// colours
- (void)waveformSeekbarView:(WaveformSeekbarView *)view willSeekToTime:(double)time;
- (void)waveformSeekbarView:(WaveformSeekbarView *)view mouseAt:(NSPoint)point inside:(BOOL)inside;
- (void)waveformSeekbarViewColorsChanged:(WaveformSeekbarView *)view;
@end

@interface WaveformSeekbarView : NSView

// Delegate for context menu events
@property (nonatomic, weak, nullable) id<WaveformSeekbarViewDelegate> delegate;

#ifdef __cplusplus
// What it shows, for the session that plays on it. The view owns it.
- (jl::wave_seekbar::SeekbarScene &)scene;
// How a host shows the seekbar (core's SlotPresentation.h): transparent, the
// corner radius, and the ruler, gutter, margins and wheel over the settings.
// Set once by the controller in a JL Shell slot, before the first draw;
// never saved, and reloadSettings leaves it alone. Classic until set.
- (void)setHostPresentation:(const jl::wave_seekbar::SlotPresentation &)presentation;
#endif

// Actions
- (void)refreshDisplay;
- (void)reloadSettings;

@end

NS_ASSUME_NONNULL_END
