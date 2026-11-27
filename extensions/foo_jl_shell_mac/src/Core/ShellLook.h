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
//  Tabs mode has no canvas and no panels; its bar keeps 0.2.0's surface.
//

#pragma once

#include "ShellSettings.h"

namespace jlshell {

struct EffectiveLook {
    Look look = Look::Glass;   // what is drawn: Solid under Reduce Transparency
    bool liquidGlass = false;  // Glass bands use Liquid Glass (macOS 26 and later)
    bool operator==(const EffectiveLook&) const = default;
};

/// The look to draw for the stored one. Reduce Transparency gives Solid;
/// Liquid Glass only for Glass on a system that has it.
EffectiveLook effectiveLook(Look stored, bool reduceTransparency, bool hasLiquidGlass);

enum class BandSurface {
    LiquidGlass,  // NSGlassEffectView, style Regular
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

/// The note under the Style choice in Preferences. Reduce Transparency wins
/// over an older system: Glass isn't drawn at all then.
enum class LookNote { None, ReduceTransparency, NoLiquidGlass };
LookNote lookNote(bool reduceTransparency, bool hasLiquidGlass);

}  // namespace jlshell
