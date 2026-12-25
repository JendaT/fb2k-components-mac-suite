#pragma once
#include "SoundTouch/SoundTouch.h"
#include "common/Base.h"

JL_COMPONENT_BEGIN(effects_dsp)

enum class Stretch { Pitch, Tempo, Rate };   // the amount is in semitones, percent and percent

// SoundTouch for a stream of chunks. It throws std::runtime_error above 192 kHz and 16 channels, and its asserts end the
// process with 16 channels, below a rate of -100 % and, except on x64, with some small stereo chunks (1 or 31 frames).
// If it refuses a rate that comes with other channels, it keeps the old ones: with fewer in the chunks that follow, it
// reads past the input and can write past the output.
class StretchProcessor {
public:
    enum class Result { Unchanged, Replaced, Nothing };   // the chunk stays, output() replaces it, or it's taken out

    explicit StretchProcessor(Stretch kind) : kind_(kind) {}
    Result process(const double* data, std::size_t frames, unsigned channels, unsigned sampleRate, float amount);
    std::span<const float> output() const { return {output_.data(), outputSize_}; }   // interleaved
    void endOfPlayback() { library_.flush(); }   // what comes out is only heard if another chunk follows
    void reset() { library_.clear(); }
    double latency() const;                      // in seconds; 0 until the first chunk
private:
    Stretch kind_;
    soundtouch::SoundTouch library_;
    unsigned sampleRate_ = 0;
    unsigned channels_ = 0;
    std::vector<float> input_, output_;
    std::size_t outputSize_ = 0;
};

JL_COMPONENT_END
