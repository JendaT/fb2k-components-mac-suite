//
//  IntakeMockSetupTests.mm
//  foo_jl_intake_mac
//
//  The first-run setup (doc 04 "Setup") against Tests/mock-cli/intake-mock,
//  scenarios `setup` and `setup-old`: the E_NO_RULES members through
//  status, income and scan into the Rules card; init (dry run, real, a
//  second run, the reply words, the spec copy); and the setup flow
//  (IntakeSetupController) with a host and a view of its own, no window:
//  Checking, Requirements with each doctor reply, the pages, the disk
//  check, dry runs and their freshness, Create with its order (the hold
//  before the settings), a late init with and without changed settings,
//  every bootstrap reply, a build stopped by turning Intake off and by a
//  new rules folder, a blocked build, quit. Timings are shortened (the
//  init report at 0.5 s instead of 10 s). Each case gets a fresh mock state
//  and temp folders only.
//
//  Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//
// TEST_DEPS: src/Core/IntakeSetupController.mm src/Core/IntakeSetupModel.mm src/Core/IntakeSetupSpec.mm
// TEST_DEPS: src/Core/IntakeSetupState.mm src/Core/IntakeDoctor.mm src/Core/IntakeVersionGate.mm
// TEST_DEPS: src/Core/IntakeCommandArgs.mm src/Core/IntakeEnvelope.mm src/Core/IntakeErrorMap.mm
// TEST_DEPS: src/Core/IntakeProcess.mm src/Core/IntakePath.mm
// TEST_DEPS: src/Core/IntakeCapabilities.mm src/Core/IntakeSettingsParse.mm src/Core/IntakeCliChoice.mm
// TEST_DEPS: src/Core/IntakeCliRunner.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeCliRunner.h"
#include "../src/Core/IntakeSetupController.h"
#include "../src/Core/IntakeSetupState.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <sys/stat.h>

#include <functional>
#include <memory>
#include <string>
#include <vector>

using namespace intake;

namespace {

std::string g_noBun;

bool spinUntil(const std::function<bool()> &condition, double timeout) {
    const auto start = mock::Clock::now();
    while (!condition()) {
        if (mock::secondsSince(start) > timeout) return false;
        @autoreleasepool {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                     beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        }
    }
    return true;
}

void spinFor(double seconds) {
    spinUntil([] { return false; }, seconds);
}

bool contains(const std::string &text, const std::string &part) {
    return text.find(part) != std::string::npos;
}

bool anyContains(const std::vector<std::string> &lines, const std::string &part) {
    for (const std::string &line : lines) {
        if (contains(line, part)) return true;
    }
    return false;
}

CliConfig mockConfig(const std::string &state, const std::string &rulesDir = std::string(),
                     CliSource source = CliSource::Override) {
    CliConfig config;
    config.cliPath = mock::mockPath();
    config.cliSource = source;
    config.bunSearchDirs = {g_noBun};
    config.baseEnvironment = mock::mockEnv(state);
    config.rulesDir = rulesDir;
    return config;
}

// One call through a runner of its own, waited for on the main queue.
CliResult runOnce(const CliConfig &config, const CliRequest &request, const std::string &outputDirectory = "") {
    static ProcessRunner runner;
    auto result = std::make_shared<CliResult>();
    auto done = std::make_shared<bool>(false);
    CliRunOptions options;
    options.outputDirectory = outputDirectory;
    std::string refusal;
    const bool started = startCliCommand(
        runner, config, request, options, dispatch_get_main_queue(), [](CliBudgetEvent) {},
        [result, done](CliResult &&r) {
            *result = std::move(r);
            *done = true;
        },
        &refusal);
    if (!started) {
        printf("  (refused: %s)\n", refusal.c_str());
        return *result;
    }
    spinUntil([&] { return *done; }, 20);
    return *result;
}

CliRequest req(CliCommand command) {
    CliRequest r;
    r.command = command;
    return r;
}

CliVersionInfo versionOf(const std::string &state) {
    CliResult r = runOnce(mockConfig(state), req(CliCommand::Version));
    return parseCliVersionInfo(r.envelope.data);
}

// LoaderStatus::rulesError as the loader takes it (firstRulesError, which
// IntakeLoadPolicyTests covers; its module needs the whole loader to link).
std::optional<CliError> rulesErrorOf(const std::vector<CliError> &errors) {
    for (const CliError &e : errors) {
        if (e.code == "E_NO_RULES" || e.code == "E_BAD_RULES") return e;
    }
    return std::nullopt;
}

std::vector<std::string> specFilesIn(const std::string &dir) {
    std::vector<std::string> out;
    for (const std::string &name : mock::listDir(dir)) {
        if (isSetupSpecFileName(name)) out.push_back(name);
    }
    return out;
}

// --- the flow's host and view ---

struct Host {
    std::string state;
    std::string out;
    CliSource source = CliSource::Override;
    bool configFails = false;
    SetupSettings settings;
    std::string laneBusy;  // non-empty: acquireLane refuses with it
    LaneHolder holder = LaneHolder::None;
    int acquires = 0;
    int releases = 0;
    BootstrapLaneInput laneInput;  // what whyNoBootstrap sees
    bool hold = false;
    std::vector<std::string> events;  // "hold on", "hold off", "settings"
    std::vector<SetupPrefsChange> applied;
    std::vector<std::string> infos;
    std::vector<std::string> errors;
    int buildStarts = 0;
    int buildEnds = 0;
    bool lastBuildOk = false;
    long long lastCollections = -2;
    int refreshes = 0;
    int busyChanges = 0;
    std::vector<std::string> incomeFolders;
    bool autoScan = true;
};

SetupHost makeHost(const std::shared_ptr<Host> &h) {
    SetupHost host;
    host.setupConfig = [h](CliConfig &config, std::string &why) {
        if (h->configFails) {
            why = "The bundled CLI is missing from this copy of Intake: reinstall it.";
            return false;
        }
        config = mockConfig(h->state, h->settings.rulesDir, h->source);
        return true;
    };
    host.acquireLane = [h](LaneHolder holder, std::string &why) {
        if (!h->laneBusy.empty()) {
            why = h->laneBusy;
            return false;
        }
        if (h->holder != LaneHolder::None) {
            why = laneHolderText(h->holder);
            return false;
        }
        h->acquires++;
        h->holder = holder;
        return true;
    };
    host.releaseLane = [h] {
        h->releases++;
        h->holder = LaneHolder::None;
    };
    host.whyNoBootstrap = [h] {
        BootstrapLaneInput in = h->laneInput;
        if (in.holder == LaneHolder::None) in.holder = h->holder;
        return bootstrapBlocker(in);
    };
    host.setHold = [h](bool on) {
        h->hold = on;
        h->events.push_back(on ? "hold on" : "hold off");
    };
    host.settings = [h] { return h->settings; };
    host.applySettings = [h](const SetupPrefsChange &change) {
        h->events.push_back("settings");
        h->applied.push_back(change);
        h->settings.rulesDir = change.rulesDir;
        if (change.turnOnBundled) h->settings.useBundledCli = true;
    };
    host.logInfo = [h](const std::string &line) { h->infos.push_back(line); };
    host.logError = [h](const std::string &line) { h->errors.push_back(line); };
    host.buildStarted = [h] { h->buildStarts++; };
    host.buildEnded = [h](bool ok, long long collections, const std::string &) {
        h->buildEnds++;
        h->lastBuildOk = ok;
        h->lastCollections = collections;
    };
    host.refresh = [h] { h->refreshes++; };
    host.incomeFolders = [h] { return h->incomeFolders; };
    host.autoScanOn = [h] { return h->autoScan; };
    host.mounts = [] { return std::vector<MountEntry>(); };
    host.busyChanged = [h] { h->busyChanges++; };
    host.outputDirectory = h->out;
    return host;
}

struct View {
    int renders = 0;
    int closes = 0;
    SetupModel last;
};

SetupView makeView(const std::shared_ptr<View> &v) {
    SetupView view;
    view.render = [v](const SetupModel &m) {
        v->renders++;
        v->last = m;
    };
    view.close = [v] { v->closes++; };
    return view;
}

SetupTiming testTiming() {
    SetupTiming t;
    t.read.budgetSeconds = 8;
    t.read.termGraceSeconds = 0.5;
    t.read.killGraceSeconds = 0.5;
    t.init.budgetSeconds = 0.5;  // the 10 s report, shortened
    t.init.hardCapSeconds = 60;
    t.build.budgetSeconds = 30;
    t.build.hardCapSeconds = 30;
    t.build.termGraceSeconds = 1;
    t.build.killGraceSeconds = 0.5;
    t.dryRunDebounceSeconds = 0.05;
    t.blockedRecheckSeconds = 0.1;
    return t;
}

struct Fixture {
    std::shared_ptr<Host> host = std::make_shared<Host>();
    std::shared_ptr<View> view = std::make_shared<View>();
    std::shared_ptr<SetupController> c;
    std::string income;
    std::string library;
    std::string rules;

    explicit Fixture(const std::string &scenario = "setup") {
        host->state = mock::setupState(scenario);
        host->out = mock::newDir("cache");
        host->settings.cliPath = "/Users/x/bin/intake";  // the user's own CLI: Create leaves use_bundled_cli
        income = host->state + "/root/income/dump";
        library = host->state + "/root/library";
        rules = host->state + "/rules";
        c = SetupController::create(makeHost(host), testTiming());
    }
    const SetupModel &m() const { return c->model(); }

    SetupSpec spec() const {
        SetupSpec s;
        s.income = {{"dump", income, "web"}};
        s.library = library;
        return s;
    }

    bool openFull() {
        SetupDefaults d;
        d.rulesDir = rules;
        return c->open(SetupMode::Full, d, makeView(view));
    }

    // Opens the sheet and walks to the Rules page with an Ok dry run.
    bool toRules() {
        if (!openFull()) return false;
        if (!spinUntil([&] { return m().page == SetupPage::Requirements && m().doctorDone; }, 15)) return false;
        c->continuePressed();
        if (m().page != SetupPage::Income) return false;
        c->setSpec(spec());
        for (SetupPage page : {SetupPage::Library, SetupPage::Journal, SetupPage::Rules}) {
            c->continuePressed();
            if (!spinUntil([&] { return m().page == page; }, 10)) return false;
        }
        return spinUntil([&] { return !m().dryRun.running && !m().dryRun.resultKey.empty(); }, 15);
    }
};

const DoctorFinding *finding(const std::vector<DoctorFinding> &findings, const std::string &key) {
    for (const DoctorFinding &f : findings) {
        if (f.key == key) return &f;
    }
    return nullptr;
}

} // anonymous namespace

// 1. E_NO_RULES members through status (and income, scan) into the card.
static void testNoRulesMembers() {
    g_context = "no-rules-members";
    const std::string state = mock::setupState("setup");
    const CliVersionInfo info = versionOf(state);
    CHECK(cliSupportsCommand(info, CliCommand::Init) && cliSupportsCommand(info, CliCommand::Doctor) &&
              cliSupportsCommand(info, CliCommand::Bootstrap),
          "setup: init, doctor and a safe bootstrap");
    auto card = [&](const std::string &rulesDir, CliCommand command = CliCommand::Status) {
        CliResult r = runOnce(mockConfig(state, rulesDir), req(command));
        RulesCardInput in;
        in.loaderState = LoaderState::Inert;
        in.cliInfo = info;
        in.cliPath = mock::mockPath();
        in.rulesError = rulesErrorOf(r.envelope.errors);
        in.savedRulesDir = rulesDir;
        in.home = "/Users/x";
        return rulesCardState(in);
    };
    RulesCardState s = card("");
    CHECK(s.kind == RulesCardKind::NoRulesYet && s.setUpFolder == "/Users/x/.config/intake/rules",
          "no INTAKE_RULES_DIR: no rules yet");
    s = card(state + "/missing");
    CHECK(s.kind == RulesCardKind::FolderNotFound && s.text == "Rules folder not found: " + state + "/missing",
          "a missing folder");
    mkdir((state + "/empty").c_str(), 0700);
    s = card(state + "/empty");
    CHECK(s.kind == RulesCardKind::FolderEmpty && s.setUpFolder == state + "/empty", "an empty folder");
    mkdir((state + "/r-income").c_str(), 0700);
    mock::writeFile(state + "/r-income/income.yaml", "");
    mock::writeFile(state + "/r-income/structure.yaml", "x: 1\n");
    s = card(state + "/r-income");
    CHECK(s.kind == RulesCardKind::NoIncome && s.revealPath == state + "/r-income/income.yaml",
          "an empty income.yaml");
    mkdir((state + "/r-structure").c_str(), 0700);
    mock::writeFile(state + "/r-structure/structure.yaml", "x: 1\n");
    s = card(state + "/r-structure");
    CHECK(s.kind == RulesCardKind::Incomplete && s.revealPath == state + "/r-structure", "structure.yaml only");
    mkdir((state + "/r-maps").c_str(), 0700);
    mock::writeFile(state + "/r-maps/genre-map.yaml", "x: 1\n");
    s = card(state + "/r-maps");
    CHECK(s.kind == RulesCardKind::MapsWithoutRules && s.button == RulesCardButton::SetUp, "maps only");
    CHECK(card(state + "/r-maps", CliCommand::Income).kind == RulesCardKind::MapsWithoutRules, "income too");
    CliResult scan = runOnce(mockConfig(state, state + "/empty"), [&] {
        CliRequest r = req(CliCommand::Scan);
        r.income = "dump";
        r.incomePath = state + "/root/income/dump";
        return r;
    }(), mock::newDir("scan-out"));
    CHECK(scan.envelope.outcome == CliOutcome::Failed && !scan.envelope.errors.empty() &&
              scan.envelope.errors[0].noRules && scan.envelope.errors[0].noRules->pathExists,
          "scan too");
    mock::writeFile(state + "/r-income/income.yaml", "income: []\n");
    CliResult good = runOnce(mockConfig(state, state + "/r-income"), req(CliCommand::Status));
    CHECK(good.envelope.outcome == CliOutcome::Ok && !rulesErrorOf(good.envelope.errors),
          "a non-empty income.yaml: the normal reply");
}

// 2. init through the runner: the dry run, a real run, a second run.
static void testInitDirect() {
    g_context = "init-direct";
    const std::string state = mock::setupState("setup");
    const std::string out = mock::newDir("cache");
    SetupSpec spec;
    spec.income = {{"dump", state + "/root/income/dump", "web"}};
    spec.library = state + "/root/library";
    spec.journalPath = defaultJournalPath(spec.library);
    const std::string json = setupSpecJson(spec);
    auto request = [&](uint64_t serial, bool dryRun) {
        std::string error;
        const std::string name = setupSpecFileName(getpid(), serial);
        CHECK(writeSetupSpecFile(out, name, json, error), "spec file written");
        CliRequest r = req(CliCommand::Init);
        r.targetRulesDir = state + "/rules";
        r.specFile = out + "/" + name;
        r.specDirectory = out;
        r.dryRun = dryRun;
        return r;
    };
    CliResult r = runOnce(mockConfig(state), request(1, true), out);
    InitData data;
    std::string why;
    CHECK(r.envelope.outcome == CliOutcome::Ok && parseInitData(r.envelope.data, data, why), "dry run Ok");
    CHECK(data.dryRun && data.files.size() == 3 && data.files[0] == state + "/rules/structure.yaml" &&
              data.files[2] == state + "/rules/income.yaml" && data.found.empty(),
          "three files, nothing found");
    CHECK(dryRunOkText(data, state + "/rules") ==
              "Intake will write structure.yaml, styles.yaml, income.yaml in " + state + "/rules.",
          "the Ok line");
    CHECK(!mock::fileExists(state + "/rules"), "a dry run writes nothing");
    CHECK(mock::readFile(state + "/init-spec.1.json") == json, "the spec the CLI read is the bytes written");
    CHECK(contains(mock::lastLine(mock::callsLog(state)), "init\t--rules-dir\t" + state + "/rules\t--spec\t"),
          "init argv");
    CHECK(!contains(mock::callsLog(state), "--force"), "no --force");

    r = runOnce(mockConfig(state), request(2, false), out);
    CHECK(r.envelope.outcome == CliOutcome::Ok && mock::fileExists(state + "/rules/income.yaml") &&
              mock::fileExists(state + "/rules/structure.yaml") && mock::fileExists(state + "/rules/styles.yaml"),
          "a real run writes the three files");
    r = runOnce(mockConfig(state), request(3, false), out);
    int exists = 0;
    for (const CliError &e : r.envelope.errors) exists += e.code == "E_EXISTS";
    CHECK(r.envelope.outcome == CliOutcome::Failed && exists == 3, "a second run: E_EXISTS for each file");
    CHECK(initErrorTexts(r.envelope, state + "/rules").size() == 1, "one line for the three");
}

// 3., 10. The flow: Checking, Requirements, pages, dry runs, Create, Maps.
static void testFullFlow() {
    g_context = "full-flow";
    Fixture f;
    f.host->settings.rulesDir = f.host->state + "/old-rules";
    CHECK(f.openFull(), "opened");
    CHECK(!f.c->open(SetupMode::Full, SetupDefaults(), makeView(f.view)), "one sheet at a time");
    CHECK(spinUntil([&] { return f.m().page == SetupPage::Requirements; }, 15), "Checking -> Requirements");
    CHECK(f.m().doctorDone && f.m().doctorError.empty() && doctorProblems(f.m().findings).empty() &&
              doctorSummaryLine(f.m().findings) == "All found.",
          "all found");
    CHECK(f.m().overrideCli && f.m().cliInfo.cli == "0.6.0", "the CLI's version");
    CHECK_EQ(setupStepNumber(f.m()), 1, "step 1");
    CHECK_EQ(setupSteps(f.m()).size(), 6, "of 6");
    f.c->continuePressed();
    CHECK(f.m().page == SetupPage::Income && !canContinue(f.m()), "Income, no folder yet");

    g_context = "full-flow-disk";
    SetupSpec spec = f.spec();
    spec.income[0].path = f.host->state + "/root/income/missing";
    f.c->setSpec(spec);
    CHECK(canContinue(f.m()), "lexically fine");
    f.c->continuePressed();
    CHECK(spinUntil([&] { return !f.m().diskChecking; }, 10), "the disk check ends");
    CHECK(f.m().page == SetupPage::Income && f.m().diskProblems.size() == 1 &&
              setupProblemLine(f.m().diskProblems[0]) == "Row 1: Not found, or not a folder.",
          "a missing income folder stays on the page");
    f.c->setSpec(f.spec());
    CHECK(f.m().diskProblems.empty(), "an edit clears the disk problems");
    CHECK(f.m().spec.journalPath == defaultJournalPath(f.library), "the journal follows the library");
    f.c->continuePressed();
    CHECK(spinUntil([&] { return f.m().page == SetupPage::Library; }, 10), "Library");
    CHECK(f.m().page == SetupPage::Library && previousPage(f.m()) == std::optional<SetupPage>(SetupPage::Income),
          "Back goes to Income");
    f.c->continuePressed();
    CHECK(spinUntil([&] { return f.m().page == SetupPage::Journal; }, 10), "Journal");
    f.c->setJournalPath(f.host->state + "/root/library");
    f.c->continuePressed();
    CHECK(spinUntil([&] { return !f.m().diskChecking; }, 10) && f.m().page == SetupPage::Journal &&
              f.m().diskProblems.size() == 1 && f.m().diskProblems[0].text == "This is a folder; the journal is a file.",
          "a journal that is a folder");
    f.c->setJournalPath(f.host->state + "/root/music.meta/intake-journal.ndjson");
    SetupSpec edited = f.m().spec;
    edited.library = f.library + "/";
    f.c->setSpec(edited);
    CHECK(f.m().spec.journalPath == f.host->state + "/root/music.meta/intake-journal.ndjson",
          "an edited journal no longer follows the library");
    f.c->continuePressed();
    CHECK(spinUntil([&] { return f.m().page == SetupPage::Rules; }, 10), "Rules");

    g_context = "full-flow-dry-run";
    CHECK(spinUntil([&] { return !f.m().dryRun.running && f.m().dryRun.resultOk; }, 15), "the dry run on entering");
    CHECK(canCreate(f.m()), "Create enabled");
    CHECK(dryRunOkText(f.m().dryRun.result, f.m().rulesDir) ==
              "Intake will write structure.yaml, styles.yaml, income.yaml in " + f.rules + ".",
          "the dry-run line");
    f.c->setRulesDir(f.rules + "2");
    CHECK(!canCreate(f.m()), "an edit disables Create at once");
    CHECK(spinUntil([&] { return !f.m().dryRun.running && f.m().dryRun.resultKey == dryRunKey(f.m().spec, f.rules + "2"); },
                    15),
          "a dry run 0.05 s after the edit");
    CHECK(canCreate(f.m()), "and Create again");
    f.c->setRulesDir(f.rules);
    CHECK(spinUntil([&] { return canCreate(f.m()); }, 15), "back to the first folder");
    CHECK(specFilesIn(f.host->out).empty(), "no spec file left by the dry runs");

    g_context = "full-flow-create";
    f.c->createPressed();
    CHECK(spinUntil([&] { return f.m().page == SetupPage::Maps; }, 15), "Create -> Maps");
    CHECK(f.m().create.phase == CreatePhase::Done && f.m().create.folder == f.rules, "created");
    CHECK(mock::fileExists(f.rules + "/income.yaml"), "rules written");
    CHECK(f.host->events.size() >= 2 && f.host->events[0] == "hold on" && f.host->events[1] == "settings",
          "the hold before the settings change");
    CHECK(f.host->settings.rulesDir == f.rules && !f.host->settings.useBundledCli && f.host->applied.size() == 1 &&
              !f.host->applied[0].turnOnBundled,
          "rules_dir set; use_bundled_cli left alone with the user's own CLI");
    CHECK(anyContains(f.host->infos, "setup: Rules folder changed from " + f.host->state + "/old-rules to " + f.rules),
          "the old rules folder logged");
    CHECK(anyContains(f.host->infos, "setup: rules written to " + f.rules + " (3 files)"), "the written line");
    CHECK(f.host->acquires == 1 && f.host->releases == 1 && f.host->holder == LaneHolder::None,
          "the lane only for the real init, released");
    CHECK(specFilesIn(f.host->out).empty(), "no spec file left");
    CHECK(f.c->lastSpec().library == f.library, "the last spec of this session");
    CHECK(!f.c->busy(), "not busy");

    g_context = "full-flow-build";
    CHECK(spinUntil([&] { return !f.m().build.layoutReading; }, 10) && f.m().build.layoutLines.size() == 1 &&
              contains(f.m().build.layoutLines[0], f.library + ": "),
          "the layout block");
    CHECK(canBuild(f.m()), "Build");
    f.c->buildPressed();
    CHECK(f.m().build.phase == BuildPhase::Running && f.c->busy() && f.c->busyText() == "Building collection maps…",
          "building");
    CHECK(spinUntil([&] { return f.m().build.phase == BuildPhase::Finished; }, 15), "built");
    CHECK(f.m().build.result.ok && f.m().build.result.buttons == MapsButtons::Done &&
              f.m().build.result.text == "Maps built: 23 collections, 410 artists, 95 labels, from 1200 releases. "
                                         "Name variants: " +
                                             f.rules + "/docs/naming-variants-report.md",
          "the Ok text");
    CHECK(contains(mock::lastLine(mock::callsLog(f.host->state)),
                   "bootstrap\t--tree\t" + f.library + "\t--out\t" + f.rules + "\t--json"),
          "bootstrap argv: the cleaned library, the rules folder");
    CHECK(f.host->buildStarts == 1 && f.host->buildEnds == 1 && f.host->lastBuildOk && f.host->lastCollections == 23,
          "the status bar");
    CHECK(f.host->refreshes == 1 && anyContains(f.host->infos, "setup: collection maps built in " + f.rules),
          "refreshed and logged");
    CHECK(f.host->hold, "the hold stays while the sheet is open");
    f.c->closePressed();
    CHECK(!f.c->sheetOpen() && f.view->closes == 1 && !f.host->hold && f.host->events.back() == "hold off",
          "Done closes the sheet and ends the hold");
}

// 3. init's reply words and E_EXISTS on page 5; Create's E_IO.
static void testInitReplies() {
    g_context = "init-volume";
    Fixture f;
    mock::writeFile(f.host->state + "/init.reply", "volume\n");
    CHECK(f.toRules(), "on Rules");
    CHECK(!f.m().dryRun.resultOk &&
              f.m().dryRun.errorLines ==
                  std::vector<std::string>({"The volume music is not mounted. Mount it, then click Check Again."}),
          "volume");
    CHECK(!canCreate(f.m()), "no Create");

    g_context = "init-bad-spec";
    mock::writeFile(f.host->state + "/init.reply", "bad-spec\n");
    f.c->checkAgain();
    CHECK(spinUntil([&] { return !f.m().dryRun.running; }, 15), "checked again");
    CHECK(f.m().dryRun.errorLines ==
              std::vector<std::string>({"income[0].path: not an existing folder: " + f.income,
                                        "Change them here or go Back."}),
          "bad-spec");

    g_context = "init-exists";
    unlink((f.host->state + "/init.reply").c_str());
    mkdir(f.rules.c_str(), 0700);
    mock::writeFile(f.rules + "/structure.yaml", "x: 1\n");
    f.c->checkAgain();
    CHECK(spinUntil([&] { return !f.m().dryRun.running; }, 15), "checked again");
    CHECK(f.m().dryRun.errorLines.size() == 1 &&
              f.m().dryRun.errorLines[0] == "Rules already exist in " + f.rules +
                                                ": structure.yaml. Intake never overwrites rules. Choose another "
                                                "folder, or click Cancel and choose this folder under Rules folder.",
          "E_EXISTS");

    g_context = "init-io";
    unlink((f.rules + "/structure.yaml").c_str());
    mock::writeFile(f.host->state + "/init.reply", "io\n");
    f.c->checkAgain();
    CHECK(spinUntil([&] { return !f.m().dryRun.running && canCreate(f.m()); }, 15), "io: the dry run is Ok");
    f.c->createPressed();
    CHECK(spinUntil([&] { return f.m().create.phase == CreatePhase::Failed; }, 15), "Create failed");
    CHECK(f.m().create.errorLines ==
              std::vector<std::string>({"Could not write structure.yaml: cannot write structure.yaml: permission "
                                        "denied. No rules file was written. Check that you can write to " +
                                        f.rules + "."}),
          "the E_IO line");
    CHECK(!canCreate(f.m()) && f.m().page == SetupPage::Rules, "the page stays; Create waits for a dry run");
    CHECK(f.host->applied.empty() && f.host->events.empty(), "no settings, no hold");
    CHECK(f.host->acquires == 1 && f.host->releases == 1, "the lane released");
    unlink((f.host->state + "/init.reply").c_str());
    f.c->checkAgain();
    CHECK(spinUntil([&] { return canCreate(f.m()); }, 15), "Create again after the next Ok dry run");

    g_context = "init-lane-busy";
    f.host->laneBusy = "a background scan";
    f.c->createPressed();
    CHECK(f.m().create.phase == CreatePhase::Idle &&
              f.m().create.errorLines ==
                  std::vector<std::string>({"Intake is busy (a background scan). Try again when it ends."}) &&
              canCreate(f.m()),
          "a busy lane: the line, Create enabled again");
    f.c->closePressed();
    CHECK(specFilesIn(f.host->out).empty(), "no spec file left");
}

// 4. A slow dry run is reported, not killed; 6. late init.
static void testSlowInit() {
    g_context = "slow-dry-run";
    Fixture f;
    CHECK(f.toRules(), "on Rules");
    mock::setMode(f.host->state, "init", "slow 1.5");
    f.c->checkAgain();
    CHECK(spinUntil([&] { return f.m().dryRun.slow; }, 10), "Still checking… after the report");
    CHECK(f.m().dryRun.running, "still running");
    CHECK(spinUntil([&] { return !f.m().dryRun.running; }, 15) && f.m().dryRun.resultOk,
          "answers, not killed");

    g_context = "dry-run-one-at-a-time";
    mock::setMode(f.host->state, "init", "slow 1");
    const size_t before = mock::callsLog(f.host->state).size();
    f.c->checkAgain();
    CHECK(f.m().dryRun.running, "one runs");
    f.c->checkAgain();
    f.c->checkAgain();
    CHECK(f.m().dryRun.pending, "the newest waits");
    CHECK(spinUntil([&] { return !f.m().dryRun.running && !f.m().dryRun.pending; }, 20), "both ended");
    std::string log = mock::callsLog(f.host->state).substr(before);
    size_t inits = 0;
    for (size_t p = log.find("init\t"); p != std::string::npos; p = log.find("init\t", p + 1)) inits++;
    CHECK_EQ(inits, 2, "the running one, then one call for the two that waited");

    g_context = "late-init-applies";
    mock::setMode(f.host->state, "init", "slow 2");
    CHECK(canCreate(f.m()), "Create");
    f.c->createPressed();
    f.c->closePressed();
    CHECK(f.c->sheetOpen(), "no Close while init runs before its report");
    CHECK(spinUntil([&] { return f.m().create.phase == CreatePhase::Reported; }, 10), "reported");
    f.c->closePressed();
    CHECK(!f.c->sheetOpen() && f.c->busy() && f.c->busyText() == "Writing the rules to " + f.rules + "…",
          "closed; card 2 shows row 2");
    std::string why;
    CHECK(!f.c->open(SetupMode::Full, SetupDefaults(), makeView(f.view), &why) && why == f.c->busyText(),
          "Set Up refused while it runs");
    CHECK(spinUntil([&] { return !f.c->busy(); }, 15), "init ends");
    CHECK(f.host->settings.rulesDir == f.rules && f.host->applied.size() == 1,
          "settings unchanged since Create: applied");
    CHECK(std::find(f.host->events.begin(), f.host->events.end(), "hold on") == f.host->events.end(),
          "no hold for a late init");
    CHECK(anyContains(f.host->infos, "setup: rules written to " + f.rules + " (3 files)"), "logged");

    g_context = "late-init-left";
    Fixture g;
    CHECK(g.toRules(), "on Rules");
    mock::setMode(g.host->state, "init", "slow 2");
    g.c->createPressed();
    CHECK(spinUntil([&] { return g.m().create.phase == CreatePhase::Reported; }, 10), "reported");
    g.c->closePressed();
    g.host->settings.rulesDir = "/Users/x/other-rules";
    CHECK(spinUntil([&] { return !g.c->busy(); }, 15), "init ends");
    CHECK(g.host->applied.empty() && g.host->settings.rulesDir == "/Users/x/other-rules", "nothing changed");
    CHECK(anyContains(g.host->infos, "setup: rules written to " + g.rules + "; settings left as they are"),
          "the log line");
    CHECK(specFilesIn(g.host->out).empty(), "no spec file left");
}

// 7., 8. Bootstrap replies in maps-only mode; stops by settings.
static void testBuilds() {
    auto mapsOnly = [](Fixture &f) {
        mkdir(f.rules.c_str(), 0700);
        f.host->settings.rulesDir = f.rules;
        f.host->incomeFolders = {f.income};
        CHECK(f.c->open(SetupMode::MapsOnly, SetupDefaults(), makeView(f.view)), "maps-only opened");
        CHECK(spinUntil([&] { return f.m().page == SetupPage::Library; }, 15), "Checking -> Library");
        SetupSpec s;
        s.library = f.library;
        f.c->setSpec(s);
        f.c->continuePressed();
        return spinUntil([&] { return f.m().page == SetupPage::Maps; }, 10);
    };

    g_context = "maps-only-checks";
    {
        Fixture f;
        mkdir(f.rules.c_str(), 0700);
        f.host->settings.rulesDir = f.rules;
        f.host->incomeFolders = {f.income};
        CHECK(f.c->open(SetupMode::MapsOnly, SetupDefaults(), makeView(f.view)), "opened");
        CHECK(spinUntil([&] { return f.m().page == SetupPage::Library; }, 15), "Library (no doctor)");
        CHECK(f.m().findings.empty() && !f.m().doctorDone, "maps-only runs no doctor");
        SetupSpec s;
        s.library = f.host->state + "/root";
        f.c->setSpec(s);
        CHECK(!canContinue(f.m()) && pageProblems(f.m())[0].text == kSetupTreeIncomeText,
              "a library folder holding an income folder");
        f.c->closePressed();
    }

    // A saved Rules folder typed with a trailing "/" or "." still gives
    // bootstrap a clean --out.
    g_context = "maps-only-saved-folder";
    {
        Fixture f;
        mkdir(f.rules.c_str(), 0700);
        f.host->settings.rulesDir = f.rules + "/./";
        f.host->incomeFolders = {f.income};
        CHECK(f.c->open(SetupMode::MapsOnly, SetupDefaults(), makeView(f.view)), "opened");
        CHECK(f.m().savedRulesDir == f.rules, "the saved folder cleaned lexically");
        CHECK(buildOut(f.m()) == f.rules, "bootstrap's --out");
        CHECK(spinUntil([&] { return f.m().page == SetupPage::Library; }, 15), "Checking -> Library");
        f.c->closePressed();
    }

    struct Case {
        const char *word;
        bool ok;
        std::string text;  // "" : checked by prefix below
        MapsButtons buttons;
    };
    for (const char *word : {"ok", "io", "exists", "none"}) {
        g_context = std::string("build-") + word;
        Fixture f;
        mock::writeFile(f.host->state + "/bootstrap.reply", std::string(word) + "\n");
        CHECK(mapsOnly(f), "on Maps");
        f.c->buildPressed();
        CHECK(spinUntil([&] { return f.m().build.phase == BuildPhase::Finished; }, 15), "finished");
        const BuildResultText &r = f.m().build.result;
        const std::string w = word;
        if (w == "ok") {
            CHECK(r.ok && r.buttons == MapsButtons::Done && contains(r.text, "Maps built: 23 collections"), "Ok");
            CHECK(f.c->lastSpec().library == f.library, "maps-only keeps the trees for next time");
        } else if (w == "io") {
            CHECK(!r.ok && r.buttons == MapsButtons::LaterBuild &&
                      r.text == f.library + " (and 2 more) could not be read, or went away during the build. No maps "
                                            "were written. Check the share, then click Build again.",
                  "E_IO");
            CHECK(canBuild(f.m()), "Build again");
            CHECK(!f.host->errors.empty() && f.host->refreshes == 0, "an Error line, no refresh");
        } else if (w == "exists") {
            CHECK(r.buttons == MapsButtons::Done &&
                      r.text == "Collection maps already exist in " + f.rules +
                                    ". Intake never replaces them; nothing was changed.",
                  "E_EXISTS");
            CHECK(f.host->refreshes == 1, "refreshed");
        } else {
            CHECK(r.buttons == MapsButtons::LaterBuild &&
                      r.text == f.library + " is not a folder, or no releases were found under it. Check the library "
                                            "folder.",
                  "E_NOT_FOUND");
        }
        CHECK(f.host->acquires == 1 && f.host->releases == 1, "the lane taken and released");
        f.c->closePressed();
    }

    g_context = "build-turned-off";
    {
        Fixture f;
        CHECK(mapsOnly(f), "on Maps");
        mock::setMode(f.host->state, "bootstrap", "slow 30");
        f.c->buildPressed();
        CHECK(spinUntil([&] { return mock::callsLog(f.host->state).find("bootstrap\t") != std::string::npos; }, 10),
              "running");
        f.host->settings.rulesDir = f.rules;
        f.host->settings.useBundledCli = true;
        f.c->settingsChanged();
        CHECK(f.m().build.phase == BuildPhase::Running, "another settings change does not stop it");
        f.host->settings.cliPath.clear();
        f.host->settings.useBundledCli = false;
        f.c->settingsChanged();
        CHECK(spinUntil([&] { return f.m().build.phase == BuildPhase::Finished; }, 15), "stopped");
        CHECK(f.m().build.result.text == "Stopped: Intake was turned off. No maps were written." &&
                  f.m().build.result.buttons == MapsButtons::Done,
              "its text");
        CHECK(!mock::fileExists(f.rules + "/genre-map.yaml"), "no map");
        CHECK(anyContains(f.host->infos, "stopped: Intake was turned off"), "an Info line");
        f.c->closePressed();
    }

    g_context = "build-rules-changed";
    {
        Fixture f;
        CHECK(mapsOnly(f), "on Maps");
        mock::setMode(f.host->state, "bootstrap", "slow 30");
        f.c->buildPressed();
        CHECK(spinUntil([&] { return mock::callsLog(f.host->state).find("bootstrap\t") != std::string::npos; }, 10),
              "running");
        f.c->closePressed();
        CHECK(!f.c->sheetOpen() && f.c->busy(), "Close during the build: it goes on");
        f.host->settings.rulesDir = f.host->state + "/other";
        f.c->settingsChanged();
        CHECK(spinUntil([&] { return !f.c->busy(); }, 15), "stopped");
        CHECK(anyContains(f.host->infos, "stopped: the rules folder changed"), "logged");
        CHECK(f.host->buildEnds == 1 && !f.host->lastBuildOk && f.host->refreshes == 1, "the status bar, refreshed");
    }
}

// 9. Build waits for the lane, follow-ups, a chunked propose, a question.
static void testBuildBlocked() {
    g_context = "build-blocked";
    Fixture f;
    mkdir(f.rules.c_str(), 0700);
    f.host->settings.rulesDir = f.rules;
    f.host->holder = LaneHolder::Scan;
    CHECK(f.c->open(SetupMode::MapsOnly, SetupDefaults(), makeView(f.view)), "opened");
    CHECK(spinUntil([&] { return f.m().page == SetupPage::Library; }, 15), "Library");
    SetupSpec s;
    s.library = f.library;
    f.c->setSpec(s);
    f.c->continuePressed();
    CHECK(spinUntil([&] { return f.m().page == SetupPage::Maps; }, 10), "Maps");
    CHECK(f.m().build.blocker == "a background scan" && !canBuild(f.m()) &&
              buildBlockedText(f.m().build.blocker) == "Build waits: a background scan.",
          "the lane held");
    f.c->buildPressed();
    CHECK(f.m().build.phase == BuildPhase::Idle, "Build does nothing");
    f.host->holder = LaneHolder::None;
    f.host->laneInput.followUps = true;
    CHECK(spinUntil([&] { return f.m().build.blocker == "the swap and delete after an execute run"; }, 5),
          "follow-ups, rechecked by the timer");
    f.host->laneInput.followUps = false;
    f.host->laneInput.proposeChain = true;
    CHECK(spinUntil([&] { return f.m().build.blocker == "the propose in chunks"; }, 5), "a chunked propose");
    f.host->laneInput.proposeChain = false;
    f.host->laneInput.confirmation = true;
    CHECK(spinUntil([&] { return f.m().build.blocker == "the open question"; }, 5), "an open question");
    f.host->laneInput.confirmation = false;
    CHECK(spinUntil([&] { return f.m().build.blocker.empty() && canBuild(f.m()); }, 5), "free: Build");
    f.host->laneBusy = "Intake is still starting";
    f.c->buildPressed();
    CHECK(f.m().build.phase == BuildPhase::Idle && f.m().build.blocker == "Intake is still starting",
          "the lane refused at the click");
    f.host->laneBusy.clear();
    CHECK(spinUntil([&] { return canBuild(f.m()); }, 5), "free again");
    f.c->buildPressed();
    CHECK(spinUntil([&] { return f.m().build.phase == BuildPhase::Finished; }, 15) && f.m().build.result.ok, "built");
    f.c->closePressed();
}

// 10. Doctor replies into findings, Check Again, a failed doctor.
static void testDoctor() {
    for (const char *word : {"no-beets", "token-mode", "placeholder", "unknown-keys"}) {
        g_context = std::string("doctor-") + word;
        Fixture f;
        mock::writeFile(f.host->state + "/doctor.reply", std::string(word) + "\n");
        CHECK(f.openFull(), "opened");
        CHECK(spinUntil([&] { return f.m().page == SetupPage::Requirements; }, 15), "Requirements");
        const std::vector<DoctorFinding> &fs = f.m().findings;
        const std::string w = word;
        if (w == "no-beets") {
            CHECK(finding(fs, "beets") && finding(fs, "beets")->state == DoctorState::Missing &&
                      doctorSummaryLine(fs) == "5 missing: beets, mutagen, 7-Zip, unar, Discogs token.",
                  "beets missing");
        } else if (w == "token-mode") {
            CHECK(doctorSummaryLine(fs) == "1 missing: Discogs token." &&
                      finding(fs, "discogs_token")->state == DoctorState::Problem,
                  "the token file");
        } else if (w == "placeholder") {
            CHECK(finding(fs, "python") &&
                      finding(fs, "python")->detail ==
                          "Only macOS's placeholder Python (/usr/bin/python3). Install beets: brew install beets",
                  "the placeholder");
        } else {
            CHECK(finding(fs, "tools.zstd") && finding(fs, "shim_override") &&
                      finding(fs, "python")->detail == "Python: sandboxed (/opt/homebrew/bin/python3)",
                  "unknown keys kept");
        }
        CHECK(canContinue(f.m()), "Continue always enabled");
        f.c->closePressed();
    }

    g_context = "doctor-failed";
    Fixture f;
    mock::setMode(f.host->state, "doctor", "exit2 E_INTERNAL");
    CHECK(f.openFull(), "opened");
    CHECK(spinUntil([&] { return f.m().page == SetupPage::Requirements; }, 15), "Requirements anyway");
    CHECK(!f.m().doctorError.empty() && contains(doctorFailedSheetText(f.m().doctorError), "could not be checked"),
          "the failure");
    unlink((f.host->state + "/doctor.mode").c_str());
    f.c->checkAgain();
    CHECK(f.m().doctorRunning, "Check Again");
    CHECK(spinUntil([&] { return !f.m().doctorRunning; }, 15) && f.m().doctorError.empty() && !f.m().findings.empty(),
          "found now");
    f.c->closePressed();
}

// 11. CLI 0.5.0: no Set Up…; the sheet's gate; no usable CLI.
static void testOldCli() {
    g_context = "setup-old";
    Fixture f("setup-old");
    mock::setMode(f.host->state, "status", "exit2 E_NO_RULES");
    CliResult status = runOnce(mockConfig(f.host->state), req(CliCommand::Status));
    RulesCardInput in;
    in.loaderState = LoaderState::Inert;
    in.cliInfo = versionOf(f.host->state);
    in.cliPath = "/Users/x/bin/intake";
    in.rulesError = rulesErrorOf(status.envelope.errors);
    const RulesCardState s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::OldCli && s.button == RulesCardButton::None &&
              s.text == "Intake rules not configured: mock: forced exit 2" &&
              s.hint == "Set Up needs CLI 0.6.0 or later. With your own CLI: clear \"CLI path\" to use the bundled one.",
          "row 7, no Set Up");
    CHECK(f.openFull(), "opened");
    CHECK(spinUntil([&] { return f.m().page == SetupPage::CheckFailed; }, 15) &&
              f.m().checkFailedText == kSetupInitNotListedText,
          "the sheet's own check");
    f.c->closePressed();
    CHECK(f.c->open(SetupMode::MapsOnly, SetupDefaults(), makeView(f.view)), "maps-only");
    CHECK(spinUntil([&] { return f.m().page == SetupPage::CheckFailed; }, 15) &&
              f.m().checkFailedText == kSetupBootstrapNotListedText,
          "no bootstrap-safe");
    f.c->closePressed();

    g_context = "no-usable-cli";
    Fixture g;
    g.host->configFails = true;
    CHECK(g.openFull(), "opened");
    CHECK(g.m().page == SetupPage::CheckFailed && g.m().checkFailedText == kSetupBundledMissingText,
          "the reason as given");
    g.c->closePressed();

    g_context = "cli-cannot-run";
    Fixture h;
    mock::setMode(h.host->state, "version", "garbage");
    CHECK(h.openFull(), "opened");
    CHECK(spinUntil([&] { return h.m().page == SetupPage::CheckFailed; }, 15) &&
              contains(h.m().checkFailedText, "The CLI cannot run: "),
          "a version call that fails");
    h.c->closePressed();
}

// Quit: the sheet ends, the build is stopped, the hold released.
static void testShutdown() {
    g_context = "shutdown";
    Fixture f;
    CHECK(f.toRules(), "on Rules");
    f.c->createPressed();
    CHECK(spinUntil([&] { return f.m().page == SetupPage::Maps; }, 15) && f.host->hold, "on Maps, holding");
    mock::setMode(f.host->state, "bootstrap", "slow 30");
    f.c->buildPressed();
    CHECK(spinUntil([&] { return mock::callsLog(f.host->state).find("bootstrap\t") != std::string::npos; }, 10),
          "building");
    f.c->shutdown();
    CHECK(!f.c->sheetOpen() && f.view->closes == 1 && !f.host->hold, "sheet ended, hold released");
    CHECK(spinUntil([&] { return f.c->runner().runningCount() == 0; }, 15), "the build was stopped");
    spinFor(0.2);
    CHECK(!mock::fileExists(f.rules + "/genre-map.yaml"), "no map");
    CHECK(f.host->releases == f.host->acquires, "the lane released");
    CHECK(!f.c->open(SetupMode::Full, SetupDefaults(), makeView(f.view)), "no sheet after quit");

    g_context = "sweep";
    const std::string dir = mock::newDir("sweep");
    mock::writeFile(dir + "/" + setupSpecFileName(getpid(), 77), "{}");
    auto h = std::make_shared<Host>();
    h->out = dir;
    auto c = SetupController::create(makeHost(h), testTiming());
    c->sweepSpecFiles();
    spinFor(0.3);
    CHECK(mock::fileExists(dir + "/" + setupSpecFileName(getpid(), 77)), "this process's file stays");
}

int main(void) {
    @autoreleasepool {
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        g_noBun = mock::newDir("nobun");

        testNoRulesMembers();
        testInitDirect();
        testFullFlow();
        testInitReplies();
        testSlowInit();
        testBuilds();
        testBuildBlocked();
        testDoctor();
        testOldCli();
        testShutdown();

        g_context = "teardown";
        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
