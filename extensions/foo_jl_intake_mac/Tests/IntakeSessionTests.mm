//
//  IntakeSessionTests.mm
//  foo_jl_intake
//
//  The session in foobar2000 (core/intake/fb2k/IntakeSession) against the
//  session recorded for the service (core/intake/tests/IntakeServiceTests):
//  each call of the service reaches the part it is meant for, and a view its
//  receivers in their order. The parts and foobar2000 are stand-ins: a member
//  function defined here is linked in place of the library's.
//
// TEST_DEPS: ../../core/intake/fb2k/IntakeSession.cpp
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdk

#include "intake/fb2k/IntakeSession.h"

#include <fstream>
#include <iterator>

#include "intake/IntakeActivityHub.h"
#include "intake/fb2k/IntakeConfig.h"
#include "intake/fb2k/IntakeDecoratorProvider.h"
#include "intake/fb2k/IntakeFieldProvider.h"
#include "intake/fb2k/IntakeNativePath.h"
#include "intake/fb2k/IntakeStatusProvider.h"
#include "intake/fb2k/IntakeTagFlow.h"
#include "intake/tests/ServiceScenario.h"
#include "intake/tests/Suite.h"

namespace {

// For good, like the session.
scenario::World &world() {
    static auto *only = new scenario::World;
    return *only;
}

std::string g_receivers;  // of the views, in order
std::shared_ptr<const jl::intake::IntakeView> g_view;  // that the first of them got

void received(const char *who, const std::shared_ptr<const jl::intake::IntakeView> &view) {
    if (std::string(who) == "hub") g_view = view;
    g_receivers += std::string(view && view == g_view ? "" : "another view for ") + who + ";";
}

jl::Task g_volumes, g_settings;

} // namespace

void console::info(const char *message) { world().say(std::string("console: ") + message); }
void console::error(const char *message) { world().say(std::string("console error: ") + message); }

JL_COMPONENT_BEGIN(intake)

IntakeSettings config::load() { return world().settings; }

void providerSetStatsEnabled(bool enabled) { world().say(std::string("decorate counters ") + (enabled ? "on" : "off")); }
void statusProviderStart() { world().say("status line starts"); }
void fieldsStart() { world().say("fields start"); }
void fieldsShutdown() { world().say("fields end"); }
void fieldsReseedVolumes(const char *why) { world().say(std::string("fields' volumes: ") + why); }
bool resetSlowVolumes(const char *why) {
    world().say(std::string("slow volumes: ") + why);
    return std::exchange(world().slowVolume, false);
}
void providerInvalidateAll() { world().say("every row anew"); }

ActivityHub::ActivityHub(Services services) : services_(std::move(services)) {}
void ActivityHub::viewPublished(const std::shared_ptr<const IntakeView> &view) { received("hub", view); }
ActivityHub &activityHub() {
    static auto *hub = new ActivityHub({});
    return *hub;
}
void fieldsPublishView(std::shared_ptr<const IntakeView> view) { received("fields", view); }
void providerPublish(std::shared_ptr<const IntakeView> view, bool invalidateAll, bool countAsLoad) {
    received("rows", view);
    world().published(view, invalidateAll, countAsLoad);
}
void tagFlowViewPublished(std::shared_ptr<const IntakeView> view) { received("tags", view); }

AutoScanDriver::AutoScanDriver(Host host) : host_(std::move(host)), scheduler_(host_.style) {}
void AutoScanDriver::setEnabled(bool enabled) { world().say(std::string("auto-scan ") + (enabled ? "on" : "off")); }
void AutoScanDriver::sink(const std::vector<AutoScanEvent> &events) { world().say("auto-scan events " + std::to_string(events.size())); }
void AutoScanDriver::afterLoad(const LoaderStatus &status) { world().autoScanLoad(status); }
void AutoScanDriver::shutdown() { world().say("auto-scan ends"); }

void RootErrorStore::apply(std::vector<IntakeRecord> &records, Clock::time_point statusStarted) {
    CHECK(statusStarted <= world().now(), "when status was asked");
    world().annotate(records);
}
void RootErrorStore::clearAll() { world().say("forget the errors"); }

SessionHost sessionHost() {
    static auto *autoScan = new AutoScanDriver({});
    static auto *errors = new RootErrorStore(nullptr);
    SessionHost h;
    ServiceSystem &s = h.system;
    s.executor = world().executor;
    s.loader = world().loaderSettings();
    s.loader.readMounts = [] { return world().mounts; };
    s.loader.currentEventId = [] { return ++world().eventId; };
    s.watch = world().watchHost();
    s.checks = world().checks;
    s.bundled = world().bundled;
    s.checkBundled = [](const std::string &path) {
        world().say("check " + path);
        return world().bundledCheck;
    };
    s.exists = [](const std::string &path) { return world().bundledThere && path == world().bundled.path; };
    s.environment = [] { return scenario::Texts{"PATH=/bin"}; };
    s.observe = [](Task volumes, Task settings) {
        g_volumes = std::move(volumes);
        g_settings = std::move(settings);
        return std::shared_ptr<void>(&g_volumes, [](void *) { g_volumes = g_settings = nullptr; });
    };
    s.statusChanged = [] { world().say("status changed: " + serviceStatusLine()); };
    h.autoScan = autoScan;
    h.errors = errors;
    h.startRunScan = [] { world().say("run scan"); };
    h.stopActions = [] { world().say("actions end"); };
    return h;
}

JL_COMPONENT_END

namespace {

using namespace jl::intake;

struct Session final : scenario::Subject {
    void onInit() override { g_initquit->on_init(); }
    void onQuit() override { g_initquit->on_quit(); }
    void reload(bool recheck, Finished finished) override { serviceReload(recheck, std::move(finished)); }
    void refresh(Finished finished) override { serviceRefreshAfterCommand(std::move(finished)); }
    void relink() override { serviceRelink(); }
    std::string statusLine() override { return serviceStatusLine(); }
    LoaderStatus status() override { return serviceStatus(); }
    Info info() override {
        const ServiceActionInfo i = serviceActionInfo();
        return {i.running, i.cliConfigured, i.confirmReject, i.confirmGc, i.cli.cli, i.incomeFolders};
    }
    bool mutationConfig(CliConfig &out) override { return serviceMutationConfig(out); }
    bool setupConfig(CliConfig &out, std::string &why) override { return serviceSetupConfig(out, why); }
    void testCli(std::function<void(bool, const std::string &)> completion) override { serviceTestCli(std::move(completion)); }
    void doctor(std::function<void(const Doctor &)> completion) override {
        serviceDoctor([completion](const ServiceDoctorResult &r) { completion({r.findings, r.error, r.notRun}); });
    }
    void volumesChanged() override {
        if (g_volumes) g_volumes();
    }
    void settingsChanged() override {
        if (g_settings) g_settings();
    }
};

std::string recorded() {
    const std::string here = __FILE__;
    std::ifstream in(here.substr(0, here.rfind('/')) + "/../../../core/intake/tests/fixtures/service/session.txt", std::ios::binary);
    return {std::istreambuf_iterator<char>(in), {}};
}

} // namespace

TEST(aSession) {
    g_context = "a session";
    CHECK(g_initquit != nullptr, "registered");
    Session session;
    scenario::Script(world(), session).run();
    const std::string is = scenario::text(world()), was = recorded();
    CHECK(was.size() > 10000, "the recorded session is there");
    const size_t at = static_cast<size_t>(std::ranges::mismatch(is, was).in1 - is.begin());
    const size_t line = is.rfind('\n', at == 0 ? 0 : at - 1) + 1;
    CHECK_EQ(is.substr(line, is == was ? 0 : 200), was.substr(line, is == was ? 0 : 200), "as recorded, from the first line that differs");
}

TEST(theReceiversOfAView) {
    g_context = "a view";
    const std::string once = "hub;fields;rows;tags;";
    CHECK(!g_receivers.empty(), "some came");
    std::string rest = g_receivers;
    while (rest.starts_with(once)) rest.erase(0, once.size());
    CHECK_EQ(rest.substr(0, 80), "", "each view to all four, in this order");
}
