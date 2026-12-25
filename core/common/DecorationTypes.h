#pragma once
#include "common/Base.h"

// The colours and icons of shared/jl_decorator_api.h and shared/jl_status_api.h, for code that has no SDK. The first
// gives them their global names again. Both cross from one component to another: values are only added, at the end.
//
// All of it is inline: a component that isn't on the core yet has no core library to link.

JL_BEGIN
// Packed RGBA color, 0xRRGGBBAA. 0 (alpha 0) means "none" / "use default".
using jl_rgba_t = std::uint32_t;

inline constexpr jl_rgba_t jl_rgba(std::uint8_t r, std::uint8_t g, std::uint8_t b, std::uint8_t a) {
    return (static_cast<jl_rgba_t>(r) << 24) | (static_cast<jl_rgba_t>(g) << 16) | (static_cast<jl_rgba_t>(b) << 8) | a;
}
inline constexpr std::uint8_t jl_rgba_r(jl_rgba_t c) { return static_cast<std::uint8_t>(c >> 24); }
inline constexpr std::uint8_t jl_rgba_g(jl_rgba_t c) { return static_cast<std::uint8_t>(c >> 16); }
inline constexpr std::uint8_t jl_rgba_b(jl_rgba_t c) { return static_cast<std::uint8_t>(c >> 8); }
inline constexpr std::uint8_t jl_rgba_a(jl_rgba_t c) { return static_cast<std::uint8_t>(c); }

// Generic status icon set, rendered by the host as text glyphs in the leading
// gutter column. Values are stable ABI — append only.
enum jl_icon_id : std::uint32_t {
    jl_icon_none = 0,
    jl_icon_circle_open,        // U+25CB
    jl_icon_circle_left_half,   // U+25D0
    jl_icon_circle_right_half,  // U+25D1
    jl_icon_circle_filled,      // U+25CF
    jl_icon_warning,            // U+26A0
    jl_icon_cross,              // U+2715
    jl_icon_check,              // U+2713
    jl_icon_arrow_right,        // U+2192
};
JL_END
