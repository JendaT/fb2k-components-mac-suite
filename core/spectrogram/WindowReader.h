//
//  WindowReader.h
//
//  Mono analysis windows at any stream time, from what a platform's stream
//  gives: which part to ask for, what to do when it isn't there, and the mix
//  of the channels.
//

#pragma once

#include "common/Base.h"
#include <cstdint>
#include <memory>
#include <optional>
#include <span>
#include <variant>
#include <vector>

JL_COMPONENT_BEGIN(spectrogram)

// Interleaved audio, valid until the source is asked again.
struct AudioBlock {
    std::variant<std::span<const float>, std::span<const double>> samples;   // frames times channels
    std::size_t channels = 0;
    std::size_t frames = 0;
    double rate = 0.0;
};

// The sound that foobar2000 plays. Main thread; nothing here throws.
struct AudioSource {
    virtual ~AudioSource() = default;
    // Whether it plays and isn't paused. The stream time alone can't tell a
    // pause from a gap in its updates.
    virtual bool playing() = 0;

    // The stream's lifetime. A new one made during playback has no audio for
    // the current time at first, presumably until the audio already queued for
    // output when it was made has played (about 3 s seen with a 3391 ms output
    // buffer). So a panel keeps it while it is in a window, hidden or not.
    //
    // Makes the stream if there is none, with a backlog for the longest window.
    // False: there is none, and the next call tries again.
    virtual bool open() = 0;
    virtual void close() = 0;
    virtual unsigned streams() const = 0;            // made so far

    virtual std::optional<double> now() = 0;         // stream time of the audio being played; nothing if there is none
    enum class Got { Audio, NotThere, Failed };      // Failed: the call itself did, which says nothing about the audio
    virtual Got read(double from, double length, AudioBlock& into) = 0;   // seconds, from >= 0
};

class WindowReader {
public:
    explicit WindowReader(std::unique_ptr<AudioSource> source) : _source(std::move(source)) {}

    // Fill `out` with `count` mono samples centred on stream time `time`,
    // mixed per config::Channel. Audio that does not exist yet at the start of
    // playback reads as silence. Returns false when the window is not
    // available, when the stream failed, or when the sample rate just changed (check sampleRate() and
    // retry with a window sized for it).
    bool read(double time, int count, int channel, std::vector<float>& out);

    // Sample rate of the last audio read (44100 before the first).
    double sampleRate() const { return _sampleRate; }
    void suspend() { _source->close(); }
    AudioSource& source() { return *_source; }

private:
    AudioSource::Got fetch(double start, double length, AudioBlock& block);

    std::unique_ptr<AudioSource> _source;
    double _sampleRate = 44100.0;
    unsigned _stream = 0;
    // Windows normally reach half their length past the playback position,
    // into audio already buffered for output. Cleared for the stream's
    // lifetime if that audio turns out not to be available.
    bool _lookahead = true;
};

JL_COMPONENT_END
