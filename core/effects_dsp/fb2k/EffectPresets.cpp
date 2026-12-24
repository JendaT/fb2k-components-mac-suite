#include "effects_dsp/fb2k/EffectPresets.h"

JL_COMPONENT_BEGIN(effects_dsp)

void setPreset(dsp_preset& out, const GUID& owner, const Bytes& data) {
    out.set_owner(owner);
    out.set_data(data.data(), data.size());
}

ByteView dataOf(const dsp_preset& preset) {
    return {static_cast<const std::uint8_t*>(preset.get_data()), preset.get_data_size()};
}

JL_COMPONENT_END
