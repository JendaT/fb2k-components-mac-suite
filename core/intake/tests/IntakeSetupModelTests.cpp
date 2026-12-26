//
//  IntakeSetupModelTests.cpp
//  foo_jl_intake
//
//  Unit tests for IntakeSetupModel (doc 04 "Setup"): page order in both
//  modes with and without doctor and bootstrap-safe, the step count and its
//  recount, canContinue per page, dry-run freshness, initErrorTexts,
//  bootstrapResultText, setupPrefsAfterInit, lateInitApplies,
//  buildStopFor, bootstrapBlocker and the other texts.
//

#include "intake/IntakeSetupModel.h"
#include "intake/tests/EditableJson.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;
using jl::Json;

namespace {

CliVersionInfo cli(bool doctor, bool bootstrapSafe, bool init = true) {
    CliVersionInfo info;
    info.cli = "0.6.0";
    info.hasCommands = true;
    info.commands = {"scan", "status", "version", "bootstrap"};
    if (init) info.commands.push_back("init");
    if (doctor) info.commands.push_back("doctor");
    if (bootstrapSafe) {
        info.hasFeatures = true;
        info.features = {"bootstrap-safe"};
    }
    return info;
}

SetupModel fullModel(bool doctor = true, bool bootstrapSafe = true) {
    SetupModel m;
    m.style = kPosix;
    m.mode = SetupMode::Full;
    m.cliInfo = cli(doctor, bootstrapSafe);
    m.spec.income = {{"fixture-income", "/Users/x/Music/fixture-income", "web"}};
    m.spec.library = "/Volumes/music/fixture-library/music.hq";
    m.spec.journalPath = "/Volumes/music/fixture-library/music.meta/intake-journal.ndjson";
    m.rulesDir = "/Users/x/.config/intake/rules";
    return m;
}

SetupModel mapsOnlyModel() {
    SetupModel m;
    m.style = kPosix;
    m.mode = SetupMode::MapsOnly;
    m.cliInfo = cli(true, true);
    m.spec.library = "/Volumes/music/fixture-library/music.hq";
    m.savedRulesDir = "/Users/x/.config/intake/rules";
    m.incomeFolders = {"/Users/x/Music/fixture-income"};
    m.page = SetupPage::Library;
    return m;
}

CliError err(const char *code, const std::string &msg, const std::string &path = std::string()) {
    CliError e;
    e.code = code;
    e.msg = msg;
    e.path = path;
    e.hasPath = !path.empty();
    return e;
}

EnvelopeResult failed(std::vector<CliError> errors) {
    EnvelopeResult r;
    r.outcome = CliOutcome::Failed;
    r.errors = std::move(errors);
    return r;
}

EnvelopeResult okWith(const Json &data) {
    EnvelopeResult r;
    r.outcome = CliOutcome::Ok;
    r.data = data;
    return r;
}

Editable bootstrapData(int unparsed, int readErrors, const Editable &report) {
    Editable data = jsonText(R"({"out": "/Users/x/.config/intake/rules", "dry_run": false,
        "trees": [{"path": "/Volumes/music/fixture-library/music.hq", "weight": 1}],
        "collections": 23, "artists": 410, "labels": 95, "releases": 1200})");
    data["unparsed"] = unparsed;
    data["read_errors"] = readErrors;
    data["read_error_paths"] =
        jsonText(readErrors ? R"(["/Volumes/music/fixture-library/music.hq/[Ambient]/Broken"])" : "[]");
    data["report"] = report;
    return data;
}

} // anonymous namespace

static void testPageOrder() {
    g_context = "order-full";
    SetupModel m = fullModel(true, true);
    m.page = SetupPage::Checking;
    CHECK(nextPage(m) == SetupPage::Requirements, "Checking -> Requirements with doctor");
    CHECK(setupSteps(m) == std::vector<SetupPage>({SetupPage::Requirements, SetupPage::Income, SetupPage::Library,
                                                   SetupPage::Journal, SetupPage::Rules, SetupPage::Maps}),
          "six steps with doctor and bootstrap-safe");
    const SetupPage chain[] = {SetupPage::Requirements, SetupPage::Income, SetupPage::Library, SetupPage::Journal,
                               SetupPage::Rules};
    for (size_t i = 0; i + 1 < 5; i++) {
        m.page = chain[i];
        CHECK(nextPage(m) == chain[i + 1], setupPageName(chain[i]));
        CHECK_EQ(setupStepNumber(m), static_cast<int>(i) + 1, "step n");
    }
    m.page = SetupPage::Rules;
    CHECK(nextPage(m) == SetupPage::Maps, "Rules -> Maps when offered");
    m.page = SetupPage::Requirements;
    CHECK(!previousPage(m), "no Back on the first page");
    m.page = SetupPage::Income;
    CHECK(previousPage(m) == std::optional<SetupPage>(SetupPage::Requirements), "Income <- Requirements");
    m.page = SetupPage::Rules;
    CHECK(previousPage(m) == std::optional<SetupPage>(SetupPage::Journal), "Rules <- Journal");
    m.page = SetupPage::Maps;
    CHECK(!previousPage(m), "no Back on Maps in Full mode");
    CHECK_EQ(setupStepNumber(m), 6, "Maps is step 6 of 6");
    for (SetupPage p : {SetupPage::Checking, SetupPage::CheckFailed, SetupPage::Done}) {
        m.page = p;
        CHECK_EQ(setupStepNumber(m), 0, "no step");
        CHECK(!previousPage(m), "no Back");
    }

    g_context = "order-no-doctor";
    m = fullModel(false, true);
    m.page = SetupPage::Checking;
    CHECK(nextPage(m) == SetupPage::Income, "Checking -> Income without doctor");
    CHECK_EQ(setupSteps(m).size(), 5, "five steps");
    m.page = SetupPage::Income;
    CHECK(!previousPage(m), "Income is the first page");
    CHECK_EQ(setupStepNumber(m), 1, "step 1");

    g_context = "order-no-bootstrap-safe";
    m = fullModel(true, false);
    CHECK_EQ(setupSteps(m).size(), 5, "no Maps step");
    m.page = SetupPage::Rules;
    CHECK(nextPage(m) == SetupPage::Done, "Rules -> Done");

    g_context = "order-recount";
    m = fullModel(true, true);
    m.initFound = {"genre-map.yaml"};
    CHECK_EQ(setupSteps(m).size(), 5, "a map already there: Maps not counted");
    m.page = SetupPage::Rules;
    CHECK(nextPage(m) == SetupPage::Done, "and Rules goes to Done");
    m.initFound = {"structure.yaml"};
    CHECK_EQ(setupSteps(m).size(), 6, "rules files only: Maps counted");
    CHECK(!mapsOffered(cli(true, true), {"label-map.yaml"}), "label-map too");
    CHECK(mapsOffered(cli(true, true), {}), "offered");
    CHECK(!mapsOffered(cli(true, false), {}), "not without bootstrap-safe");

    g_context = "order-maps-only";
    m = mapsOnlyModel();
    m.page = SetupPage::Checking;
    CHECK(nextPage(m) == SetupPage::Library, "Checking -> Library");
    CHECK(setupSteps(m) == std::vector<SetupPage>({SetupPage::Library, SetupPage::Maps}), "two steps");
    m.page = SetupPage::Library;
    CHECK(nextPage(m) == SetupPage::Maps && !previousPage(m), "Library -> Maps, no Back");
    m.page = SetupPage::Maps;
    CHECK(previousPage(m) == std::optional<SetupPage>(SetupPage::Library), "Back from Maps before a build");
    m.build.phase = BuildPhase::Running;
    CHECK(!previousPage(m), "not while building");
    m.build.phase = BuildPhase::Finished;
    CHECK(!previousPage(m), "nor after");
}

static void testCanContinue() {
    g_context = "continue";
    SetupModel m = fullModel();
    m.page = SetupPage::Checking;
    CHECK(!canContinue(m), "Checking");
    m.page = SetupPage::CheckFailed;
    CHECK(!canContinue(m), "CheckFailed");
    m.page = SetupPage::Requirements;
    m.doctorError = "the CLI did not answer in time";
    CHECK(canContinue(m), "Requirements, even after a failed doctor");
    m.page = SetupPage::Income;
    CHECK(canContinue(m), "Income");
    m.diskChecking = true;
    CHECK(!canContinue(m), "a pending disk check");
    m.diskChecking = false;
    m.spec.income[0].name = "-x";
    CHECK(!canContinue(m) && pageProblems(m).size() == 1, "an income problem");
    m.page = SetupPage::Library;
    CHECK(canContinue(m), "another page's problem does not block this one");
    m.spec.income[0].name = "fixture-income";
    m.spec.hiresLibrary = "relative";
    CHECK(!canContinue(m), "a hi-res problem blocks Library");
    m.spec.hiresLibrary.clear();
    m.page = SetupPage::Journal;
    m.spec.journalPath = "";
    CHECK(!canContinue(m), "no journal");
    m.spec.journalPath = "/Volumes/music/fixture-library/music.meta/intake-journal.ndjson";
    CHECK(canContinue(m), "Journal");
    m.page = SetupPage::Done;
    CHECK(canContinue(m), "Done");

    g_context = "continue-maps-only";
    m = mapsOnlyModel();
    CHECK(canContinue(m), "Library");
    m.spec.library = "/Users/x/Music";
    CHECK(!canContinue(m) && pageProblems(m).size() == 1 && pageProblems(m)[0].text == kSetupTreeIncomeText,
          "a library folder holding an income folder");
    m.spec.library = "/Volumes/music/fixture-library/music.hq";
    m.page = SetupPage::Maps;
    CHECK(canBuild(m) && canContinue(m), "Build");
    m.build.blocker = "the swap and delete after an execute run";
    CHECK(!canBuild(m), "blocked");
    m.build.blocker.clear();
    m.build.phase = BuildPhase::Running;
    CHECK(!canBuild(m), "running");
    m.build.phase = BuildPhase::Finished;
    m.build.result.buttons = MapsButtons::LaterBuild;
    CHECK(canBuild(m), "after a failure that can be retried");
    m.build.result.buttons = MapsButtons::Done;
    CHECK(!canBuild(m), "after Ok, E_EXISTS or a stop");
    m.build.phase = BuildPhase::Idle;
    m.spec.hiresLibrary = "/";
    CHECK(!canBuild(m), "a tree problem");
}

static void testDryRunFreshness() {
    g_context = "dry-run";
    SetupModel m = fullModel();
    m.page = SetupPage::Rules;
    CHECK(!canCreate(m), "no dry run yet");
    m.dryRun.resultKey = dryRunKey(m.spec, m.rulesDir, kPosix);
    m.dryRun.resultOk = true;
    CHECK(canCreate(m), "an Ok dry run for the current key");
    m.dryRun.running = true;
    CHECK(!canCreate(m), "not while a dry run runs");
    m.dryRun.running = false;
    m.rulesDir += "2";
    CHECK(!canCreate(m), "an edit of the rules folder invalidates it");
    m.rulesDir.pop_back();
    CHECK(canCreate(m), "back to the same key");
    m.rulesDir += "/";
    CHECK(canCreate(m), "a trailing slash is the same key");
    m.rulesDir.pop_back();
    m.spec.income[0].sourceType = "manual";
    CHECK(!canCreate(m), "an edit of the spec invalidates it");
    m.spec.income[0].sourceType = "web";
    m.dryRun.resultOk = false;
    CHECK(!canCreate(m), "a failed dry run");
    m.dryRun.resultOk = true;
    m.create.phase = CreatePhase::Running;
    CHECK(!canCreate(m) && !previousPage(m), "not while Create runs, and no Back");
    m.create.phase = CreatePhase::Reported;
    CHECK(!canCreate(m) && !previousPage(m), "nor after its report");
    m.create.phase = CreatePhase::Failed;
    CHECK(canCreate(m), "after a failure, with a current Ok dry run");
    m.rulesDir = "/";
    m.dryRun.resultKey = dryRunKey(m.spec, m.rulesDir, kPosix);
    CHECK(!canCreate(m), "a lexical problem on the page");

    CHECK(dryRunKey(m.spec, "/a", kPosix) != dryRunKey(m.spec, "/b", kPosix), "the key holds the rules folder");
    SetupSpec other = m.spec;
    other.hiresLibrary = "/Volumes/music/fixture-library/music.uhq";
    CHECK(dryRunKey(m.spec, "/a", kPosix) != dryRunKey(other, "/a", kPosix), "and the spec");
}

static void testInitTexts() {
    g_context = "init-texts";
    const std::string dir = "/Users/x/.config/intake/rules";
    std::vector<std::string> lines = initErrorTexts(
        failed({err("E_BAD_ARGS", "income[0].path: not an existing folder: /Users/x/Music/fixture-income"),
                err("E_BAD_ARGS", "journal_path: must not be inside income[0].path")}),
        dir, kPosix);
    CHECK(lines == std::vector<std::string>({"income[0].path: not an existing folder: /Users/x/Music/fixture-income",
                                             "journal_path: must not be inside income[0].path",
                                             "Change them here or go Back."}),
          "E_BAD_ARGS as given, then the hint");
    lines = initErrorTexts(failed({err("E_NOT_FOUND", "this volume is not mounted", "/Volumes/music"),
                                   err("E_NOT_FOUND", "this volume is not mounted", "/Volumes/music"),
                                   err("E_NOT_FOUND", "this volume is not mounted", "/Volumes/other")}),
                           dir, kPosix);
    CHECK(lines == std::vector<std::string>({"The volume music is not mounted. Mount it, then click Check Again.",
                                             "The volume other is not mounted. Mount it, then click Check Again."}),
          "one line per volume");
    lines = initErrorTexts(
        failed({err("E_NOT_FOUND", "cannot read the spec file: ENOENT", "/Users/x/cache/setupspec-1-2.json")}), dir, kPosix);
    CHECK(lines == std::vector<std::string>(
                       {"The CLI could not read the setup file: cannot read the spec file: ENOENT. Click Check Again."}),
          "another E_NOT_FOUND");
    lines = initErrorTexts(failed({err("E_NOT_FOUND", "x", "/Volumes/music/rules")}), dir, kPosix);
    CHECK(lines.size() == 1 && lines[0].find("could not read the setup file") != std::string::npos,
          "a path below a volume is not a volume");
    lines = initErrorTexts(failed({err("E_EXISTS", "already exists", dir + "/structure.yaml"),
                                   err("E_EXISTS", "already exists", dir + "/styles.yaml"),
                                   err("E_EXISTS", "already exists", dir + "/income.yaml")}),
                           dir + "/", kPosix);
    CHECK(lines == std::vector<std::string>({"Rules already exist in " + dir +
                                             ": structure.yaml, styles.yaml, income.yaml. Intake never overwrites "
                                             "rules. Choose another folder, or click Cancel and choose this folder "
                                             "under Rules folder."}),
          "one E_EXISTS line for the files");
    lines = initErrorTexts(failed({err("E_IO", "EACCES: permission denied", dir + "/structure.yaml")}), dir, kPosix);
    CHECK(lines == std::vector<std::string>({"Could not write structure.yaml: EACCES: permission denied. No rules file "
                                             "was written. Check that you can write to " +
                                             dir + "."}),
          "E_IO");
    lines = initErrorTexts(failed({err("E_INTERNAL", "boom")}), dir, kPosix);
    CHECK(lines == std::vector<std::string>({"Internal error: boom"}) || lines.size() == 1, "anything else rendered");
    CHECK(lines.size() == 1 && lines[0].find("boom") != std::string::npos, "renderError keeps the message");
    EnvelopeResult timeout;
    timeout.outcome = CliOutcome::Timeout;
    CHECK(initErrorTexts(timeout, dir, kPosix) ==
              std::vector<std::string>({"The CLI did not answer within 15 minutes. Click Check Again."}),
          "the cap");
    CHECK(initErrorTexts(okWith(jsonText("{}")), dir, kPosix).empty(), "Ok: no lines");

    InitData data;
    data.files = {dir + "/structure.yaml", dir + "/styles.yaml", dir + "/income.yaml"};
    CHECK(dryRunOkText(data, dir, kPosix) == "Intake will write structure.yaml, styles.yaml, income.yaml in " + dir + ".",
          "the Ok line");
    data.found = {"label-map.yaml"};
    CHECK(dryRunOkText(data, dir, kPosix) == "Intake will write structure.yaml, styles.yaml, income.yaml in " + dir +
                                         ". The collection maps already there are kept.",
          "maps kept");

    InitData parsed;
    std::string why;
    CHECK(parseInitData(jsonText(R"({"rules_dir": "/r", "dry_run": true, "files": ["/r/structure.yaml"], "found": []})"),
                        parsed, why) &&
              parsed.dryRun && parsed.files.size() == 1 && parsed.rulesDir == "/r",
          "init data parsed");
    CHECK(!parseInitData(jsonText(R"({"rules_dir": "/r", "dry_run": 1, "files": [], "found": []})"), parsed, why) &&
              why == "init data: dry_run is not a boolean",
          "dry_run must be a boolean");
    CHECK(!parseInitData(jsonText(R"({"rules_dir": "/r", "dry_run": false, "files": [1], "found": []})"), parsed, why),
          "files must be strings");
    CHECK(!parseInitData(jsonText("[]"), parsed, why), "not an object");
}

static void testBootstrapTexts() {
    g_context = "bootstrap-ok";
    const std::string out = "/Users/x/.config/intake/rules";
    BuildResultText r = bootstrapResultText(okWith(bootstrapData(0, 0, nullptr)), out, BuildStop::None,
                                            MapsAfterStop::None);
    CHECK(r.ok && r.buttons == MapsButtons::Done && r.refresh && r.reportPath.empty() &&
              r.text == "Maps built: 23 collections, 410 artists, 95 labels, from 1200 releases.",
          "Ok");
    r = bootstrapResultText(okWith(bootstrapData(4, 2, "/Users/x/.config/intake/rules/bootstrap-report.txt")), out,
                            BuildStop::None, MapsAfterStop::None);
    CHECK(r.text == "Maps built: 23 collections, 410 artists, 95 labels, from 1200 releases. 4 folder names could not "
                    "be parsed. 2 folders could not be read and were skipped, such as "
                    "/Volumes/music/fixture-library/music.hq/[Ambient]/Broken. Name variants: "
                    "/Users/x/.config/intake/rules/bootstrap-report.txt",
          "Ok with every part");
    CHECK(r.reportPath == "/Users/x/.config/intake/rules/bootstrap-report.txt", "Show in Finder on the report");
    r = bootstrapResultText(okWith(jsonText(R"({"out": "/x"})")), out, BuildStop::None, MapsAfterStop::None);
    CHECK(r.ok && r.buttons == MapsButtons::Done &&
              r.text.find("The maps were built, but the CLI's answer could not be read") == 0,
          "Ok with data it cannot read");

    g_context = "bootstrap-errors";
    const std::string tree = "/Volumes/music/fixture-library/music.hq";
    r = bootstrapResultText(failed({err("E_IO", "3 library folder(s) could not be read; no map was written",
                                        tree + "/[Ambient]/A")}),
                            out, BuildStop::None, MapsAfterStop::None);
    CHECK(r.text == tree + "/[Ambient]/A (and 2 more) could not be read, or went away during the build. No maps were "
                           "written. Check the share, then click Build again." &&
              r.buttons == MapsButtons::LaterBuild && !r.refresh && !r.ok,
          "E_IO with a count");
    r = bootstrapResultText(failed({err("E_IO", "1 library folder(s) could not be read; no map was written",
                                        tree + "/[Ambient]/A")}),
                            out, BuildStop::None, MapsAfterStop::None);
    CHECK(r.text == tree + "/[Ambient]/A could not be read, or went away during the build. No maps were written. "
                           "Check the share, then click Build again.",
          "E_IO with a count of one");
    r = bootstrapResultText(failed({err("E_IO", "EACCES: permission denied", out + "/genre-map.yaml")}), out,
                            BuildStop::None, MapsAfterStop::None);
    CHECK(r.text == out + "/genre-map.yaml: EACCES: permission denied. No maps were written." &&
              r.buttons == MapsButtons::LaterBuild,
          "E_IO without a count: the fallback");
    r = bootstrapResultText(failed({err("E_NOT_FOUND", "this volume is not mounted", "/Volumes/music")}), out,
                            BuildStop::None, MapsAfterStop::None);
    CHECK(r.text == "The volume music is not mounted. Mount it, then click Build again." &&
              r.buttons == MapsButtons::LaterBuild,
          "E_NOT_FOUND for a volume");
    r = bootstrapResultText(failed({err("E_NOT_FOUND", "no release found under the trees", tree)}), out,
                            BuildStop::None, MapsAfterStop::None);
    CHECK(r.text == tree + " is not a folder, or no releases were found under it. Check the library folder.",
          "E_NOT_FOUND for another path");
    r = bootstrapResultText(failed({err("E_EXISTS", "already exists", out + "/genre-map.yaml")}), out, BuildStop::None,
                            MapsAfterStop::None);
    CHECK(r.text == "Collection maps already exist in " + out + ". Intake never replaces them; nothing was changed." &&
              r.buttons == MapsButtons::Done && r.refresh,
          "E_EXISTS");
    r = bootstrapResultText(failed({err("E_INTERNAL", "boom")}), out, BuildStop::None, MapsAfterStop::None);
    CHECK(r.text.find("boom") != std::string::npos && r.buttons == MapsButtons::LaterBuild, "other: rendered");

    g_context = "bootstrap-stops";
    EnvelopeResult timeout;
    timeout.outcome = CliOutcome::Timeout;
    EnvelopeResult cancelled;
    cancelled.outcome = CliOutcome::Cancelled;
    struct Case {
        MapsAfterStop maps;
        std::string sentence;
    };
    const Case cases[] = {
        {MapsAfterStop::None, "No maps were written."},
        {MapsAfterStop::Both, "Both maps were written to " + out + "."},
        {MapsAfterStop::GenreOnly, "Only genre-map.yaml was written to " + out + ". Remove it before you build again."},
        {MapsAfterStop::LabelOnly, "Only label-map.yaml was written to " + out + ". Remove it before you build again."},
    };
    for (const Case &c : cases) {
        r = bootstrapResultText(timeout, out, BuildStop::None, c.maps);
        CHECK(r.text == "Stopped after 15 minutes. " + c.sentence && r.buttons == MapsButtons::Done && r.refresh,
              ("the cap: " + c.sentence).c_str());
        r = bootstrapResultText(cancelled, out, BuildStop::TurnedOff, c.maps);
        CHECK(r.text == "Stopped: Intake was turned off. " + c.sentence && r.buttons == MapsButtons::Done,
              ("turned off: " + c.sentence).c_str());
        r = bootstrapResultText(cancelled, out, BuildStop::RulesChanged, c.maps);
        CHECK(r.text == "Stopped: the rules folder changed. " + c.sentence && r.buttons == MapsButtons::Done,
              ("rules changed: " + c.sentence).c_str());
    }
    r = bootstrapResultText(okWith(bootstrapData(0, 0, nullptr)), out, BuildStop::TurnedOff, MapsAfterStop::Both);
    CHECK(r.text == "Stopped: Intake was turned off. Both maps were written to " + out + ".",
          "a stop in the write phase that still answers Ok");

    g_context = "bootstrap-log";
    CHECK(bootstrapLogLine(okWith(bootstrapData(0, 0, nullptr)), out, BuildStop::None) ==
              "setup: collection maps built in " + out + ": 23 collections, 410 artists, 95 labels, from 1200 releases",
          "the Ok log line");
    CHECK(bootstrapLogLine(failed({err("E_INTERNAL", "boom")}), out, BuildStop::None).find("failed") !=
              std::string::npos,
          "the failure log line");
    CHECK(bootstrapLogLine(cancelled, out, BuildStop::RulesChanged) ==
              "setup: collection map build stopped: the rules folder changed (" + out + ")",
          "the stop log line");

    BootstrapData d;
    std::string why;
    CHECK(!parseBootstrapData(jsonText(R"({"out": "/x", "collections": 1.5})"), d, why) &&
              why == "bootstrap data: collections is not an integer",
          "a float count");
    Editable boolCount = bootstrapData(0, 0, nullptr);
    boolCount["artists"] = true;
    CHECK(!parseBootstrapData(boolCount, d, why), "a boolean count");
    Editable large = bootstrapData(0, 0, nullptr);
    large["artists"] = jsonText("9223372036854775808");
    CHECK(parseBootstrapData(large, d, why) && d.artists == INT64_MIN, "a count beyond 64 bits wraps");
    large["artists"] = jsonText("1e3");
    CHECK(!parseBootstrapData(large, d, why), "a count with an exponent is no integer");
    large["artists"] = 1;
    large["out"] = std::string("/a\0b", 4);
    CHECK(parseBootstrapData(large, d, why) && d.out == "/a", "a text ends at its first NUL");
}

static void testDecisions() {
    g_context = "prefs-after-init";
    SetupPrefsChange c = setupPrefsAfterInit("/r", true);
    CHECK(c.rulesDir == "/r" && c.turnOnBundled, "CLI path empty: the bundled CLI is turned on");
    c = setupPrefsAfterInit("/r", false);
    CHECK(c.rulesDir == "/r" && !c.turnOnBundled, "an override is left alone");

    g_context = "late-init";
    const SetupSettings at{"/r", "", false};
    CHECK(lateInitApplies(at, at), "unchanged");
    SetupSettings now = at;
    now.rulesDir = "/other";
    CHECK(!lateInitApplies(at, now), "rules_dir changed");
    now = at;
    now.cliPath = "/Users/x/bin/intake";
    CHECK(!lateInitApplies(at, now), "cli_path changed");
    now = at;
    now.useBundledCli = true;
    CHECK(!lateInitApplies(at, now), "use_bundled_cli changed");

    g_context = "build-stop";
    CHECK(buildStopFor({"/r", "", true}, "/r") == BuildStop::None, "bundled on, same folder");
    CHECK(buildStopFor({"/r", "/Users/x/bin/intake", false}, "/r") == BuildStop::None, "own CLI, same folder");
    CHECK(buildStopFor({"/r", "", false}, "/r") == BuildStop::TurnedOff, "turned off");
    CHECK(buildStopFor({"/other", "", true}, "/r") == BuildStop::RulesChanged, "rules folder changed");
    CHECK(buildStopFor({"", "", false}, "/r") == BuildStop::TurnedOff, "turned off wins");

    g_context = "blocker";
    BootstrapLaneInput in;
    CHECK(bootstrapBlocker(in).empty(), "free");
    in.confirmation = true;
    CHECK(bootstrapBlocker(in) == "the open question", "an open confirmation");
    in.proposeChain = true;
    CHECK(bootstrapBlocker(in) == "the propose in chunks", "a chunked propose");
    in.followUps = true;
    CHECK(bootstrapBlocker(in) == "the swap and delete after an execute run", "follow-ups");
    in.holder = LaneHolder::Scan;
    CHECK(bootstrapBlocker(in) == "a background scan", "the lane held");
    in.holder = LaneHolder::Execute;
    CHECK(bootstrapBlocker(in) == "execute running", "execute");
    in.ready = false;
    CHECK(bootstrapBlocker(in) == "the check for an execute run left by an earlier session", "not ready first");
    CHECK(laneHolderText(LaneHolder::Bootstrap) == "building collection maps" &&
              laneHolderText(LaneHolder::TagWrite) == "a tag write" && laneHolderText(LaneHolder::DryRun) == "a dry run" &&
              laneHolderText(LaneHolder::Mutating) == "another intake command" &&
              laneHolderText(LaneHolder::None).empty(),
          "the holder texts");
}

static void testTexts() {
    g_context = "texts";
    CHECK(setupGateText(SetupMode::Full, cli(true, true)).empty(), "init listed");
    CHECK(setupGateText(SetupMode::Full, cli(true, true, false)) == kSetupInitNotListedText, "init not listed");
    CHECK(setupGateText(SetupMode::MapsOnly, cli(true, true, false)).empty(), "MapsOnly needs no init");
    CHECK(setupGateText(SetupMode::MapsOnly, cli(true, false)) == kSetupBootstrapNotListedText,
          "MapsOnly without bootstrap-safe");
    CHECK(setupUnsupportedText("schema 2, supported 1") == "This CLI is not supported: schema 2, supported 1.",
          "gate failure");
    CHECK(setupLaneBusyText("a background scan") == "Intake is busy (a background scan). Try again when it ends.",
          "lane busy");
    CHECK(setupCreateSentence(true).find("Create turns Intake on: it scans") == 0 &&
              setupCreateSentence(false).find("automatic scan is off") != std::string::npos,
          "the Create sentence");
    CHECK(setupDoneText("/r", true, true, true) ==
              "Intake is set up. Rules written to /r; Intake now uses them. Intake is on: it scans these income "
              "folders now and whenever new files arrive, writing a small .intake.json in each release folder and "
              "unpacking archives next to them, and nothing goes into your library until you approve and execute "
              "it. The bundled CLI is turned on. The collection maps already in the folder are kept.",
          "Done with everything");
    CHECK(setupDoneText("/r", false, false, false) ==
              "Intake is set up. Rules written to /r; Intake now uses them. Intake is on; automatic scan is off, so "
              "it scans nothing by itself.",
          "Done, automatic scan off");
    CHECK(setupWritingText("/r") == "Writing the rules to /r…", "busy text");
    CHECK(buildRunningText(1000, 1000 + 59) == "Building collection maps… Started 0 min ago.", "under a minute");
    CHECK(buildRunningText(1000, 1000 + 185) == "Building collection maps… Started 3 min ago.", "three minutes");
    CHECK(buildBlockedText("the open question") == "Build waits: the open question.", "blocked");

    TopLevelListing listing;
    listing.ok = true;
    listing.names = {"[Ambient]", "[Classical]", "[Electronic]", "[Jazz]", "[Rock]", "[Soundtrack]", "[World]",
                     "[Pop]"};
    CHECK(topLevelLine("/Volumes/music/fixture-library/music.hq", listing) ==
              "/Volumes/music/fixture-library/music.hq: [Ambient], [Classical], [Electronic], [Jazz], [Rock], "
              "[Soundtrack] and 2 more",
          "six names and the rest counted");
    listing.names.resize(2);
    CHECK(topLevelLine("/l", listing) == "/l: [Ambient], [Classical]", "two names");
    listing.names.clear();
    CHECK(topLevelLine("/l", listing) == "/l: No folders found.", "none");
    listing.ok = false;
    listing.error = "Permission denied";
    CHECK(topLevelLine("/l", listing) == "/l: Could not be read: Permission denied", "unreadable");
}

static void testWindowsPaths() {
    g_context = "windows";
    SetupModel m;
    m.style = kWindows;
    m.cliInfo = cli(true, true);
    m.spec.income = {{"web", "D:/Income/", "web"}};
    m.spec.library = "\\\\nas\\music";
    m.spec.journalPath = "\\\\nas\\music\\music.meta\\intake-journal.ndjson";
    m.rulesDir = "C:\\Users\\Test\\.config\\intake\\rules\\";
    m.page = SetupPage::Rules;
    CHECK(pageProblems(m).empty(), "drive and share paths");
    CHECK_EQ(buildOut(m), "C:\\Users\\Test\\.config\\intake\\rules", "the maps go to the cleaned rules folder");
    CHECK(buildTrees(m) == std::vector<std::string>{"\\\\nas\\music"}, "a whole share is a tree");
    m.dryRun.resultOk = true;
    m.dryRun.resultKey = dryRunKey(m.spec, "C:/Users/Test/.config/intake/rules", kWindows);
    CHECK(canCreate(m), "the same folder in the other spelling has the same key");
    InitData data;
    data.files = {"C:\\rules\\structure.yaml", "C:/rules/styles.yaml"};
    CHECK_EQ(dryRunOkText(data, "C:/rules/", kWindows), "Intake will write structure.yaml, styles.yaml in C:\\rules.",
             "the files by name");
    CHECK(initErrorTexts(failed({err("E_EXISTS", "already exists", "C:\\rules\\income.yaml")}), "C:\\rules", kWindows)[0].find(
              "Rules already exist in C:\\rules: income.yaml.") == 0,
          "E_EXISTS names the file");
    m.mode = SetupMode::MapsOnly;
    m.page = SetupPage::Library;
    m.savedRulesDir = "\\\\nas\\music\\rules";
    CHECK(!pageProblems(m).empty(), "the saved rules lie in the library");
}

TEST(suite) {
    testPageOrder();
    testCanContinue();
    testDryRunFreshness();
    testInitTexts();
    testBootstrapTexts();
    testDecisions();
    testTexts();
    testWindowsPaths();
}
