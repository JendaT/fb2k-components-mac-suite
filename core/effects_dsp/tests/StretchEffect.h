#pragma once
#include "EffectCases.h"
#include "effects_dsp/EffectParams.h"
#include "effects_dsp/PresetCodec.h"
#include "effects_dsp/StretchProcessor.h"

JL_COMPONENT_BEGIN(effects_dsp)

// StretchProcessor used as fb2k/StretchDsp.h does.
template <class Params, Stretch kind> struct StretchEffect : cases::Effect {
    explicit StretchEffect(const Bytes& preset) : processor(kind) {
        const Params params = decodePreset<Params>(preset);
        Params::eachField(params, [this](float field) { amount = field; });
    }
    bool chunk(std::vector<double>& data, unsigned channels, unsigned rate) override {
        const auto result = processor.process(data.data(), data.size() / channels, channels, rate, amount);
        if (result == StretchProcessor::Result::Replaced) data.assign(processor.output().begin(), processor.output().end());
        return result != StretchProcessor::Result::Nothing;
    }
    void flush() override { processor.reset(); }
    void endOfPlayback() override { processor.endOfPlayback(); }
    double latency() override { return processor.latency(); }
    float amount = 0;
    StretchProcessor processor;
};

JL_COMPONENT_END
