#include "effects_dsp/ReverbProcessor.h"

JL_COMPONENT_BEGIN(effects_dsp)

ReverbProcessor::ReverbProcessor(const Params& params) {
    model_.setroomsize(params.room_size);
    model_.setdamp(params.damping);
    model_.setwet(params.wet);
    model_.setdry(params.dry);
    model_.setwidth(params.width);
}

// The model's delays are fixed numbers of samples, so a room sounds smaller at a higher sample rate.
void ReverbProcessor::process(double* data, std::size_t frames, unsigned channels, unsigned) {
    if (channels == 1) {
        // Mono goes through both sides and is mixed back.
        left_.resize(frames);
        right_.resize(frames);
        for (std::size_t i = 0; i < frames; ++i) left_[i] = right_[i] = static_cast<float>(data[i]);
        model_.processreplace(left_.data(), right_.data(), left_.data(), right_.data(), static_cast<int>(frames), 1);
        for (std::size_t i = 0; i < frames; ++i) data[i] = (left_[i] + right_[i]) * 0.5f;
        return;
    }

    // The first two channels go through the model, the others only through float.
    const std::size_t total = frames * channels;
    all_.resize(total);
    for (std::size_t i = 0; i < total; ++i) all_[i] = static_cast<float>(data[i]);
    model_.processreplace(all_.data(), all_.data() + 1, all_.data(), all_.data() + 1, static_cast<int>(frames),
        static_cast<int>(channels));
    for (std::size_t i = 0; i < total; ++i) data[i] = all_[i];
}

void ReverbProcessor::reset() { model_.mute(); }

JL_COMPONENT_END
