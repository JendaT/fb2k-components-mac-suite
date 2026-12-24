#pragma once
#include <SDK/foobar2000.h>
#include <type_traits>
#include "effects_dsp/fb2k/EffectPresets.h"

JL_COMPONENT_BEGIN(effects_dsp)

static_assert(std::is_same_v<audio_sample, double>, "the processors work in place on the host's samples");

// An effect as a DSP of the host. The platform's layer derives from it, adds the settings popup (g_show_config_popup)
// and registers it.
template <class Processor> class EffectDsp : public dsp_impl_base {
public:
    using Params = typename Processor::Params;
    explicit EffectDsp(const dsp_preset& in) : processor_(readPreset<Params>(in)) {}

    static GUID g_get_guid() { return EffectInfo<Params>::guid; }
    static void g_get_name(pfc::string_base& out) { out = EffectInfo<Params>::name; }
    static bool g_get_default_preset(dsp_preset& out) { writePreset(Params{}, out); return true; }
    static bool g_have_config_popup() { return true; }

    bool on_chunk(audio_chunk* chunk, abort_callback&) override {
        processor_.process(chunk->get_data(), chunk->get_sample_count(), chunk->get_channel_count(), chunk->get_sample_rate());
        return true;
    }
    void on_endofplayback(abort_callback&) override {}
    void on_endoftrack(abort_callback&) override {}
    void flush() override { processor_.reset(); }
    double get_latency() override { return 0; }
    bool need_track_change_mark() override { return false; }
private:
    Processor processor_;
};

JL_COMPONENT_END
