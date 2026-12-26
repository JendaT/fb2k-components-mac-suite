//
//  IntakeActionMenu.cpp
//  foo_jl_intake
//

#include "intake/IntakeActionMenu.h"

#include <utility>

#include "intake/IntakeCapabilities.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeTagAddress.h"

JL_COMPONENT_BEGIN(intake)

ActionMenu::ActionMenu(ActionMenuHost host)
    : host_(std::move(host)),
      runs_(laneHost()),
      asking_(runs_, host_.asking),
      swap_(runs_, host_.swaps),
      afterExecute_(runs_, swap_),
      execute_(runs_, executeHost()),
      remove_(runs_, swap_, host_.remove) {}

LaneRunsHost ActionMenu::laneHost() {
    LaneRunsHost lane = host_.lane;
    lane.liveRunIds = [this] { return execute_.liveRunIds(); };
    lane.followUps = [this] { return afterExecute_.pending(); };
    lane.asking = [this] { return remove_.asking() || execute_.asking() || asking_.asking(); };
    lane.ended = [this, told = std::move(lane.ended)](std::uint64_t token) {
        if (told) told(token);
        afterExecute_.callEnded(token);
    };
    return lane;
}

ExecuteHost ActionMenu::executeHost() {
    ExecuteHost execute = host_.execute;
    execute.afterRun = [this](const std::string &stem, const std::vector<std::string> &ids, const RunFollowUps &choice,
                              bool earlierSession) { return afterExecute_.after(stem, ids, choice, earlierSession); };
    return execute;
}

// --- the menu ---

ActionTable ActionMenu::tableFor(std::size_t rows, const SelectedPaths &selection, std::size_t &roots) const {
    const LaneRunsHost &lane = runs_.host();
    const std::shared_ptr<const IntakeView> view = lane.view();
    std::vector<const IntakeRecord *> income;
    std::vector<const IntakeRecord *> library;
    // Find intake record for this folder…: the rows' paths, while none maps to
    // an album or can't be looked up.
    const ServiceActionInfo info = lane.info();
    bool folderRows = cliHasTagCommands(info.cli);
    std::vector<std::string> unmatched;
    NativePathMenuBudget budget;
    if (view && !view->rendersNothing()) {
        income.reserve(rows);
        ViewScratch scratch;
        selection(budget, [&](const char *path) {
            const IntakeRecord *record = path != nullptr ? view->recordFor(path, scratch) : nullptr;
            income.push_back(record);
            const IntakeRecord *copyOf =
                record == nullptr && path != nullptr ? view->libraryRecordFor(path, scratch) : nullptr;
            if (record == nullptr && path != nullptr) library.push_back(copyOf);
            if (!folderRows) return;
            if (path == nullptr || record != nullptr || copyOf != nullptr) {
                folderRows = false;
                unmatched.clear();
            } else {
                unmatched.emplace_back(path);
            }
        });
    }
    if (budget.spent()) {
        logInfo("menu: " + std::to_string(kSlowCallsToMark) + " mac-volume path conversions took over " +
                std::to_string(kSlowNativePathMicros / 1000) + " ms on one volume; " + std::to_string(budget.skipped()) +
                " row(s) on that volume were left out");
    }
    const std::vector<const IntakeRecord *> selected = selectionRoots(income);
    const std::vector<const IntakeRecord *> copies = libraryOnlyRoots(selected, library);
    ActionContext context = runs_.context(view.get());
    context.selectionIncomplete = budget.skipped() > 0;
    roots = selected.size() + copies.size();
    std::string recordFolder;
    if (folderRows && roots == 0 && !unmatched.empty() && view && !context.inert) {
        const std::string folder = tagAlbumFolder(unmatched, lane.cli.style);
        if (!folder.empty() && findRecordOffered(folder, info.incomeFolders, &view->aliases(), lane.cli.style)) {
            recordFolder = folder;
        }
    }
    return buildActionTable(selected, context, menuActions(), copies, recordFolder);
}

std::vector<MenuItem> ActionMenu::items(std::size_t rows, const SelectedPaths &selection) {
    std::vector<MenuItem> items;
    table_ = ActionTable();
    if (runs_.stopped()) return items;
    std::size_t roots = 0;
    table_ = tableFor(rows, selection, roots);
    serial_ = nextMenuSerial(serial_);
    for (std::size_t i = 0; i < table_.entries.size(); i++) {
        items.push_back({table_.entries[i].title, encodeActionId(serial_, i), table_.entries[i].enabled});
    }
    if (isLogEnabled(LogLevel::Debug)) {
        logDebug("menu: " + std::to_string(items.size()) + " item(s) for " + rootCountText(roots) + " in " +
                 std::to_string(rows) + " row(s)");
    }
    return items;
}

// --- a click ---

void ActionMenu::choose(std::uint32_t id, const SelectedIncome &selection) {
    if (runs_.stopped()) return;
    std::uint32_t serial = 0;
    std::size_t index = 0;
    if (!decodeActionId(id, serial, index) || serial != serial_ || index >= table_.entries.size()) {
        logInfo("context action " + std::to_string(id) + " ignored: not from the latest intake menu");
        return;
    }
    // A copy: a menu opened while a question is open replaces the table.
    const ActionEntry entry = table_.entries[index];
    logDebug("menu: " + entry.title + ": " + dispatch(entry, selection));
}

std::string ActionMenu::dispatch(const ActionEntry &entry, const SelectedIncome &selection) {
    switch (entry.action) {
        case IntakeAction::Refresh: {
            logInfo("refresh requested");
            // A timeout says nothing about its album: its tooltip goes with
            // this reload. The other errors stay until the status changes.
            const std::size_t cleared = runs_.host().errors->clearTimeouts();
            if (cleared > 0) {
                logInfo("refresh: cleared " + std::to_string(cleared) +
                        (cleared == 1 ? " timeout tooltip" : " timeout tooltips"));
            }
            host_.reload();
            return "refresh requested";
        }
        case IntakeAction::ReviewTags:
        case IntakeAction::EditLibraryTags:
        case IntakeAction::FindIntakeRecord: return host_.openTags(entry);
        default: break;
    }
    if (!entry.enabled) return "not run: the item is disabled";
    if (entry.roots.empty()) return "not run: no qualifying root";
    switch (entry.action) {
        case IntakeAction::Reject: return asking_.reject(entry);
        case IntakeAction::AssignOther: return asking_.assignToOther(entry);
        case IntakeAction::Execute: return execute_.place(entry);
        case IntakeAction::Resume: return execute_.resume(entry);
        case IntakeAction::Swap: return swapSelected(entry, selection);
        case IntakeAction::DeleteLocal: return remove_.remove(entry);
        default: return runs_.run(entry, std::string());
    }
}

std::string ActionMenu::swapSelected(const ActionEntry &entry, const SelectedIncome &selection) {
    const std::shared_ptr<const IntakeView> view = runs_.host().view();
    if (!view) return notRun(entry.action, "no intake data yet");
    const SelectedIncomeRows selected = selection(rootIdSet(entry.roots), view);
    if (selected.unchecked > 0) {
        logInfo("swap: " + std::to_string(selected.unchecked) +
                " selected row(s) on a slow volume could not be checked and are left as they are");
    }
    if (selected.rows == 0) {
        return notRun(entry.action, "none of the selected rows points at an income path of these roots");
    }
    std::string why;
    if (!selected.start(why)) return notRun(entry.action, why);
    return "swapping " + std::to_string(selected.rows) + " row(s)";
}

// --- the session ---

void ActionMenu::start() {
    if (runs_.stopped() || started_) return;
    started_ = true;
    host_.startTags(runs_.host().outputDirectory);
    host_.startSetup(runs_.host().outputDirectory);
    execute_.scanLeftovers();
}

void ActionMenu::shutdown() {
    runs_.stop();
    host_.stopTags();   // a tag write goes on; its run file is for the next session
    host_.stopSetup();  // a real init goes on
    runs_.host().hub->clear();
    table_ = ActionTable();
    asking_.stop();
    host_.stopSwaps();
    remove_.stop();
    runs_.dropChain();
    afterExecute_.stop();
    execute_.stop();
}

JL_COMPONENT_END
