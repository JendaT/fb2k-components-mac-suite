//
//  ShellGeometry.cpp
//  foo_jl_shell
//

#include "ShellGeometry.h"

#include <algorithm>
#include <cmath>

namespace jlshell {

double bandHeight(Edge edge) {
    switch (edge) {
        case Edge::Bottom: return kBottomBarHeight;
        case Edge::Top: return kTopBandHeight;
        case Edge::None: break;
    }
    return 0;
}

double bandSlotHeight(Edge edge) {
    const double height = bandHeight(edge);
    return height > 0 ? height - 2 * kBandPaddingY : 0;
}

BandSlots bandSlots(double bandWidth, Edge edge, bool controls, bool seekbar) {
    BandSlots slots;
    const double height = bandSlotHeight(edge);
    if (height <= 0) return slots;
    const double inner = std::max(0.0, bandWidth - 2 * kBandPaddingX);

    if (controls && seekbar) {
        const double controlsWidth = std::min(kControlsWidth, inner);
        slots.controls = SlotFrame{kBandPaddingX, kBandPaddingY, controlsWidth, height};
        const double seekbarX = kBandPaddingX + controlsWidth + kSlotGap;
        slots.seekbar = SlotFrame{seekbarX, kBandPaddingY,
                                  std::max(0.0, bandWidth - kBandPaddingX - seekbarX), height};
    } else if (controls) {
        slots.controls = SlotFrame{kBandPaddingX, kBandPaddingY, inner, height};
    } else if (seekbar) {
        slots.seekbar = SlotFrame{kBandPaddingX, kBandPaddingY, inner, height};
    }
    return slots;
}

double topOffset(double safeAreaTop) {
    return std::max(kGap, safeAreaTop);
}

double sideWidth(long long stored, const SideMetrics& side) {
    if (stored <= 0) return side.initial;
    return std::clamp(static_cast<double>(stored), side.minimum, side.maximum);
}

double initialWidthsMinimum(bool sidebar, bool inspector) {
    double total = kContentMin;
    if (sidebar) total += kSidebarMetrics.minimum + kGap;
    if (inspector) total += kInspectorMetrics.minimum + kGap;
    return total;
}

SideWidths fitSideWidths(double splitWidth, SideWidths wanted) {
    const bool sidebar = wanted.sidebar > 0;
    const bool inspector = wanted.inspector > 0;
    const double available = splitWidth - kContentMin - (sidebar ? kGap : 0) - (inspector ? kGap : 0);
    const double total = wanted.sidebar + wanted.inspector;
    if (total <= available) return wanted;

    const double sidebarSlack = sidebar ? std::max(0.0, wanted.sidebar - kSidebarMetrics.minimum) : 0;
    const double inspectorSlack = inspector ? std::max(0.0, wanted.inspector - kInspectorMetrics.minimum) : 0;
    const double slack = sidebarSlack + inspectorSlack;
    // Never below a minimum, even if the caller ignored initialWidthsMinimum.
    const double excess = std::min(total - available, slack);

    SideWidths fitted = wanted;
    if (slack > 0) {
        // Whole points, rounded down so the content keeps its minimum.
        if (sidebar) fitted.sidebar = std::floor(wanted.sidebar - excess * sidebarSlack / slack);
        if (inspector) fitted.inspector = std::floor(wanted.inspector - excess * inspectorSlack / slack);
        if (sidebar) fitted.sidebar = std::max(fitted.sidebar, kSidebarMetrics.minimum);
        if (inspector) fitted.inspector = std::max(fitted.inspector, kInspectorMetrics.minimum);
    }
    return fitted;
}

}  // namespace jlshell
