//
//  IntakeSetupControllerTests.cpp
//  foo_jl_intake
//
//  The setup sheet's flow with processes, a disk and a time of the test's
//  own, in both systems' paths: the calls it makes, its spec files, what each
//  delay does, and which results still count. The Mac's IntakeMockSetupTests
//  runs the same flow against the mock CLI.
//

#include "intake/IntakeSetupController.h"
#include "intake/tests/ProcessesFake.h"
#include "intake/tests/Suite.h"

#include <set>

using namespace jl::intake;
using Texts = std::vector<std::string>;

namespace {

const std::string kVersion =
    "{\"cli\":\"0.6.0\",\"schema\":1,\"engine\":\"0.2.0\",\"commands\":[\"scan\",\"status\",\"version\",\"init\","
    "\"doctor\",\"bootstrap\"],\"features\":[\"bootstrap-safe\"]}";

std::string ok(const std::string &data) {
    return "{\"ok\":true,\"data\":" + data + ",\"errors\":[]}";
}

std::string jsonText(const std::string &text) {
    std::string out = "\"";
    for (const char c : text) out += c == '\\' ? "\\\\" : std::string(1, c);
    return out + "\"";
}

struct Setup {
    jl::path::Style style;
    std::string root, library, rules, cache;
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<ProcessesFake> processes = std::make_shared<ProcessesFake>(executor);
    std::shared_ptr<SetupController> c;

    std::set<std::string> folders, entries;
    Texts specs;  // "write <name>", "remove <name>", "sweep"
    std::string specJson, specError;
    double now = 1000;

    SetupSettings settings;
    std::string blocker;
    Texts events;  // lane, hold, settings, build, in order
    Texts infos, errors;
    std::int64_t collections = -2;
    int renders = 0, closes = 0;

    explicit Setup(jl::path::Style s) : style(s) {
        root = style == kWindows ? "D:\\Music" : "/m";
        library = in(root, "library");
        rules = in(root, "rules");
        cache = in(root, "cache");
        folders = {in(root, "income"), library};
        settings.cliPath = in(root, "intake");

        SetupServices services;
        services.executor = executor;
        services.processes = processes;
        services.cli.files = {[](const std::string &) { return false; }, [](const std::string &) { return true; }};
        services.cli.executor = executor;
        services.cli.style = style;
        services.disk.kindOf = [this](const std::string &p) {
            return folders.contains(p) ? DiskKind::Folder : DiskKind::Missing;
        };
        services.disk.listTopLevelFolders = [](const std::string &) { return TopLevelListing{true, "", {"A", "B"}}; };
        services.disk.entryExists = [this](const std::string &p) { return entries.contains(p); };
        services.disk.writeSpecFile = [this](const std::string &dir, const std::string &name, const std::string &json,
                                             std::string &error) {
            CHECK_EQ(dir, cache, "spec files go to the output folder");
            error = specError;
            if (!error.empty()) return false;
            specs.push_back("write " + name);
            specJson = json;
            return true;
        };
        services.disk.removeSpecFile = [this](const std::string &, const std::string &name) {
            specs.push_back("remove " + name);
        };
        services.disk.sweepSpecFiles = [this](const std::string &) { specs.push_back("sweep"); };
        services.pid = 42;
        services.now = [this] { return now; };

        SetupHost host;
        host.setupConfig = [this](CliConfig &config, std::string &) {
            config.cliPath = settings.cliPath;
            config.baseEnvironment = Texts{};
            config.rulesDir = settings.rulesDir;
            return true;
        };
        host.acquireLane = [this](LaneHolder, std::string &) {
            events.push_back("lane");
            return true;
        };
        host.releaseLane = [this] { events.push_back("free"); };
        host.whyNoBootstrap = [this] { return blocker; };
        host.setHold = [this](bool on) { events.push_back(on ? "hold" : "no hold"); };
        host.settings = [this] { return settings; };
        host.applySettings = [this](const SetupPrefsChange &change) {
            events.push_back("settings");
            settings.rulesDir = change.rulesDir;
        };
        host.logInfo = [this](const std::string &line) { infos.push_back(line); };
        host.logError = [this](const std::string &line) { errors.push_back(line); };
        host.buildStarted = [this] { events.push_back("build"); };
        host.buildEnded = [this](bool succeeded, std::int64_t count, const std::string &) {
            events.push_back(succeeded ? "built" : "not built");
            collections = count;
        };
        host.outputDirectory = cache;
        c = SetupController::create(std::move(services), std::move(host));
    }
    ~Setup() {
        c.reset();
        executor->runAll();
    }

    std::string in(const std::string &folder, const std::string &name) const { return jl::path::join(folder, name, style); }
    const SetupModel &m() const { return c->model(); }
    void run() { executor->runAll(); }
    size_t calls() const { return processes->calls.size(); }
    std::string last() const { return calls() == 0 ? "" : processes->word(calls() - 1); }
    void answer(const std::string &data) {
        processes->answer(calls() - 1, 0, ok(data));
        run();
    }
    std::string initData(bool dry) const {
        return "{\"rules_dir\":" + jsonText(rules) + ",\"dry_run\":" + (dry ? "true" : "false") + ",\"files\":[" +
               jsonText(in(rules, "structure.yaml")) + "],\"found\":[]}";
    }
    bool open() {
        SetupDefaults defaults;
        defaults.rulesDir = rules;
        SetupView view;
        view.render = [this](const SetupModel &) { renders++; };
        view.close = [this] { closes++; };
        const bool opened = c->open(SetupMode::Full, defaults, view);
        run();
        return opened;
    }
    // The sheet on the Requirements page, both answers in.
    void toRequirements() {
        CHECK(open() && last() == "version" && m().page == SetupPage::Checking, "asks for the version");
        answer(kVersion);
        CHECK(m().page == SetupPage::Checking && m().cliInfo.cli == "0.6.0" && last() == "doctor",
              "the CLI will do; now the doctor is asked");
        answer("[]");
        CHECK(m().page == SetupPage::Requirements && m().doctorDone && !m().doctorRunning, "both have answered");
    }
    // The sheet on the Rules page, its first dry run asked for.
    void toRules() {
        toRequirements();
        c->continuePressed();
        SetupSpec spec;
        spec.income = {{"dump", in(root, "income"), "web"}};
        spec.library = library;
        c->setSpec(spec);
        for (const SetupPage page : {SetupPage::Library, SetupPage::Journal, SetupPage::Rules}) {
            c->continuePressed();
            CHECK(m().diskChecking, "the disk is asked off the main thread");
            run();
            CHECK(m().page == page && m().diskProblems.empty(), "on the next page");
        }
        run();
        CHECK(last() == "init" && processes->passes(calls() - 1, "--dry-run"), "a dry run");
    }
    void toMaps() {
        toRules();
        answer(initData(true));
        CHECK(m().dryRun.resultOk && canCreate(m()), "Create may be pressed");
        c->createPressed();
        run();
        CHECK(last() == "init" && !processes->passes(calls() - 1, "--dry-run"), "the real init");
        answer(initData(false));
        CHECK(m().page == SetupPage::Maps, "on Maps");
    }
};

void bothStyles(const std::function<void(Setup &)> &test) {
    for (const jl::path::Style style : {kPosix, kWindows}) {
        Setup s(style);
        test(s);
    }
}

} // namespace

TEST(flow) {
    g_context = "flow";
    bothStyles([](Setup &s) {
        s.toMaps();
        CHECK(s.specs == (Texts{"write setupspec-42-1.json", "remove setupspec-42-1.json", "write setupspec-42-2.json",
                                "remove setupspec-42-2.json"}),
              "a spec file for each init, gone when it ended");
        CHECK(s.processes->passes(3, s.in(s.cache, "setupspec-42-2.json")) && s.processes->passes(3, s.rules),
              "init gets the file and the folder in the system's spelling");
        const std::string journal = jsonText(s.in(s.in(s.root, "music.meta"), "intake-journal.ndjson"));
        CHECK(s.specJson.find(journal) != std::string::npos && s.specJson.find(jsonText(s.library)) != std::string::npos,
              "the spec names the library and the journal beside it");
        CHECK(s.events == (Texts{"lane", "free", "hold", "settings"}),
              "the hold comes before the settings");
        CHECK_EQ(s.settings.rulesDir, s.rules, "the rules folder is saved");
        CHECK_EQ(s.m().build.layoutLines.size(), 1, "the library's layout is read");

        s.events.clear();
        s.c->buildPressed();
        s.run();
        CHECK(s.last() == "bootstrap" && s.processes->passes(4, s.library) && s.processes->passes(4, s.rules),
              "the build's tree and folder");
        CHECK(s.m().build.phase == BuildPhase::Running && s.m().build.startedAt == 1000 && s.c->busy(), "it runs since now");
        const int renders = s.renders;
        s.executor->advance(jl::Millis(14999));
        CHECK_EQ(s.renders, renders, "the elapsed time is shown again after 15 s");
        s.executor->advance(jl::Millis(1));
        CHECK_EQ(s.renders, renders + 1, "then");
        s.executor->advance(jl::Millis(15000));
        CHECK_EQ(s.renders, renders + 2, "and every 15 s");
        s.answer("{\"out\":" + jsonText(s.rules) +
                 ",\"collections\":3000000000,\"artists\":2,\"labels\":1,\"releases\":4,\"unparsed\":0,"
                 "\"read_errors\":{\"count\":0,\"paths\":[]},\"report\":null}");
        CHECK(s.m().build.phase == BuildPhase::Finished && !s.c->busy(), "finished");
        CHECK(!s.events.empty() && s.events[0] == "lane" && s.events[1] == "build", "the lane, then the status bar");
        s.c->closePressed();
        CHECK(s.closes == 1 && !s.c->sheetOpen() && !s.c->holdSet(), "closed, the hold released");
    });
}

TEST(dryRuns) {
    g_context = "dry runs";
    bothStyles([](Setup &s) {
        s.toRules();
        const size_t first = s.calls();
        s.processes->budget(first - 1);
        s.run();
        CHECK(s.m().dryRun.slow, "Still checking");
        const std::string other = s.in(s.root, "other");
        s.c->setRulesDir(s.in(s.root, "o"));
        s.executor->advance(jl::Millis(400));
        s.c->setRulesDir(other);
        s.executor->advance(jl::Millis(400));
        CHECK(!s.m().dryRun.pending, "typing goes on: nothing is asked");
        s.executor->advance(jl::Millis(100));
        CHECK(s.m().dryRun.pending && s.calls() == first, "0.5 s after the last edit, behind the one that runs");
        s.answer(s.initData(true));
        s.run();
        CHECK(!canCreate(s.m()) && s.calls() == first + 1 && s.processes->passes(first, other),
              "the old answer doesn't count; the new folder is asked about");
        s.answer(s.initData(true));
        CHECK(canCreate(s.m()), "its answer does");
        s.c->setRulesDir(s.rules);
        s.c->closePressed();
        s.executor->advance(jl::Millis(5000));
        s.run();
        CHECK_EQ(s.calls(), first + 1, "a closed sheet asks nothing more");
    });
}

TEST(checkAgain) {
    g_context = "check again";
    bothStyles([](Setup &s) {
        s.toRules();
        s.answer(s.initData(true));
        const size_t calls = s.calls();
        s.c->setRulesDir(s.in(s.root, "other"));
        s.c->checkAgain();
        s.run();
        CHECK_EQ(s.calls(), calls + 1, "asks at once, not after the delay");
        s.answer(s.initData(true));
        s.executor->advance(jl::Millis(5000));
        s.run();
        CHECK_EQ(s.calls(), calls + 1, "and the edit doesn't ask a second time");
    });
}

TEST(diskProblem) {
    g_context = "disk problem";
    bothStyles([](Setup &s) {
        s.folders.erase(s.in(s.root, "income"));
        s.toRequirements();
        s.c->continuePressed();
        SetupSpec spec;
        spec.income = {{"dump", s.in(s.root, "income"), "web"}};
        spec.library = s.library;
        s.c->setSpec(spec);
        s.c->continuePressed();
        s.run();
        CHECK(s.m().page == SetupPage::Income && s.m().diskProblems.size() == 1 && s.m().diskProblems[0].row == 0 &&
                  s.m().diskProblems[0].text == "Not found, or not a folder.",
              "stays on the page and says why");
        s.folders.insert(s.in(s.root, "income"));
        s.c->continuePressed();
        s.c->setSpec(spec);
        s.run();
        CHECK(s.m().page == SetupPage::Income && !s.m().diskChecking, "an edit drops the check that runs");
    });
}

TEST(specFile) {
    g_context = "spec file";
    bothStyles([](Setup &s) {
        s.specError = "disk full";
        s.toRequirements();
        s.c->continuePressed();
        SetupSpec spec;
        spec.income = {{"dump", s.in(s.root, "income"), "web"}};
        spec.library = s.library;
        s.c->setSpec(spec);
        for (int i = 0; i < 3; i++) {
            s.c->continuePressed();
            s.run();
        }
        s.run();
        CHECK(s.m().page == SetupPage::Rules && s.calls() == 2, "nothing is run without its spec file");
        CHECK(!s.m().dryRun.running && !s.m().dryRun.resultOk && s.m().dryRun.errorLines.size() == 1 &&
                  s.m().dryRun.errorLines[0].find("disk full") != std::string::npos,
              "the page says why");
        s.c->sweepSpecFiles();
        s.run();
        CHECK(s.specs == Texts{"sweep"}, "the files of dead processes");
    });
}

TEST(blockedBuild) {
    g_context = "blocked build";
    bothStyles([](Setup &s) {
        s.blocker = "execute running";
        s.toMaps();
        CHECK_EQ(s.m().build.blocker, "execute running", "blocked");
        const size_t calls = s.calls();
        s.c->buildPressed();
        s.run();
        CHECK_EQ(s.calls(), calls, "no build");
        s.blocker = "mutation running";
        s.executor->advance(jl::Millis(1000));
        CHECK_EQ(s.m().build.blocker, "mutation running", "still blocked, by something else");
        s.executor->advance(jl::Millis(1000));
        s.blocker.clear();
        s.executor->advance(jl::Millis(999));
        CHECK(!canBuild(s.m()), "asked again after a second");
        s.executor->advance(jl::Millis(1));
        CHECK(canBuild(s.m()), "free");
    });
}

TEST(stoppedBuild) {
    g_context = "stopped build";
    bothStyles([](Setup &s) {
        s.toMaps();
        s.c->buildPressed();
        s.run();
        s.c->settingsChanged();
        CHECK_EQ(s.processes->cancels, 0, "the same settings");
        s.settings.rulesDir = s.in(s.root, "elsewhere");
        s.c->settingsChanged();
        s.c->settingsChanged();
        CHECK_EQ(s.processes->cancels, 1, "another rules folder stops it, once");
        s.entries = {s.in(s.rules, "genre-map.yaml")};
        ProcessResult stopped;
        stopped.end = ProcessEnd::Signaled;
        stopped.termSignal = 15;
        stopped.cancelled = true;
        s.processes->end(s.calls() - 1, stopped);
        s.run();
        EnvelopeResult cancelled;
        cancelled.outcome = CliOutcome::Cancelled;
        CHECK_EQ(s.m().build.result.text,
                 bootstrapResultText(cancelled, s.rules, BuildStop::RulesChanged, MapsAfterStop::GenreOnly).text,
                 "what is in the folder now");
    });
}

TEST(lateInit) {
    g_context = "late init";
    for (const bool changed : {false, true}) {
        Setup s(kPosix);
        s.toRules();
        s.answer(s.initData(true));
        s.c->createPressed();
        s.run();
        s.c->closePressed();
        CHECK(s.c->sheetOpen(), "it can't be closed while init runs");
        s.processes->budget(s.calls() - 1);
        s.run();
        s.c->closePressed();
        CHECK(!s.c->sheetOpen() && s.c->busy(), "after the report it can");
        if (changed) s.settings.useBundledCli = true;
        s.answer(s.initData(false));
        CHECK(!s.c->busy() && s.settings.rulesDir == (changed ? "" : s.rules), "applied only to unchanged settings");
    }
}

TEST(quit) {
    g_context = "quit";
    Setup s(kPosix);
    s.toMaps();
    s.c->buildPressed();
    s.run();
    s.c->shutdown();
    CHECK(s.processes->closes == 1 && !s.c->sheetOpen() && !s.c->holdSet() && s.closes == 1, "everything ends");
    std::string why;
    CHECK(!s.c->open(SetupMode::Full, SetupDefaults(), SetupView(), &why) && !why.empty(), "no sheet after it");
}
