#pragma once
#include <SDK/foobar2000.h>
#include "effects_dsp/EffectInfo.h"
#include "effects_dsp/PresetCodec.h"

JL_COMPONENT_BEGIN(effects_dsp)

// The effect's id as the host's type, whose first three fields are numbers.
template <class Params> constexpr GUID effectGuid() {
    const auto& b = EffectInfo<Params>::id.bytes;
    return {static_cast<std::uint32_t>(b[0]) << 24 | static_cast<std::uint32_t>(b[1]) << 16 | static_cast<std::uint32_t>(b[2]) << 8 | b[3],
            static_cast<std::uint16_t>(b[4] << 8 | b[5]), static_cast<std::uint16_t>(b[6] << 8 | b[7]),
            {b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]}};
}
static_assert([] {
    constexpr GUID echo = effectGuid<EchoParams>();   // 93A68A15-0A09-47A2-9C5C-EDA13BC4E0A0
    return echo.Data1 == 0x93a68a15 && echo.Data2 == 0x0a09 && echo.Data3 == 0x47a2 && echo.Data4[0] == 0x9c && echo.Data4[7] == 0xa0;
}());

void setPreset(dsp_preset& out, const GUID& owner, const Bytes& data);
ByteView dataOf(const dsp_preset& preset);

template <class Params> void writePreset(const Params& params, dsp_preset& out) {
    setPreset(out, effectGuid<Params>(), encodePreset(params));
}
template <class Params> Params readPreset(const dsp_preset& in) { return decodePreset<Params>(dataOf(in)); }

JL_COMPONENT_END
