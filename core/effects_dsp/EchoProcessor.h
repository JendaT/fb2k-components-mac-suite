#pragma once
#include "effects_dsp/EffectParams.h"

JL_COMPONENT_BEGIN(effects_dsp)

class EchoProcessor {
public:
    using Params = EchoParams;
    explicit EchoProcessor(const Params& params) : params_(params) {}
    void process(double* data, std::size_t frames, unsigned channels, unsigned sampleRate);   // interleaved, in place
    void reset();
private:
    Params params_;
    std::vector<double> buffer_;
    std::size_t writePos_ = 0;
    unsigned sampleRate_ = 0;
    unsigned channels_ = 0;
};

JL_COMPONENT_END
