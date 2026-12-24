#pragma once
#include <SDK/foobar2000.h>
#include "effects_dsp/EffectParams.h"
#include "effects_dsp/PresetCodec.h"

JL_COMPONENT_BEGIN(effects_dsp)

// The GUID, stored with each preset, and the name in the DSP Manager.
template <class Params> struct EffectInfo;

// {93A68A15-0A09-47A2-9C5C-EDA13BC4E0A0}
template <> struct EffectInfo<EchoParams> {
    static constexpr GUID guid = { 0x93a68a15, 0x0a09, 0x47a2, { 0x9c, 0x5c, 0xed, 0xa1, 0x3b, 0xc4, 0xe0, 0xa0 } };
    static constexpr const char* name = "Echo";
};
// {0EF6493A-650E-46EC-82EB-9E6B9CC833E7}
template <> struct EffectInfo<TremoloParams> {
    static constexpr GUID guid = { 0x0ef6493a, 0x650e, 0x46ec, { 0x82, 0xeb, 0x9e, 0x6b, 0x9c, 0xc8, 0x33, 0xe7 } };
    static constexpr const char* name = "Tremolo";
};
// {2E238F95-BCC6-4EC1-93D2-3E86B99751BC}
template <> struct EffectInfo<IIRFilterParams> {
    static constexpr GUID guid = { 0x2e238f95, 0xbcc6, 0x4ec1, { 0x93, 0xd2, 0x3e, 0x86, 0xb9, 0x97, 0x51, 0xbc } };
    static constexpr const char* name = "IIR Filter";
};
// {1C290907-4B8D-4EA3-9C16-4566FBD70857}
template <> struct EffectInfo<PhaserParams> {
    static constexpr GUID guid = { 0x1c290907, 0x4b8d, 0x4ea3, { 0x9c, 0x16, 0x45, 0x66, 0xfb, 0xd7, 0x08, 0x57 } };
    static constexpr const char* name = "Phaser";
};
// {62815E4B-BB3E-4E13-9B0C-B00B86892A74}
template <> struct EffectInfo<WahWahParams> {
    static constexpr GUID guid = { 0x62815e4b, 0xbb3e, 0x4e13, { 0x9b, 0x0c, 0xb0, 0x0b, 0x86, 0x89, 0x2a, 0x74 } };
    static constexpr const char* name = "WahWah";
};
// {B4474EA6-FB9F-449C-81BB-4B9B84AD6C47}
template <> struct EffectInfo<ReverbParams> {
    static constexpr GUID guid = { 0xb4474ea6, 0xfb9f, 0x449c, { 0x81, 0xbb, 0x4b, 0x9b, 0x84, 0xad, 0x6c, 0x47 } };
    static constexpr const char* name = "Reverb";
};
// {621A5048-F2BB-4CE1-9395-FA610FE4E8C1}
template <> struct EffectInfo<ChorusParams> {
    static constexpr GUID guid = { 0x621a5048, 0xf2bb, 0x4ce1, { 0x93, 0x95, 0xfa, 0x61, 0x0f, 0xe4, 0xe8, 0xc1 } };
    static constexpr const char* name = "Chorus";
};
// {31219EB8-B0DD-4119-83D7-6F3FF302D800}
template <> struct EffectInfo<VibratoParams> {
    static constexpr GUID guid = { 0x31219eb8, 0xb0dd, 0x4119, { 0x83, 0xd7, 0x6f, 0x3f, 0xf3, 0x02, 0xd8, 0x00 } };
    static constexpr const char* name = "Vibrato";
};
// {E420DF53-927C-46E7-8021-B260179B4793}
template <> struct EffectInfo<PitchShiftParams> {
    static constexpr GUID guid = { 0xe420df53, 0x927c, 0x46e7, { 0x80, 0x21, 0xb2, 0x60, 0x17, 0x9b, 0x47, 0x93 } };
    static constexpr const char* name = "Pitch Shift";
};
// {C2651CE9-08CE-4F08-871F-14A6C1D7136F}
template <> struct EffectInfo<TempoShiftParams> {
    static constexpr GUID guid = { 0xc2651ce9, 0x08ce, 0x4f08, { 0x87, 0x1f, 0x14, 0xa6, 0xc1, 0xd7, 0x13, 0x6f } };
    static constexpr const char* name = "Tempo Shift";
};
// {B88692A2-EFC3-4FBB-962D-1656D7206A16}
template <> struct EffectInfo<RateShiftParams> {
    static constexpr GUID guid = { 0xb88692a2, 0xefc3, 0x4fbb, { 0x96, 0x2d, 0x16, 0x56, 0xd7, 0x20, 0x6a, 0x16 } };
    static constexpr const char* name = "Rate Shift";
};

void setPreset(dsp_preset& out, const GUID& owner, const Bytes& data);
ByteView dataOf(const dsp_preset& preset);

template <class Params> void writePreset(const Params& params, dsp_preset& out) {
    setPreset(out, EffectInfo<Params>::guid, encodePreset(params));
}
template <class Params> Params readPreset(const dsp_preset& in) { return decodePreset<Params>(dataOf(in)); }

JL_COMPONENT_END
