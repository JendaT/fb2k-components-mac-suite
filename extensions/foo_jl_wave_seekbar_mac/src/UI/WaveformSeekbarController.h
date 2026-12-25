//
//  WaveformSeekbarController.h
//  foo_wave_seekbar_mac
//
//  View controller for the waveform seekbar UI element
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "WaveformSeekbarView.h"
#include "../fb2k_sdk.h"

NS_ASSUME_NONNULL_BEGIN

struct WaveformData;

@interface WaveformSeekbarController : NSViewController <WaveformSeekbarViewDelegate>

@property (nonatomic, readonly) WaveformSeekbarView *waveformView;

// The layout parameters foobar2000 passes (JL Shell's jl_host and jl_slot,
// Core/ShellHostParams.h), parsed once; nil or anything else is classic.
// -init is classic.
- (instancetype)initWithParameters:(nullable NSDictionary *)parameters;

// Playback event handlers (called from PlaybackCallback)
- (void)handleNewTrack:(metadb_handle_ptr)track duration:(double)duration bpm:(double)bpm;
// startingAnother: the user started another track; it comes once it is open
- (void)handlePlaybackStop:(BOOL)startingAnother;
- (void)handleSeekToTime:(double)time;
- (void)handlePlaybackTime:(double)time;
- (void)handlePlaybackPause:(BOOL)paused;

// Waveform data update
// nullable: a failed or abandoned scan reports "no waveform" with a null pointer
- (void)updateWaveformData:(nullable const WaveformData *)waveform;
- (void)handleQuit;

@end

NS_ASSUME_NONNULL_END
