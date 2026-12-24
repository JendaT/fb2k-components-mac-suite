#pragma once
#include "effects_dsp/EffectParams.h"

JL_COMPONENT_BEGIN(effects_dsp)

class TremoloProcessor {
public:
    using Params = TremoloParams;
    explicit TremoloProcessor(const Params& params) : params_(params) {}
    void process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate);   // interleaved, in place
    void reset();
private:
    Params params_;
    double phase_ = 0.0;
};

JL_COMPONENT_END
