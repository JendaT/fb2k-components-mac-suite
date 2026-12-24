#include "effects_dsp/StretchProcessor.h"

JL_COMPONENT_BEGIN(effects_dsp)

StretchProcessor::Result StretchProcessor::process(const double* data, std::size_t frames, unsigned channels,
                                                   unsigned sampleRate, float amount) {
    if (sampleRate != sampleRate_ || channels != channels_) {
        // Remembered before the library accepts it: after a throw the next chunk doesn't try again.
        sampleRate_ = sampleRate;
        channels_ = channels;
        library_.setSampleRate(sampleRate);
        library_.setChannels(channels);
    }

    if (amount == 0.0f) return Result::Unchanged;

    switch (kind_) {
    case Stretch::Pitch: library_.setPitchSemiTones(static_cast<double>(amount)); break;
    case Stretch::Tempo: library_.setTempoChange(static_cast<double>(amount)); break;
    case Stretch::Rate: library_.setRateChange(static_cast<double>(amount)); break;
    }

    const std::size_t total = frames * channels;
    input_.resize(total);
    for (std::size_t i = 0; i < total; ++i) input_[i] = static_cast<float>(data[i]);
    library_.putSamples(input_.data(), static_cast<unsigned>(frames));

    // What doesn't fit waits in the library for the next chunk.
    output_.resize(total * 2);
    std::size_t received = 0;
    unsigned now;
    do {
        now = library_.receiveSamples(output_.data() + received * channels,
            static_cast<unsigned>(output_.size() / channels - received));
        received += now;
    } while (now > 0);

    outputSize_ = received * channels;
    return received > 0 ? Result::Replaced : Result::Nothing;
}

double StretchProcessor::latency() const {
    if (sampleRate_ == 0) return 0;
    return static_cast<double>(library_.getSetting(SETTING_INITIAL_LATENCY)) / sampleRate_;
}

JL_COMPONENT_END
