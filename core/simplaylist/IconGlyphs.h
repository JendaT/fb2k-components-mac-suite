#pragma once
#include "simplaylist/StatusLineModel.h"
JL_COMPONENT_BEGIN(simplaylist)

// The text drawn for an icon by its number (status::Icon), nullptr for none and for one this build doesn't know.
inline const char* iconGlyph(std::uint32_t icon) {
    static constexpr const char* kGlyphs[] = {
        nullptr,
        "\u25CB",                                                  // circle
        "\u25D0",                                                  // its left half filled
        "\u25D1",                                                  // its right half
        "\u25CF",                                                  // all of it
        "\u26A0",                                                  // warning
        "\u2715",                                                  // cross
        "\u2713",                                                  // check
        "\u2192",                                                  // arrow
    };
    static_assert(std::size(kGlyphs) == status::kKnownIconCount);
    return icon < std::size(kGlyphs) ? kGlyphs[icon] : nullptr;
}

JL_COMPONENT_END
