//
//  IntakeSetupModel.h
//  foo_jl_intake
//
//  The setup sheet's state and its rules (doc 04 "Setup"): pages and their
//  order, what each page lets the user do, dry-run freshness, the texts of
//  every outcome of `init` and `bootstrap`, and the decisions the flow takes
//  after them. The sheet only renders a SetupModel; SetupController
//  (IntakeSetupController.h) changes it.
//
//  Pages:
//   - Full: Checking -> Requirements (only when `doctor` is listed) ->
//     Income -> Library -> Journal -> Rules -> Maps (only when offered) or
//     Done.
//   - MapsOnly: Checking (`version` only) -> Library -> Maps.
//   - Checking fails to CheckFailed. Checking, CheckFailed and Done show no
//     step; "Step n of m" counts the other pages (setupSteps). Maps is
//     counted while mapsOffered holds, which is recounted after each Ok dry
//     run from its `found`.
//
//  No SDK, no I/O. Thread-safety: pure.
//

#pragma once

#include "common/Base.h"

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "intake/IntakeCapabilities.h"
#include "intake/IntakeDoctor.h"
#include "intake/IntakeEnvelope.h"
#include "intake/IntakeMutationLane.h"
#include "common/Json.h"
#include "intake/IntakeSetupSpec.h"

JL_COMPONENT_BEGIN(intake)

enum class SetupMode {
    Full,
    MapsOnly,
};

enum class SetupPage {
    Checking,
    CheckFailed,
    Requirements,
    Income,
    Library,
    Journal,
    Rules,
    Maps,
    Done,
};

const char *setupPageName(SetupPage page);

// --- the command data ---

// `init --json` data (doc 03 v1.4).
struct InitData {
    std::string rulesDir;
    bool dryRun = false;
    std::vector<std::string> files;  // absolute, in publish order
    std::vector<std::string> found;  // rules files already in the folder
};
bool parseInitData(const Json &data, InitData &out, std::string &why);

// `bootstrap --json` data (doc 03 v1.4).
struct BootstrapData {
    std::string out;
    std::int64_t collections = 0;
    std::int64_t artists = 0;
    std::int64_t labels = 0;
    std::int64_t releases = 0;
    std::int64_t unparsed = 0;
    std::int64_t readErrors = 0;
    std::vector<std::string> readErrorPaths;
    std::string report;  // empty when null
};
bool parseBootstrapData(const Json &data, BootstrapData &out, std::string &why);

// --- the model ---

struct DryRunState {
    bool running = false;
    bool slow = false;             // past the 10 s report: "Still checking…"
    std::string runningKey;        // dryRunKey of the running call
    bool pending = false;          // a newer request waits for the running one
    // The latest finished dry run that was still current when it ended.
    std::string resultKey;         // empty: none
    bool resultOk = false;
    InitData result;               // resultOk
    std::vector<std::string> errorLines;  // !resultOk: initErrorTexts
};

enum class CreatePhase {
    Idle,
    Running,   // "Creating the rules…"
    Reported,  // still running past 10 s: kInitSlowText, one button (Close)
    Failed,    // errorLines; Create waits for the next Ok dry run
    Done,      // settings applied; on to Maps or Done
};

struct CreateState {
    CreatePhase phase = CreatePhase::Idle;
    std::vector<std::string> errorLines;
    std::string folder;          // the rules folder passed to init
    bool turnedOnBundled = false;
    bool mapsKept = false;       // `found` listed a map
};

enum class BuildPhase {
    Idle,
    Running,
    Finished,
};

enum class MapsButtons {
    LaterBuild,  // Later (Cancel in MapsOnly), Build
    Close,       // while the build runs
    Done,
};

struct BuildResultText {
    bool ok = false;            // the maps were built (Ok)
    std::string text;
    std::string reportPath;     // Ok with a report: Show in Finder
    MapsButtons buttons = MapsButtons::LaterBuild;
    bool refresh = false;       // run serviceRefreshAfterCommand()
};

struct BuildState {
    BuildPhase phase = BuildPhase::Idle;
    double startedAt = 0;       // seconds, on the clock of buildRunningText's now
    std::string blocker;        // LaneRuns::whyNoBootstrap(), "" when Build may start
    BuildResultText result;     // Finished
    // The layout block: one topLevelLine per tree; empty while reading.
    bool layoutReading = false;
    std::vector<std::string> layoutLines;
};

struct SetupModel {
    SetupMode mode = SetupMode::Full;
    SetupPage page = SetupPage::Checking;
    path::Style style = path::kNative;  // how the paths below are written
    std::string checkFailedText;   // CheckFailed

    CliVersionInfo cliInfo;        // from the sheet's own `version` call
    bool overrideCli = false;      // the CLI is the user's own (CLI path set)
    bool autoScanOn = true;        // for the Create and Done sentences

    // Requirements.
    bool doctorRunning = false;
    bool doctorDone = false;
    std::vector<DoctorFinding> findings;
    std::string doctorError;       // "": none

    // Income, Library, Journal, Rules.
    SetupSpec spec;                // hiresLibrary empty: "Same as library"
    std::string rulesDir;          // as typed
    bool journalEdited = false;

    // MapsOnly: the loader's income folders and the saved rules folder.
    std::vector<std::string> incomeFolders;
    std::string savedRulesDir;

    // The disk check at Continue.
    bool diskChecking = false;
    std::vector<SetupProblem> diskProblems;

    DryRunState dryRun;
    // `found` of the latest Ok dry run, then of the real init: whether Maps
    // follows Create (mapsOffered) and is counted as a step.
    std::vector<std::string> initFound;
    CreateState create;
    BuildState build;
};

// --- navigation ---

bool doctorListed(const CliVersionInfo &info);

// Maps follows Create: bootstrap is listed with bootstrap-safe, and the
// folder holds no map yet (a map already there gives E_EXISTS).
bool mapsOffered(const CliVersionInfo &info, const std::vector<std::string> &initFound);

// The pages "Step n of m" counts, in order.
std::vector<SetupPage> setupSteps(const SetupModel &model);
// n (1-based) for the current page; 0 when the page shows no step.
int setupStepNumber(const SetupModel &model);

// The lexical problems of the current page (Full: lexicalSetupProblems of
// its fields; MapsOnly Library: lexicalTreeProblems).
std::vector<SetupProblem> pageProblems(const SetupModel &model);

// Continue (Requirements, Income, Library, Journal): enabled. Rules:
// canCreate. Maps: canBuild. Checking and CheckFailed: false. Done: true.
bool canContinue(const SetupModel &model);
// The latest Ok dry run is for the current key, none is running, the page
// has no lexical problem, and no Create runs.
bool canCreate(const SetupModel &model);
// Not running, not blocked, and (MapsOnly) no lexical problem.
bool canBuild(const SetupModel &model);

// The page Continue (or Create, or Build's end) goes to.
SetupPage nextPage(const SetupModel &model);
// The page Back goes to; none on the first page of the mode, on Maps in
// Full mode, and on Checking, CheckFailed and Done.
std::optional<SetupPage> previousPage(const SetupModel &model);

// The inputs a dry run answers for: the cleaned spec's JSON and the cleaned
// rules folder.
std::string dryRunKey(const SetupSpec &spec, const std::string &rulesDir, path::Style style = path::kNative);

// The fields MapsOnly builds from: {library, hi-res library ("" = same)}.
std::vector<std::string> mapsOnlyTrees(const SetupModel &model);
// The trees and --out of the build.
std::vector<std::string> buildTrees(const SetupModel &model);
std::string buildOut(const SetupModel &model);

// --- texts ---

inline constexpr const char *kSetupCheckingText = "Checking the command-line tool…";
inline constexpr const char *kSetupInitNotListedText =
    "This CLI cannot set up rules: it needs CLI 0.6.0 or later. With your own CLI: clear \"CLI path\" to use the "
    "bundled one.";
inline constexpr const char *kSetupBootstrapNotListedText =
    "This CLI cannot build collection maps: it needs CLI 0.6.0 or later.";
inline constexpr const char *kSetupBundledMissingText =
    "The bundled CLI is missing from this copy of Intake: reinstall it.";
inline constexpr const char *kDryRunRunningText = "Checking…";
inline constexpr const char *kDryRunSlowText = "Still checking…";
inline constexpr const char *kCreateRunningText = "Creating the rules…";
inline constexpr const char *kInitSlowText =
    "The CLI has not finished after 10 s. Intake does not stop it. If it finishes and Intake's settings are "
    "unchanged, Intake uses the new rules.";
inline constexpr const char *kMapsIntroText =
    "Build collection maps from your library now? This reads every library folder and can take several minutes on "
    "a network share. Intake's other commands wait until it ends.";
inline constexpr const char *kMapsLaterText =
    "Build them now if you can. Once Intake has assigned or placed a release, it keeps its own genre map, and Build "
    "Maps is no longer offered; the maps can then only be rebuilt from Terminal.";
inline constexpr const char *kMapsLaterTextWindows =
    "Build them now if you can. Once Intake has assigned or placed a release, it keeps its own genre map, and Build "
    "Maps is no longer offered; the maps can then only be rebuilt from a terminal.";
inline constexpr const char *kBuildBusyText = "Building collection maps…";

// What failed on Checking (`why` from serviceSetupConfig, a failed version
// call, a failed gate, a missing command); "" when the CLI will do.
// "This CLI is not supported: <detail>." for a gate failure.
std::string setupGateText(SetupMode mode, const CliVersionInfo &info);
std::string setupUnsupportedText(const std::string &gateDetail);
std::string setupCliCannotRunText(const std::string &rendered);

// "Intake will write structure.yaml, styles.yaml, income.yaml in <dir>."
// plus " The collection maps already there are kept." when `found` lists a
// map.
std::string dryRunOkText(const InitData &data, const std::string &rulesDir, path::Style style = path::kNative);

// The page 5 lines for a failed dry run or init (doc 04 "Error texts"):
// one line per entry, E_BAD_ARGS lines followed by "Change them here or go
// Back.", one line per unmounted volume, one E_EXISTS line for all files.
std::vector<std::string> initErrorTexts(const EnvelopeResult &result, const std::string &rulesDir,
                                        path::Style style = path::kNative);

// "Intake is busy (<why>). Try again when it ends."
std::string setupLaneBusyText(const std::string &why);

// The sentence above Create, and the Done page.
std::string setupCreateSentence(bool autoScanOn);
std::string setupDoneText(const std::string &folder, bool autoScanOn, bool turnedOnBundled, bool mapsKept);

// "Writing the rules to <folder>…"
std::string setupWritingText(const std::string &folder);
// "Building collection maps… Started <n> min ago."
std::string buildRunningText(double startedAt, double now);
// "Build waits: <reason>."
std::string buildBlockedText(const std::string &reason);

// Why a build stopped short, when the flow stopped it or the cap did.
enum class BuildStop {
    None,
    Cap,           // killed at 15 minutes
    TurnedOff,     // Intake turned off (CLI path empty, bundled CLI off)
    RulesChanged,  // the saved rules folder no longer equals --out
};

// What an lstat of <out> found after a stopped build.
enum class MapsAfterStop {
    None,
    Both,
    GenreOnly,
    LabelOnly,
};

// The Maps page's result (doc 04 "Page 6: Maps"). `stop` wins over the
// outcome: a build stopped in its write phase finishes both maps and may
// still answer Ok.
BuildResultText bootstrapResultText(const EnvelopeResult &result, const std::string &out, BuildStop stop,
                                    MapsAfterStop maps);

// The console line after a build: the counts, or the rendered errors.
std::string bootstrapLogLine(const EnvelopeResult &result, const std::string &out, BuildStop stop);

// --- decisions ---

struct SetupPrefsChange {
    std::string rulesDir;      // set rules_dir to this
    bool turnOnBundled = false; // set use_bundled_cli to 1
};
// After an Ok init into `rulesDir`: the rules folder always, the bundled
// CLI only when the CLI path is empty.
SetupPrefsChange setupPrefsAfterInit(const std::string &rulesDir, bool cliPathEmpty);

// rules_dir, cli_path and use_bundled_cli.
struct SetupSettings {
    std::string rulesDir;
    std::string cliPath;
    bool useBundledCli = false;
    bool operator==(const SetupSettings &o) const {
        return rulesDir == o.rulesDir && cliPath == o.cliPath && useBundledCli == o.useBundledCli;
    }
};
// A late init (Ok after the 10 s report, the sheet closed) applies its
// settings only when all three still hold their values from Create.
bool lateInitApplies(const SetupSettings &atCreate, const SetupSettings &now);

// Why a build of `out` must stop when the settings became `now` (doc 04
// "Settings change during a build"); None when it may go on.
BuildStop buildStopFor(const SetupSettings &now, const std::string &out);

// What LaneRuns::whyNoBootstrap() reads.
struct BootstrapLaneInput {
    bool ready = true;          // the leftover-run scan is done
    LaneHolder holder = LaneHolder::None;
    bool followUps = false;     // execute follow-ups waiting or running
    bool proposeChain = false;  // a chunked propose between chunks
    bool confirmation = false;  // Delete, Execute, Reject or the collection picker is open
};
// The first condition that applies, as a reason ("the swap and delete after
// an execute run"); "" when the build may start.
std::string bootstrapBlocker(const BootstrapLaneInput &input);

// The lane holder as the menus name it ("execute running", "a background
// scan", ..., "building collection maps").
std::string laneHolderText(LaneHolder holder);

// The Maps page's layout lines: "<root>: a, b, c, d, e, f and 3 more",
// "<root>: No folders found.", "<root>: Could not be read: <reason>".
std::string topLevelLine(const std::string &root, const TopLevelListing &listing);

JL_COMPONENT_END
