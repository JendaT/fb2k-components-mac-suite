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

// Forward declaration for C++ struct
#ifdef __cplusplus
JL_COMPONENT_BEGIN(wave_seekbar)
struct WaveformData;
struct WaveformDetail;
struct PhraseGrid;
JL_COMPONENT_END
using jl::wave_seekbar::WaveformData;
using jl::wave_seekbar::WaveformDetail;
#else
typedef struct WaveformData WaveformData;
typedef struct WaveformDetail WaveformDetail;
#endif

@class WaveformSeekbarView;

// Delegate protocol for view events
@protocol WaveformSeekbarViewDelegate <NSObject>
@optional
- (void)waveformSeekbarViewRequestsContextMenu:(WaveformSeekbarView *)view atPoint:(NSPoint)point;
- (void)waveformSeekbarView:(WaveformSeekbarView *)view requestsSeekToTime:(double)time;
// The playback position in seconds, read now (beat jumps and loops start from it)
- (double)waveformSeekbarViewPlaybackTime:(WaveformSeekbarView *)view;
@end

@interface WaveformSeekbarView : NSView

// Delegate for context menu events
@property (nonatomic, weak, nullable) id<WaveformSeekbarViewDelegate> delegate;

// Playback state
@property (nonatomic, assign) double playbackPosition;    // 0.0 to 1.0
@property (nonatomic, assign) double trackDuration;       // in seconds
@property (nonatomic, assign) double trackBpm;            // of its BPM tag, 0 if unknown
@property (nonatomic, assign, getter=isPlaying) BOOL playing;
@property (nonatomic, assign, getter=isAnalyzing) BOOL analyzing;  // Shows "Analyzing..." message

// Zoom: 1 shows the whole track; wheel, trackpad scroll and pinch change it
@property (nonatomic, readonly) double zoomFactor;

// Waveform data (const pointer to C++ struct, not owned)
@property (nonatomic, nullable, assign) const WaveformData *waveformData;
// Its fine detail for deep zoom, when there is one (not owned); ignored
// unless it matches waveformData
@property (nonatomic, nullable, assign) const WaveformDetail *waveformDetail;
// The track's beat grid from BPM Analyzer, for phrase markers (not owned)
@property (nonatomic, nullable, assign) const jl::wave_seekbar::PhraseGrid *phraseGrid;

// Whether a frame at this position, in seconds, would look different
- (BOOL)changesAt:(double)seconds;

// A beat loop, if one is on: called with the playback position at every
// position check while playing; seeks back to the loop's start on time
- (void)followLoopAt:(double)seconds;
// The track time to show for foobar2000's playback position: while the
// loop DSP holds the playback, where its passes are, else `seconds`
- (double)displayedTimeFor:(double)seconds;
// foobar2000's seek to `time` is the seekbar's own, which may start before
// where it plays from (a pre-roll): the cursor already shows that place
- (BOOL)ownSeekPendingFor:(double)time;
// The position checks (followLoopAt:) stopped: no decode-ahead or short
// steps are asked of the loop DSP until they come again
- (void)positionChecksStopped;

#ifdef __cplusplus
// How a host shows the seekbar (core's SlotPresentation.h): transparent, the
// corner radius, and the ruler, gutter, margins and wheel over the settings.
// Set once by the controller in a JL Shell slot, before the first draw;
// never saved, and reloadSettings leaves it alone. Classic until set.
- (void)setHostPresentation:(const jl::wave_seekbar::SlotPresentation &)presentation;
#endif

// Actions
- (void)clearWaveform;
- (void)refreshDisplay;
- (void)reloadSettings;

@end

NS_ASSUME_NONNULL_END
