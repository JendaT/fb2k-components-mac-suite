//
//  ShellPalette.cpp
//  foo_jl_shell
//

#include "shell/ShellPalette.h"

JL_COMPONENT_BEGIN(shell)

Rgba canvasColour(bool dark) { return Argb{dark ? 0xFF191B20u : 0xFFE2E4E9u}.rgba(); }

double panelAlpha(const EffectiveLook& look) {
    if (look.look == Look::Solid) return 1;
    return look.clear ? 0.40 : 0.62;
}

Rgba hairlineColour(bool dark, bool increaseContrast, bool clear) {
    const double white = dark ? 1 : 0;
    double alpha = 0.25;
    if (!increaseContrast) alpha = clear ? (dark ? 0.12 : 0.10) : (dark ? 0.08 : 0.07);
    return {white, white, white, alpha};
}

ButtonWell buttonWell(bool selected, bool increaseContrast) {
    return {selected ? 0.15 : 0.055, increaseContrast ? 0.52 : selected ? 0.23 : 0.12};
}

HeaderSheen headerSheen(bool glass) { return glass ? HeaderSheen{0.095, -105} : HeaderSheen{0.042, -90}; }

const std::array<Rgba, 3>& glassTint() {
    static const std::array<Rgba, 3> stops{{{0.23, 0.52, 0.89, 0.21}, {0.39, 0.37, 0.76, 0.09}, {0.86, 0.49, 0.29, 0.17}}};
    return stops;
}

JL_COMPONENT_END
