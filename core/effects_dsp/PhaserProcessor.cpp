#include "effects_dsp/PhaserProcessor.h"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <numbers>

JL_COMPONENT_BEGIN(effects_dsp)

void PhaserProcessor::process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate) {
    if (sampleRate != sampleRate_) {
        sampleRate_ = sampleRate;
        lfo_.set_sample_rate(sampleRate);
    }
    lfo_.set_frequency(params_.rate);

    const int stages = std::min(params_.stages, std::int32_t{kMaxStages});
    const unsigned used = std::min(channels, kMaxChannels);
    const float depth = params_.depth;
    const float feedback = params_.feedback;
    const float wet = params_.wet_dry;
    const float dry = 1.0f - wet;

    // Range of the allpass sweep (Hz)
    const double lowest = 100.0;
    const double highest = 4000.0;

    for (std::size_t s = 0; s < frames; ++s) {
        const float lfo = lfo_.tick();
        // Below half the sample rate: the filters are unstable from there on.
        const double sweep = std::min(lowest + (highest - lowest) * 0.5 * (1.0 + lfo * depth), 0.45 * sampleRate_);
        const double w = 2.0 * std::numbers::pi * sweep / sampleRate_;
        const float coeff = static_cast<float>((1.0 - std::tan(w * 0.5)) / (1.0 + std::tan(w * 0.5)));

        for (unsigned ch = 0; ch < used; ++ch) {
            const std::size_t i = s * channels + ch;
            float value = static_cast<float>(data[i] + feedback_[ch] * feedback);

            // First-order allpass filters: they shift the phase and leave the loudness, so feedback below 1 dies away.
            for (int st = 0; st < stages; ++st) {
                float& state = state_[ch][st];
                const float out = state - coeff * value;
                state = value + coeff * out;
                value = out;
            }

            feedback_[ch] = value;
            data[i] = dry * data[i] + wet * value;
        }
    }
}

void PhaserProcessor::reset() {
    lfo_.reset();
    std::memset(state_, 0, sizeof state_);
    std::memset(feedback_, 0, sizeof feedback_);
}

JL_COMPONENT_END
