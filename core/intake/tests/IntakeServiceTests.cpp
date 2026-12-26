//
//  IntakeServiceTests.cpp
//  foo_jl_intake
//
//  The service over the real loader and watcher, with the CLI, the watch
//  streams, the lanes and the time in the test's hands: a whole session
//  against what was recorded of it (ServiceScenario.h), and what reaches the
//  parts and when. The paths are the Mac's; fb2k/tests/IntakeSessionTests.cpp
//  has a session with those of Windows.
//

#include "intake/IntakeService.h"

#include <fstream>
#include <sstream>

#include "intake/tests/ServiceScenario.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;
using scenario::Texts;
using scenario::World;

namespace {

World *g_world = nullptr;

struct Parts final : ServiceParts {
    World &w;
    explicit Parts(World &world) : w(world) {}
    IntakeSettings settings() override { return w.settings; }
    void openLog(bool alsoToFile) override {
        if (alsoToFile) w.say("log file");
        g_world = &w;
        setLogBackend([](LogLevel level, const char *line) {
            g_world->say(std::string(level == LogLevel::Error ? "console error: " : "console: ") + line);
        });
    }
    void closeLog() override { setLogBackend(nullptr); }
    void setDecorStats(bool on) override { w.say(std::string("decorate counters ") + (on ? "on" : "off")); }
    void startStatusLine() override { w.say("status line starts"); }
    void startFields() override { w.say("fields start"); }
    void stopFields() override { w.say("fields end"); }
    void reseedFieldVolumes(const char *why) override { w.say(std::string("fields' volumes: ") + why); }
    bool forgetSlowVolumes(const char *why) override {
        w.say(std::string("slow volumes: ") + why);
        return std::exchange(w.slowVolume, false);
    }
    void invalidateRows() override { w.say("every row anew"); }
    void publish(std::shared_ptr<const IntakeView> view, bool invalidateAll, PublishReason reason) override {
        w.published(view, invalidateAll, reason == PublishReason::Load);
        last = std::move(view);
    }
    void autoScanEnabled(bool on) override { w.say(std::string("auto-scan ") + (on ? "on" : "off")); }
    void autoScanEvents(const std::vector<AutoScanEvent> &events) override { w.say("auto-scan events " + std::to_string(events.size())); }
    void autoScanAfterLoad(const LoaderStatus &status) override { w.autoScanLoad(status); }
    void stopAutoScan() override { w.say("auto-scan ends"); }
    void startRunScan() override { w.say("run scan"); }
    void stopActions() override { w.say("actions end"); }
    void annotate(std::vector<IntakeRecord> &records, std::chrono::steady_clock::time_point statusStarted) override {
        CHECK(statusStarted <= w.now(), "when status was asked");
        w.annotate(records);
    }
    void forgetRootErrors() override { w.say("forget the errors"); }

    std::shared_ptr<const IntakeView> last;
};

struct Session final : scenario::Subject {
    struct Observers {
        jl::Task volumes, settings;
    };
    World &w;
    Parts parts{w};
    std::weak_ptr<Observers> observers;
    IntakeService service{system(), parts};

    explicit Session(World &world) : w(world) {}
    ~Session() override {
        service.stop();
        for (ProcessesFake *p : {w.loads.get(), w.checks.get()}) {
            for (size_t i = 0; i < p->calls.size(); i++) {
                if (!p->calls[i].ended) p->answer(i, 0, "");
            }
        }
        w.executor->runAll();
        setLogLevel(LogLevel::Info);
    }

    ServiceSystem system() {
        ServiceSystem s;
        s.executor = w.executor;
        s.loader = w.loaderSettings();
        s.loader.readMounts = [this] { return w.mounts; };
        s.loader.currentEventId = [this] { return ++w.eventId; };
        s.watch = w.watchHost();
        s.checks = w.checks;
        s.bundled = w.bundled;
        s.checkBundled = [this](const std::string &path) {
            w.say("check " + path);
            return w.bundledCheck;
        };
        s.exists = [this](const std::string &path) { return w.bundledThere && path == w.bundled.path; };
        s.environment = [] { return Texts{"PATH=/bin"}; };
        s.observe = [this](jl::Task volumes, jl::Task settings) {
            const auto made = std::make_shared<Observers>(Observers{std::move(volumes), std::move(settings)});
            observers = made;
            return made;
        };
        s.statusChanged = [this] { w.say("status changed: " + service.statusLine()); };
        return s;
    }

    void onInit() override { service.start(); }
    void onQuit() override { service.stop(); }
    void reload(bool recheck, Finished finished) override { service.reload(recheck, std::move(finished)); }
    void refresh(Finished finished) override { service.refreshAfterCommand(std::move(finished)); }
    void relink() override { service.relink(); }
    std::string statusLine() override { return service.statusLine(); }
    LoaderStatus status() override { return service.status(); }
    Info info() override {
        const ServiceActionInfo i = service.actionInfo();
        return {i.running, i.cliConfigured, i.confirmReject, i.confirmGc, i.cli.cli, i.incomeFolders};
    }
    bool mutationConfig(CliConfig &out) override { return service.mutationConfig(out); }
    bool setupConfig(CliConfig &out, std::string &why) override { return service.setupConfig(out, why); }
    void testCli(std::function<void(bool, const std::string &)> completion) override { service.testCli(std::move(completion)); }
    void doctor(std::function<void(const Doctor &)> completion) override {
        service.doctor([completion](const ServiceDoctorResult &r) { completion({r.findings, r.error, r.notRun}); });
    }
    void volumesChanged() override {
        if (const auto o = observers.lock()) o->volumes();
    }
    void settingsChanged() override {
        if (const auto o = observers.lock()) o->settings();
    }
};

std::string file(const std::string &path) {
    std::ifstream in(path, std::ios::binary);
    std::ostringstream out;
    out << in.rdbuf();
    return out.str();
}

Texts linesOf(const std::string &all) {
    Texts out;
    std::istringstream in(all);
    for (std::string line; std::getline(in, line);) out.push_back(line);
    return out;
}

} // namespace

TEST(aSession) {
    World world;
    Session session(world);
    scenario::Script(world, session).run();
    const Texts is = linesOf(scenario::text(world)), was = linesOf(file(std::string(JL_FIXTURES) + "/service/session.txt"));
    CHECK(was.size() > 700, "the recorded session is there");
    std::string part;
    for (size_t i = 0; i < std::max(is.size(), was.size()); i++) {
        const std::string now = i < is.size() ? is[i] : "(end)", then = i < was.size() ? was[i] : "(end)";
        if (then.starts_with("# ")) part = then;
        g_context = part + ", line " + std::to_string(i + 1);
        CHECK_EQ(now, then, "as recorded");
        if (now != then) break;
    }
}

TEST(theLogFile) {
    g_context = "log file";
    World world;
    world.settings.logFile = true;
    Session session(world);
    session.onInit();
    CHECK(world.seen.size() > 1 && world.seen[0] == "log file", "asked for before the first line");
    session.service.testCli(nullptr);
    session.service.doctor(nullptr);
    CHECK(world.checks->calls.empty(), "nobody asks, so nothing runs");
}

TEST(quitWhileACheckWaits) {
    g_context = "quit";
    World world;
    world.settings.cliPath = "/opt/intake";
    Session session(world);
    session.onInit();
    int answers = 0;
    session.testCli([&](bool ok, const std::string &) { answers += ok ? 100 : 1; });
    session.onQuit();
    CHECK_EQ(world.checks->closes, 1, "the check's calls end with the session");
    CHECK_EQ(answers, 0, "never inside the call");
}

namespace {

// A session after its first load.
struct Running {
    World world;
    Session session{world};
    explicit Running(Texts shareLinks = {}, IntakePalette colours = {}) {
        world.settings.cliPath = "/opt/intake";
        world.settings.palette = colours;
        world.settings.shareLinks = std::move(shareLinks);
        session.onInit();
        answer(R"({"cli":"0.6.0","schema":1,"commands":["status"]})");
        answer(R"([{"id":"itk_0000000b","status":"proposed","root_path":"/Volumes/music/Two"}])");
        world.seen.clear();
    }
    void answer(const std::string &data) {
        world.executor->runAll();
        world.loads->answer(world.loads->calls.size() - 1, 0, scenario::envelope(data));
        world.executor->runAll();
    }
    std::ptrdiff_t count(const std::string &start) const {
        return std::ranges::count_if(world.seen, [&](const std::string &line) { return line.starts_with(start); });
    }
};

} // namespace

TEST(coloursOfTheFirstLoad) {
    g_context = "colours";
    IntakePalette own;
    own.tintProposed = 0x11223344;
    Running t({}, own);
    ViewScratch scratch;
    const IntakeRowVisual *row = t.session.parts.last->visualFor("/Volumes/music/Two/a.flac", scratch);
    CHECK(row != nullptr && row->bgTint == own.tintProposed, "the user's");
}

TEST(volumesWithoutShareLinks) {
    g_context = "volumes";
    Running t;
    t.world.mounts.push_back({"/Volumes/music-1", "//me@nas/music", "smbfs", false});
    t.session.volumesChanged();
    t.world.executor->runAll();
    ViewScratch scratch;
    CHECK(t.session.parts.last->recordFor("/Volumes/music-1/Two/a.flac", scratch) != nullptr, "known before the load ends");
}

TEST(refreshDuringALoad) {
    g_context = "refresh";
    Running t({"/Users/me/NAS"});
    t.session.reload(false, nullptr);
    t.world.executor->runAll();
    t.world.links["/Users/me/NAS"] = "/Volumes/elsewhere";
    t.world.seen.clear();
    t.session.reload(false, nullptr);
    t.world.executor->runAll();
    CHECK_EQ(t.count("publish"), 1, "the link is read at once");
}

TEST(statusChanges) {
    g_context = "status";
    Running t;
    for (const char *cli : {"/opt/other", "/opt/intake"}) {
        t.world.settings.cliPath = cli;
        t.session.settingsChanged();
        t.world.executor->runLane("com.foobar2000.intake.loader");
    }
    CHECK_EQ(t.count("status changed"), 0, "not from the loader's lane");
    t.world.executor->runMain();
    CHECK_EQ(t.count("status changed"), 1, "two changes, one call");
    t.world.settings.cliPath.clear();
    t.session.settingsChanged();
    t.world.executor->runAll();
    CHECK_EQ(t.count("status changed"), 2, "and another later");
}
