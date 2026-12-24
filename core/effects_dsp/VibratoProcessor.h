#pragma once
#include "effects_dsp/EffectParams.h"
#include "effects_dsp/LFO.h"

JL_COMPONENT_BEGIN(effects_dsp)

class VibratoProcessor {
public:
    using Params = VibratoParams;
    explicit VibratoProcessor(const Params& params) : params_(params) { lfo_.set_waveform(LFOWaveform::Sine); }
    void process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate);   // interleaved, in place
    void reset();
private:
    static constexpr int kMaxDelay = 3840;        // 20 ms at 192 kHz
    static constexpr unsigned kMaxChannels = 8;   // the others pass unchanged
    Params params_;
    LFO lfo_;
    unsigned sampleRate_ = 0;
    unsigned channels_ = 0;
    std::vector<float> delay_[kMaxChannels];
    int writePos_ = 0;
};

JL_COMPONENT_END
