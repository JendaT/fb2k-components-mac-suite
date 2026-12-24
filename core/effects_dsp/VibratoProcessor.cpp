#include "effects_dsp/VibratoProcessor.h"
#include <algorithm>

JL_COMPONENT_BEGIN(effects_dsp)

void VibratoProcessor::process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate) {
    const unsigned used = std::min(channels, kMaxChannels);
    if (sampleRate != sampleRate_ || channels != channels_) {
        sampleRate_ = sampleRate;
        channels_ = channels;
        lfo_.set_sample_rate(sampleRate);
        for (unsigned ch = 0; ch < used; ++ch) delay_[ch].assign(kMaxDelay, 0.0f);
        writePos_ = 0;
    }
    lfo_.set_frequency(params_.rate);

    // 5 ms, half of the largest sweep
    const float baseDelay = 5.0f * 0.001f * sampleRate_;
    const float sweep = baseDelay * params_.depth;

    for (std::size_t s = 0; s < frames; ++s) {
        const float lfo = lfo_.tick();
        // Modulated delay in samples. In this order a NaN becomes the lower limit; std::clamp would pass it on.
        float delay = baseDelay + sweep * lfo;
        delay = std::max(1.0f, std::min(delay, static_cast<float>(kMaxDelay - 1)));

        const int whole = static_cast<int>(delay);
        const float frac = delay - whole;
        int read1 = writePos_ - whole;
        if (read1 < 0) read1 += kMaxDelay;
        int read2 = read1 - 1;
        if (read2 < 0) read2 += kMaxDelay;

        for (unsigned ch = 0; ch < used; ++ch) {
            const std::size_t i = s * channels + ch;
            delay_[ch][writePos_] = static_cast<float>(data[i]);
            data[i] = delay_[ch][read1] * (1.0f - frac)
                    + delay_[ch][read2] * frac;
        }

        writePos_ = (writePos_ + 1) % kMaxDelay;
    }
}

void VibratoProcessor::reset() {
    lfo_.reset();
    for (std::vector<float>& channel : delay_) std::fill(channel.begin(), channel.end(), 0.0f);
    writePos_ = 0;
}

JL_COMPONENT_END
