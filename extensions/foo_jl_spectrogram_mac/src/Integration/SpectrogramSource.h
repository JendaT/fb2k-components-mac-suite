//
//  SpectrogramSource.h
//  foo_jl_spectrogram_mac
//
//  Reads mono analysis windows from the foobar2000 visualisation stream at
//  arbitrary stream times. The SDK boundary for the spectrogram: everything
//  it feeds (core/spectrogram/SpectrogramEngine) is SDK-free.
//

#pragma once

#include "../fb2k_sdk.h"
#include <vector>

class SpectrogramSource {
public:
    // Stream time of the audio being played right now.
    // Returns false when nothing is playing.
    bool now(double& time);

    // Fill `out` with `count` mono samples centred on stream time `time`,
    // downmixed per spectrogram_config::Channel. Audio that does not exist
    // yet at the start of playback reads as silence. Returns false when the
    // window is not available, or when the sample rate just changed (check
    // sampleRate() and retry with a window sized for it).
    bool read(double time, int count, int channel, std::vector<float>& out);

    // Sample rate of the last chunk read (44100 before the first one).
    double sampleRate() const { return _sampleRate; }

    // The visualisation stream's lifetime. A stream created during playback
    // has no audio for the current time at first (vis.h: "shortly after
    // visualisation_stream creation data for currently played audio might
    // not be available yet"); presumably until the audio already queued for
    // output when it was created has played (about 3 s seen with a 3391 ms
    // output buffer). So the controller keeps the stream while the view is in
    // a window, hidden or not.
    //
    // Create the stream if there is none, asking for the backlog the longest
    // window needs. Never throws; returns whether a stream exists. now() and
    // read() call it too, so a failed attempt is retried.
    bool ensureStream();

    // Release the stream (the view left its window, or quit). The next
    // ensureStream(), now() or read() creates a new one.
    void suspend();

private:
    bool fetch(double start, double length);

    service_ptr_t<visualisation_stream_v2> _stream;
    audio_chunk_impl _chunk;
    double _sampleRate = 44100.0;
    // Windows normally reach half their length past the playback position,
    // into audio already buffered for output. Cleared for the stream's
    // lifetime if that audio turns out not to be available.
    bool _lookahead = true;
};
