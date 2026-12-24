#pragma once
#include "Freeverb/revmodel.h"
#include "effects_dsp/EffectParams.h"

JL_COMPONENT_BEGIN(effects_dsp)

class ReverbProcessor {
public:
    using Params = ReverbParams;
    explicit ReverbProcessor(const Params& params);
    void process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate);   // interleaved, in place
    void reset();
private:
    revmodel model_;
    std::vector<float> left_, right_;
    std::vector<float> all_;
};

JL_COMPONENT_END
