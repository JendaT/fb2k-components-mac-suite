//
//  ShellPalette.h
//  foo_jl_shell
//
//  The numbers behind the shell's own surfaces, light and dark. The panels'
//  fill is the system's background for controls (Role::Background) at
//  panelAlpha; everything else the platform draws is in sRGB. Angles are
//  degrees, counterclockwise from left to right.
//

#pragma once

#include "common/Colour.h"
#include "shell/ShellLook.h"

#include <array>

JL_COMPONENT_BEGIN(shell)

/// The opaque canvas of Refined.
Rgba canvasColour(bool dark);

/// The panels' fill: opaque in Refined, 0.62 for Glass; 0.40 for Clear glass
/// (P12-6), where more of the blur shows through.
double panelAlpha(const EffectiveLook& look);

/// The hairline inside a panel's edge: black on light, white on dark. Clear
/// glass has a lighter fill and needs a firmer edge. Increase Contrast
/// decides over both.
Rgba hairlineColour(bool dark, bool increaseContrast, bool clear);

/// The highlight behind a drawer button or the audio menu, both of the
/// button's own tint.
struct ButtonWell {
    double fill = 0, stroke = 0;  // alphas
    static constexpr double kInset = 0.5, kLineWidth = 0.75;
    bool operator==(const ButtonWell&) const = default;
};
ButtonWell buttonWell(bool selected, bool increaseContrast);

/// White over a page header, from `alpha` to nothing.
struct HeaderSheen {
    double alpha = 0, angle = 0;
    bool operator==(const HeaderSheen&) const = default;
};
HeaderSheen headerSheen(bool glass);

/// The window-wide tint over the blur, three stops at equal distances.
inline constexpr double kGlassTintAngle = -32;
const std::array<Rgba, 3>& glassTint();

JL_COMPONENT_END
