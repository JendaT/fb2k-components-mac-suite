//
//  IntakeActionFlow.cpp
//  foo_jl_intake
//

#include "intake/fb2k/IntakeActionFlow.h"

#include <utility>
#include <vector>

#include "intake/IntakeActivity.h"
#include "intake/fb2k/IntakeConfig.h"
#include "intake/fb2k/IntakeDecoratorProvider.h"
#include "intake/fb2k/IntakeNativePath.h"
#include "intake/fb2k/IntakePlatform.h"
#include "intake/fb2k/IntakeSession.h"
#include "intake/fb2k/IntakeStatusProvider.h"
#include "intake/fb2k/IntakeSwap.h"
#include "intake/fb2k/IntakeTagFlow.h"

JL_COMPONENT_BEGIN(intake)

namespace {

LaneRunsHost laneRunsHost(const ActionFlowHost &system) {
    LaneRunsHost host;
    host.executor = intakeExecutor();
    host.lane = system.lane;
    host.processes = system.calls;
    host.cli = system.cli;
    host.outputDirectory = system.outputDirectory;
    host.hub = &activityHub();
    host.errors = &actionErrors();
    host.info = serviceActionInfo;
    host.config = serviceMutationConfig;
    host.view = providerCurrentView;
    host.refresh = serviceRefreshAfterCommand;
    host.scanWanted = [scan = system.autoScan](std::uint64_t job) { return scan().wanted(job); };
    host.muteGc = [scan = system.autoScan](const std::vector<std::string> &rootPaths) { return scan().muteGc(rootPaths); };
    host.unmuteGc = [scan = system.autoScan](std::uint64_t mute) { scan().unmuteGc(mute); };
    host.stuckTagWrite = tagFlowStuckPid;
    return host;
}

AskingHost askingHost(const ActionFlowHost &system) {
    AskingHost host;
    host.executor = intakeExecutor();
    host.lane = system.lane;
    host.processes = system.reads;
    host.cli = system.cli;
    host.confirmReject = [] { return serviceActionInfo().confirmReject; };
    host.config = serviceMutationConfig;
    host.recentCollections = [] { return config::getString(config::kRecentCollections, ""); };
    host.setRecentCollections = [](const std::string &names) { config::setString(config::kRecentCollections, names); };
    host.askReject = system.askReject;
    host.collectionQuestion = system.collectionQuestion;
    return host;
}

ExecuteHost executeHost(const ActionFlowHost &system) {
    ExecuteHost host;
    host.clock = intakeClock();
    host.calendar = system.calendar;
    host.runFiles = system.runFiles;
    host.live = system.live;
    host.writer = system.writer;
    host.watchExit = system.watchExit;
    host.swapAfter = [] { return config::getInt(config::kExecuteSwapAfter, kExecuteSwapAfterDefault); };
    host.setSwapAfter = [](std::int64_t on) { config::setInt(config::kExecuteSwapAfter, on); };
    host.question = system.executeQuestion;
    host.adoptTagWrite = tagFlowAdopt;
    host.finishTagWrite = tagFlowFinishLeftover;
    return host;
}

ActionMenuHost menuHost() {
    const ActionFlowHost system = actionFlowHost();
    ActionMenuHost host;
    host.lane = laneRunsHost(system);
    host.asking = askingHost(system);
    host.execute = executeHost(system);
    host.swaps = incomeSwapHost();
    host.remove = {swapReadPlacedFiles, system.deleteQuestion};
    host.reload = [] { serviceReload(true); };
    host.openTags = tagFlowOpen;
    host.startTags = tagFlowInit;
    host.startSetup = system.startSetup;
    host.stopTags = tagFlowShutdown;
    host.stopSetup = system.stopSetup;
    host.stopSwaps = swapShutdown;
    return host;
}

} // anonymous namespace

ActionMenu &actionMenu() {
    // Leaked on purpose: a call's result may come back after on_quit.
    static ActionMenu *menu = new ActionMenu(menuHost());
    return *menu;
}

RootErrorStore &actionErrors() {
    static RootErrorStore *store = new RootErrorStore(steadyNow);  // leaked: the loader reads it on its lane
    return *store;
}

void buildContextActions(metadb_handle_list_cref sel, pfc::list_t<jl_context_action> &out) {
    out.remove_all();
    const std::vector<MenuItem> items =
        actionMenu().items(sel.get_count(), [&sel](NativePathMenuBudget &budget, const auto &row) {
            pfc::string8 native;
            for (t_size i = 0; i < sel.get_count(); i++) {
                pfc::inAutoReleasePool([&] {
                    const metadb_handle_ptr handle = sel[i];
                    row(handle.is_valid() ? intakeNativePath(handle->get_path(), native, &budget) : nullptr);
                });
            }
        });
    for (const MenuItem &item : items) {
        jl_context_action action;
        action.title.set_string(item.title.data(), item.title.size());
        action.action_id = item.id;
        action.enabled = item.enabled;
        out.add_item(action);
    }
}

void executeContextAction(uint32_t id, metadb_handle_list_cref sel) {
    actionMenu().choose(id, [&sel](const RootIds &ids, const std::shared_ptr<const IntakeView> &view) {
        NativePathMenuBudget budget;
        SelectedIncomeRows out;
        auto rows = std::make_shared<std::vector<SwapRow>>(swapRowsFromHandles(sel, ids, *view, &budget, &out.unchecked));
        out.rows = rows->size();
        out.start = [rows, view](std::string &why) {
            return swapStart(activePlaylist(), std::move(*rows), view, [](const SwapResult &) {}, why);
        };
        return out;
    });
}

JL_COMPONENT_END
