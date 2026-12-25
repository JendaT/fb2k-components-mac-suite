//
//  IntakeService.h
//  foo_jl_intake
//
//  The component's controller (PLAN.md B3, 3.2): an initquit that owns the
//  loader (IntakeLoader) and wires it to the provider, the configuration
//  and the mount notifications.
//
//  on_init (main thread): installs the IntakeLog console backend, reads the
//  settings once (IntakeConfig), takes the environment snapshot
//  (processEnvironmentSnapshot, main thread only), creates the FSEvents
//  watcher (IntakeWatcher, B4) and starts the loader with the mount table
//  reader (IntakeMounts), the provider as its publish target, the
//  watch_folders setting and the watcher as its watch-set target. It
//  observes NSWorkspaceDidMount/DidUnmountNotification (each one forgets
//  the slow mac-volumes, with one invalidate-all when one was marked,
//  re-reads the mount table, reloads and restarts the watch stream, then
//  reads the share links again 2 s and 10 s later, B11), and starts the
//  first load.
//
//  Title-formatting fields (B13, IntakeFieldProvider): on_init starts the
//  volume seed (fieldsStart) before the loader; every published view goes
//  to fieldsPublishView as well as to the provider; a mount or unmount
//  notification and Refresh re-seed the volume table
//  (fieldsReseedVolumes); on_quit calls fieldsShutdown right after
//  actionsShutdown.
//
//  Settings (B5): the preferences page writes configStore and posts
//  IntakeSettingsDidChangeNotification on the main thread. The service
//  reads every key again (config::load) and applies what changed, with no
//  restart: another CLI to run, bun path or rules folder rebuilds the CLI
//  configuration (a fresh environment snapshot, main thread) and hands it to
//  IntakeLoader::reconfigure, which reloads with `version`; new watched
//  folders go to IntakeLoader::setWatchFolders (a new watch set); new
//  share links (B11) go to IntakeLoader::setShareLinks (read on the loader
//  queue, no CLI call, the last load's keys republished when a link maps
//  differently; no vnode watch: a link re-pointed later is read at the next
//  load start, Refresh or mount event); a new log
//  level applies at once; new row colours (B10, the tint_* keys) go to
//  IntakeLoader::setPalette (the last load rebuilt in them, at most one
//  invalidate-all); confirm_reject and confirm_gc reach the next menu
//  (serviceActionInfo: the ellipsis and the confirmation); auto_scan
//  (B12) goes to autoScanSetEnabled, with one Info line.
//  After every loader status change it posts
//  IntakeStatusDidChangeNotification on the main thread, so the page
//  refreshes its status block while visible (no polling).
//
//  Live updates (B4): a watcher batch (sidecar changes, moved folders,
//  rescans; debounced 1 s) becomes IntakeLoader::reloadForChanges: one
//  coalesced full `status --json`, the fingerprint diff, invalidate-all
//  only on change. The loader hands each watch set over with the FSEvents
//  event id taken before its latest `status` call, so a new stream replays
//  what that call missed instead of reloading once more. A mount or
//  unmount runs remount(), reload(false) and restartWatch(), then relink()
//  2 s and 10 s later (one-shot timers on the main queue, no-ops after
//  on_quit).
//
//  Context actions (B6, IntakeActions): the loader's annotator copies the
//  per-root command errors (IntakeRootErrors) into each load's records
//  before the snapshot is built; a CLI settings change forgets them. The
//  menu reads serviceActionInfo() and a mutating call takes its
//  configuration from serviceMutationConfig(), both on the main thread.
//
//  Automatic income scan (B12, IntakeAutoScanDriver): on_init applies the
//  auto_scan setting before the service starts; the watcher gets
//  autoScanSink as its event sink (every FSEvents callback, on the
//  watcher's queue); the loader's load-finished handler, always installed,
//  hands every load attempt's status to autoScanAfterLoad on the main
//  thread; on_quit calls autoScanShutdown right after actionsShutdown.
//
//  Execute runs (B8): right after the service starts, on_init has
//  IntakeActions scan the cache folder for runs an earlier session left
//  (actionsStartRunScan): a live one is adopted, a dead one finished.
//
//  on_quit, in PLAN.md 3.2 order: removes the observers, stops the watch
//  stream and releases the watcher (no batch reaches the loader after
//  that), sets the cancel flag and kills the read lane
//  (IntakeLoader::shutdown), leaves mutating and execute processes alone
//  (IntakeActions stops handling their results: no refresh, no UI),
//  releases the loader and every service reference it holds, then removes
//  the log backend. The provider keeps working on its own state and still
//  accepts unregister_invalidate_callback.
//
//  The CLI to run (IntakeCliChoice chooseCli) is resolved in one place, at
//  the start and on every settings change: cli_path, else the bundled CLI
//  when use_bundled_cli is on, else none. Everything the component spawns
//  takes it from the CliConfig built here.
//
//  Nothing here runs at static-init time.
//

#pragma once

#import <Foundation/Foundation.h>

#include <functional>
#include <string>

#include "../Core/IntakeCliChoice.h"
#include "../Core/IntakeCommandArgs.h"
#include "intake/IntakeDoctor.h"
#include "intake/IntakeLoadPolicy.h"
#include "../Core/IntakeNames.h"

// Main thread, posted by the preferences page after it wrote a setting.
FOUNDATION_EXPORT NSNotificationName const IntakeSettingsDidChangeNotification;
// Main thread, posted by the service after the loader's status changed.
FOUNDATION_EXPORT NSNotificationName const IntakeStatusDidChangeNotification;

namespace intake JL_HIDDEN {

// Main thread. Starts a load (coalesced with a running one); a no-op
// before on_init and after on_quit. For Refresh (B6) and the preferences
// page (B5). `recheckVersion` runs `version` (and `income`) again first.
// Also forgets the slow mac-volumes (one invalidate-all when one was
// marked), so Refresh brings their tints back, and reads the share links
// at once (B11, serviceRelink). `finished` (optional) runs
// once on the main thread with the loader's status when the load serving
// this request has ended (IntakeLoader::reload), at once with state
// Stopped before on_init and after on_quit; never after on_quit for a
// request still waiting then.
void serviceReload(bool recheckVersion, std::function<void(const LoaderStatus &status)> finished = nullptr);

// Main thread. The post-command refresh (B6 calls it when a command the
// component started exits, PLAN.md 3.5, doc 04 "Refresh and invalidation"):
// one coalesced full `status --json` load with a full member listing (the
// command may have moved or written sidecars anywhere), then the
// fingerprint diff. A no-op before on_init and after on_quit. `finished`
// (optional; the Execute follow-ups wait for it) as for serviceReload: once
// on the main thread with the loader's status when the load serving this
// request has ended, at once with state Stopped before on_init and after
// on_quit, never after on_quit for a request still waiting then. Unlike
// serviceReload it keeps the slow mac-volume marks.
void serviceRefreshAfterCommand(std::function<void(const LoaderStatus &status)> finished = nullptr);

// Main thread. B11: reads the share links again (IntakeLoader::relink):
// no CLI call, a publish only when a link moved, nothing at all while no
// link is configured. A no-op before on_init and
// after on_quit. The service runs it 2 s and 10 s after every mount or
// unmount notification; serviceReload runs it too.
void serviceRelink();

// Main thread. The loader's status line; "Stopped" before on_init and
// after on_quit.
std::string serviceStatusLine();

// Main thread. The loader's status for the preferences page (B5): state,
// CLI version, roots, error and the income folders; state Stopped before
// on_init and after on_quit.
LoaderStatus serviceStatus();

// Main thread. What the context menu needs from the service (B6).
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
ServiceActionInfo serviceActionInfo();

// Main thread. The configuration for a mutating call (B6): the CLI, bun and
// rules settings with a fresh environment snapshot (main thread only), and
// the `cli` version and `commands` flag of the last passing `version`.
// False before on_init, after on_quit and without a CLI to run.
bool serviceMutationConfig(CliConfig &out);

// Main thread. The CLI in the component's own bundle, looked up once. The
// preferences page shows it; whether it runs is the service's choice.
const BundledCli &serviceBundledCli();

// Main thread. "Test CLI" (B5): one `version --json` with the current
// settings, built and run through the CLI runner on a background queue, so
// the CLI and bun path checks never block the main thread (a read-only
// call: killed at the 10 s budget, and on quit). `completion` runs once on
// the main thread, later, with whether the version gate passed and a
// one-line result (cliTestSummary). Before on_init and after on_quit it
// runs at once with "not running".
void serviceTestCli(std::function<void(bool ok, const std::string &text)> completion);

// Main thread. The setup sheet's CLI (doc 04 "Setup", "CLI used"): the
// service's configuration (the same environment snapshot, PATH, bun and
// INTAKE_RULES_DIR as every other command), with the CLI path when one is
// set, else the bundled CLI even while "Use the bundled CLI" is off. False
// with `why` before on_init, after on_quit, and when the bundled CLI is
// missing (kSetupBundledMissingText) or cannot run (chooseCli's reason).
bool serviceSetupConfig(CliConfig &out, std::string &why);

// Main thread. Card 1's requirements: one `doctor --json` with the CLI in
// use, on the Test CLI runner and queue (a read-only call: killed at the
// 10 s budget, and on quit). `completion` runs once on the main thread,
// later: `findings` (doctorFindings, the CLI's own path counted as an
// override when it is one) when it answered, else `error` (a line for
// doctorFailedCardText). At once with `error` before on_init, after on_quit,
// and with kDoctorNoCliText or kDoctorNotListedText in `notRun` (no call)
// when no CLI is in use or its `version` does not list doctor.
struct ServiceDoctorResult {
    std::vector<DoctorFinding> findings;
    std::string error;   // doctor failed or timed out
    std::string notRun;  // no call: the card's line instead
};
void serviceDoctor(std::function<void(const ServiceDoctorResult &result)> completion);

} // namespace intake
