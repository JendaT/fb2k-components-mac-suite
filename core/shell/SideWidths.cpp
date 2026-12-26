//
//  SideWidths.cpp
//  foo_jl_shell
//

#include "shell/SideWidths.h"

#include "common/Numbers.h"

#include <cmath>

JL_COMPONENT_BEGIN(shell)

namespace {
constexpr Millis kSaveDelay{300};  // after the last step of a drag
}

double SideWidthState::remembered(Side side, bool holdingControls) const {
    const SideMetrics& base = metricsOf(side);
    if (tabs_) return base.initial;
    const char* key = side == Side::Inspector ? keys::kInspectorWidth : keys::kSidebarWidth;
    return sideWidth(config_.loadInt(key, 0), holdingControls ? sideMetricsHoldingControls(base) : base);
}

void SideWidthState::windowReady() {
    ready_ = true;
    applyInitial();
}

void SideWidthState::applyInitial() {
    if (settled_) return;
    // At its real width: the turn after reaching the window can come before
    // the window's first layout, and a stale width would fit the sides to it.
    const std::optional<double> width = columns_.layOutWindow();
    if (!width) return;
    const bool sidebar = columns_.shownWidth(Side::Sidebar).has_value();
    const bool inspector = columns_.shownWidth(Side::Inspector).has_value();
    if (*width < initialWidthsMinimum(sidebar, inspector)) return;
    settled_ = true;
    if (!sidebar && !inspector) return;

    SideWidths want;
    if (sidebar) want.sidebar = wanted(Side::Sidebar);
    if (inspector) want.inspector = wanted(Side::Inspector);
    const SideWidths fitted = fitSideWidths(*width, want);
    if (sidebar) columns_.setWidth(Side::Sidebar, fitted.sidebar);
    if (inspector) columns_.setWidth(Side::Inspector, fitted.inspector);
    log_.line("initial widths applied: sidebar " + num::fixed(fitted.sidebar, 0) + ", inspector " + num::fixed(fitted.inspector, 0) +
              " (split width " + num::fixed(*width, 0) + ")");
}

void SideWidthState::resized(bool dividerDrag) {
    if (dividerDrag) {
        settled_ = true;
        if (tabs_) return;
        // The view stays until this is done, so widths dragged just before
        // it goes are kept.
        save_ = executor_.after(kSaveDelay, [this, alive = columns_.keepAlive()] { save(); }, WhileTracking::Wait);
    } else if (ready_ && !settled_ && !retryPending_) {
        // One turn later, so the split isn't resized from inside its layout.
        retryPending_ = true;
        executor_.postMain(life_.guard([this] {
            const auto alive = columns_.keepAlive();
            retryPending_ = false;
            applyInitial();
        }));
    }
}

void SideWidthState::save() {
    std::string text;
    for (const Side side : kSides) {
        const std::optional<double> width = columns_.shownWidth(side);
        if (!width) continue;
        // At the minimum that the controls gave it, a side keeps its own
        // width in memory: a drag of the other divider comes here too.
        if (holding_ == columnOf(side) && *width <= columns_.minimum(side) + 0.5) continue;
        config_.saveInt(side == Side::Inspector ? keys::kInspectorWidth : keys::kSidebarWidth, std::llround(*width));
        text += std::string(" ") + columnName(columnOf(side)) + " " + num::fixed(*width, 0);
    }
    if (!text.empty()) log_.line("widths remembered:" + text);
}

JL_COMPONENT_END
