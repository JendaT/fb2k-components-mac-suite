//
//  ScopeSource.h
//  foo_jl_vectorscope_mac
//
//  Pulls the raw stereo samples currently being played from the foobar2000
//  visualisation stream. The SDK boundary for the scope: everything it feeds
//  (core/vectorscope: StereoAnalysis, PhosphorBuffer) is SDK-free.
//

#pragma once

#include "../fb2k_sdk.h"
#include <chrono>
#include <vector>

class ScopeSource {
public:
    // Fetch the audio played since the previous call as interleaved L/R
    // frames. Mono is duplicated to both channels; surround uses the first
    // two channels (front left / front right).
    // Returns false when there is nothing new (stopped, paused, no data yet).
    bool pull(std::vector<float>& lr, double& sampleRate);

    // The visualisation stream's lifetime. A stream created during playback
    // has no audio for the current time at first (vis.h: "shortly after
    // visualisation_stream creation data for currently played audio might not
    // be available yet"); presumably until the audio already queued for
    // output when it was created has played (about 3 s seen in Spectrum with
    // a 3391 ms output buffer). So the stream is kept while the view is in a
    // window, hidden or not, and a hide only resets the read position.
    //
    // Create the stream if there is none. Never throws. pull() calls it too,
    // so a failed attempt is retried.
    void ensureStream();
    // Forget where the previous pull ended; keep the stream.
    void reset();
    // reset() and release the stream (the view left its window, or quit).
    void suspend();

private:
    // Read the audio between the previous end time and now. `hasTime` tells
    // whether the stream reported a playback time.
    bool read(std::vector<float>& lr, double& sampleRate, bool& hasTime);
    // The "stream ready" line's timing, after each read attempt until logged.
    void noteReadAttempt(bool hasTime, bool gotData, std::chrono::steady_clock::time_point attemptAt);

    service_ptr_t<visualisation_stream_v2> _stream;
    double _lastTime = -1.0;   // stream time the previous pull ended at
    // The "stream ready" console line: once per created stream, on its first
    // pull with audio, timed from the first read attempt during playback.
    bool _readyLogged = true;
    bool _readyTiming = false;
    std::chrono::steady_clock::time_point _readyFrom;
};
