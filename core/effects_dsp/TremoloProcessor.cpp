#include "effects_dsp/TremoloProcessor.h"
#include <cmath>
#include <numbers>

JL_COMPONENT_BEGIN(effects_dsp)

void TremoloProcessor::process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate) {
    const double phaseStep = params_.freq / static_cast<double>(sampleRate);
    const float depth = params_.depth;

    for (std::size_t s = 0; s < frames; ++s) {
        // The factor goes up to 1 + depth on half of the cycle.
        const float mod = 1.0f - depth * static_cast<float>(std::sin(2.0 * std::numbers::pi * phase_));
        for (unsigned ch = 0; ch < channels; ++ch) data[s * channels + ch] *= mod;

        phase_ += phaseStep;
        if (phase_ >= 1.0) phase_ -= 1.0;
    }
}

void TremoloProcessor::reset() { phase_ = 0.0; }

JL_COMPONENT_END
