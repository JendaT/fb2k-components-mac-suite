#pragma once
#include <SDK/foobar2000.h>
#include <algorithm>
#include <type_traits>
#include "effects_dsp/StretchProcessor.h"
#include "effects_dsp/fb2k/EffectPresets.h"
#include "effects_dsp/fb2k/MetadataReader.h"

JL_COMPONENT_BEGIN(effects_dsp)

static_assert(std::is_same_v<audio_sample, double>, "StretchProcessor reads the host's samples");

// The tag of a track can override the amount.
template <class Params> struct StretchInfo;
template <> struct StretchInfo<PitchShiftParams> {
    static constexpr Stretch kind = Stretch::Pitch;
    static constexpr const char* tag = "pitch_amt";
    static float amount(const PitchShiftParams& p) { return p.pitch_semitones; }
};
template <> struct StretchInfo<TempoShiftParams> {
    static constexpr Stretch kind = Stretch::Tempo;
    static constexpr const char* tag = "tempo_amt";
    static float amount(const TempoShiftParams& p) { return p.tempo_pct; }
};
template <> struct StretchInfo<RateShiftParams> {
    static constexpr Stretch kind = Stretch::Rate;
    static constexpr const char* tag = "pbrate_amt";
    static float amount(const RateShiftParams& p) { return p.rate_pct; }
};

// Pitch, tempo or rate as a DSP of the host; see EffectDsp for what the platform's layer adds.
template <class Params> class StretchDsp : public dsp_impl_base {
public:
    explicit StretchDsp(const dsp_preset& in) : amount_(Info::amount(readPreset<Params>(in))), processor_(Info::kind) {}

    static GUID g_get_guid() { return EffectInfo<Params>::guid; }
    static void g_get_name(pfc::string_base& out) { out = EffectInfo<Params>::name; }
    static bool g_get_default_preset(dsp_preset& out) { writePreset(Params{}, out); return true; }
    static bool g_have_config_popup() { return true; }

    bool on_chunk(audio_chunk* chunk, abort_callback&) override {
        const float amount = MetadataReader::read_float(Info::tag, amount_);
        switch (processor_.process(chunk->get_data(), chunk->get_sample_count(), chunk->get_channel_count(),
                                   chunk->get_sample_rate(), amount)) {
        case StretchProcessor::Result::Unchanged: return true;
        case StretchProcessor::Result::Nothing: return false;
        case StretchProcessor::Result::Replaced: break;
        }
        const std::span<const float> output = processor_.output();
        chunk->set_data_size(output.size());
        std::copy(output.begin(), output.end(), chunk->get_data());
        chunk->set_sample_count(output.size() / chunk->get_channel_count());
        return true;
    }
    void on_endofplayback(abort_callback&) override { processor_.endOfPlayback(); }
    void on_endoftrack(abort_callback&) override {}
    void flush() override { processor_.reset(); }
    double get_latency() override { return processor_.latency(); }
    bool need_track_change_mark() override { return true; }
private:
    using Info = StretchInfo<Params>;
    float amount_;
    StretchProcessor processor_;
};

JL_COMPONENT_END
