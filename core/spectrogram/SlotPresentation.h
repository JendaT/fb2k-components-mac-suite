//
//  SlotPresentation.h
//
//  What the panel does with the place its host gives it (common/Host.h). In
//  any JL Shell slot it draws no background, clips no corners, ignores the
//  stored "Use: Light or Dark" and asks for no minimum size, so the shell's
//  panel shows through and sizes it. The plot itself stays opaque. Nothing of
//  this is saved, and a settings reload never changes it.
//

#pragma once

#include "common/Host.h"

JL_COMPONENT_BEGIN(spectrogram)

struct SlotPresentation {
    bool transparent = false;     // no panel background fill of its own
    bool honourColourPin = true;  // the stored Use: Light or Dark applies
    bool requiredMinSize = true;  // at least 80 x 40 points
    double containerRadius = 6.0; // corner radius, and clip, of the panel
};

inline SlotPresentation presentationFor(HostSlot slot) {
    if (!inShell(slot)) return {};
    return {.transparent = true, .honourColourPin = false, .requiredMinSize = false, .containerRadius = 0.0};
}

JL_COMPONENT_END
