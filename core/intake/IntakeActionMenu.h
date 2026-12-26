//
//  IntakeActionMenu.h
//  foo_jl_intake
//
//  The intake context menu and what its items start: LaneRuns, AskingActions,
//  ExecuteActions, DeleteActions, and what they need of each other.
//
//  Menu: the selected rows are looked up in the view by their native paths,
//  and the ActionTable of the albums they map to is kept until the next menu.
//  A row that maps to no album, but is an album's library copy, adds that
//  album for Delete local copy… only. An item's id has the menu's serial and
//  its index, so a click on an item of an older menu does nothing. Rows on a
//  slow volume are left out (NativePathMenuBudget, one Info line); such a menu
//  has no quick assign, since they may be other albums.
//
//  A click runs a copy of its entry. One that is disabled or has no album
//  runs nothing. Only Swap goes by the selected rows, of the click: it copies
//  them at once.
//
//  Main thread only. For good: what a call ends with may come back after
//  shutdown().
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "common/Base.h"
#include "intake/IntakeActionTable.h"
#include "intake/IntakeAfterExecute.h"
#include "intake/IntakeAskingActions.h"
#include "intake/IntakeDeleteActions.h"
#include "intake/IntakeExecuteActions.h"
#include "intake/IntakeIncomeSwap.h"
#include "intake/IntakeLaneRuns.h"
#include "intake/IntakeSlowVolumeGuard.h"

JL_COMPONENT_BEGIN(intake)

struct MenuItem {
    std::string title;
    std::uint32_t id = 0;
    bool enabled = false;
};

// The selection, one call of `row` for each: its native path, null when it has
// none or its volume is over the budget.
using SelectedPaths =
    std::function<void(NativePathMenuBudget &budget, const std::function<void(const char *native)> &row)>;

// The selected rows on the income paths of some albums, copied.
struct SelectedIncomeRows {
    std::size_t rows = 0;
    std::size_t unchecked = 0;                    // on a slow volume
    std::function<bool(std::string &why)> start;  // the swap of them
};
using SelectedIncome =
    std::function<SelectedIncomeRows(const RootIds &ids, const std::shared_ptr<const IntakeView> &view)>;

// All of it is required, but what is said to be the menu's own.
struct ActionMenuHost {
    LaneRunsHost lane;    // liveRunIds, followUps, asking: the menu's own; `ended` may be empty
    AskingHost asking;
    ExecuteHost execute;  // afterRun: the menu's own
    IncomeSwapHost swaps;
    DeleteHost remove;
    std::function<void()> reload;  // the status again, and `version`
    // The tag window, the setup sheet and the swaps of playlist rows.
    std::function<std::string(const ActionEntry &entry)> openTags;
    std::function<void(const std::string &directory)> startTags;
    std::function<void(const std::string &directory)> startSetup;
    std::function<void()> stopTags;
    std::function<void()> stopSetup;
    std::function<void()> stopSwaps;
};

class ActionMenu {
public:
    explicit ActionMenu(ActionMenuHost host);
    ActionMenu(const ActionMenu &) = delete;
    ActionMenu &operator=(const ActionMenu &) = delete;

    LaneRuns &runs() { return runs_; }
    const LaneRuns &runs() const { return runs_; }

    // The menu for a selection of `rows`.
    std::vector<MenuItem> items(std::size_t rows, const SelectedPaths &selection);
    void choose(std::uint32_t id, const SelectedIncome &selection);

    // on_init, once: the tag window and the setup sheet, then the runs an
    // earlier session left.
    void start();
    // on_quit: later results are dropped, and nothing that writes is stopped.
    void shutdown();

private:
    LaneRunsHost laneHost();
    ExecuteHost executeHost();
    ActionTable tableFor(std::size_t rows, const SelectedPaths &selection, std::size_t &roots) const;
    std::string dispatch(const ActionEntry &entry, const SelectedIncome &selection);
    std::string swapSelected(const ActionEntry &entry, const SelectedIncome &selection);

    ActionMenuHost host_;
    LaneRuns runs_;
    AskingActions asking_;
    IncomeSwap swap_;
    AfterExecute afterExecute_;
    ExecuteActions execute_;
    DeleteActions remove_;
    ActionTable table_;
    std::uint32_t serial_ = 0;
    bool started_ = false;
};

JL_COMPONENT_END
