//
//  IntakeService.h
//  foo_jl_intake
//
//  The component's controller (PLAN.md B3, 3.2): from on_init to on_quit it
//  owns the loader (IntakeLoader) and the watcher (IntakeWatcher), and wires
//  them to the component's other parts (ServiceParts), the settings and the
//  system (ServiceSystem). fb2k/IntakeSession makes the session's one.
//
//  start() (on_init): opens the log, reads the settings once, starts the
//  parts, takes the environment snapshot, creates the watcher and the loader
//  with the provider as its publish target, the watch_folders setting and the
//  watcher as its watch-set target, and starts the first load. Mounts and
//  unmounts each forget the slow mac-volumes, with one invalidate-all when
//  one was marked, re-read the mount table, reload and restart the watch
//  stream, then read the share links again 2 s and 10 s later (B11).
//
//  Title-formatting fields (B13, IntakeFieldProvider): the volume seed starts
//  before the loader; every published view goes to the fields as well as to
//  the provider; a mount or unmount and Refresh re-seed the volume table;
//  stop() ends them right after the actions.
//
//  Settings (B5): the preferences page writes the settings store and tells
//  the service on the main thread. It reads every key again and applies what
//  changed, with no restart: another CLI to run, bun path or rules folder
//  rebuilds the CLI configuration (a fresh environment snapshot) and hands it
//  to IntakeLoader::reconfigure, which reloads with `version`; new watched
//  folders go to IntakeLoader::setWatchFolders (a new watch set); new share
//  links (B11) go to IntakeLoader::setShareLinks (read on the loader's lane,
//  no CLI call, the last load's keys republished when a link maps
//  differently; the links are not watched: one re-pointed later is read at
//  the next load start, Refresh or mount event); a new log level applies at
//  once; new row colours (B10, the tint_* keys) go to
//  IntakeLoader::setPalette (the last load rebuilt in them, at most one
//  invalidate-all); confirm_reject and confirm_gc reach the next menu
//  (actionInfo: the ellipsis and the confirmation); auto_scan (B12) goes to
//  the auto-scan, with one Info line. The hidden decor_stats and log_file
//  keep their startup values.
//  After every loader status change ServiceSystem::statusChanged runs on the
//  main thread, so the page refreshes its status block while visible (no
//  polling).
//
//  Live updates (B4): a watcher batch (sidecar changes, moved folders,
//  rescans; debounced 1 s) becomes IntakeLoader::reloadForChanges: one
//  coalesced full `status --json`, the fingerprint diff, invalidate-all
//  only on change. The loader hands each watch set over with the event id
//  taken before its latest `status` call, so a new stream replays what that
//  call missed instead of reloading once more.
//
//  Context actions (B6, IntakeActions): the loader's annotator copies the
//  per-root command errors (IntakeRootErrors) into each load's records
//  before the snapshot is built; a CLI settings change forgets them. The
//  menu reads actionInfo() and a mutating call takes its configuration from
//  mutationConfig().
//
//  Automatic income scan (B12, IntakeAutoScanDriver): start() applies the
//  auto_scan setting before the first load; the watcher's event sink (every
//  callback, on the watcher's lane) and every load attempt's status (main
//  thread) go to it; stop() ends it right after the actions.
//
//  Execute runs (B8): right after the loader starts, start() has the actions
//  look for runs an earlier session left: a live one is adopted, a dead one
//  finished.
//
//  stop() (on_quit), in PLAN.md 3.2 order: the actions, the auto-scan and
//  the fields end; then the service stops listening to the system, kills a
//  running Test CLI call, stops the watch stream and releases the watcher (no
//  batch reaches the loader after that), sets the cancel flag and kills the
//  read lane (IntakeLoader::shutdown), leaves mutating and execute processes
//  alone, and closes the log. The provider keeps working on its own state.
//
//  The CLI to run (IntakeCliChoice chooseCli) is resolved in one place, at
//  the start and on every settings change: cli_path, else the bundled CLI
//  when use_bundled_cli is on, else none. Everything the component spawns
//  takes it from the CliConfig built here.
//
//  Main thread only. Tasks may still run after stop(), so whoever makes the
//  session's service never destroys it.
//

#pragma once

#include <atomic>
#include <chrono>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <vector>

#include "common/Base.h"
#include "common/Executor.h"
#include "intake/IntakeCliChoice.h"
#include "intake/IntakeCommandArgs.h"
#include "intake/IntakeDoctor.h"
#include "intake/IntakeLoadPolicy.h"
#include "intake/IntakeLoader.h"
#include "intake/IntakeSettings.h"
#include "intake/IntakeWatcher.h"

JL_COMPONENT_BEGIN(intake)

// The system the service runs on; all of it is required, except that
// `bundled` may be empty.
struct ServiceSystem {
    std::shared_ptr<Executor> executor;
    // The system's part of it (IntakeLoader.h), with `processes` of its own,
    // readMounts and currentEventId; the rest is the service's to fill in.
    LoaderSettings loader;
    WatchHost watch;
    // Test CLI and the requirements check only; its read lane closes in stop().
    std::shared_ptr<ProcessService> checks;

    BundledCli bundled;
    // Whether the bundled CLI can run; may repair its file first (chooseCli).
    std::function<PathCheck(const std::string &path)> checkBundled;
    std::function<bool(const std::string &path)> exists;  // a link by itself counts
    // This process's environment, "NAME=value" each. Main thread.
    std::function<std::vector<std::string>()> environment;

    // Calls these on the main thread until the result goes: a volume came or
    // went, and the preferences page or the setup flow wrote a setting.
    std::function<std::shared_ptr<void>(Task volumesChanged, Task settingsChanged)> observe;
    // The loader's status changed. Main thread; several changes in a row may
    // give one call.
    std::function<void()> statusChanged;
};

// The component's other parts, as the service drives them. Main thread unless
// it says otherwise.
struct ServiceParts {
    virtual ~ServiceParts() = default;
    virtual IntakeSettings settings() = 0;  // reads the store
    virtual void openLog(bool alsoToFile) = 0;
    virtual void closeLog() = 0;

    virtual void setDecorStats(bool on) = 0;
    virtual void startStatusLine() = 0;
    virtual void startFields() = 0;
    virtual void stopFields() = 0;
    // `why`, in both: "refresh" or "mount change".
    virtual void reseedFieldVolumes(const char *why) = 0;
    // True when a volume was marked slow: the host has cached empty rows for it.
    virtual bool forgetSlowVolumes(const char *why) = 0;
    virtual void invalidateRows() = 0;
    // The loader's lane.
    virtual void publish(std::shared_ptr<const IntakeView> view, bool invalidateAll, PublishReason reason) = 0;

    virtual void autoScanEnabled(bool on) = 0;
    virtual void autoScanEvents(const std::vector<AutoScanEvent> &events) = 0;  // the watcher's lane
    virtual void autoScanAfterLoad(const LoaderStatus &status) = 0;
    virtual void stopAutoScan() = 0;

    virtual void startRunScan() = 0;
    virtual void stopActions() = 0;
    // The loader's lane: the errors of failed commands, into the records.
    virtual void annotate(std::vector<IntakeRecord> &records, std::chrono::steady_clock::time_point statusStarted) = 0;
    virtual void forgetRootErrors() = 0;
};

// What the context menu needs from the service (B6).
struct ServiceActionInfo {
    bool running = false;        // between on_init and on_quit
    bool cliConfigured = false;  // there is a CLI to run
    CliVersionInfo cli;          // the last passing `version` (LoaderStatus::cliInfo)
    bool confirmReject = true;   // confirm_reject
    bool confirmGc = true;       // confirm_gc (B9)
    // The tag review flow: the income folders of the last `income` call and
    // the preferences' watch folders, each spelling once (a --release-dir
    // at or under one is refused; Find intake record is not offered there).
    std::vector<std::string> incomeFolders;
};

struct ServiceDoctorResult {
    std::vector<DoctorFinding> findings;
    std::string error;   // doctor failed or timed out
    std::string notRun;  // no call: the card's line instead
};

class IntakeService {
public:
    // `parts` must outlive the service.
    IntakeService(ServiceSystem system, ServiceParts &parts);
    IntakeService(const IntakeService &) = delete;
    IntakeService &operator=(const IntakeService &) = delete;

    void start();
    void stop();

    // Starts a load (coalesced with a running one); does nothing before
    // start() and after stop(). For Refresh (B6) and the preferences page
    // (B5). `recheckVersion` runs `version` (and `income`) again first. Also
    // forgets the slow mac-volumes (one invalidate-all when one was marked),
    // so Refresh brings their tints back, and reads the share links at once
    // (B11, relink). `finished` (optional) runs once on the main thread with
    // the loader's status when the load serving this request has ended
    // (IntakeLoader::reload), at once with state Stopped before start() and
    // after stop(); never after stop() for a request still waiting then.
    void reload(bool recheckVersion, std::function<void(const LoaderStatus &status)> finished = nullptr);

    // The post-command refresh (B6 calls it when a command the component
    // started exits, PLAN.md 3.5, doc 04 "Refresh and invalidation"): one
    // coalesced full `status --json` load with a full member listing (the
    // command may have moved or written sidecars anywhere), then the
    // fingerprint diff. `finished` as for reload. Unlike reload it keeps the
    // slow mac-volume marks.
    void refreshAfterCommand(std::function<void(const LoaderStatus &status)> finished = nullptr);

    // B11: reads the share links again (IntakeLoader::relink): no CLI call, a
    // publish only when a link moved, nothing at all while no link is
    // configured.
    void relink();

    // State Stopped before start() and after stop().
    std::string statusLine() const;
    LoaderStatus status() const;

    ServiceActionInfo actionInfo() const;

    // The configuration for a mutating call (B6): the CLI, bun and rules
    // settings with a fresh environment snapshot, and the `cli` version and
    // `commands` flag of the last passing `version`. False before start(),
    // after stop() and without a CLI to run.
    bool mutationConfig(CliConfig &out) const;

    const BundledCli &bundledCli() const { return system_.bundled; }

    // The setup sheet's CLI (doc 04 "Setup", "CLI used"): the service's
    // configuration, with the CLI path when one is set, else the bundled CLI
    // even while "Use the bundled CLI" is off. False with `why` before
    // start(), after stop(), and when the bundled CLI is missing
    // (kSetupBundledMissingText) or cannot run (chooseCli's reason).
    bool setupConfig(CliConfig &out, std::string &why) const;

    // "Test CLI" (B5): one `version --json` with the stored settings, built
    // and run on a lane of its own, so the CLI and bun path checks never
    // block the main thread (a read-only call: killed at the 10 s budget, and
    // by stop()). `completion` runs once on the main thread, later, with
    // whether the version gate passed and a one-line result (cliTestSummary).
    // Before start() and after stop() it runs at once with "not running".
    void testCli(std::function<void(bool ok, const std::string &text)> completion);

    // Card 1's requirements: one `doctor --json` with the CLI in use, on Test
    // CLI's runner and lane. `completion` runs once on the main thread,
    // later: `findings` (doctorFindings, the CLI's own path counted as an
    // override when it is one) when it answered, else `error` (a line for
    // doctorFailedCardText). At once with `error` before start() and after
    // stop(), and with kDoctorNoCliText or kDoctorNotListedText in `notRun`
    // (no call) when no CLI is in use or its `version` does not list doctor.
    void doctor(std::function<void(const ServiceDoctorResult &result)> completion);

private:
    void startLoader();
    void volumesChanged();
    void applySettings();
    void relinkIn(Millis delay);
    void postStatusChanged();
    LoadFinishedHandler onMainThread(std::function<void(const LoaderStatus &status)> finished) const;
    CliChoice chosenCli(const IntakeSettings &settings) const;
    CliConfig cliConfig() const;
    // One call for Test CLI's lane; `done` gets there what came of it, or why
    // it was refused.
    void check(CliCommand command, CliCompletion done, std::function<void(const std::string &refusal)> refused);

    const ServiceSystem system_;
    ServiceParts &parts_;

    // Read by start() and again on every change; never on the decorate path.
    IntakeSettings settings_;
    CliChoice cli_;  // chosenCli(settings_): the one CLI everything runs
    std::shared_ptr<IntakeWatcher> watcher_;
    // The watcher's handler reads it too: made before the first stream, gone
    // only after IntakeWatcher::stop.
    std::unique_ptr<IntakeLoader> loader_;
    std::shared_ptr<Lane> checkLane_;
    std::shared_ptr<void> observers_;
    std::map<std::uint64_t, TimerToken> relinks_;  // under way
    std::uint64_t lastRelink_ = 0;
    std::atomic<bool> statusPostQueued_{false};
};

JL_COMPONENT_END
