#include "effects_dsp/WahWahProcessor.h"
#include <algorithm>

JL_COMPONENT_BEGIN(effects_dsp)

WahWahProcessor::WahWahProcessor(const Params& params) : params_(params) {
    lfo_.set_waveform(LFOWaveform::Triangle);
    filter_.set_type(BiquadType::BandpassCZPG);
}

void WahWahProcessor::process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate) {
    if (sampleRate != sampleRate_) {
        sampleRate_ = sampleRate;
        lfo_.set_sample_rate(sampleRate);
        filter_.set_sample_rate(sampleRate);
    }
    lfo_.set_frequency(params_.rate);
    filter_.set_q(params_.resonance);
    filter_.prepare_channels(channels);

    for (std::size_t s = 0; s < frames; ++s) {
        const float lfo = lfo_.tick();
        float frequency = params_.center_freq + params_.freq_range * params_.depth * lfo;
        // In this order a NaN becomes the lower limit; std::clamp would pass it on.
        frequency = std::max(20.0f, std::min(frequency, 20000.0f));
        filter_.set_frequency(frequency);
        filter_.recalculate();

        for (unsigned ch = 0; ch < channels; ++ch) {
            const std::size_t i = s * channels + ch;
            data[i] = filter_.process(static_cast<float>(data[i]), filter_.channel_state(ch));
        }
    }
}

void WahWahProcessor::reset() {
    lfo_.reset();
    filter_.flush();
}

JL_COMPONENT_END
