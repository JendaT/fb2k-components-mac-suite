#pragma once
#include <bit>
#include <type_traits>
#include "common/Codec.h"

// The host stores presets in its DSP chains, so these bytes are a file format: each field in 4 bytes, little-endian,
// with no version and no length.

JL_COMPONENT_BEGIN(effects_dsp)

template <class Params> Bytes encodePreset(const Params& params) {
    Bytes out;
    Params::eachField(params, [&out](const auto& field) {
        const auto bits = std::bit_cast<std::uint32_t>(field);
        for (int shift = 0; shift < 32; shift += 8) out.push_back(static_cast<std::uint8_t>(bits >> shift));
    });
    return out;
}

// A short preset keeps the defaults of the fields it lacks, extra bytes are ignored. Nothing is validated.
template <class Params> Params decodePreset(ByteView data) {
    Params params;
    LittleEndianReader in(data);
    Params::eachField(params, [&in](auto& field) {
        const std::uint32_t bits = in.u32();
        if (in.ok()) field = std::bit_cast<std::remove_reference_t<decltype(field)>>(bits);
    });
    return params;
}

JL_COMPONENT_END
