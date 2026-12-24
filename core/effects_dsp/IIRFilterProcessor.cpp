#include "effects_dsp/IIRFilterProcessor.h"

JL_COMPONENT_BEGIN(effects_dsp)

IIRFilterProcessor::IIRFilterProcessor(const Params& params) {
    filter_.set_type(static_cast<BiquadType>(params.filter_type));   // an unknown type passes the audio through
    filter_.set_frequency(params.freq);
    filter_.set_q(params.q);
    filter_.set_gain_db(params.gain_db);
    filter_.set_sample_rate(static_cast<double>(sampleRate_));
    filter_.recalculate();
}

void IIRFilterProcessor::process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate) {
    if (sampleRate != sampleRate_) {
        sampleRate_ = sampleRate;
        filter_.set_sample_rate(static_cast<double>(sampleRate));
        filter_.recalculate();
    }
    filter_.prepare_channels(channels);

    for (std::size_t s = 0; s < frames; ++s) {
        for (unsigned ch = 0; ch < channels; ++ch) {
            const std::size_t i = s * channels + ch;
            data[i] = filter_.process(static_cast<float>(data[i]), filter_.channel_state(ch));
        }
    }
}

void IIRFilterProcessor::reset() { filter_.flush(); }

JL_COMPONENT_END
