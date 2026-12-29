//
//  IntakeService.cpp
//  foo_jl_intake
//

#include "intake/IntakeService.h"

#include <algorithm>
#include <chrono>
#include <utility>

#include "intake/IntakeErrorMap.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeSetupModel.h"
#include "intake/IntakeTint.h"
#include "intake/IntakeVersionGate.h"

JL_COMPONENT_BEGIN(intake)

namespace {

constexpr const char *kNotRunning = "not running";

void logIgnoredWatchFolders(const std::vector<std::string> &ignored) {
    for (const std::string &line : ignored) {
        logInfo("watch_folders: ignoring \"" + line + "\" (not an absolute path)");
    }
}

void logIgnoredShareLinks(const std::vector<std::string> &ignored) {
    for (const std::string &line : ignored) {
        logInfo("share_links: ignoring \"" + line + "\" (not an absolute path)");
    }
}

// B10: the tint_* keys that are not 0 or a colour (each falls back to its
// default), then the colours that differ from the defaults.
void logPalette(const IntakeSettings &settings) {
    for (const std::string &problem : settings.tintProblems) logDebug(problem);
    const std::string changes = describePaletteChanges(settings.palette);
    if (!changes.empty()) logDebug("row colours: " + changes + "; the rest default");
}

ServiceDoctorResult doctorResult(const EnvelopeResult &env, bool overrideCli) {
    ServiceDoctorResult out;
    DoctorData data;
    std::string why;
    if (env.outcome == CliOutcome::Ok && parseDoctorData(env.data, data, why)) {
        out.findings = doctorFindings(data, overrideCli);
    } else if (env.outcome == CliOutcome::Ok) {
        out.error = why;
    } else if (!env.errors.empty()) {
        out.error = renderError(env.errors.front());
    } else {
        out.error = env.detail.empty() ? std::string("the CLI gave no answer") : env.detail;
    }
    return out;
}

} // anonymous namespace

IntakeService::IntakeService(ServiceSystem system, ServiceParts &parts)
    : system_(std::move(system)), parts_(parts) {}

void IntakeService::start() {
    settings_ = parts_.settings();
    parts_.openLog(settings_.logFile);
    setLogLevel(settings_.logLevel);
    parts_.setDecorStats(settings_.decorStats);
    if (settings_.decorStats) logUnfiltered(LogLevel::Info, "decor_stats on: one line per decorate batch");
    // B14: the status provider follows the activity model before anything
    // can begin an activity (the run scan below adopts runs).
    parts_.startStatusLine();
    // B13: the fields' volume table is seeded off the main thread, so it is
    // usually ready before the first load is.
    parts_.startFields();
    // B12: before the first load, which may start the startup scans.
    parts_.autoScanEnabled(settings_.autoScan);
    if (!settings_.autoScan) logDebug("auto-scan: off (foo_jl_intake.auto_scan is 0)");
    startLoader();
    // B8: adopt or finish execute runs an earlier session left behind (on the
    // mutation queue; no mutating call starts until it is done).
    parts_.startRunScan();
}

void IntakeService::startLoader() {
    logIgnoredWatchFolders(settings_.ignoredWatchFolders);
    logIgnoredShareLinks(settings_.ignoredShareLinks);
    logPalette(settings_);
    // Both run on the watcher's lane; stop() clears them (waiting out a
    // running call) before the loader goes.
    watcher_ = std::make_shared<IntakeWatcher>(
        system_.watch,
        [this](WatchBatch batch) {
            if (loader_) loader_->reloadForChanges(std::move(batch.directories), batch.rescan);
        },
        WatcherOptions(), [this](const std::vector<AutoScanEvent> &events) { parts_.autoScanEvents(events); });

    cli_ = chosenCli(settings_);
    LoaderSettings ls = system_.loader;
    ls.cli = cliConfig();
    ls.publish = [this](std::shared_ptr<const IntakeView> view, bool invalidateAll, PublishReason reason) {
        parts_.publish(std::move(view), invalidateAll, reason);
    };
    ls.watchFolders = settings_.watchFolders;
    // B11: read at the first load (and every load start), so link-form rows
    // match from the first publish.
    ls.shareLinks = settings_.shareLinks;
    // B10: the row colours reach the rows only through the snapshot's
    // visuals; decorate never reads a setting.
    ls.palette = settings_.palette;
    ls.onStatusChanged = [this](const LoaderStatus &) { postStatusChanged(); };
    // B6: per-root command errors reach the records before the snapshot.
    ls.annotateRecords = [this](std::vector<IntakeRecord> &records, std::chrono::steady_clock::time_point started) {
        parts_.annotate(records, started);
    };
    // B12, after every load attempt: the auto-scan gets the income entries,
    // and its startup scans after the first Ready load.
    ls.onLoadFinished = [this](const LoaderStatus &st) {
        system_.executor->postMain([this, st] { parts_.autoScanAfterLoad(st); });
    };
    // Runs on the loader's lane; a weak reference, so a watch set handed over
    // while stop() runs finds the watcher gone (or stopped).
    ls.onWatchSet = [weak = std::weak_ptr<IntakeWatcher>(watcher_)](const WatchHandover &handover) {
        const std::shared_ptr<IntakeWatcher> watcher = weak.lock();
        if (!watcher) return;
        if (handover.restart) {
            watcher->restart(handover.sinceEventId);
        } else {
            watcher->setPaths(handover.paths, handover.sinceEventId);
        }
    };
    loader_ = std::make_unique<IntakeLoader>(std::move(ls));
    observers_ = system_.observe([this] { volumesChanged(); }, [this] { applySettings(); });
    checkLane_ = system_.executor->makeLane("com.foobar2000.intake.cli-test", Priority::UserInitiated);
    loader_->reload(true);
}

void IntakeService::stop() {
    parts_.stopActions();   // results of running mutating calls are dropped from here on
    parts_.stopAutoScan();  // no auto-scan is scheduled or started from here on
    parts_.stopFields();    // no field refresh or seed from here on; the fields keep answering
    observers_.reset();
    relinks_.clear();
    system_.checks->closeReadLane();  // a running Test CLI call is killed, none starts
    if (watcher_) {
        watcher_->stop();  // no batch reaches the loader after this
        watcher_.reset();
    }
    if (loader_) {
        loader_->shutdown();  // cancel flag, then the read lane is killed
        loader_.reset();
    }
    parts_.setDecorStats(false);
    parts_.closeLog();
}

// The loader's lane. One call while one is still queued.
void IntakeService::postStatusChanged() {
    if (statusPostQueued_.exchange(true)) return;
    system_.executor->postMain([this] {
        statusPostQueued_ = false;
        system_.statusChanged();
    });
}

// A load-finished handler (the loader's lane) that hands the status to
// `finished` on the main thread; empty for an empty one.
LoadFinishedHandler IntakeService::onMainThread(std::function<void(const LoaderStatus &)> finished) const {
    if (!finished) return LoadFinishedHandler();
    return [executor = system_.executor, finished = std::move(finished)](const LoaderStatus &st) {
        executor->postMain([finished, st] { finished(st); });
    };
}

void IntakeService::reload(bool recheckVersion, std::function<void(const LoaderStatus &)> finished) {
    if (!loader_) {
        if (finished) finished(status());
        return;
    }
    // Refresh is the user's way back from a volume the guard marked.
    if (parts_.forgetSlowVolumes("refresh")) parts_.invalidateRows();
    // And the fields' volume table is read again (B13).
    parts_.reseedFieldVolumes("refresh");
    // B11: the share links at once, even when this reload waits behind a
    // running load (whose start read them before the re-point).
    loader_->relink();
    loader_->reload(recheckVersion, onMainThread(std::move(finished)));
}

void IntakeService::refreshAfterCommand(std::function<void(const LoaderStatus &)> finished) {
    if (!loader_) {
        if (finished) finished(status());
        return;
    }
    loader_->reload(false, onMainThread(std::move(finished)));
}

void IntakeService::relink() {
    if (loader_) loader_->relink();
}

std::string IntakeService::statusLine() const {
    return loader_ ? loader_->statusLine() : std::string("Stopped");
}

LoaderStatus IntakeService::status() const {
    if (loader_) return loader_->status();
    LoaderStatus stopped;
    stopped.state = LoaderState::Stopped;
    return stopped;
}

// The mount agent re-points a share link after the share mounts or unmounts,
// often after the system has told of it. A relink some seconds later catches
// that; it publishes nothing when no link moved.
void IntakeService::relinkIn(Millis delay) {
    const std::uint64_t id = ++lastRelink_;
    relinks_[id] = system_.executor->after(delay, [this, id] {
        relink();
        relinks_.erase(id);
    });
}

// The share may have mounted after startup (`status` skips missing income
// folders) or one alias may be gone.
void IntakeService::volumesChanged() {
    // Rows of a volume the guard marked were answered empty and the host
    // cached that; a reload that finds nothing changed would not repaint
    // them.
    if (parts_.forgetSlowVolumes("mount change")) parts_.invalidateRows();
    // The fields' volume ids follow the mounts (B13).
    parts_.reseedFieldVolumes("mount change");
    if (!loader_) return;
    loader_->remount();
    loader_->reload(false);
    // A stream created while a watched share was absent (or present) is
    // replaced (the remount may also hand over a new set), from the event id
    // of that reload's `status` call when it already started, else from now;
    // the reload is the only `status` this costs (with `income` before it,
    // for the folders that exist now).
    loader_->restartWatch();
    // B11: the remount and the reload's start read the links now; these see
    // where the agent points them once it has caught up.
    relinkIn(Millis(2000));
    relinkIn(Millis(10000));
}

void IntakeService::applySettings() {
    if (!loader_) return;
    IntakeSettings next = parts_.settings();
    if (next.logLevel != settings_.logLevel) {
        setLogLevel(next.logLevel);
        logInfo("log level " + std::to_string(next.logLevel));
    }
    CliChoice cli = chosenCli(next);
    const bool cliChanged = !(cli == cli_) || next.bunPath != settings_.bunPath || next.rulesDir != settings_.rulesDir;
    const bool watchChanged = next.watchFolders != settings_.watchFolders;
    const bool shareLinksChanged = next.shareLinks != settings_.shareLinks;
    const bool paletteChanged = !(next.palette == settings_.palette);
    const bool tintProblemsChanged = next.tintProblems != settings_.tintProblems;
    const bool autoScanChanged = next.autoScan != settings_.autoScan;
    // Hidden options (decor_stats, log_file) keep their startup values.
    next.decorStats = settings_.decorStats;
    next.logFile = settings_.logFile;
    settings_ = std::move(next);
    cli_ = std::move(cli);
    // Another CLI or rules folder: the errors of the old one say nothing.
    if (cliChanged) parts_.forgetRootErrors();
    if (watchChanged) {
        logIgnoredWatchFolders(settings_.ignoredWatchFolders);
        loader_->setWatchFolders(settings_.watchFolders);
    }
    if (shareLinksChanged) {
        // B11: read on the loader's lane, no CLI call; a changed table
        // republishes the last load's keys.
        logIgnoredShareLinks(settings_.ignoredShareLinks);
        loader_->setShareLinks(settings_.shareLinks);
    }
    // One rebuild and at most one invalidate-all per colour change.
    if (paletteChanged || tintProblemsChanged) logPalette(settings_);
    if (paletteChanged) loader_->setPalette(settings_.palette);
    if (autoScanChanged) {
        // B12: off drops the pending scans (a running one finishes); on
        // starts nothing until the next new file.
        logInfo(settings_.autoScan ? "auto-scan on: new files in an income folder are scanned"
                                   : "auto-scan off: income folders are no longer scanned automatically");
        parts_.autoScanEnabled(settings_.autoScan);
    }
    if (cliChanged) loader_->reconfigure(cliConfig());
}

void IntakeService::check(CliCommand command, CliCompletion done,
                          std::function<void(const std::string &refusal)> refused) {
    // The environment snapshot belongs on the main thread. Everything after
    // it doesn't: building the call looks at the CLI and bun paths
    // (IntakeCommandArgs), which may lie on a share that stalls.
    checkLane_->post([lane = checkLane_, processes = system_.checks, host = system_.loader.host, config = cliConfig(),
                      command, done = std::move(done), refused = std::move(refused)] {
        CliRequest request;
        request.command = command;
        std::string refusal;
        const auto logged = [done](CliResult &&result) {
            logCliResult(result);
            done(std::move(result));
        };
        if (!startCliCommand(*processes, host, config, request, CliRunOptions(), lane, nullptr, logged, &refusal)) {
            refused(refusal);
        }
    });
}

void IntakeService::testCli(std::function<void(bool, const std::string &)> completion) {
    if (!completion) return;
    if (!loader_) {
        completion(false, kNotRunning);
        return;
    }
    // The page saved its fields just before: test what is stored, even if
    // that notice has not been handled yet (nothing happens when it has).
    applySettings();
    const auto report = [executor = system_.executor, completion = std::move(completion)](bool ok, const std::string &text) {
        executor->postMain([completion, ok, text] { completion(ok, text); });
    };
    check(
        CliCommand::Version,
        [report](CliResult &&result) {
            VersionGateResult gate;
            if (result.envelope.outcome == CliOutcome::Ok || result.envelope.outcome == CliOutcome::Partial) {
                gate = checkVersionGate(result.envelope.data);
            }
            const CliTestSummary summary = cliTestSummary(result.envelope, gate);
            logInfo(std::string("Test CLI: ") + summary.text);
            report(summary.ok, summary.text);
        },
        [report](const std::string &refusal) { report(false, "refused: " + refusal); });
}

void IntakeService::doctor(std::function<void(const ServiceDoctorResult &)> completion) {
    if (!completion) return;
    ServiceDoctorResult notRun;
    if (!loader_) {
        notRun.error = kNotRunning;
    } else if (cli_.path.empty()) {
        notRun.notRun = kDoctorNoCliText;
    } else if (!cliSupportsCommand(loader_->status().cliInfo, CliCommand::Doctor)) {
        notRun.notRun = kDoctorNotListedText;
    }
    if (!notRun.error.empty() || !notRun.notRun.empty()) {
        completion(notRun);
        return;
    }
    const auto report = [executor = system_.executor, completion = std::move(completion)](const ServiceDoctorResult &result) {
        executor->postMain([completion, result] { completion(result); });
    };
    check(
        CliCommand::Doctor,
        [report, overrideCli = cli_.source == CliSource::Override](CliResult &&result) {
            report(doctorResult(result.envelope, overrideCli));
        },
        [report](const std::string &refusal) {
            ServiceDoctorResult out;
            out.error = refusal;
            report(out);
        });
}

bool IntakeService::setupConfig(CliConfig &out, std::string &why) const {
    if (!loader_) {
        why = "Intake is not running.";
        return false;
    }
    CliConfig c = cliConfig();
    if (settings_.cliPath.empty()) {
        const BundledCli &bundled = system_.bundled;
        if (bundled.path.empty() || !system_.exists(bundled.path)) {
            why = kSetupBundledMissingText;
            return false;
        }
        const CliChoice choice = chooseCli(std::string(), true, bundled.path, system_.checkBundled);
        if (choice.path.empty()) {
            why = choice.reason;
            return false;
        }
        c.cliPath = choice.path;
        c.cliSource = choice.source;
        c.noCliReason.clear();
    } else if (c.cliPath.empty()) {
        why = c.noCliReason;
        return false;
    }
    out = c;
    return true;
}

ServiceActionInfo IntakeService::actionInfo() const {
    ServiceActionInfo info;
    if (!loader_) return info;
    info.running = true;
    info.cliConfigured = !cli_.path.empty();
    info.confirmReject = settings_.confirmReject;
    info.confirmGc = settings_.confirmGc;
    info.incomeFolders = settings_.watchFolders;
    const LoaderStatus st = loader_->status();
    info.cli = st.cliInfo;
    for (const IncomeFolder &f : st.incomeFolders) {
        if (std::ranges::find(info.incomeFolders, f.path) == info.incomeFolders.end()) info.incomeFolders.push_back(f.path);
    }
    return info;
}

bool IntakeService::mutationConfig(CliConfig &out) const {
    if (!loader_ || cli_.path.empty()) return false;
    out = cliConfig();
    const LoaderStatus st = loader_->status();
    out.cliVersion = st.cliInfo.cli;
    out.cliListsCommands = st.cliInfo.hasCommands;
    return true;
}

CliChoice IntakeService::chosenCli(const IntakeSettings &settings) const {
    return chooseCli(settings.cliPath, settings.useBundledCli, system_.bundled.path, system_.checkBundled);
}

// The CLI settings with a fresh environment snapshot.
CliConfig IntakeService::cliConfig() const {
    CliConfig c;
    c.cliPath = cli_.path;
    c.cliSource = cli_.source;
    c.noCliReason = cli_.reason;
    c.bunPath = settings_.bunPath;
    c.rulesDir = settings_.rulesDir;
    c.baseEnvironment = system_.environment();
    return c;
}

JL_COMPONENT_END
