#pragma once
#include "fb2k/SdkServices.h"
#include "vectorscope/StreamReady.h"

JL_COMPONENT_BEGIN(vectorscope)

// The samples being played, for one panel. Main thread.
//
// A stream made during playback has no sound for the current time at first (vis.h: "shortly after visualisation_stream
// creation data for currently played audio might not be available yet"), presumably until what was already queued for
// output has played: about 3 s seen in Spectrum with a buffer of 3391 ms. So the panel keeps it while it is in a
// window, hidden or not, and a hide only calls restart().
class ScopeSource {
public:
    ScopeSource(std::shared_ptr<const Clock> clock, std::shared_ptr<Log> log);

    // What was played since the last call, left and right in turn. False: nothing new (stopped, paused, no sound yet).
    bool pull(std::vector<float>& lr, double& sampleRate);

    void ensureStream();                                           // never throws; pull() tries again
    void restart() { stream_.restart(); }                          // the next pull begins at the present; the stream stays
    void release() { stream_.release(); }                          // out of the window, or quitting

private:
    fb2kx::VisStreamPull stream_;
    audio_chunk_impl chunk_;
    unsigned known_ = 0;                                           // streams that ready_ was told of
    StreamReady ready_;
    const std::shared_ptr<const Clock> clock_;
    const std::shared_ptr<Log> log_;
};

JL_COMPONENT_END
