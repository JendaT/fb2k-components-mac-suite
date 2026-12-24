//
//  ShellLook.h
//  foo_jl_shell
//
//  What the stored look (Glass or Solid) becomes on this system, and which
//  surface each band gets. SDK-free; Tests/ShellLookTests.cpp covers it.
//  Colours and views live in UI/JLShellTheme and UI/JLShellPanel.
//
//  Window mode (docs/design/2026-10-30-jl-shell.md, P11):
//  - Glass: a behind-window blur canvas under translucent panels; Liquid
//    Glass only on the bands (the bottom bar, and the top band under
//    "Waveform on top"), so there is never glass on glass. Before macOS 26
//    the bands get the translucent panel fill instead.
//  - Solid: an opaque canvas, opaque panels and bands.
//  - Reduce Transparency forces Solid.
//  Look variants (P12-6, D374), window mode only:
//  - Large corners: kRadiusLarge on every panel and band, in Solid too.
//  - Clear glass: a lighter panel fill and hairline, and Liquid Glass's
//    Clear style on the bands (macOS 26 and later). The canvas is the same
//    blur as Frosted: AppKit's behind-window materials differ in tint, not
//    in blur. Increase Contrast keeps Frosted.
//  Tabs mode has no canvas and no panels; its bar keeps 0.2.0's surface.
//

#pragma once

#include "shell/ShellGeometry.h"
#include "shell/ShellSettings.h"

JL_COMPONENT_BEGIN(shell)

struct EffectiveLook {
    Look look = Look::Glass;   // what is drawn: Solid under Reduce Transparency
    bool liquidGlass = false;  // Glass bands use Liquid Glass (macOS 26 and later)
    double radius = kRadius;   // every panel's and band's corner radius
    bool clear = false;        // Clear glass is drawn (Glass only, not under Increase Contrast)
    bool operator==(const EffectiveLook&) const = default;
};

/// The look to draw for the stored one. Reduce Transparency gives Solid;
/// Liquid Glass only for Glass on a system that has it; Large corners in
/// either look; Clear only for a drawn Glass without Increase Contrast.
EffectiveLook effectiveLook(Look stored, Corners corners, GlassStyle glass, bool reduceTransparency,
                            bool increaseContrast, bool hasLiquidGlass);

enum class BandSurface {
    LiquidGlass,  // NSGlassEffectView, style Regular (Clear with Clear glass)
    Vibrancy,     // NSVisualEffectView within the window (tabs mode before macOS 26, as 0.2.0)
    GlassFill,    // the translucent panel fill
    SolidFill,    // the opaque panel fill
};

/// A window-mode band's surface for `look`.
BandSurface bandSurface(const EffectiveLook& look);
/// Tabs mode's bar: 0.2.0's surface, whatever the Preferences say.
BandSurface tabsBandSurface(bool hasLiquidGlass);
/// For log lines: "liquid glass", "vibrancy", "glass fill", "solid fill".
const char* surfaceName(BandSurface surface);

/// Everything a band's surface view is built from; another style rebuilds it.
struct BandStyle {
    BandSurface surface = BandSurface::GlassFill;
    double radius = kRadius;
    bool clear = false;
    bool operator==(const BandStyle&) const = default;
};

/// A window-mode band's style for `look`: its surface, radius and clear flag.
BandStyle bandStyle(const EffectiveLook& look);
/// Tabs mode's bar: 0.2.0's surface at kRadius, never Clear.
BandStyle tabsBandStyle(bool hasLiquidGlass);

/// The notes in Preferences' Appearance section.
/// - lookNote, under the Style choice: Reduce Transparency wins over an
///   older system, since Glass isn't drawn at all then.
/// - glassNote, under the Glass choice: IncreaseContrast when Glass is
///   chosen and drawn and Increase Contrast keeps it Frosted.
enum class LookNote { None, ReduceTransparency, NoLiquidGlass, IncreaseContrast };
LookNote lookNote(bool reduceTransparency, bool hasLiquidGlass);
LookNote glassNote(Look stored, bool reduceTransparency, bool increaseContrast);

JL_COMPONENT_END
