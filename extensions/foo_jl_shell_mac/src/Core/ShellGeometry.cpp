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

double bandHeight(Edge edge, double strip) {
    const double height = bandHeight(edge);
    return height > 0 ? height + std::max(0.0, strip) : 0;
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

SlotFrame columnFooterSlot(double width) {
    return SlotFrame{kFooterPaddingX, kFooterPaddingY, std::max(0.0, width - 2 * kFooterPaddingX),
                     kColumnFooterHeight - 2 * kFooterPaddingY};
}

double topOffset(double safeAreaTop) {
    return std::max(kGap, safeAreaTop);
}

namespace {

/// A band on `edge`: a region of `plan` placed on it.
bool hasBand(const ShellPlan& plan, Edge edge) {
    return (plan.controls && plan.controlsEdge == edge) || (plan.seekbar && plan.seekbarEdge == edge);
}

}  // namespace

double splitHeightFor(const ShellPlan& plan, double rootHeight, double safeAreaTop, double topStrip) {
    double top = 0;
    if (hasBand(plan, Edge::Top)) {
        top = topOffset(safeAreaTop) + bandHeight(Edge::Top, topStrip) + kGap;
    } else if (!plan.tabs) {
        top = topOffset(safeAreaTop);
    }
    double bottom = rootHeight;
    if (hasBand(plan, Edge::Bottom)) {
        bottom -= kGap + bandHeight(Edge::Bottom) + kGap;
    } else if (!plan.tabs) {
        bottom -= kGap;
    }
    return std::max(0.0, bottom - top);
}

double compactLightsRoom(double zoomMaxX, double columnMinX, bool fullScreen, bool buttonsHidden) {
    if (fullScreen || buttonsHidden) return 0;
    return std::max(0.0, std::ceil(zoomMaxX + kCompactLightsGap - columnMinX));
}

double compactStrip(double windowedSafeTop) {
    return std::max(kCompactStripMin, std::ceil(windowedSafeTop) - kGap);
}

SlotFrame frameFromWindowTop(const SlotFrame& inWindow, double windowHeight) {
    if (inWindow.width <= 0 || inWindow.height <= 0) return SlotFrame{};
    return SlotFrame{inWindow.x, windowHeight - (inWindow.y + inWindow.height), inWindow.width, inWindow.height};
}

double foldHeight(double column, bool footer) {
    return std::max(0.0, column - (footer ? kColumnFooterReserve : 0));
}

SideMetrics sideMetricsHoldingControls(SideMetrics side) {
    const double wanted = std::min(kControlsColumnMinWidth, side.maximum);
    SideMetrics holding = side;
    holding.minimum = std::max(side.minimum, wanted);
    holding.initial = std::max(side.initial, wanted);
    return holding;
}

double controlsSideMinimum(double splitWidth, double otherWidth, bool otherShown, SideMetrics side) {
    const double room = splitWidth - kContentMin - otherWidth - kGap * (otherShown ? 2 : 1);
    return std::max(side.minimum, std::min({kControlsColumnMinWidth, side.maximum, room}));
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

double defaultPaneHeight(double column) {
    return std::max(0.0, (column - kGap) / 2);
}

bool columnHoldsPane(double column) {
    return column - kGap - kPagesMinHeight >= kPaneMinHeight;
}

PaneMinimums openPaneMinimums(double paneHeight, double column) {
    const double pane = std::max(0.0, paneHeight);
    return PaneMinimums{std::min(kPagesMinHeight, std::max(0.0, column - kGap - pane)), std::min(kPaneMinHeight, pane)};
}

double clampPaneHeight(double height, double column) {
    // Both minimums can't hold: share equally (std::clamp needs lo <= hi).
    if (!columnHoldsPane(column)) return defaultPaneHeight(column);
    return std::clamp(height, kPaneMinHeight, column - kGap - kPagesMinHeight);
}

double paneHeight(long long stored, double column) {
    const double wanted = stored > 0 ? static_cast<double>(stored) : defaultPaneHeight(column);
    return clampPaneHeight(wanted, column);
}

std::vector<SlotFrame> paneItemFrames(double width, double height, const std::vector<PaneKind>& kinds) {
    std::vector<SlotFrame> frames;
    const size_t count = kinds.size();
    if (count == 0) return frames;

    const double itemHeight = std::max(0.0, height);
    const double inner = std::max(0.0, width - static_cast<double>(count - 1) * kPaneItemGap);
    const double share = inner / static_cast<double>(count);
    const size_t flexible = static_cast<size_t>(std::count(kinds.begin(), kinds.end(), PaneKind::Flexible));
    // With a Flexible item to take the rest, a Square item is at most as
    // wide as the pane is tall; otherwise every item gets an equal share.
    const double squareWidth = flexible ? std::min(itemHeight, share) : share;
    const double flexibleWidth =
        flexible ? std::max(0.0, (inner - static_cast<double>(count - flexible) * squareWidth) /
                                     static_cast<double>(flexible))
                 : 0;

    double x = 0;
    for (const PaneKind kind : kinds) {
        const double itemWidth = kind == PaneKind::Square ? squareWidth : flexibleWidth;
        frames.push_back(SlotFrame{x, 0, itemWidth, itemHeight});
        x += itemWidth + kPaneItemGap;
    }
    return frames;
}

}  // namespace jlshell
