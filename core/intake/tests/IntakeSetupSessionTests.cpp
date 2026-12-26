//
//  IntakeSetupSessionTests.cpp
//  foo_jl_intake
//
//  The setup flow in the player: when a sheet opens, the lane's token, what
//  Create writes to the settings and whom it tells, the status bar's entry
//  of a build, the notices about being busy, and quitting.
//

#include "intake/IntakeSetupSession.h"
#include "common/Text.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeSettings.h"
#include "intake/tests/ProcessesFake.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;
using Texts = std::vector<std::string>;

namespace {

Texts g_console;

bool said(const std::string &line) {
    return std::find(g_console.begin(), g_console.end(), "[intake] " + line) != g_console.end();
}

struct Player {
    std::string root;
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<ProcessesFake> processes = std::make_shared<ProcessesFake>(executor);
    std::unique_ptr<jl::SettingsStore> store = jl::makeMemorySettings();
    std::unique_ptr<SetupSession> session;
    Texts events;
    ActivityResult result;
    std::optional<std::size_t> count;
    std::string laneBusy;
    std::uint64_t token = 0;
    int asked = 0, sweeps = 0, renders = 0, closes = 0;
    SetupModel model;
    jl::path::Style style;

    explicit Player(jl::path::Style s) : root(s == kWindows ? "D:\\Music" : "/m"), style(s) {
        g_console.clear();
        setLogBackend([](LogLevel, const char *line) { g_console.push_back(line); });
        setLogLevel(LogLevel::Debug);
        SetupSessionHost host;
        host.setupConfig = [this](CliConfig &config, std::string &) {
            config.cliPath = in("intake");
            config.baseEnvironment = Texts{};
            return true;
        };
        host.acquireLane = [this](LaneHolder holder, std::string &why) -> std::uint64_t {
            why = laneBusy;
            if (!laneBusy.empty()) return 0;
            events.push_back(holder == LaneHolder::Bootstrap ? "lane, build" : "lane, init");
            return ++token;
        };
        host.releaseLane = [this](std::uint64_t t) { events.push_back("free " + std::to_string(t)); };
        host.whyNoBootstrap = [] { return std::string(); };
        host.setHold = [this](bool on) { events.push_back(on ? "hold" : "no hold"); };
        host.settings = store.get();
        host.settingsWritten = [this] { events.push_back("settings"); };
        host.statusChanged = [this] { events.push_back("status: " + session->busyText()); };
        host.activityBegin = [this](const std::string &key, ActivityKind kind) {
            CHECK(kind == ActivityKind::BuildMaps, "the kind");
            events.push_back("begin " + key);
        };
        host.activityEnd = [this](const std::string &key, const ActivityResult &r, std::optional<std::size_t> n) {
            events.push_back("end " + key);
            result = r;
            count = n;
        };
        host.refresh = [this] { events.push_back("refresh"); };
        host.incomeFolders = [] { return Texts{}; };
        host.mounts = [] { return std::vector<MountEntry>{}; };
        session = std::make_unique<SetupSession>(std::move(host));
    }
    ~Player() {
        session.reset();
        executor->runAll();
        setLogBackend(nullptr);
    }

    std::string in(const std::string &name) const { return jl::path::join(root, name, style); }
    std::string setting(const char *key) const { return store->getString(config::storedKey(key), ""); }
    void run() { executor->runAll(); }
    Texts heard() { return std::exchange(events, {}); }

    bool start() {
        return session->start(
            [this] {
                asked++;
                SetupServices s;
                s.executor = executor;
                s.processes = processes;
                s.cli.files = {[](const std::string &) { return false; }, [](const std::string &) { return true; }};
                s.cli.executor = executor;
                s.cli.style = style;
                s.disk.kindOf = [this](const std::string &p) {
                    return p == in("library") || p == in("incoming") ? DiskKind::Folder : DiskKind::Missing;
                };
                s.disk.listTopLevelFolders = [](const std::string &) { return TopLevelListing{true, "", {"A"}}; };
                s.disk.entryExists = [](const std::string &) { return false; };
                s.disk.writeSpecFile = [](const std::string &, const std::string &, const std::string &, std::string &) {
                    return true;
                };
                s.disk.removeSpecFile = [](const std::string &, const std::string &) {};
                s.disk.sweepSpecFiles = [this](const std::string &) { sweeps++; };
                s.pid = 42;
                s.now = [] { return 0.0; };
                return s;
            },
            in("cache"));
    }
    bool open(std::string *why = nullptr) {
        SetupDefaults defaults;
        defaults.rulesDir = in("rules");
        SetupView view;
        view.render = [this](const SetupModel &m) {
            renders++;
            model = m;
        };
        view.close = [this] { closes++; };
        const bool opened = session->open(SetupMode::Full, defaults, std::move(view), why);
        run();
        return opened;
    }
    void answer(const std::string &data) {
        processes->answer(processes->calls.size() - 1, 0, "{\"ok\":true,\"data\":" + data + ",\"errors\":[]}");
        run();
    }
    std::string json(const std::string &name) const {
        return "\"" + jl::text::replaceAll(in(name), "\\", "\\\\") + "\"";
    }
    std::string initData(bool dry) const {
        return "{\"rules_dir\":" + json("rules") + ",\"dry_run\":" + (dry ? "true" : "false") + ",\"files\":[" +
               json("rules") + "],\"found\":[]}";
    }
    // Through the sheet's own events, up to a Create that waits for its answer.
    void create() {
        CHECK(open(), "opens");
        answer("{\"cli\":\"0.6.0\",\"schema\":1,\"engine\":\"0.2.0\",\"commands\":[\"scan\",\"status\",\"version\","
               "\"init\",\"bootstrap\"],\"features\":[\"bootstrap-safe\"]}");
        CHECK(model.page == SetupPage::Income, "no doctor: Income");
        SetupSpec spec;
        spec.income = {{"incoming", in("incoming"), "web"}};
        spec.library = in("library");
        session->setSpec(spec);
        for (int i = 0; i < 3; i++) {
            session->continuePressed();
            run();
        }
        CHECK(model.page == SetupPage::Rules, "Rules");
        answer(initData(true));
        CHECK(canCreate(model), "Create is on");
        heard();
        session->createPressed();
        run();
    }
};

} // anonymous namespace

TEST(starting) {
    g_context = "starting";
    Player p(kPosix);
    std::string why;
    CHECK(!p.open(&why) && why == "Intake is still starting.", "too early");
    p.session->closePressed();
    p.session->settingsChanged();
    CHECK(!p.session->busy() && p.session->busyText().empty(), "nothing yet");
    CHECK(p.start(), "starts");
    p.run();
    CHECK_EQ(p.sweeps, 1, "old spec files go");
    CHECK(!p.start() && p.asked == 1, "once");
    CHECK(p.open() && p.renders > 0, "a sheet");
    CHECK(!p.open(&why) && why == "The setup sheet is already open.", "one at a time");
    p.session->shown(SetupMode::Full);
    p.session->shown(SetupMode::MapsOnly);
    CHECK(said("setup: sheet opened (set up)") && said("setup: sheet opened (build maps)"), "the console");
    p.session->closePressed();
    CHECK_EQ(p.closes, 1, "Cancel");
}

TEST(createAndBuild) {
    for (const auto style : {kPosix, kWindows}) {
        g_context = style == kWindows ? "create, windows" : "create";
        Player p(style);
        p.store->setString(config::storedKey(config::kRulesDir), " old ");
        p.start();
        p.create();
        CHECK(p.heard() == Texts({"lane, init", "status: Writing the rules to " + p.in("rules") + "…"}), "the lane, busy");
        CHECK(p.session->busy(), "busy");
        p.answer(p.initData(false));
        CHECK(p.heard() == Texts({"free 1", "hold", "settings", "status: "}), "free, held, written, told");
        CHECK_EQ(p.setting(config::kRulesDir), p.in("rules"), "the rules folder");
        CHECK_EQ(p.store->getInt(config::storedKey(config::kUseBundledCli), 0), 1, "no CLI path: the bundled one");
        CHECK(said("setup: Rules folder changed from old to " + p.in("rules")), "the old one, trimmed, on the console");

        CHECK(p.model.page == SetupPage::Maps && canBuild(p.model), "Maps");
        p.session->buildPressed();
        p.run();
        CHECK(p.heard() == Texts({"lane, build", "begin setup-build", "status: Building collection maps…"}), "a build");
        p.answer("{\"out\":" + p.json("rules") +
                 ",\"collections\":23,\"artists\":4,\"labels\":9,\"releases\":12,\"unparsed\":0,"
                 "\"read_errors\":0,\"read_error_paths\":[],\"report\":null}");
        CHECK(p.result.succeeded && p.count == std::optional<std::size_t>(23), "the collections, for the status bar");
        const Texts after = p.heard();
        CHECK(std::count(after.begin(), after.end(), "free 2") == 1 && std::count(after.begin(), after.end(), "refresh") == 1 &&
                  std::count(after.begin(), after.end(), "status: ") == 1,
              "free, read again, no longer busy");
    }
}

TEST(theUsersOwnCli) {
    g_context = "own CLI";
    Player p(kPosix);
    p.store->setString(config::storedKey(config::kCliPath), "/m/intake");
    p.start();
    p.create();
    p.answer(p.initData(false));
    CHECK_EQ(p.store->getInt(config::storedKey(config::kUseBundledCli), 0), 0, "the bundled one stays off");
}

TEST(aCliPathOfSpaces) {
    g_context = "blank CLI";
    Player p(kPosix);
    p.store->setString(config::storedKey(config::kCliPath), "  ");
    p.start();
    p.create();
    p.answer(p.initData(false));
    CHECK_EQ(p.store->getInt(config::storedKey(config::kUseBundledCli), 0), 1, "is none: the bundled one");
}

TEST(automaticScan) {
    g_context = "automatic scan";
    for (const int setting : {0, 1}) {
        Player p(kPosix);
        p.store->setInt(config::storedKey(config::kAutoScan), setting);
        p.start();
        p.create();
        CHECK_EQ(p.model.autoScanOn, setting == 1, "what Create promises");
    }
}

TEST(aFailedBuild) {
    g_context = "failed build";
    Player p(kPosix);
    p.start();
    p.create();
    p.answer(p.initData(false));
    p.session->buildPressed();
    p.run();
    // Without a rules folder nothing may go on writing there.
    p.store->setString(config::storedKey(config::kRulesDir), "/other");
    p.session->settingsChanged();
    p.processes->answer(p.processes->calls.size() - 1, 0, "");
    p.run();
    CHECK(!p.result.succeeded && !p.count, "no count");
    CHECK(!p.result.reason.empty() && p.result.detail.starts_with(p.result.reason), "its first sentence and all of it");
    CHECK(p.result.reason.size() < p.result.detail.size() && p.result.reason.back() == '.', "with the full stop");
}

TEST(aBusyLane) {
    g_context = "busy lane";
    Player p(kPosix);
    p.start();
    p.laneBusy = "a scan";
    p.create();
    CHECK(p.model.create.errorLines == Texts{"Intake is busy (a scan). Try again when it ends."}, "the page says so");
    CHECK(!p.session->busy() && p.setting(config::kRulesDir).empty(), "nothing ran");
}

TEST(quitting) {
    g_context = "quitting";
    Player p(kPosix);
    p.start();
    p.create();
    p.heard();
    p.session->shutdown();
    CHECK_EQ(p.closes, 1, "the sheet ends");
    std::string why;
    CHECK(!p.open(&why) && why == "Intake is quitting.", "no other");
    const int renders = p.renders;
    p.session->setRulesDir("/x");
    p.session->setJournalPath("/x");
    p.session->checkAgain();
    p.session->back();
    p.run();
    CHECK(p.renders == renders && p.session->busy(), "its events go nowhere, the init runs on");
    p.answer(p.initData(false));
    CHECK(p.setting(config::kRulesDir).empty(), "but writes no settings");
    const Texts after = p.heard();
    CHECK(after == Texts{"free 1"}, "and frees the lane");
    CHECK(!p.start(), "no second start");
}
