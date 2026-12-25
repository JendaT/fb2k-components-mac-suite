#pragma once
#include "common/Host.h"

JL_COMPONENT_BEGIN(spectrum)

// How the panel looks where it sits. In any slot of JL Shell it draws no
// background, adds no blur, clips no corners, ignores the stored "Use: Light
// or Dark" and adds no Required minimum size, so the shell's panel shows
// through and sizes it. Nothing here is saved, and a settings reload never
// changes it.
struct SlotPresentation {
    bool transparent = false;     // no background fill and no blur of its own
    bool honourColourPin = true;  // the stored Use: Light or Dark applies
    bool requiredMinSize = true;  // the Required 80 x 40 minimum on the root view
    double containerRadius = 6.0; // corner radius (and clip) of the root view
};

inline SlotPresentation presentationFor(HostSlot slot) {
    SlotPresentation p;
    if (inShell(slot)) {
        p.transparent = true;
        p.honourColourPin = false;
        p.requiredMinSize = false;
        p.containerRadius = 0.0;
    }
    return p;
}

JL_COMPONENT_END
