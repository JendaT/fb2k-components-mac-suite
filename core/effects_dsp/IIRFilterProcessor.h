#pragma once
#include "effects_dsp/BiquadFilter.h"
#include "effects_dsp/EffectParams.h"

JL_COMPONENT_BEGIN(effects_dsp)

class IIRFilterProcessor {
public:
    using Params = IIRFilterParams;
    explicit IIRFilterProcessor(const Params& params);
    void process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate);   // interleaved, in place
    void reset();
private:
    BiquadFilter filter_;
    unsigned sampleRate_ = 44100;
};

JL_COMPONENT_END
