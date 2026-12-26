//
//  HalfFloat.h
//  foo_wave_seekbar_mac
//

#pragma once

#include "common/Base.h"
#include <bit>
#include <cstdint>

JL_COMPONENT_BEGIN(wave_seekbar)

// To the nearest 16-bit float, of two the even one, as GPUs and vImage do it.
// Too large ones become infinite.
constexpr std::uint16_t halfFloat(float value) {
    const auto bits = std::bit_cast<std::uint32_t>(value);
    const std::uint32_t sign = bits >> 16 & 0x8000u, exponent = bits >> 23 & 0xFFu, fraction = bits & 0x7FFFFFu;
    if (exponent == 0xFF) return static_cast<std::uint16_t>(sign | 0x7C00u | (fraction ? 0x200u | fraction >> 13 : 0u));
    if (exponent >= 143) return static_cast<std::uint16_t>(sign | 0x7C00u);
    // The bits below the half's last one, which decide how it is rounded
    const std::uint32_t whole = exponent >= 113 ? (exponent - 112) << 23 | fraction : fraction | 0x800000u;
    const std::uint32_t dropped = exponent >= 113 ? 13 : 126 - exponent;
    if (dropped > 24) return static_cast<std::uint16_t>(sign);
    const std::uint32_t kept = whole >> dropped, rest = whole & ((1u << dropped) - 1), middle = 1u << (dropped - 1);
    return static_cast<std::uint16_t>(sign | (kept + (rest > middle || (rest == middle && (kept & 1u)) ? 1u : 0u)));
}

JL_COMPONENT_END
