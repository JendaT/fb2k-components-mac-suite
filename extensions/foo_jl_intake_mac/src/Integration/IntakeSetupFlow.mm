//
//  IntakeSetupFlow.mm
//  foo_jl_intake
//
//  See IntakeSetupFlow.h.
//

#import "../fb2k_sdk.h"

#include "IntakeSetupFlow.h"

#include "IntakeActions.h"
#include "IntakeActivityHub.h"
#include "IntakeConfig.h"
#include "IntakeMounts.h"
#include "IntakeService.h"

#include "../Core/IntakeActivity.h"
#include "../Core/IntakeLog.h"
#include "../Core/IntakeSettingsParse.h"

namespace intake {

namespace {

const char *const kBuildActivityKey = "setup-build";

struct SetupFlowState {
    std::shared_ptr<SetupController> controller;
    uint64_t laneToken = 0;
    id settingsObserver = nil;
    bool lastBusy = false;
    std::string lastBusyText;
    bool stopped = false;
};

SetupFlowState &flowState() {
    static SetupFlowState *state = new SetupFlowState();  // main thread only; leaked like the other flows
    return *state;
}

SetupSettings savedSettings() {
    SetupSettings s;
    s.rulesDir = config::getString(config::kRulesDir, "");
    s.cliPath = config::getString(config::kCliPath, "");
    s.useBundledCli = config::getInt(config::kUseBundledCli, 0) != 0;
    return s;
}

// The status bar's reason: the first sentence of the result text.
std::string firstSentence(const std::string &text) {
    const size_t end = text.find(". ");
    return end == std::string::npos ? text : text.substr(0, end + 1);
}

// Card 2 row 2 follows busy() and busyText(): one status notification
// when either changed.
void busyChanged() {
    SetupFlowState &f = flowState();
    if (!f.controller) return;
    const bool busy = f.controller->busy();
    const std::string text = f.controller->busyText();
    if (busy == f.lastBusy && text == f.lastBusyText) return;
    f.lastBusy = busy;
    f.lastBusyText = text;
    [[NSNotificationCenter defaultCenter] postNotificationName:IntakeStatusDidChangeNotification object:nil];
}

SetupHost makeHost(const std::string &outputDirectory) {
    SetupHost host;
    host.setupConfig = [](CliConfig &config, std::string &why) { return serviceSetupConfig(config, why); };
    host.acquireLane = [](LaneHolder holder, std::string &why) {
        SetupFlowState &f = flowState();
        if (f.laneToken != 0) {
            why = "busy";
            return false;
        }
        f.laneToken = actionsAcquireSetupLane(holder, why);
        return f.laneToken != 0;
    };
    host.releaseLane = [] {
        SetupFlowState &f = flowState();
        const uint64_t token = f.laneToken;
        f.laneToken = 0;
        actionsReleaseLane(token);
    };
    host.whyNoBootstrap = [] { return actionsWhyNoBootstrap(); };
    host.setHold = [](bool on) { actionsSetSetupHold(on); };
    host.settings = [] { return savedSettings(); };
    host.applySettings = [](const SetupPrefsChange &change) {
        config::setString(config::kRulesDir, change.rulesDir);
        if (change.turnOnBundled) config::setInt(config::kUseBundledCli, 1);
        [[NSNotificationCenter defaultCenter] postNotificationName:IntakeSettingsDidChangeNotification
                                                            object:setupFlowNotificationObject()];
    };
    host.logInfo = [](const std::string &line) { logInfo(line); };
    host.logError = [](const std::string &line) { logError(line); };
    host.buildStarted = [] { activityBegin(kBuildActivityKey, ActivityKind::BuildMaps, 0, std::string()); };
    host.buildEnded = [](bool ok, long long collections, const std::string &failure) {
        ActivityResult result;
        result.succeeded = ok;
        if (!ok) {
            result.reason = firstSentence(failure);
            result.detail = failure;
        }
        std::optional<size_t> count;
        if (ok && collections >= 0) count = static_cast<size_t>(collections);
        activityEnd(kBuildActivityKey, result, count);
    };
    host.refresh = [] { serviceRefreshAfterCommand(); };
    host.incomeFolders = [] { return serviceActionInfo().incomeFolders; };
    host.autoScanOn = [] {
        return autoScanSetting(config::getInt(config::kAutoScan, kAutoScanSettingDefault));
    };
    host.mounts = [] { return readMountTable(); };
    host.busyChanged = [] { busyChanged(); };
    host.outputDirectory = outputDirectory;
    return host;
}

} // anonymous namespace

void setupFlowInit(const std::string &outputDirectory) {
    SetupFlowState &f = flowState();
    if (f.stopped || f.controller) return;
    f.controller = SetupController::create(makeHost(outputDirectory));
    f.controller->sweepSpecFiles();
    // Removed in setupFlowShutdown. Any object: the page's own change and
    // the flow's both count.
    f.settingsObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:IntakeSettingsDidChangeNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *) {
                    SetupFlowState &state = flowState();
                    if (state.controller) state.controller->settingsChanged();
                }];
}

bool setupFlowStart(SetupMode mode, const SetupDefaults &defaults, SetupView view, std::string *why) {
    SetupFlowState &f = flowState();
    if (f.stopped || !f.controller) {
        if (why) *why = f.stopped ? "Intake is quitting." : "Intake is still starting.";
        return false;
    }
    return f.controller->open(mode, defaults, std::move(view), why);
}

std::shared_ptr<SetupController> setupFlowController() {
    const SetupFlowState &f = flowState();
    return f.stopped ? nullptr : f.controller;
}

void setupFlowShutdown() {
    SetupFlowState &f = flowState();
    if (f.stopped) return;
    f.stopped = true;
    if (f.settingsObserver) [[NSNotificationCenter defaultCenter] removeObserver:f.settingsObserver];
    f.settingsObserver = nil;
    if (f.controller) f.controller->shutdown();
    // The controller stays alive (its blocks hold weak references) so a
    // real init still running finishes its own bookkeeping; it makes no
    // settings steps after shutdown.
}

bool setupFlowBusy() {
    const SetupFlowState &f = flowState();
    return f.controller && f.controller->busy();
}

std::string setupFlowBusyText() {
    const SetupFlowState &f = flowState();
    return f.controller ? f.controller->busyText() : std::string();
}

id setupFlowNotificationObject() {
    static NSObject *object = [[NSObject alloc] init];
    return object;
}

} // namespace intake
