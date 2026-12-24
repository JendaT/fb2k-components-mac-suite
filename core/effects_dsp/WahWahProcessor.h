#pragma once
#include "effects_dsp/BiquadFilter.h"
#include "effects_dsp/EffectParams.h"
#include "effects_dsp/LFO.h"

JL_COMPONENT_BEGIN(effects_dsp)

class WahWahProcessor {
public:
    using Params = WahWahParams;
    explicit WahWahProcessor(const Params& params);
    void process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate);   // interleaved, in place
    void reset();
private:
    Params params_;
    LFO lfo_;
    BiquadFilter filter_;
    unsigned sampleRate_ = 0;
};

JL_COMPONENT_END
