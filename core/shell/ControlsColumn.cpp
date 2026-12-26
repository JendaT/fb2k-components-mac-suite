//
//  ControlsColumn.cpp
//  foo_jl_shell
//

#include "shell/ControlsColumn.h"

#include "common/Numbers.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(shell)

namespace {

std::string points(double v) {
    return num::fixed(v, 0);
}

std::string line(Side side, const std::string& text) {
    return std::string("controls: ") + columnName(columnOf(side)) + " " + text;
}

}  // namespace

void ControlsColumn::start() {
    widths_.setHolding(built_.controlsColumn);
    attach(built_);
    // Held from the start, a side gets its remembered width back later.
    if (const auto side = sideOf(built_.controlsColumn)) widthBefore(*side) = widths_.remembered(*side, false);
}

void ControlsColumn::attach(const ShellPlan& plan) {
    const Column column = plan.tabs || !plan.controls ? Column::None : plan.controlsColumn;
    if (column == Column::None || column == footer_ || !host_.canHoldFooter(column)) return;
    remove();
    host_.addFooter(plan, column);
    footer_ = column;
    const auto side = sideOf(column);
    if (!side || !widths_.ready()) return;
    executor_.postMain(life_.guard([this, side = *side] {
        const auto alive = host_.keepAlive();
        widen(side);
    }));
}

void ControlsColumn::remove() {
    if (footer_ == Column::None) return;
    host_.removeFooter(footer_);
    footer_ = Column::None;
}

void ControlsColumn::sideRemoved(Side side) {
    if (footer_ == columnOf(side)) footer_ = Column::None;
}

void ControlsColumn::leave(const ShellPlan& target, unsigned changes) {
    const Column now = built_.controlsColumn, next = target.controlsColumn;
    if (!footerKept(built_, target, changes)) remove();
    for (const Side side : kSides) {
        const Column column = columnOf(side);
        if (now == column && next != column) release(side);
        if (next == column && now != column) {
            widthBefore(side) = host_.shownWidth(side).value_or(widths_.remembered(side, false));
        }
    }
    widths_.setHolding(next);
    applyMinimums(target);
}

/// Before any side changes: one about to fold away or be rebuilt comes back
/// at that width.
void ControlsColumn::release(Side side) {
    const double before = std::exchange(widthBefore(side), 0);
    if (!host_.has(side)) return;
    // What the controls give it now, so that a width from a resize since its
    // minimum was set isn't taken for a drag.
    const double held = std::max(host_.minimum(side), minimumWithControls(side, built_));
    host_.setMinimum(side, metricsOf(side).minimum);
    const std::optional<double> width = host_.shownWidth(side);
    if (!width || before <= 0) return;
    if (*width > held + 0.5 || std::fabs(*width - before) < 0.5) return;  // wider: the user's own
    host_.setWidth(side, before);
    log_.line(line(side, "back to " + points(before)));
}

/// The raised minimum beside the other side if `plan` shows it. Before the
/// columns have a width it is the usual one.
double ControlsColumn::minimumWithControls(Side side, const ShellPlan& plan) const {
    const double split = host_.splitWidth();
    if (split <= 0) return metricsOf(side).minimum;
    const Side other = side == Side::Inspector ? Side::Sidebar : Side::Inspector;
    const bool shown = host_.has(other) && (other == Side::Sidebar ? plan.sidebarShown : plan.inspectorShown);
    // The wider of what it has and what it gets, while it may be animating.
    const double width = shown ? std::max(widths_.wanted(other), host_.shownWidth(other).value_or(0)) : 0;
    return controlsSideMinimum(split, width, shown, metricsOf(side));
}

void ControlsColumn::applyMinimums(const ShellPlan& plan) {
    if (plan.tabs) return;
    for (const Side side : kSides) {
        if (!host_.has(side)) continue;
        const double minimum = plan.controlsColumn == columnOf(side) ? minimumWithControls(side, plan) : metricsOf(side).minimum;
        if (host_.minimum(side) != minimum) host_.setMinimum(side, minimum);
    }
}

void ControlsColumn::resized() {
    if (refreshPending_ || !sideOf(built_.controlsColumn)) return;
    refreshPending_ = true;
    executor_.postMain(life_.guard([this] {
        const auto alive = host_.keepAlive();
        refreshPending_ = false;
        refresh();
    }));
}

/// A window grown since the minimum was set widens the side up to 320. The
/// content keeps its minimum in that room, so the window keeps its size. A
/// narrower window lowers the minimum.
void ControlsColumn::refresh() {
    const auto side = sideOf(built_.controlsColumn);
    if (built_.tabs || !widths_.ready() || !side || !host_.shownWidth(*side)) return;
    const double before = host_.minimum(*side);
    applyMinimums(built_);
    const double minimum = host_.minimum(*side);
    if (minimum == before) return;
    // One line for a change; the user's resize would write one for each step.
    if (!host_.liveResize()) {
        log_.line(line(*side, "minimum " + points(before) + " -> " + points(minimum) + " (split width " + points(host_.splitWidth()) + ")"));
    }
    if (minimum > before) {
        host_.layOutColumns();
        widen(*side);
    }
}

/// A raised minimum normally widens the side by itself; this is for when it
/// didn't.
void ControlsColumn::widen(Side side) {
    if (widths_.holding() != columnOf(side)) return;
    const std::optional<double> width = host_.shownWidth(side);
    const double minimum = host_.minimum(side);
    if (!width || *width >= minimum - 0.5) return;
    log_.line(line(side, "widened " + points(*width) + " -> " + points(minimum)));
    host_.setWidth(side, minimum);
}

JL_COMPONENT_END
