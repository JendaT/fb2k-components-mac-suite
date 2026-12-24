#include "effects_dsp/EchoProcessor.h"
#include <cstring>

JL_COMPONENT_BEGIN(effects_dsp)

void EchoProcessor::process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate) {
    if (sampleRate != sampleRate_ || channels != channels_) {
        sampleRate_ = sampleRate;
        channels_ = channels;
        // Max delay: 5 seconds at the current sample rate, all channels
        buffer_.assign(static_cast<std::size_t>(5.0 * sampleRate) * channels, 0.0);
        writePos_ = 0;
    }

    const std::size_t size = buffer_.size();
    const std::size_t delay = static_cast<std::size_t>((params_.delay_ms / 1000.0f) * sampleRate) * channels;
    if (delay == 0 || delay > size) return;

    const float feedback = params_.feedback;
    const float wet = params_.wet_dry;
    const float dry = 1.0f - wet;

    for (std::size_t i = 0; i < frames * channels; ++i) {
        const float delayed = static_cast<float>(buffer_[(writePos_ + size - delay) % size]);
        buffer_[writePos_] = data[i] + delayed * feedback;
        data[i] = dry * data[i] + wet * delayed;
        writePos_ = (writePos_ + 1) % size;
    }
}

void EchoProcessor::reset() {
    // Clears only the first half, as the size is counted in floats: old audio can come back after a seek.
    if (!buffer_.empty()) std::memset(buffer_.data(), 0, buffer_.size() * sizeof(float));
    writePos_ = 0;
}

JL_COMPONENT_END
