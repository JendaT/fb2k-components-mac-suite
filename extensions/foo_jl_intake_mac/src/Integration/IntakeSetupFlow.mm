//
//  IntakeSetupFlow.mm
//  foo_jl_intake
//
//  See IntakeSetupFlow.h.
//

#import "../fb2k_sdk.h"

#include "IntakeSetupFlow.h"

#include "intake/fb2k/IntakeActionFlow.h"
#include "intake/fb2k/IntakeConfig.h"
#include "intake/fb2k/IntakeStatusProvider.h"
#include "IntakeMounts.h"
#include "IntakeService.h"

#include "../Core/IntakeSetupServices.h"
#include "intake/IntakeSetupSession.h"

#import "../UI/IntakeSetupSheet.h"

namespace intake JL_HIDDEN {

namespace {

id g_settingsObserver = nil;

SetupSessionHost makeHost() {
    SetupSessionHost host;
    host.setupConfig = [](CliConfig &config, std::string &why) { return serviceSetupConfig(config, why); };
    host.acquireLane = [](LaneHolder holder, std::string &why) { return actionMenu().runs().acquireSetupLane(holder, why); };
    host.releaseLane = [](uint64_t token) { actionMenu().runs().releaseLane(token); };
    host.whyNoBootstrap = [] { return actionMenu().runs().whyNoBootstrap(); };
    host.setHold = [](bool on) { actionMenu().runs().setSetupHold(on); };
    host.settings = &config::store();
    host.settingsWritten = [] {
        [[NSNotificationCenter defaultCenter] postNotificationName:IntakeSettingsDidChangeNotification
                                                            object:setupFlowNotificationObject()];
    };
    host.statusChanged = [] {
        [[NSNotificationCenter defaultCenter] postNotificationName:IntakeStatusDidChangeNotification object:nil];
    };
    host.activityBegin = [](const std::string &key, ActivityKind kind) { activityHub().begin(key, kind, 0, std::string()); };
    host.activityEnd = [](const std::string &key, const ActivityResult &result, std::optional<size_t> count) {
        activityHub().end(key, result, count);
    };
    host.refresh = [] { serviceRefreshAfterCommand(); };
    host.incomeFolders = [] { return serviceActionInfo().incomeFolders; };
    host.mounts = [] { return readMountTable(); };
    return host;
}

// Leaked like the other flows: a real init may outlive on_quit.
const std::shared_ptr<SetupSession> &session() {
    static const auto *instance = new auto(std::make_shared<SetupSession>(makeHost()));
    return *instance;
}

} // anonymous namespace

void setupFlowInit(const std::string &outputDirectory) {
    if (!session()->start([] { return setupServicesOnMac(); }, outputDirectory)) return;
    // Removed in setupFlowShutdown. Any object: the page's own change and
    // the flow's both count.
    g_settingsObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:IntakeSettingsDidChangeNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *) {
                    session()->settingsChanged();
                }];
}

bool setupFlowOpen(NSWindow *host, SetupMode mode, const SetupDefaults &defaults, std::string *why) {
    if (host == nil) {
        if (why) *why = kSetupNoWindowText;
        return false;
    }
    JLIntakeSetupSheet *sheet = [[JLIntakeSetupSheet alloc] initWithEvents:session()];
    SetupView view;
    view.render = [sheet](const SetupModel &model) { [sheet render:model]; };
    view.close = [sheet] { [sheet end]; };
    if (!session()->open(mode, defaults, std::move(view), why)) return false;
    // The first render ran inside open(); the window shows the page it built.
    [sheet beginOn:host];
    session()->shown(mode);
    return true;
}

void setupFlowShutdown() {
    if (g_settingsObserver) [[NSNotificationCenter defaultCenter] removeObserver:g_settingsObserver];
    g_settingsObserver = nil;
    session()->shutdown();
}

bool setupFlowBusy() {
    return session()->busy();
}

std::string setupFlowBusyText() {
    return session()->busyText();
}

id setupFlowNotificationObject() {
    static NSObject *object = [[NSObject alloc] init];
    return object;
}

} // namespace intake
