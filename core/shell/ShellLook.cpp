//
//  ShellLook.cpp
//  foo_jl_shell
//

#include "shell/ShellLook.h"

JL_COMPONENT_BEGIN(shell)

EffectiveLook effectiveLook(Look stored, Corners corners, GlassStyle glass, bool reduceTransparency,
                            bool increaseContrast, bool hasLiquidGlass) {
    EffectiveLook look;
    look.look = reduceTransparency ? Look::Solid : stored;
    look.liquidGlass = look.look == Look::Glass && hasLiquidGlass;
    look.radius = corners == Corners::Large ? kRadiusLarge : kRadius;
    look.clear = look.look == Look::Glass && glass == GlassStyle::Clear && !increaseContrast;
    return look;
}

BandSurface bandSurface(const EffectiveLook& look) {
    if (look.look == Look::Solid) return BandSurface::SolidFill;
    return look.liquidGlass ? BandSurface::LiquidGlass : BandSurface::GlassFill;
}

BandSurface tabsBandSurface(bool hasLiquidGlass) {
    return hasLiquidGlass ? BandSurface::LiquidGlass : BandSurface::Vibrancy;
}

BandStyle bandStyle(const EffectiveLook& look) {
    return BandStyle{bandSurface(look), look.radius, look.clear};
}

BandStyle tabsBandStyle(bool hasLiquidGlass) {
    return BandStyle{tabsBandSurface(hasLiquidGlass), kRadius, false};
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

LookNote glassNote(Look stored, bool reduceTransparency, bool increaseContrast) {
    if (stored != Look::Glass || reduceTransparency) return LookNote::None;  // Solid is drawn: the glass choice is off
    return increaseContrast ? LookNote::IncreaseContrast : LookNote::None;
}

JL_COMPONENT_END
