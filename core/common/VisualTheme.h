#pragma once
#include "common/Base.h"
#include <cmath>

// What the visualisers' colour themes have in common. Each component has its own table of the same 15 names in the same
// order, with the colours it needs, stored as 0xAARRGGBB and read in Display P3 (themeColour in common/Colour.h). On a
// wide-gamut screen P3 values look more saturated than the same numbers read as sRGB.
//
// All of it is inline: shared/ThemeColor.h brings it to components that have no core library to link.
JL_BEGIN

// Count: the colours one appearance has.
template <std::size_t Count> struct VisualTheme {
    const char* name;
    std::uint32_t light[Count];
    std::uint32_t dark[Count];
};

// The index is stored in settings. 0 is "Custom": the user's own colours, never applied.
inline constexpr int kVisualThemeCount = 15;
// Custom, the phosphors, then the rest.
inline constexpr int kVisualThemeMenuOrder[kVisualThemeCount] = {0, 11, 12, 13, 14, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10};

// The theme an index stands for, nullptr for Custom and for an index out of range: nothing to apply.
template <std::size_t Count, std::size_t Themes>
constexpr const VisualTheme<Count>* appliedTheme(const VisualTheme<Count> (&themes)[Themes], int index) {
    return index > 0 && static_cast<std::size_t>(index) < Themes ? &themes[index] : nullptr;
}

// The first theme whose colours are all the given ones, 0 (Custom) when none is.
template <std::size_t Count, std::size_t Themes>
constexpr int matchingTheme(const VisualTheme<Count> (&themes)[Themes], const std::uint32_t (&light)[Count],
                            const std::uint32_t (&dark)[Count]) {
    for (std::size_t i = 1; i < Themes; i++) {
        bool same = true;
        for (std::size_t c = 0; same && c < Count; c++) same = themes[i].light[c] == light[c] && themes[i].dark[c] == dark[c];
        if (same) return static_cast<int>(i);
    }
    return 0;
}

// The numbers of a stored colour, 0..1, and back: clamped and rounded, NaN is 0.
enum class ArgbPart { Alpha = 24, Red = 16, Green = 8, Blue = 0 };
constexpr double argbPart(std::uint32_t argb, ArgbPart part) { return ((argb >> static_cast<int>(part)) & 0xFF) / 255.0; }
inline std::uint32_t argbByte(double v) {
    return static_cast<std::uint32_t>(std::lround(std::fmin(std::fmax(v, 0.0), 1.0) * 255.0)) & 0xFF;
}
inline std::uint32_t argbOf(double red, double green, double blue, double alpha) {
    return argbByte(alpha) << 24 | argbByte(red) << 16 | argbByte(green) << 8 | argbByte(blue);
}

JL_END
