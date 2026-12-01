//
//  MVAudioFeed.h
//  foo_jl_milkvanced_mac
//
//  Wraps a foobar2000 visualisation_stream. A main-thread 60 Hz timer pulls the
//  latest 1/60 s chunk, downmixes it to interleaved stereo float and appends it
//  to a lock-protected buffer the render thread drains. Create, configure and
//  shut down on the main thread.
//

#pragma once

#import <Foundation/Foundation.h>
#include <vector>

NS_ASSUME_NONNULL_BEGIN

@interface MVAudioFeed : NSObject

// YES while playing and not paused (main thread state, safe to read anywhere).
@property (readonly) BOOL playing;
// 0 while playing; seconds since stop/pause otherwise.
@property (readonly) double secondsSinceStopped;
// CACurrentMediaTime() of the last stop/pause.
@property (readonly) double stoppedAtTime;

// Pull audio only while YES (main thread). Clearing it drops buffered frames.
@property (nonatomic) BOOL pulling;

// Main thread: called when `playing` changes.
@property (nonatomic, copy, nullable) void (^onPlaybackStateChange)(void);

// Moves all buffered stereo frames (LRLR...) into `out`. Internally locked;
// main or render thread. Returns NO (frames = 0) when nothing is buffered.
- (BOOL)copyLatestStereoFrames:(std::vector<float> &)out frames:(size_t *)frames;

// Main thread, idempotent: stops the timer, unregisters the play callback and
// releases the visualisation stream. Called from initquit::on_quit.
- (void)shutdown;

@end

NS_ASSUME_NONNULL_END
