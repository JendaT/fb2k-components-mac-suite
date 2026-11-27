//
//  ShellLook.cpp
//  foo_jl_shell
//

#include "ShellLook.h"

namespace jlshell {

EffectiveLook effectiveLook(Look stored, bool reduceTransparency, bool hasLiquidGlass) {
    EffectiveLook look;
    look.look = reduceTransparency ? Look::Solid : stored;
    look.liquidGlass = look.look == Look::Glass && hasLiquidGlass;
    return look;
}

BandSurface bandSurface(const EffectiveLook& look) {
    if (look.look == Look::Solid) return BandSurface::SolidFill;
    return look.liquidGlass ? BandSurface::LiquidGlass : BandSurface::GlassFill;
}

BandSurface tabsBandSurface(bool hasLiquidGlass) {
    return hasLiquidGlass ? BandSurface::LiquidGlass : BandSurface::Vibrancy;
}

const char* surfaceName(BandSurface surface) {
    switch (surface) {
        case BandSurface::LiquidGlass: return "liquid glass";
        case BandSurface::Vibrancy: return "vibrancy";
        case BandSurface::GlassFill: return "glass fill";
        case BandSurface::SolidFill: return "solid fill";
    }
    return "";
}

LookNote lookNote(bool reduceTransparency, bool hasLiquidGlass) {
    if (reduceTransparency) return LookNote::ReduceTransparency;
    if (!hasLiquidGlass) return LookNote::NoLiquidGlass;
    return LookNote::None;
}

}  // namespace jlshell
