//
//  GpuWaveView.h
//  foo_wave_seekbar_mac
//
//  Draws the seekbar with one of the GPU designs: the layer, the display link
//  and the encoding for core's DesignViewModel. The view lets the mouse
//  through; the seekbar on top keeps clicks, markers and texts. No foobar2000
//  SDK: the owner tells it the track, the position and the seeks, and gives
//  live audio through a block.
//
//  Everything here is main thread only. Frames are encoded on a queue of the
//  view's own; when that or the GPU is behind, frames are skipped.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include <memory>
#include <string>
#include <vector>

#include "wave_seekbar/TrackFeatures.h"

NS_ASSUME_NONNULL_BEGIN

// Fills 512 log bands (0..1) and 2048 interleaved stereo samples around now.
// NO when there is nothing new: the last values stay.
typedef BOOL (^GpuLiveDataBlock)(float *bands, float *stereo);

@interface GpuWaveView : NSView

// The design cannot be drawn (no usable GPU, a compile or GPU error): show
// Classic. Called once; the view stays still until the next setDesign:params:.
@property (nonatomic, copy, nullable) void (^onFailure)(NSString *message);

// Called for each frame while playing.
@property (nonatomic, copy, nullable) GpuLiveDataBlock liveData;

// The design by its slug, and its params in the design's order (missing ones
// take their default). It is compiled in the background; until it is ready the
// view keeps drawing the previous one, or the background.
- (void)setDesign:(const std::string &)slug params:(const std::vector<float> &)params;
- (void)setParams:(const std::vector<float> &)params;

// The track's analysis. nullptr, or features that are not valid: background.
- (void)setFeatures:(jl::wave_seekbar::FeaturesPtr)features;

// The track's length as the owner's cursor and clicks use it; 0 takes the
// features' own (a file's stated length can differ from its audio).
@property (nonatomic) double trackDuration;

// Normal quality: half the frame rate, and at most 1.5 pixels a point for the
// designs that allow it. NO (the default) is High, the full picture.
@property (nonatomic) BOOL reducedQuality;

// The playback position as read now, as often as the owner likes; the view
// runs its own clock in between. A difference it cannot smooth out is taken
// over at once, without the seek moment.
- (void)setPosition:(double)seconds playing:(BOOL)playing;
// A seek by anyone, in seconds. Reported twice (the click and then foobar2000's
// callback), it counts once. For a second, positions from before it are ignored.
- (void)seekFrom:(double)from to:(double)to;
// The position moved without a seek, as when a loop wraps.
- (void)jumpTo:(double)seconds;

// The mouse in this view's coordinates, or that it left.
- (void)setMousePoint:(NSPoint)point;
- (void)clearMouse;

// The theme, for the designs that read it: background, the waveform's colour
// and the colour of the cursor and highlights (nil for a fitting orange).
- (void)setBackgroundColor:(NSColor *)background waveColor:(NSColor *)wave highlightColor:(nullable NSColor *)highlight;

// A beat grid: tempo and the time of a beat. bpm 0 takes the features' own.
- (void)setBeatGridBpm:(double)bpm anchor:(double)anchor;

// Stop for good (quitting). Safe to skip: the view may go away at any time.
- (void)shutdown;

@end

NS_ASSUME_NONNULL_END
