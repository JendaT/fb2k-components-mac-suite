//
//  IntakeSessionTests.cpp
//  foo_jl_intake
//
//  A session in foobar2000 on Windows, from on_init to on_quit: the settings
//  from its store, what a load brings to the rows, the fields and the menus,
//  and the log in the console and in its file.
//

#include "intake/fb2k/IntakeDecoratorProvider.h"
#include "intake/fb2k/IntakeSession.h"
#include "intake/fb2k/tests/FakeFoobar.h"
#include "intake/tests/ProcessesFake.h"
#include "intake/tests/Suite.h"

using namespace jl;
using namespace jl::intake;

namespace {

const std::string kLog = "C:\\Users\\me\\Logs\\jl_intake.log";

struct Utc final : LocalCalendar {
    CivilTime local(WallTime t) const override { return utcCivil(t); }
    WallTime startOfDay(Date d) const override { return fromUtc({d}); }
    std::string displayDate(WallTime) const override { return {}; }
};

struct NoStreams final : WatchStreams {
    Strings watched;
    std::unique_ptr<WatchStream> start(const Strings &paths, WatchEventId, double, std::function<void(std::vector<WatchEvent>)>, std::string &error) override {
        watched = paths;
        error = "none here";
        return nullptr;
    }
};

struct Rest {
    std::shared_ptr<ManualExecutor> main{std::shared_ptr<ManualExecutor>(), &executor()};
    std::shared_ptr<ProcessesFake> loads = std::make_shared<ProcessesFake>(main), checks = std::make_shared<ProcessesFake>(main);
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(nullptr, kWindows);
    std::shared_ptr<NoStreams> streams = std::make_shared<NoStreams>();
    RootErrorStore errors{[] { return steadyNow(); }};
    std::string steps;
    Task volumes, settings;
    int statusChanges = 0;
    std::unique_ptr<AutoScanDriver> autoScan;
} g_rest;

std::chrono::steady_clock::time_point now() {
    return std::chrono::steady_clock::time_point(std::chrono::duration_cast<std::chrono::steady_clock::duration>(executor().clock().awake()));
}

SessionHost makeHost() {
    Rest &r = g_rest;
    AutoScanDriver::Host scan;
    scan.executor = r.main;
    scan.clock = intakeClock();
    scan.readMounts = mountTable;
    scan.readLink = [](const std::string &, std::string &) { return LinkCheck::NotLink; };
    scan.isFolder = [](const std::string &) { return true; };
    scan.currentEventId = [] { return WatchEventId(1); };
    scan.laneFree = [] { return false; };
    scan.startScan = [](const AutoScanJob &, AutoScanDone) { return AutoScanStart{}; };
    scan.afterRunScan = [](std::function<void()>) {};
    r.autoScan = std::make_unique<AutoScanDriver>(std::move(scan));

    SessionHost h;
    ServiceSystem &s = h.system;
    s.executor = r.main;
    s.loader.executor = r.main;
    s.loader.processes = r.loads;
    s.loader.host.files = {[](const std::string &path) { return path.starts_with("C:\\Intake\\"); }, [](const std::string &) { return true; }};
    s.loader.now = now;
    s.loader.files = &sidecarFiles();
    s.loader.readLink = [](const std::string &, std::string &) { return LinkCheck::NotLink; };
    s.loader.readMounts = mountTable;
    s.loader.currentEventId = [] { return WatchEventId(1); };
    s.watch.executor = r.main;
    s.watch.streams = r.streams;
    s.watch.now = [] { return DebounceWindow::TimePoint(std::chrono::duration_cast<DebounceWindow::Duration>(executor().clock().awake())); };
    s.checks = r.checks;
    s.bundled = {"C:\\Intake\\bundled.exe", "0.6.0"};
    s.checkBundled = [](const std::string &) { return PathCheck::Ok; };
    s.exists = [](const std::string &) { return true; };
    s.environment = [] { return Strings{"PATH=C:\\Windows"}; };
    s.observe = [](Task volumes, Task settings) {
        g_rest.volumes = std::move(volumes);
        g_rest.settings = std::move(settings);
        return std::shared_ptr<void>(&g_rest, [](void *) { g_rest.volumes = g_rest.settings = nullptr; });
    };
    s.statusChanged = [] { g_rest.statusChanges++; };
    h.logFile = {kLog, r.files, intakeClock(), std::make_shared<Utc>(), kWindows};
    h.autoScan = r.autoScan.get();
    h.errors = &r.errors;
    h.startRunScan = [] { g_rest.steps += "run scan;"; };
    h.stopActions = [] { g_rest.steps += "actions end;"; };
    return h;
}

// Answers the loader's calls until it has none.
void load() {
    const auto reply = [](const std::string &data) { return R"({"ok":true,"data":)" + data + R"(,"errors":[]})"; };
    for (int i = 0; i < 6; i++) {
        executor().runAll();
        ProcessesFake &p = *g_rest.loads;
        if (p.calls.empty() || p.calls.back().ended) return;
        const std::string word = p.word(p.calls.size() - 1);
        p.answer(p.calls.size() - 1, 0,
                 reply(word == "version" ? R"({"cli":"0.6.0","schema":1,"commands":["status","income","version"]})"
                       : word == "income" ? R"([{"name":"dump","path":"D:\\Income","exists":true}])"
                                          : R"([{"id":"itk_00000001","status":"resolved","root_path":"D:\\Income\\One"}])"));
    }
    executor().runAll();
}

bool inConsole(const std::string &part) {
    return std::ranges::any_of(FakeConsole::lines, [&](const std::string &line) { return line.find(part) != std::string::npos; });
}

const IntakeRecord *shown() {
    const auto view = providerCurrentView();
    return view ? view->snapshot().recordForId("itk_00000001") : nullptr;
}

} // namespace

TEST(aSession) {
    host();
    flowHost = [] { return TagFlowHost(); };
    ownSessionHost = makeHost;
    FakeStore &store = *host().store;
    store.strings["foo_jl_intake.cli_path"] = "C:\\Intake\\intake.exe";
    store.strings["foo_jl_intake.watch_folders"] = "D:\\Extra\nExtra";
    store.ints["foo_jl_intake.log_file"] = 1;

    g_context = "before on_init";
    CHECK(serviceStatusLine() == "Stopped" && !serviceActionInfo().running, "stopped");
    CHECK_EQ(serviceBundledCli().path, "C:\\Intake\\bundled.exe", "the bundled CLI is known");

    g_context = "on_init";
    initquit &session = registered<initquit>();
    session.on_init();
    CHECK_EQ(g_rest.steps, "run scan;", "leftover runs are looked for");
    load();
    CHECK_EQ(g_rest.loads->calls.at(0).spec.arguments.at(0), "C:\\Intake\\intake.exe", "the store's CLI");
    CHECK(shown() != nullptr, "the rows have the view");
    CHECK(g_rest.statusChanges > 0 && serviceStatus().state == LoaderState::Ready, "ready");
    CHECK(g_rest.streams->watched == (Strings{"D:\\Extra", "D:\\Income"}), "what is watched");
    const ServiceActionInfo info = serviceActionInfo();
    CHECK(info.running && info.cliConfigured && info.incomeFolders == (Strings{"D:\\Extra", "D:\\Income"}), "for the menus");
    CliConfig config;
    CHECK(serviceMutationConfig(config) && config.cliVersion == "0.6.0" && config.cliListsCommands, "for a command");
    const std::string ignored = "[intake] watch_folders: ignoring \"Extra\" (not an absolute path)";
    CHECK(inConsole(ignored), "the console");
    CHECK(g_rest.files->textAt(kLog).value_or("").find(ignored + "\n") != std::string::npos, "and the file");

    g_context = "a failed command";
    g_rest.errors.set("itk_00000001", "E_MOVE");
    int finished = 0;
    serviceRefreshAfterCommand([&](const LoaderStatus &st) { finished += st.state == LoaderState::Ready ? 1 : 100; });
    load();
    CHECK(finished == 1 && shown() && shown()->lastError == "E_MOVE", "its error is in the view");

    g_context = "a changed setting";
    store.strings["foo_jl_intake.rules_dir"] = "D:\\Rules";
    CHECK(static_cast<bool>(g_rest.settings), "listened for");
    g_rest.settings();
    CHECK_EQ(g_rest.errors.size(), 0u, "old errors say nothing now");
    load();
    CHECK(serviceMutationConfig(config) && config.rulesDir == "D:\\Rules", "the next command has it");
    CliConfig setup;
    std::string why;
    CHECK(serviceSetupConfig(setup, why) && setup.cliPath == "C:\\Intake\\intake.exe", "setup too");

    g_context = "Test CLI";
    std::string said;
    serviceTestCli([&](bool ok, const std::string &text) { said = (ok ? "ok " : "no ") + text; });
    executor().runAll();
    g_rest.checks->answer(0, 0, R"({"ok":true,"data":{"cli":"0.6.0","schema":1},"errors":[]})");
    executor().runAll();
    CHECK_EQ(said, "ok CLI 0.6.0, schema 1", "asked with its own call");
    serviceDoctor([&](const ServiceDoctorResult &r) { said = r.notRun; });
    CHECK_EQ(said, kDoctorNotListedText, "the requirements");

    g_context = "a volume";
    const size_t calls = g_rest.loads->calls.size();
    g_rest.volumes();
    load();
    CHECK_EQ(g_rest.loads->calls.size(), calls + 1, "one more load");
    serviceReload(false);
    serviceRelink();
    load();
    CHECK_EQ(g_rest.loads->calls.size(), calls + 2, "and on Refresh");

    g_context = "on_quit";
    session.on_quit();
    CHECK_EQ(g_rest.steps, "run scan;actions end;", "the actions end");
    CHECK(!g_rest.settings && !g_rest.volumes, "nobody is listened to");
    CHECK(g_rest.loads->closes == 1 && g_rest.checks->closes == 1, "the calls are ended");
    CHECK(serviceStatusLine() == "Stopped" && shown() != nullptr, "the rows keep what they have");
    const size_t lines = FakeConsole::lines.size(), logged = g_rest.files->textAt(kLog)->size();
    logError("late");
    executor().runAll();
    CHECK(FakeConsole::lines.size() == lines && g_rest.files->textAt(kLog)->size() == logged, "no line after the end");
}
