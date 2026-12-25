//
//  ApplySteps.h
//  foo_jl_shell
//
//  A live change from one plan to another as the steps that a shell takes,
//  in order, all in one turn. The order is a contract:
//  - what leaves goes before what comes, so no element is there twice;
//  - the controls leave their column before a side changes, and come to one
//    after it did (ControlsColumn.h);
//  - an open fold is fitted to its new column before a band or a footer
//    takes the room, since the system would grow the window to honour the
//    minimums it had (D381).
//

#pragma once

#include "shell/SideWidths.h"

JL_COMPONENT_BEGIN(shell)

struct ApplyStep {
    enum class Kind {
        Titlebar,
        Look,
        ControlsLeave,     // ControlsColumn::leave
        ShowSide,          // `side` is shown or hidden
        ReplaceSide,       // a new `side` for its new element, or none; SideWidthState::replacementWidth
        DrawerTabs,        // of `side`; a replaced one has them already
        Pages,
        ControlsMinimums,  // again: a replaced side starts with its usual one
        FitFold,           // of `column`, to its new height; `footer`: less the controls' footer
        Bands,             // reconcileBands (BandModel.h); a band that stays is kept
        ControlsCome,      // ControlsColumn::attach
        Pane,              // its panels and the overlay
    };
    Kind kind;
    Side side = Side::Sidebar;
    Column column = Column::None;
    bool footer = false;
    bool operator==(const ApplyStep&) const = default;
};

/// `changes` = diff(built, target). Tabs mode has only its pages.
std::vector<ApplyStep> applySteps(const ShellPlan& built, const ShellPlan& target, unsigned changes);

/// How a side comes or goes.
enum class SideShowing {
    Same,
    /// Shown before its view exists: at once, at its width, nothing drawn in
    /// between.
    First,
    /// Its fold is fitted before; the system gives it its last width.
    Show,
    Hide,
};
SideShowing sideShowing(bool there, bool loaded, bool shownNow, bool shown);

JL_COMPONENT_END
