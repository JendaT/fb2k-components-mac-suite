#pragma once
#include "effects_dsp/EffectParams.h"
#include "effects_dsp/LFO.h"

JL_COMPONENT_BEGIN(effects_dsp)

class PhaserProcessor {
public:
    using Params = PhaserParams;
    explicit PhaserProcessor(const Params& params) : params_(params) {}
    void process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate);   // interleaved, in place
    void reset();
private:
    static constexpr int kMaxStages = 12;
    static constexpr unsigned kMaxChannels = 8;   // the others pass unchanged
    Params params_;
    LFO lfo_;
    unsigned sampleRate_ = 0;
    float state_[kMaxChannels][kMaxStages] = {};
    float feedback_[kMaxChannels] = {};
};

JL_COMPONENT_END
