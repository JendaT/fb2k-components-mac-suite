//
//  IntakeSetupController.h
//  foo_jl_intake
//
//  The setup sheet's flow (doc 04 "Setup"), without the window and without
//  the SDK: it owns the SetupModel, one ProcessService for `version`,
//  `doctor`, `init` and `bootstrap`, the call serials, the settings
//  snapshot taken at Create and the auto-scan hold, and asks its host
//  (Integration/IntakeSetupFlow) for everything that needs foobar2000: the
//  setup config, the lane, the settings, the console, the status bar, the
//  refresh. SetupServices is what it needs of the system: threads,
//  processes, the time and the disk. The sheet (a SetupView) only renders
//  the model and reports clicks and edits to the methods below. The unit
//  tests drive a controller with a host and a view of their own.
//
//  Calls:
//   - Checking: `version` (killed at 10 s), the version gate, the mode's
//     gate (setupGateText), then in Full mode `doctor` when listed (killed
//     at 10 s; a failure shows on Requirements and does not stop setup).
//   - Rules: `init --dry-run` (Mutating, no lane, reported at 10 s, never
//     killed before the 15 min cap), one at a time; only the newest pending
//     request waits. On entering the page, 0.5 s after the rules folder
//     stops changing, and on Check Again. Each run has its own spec file,
//     deleted when the call ends.
//   - Create: the settings snapshot, the lane (Mutating), the spec file,
//     `init`; then (doc 04 "Create" step 5) the hold, the console lines,
//     the settings, Maps or Done. An Ok after the sheet closed applies the
//     settings only when they are unchanged since Create (lateInitApplies).
//   - Build: LaneRuns::whyNoBootstrap must be empty (rechecked every second
//     while blocked), then the lane (Bootstrap) and `bootstrap` (killed at
//     15 min and at quit). settingsChanged() SIGTERMs it when Intake was
//     turned off or the rules folder changed (cancelReadLane on the
//     controller's own runner; nothing else is on the read lane then but a
//     `version` or `doctor` of a sheet already gone).
//   - Closing the sheet never cancels a call: results of a closed sheet are
//     dropped by serial (a real init and a build still finish their work).
//   - The hold is set by Create before any setting changes when Maps
//     follows, and released when the sheet has closed and no build runs,
//     and by shutdown().
//
//  Main thread only: every method, and every host and view callback. The
//  spec files are written and deleted, and each call is built and started,
//  on the controller's serial lane (building a call stats the CLI and bun
//  paths, which may lie on a share that stalls); results come back to the
//  main thread.
//

#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "intake/IntakeCliRunner.h"
#include "intake/IntakeMountAliases.h"
#include "intake/IntakeSetupModel.h"

JL_COMPONENT_BEGIN(intake)

struct SetupDefaults {
    // Full: the sheet's default rules folder (setupRulesFolderDefault).
    // MapsOnly prefills Library and Hi-res from the last spec of this
    // session (lastSpec()), and builds into the saved rules_dir.
    std::string rulesDir;
};

struct SetupHost {
    // serviceSetupConfig: false with `why` when there is no usable CLI.
    std::function<bool(CliConfig &config, std::string &why)> setupConfig;
    // LaneRuns::acquireSetupLane: false with `why` when busy.
    std::function<bool(LaneHolder holder, std::string &why)> acquireLane;
    std::function<void()> releaseLane;
    // LaneRuns::whyNoBootstrap: "" when a build may start.
    std::function<std::string()> whyNoBootstrap;
    // LaneRuns::setSetupHold.
    std::function<void(bool on)> setHold;
    // rules_dir, cli_path and use_bundled_cli as saved now.
    std::function<SetupSettings()> settings;
    // Writes rules_dir (and use_bundled_cli when asked), then posts
    // IntakeSettingsDidChangeNotification with the flow's object.
    std::function<void(const SetupPrefsChange &change)> applySettings;
    // The console (one line each).
    std::function<void(const std::string &line)> logInfo;
    std::function<void(const std::string &line)> logError;
    // The status bar's BuildMaps activity (optional).
    std::function<void()> buildStarted;
    // `collections` < 0 when not known.
    std::function<void(bool ok, std::int64_t collections, const std::string &failure)> buildEnded;
    // serviceRefreshAfterCommand (optional).
    std::function<void()> refresh;
    // The loader's income folders (MapsOnly checks).
    std::function<std::vector<std::string>()> incomeFolders;
    // auto_scan is on.
    std::function<bool()> autoScanOn;
    // readMountTable (the disk check at Continue).
    std::function<std::vector<MountEntry>()> mounts;
    // busy() or busyText() changed (card 2 row 2; optional).
    std::function<void()> busyChanged;
    // Where spec files go (LaneRunsHost::outputDirectory).
    std::string outputDirectory;
};

// The disk's part, off the main thread. The files are setup spec files
// (setupSpecFileName) in the output directory.
struct SetupDisk {
    std::function<DiskKind(const std::string &path)> kindOf;  // one stat, for diskFactFor
    std::function<TopLevelListing(const std::string &root)> listTopLevelFolders;
    std::function<bool(const std::string &path)> entryExists;  // follows no link
    std::function<bool(const std::string &dir, const std::string &name, const std::string &json, std::string &error)>
        writeSpecFile;  // a new file; makes `dir` when it is missing
    std::function<void(const std::string &dir, const std::string &name)> removeSpecFile;
    std::function<void(const std::string &dir)> sweepSpecFiles;  // those of dead processes
};

struct SetupServices {
    std::shared_ptr<Executor> executor;
    std::shared_ptr<ProcessService> processes;  // the controller's own
    CliHost cli;
    SetupDisk disk;
    std::int64_t pid = 0;          // of this process, for the names of spec files
    std::function<double()> now;   // seconds, on the clock the sheet passes to buildRunningText
};

struct SetupView {
    std::function<void(const SetupModel &model)> render;
    // Ends the sheet (the controller has already forgotten it).
    std::function<void()> close;
};

// Process limits and delays; production's by default, short in the tests.
struct SetupTiming {
    ProcessLimits read;          // version, doctor: killed at the budget
    ProcessLimits init;          // dry run and init: reported at the budget, killed at the cap
    ProcessLimits build = bootstrapLimits();
    double dryRunDebounceSeconds = 0.5;
    double blockedRecheckSeconds = 1.0;
    double elapsedRenderSeconds = 15.0;
};

class SetupController : public std::enable_shared_from_this<SetupController> {
public:
    static std::shared_ptr<SetupController> create(SetupServices services, SetupHost host,
                                                   SetupTiming timing = SetupTiming());
    ~SetupController();

    // Deletes the spec files of dead processes, on the lane (setupFlowInit).
    void sweepSpecFiles();

    // Opens a sheet. False with `why` while one is open, while busy(), or
    // after shutdown().
    bool open(SetupMode mode, const SetupDefaults &defaults, SetupView view, std::string *why = nullptr);
    bool sheetOpen() const { return sheetOpen_; }
    const SetupModel &model() const { return model_; }

    // --- the sheet's events ---
    // Continue on Requirements, Income, Library and Journal (after the disk
    // check); ignored when !canContinue.
    void continuePressed();
    void back();
    // Any edit on Income, Library or Journal: the whole spec. The journal
    // follows the library (defaultJournalPath) until setJournalPath.
    void setSpec(const SetupSpec &spec);
    void setJournalPath(const std::string &path);
    // The rules folder field: a dry run 0.5 s after it stops changing.
    void setRulesDir(const std::string &rulesDir);
    // Requirements: rerun doctor. Rules: rerun the dry run.
    void checkAgain();
    void createPressed();
    void buildPressed();
    // Cancel, Close, Later and Done: ends the sheet. Ignored while a real
    // init runs and has not reported yet.
    void closePressed();

    // --- the flow ---
    // IntakeSettingsDidChangeNotification (any object): stops a build when
    // Intake was turned off or the rules folder changed.
    void settingsChanged();
    // A real init or a build is running (card 2 row 2).
    bool busy() const;
    // "Writing the rules to <folder>…" or "Building collection maps…".
    std::string busyText() const;
    // Quit: ends the sheet without a result, drops every pending callback,
    // SIGTERMs version, doctor and bootstrap (closeReadLane), releases the
    // hold. A real init still running finishes without settings steps.
    void shutdown();

    // Tests.
    ProcessService &runner() { return *services_.processes; }
    // The last spec of this session (MapsOnly prefill).
    const SetupSpec &lastSpec() const { return lastSpec_; }
    bool holdSet() const { return hold_; }

private:
    SetupController(SetupServices services, SetupHost host, SetupTiming timing);

    void render();
    void endSheet();
    void releaseHoldIfIdle();
    bool current(uint64_t sheet) const { return sheetOpen_ && sheet == sheetSerial_; }
    void goTo(SetupPage page);
    void fail(const std::string &text);

    void runVersion();
    void runDoctor();
    void startDiskCheck();
    void requestDryRun();
    void scheduleDryRun();
    void startDryRun();
    void finishInit(const CliResult &result, const std::string &folder, const SetupSettings &snapshot,
                    uint64_t sheet);
    void initRefused(const std::string &why, uint64_t sheet);
    void buildRefused(const std::string &why);
    void doctorEnded(const EnvelopeResult &envelope, bool overrideCli, const std::string &failure);
    SetupPrefsChange applyAfterInit(const std::string &folder, const SetupSettings &snapshot, size_t files);
    void dryRunEnded(const CliResult &result, uint64_t sheet, const std::string &key,
                     const std::string &refusal = std::string());
    void dryRunRefused(const std::string &why, uint64_t sheet, const std::string &key);
    void buildCompleted(const std::shared_ptr<CliResult> &result, const std::string &out);
    void enterMaps();
    void readLayout();
    void armBlockedRecheck();
    void armElapsedRender();
    void finishBuild(const CliResult &result, const std::string &out, BuildStop stop, MapsAfterStop maps);

    // One call, built and started on lane_. With `specJson` the call gets a
    // spec file of its own first (request.specFile), deleted when the call
    // ends or does not start. `onBudget`, `completion` and `refused` (the
    // call did not start: the spec file or the runner's refusal) run on
    // the main thread.
    struct Launch {
        CliConfig config;
        CliRequest request;
        ProcessLimits limits;
        std::string specJson;
        std::function<void()> onBudget;
        std::function<void(CliResult &&result)> completion;
        std::function<void(const std::string &why)> refused;
    };
    void launch(Launch launch);
    Millis millis(double seconds) const;

    SetupServices services_;
    SetupHost host_;
    SetupTiming timing_;
    std::shared_ptr<Lane> lane_;
    SetupModel model_;
    SetupView view_;
    SetupSpec lastSpec_;
    bool sheetOpen_ = false;
    bool stopped_ = false;
    bool hold_ = false;
    uint64_t sheetSerial_ = 0;
    uint64_t specSerial_ = 0;
    uint64_t diskCheckSerial_ = 0;
    // A real init or a build, whether or not the sheet is still open.
    bool initRunning_ = false;
    std::string initFolder_;
    bool buildRunning_ = false;
    std::string buildOut_;
    BuildStop buildStop_ = BuildStop::None;
    TimerToken dryRunTimer_;
    TimerToken recheckTimer_;
    TimerToken elapsedTimer_;
};

JL_COMPONENT_END
