//
//  ShellGeometry.cpp
//  foo_jl_shell
//

#include "shell/ShellGeometry.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(shell)

double bandHeight(Edge edge) {
    switch (edge) {
        case Edge::Bottom: return kBottomBarHeight;
        case Edge::Top: return kTopBandHeight;
        case Edge::None: break;
    }
    return 0;
}

double bandHeight(Edge edge, double strip, bool idle) {
    // Leave room beneath even an unusually tall titlebar for the idle label.
    if (idle && edge == Edge::Top) return std::max(kIdleBandHeight, strip + 22.0);
    const double height = bandHeight(edge);
    return height > 0 ? height + std::max(0.0, strip) : 0;
}

double bandSlotHeight(Edge edge) {
    const double height = bandHeight(edge);
    return height > 0 ? height - 2 * kBandPaddingY : 0;
}

BandSlots bandSlots(double bandWidth, Edge edge, bool controls, bool seekbar, double controlsWidth) {
    BandSlots slots;
    const double height = bandSlotHeight(edge);
    if (height <= 0) return slots;
    const double inner = std::max(0.0, bandWidth - 2 * kBandPaddingX);

    if (controls && seekbar) {
        const double least = std::min(kControlsWidth, inner);
        const double width = std::clamp(controlsWidth, least, std::max(least, inner - kSlotGap - kSeekbarMinWidth));
        slots.controls = SlotFrame{kBandPaddingX, kBandPaddingY, width, height};
        const double seekbarX = kBandPaddingX + width + kSlotGap;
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

}  // namespace

bool hasBand(const ShellPlan& plan, Edge edge) {
    return (plan.controls && plan.controlsEdge == edge) || (plan.seekbar && plan.seekbarEdge == edge);
}

double splitHeightFor(const ShellPlan& plan, double rootHeight, double safeAreaTop, double topStrip, bool idle) {
    double top = 0;
    if (hasBand(plan, Edge::Top)) {
        top = topOffset(safeAreaTop) + bandHeight(Edge::Top, topStrip, idle) + kGap;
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

Notch compactLeadingNotch(double zoomMaxX, double zoomMaxY, bool fullScreen, bool buttonsHidden) {
    const double width = compactLightsRoom(zoomMaxX, kGap, fullScreen, buttonsHidden);
    if (width <= 0) return Notch{};
    const double depth = std::ceil(zoomMaxY + kCompactLightsGap - kGap);
    return depth > 0 ? Notch{width, depth} : Notch{};
}

Notch compactTrailingNotch(double centerFromTop, double buttonHeight) {
    if (buttonHeight <= 0) return Notch{};
    const double depth = std::ceil(centerFromTop + buttonHeight / 2 + kCompactLightsGap);
    return depth > 0 ? Notch{kGap + kCompactButtonWidth + kCompactLightsGap, depth} : Notch{};
}

Notches fitNotches(Notch leading, Notch trailing, double contentTop) {
    const double cap = std::max(0.0, contentTop);
    Notches fitted{leading.empty() ? Notch{} : leading, trailing.empty() ? Notch{} : trailing};
    if (!fitted.leading.empty() && !fitted.trailing.empty()) {
        const double depth = std::max(fitted.leading.depth, fitted.trailing.depth);
        fitted.leading.depth = depth;
        fitted.trailing.depth = depth;
    }
    for (Notch* notch : {&fitted.leading, &fitted.trailing}) {
        notch->depth = std::min(notch->depth, cap);
        if (notch->empty()) *notch = Notch{};
    }
    return fitted;
}

namespace {

/// Leaves out the notches that don't fit a panel `width` x `height`: one
/// as deep as the panel, or both when together they are as wide.
void dropUnfitNotches(double width, double height, Notch& leading, Notch& trailing) {
    if (leading.empty() || leading.depth >= height || leading.width >= width) leading = Notch{};
    if (trailing.empty() || trailing.depth >= height || trailing.width >= width) trailing = Notch{};
    if (leading.width + trailing.width >= width) leading = trailing = Notch{};
}

/// The length of the axis-aligned edge from `a` to `b`.
double edgeLength(const OutlineVertex& a, const OutlineVertex& b) {
    return std::abs(b.x - a.x) + std::abs(b.y - a.y);
}

/// -1, 0 or 1.
double sign(double value) {
    return value > 0 ? 1 : value < 0 ? -1 : 0;
}

}  // namespace

std::vector<OutlineVertex> notchedOutline(double width, double height, double radius, Notch leading, Notch trailing) {
    std::vector<OutlineVertex> outline;
    if (width <= 0 || height <= 0) return outline;
    dropUnfitNotches(width, height, leading, trailing);

    // Clockwise on screen (y down), from the top-left.
    if (!leading.empty()) {
        outline.push_back(OutlineVertex{0, leading.depth});
        outline.push_back(OutlineVertex{leading.width, leading.depth, 0, false, true});
        outline.push_back(OutlineVertex{leading.width, 0});
    } else {
        outline.push_back(OutlineVertex{0, 0, 0, true});
    }
    if (!trailing.empty()) {
        outline.push_back(OutlineVertex{width - trailing.width, 0});
        outline.push_back(OutlineVertex{width - trailing.width, trailing.depth, 0, false, true});
        outline.push_back(OutlineVertex{width, trailing.depth});
    } else {
        outline.push_back(OutlineVertex{width, 0, 0, true});
    }
    outline.push_back(OutlineVertex{width, height, 0, true});
    outline.push_back(OutlineVertex{0, height, 0, true});

    const size_t count = outline.size();
    for (size_t i = 0; i < count; ++i) {
        const double before = edgeLength(outline[(i + count - 1) % count], outline[i]);
        const double after = edgeLength(outline[i], outline[(i + 1) % count]);
        outline[i].radius = std::max(0.0, std::min({radius, before / 2, after / 2}));
    }
    return outline;
}

std::vector<OutlineVertex> insetOutline(const std::vector<OutlineVertex>& outline, double inset) {
    std::vector<OutlineVertex> moved = outline;
    const size_t count = outline.size();
    if (count < 3) return moved;
    for (size_t i = 0; i < count; ++i) {
        const OutlineVertex& before = outline[(i + count - 1) % count];
        const OutlineVertex& vertex = outline[i];
        const OutlineVertex& after = outline[(i + 1) % count];
        // The edges' directions; clockwise on screen with y down, the inside
        // is to the right of each: (-dy, dx).
        const double inX = sign(vertex.x - before.x), inY = sign(vertex.y - before.y);
        const double outX = sign(after.x - vertex.x), outY = sign(after.y - vertex.y);
        moved[i].x = vertex.x + inset * (-inY - outY);
        moved[i].y = vertex.y + inset * (inX + outX);
        const bool convex = inX * outY - inY * outX > 0;
        moved[i].radius = convex ? std::max(0.0, vertex.radius - inset) : vertex.radius + inset;
    }
    return moved;
}

GlassParts notchedGlassParts(double width, double height, double radius, Notch leading, Notch trailing) {
    GlassParts parts;
    if (width <= 0 || height <= 0) return parts;
    dropUnfitNotches(width, height, leading, trailing);
    if (leading.empty() && trailing.empty()) {
        parts.body = SlotFrame{0, 0, width, height};
        return parts;
    }
    const double depth = std::max(leading.depth, trailing.depth);
    parts.body = SlotFrame{0, depth, width, height - depth};
    parts.tab = SlotFrame{leading.width, 0, width - leading.width - trailing.width,
                          std::min(height, depth + std::max(0.0, radius))};
    return parts;
}

CornerRadii notchedContentCorners(double radius, Notch leading, Notch trailing, double contentTop) {
    const auto corner = [&](const Notch& notch) {
        if (notch.empty()) return 0.0;
        const double curve = std::max(0.0, std::min(radius, notch.width / 2));
        return notch.depth + curve > contentTop ? curve : 0.0;
    };
    return CornerRadii{corner(leading), corner(trailing)};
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

JL_COMPONENT_END
