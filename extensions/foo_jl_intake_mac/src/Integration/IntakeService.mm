//
//  IntakeService.mm
//  foo_jl_intake
//

#import "../fb2k_sdk.h"

#import <AppKit/AppKit.h>
#include <CoreServices/CoreServices.h>

#include "IntakeService.h"

#include "IntakeActions.h"
#include "IntakeActivityHub.h"
#include "IntakeAutoScanDriver.h"
#include "intake/fb2k/IntakeConfig.h"
#include "IntakeDecoratorProvider.h"
#include "IntakeFieldProvider.h"
#include "IntakeMounts.h"
#include "intake/fb2k/IntakeNativePath.h"
#include "intake/fb2k/IntakePlatform.h"
#include "IntakeStatusProvider.h"
#include "IntakeTagFlow.h"

#include "../Core/IntakeCliMac.h"
#include "intake/IntakeCommandArgs.h"
#include "../Core/IntakeEnvironment.h"
#include "intake/IntakeDoctor.h"
#include "intake/IntakeErrorMap.h"
#include "../Core/IntakeLoaderServices.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeSetupModel.h"
#include "intake/IntakeTint.h"
#include "intake/IntakeVersionGate.h"
#include "../Core/IntakeWatchStreams.h"

#include <algorithm>
#include <atomic>
#include <ctime>
#include <memory>
#include <mutex>
#include <string>
#include <sys/stat.h>
#include <sys/time.h>

NSNotificationName const IntakeSettingsDidChangeNotification = @"JLIntakeSettingsDidChange";
NSNotificationName const IntakeStatusDidChangeNotification = @"JLIntakeStatusDidChange";

// A class of this component, for +[NSBundle bundleForClass:].
@interface IntakeBundleAnchor : NSObject
@end
@implementation IntakeBundleAnchor
@end

namespace intake JL_HIDDEN {

namespace {

// Hidden option log_file (docs/hidden-options.md): mirror every line that
// reaches the console to a file, so in-app checks can be read without the
// console window. Set once in on_init before the backend is installed.
std::atomic<bool> g_logToFile{false};
std::mutex g_logFileMutex;

const std::string &logFilePath() {
    static const std::string path = [] {
        NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/foobar2000"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        return std::string([dir stringByAppendingPathComponent:@"jl_intake.log"].fileSystemRepresentation);
    }();
    return path;
}

void appendToLogFile(LogLevel level, const char *message) {
    struct timeval tv;
    gettimeofday(&tv, nullptr);
    struct tm local;
    time_t secs = tv.tv_sec;
    localtime_r(&secs, &local);
    char stamp[32];
    strftime(stamp, sizeof(stamp), "%Y-%m-%d %H:%M:%S", &local);
    std::lock_guard<std::mutex> lock(g_logFileMutex);
    if (FILE *f = fopen(logFilePath().c_str(), "a")) {
        fprintf(f, "%s.%03d %s%s\n", stamp, static_cast<int>(tv.tv_usec / 1000),
                level == LogLevel::Error ? "ERROR " : "", message);
        fclose(f);
    }
}

// IntakeLog messages arrive "[intake] "-prefixed, from any thread.
void consoleBackend(LogLevel level, const char *message) {
    if (level == LogLevel::Error) {
        console::error(message);
    } else {
        console::info(message);
    }
    if (g_logToFile.load(std::memory_order_relaxed)) appendToLogFile(level, message);
}

// The loader's status changed (loader queue): one notification on the main
// thread, coalesced while one is still queued.
std::atomic<bool> g_statusPostQueued{false};

void postStatusChanged() {
    if (g_statusPostQueued.exchange(true)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        g_statusPostQueued = false;
        [[NSNotificationCenter defaultCenter] postNotificationName:IntakeStatusDidChangeNotification object:nil];
    });
}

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

class Service {
public:
    explicit Service(const IntakeSettings &settings) : settings_(settings) {
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_autorelease_frequency(
            DISPATCH_QUEUE_SERIAL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM);
        attr = dispatch_queue_attr_make_with_qos_class(attr, QOS_CLASS_USER_INITIATED, 0);
        testQueue_ = dispatch_queue_create("com.foobar2000.intake.cli-test", attr);
    }

    void start() {
        logIgnoredWatchFolders(settings_.ignoredWatchFolders);
        logIgnoredShareLinks(settings_.ignoredShareLinks);
        logPalette(settings_);
        // The handler runs on the watcher's queue; stop() in on_quit clears
        // it (waiting out a running call) before the loader goes, so the raw
        // pointer never outlives the loader.
        IntakeLoader **loaderSlot = &loaderForWatcher_;
        // B12: every FSEvents callback also goes to the auto-scan, on the
        // watcher's queue. It reads only the driver's own snapshot, and
        // stop() clears it together with the handler.
        watcher_ = std::make_shared<IntakeWatcher>(
            watchHostOnMac(),
            [loaderSlot](WatchBatch batch) {
                if (IntakeLoader *loader = *loaderSlot) {
                    loader->reloadForChanges(std::move(batch.directories), batch.rescan);
                }
            },
            WatcherOptions(), [](const std::vector<AutoScanEvent> &events) { autoScanSink(events); });

        cli_ = chosenCli(settings_);
        LoaderSettings ls = loaderSettingsOnMac();
        ls.cli = cliConfig();
        ls.readMounts = [] { return readMountTable(); };
        ls.publish = [](std::shared_ptr<const IntakeView> view, bool invalidateAll, PublishReason reason) {
            // B14: the n/m of running execute and resume runs, from the
            // statuses this view shows (nothing unless a run is tracked).
            activityViewPublished(view);
            // B13: the title-formatting fields read every view too (swapped
            // in on the main thread, refreshed there when they changed).
            fieldsPublishView(view);
            const std::shared_ptr<const IntakeView> published = view;
            providerPublish(std::move(view), invalidateAll, reason == PublishReason::Load);
            // The tag review flow, once the view is the current one: the open
            // window's status, re-reads waiting for a first view (main thread).
            tagFlowViewPublished(published);
        };
        ls.watchFolders = settings_.watchFolders;
        // B11: read at the first load (and every load start), so link-form
        // rows match from the first publish.
        ls.shareLinks = settings_.shareLinks;
        // B10: the row colours reach the rows only through the snapshot's
        // visuals; decorate never reads a setting.
        ls.palette = settings_.palette;
        ls.onStatusChanged = [](const LoaderStatus &) { postStatusChanged(); };
        // B6: per-root command errors reach the records before the snapshot.
        ls.annotateRecords = [](std::vector<IntakeRecord> &records, std::chrono::steady_clock::time_point started) {
            actionsErrorStore().apply(records, started);
        };
        // B12, after every load attempt (loader queue): the auto-scan gets
        // the income entries, and its startup scans after the first Ready
        // load.
        ls.onLoadFinished = [](const LoaderStatus &st) {
            LoaderStatus copy = st;
            dispatch_async(dispatch_get_main_queue(), ^{
                autoScanAfterLoad(copy);
            });
        };
        // Runs on the loader queue; a weak reference, so a watch set handed
        // over while on_quit runs finds the watcher gone (or stopped).
        std::weak_ptr<IntakeWatcher> weakWatcher = watcher_;
        ls.onWatchSet = [weakWatcher](const WatchHandover &handover) {
            std::shared_ptr<IntakeWatcher> watcher = weakWatcher.lock();
            if (!watcher) return;
            if (handover.restart) {
                watcher->restart(handover.sinceEventId);
            } else {
                watcher->setPaths(handover.paths, handover.sinceEventId);
            }
        };
        // Taken before each `status` call: a stream started from it replays
        // what that call may have missed (IntakeWatcher).
        ls.currentEventId = &currentWatchEventId;
        loader_ = std::make_unique<IntakeLoader>(std::move(ls));
        loaderForWatcher_ = loader_.get();

        NSNotificationCenter *center = [[NSWorkspace sharedWorkspace] notificationCenter];
        NSOperationQueue *main = [NSOperationQueue mainQueue];
        mountObserver_ = [center addObserverForName:NSWorkspaceDidMountNotification
                                             object:nil
                                              queue:main
                                         usingBlock:^(NSNotification *) {
                                             volumesChanged();
                                         }];
        unmountObserver_ = [center addObserverForName:NSWorkspaceDidUnmountNotification
                                               object:nil
                                                queue:main
                                           usingBlock:^(NSNotification *) {
                                               volumesChanged();
                                           }];
        // Removed in stop(), before the service is deleted.
        Service *service = this;
        settingsObserver_ = [[NSNotificationCenter defaultCenter] addObserverForName:IntakeSettingsDidChangeNotification
                                                                              object:nil
                                                                               queue:main
                                                                          usingBlock:^(NSNotification *) {
                                                                              service->applySettings();
                                                                          }];

        loader_->reload(true);
    }

    void stop() {
        NSNotificationCenter *center = [[NSWorkspace sharedWorkspace] notificationCenter];
        if (mountObserver_) [center removeObserver:mountObserver_];
        if (unmountObserver_) [center removeObserver:unmountObserver_];
        mountObserver_ = nil;
        unmountObserver_ = nil;
        if (settingsObserver_) [[NSNotificationCenter defaultCenter] removeObserver:settingsObserver_];
        settingsObserver_ = nil;
        testRunner_->closeReadLane();  // a running Test CLI call is killed, none starts
        if (watcher_) {
            watcher_->stop();  // no batch reaches the loader after this
            watcher_.reset();
        }
        loaderForWatcher_ = nullptr;
        if (loader_) {
            loader_->shutdown();  // cancel flag, then the read lane is killed
            loader_.reset();
        }
    }

    void reload(bool recheckVersion, std::function<void(const LoaderStatus &)> finished) {
        // Refresh is the user's way back from a volume the guard marked.
        if (resetSlowVolumes("refresh")) providerInvalidateAll();
        // And the fields' volume table is read again (B13).
        fieldsReseedVolumes("refresh");
        if (!loader_) {
            if (finished) finished(status());
            return;
        }
        // B11: the share links at once, even when this reload waits behind
        // a running load (whose start read them before the re-point).
        loader_->relink();
        loader_->reload(recheckVersion, onMainThread(std::move(finished)));
    }

    void refreshAfterCommand(std::function<void(const LoaderStatus &)> finished) {
        if (!loader_) {
            if (finished) finished(status());
            return;
        }
        loader_->reload(false, onMainThread(std::move(finished)));
    }

    // A load-finished handler (loader queue) that hands the status to
    // `finished` on the main thread; empty for an empty one.
    static LoadFinishedHandler onMainThread(std::function<void(const LoaderStatus &)> finished) {
        if (!finished) return LoadFinishedHandler();
        return [finished](const LoaderStatus &st) {
            std::function<void(const LoaderStatus &)> done = finished;
            LoaderStatus copy = st;
            dispatch_async(dispatch_get_main_queue(), ^{
                done(copy);
            });
        };
    }

    // B11 (serviceRelink): no CLI call.
    void relink() {
        if (loader_) loader_->relink();
    }

    std::string statusLine() const { return loader_ ? loader_->statusLine() : std::string("Stopped"); }

    LoaderStatus status() const {
        if (loader_) return loader_->status();
        LoaderStatus stopped;
        stopped.state = LoaderState::Stopped;
        return stopped;
    }

    // Main thread: the page wrote a setting. Applies what changed (see
    // IntakeService.h).
    void applySettings() {
        if (!loader_) return;
        IntakeSettings next = config::load();
        if (next.logLevel != settings_.logLevel) {
            setLogLevel(next.logLevel);
            logInfo("log level " + std::to_string(next.logLevel));
        }
        CliChoice cli = chosenCli(next);
        const bool cliChanged = !(cli == cli_) || next.bunPath != settings_.bunPath ||
                                next.rulesDir != settings_.rulesDir;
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
        if (cliChanged) actionsErrorStore().clearAll();
        if (watchChanged) {
            logIgnoredWatchFolders(settings_.ignoredWatchFolders);
            loader_->setWatchFolders(settings_.watchFolders);
        }
        if (shareLinksChanged) {
            // B11: read on the loader queue, no CLI call; a changed table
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
            autoScanSetEnabled(settings_.autoScan);
        }
        if (cliChanged) loader_->reconfigure(cliConfig());
    }

    // Main thread (see serviceTestCli).
    void testCli(std::function<void(bool, const std::string &)> completion) {
        // The page saved its fields just before: test what is stored, even
        // if that notification has not been handled yet (a no-op when it
        // has).
        applySettings();
        // The environment snapshot is main-thread only; everything after it
        // runs on testQueue_: building the call stats the CLI and bun paths
        // (IntakeCommandArgs), which may lie on a share that stalls.
        auto config = std::make_shared<CliConfig>(cliConfig());
        std::shared_ptr<ProcessRunner> runner = testRunner_;
        dispatch_queue_t queue = testQueue_;
        dispatch_async(queue, ^{
            auto report = [completion](bool ok, const std::string &text) {
                // Local copies: the main-queue block copies them in.
                std::function<void(bool, const std::string &)> done = completion;
                std::string message = text;
                dispatch_async(dispatch_get_main_queue(), ^{
                    done(ok, message);
                });
            };
            CliRequest request;
            request.command = CliCommand::Version;
            CliRunOptions options;
            std::string refusal;
            const bool started = startCliCommand(
                *runner, *config, request, options, queue, nullptr,
                [report](CliResult &&result) {
                    // testQueue_: parse here, report on main.
                    logCliResult(result);
                    VersionGateResult gate;
                    if (result.envelope.outcome == CliOutcome::Ok ||
                        result.envelope.outcome == CliOutcome::Partial) {
                        gate = checkVersionGate(result.envelope.data);
                    }
                    const CliTestSummary summary = cliTestSummary(result.envelope, gate);
                    logInfo(std::string("Test CLI: ") + summary.text);
                    report(summary.ok, summary.text);
                },
                &refusal);
            if (!started) report(false, "refused: " + refusal);
        });
    }

    // Main thread (see serviceSetupConfig).
    bool setupConfig(CliConfig &out, std::string &why) const {
        CliConfig c = cliConfig();
        if (settings_.cliPath.empty()) {
            const BundledCli &bundled = serviceBundledCli();
            struct stat st;
            if (bundled.path.empty() || lstat(bundled.path.c_str(), &st) != 0) {
                why = kSetupBundledMissingText;
                return false;
            }
            const CliChoice choice = chooseCli(std::string(), true, bundled.path);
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

    // Main thread (see serviceDoctor).
    void doctor(std::function<void(const ServiceDoctorResult &)> completion) {
        ServiceDoctorResult notRun;
        if (!loader_) {
            notRun.error = "not running";
            completion(notRun);
            return;
        }
        if (cli_.path.empty()) {
            notRun.notRun = kDoctorNoCliText;
            completion(notRun);
            return;
        }
        const CliVersionInfo info = loader_->status().cliInfo;
        if (!cliSupportsCommand(info, CliCommand::Doctor)) {
            notRun.notRun = kDoctorNotListedText;
            completion(notRun);
            return;
        }
        const bool overrideCli = cli_.source == CliSource::Override;
        auto config = std::make_shared<CliConfig>(cliConfig());
        std::shared_ptr<ProcessRunner> runner = testRunner_;
        dispatch_queue_t queue = testQueue_;
        dispatch_async(queue, ^{
            auto report = [completion](const ServiceDoctorResult &result) {
                std::function<void(const ServiceDoctorResult &)> done = completion;
                auto shared = std::make_shared<ServiceDoctorResult>(result);
                dispatch_async(dispatch_get_main_queue(), ^{
                    done(*shared);
                });
            };
            CliRequest request;
            request.command = CliCommand::Doctor;
            CliRunOptions options;
            std::string refusal;
            const bool started = startCliCommand(
                *runner, *config, request, options, queue, nullptr,
                [report, overrideCli](CliResult &&result) {
                    logCliResult(result);
                    ServiceDoctorResult out;
                    const EnvelopeResult &env = result.envelope;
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
                    report(out);
                },
                &refusal);
            if (!started) {
                ServiceDoctorResult out;
                out.error = refusal;
                report(out);
            }
        });
    }

    // Main thread (serviceActionInfo).
    ServiceActionInfo actionInfo() const {
        ServiceActionInfo info;
        info.running = loader_ != nullptr;
        info.cliConfigured = !cli_.path.empty();
        info.confirmReject = settings_.confirmReject;
        info.confirmGc = settings_.confirmGc;
        info.incomeFolders = settings_.watchFolders;
        if (loader_) {
            const LoaderStatus st = loader_->status();
            info.cli = st.cliInfo;
            for (const IncomeFolder &f : st.incomeFolders) {
                if (std::find(info.incomeFolders.begin(), info.incomeFolders.end(), f.path) == info.incomeFolders.end()) {
                    info.incomeFolders.push_back(f.path);
                }
            }
        }
        return info;
    }

    // Main thread (serviceMutationConfig).
    bool mutationConfig(CliConfig &out) const {
        if (!loader_ || cli_.path.empty()) return false;
        out = cliConfig();
        const LoaderStatus st = loader_->status();
        out.cliVersion = st.cliInfo.cli;
        out.cliListsCommands = st.cliInfo.hasCommands;
        return true;
    }

    // A volume came or went: the share may have mounted after startup
    // (`status` skips missing income folders) or one alias may be gone.
    static void volumesChanged();

private:
    static CliChoice chosenCli(const IntakeSettings &settings) {
        return chooseCli(settings.cliPath, settings.useBundledCli, serviceBundledCli().path);
    }

    // Main thread: the CLI settings with a fresh environment snapshot.
    CliConfig cliConfig() const {
        CliConfig c;
        c.cliPath = cli_.path;
        c.cliSource = cli_.source;
        c.noCliReason = cli_.reason;
        c.bunPath = settings_.bunPath;
        c.rulesDir = settings_.rulesDir;
        c.baseEnvironment = processEnvironmentSnapshot();  // main thread only
        return c;
    }

    // Read in on_init and again on every settings notification (main
    // thread); never on the decorate path.
    IntakeSettings settings_;
    CliChoice cli_;  // chosenCli(settings_): the one CLI everything runs
    std::shared_ptr<IntakeWatcher> watcher_;
    std::unique_ptr<IntakeLoader> loader_;
    IntakeLoader *loaderForWatcher_ = nullptr;  // read by the watcher's handler
    id mountObserver_ = nil;
    id unmountObserver_ = nil;
    id settingsObserver_ = nil;
    // Test CLI only; its read lane closes in stop(). Shared with the blocks
    // on testQueue_, which may still run after the service is deleted.
    std::shared_ptr<ProcessRunner> testRunner_ = std::make_shared<ProcessRunner>();
    dispatch_queue_t testQueue_ = nil;
};

Service *g_service = nullptr;  // main thread only

// B11: the mount agent re-points a share link after the share mounts or
// unmounts, often after the notification has arrived. A one-shot relink on
// the main queue `seconds` later catches that; it is a no-op once on_quit
// has run (serviceRelink checks g_service) and publishes nothing when no
// link moved.
void scheduleRelink(int64_t seconds) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, seconds * static_cast<int64_t>(NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       serviceRelink();
                   });
}

void Service::volumesChanged() {
    // Rows of a volume the guard marked were answered empty and the host
    // cached that; a reload that finds nothing changed would not repaint
    // them.
    if (resetSlowVolumes("mount change")) providerInvalidateAll();
    // The fields' volume ids follow the mounts (B13).
    fieldsReseedVolumes("mount change");
    if (g_service == nullptr || !g_service->loader_) return;
    g_service->loader_->remount();
    g_service->loader_->reload(false);
    // A stream created while a watched share was absent (or present) is
    // replaced (the remount may also hand over a new set), from the event id
    // of that reload's `status` call when it already started, else from now;
    // the reload is the only `status` this costs.
    g_service->loader_->restartWatch();
    // B11: the remount and the reload's start read the links now; these
    // see where the agent points them once it has caught up.
    scheduleRelink(2);
    scheduleRelink(10);
}

class intake_initquit : public initquit {
public:
    void on_init() override {
        const IntakeSettings settings = config::load();
        g_logToFile = settings.logFile;
        setLogBackend(consoleBackend);
        setLogLevel(settings.logLevel);
        providerSetStatsEnabled(settings.decorStats);
        if (settings.decorStats) logUnfiltered(LogLevel::Info, "decor_stats on: one line per decorate batch");
        // B14: the status provider follows the activity model before
        // anything can begin an activity (the run scan below adopts runs).
        statusProviderStart();
        // B13: the fields' volume table is seeded off the main thread, so
        // it is usually ready before the first load is.
        fieldsStart();
        // B12: before the first load, which may start the startup scans.
        autoScanSetEnabled(settings.autoScan);
        if (!settings.autoScan) logDebug("auto-scan: off (foo_jl_intake.auto_scan is 0)");
        g_service = new Service(settings);
        g_service->start();
        // B8: adopt or finish execute runs an earlier session left behind
        // (on the mutation queue; no mutating call starts until it is done).
        actionsStartRunScan();
    }

    void on_quit() override {
        actionsShutdown();  // results of running mutating calls are dropped from here on
        autoScanShutdown(); // no auto-scan is scheduled or started from here on
        fieldsShutdown();   // no field refresh or seed from here on; the fields keep answering
        if (g_service != nullptr) {
            g_service->stop();
            delete g_service;
            g_service = nullptr;
        }
        providerSetStatsEnabled(false);
        setLogBackend(nullptr);
    }
};

FB2K_SERVICE_FACTORY(intake_initquit);

} // anonymous namespace

void serviceReload(bool recheckVersion, std::function<void(const LoaderStatus &status)> finished) {
    if (g_service != nullptr) {
        g_service->reload(recheckVersion, std::move(finished));
    } else if (finished) {
        finished(serviceStatus());
    }
}

void serviceRefreshAfterCommand(std::function<void(const LoaderStatus &status)> finished) {
    if (g_service != nullptr) {
        g_service->refreshAfterCommand(std::move(finished));
    } else if (finished) {
        finished(serviceStatus());
    }
}

void serviceRelink() {
    if (g_service != nullptr) g_service->relink();
}

std::string serviceStatusLine() {
    return g_service != nullptr ? g_service->statusLine() : std::string("Stopped");
}

LoaderStatus serviceStatus() {
    if (g_service != nullptr) return g_service->status();
    LoaderStatus stopped;
    stopped.state = LoaderState::Stopped;
    return stopped;
}

ServiceActionInfo serviceActionInfo() {
    if (g_service != nullptr) return g_service->actionInfo();
    return ServiceActionInfo();
}

bool serviceMutationConfig(CliConfig &out) {
    return g_service != nullptr && g_service->mutationConfig(out);
}

const BundledCli &serviceBundledCli() {
    static const BundledCli cli = [] {
        const char *dir = [NSBundle bundleForClass:[IntakeBundleAnchor class]].bundlePath.fileSystemRepresentation;
        return bundledCliIn(dir != nullptr ? std::string(dir) : std::string());
    }();
    return cli;
}

bool serviceSetupConfig(CliConfig &out, std::string &why) {
    if (g_service == nullptr) {
        why = "Intake is not running.";
        return false;
    }
    return g_service->setupConfig(out, why);
}

void serviceDoctor(std::function<void(const ServiceDoctorResult &result)> completion) {
    if (!completion) return;
    if (g_service == nullptr) {
        ServiceDoctorResult out;
        out.error = "not running";
        completion(out);
        return;
    }
    g_service->doctor(std::move(completion));
}

void serviceTestCli(std::function<void(bool ok, const std::string &text)> completion) {
    if (!completion) return;
    if (g_service == nullptr) {
        completion(false, "not running");
        return;
    }
    g_service->testCli(std::move(completion));
}

} // namespace intake

JL_COMPONENT_BEGIN(intake)

std::chrono::steady_clock::time_point steadyNow() {
    return std::chrono::steady_clock::now();
}

JL_COMPONENT_END
