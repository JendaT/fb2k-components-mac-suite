//
//  SlotPresentation.h
//  foo_jl_wave_seekbar_mac
//
//  How the seekbar shows itself where the host put it (common/Host.h):
//  - Every shell slot: no background fill and no blur of its own, no corner
//    clip, the stored "Use: Light or Dark" ignored (it follows the window),
//    no Required minimum size, size locks ignored and their menu items hidden,
//    so the shell's panel shows through and sizes it.
//  - bar (the player bar): compact. Ruler, level gutter and margins off, so
//    the waveform fills the slot's height; the scroll wheel goes to the host.
//  - top (the band across the top): large. The time ruler on whatever the
//    setting says (it still gives way when the view is too short); gutter,
//    margins and wheel zoom follow the settings.
//  - other shell slots: ruler, gutter, margins and zoom follow the settings.
//  Nothing here is saved, and a settings reload never changes it.
//

#pragma once

#include "common/Host.h"

JL_COMPONENT_BEGIN(wave_seekbar)

// A drawing part the host may force on or off over its setting
enum class Tri { Follow, ForceOn, ForceOff };
enum class ColourPin { Honour, Ignore };
enum class Wheel { Follow, Ignore };

// Defaults are Classic: today's behaviour
struct SlotPresentation {
    bool transparent = false;      // no background fill; colours as over glass
    bool ownBlur = true;           // the Glass background setting adds a blur view
    bool honourLocks = true;       // stored Lock Width / Lock Height apply
    bool requiredMinSize = true;   // the Required 100 x 40 minimum on the root view
    bool showLockItems = true;     // Lock Width / Lock Height in the context menu
    ColourPin colourPin = ColourPin::Honour;   // the stored Use: Light or Dark
    double containerRadius = 6.0;  // corner radius (and clip) of the root view and the waveform view
    Tri ruler = Tri::Follow;       // the time ruler
    Tri gutter = Tri::Follow;      // the level scale on the right
    Tri margins = Tri::Follow;     // 8 pt above and below the waveform once it is tall enough
    Wheel wheel = Wheel::Follow;   // scroll wheel zoom and pan
};

inline SlotPresentation presentationFor(HostSlot slot) {
    SlotPresentation p;
    if (!inShell(slot)) return p;
    p.transparent = true;
    p.ownBlur = false;
    p.honourLocks = false;
    p.requiredMinSize = false;
    p.showLockItems = false;
    p.colourPin = ColourPin::Ignore;
    p.containerRadius = 0.0;
    switch (slot) {
        case HostSlot::Bar:
            p.ruler = p.gutter = p.margins = Tri::ForceOff;
            p.wheel = Wheel::Ignore;
            break;
        case HostSlot::Top:
            p.ruler = Tri::ForceOn;
            break;
        default:
            break;
    }
    return p;
}

// A part's state: the setting, unless the host forces it
inline bool resolve(Tri tri, bool setting) {
    switch (tri) {
        case Tri::ForceOn: return true;
        case Tri::ForceOff: return false;
        default: return setting;
    }
}

// For the console: which of the three ways it is
inline const char* slotName(HostSlot slot) {
    return slot == HostSlot::Bar ? "bar (compact)" : slot == HostSlot::Top ? "top (large)" : "other";
}

JL_COMPONENT_END
