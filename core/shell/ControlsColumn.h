//
//  ControlsColumn.h
//  foo_jl_shell
//
//  Playback Controls in a column's footer (P13b): which column has it, when
//  it leaves and comes, and what a side gets for it: a raised minimum as
//  long as it holds the controls, no more than the window has room for, and
//  its own width back afterwards. The view implements Host. Main thread.
//
//  In an apply, leave() comes before the sides change and attach() after
//  them, so there is never a second footer, and a side that is shown,
//  hidden or rebuilt meanwhile already has the width it is to have.
//

#pragma once

#include "shell/SideWidths.h"

JL_COMPONENT_BEGIN(shell)

class ControlsColumn {
public:
    class Host : public SplitColumns {
    public:
        virtual void setMinimum(Side side, double minimum) = 0;
        /// Lays the columns out, so a raised minimum widens its side.
        virtual void layOutColumns() = 0;
        /// The user is resizing the window.
        virtual bool liveResize() = 0;
        /// The column is there and can take a footer.
        virtual bool canHoldFooter(Column column) = 0;
        /// A footer with the controls of `plan`, as a new instance. Removing
        /// takes it out of the window before it goes.
        virtual void addFooter(const ShellPlan& plan, Column column) = 0;
        virtual void removeFooter(Column column) = 0;
    };

    /// `built`: the plan the shell shows, read whenever needed.
    ControlsColumn(Host& host, SideWidthState& widths, const ShellPlan& built, Log& log, Executor& executor)
        : host_(host), widths_(widths), built_(built), log_(log), executor_(executor) {}

    /// Once the first plan's columns are there.
    void start();

    /// The column whose footer is there now.
    Column footer() const { return footer_; }
    /// Puts the footer where `plan` has it, unless it is there already. A
    /// side narrower than its new minimum is widened one turn later, once
    /// the columns have been laid out.
    void attach(const ShellPlan& plan);
    /// Before the sides change to `target`: the footer goes unless it stays
    /// where it is (footerKept); a side that stops holding it gets its usual
    /// minimum and its width back; one about to hold it gets the raised
    /// minimum.
    void leave(const ShellPlan& target, unsigned changes);
    /// The side went, with its footer if it had one.
    void sideRemoved(Side side);

    /// Each side's minimum under `plan`. The view calls it after
    /// SideWidthState::windowReady(), or a side that holds the controls from
    /// the start keeps its usual minimum, and in an apply once the sides have
    /// changed (ApplyStep::Kind::ControlsMinimums).
    void applyMinimums(const ShellPlan& plan);
    /// The columns have new widths, not from a divider drag: one turn later
    /// the side holding the controls gets the minimum there is room for now.
    void resized();

private:
    double minimumWithControls(Side side, const ShellPlan& plan) const;
    void refresh();
    void widen(Side side);
    void release(Side side);
    void remove();
    double& widthBefore(Side side) { return widthBefore_[side == Side::Inspector ? 1 : 0]; }

    Host& host_;
    SideWidthState& widths_;
    const ShellPlan& built_;
    Log& log_;
    Executor& executor_;
    Column footer_ = Column::None;
    double widthBefore_[2] = {};  // the side's width before it held the controls, 0 for none
    bool refreshPending_ = false;
    LifeToken life_;
};

JL_COMPONENT_END
