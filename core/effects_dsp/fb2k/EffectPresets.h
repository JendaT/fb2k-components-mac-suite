#pragma once
#include <SDK/foobar2000.h>
#include "effects_dsp/EffectInfo.h"
#include "effects_dsp/PresetCodec.h"
#include "fb2k/SdkServices.h"

JL_COMPONENT_BEGIN(effects_dsp)

template <class Params> GUID effectGuid() { return fb2kx::toGuid(EffectInfo<Params>::id); }

void setPreset(dsp_preset& out, const GUID& owner, const Bytes& data);
ByteView dataOf(const dsp_preset& preset);

template <class Params> void writePreset(const Params& params, dsp_preset& out) {
    setPreset(out, effectGuid<Params>(), encodePreset(params));
}
template <class Params> Params readPreset(const dsp_preset& in) { return decodePreset<Params>(dataOf(in)); }

JL_COMPONENT_END
