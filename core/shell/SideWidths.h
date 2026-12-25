//
//  SideWidths.h
//  foo_jl_shell
//
//  The widths of the sidebar and the inspector: what they get at the start,
//  which width a drag leaves behind, and what a side gets that comes back.
//  The view implements SplitColumns and forwards what happens to it. What
//  it says about widths is measured. Main thread.
//

#pragma once

#include "common/Executor.h"
#include "common/Log.h"
#include "shell/ShellConfig.h"
#include "shell/ShellGeometry.h"

#include <optional>

JL_COMPONENT_BEGIN(shell)

enum class Side { Sidebar, Inspector };
inline constexpr Side kSides[] = {Side::Sidebar, Side::Inspector};

constexpr Column columnOf(Side side) { return side == Side::Inspector ? Column::Inspector : Column::Sidebar; }
/// None for the middle column and for no column.
constexpr std::optional<Side> sideOf(Column column) {
    if (column == Column::Sidebar) return Side::Sidebar;
    if (column == Column::Inspector) return Side::Inspector;
    return std::nullopt;
}
constexpr const SideMetrics& metricsOf(Side side) { return side == Side::Inspector ? kInspectorMetrics : kSidebarMetrics; }

/// The columns side by side, as they are now.
class SplitColumns {
public:
    virtual ~SplitColumns() = default;
    /// 0 before the first layout.
    virtual double splitWidth() = 0;
    /// The same once the window has been laid out; none without a window.
    virtual std::optional<double> layOutWindow() = 0;
    /// The side is there, shown or not.
    virtual bool has(Side side) = 0;
    /// Of a side that shows; none for a hidden one.
    virtual std::optional<double> shownWidth(Side side) = 0;
    /// The least width the side can be dragged to.
    virtual double minimum(Side side) = 0;
    /// Moves the side's divider. Nothing for a hidden one.
    virtual void setWidth(Side side, double width) = 0;
    /// Keeps the view, and what belongs to it, until it is dropped.
    virtual std::shared_ptr<void> keepAlive() = 0;
};

class SideWidthState {
public:
    /// Tabs mode: every side at its initial width, nothing remembered.
    SideWidthState(SplitColumns& columns, ShellConfig& config, Log& log, Executor& executor, bool tabs)
        : columns_(columns), config_(config), log_(log), executor_(executor), tabs_(tabs) {}

    /// The remembered width, or the initial one; at least 320 (or the side's
    /// maximum) while it holds the controls.
    double wanted(Side side) const { return remembered(side, holding_ == columnOf(side)); }
    double remembered(Side side, bool holdingControls) const;
    /// For the new view of a side that is replaced: the width of the one that
    /// shows, which may be neither remembered nor its initial one, or else
    /// wanted(). Ask before the old view goes; set it one turn later, once
    /// the columns have been laid out with the new one.
    double replacementWidth(Side side) const { return columns_.shownWidth(side).value_or(wanted(side)); }

    /// The column that holds the controls' footer: from before the sides
    /// change to a plan, that plan's, so a side shown or rebuilt for the
    /// controls gets their width.
    Column holding() const { return holding_; }
    void setHolding(Column column) { holding_ = column; }

    /// The shell has been in its window for a run loop turn: the sides get
    /// their widths, now or once the split is wide enough for all minimums,
    /// unless the user drags a divider first. ControlsColumn::applyMinimums
    /// has to follow: before, the split had no width to raise a minimum by.
    void windowReady();
    bool ready() const { return ready_; }

    /// The columns have new widths. `dividerDrag`: by the user's hand; the
    /// widths are remembered once the drag has ended.
    void resized(bool dividerDrag);

private:
    void applyInitial();
    void save();

    SplitColumns& columns_;
    ShellConfig& config_;
    Log& log_;
    Executor& executor_;
    const bool tabs_;
    Column holding_ = Column::None;
    bool ready_ = false;
    bool settled_ = false;  // initial widths applied, or the user sizes the sides
    bool retryPending_ = false;
    TimerToken save_;
    LifeToken life_;
};

JL_COMPONENT_END
