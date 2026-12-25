//
//  MonoResampler.h
//  core/bpm
//
//  Mono float samples from the decode's rate to the beat network's 22.05
//  kHz with the response of soxr's high-quality resampler, which the network
//  was trained on (see ResampleLowpass.h). Streaming; output sample 0 lines
//  up with input sample 0.
//    - 22.05 kHz: unchanged (upstream does not resample it either)
//    - 44.1 and 88.2 kHz: ResampleLowpass decimating by 2 or 4, exact
//    - other rates: the platform's converter, then ResampleLowpass for
//      soxr's top-band roll-off
//

#pragma once

#include "bpm/ResampleLowpass.h"
#include "common/Base.h"

#include <cstddef>
#include <functional>
#include <memory>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(bpm)

// Mono samples from one rate to kMelSampleRate, streaming. Both append what
// they have to `out` and return false on a failure, after which neither is
// called again.
struct RateConverter {
    virtual ~RateConverter() = default;
    virtual bool process(const float *samples, size_t count, std::vector<float> &out) = 0;
    virtual bool finish(std::vector<float> &out) = 0;
};
// Null when there is none for the rate
using MakeRateConverter = std::function<std::unique_ptr<RateConverter>(double inputRate)>;

class MonoResampler {
public:
    // Asks for a converter only where the rate needs one
    MonoResampler(double inputRate, const MakeRateConverter &makeConverter);

    // False when the converter could not be set up or failed; it then stays failed
    bool ok() const { return !failed_; }
    // Appends what the input yields so far to `out`
    void process(const float *samples, size_t count, std::vector<float> &out);
    // After the last input: the rest
    void finish(std::vector<float> &out);

private:
    bool passThrough_ = false;
    bool failed_ = false;
    std::optional<ResampleLowpass> lowpass_;    // the decimator, or the roll-off after the converter
    std::unique_ptr<RateConverter> converter_;
    std::vector<float> converted_;
};

JL_COMPONENT_END
