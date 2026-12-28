//
//  MeterSource.h
//  core/levelmeter
//
//  The samples being played, from the foobar2000 visualisation stream. The
//  SDK boundary for the meter: everything it feeds is SDK-free.
//

#pragma once

#include "fb2k/SdkServices.h"
#include <vector>

JL_COMPONENT_BEGIN(levelmeter)

class MeterSource {
public:
    // Fetch the audio played since the previous call as interleaved L/R
    // frames. Mono is duplicated to both channels (channels = 1); surround
    // uses the first two channels (front left / front right).
    // Returns false when there is nothing new (stopped, paused, no data yet).
    bool pull(std::vector<float> &lr, double &sampleRate, int &channels);
    // Whether the last pull() begins where the one before it ended.
    bool continues() const { return _stream.continues(); }

    // The view closed: drop the stream. The next pull() makes a new one.
    void hide() { _stream.hide(); }
    // The same whatever the options say: foobar2000 is quitting.
    void release() { _stream.release(); }

private:
    fb2kx::VisStreamPull _stream{ {
        .firstWindow = 1.0 / 60,
        // Loudness needs every sample, so this covers a late timer or a busy
        // UI; after a longer stall (window closed) the meter resumes at "now"
        // instead of replaying the gap.
        .maxWindow = 0.5,
        // The window ends at the playback position, so it reaches back in time.
        .backlog = 1.0,
        .releaseWhenHidden = true,
    } };
};

JL_COMPONENT_END
