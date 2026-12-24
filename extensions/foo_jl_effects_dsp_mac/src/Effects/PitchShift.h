#pragma once
#include "effects_dsp/fb2k/EffectPresets.h"

#ifdef __APPLE__
service_ptr ConfigurePitchShiftDSP(fb2k::hwnd_t parent, dsp_preset_edit_callback_v2::ptr callback);
#endif

namespace effects_dsp {

namespace pitchshift_common {
    using Params = jl::effects_dsp::PitchShiftParams;
    static constexpr GUID guid = jl::effects_dsp::EffectInfo<Params>::guid;

    inline void make_preset(const Params& p, dsp_preset& out) { jl::effects_dsp::writePreset(p, out); }
    inline Params parse_preset(const dsp_preset& in) { return jl::effects_dsp::readPreset<Params>(in); }
}

} // namespace effects_dsp
