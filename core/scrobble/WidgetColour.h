//
//  WidgetColour.h
//  foo_jl_scrobble_mac
//
//  The widget's own background colour in the settings: sRGB, 0xAARRGGBB
//

#pragma once

#include "common/Colour.h"

#include <algorithm>

JL_COMPONENT_BEGIN(scrobble)

inline Colour colourOfSetting(std::uint32_t argb) { return {Argb{argb}.rgba(), ColourSpace::Srgb}; }

/// What the widget draws on. Nothing for 0: the system's window background.
inline std::optional<Colour> widgetBackground(std::int64_t stored) {
    if (stored == 0) return std::nullopt;
    return colourOfSetting(static_cast<std::uint32_t>(stored));
}

/// What the preferences show: there any colour that can't be seen counts as none
inline std::optional<Colour> pickedBackground(std::uint32_t argb) {
    if (argb >> 24 == 0) return std::nullopt;
    return colourOfSetting(argb);
}

/// Each part is cut down to a whole number, not rounded as Argb::from does it
inline std::uint32_t settingOfColour(const Rgba& c) {
    const auto part = [](double v) { return static_cast<std::uint32_t>(std::clamp(v, 0.0, 1.0) * 255); };
    return part(c.a) << 24 | part(c.r) << 16 | part(c.g) << 8 | part(c.b);
}

JL_COMPONENT_END
