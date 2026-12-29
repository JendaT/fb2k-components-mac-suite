//
//  IntakeLoader.cpp
//  foo_jl_intake
//

#include "intake/IntakeLoader.h"

#include "intake/IntakeCapabilities.h"
#include "intake/IntakeIncome.h"
#include "intake/IntakeLog.h"
#include "intake/IntakePath.h"
#include "intake/IntakeStatusModel.h"
#include "intake/IntakeSwapPlanner.h"
#include "intake/IntakeVersionGate.h"
#include "common/Numbers.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <mutex>
#include <unordered_map>
#include <unordered_set>

JL_COMPONENT_BEGIN(intake)

namespace {

using TimePoint = std::chrono::steady_clock::time_point;

// Before the tries after a first load that timed out; the last one repeats.
constexpr Millis kFirstLoadRetries[] = {Millis(15000), Millis(60000), Millis(300000)};

std::string secondsText(double seconds) {
    return num::fixed(seconds, 2) + " s";
}

bool sameMountEntries(const std::vector<MountEntry> &a, const std::vector<MountEntry> &b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); i++) {
        if (a[i].mountPoint != b[i].mountPoint || a[i].source != b[i].source || a[i].fsType != b[i].fsType ||
            a[i].local != b[i].local) {
            return false;
        }
    }
    return true;
}

void appendUnique(std::vector<std::string> &into, const std::vector<std::string> &from) {
    for (const std::string &s : from) {
        if (std::find(into.begin(), into.end(), s) == into.end()) into.push_back(s);
    }
}

// The parent folder of every root, lexically clean, sorted, each once.
std::vector<std::string> rootFoldersOf(const std::shared_ptr<const IntakeSnapshot> &snapshot, path::Style style) {
    std::vector<std::string> out;
    if (!snapshot) return out;
    out.reserve(snapshot->size());
    for (const IntakeRecord &rec : snapshot->records()) {
        std::string parent = parentDirectory(lexicalAbsolutePath(rec.rootPath, style), style);
        if (!parent.empty()) out.push_back(std::move(parent));
    }
    std::sort(out.begin(), out.end());
    out.erase(std::unique(out.begin(), out.end()), out.end());
    return out;
}

const char *stopName(MemberLoadStop stop) {
    switch (stop) {
        case MemberLoadStop::None: return "none";
        case MemberLoadStop::Cancelled: return "cancelled";
        case MemberLoadStop::Deadline: return "deadline";
        case MemberLoadStop::ShareUnreachable: return "share unreachable";
    }
    return "unknown";
}

} // anonymous namespace

struct IntakeLoader::Impl : std::enable_shared_from_this<IntakeLoader::Impl> {
    explicit Impl(LoaderSettings s)
        : settings(std::move(s)), style(settings.host.style),
          lane(settings.executor->makeLane("com.foobar2000.intake.loader", Priority::Utility)) {}

    LoaderSettings settings;     // settings.cli is touched on the lane only
    const path::Style style;
    const std::shared_ptr<Lane> lane;
    std::atomic<bool> stopped{false};  // also the member load's cancel flag

    // Lane only.
    // Bumped by reconfigure(): a CLI result or timer of an older generation
    // belongs to the previous settings and is discarded.
    uint64_t generation = 0;
    bool loading = false;
    bool again = false;
    bool againRecheck = false;
    bool needVersion = true;
    bool needIncome = false;  // a volume came or went since the last `income` call
    bool everLoaded = false;
    bool gateFailed = false;  // the last `version` that answered failed the gate
    bool mountsRead = false;
    bool notConfiguredLogged = false;
    std::shared_ptr<const MountAliases> aliases = MountAliases::none();
    std::shared_ptr<const IntakeSnapshot> lastGood;  // the last successful load (keys rebuilt on remount)
    std::shared_ptr<const IntakeView> published;
    TimePoint loadStart;

    // B4, lane only.
    std::vector<MountEntry> mountEntries;     // the last table read (remount or watch set)
    std::vector<std::string> incomePaths;     // the last good `income` call
    std::vector<IncomeFolder> incomeFolders;  // the same call, for the status (B5)
    bool incomeOffered = false;               // the last passing `version` listed `income`
    std::string incomeError;                  // why the last `income` call failed; "" after a good one
    std::unordered_set<std::string> ignoredIncomeRootsLogged;  // income-folder roots already logged
    WatchSet watchSet;                        // the last one built
    std::vector<std::string> watchInputs;     // the candidates it was built from
    bool watchBuilt = false;
    bool watchDirty = true;                   // the mount table changed since
    std::vector<std::string> watchHandedOver; // the last onWatchSet paths
    bool watchHandedOverOnce = false;
    std::vector<AutoScanIncome> autoScanIncomeList; // B12: incomeFolders in watchSet's spelling, for the status
    bool pendingFull = true;                  // the next load lists everything
    std::vector<std::string> pendingKeys;     // changed directories for the next load
    bool inFlightFull = true;                 // the running load's
    std::vector<std::string> inFlightKeys;
    bool memberPassRan = false;               // the running load reached its member pass
    bool parseRetryArmed = false;             // the 1 s E_PARSE retry timer is set
    TimerToken parseRetryTimer;
    std::vector<std::string> parseRetryKeys;  // folders of the unreadable sidecars, as match keys
    bool pendingParseRetry = false;           // the next load is that retry
    bool inFlightParseRetry = false;          // the running load is
    bool timedOut = false;                    // LoaderStatus::timedOut: how the last load attempt ended
    size_t firstLoadTimeouts = 0;             // in a row, before the first good load
    TimerToken firstLoadRetry;                // the next try after one of them
    bool inFlightRetry = false;               // the running load is that try
    CliVersionInfo cliInfo;                   // the last passing `version` (B6), for the status
    std::optional<CliError> rulesError;       // LoaderStatus::rulesError: the last `status` envelope's
    WatchEventId statusEventId = kWatchSinceNow; // taken before the latest `status` call
    TimePoint statusStartedAt; // when the latest `status` call was started
    bool statusSinceRequest = false;          // a `status` call started after the latest reload()

    // B9, lane only: the sidecar files of placed, verified roots
    // (by id; reused while root path and target path stay the same) and the
    // library index built from them for the views.
    std::unordered_map<std::string, PlacedRootFiles> placedFiles;
    std::unordered_set<std::string> placedFailures;  // ids whose last read failed
    std::shared_ptr<const LibraryIndex> library = LibraryIndex::empty();

    // B5, lane only: reload() requests waiting for their load.
    std::vector<LoadFinishedHandler> waitersNext;     // served by the next load to start
    std::vector<LoadFinishedHandler> waitersInFlight; // served by the running load

    mutable std::mutex statusMutex;
    LoaderStatus status;

    // --- status ---

    void setStatus(LoaderState state, std::string error = std::string(), size_t partialErrors = 0) {
        LoaderStatus s;
        s.state = state;
        s.cliVersion = settings.cli.cliVersion;
        s.cliSource = settings.cli.cliPath.empty() ? CliSource::None : settings.cli.cliSource;
        s.noCliReason = settings.cli.noCliReason;
        s.roots = lastGood ? lastGood->size() : 0;
        s.error = std::move(error);
        s.partialErrors = partialErrors;
        s.timedOut = timedOut;
        s.incomeOffered = incomeOffered;
        s.incomeFolders = incomeFolders;
        s.incomeError = incomeError;
        s.rootFolders = rootFoldersOf(lastGood, style);
        s.cliInfo = cliInfo;
        s.autoScanIncomes = autoScanIncomeList;
        s.rulesError = rulesError;
        {
            std::lock_guard<std::mutex> lock(statusMutex);
            if (status.state == LoaderState::Stopped) return;
            status = s;
        }
        if (settings.onStatusChanged) settings.onStatusChanged(s);
    }

    LoaderStatus currentStatus() const {
        std::lock_guard<std::mutex> lock(statusMutex);
        return status;
    }

    // --- loads ---

    void serveWaiters() {
        if (waitersInFlight.empty()) return;
        std::vector<LoadFinishedHandler> waiters = std::move(waitersInFlight);
        waitersInFlight.clear();
        const LoaderStatus s = currentStatus();
        for (const LoadFinishedHandler &w : waiters) w(s);
    }

    void requestLoad(bool recheck, LoadFinishedHandler served = nullptr) {
        if (stopped) return;
        if (served) waitersNext.push_back(std::move(served));
        pendingFull = true;
        statusSinceRequest = false;
        if (loading) {
            again = true;
            againRecheck = againRecheck || recheck;
            return;
        }
        if (recheck) needVersion = true;
        startLoad();
    }

    // An FSEvents batch: the directories become match keys through the
    // watch set and the aliases the stream was built with.
    void requestChangeLoad(const std::vector<std::string> &directories, bool rescan) {
        if (stopped) return;
        size_t unmapped = 0;
        if (rescan) {
            pendingFull = true;
        } else {
            std::vector<std::string> keys;
            for (const std::string &dir : directories) {
                if (!watchSet.mapEventDirectory(dir, *aliases, keys)) unmapped++;
            }
            if (unmapped) pendingFull = true;
            appendUnique(pendingKeys, keys);
        }
        if (isLogEnabled(LogLevel::Debug)) {
            std::string line = "watch: changes in " + std::to_string(directories.size()) + " folder(s)";
            if (rescan) line += ", rescan requested";
            if (unmapped) line += ", " + std::to_string(unmapped) + " outside the watched folders";
            line += loading ? "; one more load after the running one" : "; reloading";
            logDebug(line);
        }
        if (loading) {
            again = true;
            return;
        }
        startLoad();
    }

    void startLoad(bool firstLoadTry = false) {
        firstLoadRetry.reset();  // this load is the next try
        inFlightRetry = firstLoadTry;
        timedOut = false;
        // B11: the relink, before any CLI call (see the header). A changed
        // table is published at once (the last load's keys, rebuilt): a
        // silent swap would leave stale tints, since the load's own diff
        // compares root keys only. The load's end recomputes the watch set.
        // With no share links configured the table is read here only for
        // the first load, as before B11 (remount() reads it on mount events).
        if (!settings.shareLinks.empty()) {
            readMounts(true);
        } else if (!mountsRead) {
            readMounts(false);
        }
        // The requests made before this attempt are the ones it serves.
        for (LoadFinishedHandler &w : waitersNext) waitersInFlight.push_back(std::move(w));
        waitersNext.clear();
        if (settings.cli.cliPath.empty()) {
            if (!notConfiguredLogged) {
                logInfo("not configured: " + noCliText(settings.cli.noCliReason) +
                        "; no CLI runs and nothing is decorated");
                notConfiguredLogged = true;
            }
            setStatus(LoaderState::NotConfigured);
            // Nothing can reload without a CLI: the watch set empties (a
            // cleared CLI path stops watching the last load's folders).
            updateWatchSet();
            if (settings.onLoadFinished) settings.onLoadFinished(currentStatus());
            serveWaiters();
            return;
        }
        notConfiguredLogged = false;
        loading = true;
        loadStart = settings.now();
        inFlightFull = pendingFull;
        inFlightKeys = std::move(pendingKeys);
        pendingKeys.clear();
        pendingFull = false;
        inFlightParseRetry = pendingParseRetry;
        pendingParseRetry = false;
        memberPassRan = false;
        if (!everLoaded) setStatus(LoaderState::Loading);
        if (isLogEnabled(LogLevel::Debug)) {
            logDebug("load: rules from " + rulesSourceDescription(settings.cli.rulesDir, settings.cli.baseEnvironment));
        }
        if (!needVersion && needIncome && incomeOffered) {
            startIncomeCall();
        } else {
            startCall(needVersion ? LoadStep::Version : LoadStep::Status);
        }
    }

    void startCall(LoadStep step) {
        CliRequest request;
        request.command = step == LoadStep::Version ? CliCommand::Version : CliCommand::Status;
        if (step == LoadStep::Status) {
            // Before the call: a stream started from this id replays every
            // change `status` may not have seen (see the header).
            statusEventId = settings.currentEventId ? settings.currentEventId() : kWatchSinceNow;
            statusSinceRequest = true;
            statusStartedAt = settings.now();
        }
        CliRunOptions options;
        options.limits = settings.limits;
        std::shared_ptr<Impl> self = shared_from_this();
        const uint64_t gen = generation;
        std::string refusal;
        const bool started = startCliCommand(
            *settings.processes, settings.host, settings.cli, request, options, lane, nullptr,
            [self, step, gen](CliResult &&result) {
                if (gen != self->generation) {
                    self->discardStale(result);
                    return;
                }
                if (step == LoadStep::Version) {
                    self->onVersion(std::move(result));
                } else {
                    self->onStatus(std::move(result));
                }
            },
            &refusal);
        // A read-only call is never refused; kept as a failure, not a hang.
        if (!started) failLoad(step, hostNoCli("refused: " + refusal));
    }

    void onVersion(CliResult &&r) {
        logCliResult(r);
        if (stopped || r.envelope.outcome == CliOutcome::Cancelled) {
            finishLoad(false);
            return;
        }
        if (r.envelope.outcome != CliOutcome::Ok && r.envelope.outcome != CliOutcome::Partial) {
            failLoad(LoadStep::Version, r.envelope);
            return;
        }
        VersionGateResult gate = checkVersionGate(r.envelope.data);
        if (!gate.passed()) {
            failGate(gate);
            return;
        }
        settings.cli.cliVersion = gate.info.cli;
        settings.cli.cliListsCommands = gate.info.hasCommands;
        cliInfo = gate.info;
        needVersion = false;
        gateFailed = false;
        logDebug("version: cli " + (gate.info.cli.empty() ? std::string("(none)") : gate.info.cli) +
                 ", schema 1" + (gate.info.hasCommands ? ", commands listed" : ", no commands list"));
        incomeOffered = cliSupportsCommand(gate.info, CliCommand::Income);
        if (incomeOffered) {
            startIncomeCall();
        } else {
            if (!incomePaths.empty()) logDebug("income: not offered by this CLI; no income folders watched");
            incomePaths.clear();
            incomeFolders.clear();
            incomeError.clear();
            startCall(LoadStep::Status);
        }
    }

    // A result of a load started before reconfigure(): its settings are
    // gone. The load ends here; the "reload again" flag reconfigure() set
    // starts the next one.
    void discardStale(const CliResult &r) {
        logCliResult(r);
        logDebug(std::string(cliCommandName(r.command)) + ": discarded, the CLI settings changed");
        finishLoad(false, false);
    }

    // `income --json` (read-only, so killable like status). Any failure is
    // this command's alone: the load goes on with `status`.
    void startIncomeCall() {
        // One asked for by a volume change that fails is asked again by the next load.
        const bool volumesChanged = std::exchange(needIncome, false);
        CliRequest request;
        request.command = CliCommand::Income;
        CliRunOptions options;
        options.limits = settings.limits;
        std::shared_ptr<Impl> self = shared_from_this();
        const uint64_t gen = generation;
        std::string refusal;
        const bool started = startCliCommand(
            *settings.processes, settings.host, settings.cli, request, options, lane, nullptr,
            [self, gen, volumesChanged](CliResult &&result) {
                if (gen != self->generation) {
                    self->discardStale(result);
                    return;
                }
                self->onIncome(std::move(result));
                if (volumesChanged && !self->incomeError.empty()) self->needIncome = true;
            },
            &refusal);
        if (!started) {
            incomeError = "refused: " + refusal;
            logError("income failed; watching the last known income folders: " + incomeError);
            startCall(LoadStep::Status);
        }
    }

    void onIncome(CliResult &&r) {
        logCliResult(r);
        if (stopped || r.envelope.outcome == CliOutcome::Cancelled) {
            finishLoad(false);
            return;
        }
        const EnvelopeResult &env = r.envelope;
        if (env.outcome == CliOutcome::Ok || env.outcome == CliOutcome::Partial) {
            IncomeParseResult parsed = parseIncomeFolders(env.data, style);
            if (parsed.ok) {
                std::vector<std::string> paths;
                for (const IncomeFolder &f : parsed.folders) paths.push_back(f.path);
                incomePaths = std::move(paths);
                incomeFolders = parsed.folders;
                incomeError.clear();
                if (isLogEnabled(LogLevel::Debug)) {
                    logDebug("income: " + std::to_string(parsed.folders.size()) + " folder(s)" +
                             (parsed.skipped ? ", " + std::to_string(parsed.skipped) + " unusable entries skipped"
                                             : std::string()));
                }
                if (env.outcome == CliOutcome::Partial) logInfo("income: partial result: " + loadErrorText(env));
            } else {
                incomeError = parsed.error;
                logError("income failed; watching the last known income folders: " + incomeError);
            }
        } else {
            incomeError = loadErrorText(env);
            logError("income failed; watching the last known income folders: " + incomeError);
        }
        startCall(LoadStep::Status);
    }

    void onStatus(CliResult &&r) {
        logCliResult(r);
        if (stopped || r.envelope.outcome == CliOutcome::Cancelled) {
            finishLoad(false);
            return;
        }
        const EnvelopeResult &env = r.envelope;
        // Setup: what the rules folder lacks, from any envelope `status`
        // answered with; a timeout or a spawn failure says nothing new.
        if (hasCliEnvelope(env)) rulesError = firstRulesError(env.errors);
        if (env.outcome != CliOutcome::Ok && env.outcome != CliOutcome::Partial) {
            failLoad(LoadStep::Status, env);
            return;
        }
        StatusParseResult parsed = parseStatusRows(env.data, style);
        if (!parsed.ok) {
            // A shape the contract does not allow: a CLI that cannot be
            // understood is absent (doc 03 E_NO_CLI).
            failLoad(LoadStep::Status, hostNoCli("status data: " + parsed.error));
            return;
        }
        size_t partialErrors = 0;
        std::string partialText;
        UnreadableSidecars unreadable;
        if (env.outcome == CliOutcome::Partial) {
            partialErrors = env.errors.size();
            partialText = loadErrorText(env);
            logInfo("status: partial result, " + std::to_string(partialErrors) + " error(s); loaded the rest: " +
                    partialText);
            static const std::vector<IntakeRecord> kNoRecords;
            unreadable = carryOverUnreadable(parsed.records, env.errors, lastGood ? lastGood->records() : kNoRecords,
                                             style);
        }

        applyMountAliases(parsed.records, *aliases, style);
        // The income-folder root guard, only while the last `income` call
        // answered (not offered or failed: no guard).
        if (incomeOffered && incomeError.empty()) {
            for (const IgnoredIncomeRoot &ignored : 
                 dropIncomeFolderRoots(parsed.records, incomeFolders, *aliases, style)) {
                if (ignoredIncomeRootsLogged.insert(ignored.id).second) logInfo(ignoredIncomeRootLine(ignored));
            }
        }
        if (!unreadable.directories.empty()) noteUnreadable(unreadable);
        if (settings.annotateRecords) settings.annotateRecords(parsed.records, statusStartedAt);

        MemberLoadLimits limits;
        limits.cancel = &stopped;
        limits.now = settings.now;
        limits.deadline = settings.now() + std::chrono::duration_cast<TimePoint::duration>(
                                               std::chrono::duration<double>(settings.memberLoadSeconds));
        MemberReuse reuse;
        std::unordered_map<std::string, std::string> previousKeys;
        if (!inFlightFull && lastGood) {
            reuse.enabled = true;
            reuse.changedKeys = inFlightKeys;
            previousKeys.reserve(lastGood->size());
            for (const IntakeRecord &rec : lastGood->records()) previousKeys.emplace(rec.id, rec.rootKey);
            reuse.previousKeys = &previousKeys;
        }
        MemberLoadStats stats;
        MemberTable members = loadMembers(parsed.records, *settings.files, lastGood ? &lastGood->members() : nullptr,
                                          statusHasVisual, &stats, limits, reuse, style);
        if (stopped) {
            finishLoad(false);
            return;
        }
        memberPassRan = true;
        // A stop leaves directories unverified: the next load lists all.
        if (stats.stop != MemberLoadStop::None) pendingFull = true;
        if (stats.stop != MemberLoadStop::None && stats.stop != MemberLoadStop::Cancelled) {
            logInfo(std::string("member lists: stopped early (") + stopName(stats.stop) +
                    (stats.stopError.code ? ", errno " + std::to_string(stats.stopError.code) : std::string()) +
                    "); unanswered roots keep their previous membership");
        }
        if (isLogEnabled(LogLevel::Debug)) {
            logDebug(std::string("member lists (") + (reuse.enabled ? "incremental" : "full") +
                     "): " + std::to_string(stats.directories) + " directories, " +
                     std::to_string(stats.directoriesListed) + " listed, " +
                     std::to_string(stats.directoriesReused) + " reused, " + std::to_string(stats.sidecarReads) +
                     " sidecar reads, " + std::to_string(stats.keptPrevious) + " kept from the last load");
        }

        // A member pass that stopped early (deadline, share gone) starts no
        // new sidecar reads either.
        updatePlacedFiles(parsed.records, limits, stats.stop != MemberLoadStop::None);
        if (stopped) {
            finishLoad(false);
            return;
        }

        auto snapshot = IntakeSnapshot::build(std::move(parsed.records), std::move(members), settings.palette, style);
        const bool first = !everLoaded;
        const bool wasInert = published && published->isInert();
        const bool changed = first || wasInert || !lastGood || !rendersAlike(*lastGood, *snapshot);
        everLoaded = true;
        firstLoadTimeouts = 0;
        lastGood = snapshot;
        rebuildLibrary();
        publish(viewOf(snapshot, std::string()), changed, PublishReason::Load);

        const double seconds = std::chrono::duration<double>(settings.now() - loadStart).count();
        const std::string summary = std::to_string(snapshot->size()) + " roots (CLI " +
                                    (settings.cli.cliVersion.empty() ? std::string("?") : settings.cli.cliVersion) +
                                    ") in " + secondsText(seconds);
        if (first) {
            logInfo("loaded " + summary);
        } else if (changed) {
            logInfo("reloaded " + summary + "; decorations changed");
        } else {
            logDebug("reloaded " + summary + "; no change");
        }
        setStatus(LoaderState::Ready, partialText, partialErrors);
        finishLoad(true);
    }

    // --- library index (B9) ---

    // Placed with placed.verified, or gc_done with the placed block its
    // tombstone keeps (tag plan step 7: a cleaned-up album opens by id from
    // its library rows).
    static bool wantsPlacedFiles(const IntakeRecord &r) {
        if (!r.hasPlaced || r.placedTargetPath.empty()) return false;
        return (r.status == IntakeStatus::Placed && r.placedVerified) || r.status == IntakeStatus::GcDone;
    }

    // The sidecar files of every placed, verified root (see the header):
    // reused when the root path and target path are unchanged, else read,
    // within the member pass's deadline and cancel flag.
    void updatePlacedFiles(const std::vector<IntakeRecord> &records, const MemberLoadLimits &limits, bool ioStopped) {
        std::unordered_map<std::string, PlacedRootFiles> next;
        std::unordered_set<std::string> failed;
        size_t reads = 0, failures = 0, notTried = 0;
        bool shareGone = ioStopped;
        for (const IntakeRecord &r : records) {
            if (!wantsPlacedFiles(r)) continue;
            auto previous = placedFiles.find(r.id);
            const bool tombstone = r.status == IntakeStatus::GcDone;
            if (previous != placedFiles.end() && previous->second.rootPath == r.rootPath &&
                previous->second.targetPath == r.placedTargetPath) {
                PlacedRootFiles kept = std::move(previous->second);
                kept.rootKey = r.rootKey;
                kept.tombstone = tombstone;  // placed -> gc_done keeps its files[]
                next.emplace(r.id, std::move(kept));
                continue;
            }
            const bool cancelled = limits.cancel && limits.cancel->load(std::memory_order_relaxed);
            if (cancelled || shareGone || settings.now() >= limits.deadline) {
                notTried++;
                continue;
            }
            PlacedRootFiles placed;
            std::string error;
            jl::Error err;
            reads++;
            if (readPlacedRootFiles(r, *settings.files, placed, error, &err, style)) {
                placed.tombstone = tombstone;
                next.emplace(r.id, std::move(placed));
            } else {
                failures++;
                // Info the first time, Debug while it keeps failing.
                const std::string line = "library index: " + r.id + " left out: " + error + "; retried at the next load";
                if (placedFailures.count(r.id)) {
                    logDebug(line);
                } else {
                    logInfo(line);
                }
                failed.insert(r.id);
                if (err.kind == jl::ErrorKind::Unreachable) shareGone = true;
            }
        }
        placedFiles = std::move(next);
        placedFailures = std::move(failed);
        if (isLogEnabled(LogLevel::Debug) && (reads > 0 || notTried > 0)) {
            logDebug("library index: " + std::to_string(reads) + " sidecar read(s), " + std::to_string(failures) +
                     " failed, " + std::to_string(notTried) + " not tried (deadline, cancel or share gone); " +
                     std::to_string(placedFiles.size()) + " placed root(s) known");
        }
    }

    // The index from placedFiles and the current aliases.
    void rebuildLibrary() {
        std::vector<PlacedRootFiles> roots;
        roots.reserve(placedFiles.size());
        for (const auto &entry : placedFiles) roots.push_back(entry.second);
        // A stable order, so ties never depend on the hash map's.
        std::sort(roots.begin(), roots.end(),
                  [](const PlacedRootFiles &a, const PlacedRootFiles &b) { return a.id < b.id; });
        library = LibraryIndex::build(roots, *aliases, style);
        if (isLogEnabled(LogLevel::Debug) && !roots.empty()) {
            logDebug("library index: " + std::to_string(library->size()) + " library path(s) of " +
                     std::to_string(library->rootCount()) + " root(s)");
        }
    }

    // B10 (see the header).
    void applyPalette(IntakePalette palette) {
        if (stopped || palette == settings.palette) return;
        settings.palette = palette;
        if (!lastGood || !published) {
            logDebug("row colours changed; nothing loaded yet, the next load uses them");
            return;
        }
        auto rebuilt = IntakeSnapshot::build(lastGood->records(), lastGood->members(), settings.palette, style);
        const bool rowsChange = !rendersAlike(*lastGood, *rebuilt);
        lastGood = rebuilt;
        const bool inert = published->isInert();
        // The published view shows lastGood whenever there is one (a load,
        // a remount, the inert view after a load, GatePassed).
        publish(viewOf(rebuilt, published->inertReason()), rowsChange && !inert,
                PublishReason::Palette);
        logDebug(std::string("row colours changed: ") +
                 (!rowsChange ? "no root uses them, no invalidation"
                              : inert ? "rows rebuilt; inactive, so no invalidation" : "rows rebuilt, invalidate-all"));
    }

    // A partial `status` met half-written sidecars: their roots kept the
    // last record (carryOverUnreadable); one retry 1 s later, unless this
    // load is that retry.
    void noteUnreadable(const UnreadableSidecars &unreadable) {
        std::vector<std::string> keys;
        std::string normalized;
        std::string buffer;
        for (const std::string &dir : unreadable.directories) {
            if (normalizePath(dir, normalized, style) != PathStatus::Ok) continue;
            std::string key(aliases->rewrite(normalized, buffer));
            if (std::find(keys.begin(), keys.end(), key) == keys.end()) keys.push_back(std::move(key));
        }
        const bool retry = !inFlightParseRetry;
        logInfo("status: " + std::to_string(unreadable.directories.size()) +
                " folder(s) with an unreadable sidecar (a write in progress?); kept the last record of " +
                std::to_string(unreadable.carriedIds.size()) + " root(s)" +
                (retry ? "; retrying in 1 s" : "; already a retry, waiting for the next change"));
        if (retry) armParseRetry(std::move(keys));
    }

    void armParseRetry(std::vector<std::string> keys) {
        appendUnique(parseRetryKeys, keys);
        if (parseRetryArmed) return;
        parseRetryArmed = true;
        std::weak_ptr<Impl> weak = shared_from_this();
        const uint64_t gen = generation;
        parseRetryTimer = lane->after(Millis(1000), [weak, gen] {
            std::shared_ptr<Impl> self = weak.lock();
            if (!self) return;
            self->parseRetryArmed = false;
            if (self->stopped || gen != self->generation) return;
            appendUnique(self->pendingKeys, self->parseRetryKeys);
            self->parseRetryKeys.clear();
            self->pendingParseRetry = true;
            if (self->loading) {
                self->again = true;
                return;
            }
            self->startLoad();
        });
    }

    // Before the first good load nothing else would ask again: the share may
    // have been asleep. One call at a time: while a killed one still hangs in
    // the kernel, none is started beside it.
    void armFirstLoadRetry() {
        const Millis wait = kFirstLoadRetries[std::min(firstLoadTimeouts, std::size(kFirstLoadRetries)) - 1];
        const std::string line = "no answer yet; trying again in " + std::to_string(wait.count() / 1000) + " s";
        if (firstLoadTimeouts == 1) {
            logInfo(line);
        } else {
            logDebug(line);
        }
        std::weak_ptr<Impl> weak = shared_from_this();
        firstLoadRetry = lane->after(wait, [weak] {
            std::shared_ptr<Impl> self = weak.lock();
            if (!self || self->stopped) return;
            if (self->settings.processes->runningCount() > 0) {
                self->firstLoadTimeouts++;
                self->armFirstLoadRetry();
                return;
            }
            self->startLoad(true);
        });
    }

    void failLoad(LoadStep step, const EnvelopeResult &result) {
        timedOut = result.outcome == CliOutcome::Timeout;
        if (!timedOut) firstLoadTimeouts = 0;
        const char *command = step == LoadStep::Version ? "version" : "status";
        if (step == LoadStep::Version) needVersion = true;
        const std::string text = loadErrorText(result);
        if (loadFailureEffect(step, result, everLoaded) == LoadFailureEffect::Inert) {
            becomeInert(std::string(command) + ": " + text);
        } else if (!everLoaded) {
            logError(std::string(command) + " failed; nothing to show yet: " + text);
            setStatus(LoaderState::Failed, std::string(command) + ": " + text);
        } else if (published && published->isInert() && gateFailed) {
            // After a successful load only a gate failure is inert, and the
            // gate has not passed since, so the inert view stays.
            logError(std::string(command) + " failed; still inactive: " + text);
            setStatus(LoaderState::Inert, published->inertReason());
        } else if (published && published->isInert()) {
            // The gate failed after a successful load and this load's
            // `version` passed it again: doc 03 v1.2 is inert only while the
            // gate fails, and a failed refresh keeps the last loaded data.
            publish(viewOf(lastGood, std::string()), !lastGood->isEmpty(),
                    PublishReason::GatePassed);
            logError(std::string(command) + " failed; the version gate passes again, showing the last loaded data: " +
                     text);
            setStatus(LoaderState::Stale, std::string(command) + ": " + text);
        } else {
            logError(std::string(command) + " failed; keeping the last loaded data: " + text);
            setStatus(LoaderState::Stale, std::string(command) + ": " + text);
        }
        const bool retry = timedOut && !everLoaded;
        finishLoad(true);
        // Not when a load asked for meanwhile has just started.
        if (!retry || loading || stopped) return;
        firstLoadTimeouts++;
        armFirstLoadRetry();
    }

    void failGate(const VersionGateResult &gate) {
        needVersion = true;
        gateFailed = true;
        std::string reason = std::string("unsupported intake CLI (") + gateVerdictName(gate.verdict);
        if (!gate.detail.empty()) reason += ": " + gate.detail;
        if (!gate.info.cli.empty()) reason += ", cli " + gate.info.cli;
        reason += ")";
        becomeInert(reason);
        finishLoad(true);
    }

    // Rows under the last-known roots get a tooltip naming `reason`; with no
    // successful load there are none and nothing renders.
    void becomeInert(const std::string &reason) {
        std::shared_ptr<const IntakeSnapshot> snapshot =
            everLoaded && lastGood ? lastGood : IntakeSnapshot::empty();
        const bool sameAsShown = published && published->isInert() && published->inertReason() == reason;
        publish(viewOf(snapshot, reason), !snapshot->isEmpty() && !sameAsShown,
                PublishReason::Inert);
        // A retry that ends as the load before it is no news.
        if (inFlightRetry && sameAsShown) {
            logDebug("inactive: " + reason);
        } else {
            logError("inactive: " + reason);
        }
        setStatus(LoaderState::Inert, reason);
    }

    // `updateWatch` false: a load discarded after reconfigure(); its
    // successor, already due, computes the set from the new settings and
    // serves the reload requests this one was serving.
    void finishLoad(bool notify, bool updateWatch = true) {
        loading = false;
        if (stopped) return;
        if (!memberPassRan) {
            // Nothing was re-listed: what this load was asked to look at
            // carries over to the next one.
            pendingFull = pendingFull || inFlightFull;
            appendUnique(pendingKeys, inFlightKeys);
        }
        inFlightKeys.clear();
        inFlightFull = false;
        memberPassRan = false;
        if (updateWatch) updateWatchSet();
        if (notify && settings.onLoadFinished) settings.onLoadFinished(currentStatus());
        if (updateWatch) {
            serveWaiters();
        } else {
            waitersNext.insert(waitersNext.begin(), std::make_move_iterator(waitersInFlight.begin()),
                               std::make_move_iterator(waitersInFlight.end()));
            waitersInFlight.clear();
        }
        if (again) {
            again = false;
            if (againRecheck) needVersion = true;
            againRecheck = false;
            startLoad();
        }
    }

    // --- settings (B5) ---

    void applyReconfigure(CliConfig cli) {
        if (stopped) return;
        generation++;
        cli.cliVersion.clear();
        cli.cliListsCommands = false;
        settings.cli = std::move(cli);
        cliInfo = CliVersionInfo();
        rulesError.reset();
        needVersion = true;
        gateFailed = false;
        everLoaded = false;
        firstLoadRetry.reset();
        firstLoadTimeouts = 0;
        notConfiguredLogged = false;
        incomeOffered = false;
        incomeFolders.clear();
        incomePaths.clear();
        incomeError.clear();
        lastGood.reset();
        placedFiles.clear();
        placedFailures.clear();
        library = LibraryIndex::empty();
        pendingFull = true;
        pendingKeys.clear();
        parseRetryKeys.clear();
        pendingParseRetry = false;
        if (published) {
            const bool shown = !published->rendersNothing();
            publish(viewOf(IntakeSnapshot::empty(), std::string()), shown, PublishReason::Reconfigured);
        }
        logInfo(settings.cli.cliPath.empty() ? "CLI settings changed: no CLI to run"
                                             : "CLI settings changed: loading with the new settings");
        if (loading) {
            // The running call belongs to the old settings: kill it (read
            // lane only), discard what it delivers, then load again.
            again = true;
            againRecheck = true;
            settings.processes->cancelReadLane();
            setStatus(settings.cli.cliPath.empty() ? LoaderState::NotConfigured : LoaderState::Loading);
            return;
        }
        startLoad();
    }

    void applyWatchFolders(std::vector<std::string> folders) {
        if (stopped) return;
        settings.watchFolders = std::move(folders);
        // A running load recomputes the set when it finishes.
        if (!loading) updateWatchSet();
    }

    // --- share links (B11) ---

    // relink(): with no share links configured there is nothing to read,
    // and the table changes only through remount(), as before B11.
    void applyRelink() {
        if (stopped || settings.shareLinks.empty()) return;
        relinkNow();
    }

    void applyShareLinks(std::vector<std::string> links) {
        if (stopped) return;
        settings.shareLinks = std::move(links);
        relinkNow();  // also when emptied: the old links leave the table
    }

    void relinkNow() {
        const bool tableChanged = readMounts(true);
        // Only a new mount table can change what is local; a running load
        // recomputes the set when it finishes.
        if (tableChanged && !loading) updateWatchSet();
    }

    // --- watch set ---

    void updateWatchSet() {
        if (stopped || !settings.onWatchSet) return;
        // MNT_NOWAIT, no server contact: the local/network decision below
        // must see a share that mounted while the load ran (its
        // notification's remount() is still queued behind this block).
        if (settings.readMounts) {
            std::vector<MountEntry> fresh = settings.readMounts();
            if (!sameMountEntries(fresh, mountEntries)) {
                mountEntries = std::move(fresh);
                watchDirty = true;
            }
        }
        std::vector<std::string> rootPaths;
        if (lastGood) {
            rootPaths.reserve(lastGood->size());
            for (const IntakeRecord &rec : lastGood->records()) rootPaths.push_back(rec.rootPath);
        }
        // No CLI to run: nothing to reload, so nothing to watch.
        std::vector<std::string> inputs = settings.cli.cliPath.empty()
                                              ? std::vector<std::string>()
                                              : watchCandidates(settings.watchFolders, incomePaths, rootPaths, style);
        if (watchBuilt && !watchDirty && inputs == watchInputs) {
            noteAutoScanIncomes();  // an income may be renamed with the same folders
            return;
        }
        watchSet = WatchSet::build(inputs, mountEntries, settings.readLink, style);
        watchInputs = std::move(inputs);
        watchBuilt = true;
        watchDirty = false;
        noteAutoScanIncomes();
        if (watchHandedOverOnce && watchSet.streamPaths() == watchHandedOver) return;
        watchHandedOver = watchSet.streamPaths();
        watchHandedOverOnce = true;
        if (isLogEnabled(LogLevel::Debug)) {
            logDebug("watch set: " + std::to_string(watchHandedOver.size()) + " folder(s) from " +
                     std::to_string(watchInputs.size()) + " candidate(s)");
        }
        WatchHandover handover;
        handover.paths = watchHandedOver;
        handover.sinceEventId = statusEventId;
        settings.onWatchSet(handover);
    }

    // B12: the income folders as FSEvents spells them, from the set just
    // built (pure string work: the set's resolution already read the disk).
    // The status set earlier in this load attempt gets them too, so the
    // load-finished handler that follows sees them.
    void noteAutoScanIncomes() {
        autoScanIncomeList = settings.cli.cliPath.empty() ? std::vector<AutoScanIncome>()
                                                          : autoScanIncomes(incomeFolders, watchSet, style);
        std::lock_guard<std::mutex> lock(statusMutex);
        if (status.state == LoaderState::Stopped) return;
        status.autoScanIncomes = autoScanIncomeList;
    }

    // After a mount or unmount (see the header): the reload(false) queued
    // just before this has started its `status` when the loader was idle,
    // and not when a load was running or `version` comes first.
    void applyRestartWatch() {
        if (stopped || !settings.onWatchSet || !watchHandedOverOnce) return;
        WatchHandover handover;
        handover.paths = watchHandedOver;
        handover.sinceEventId = statusSinceRequest ? statusEventId : kWatchSinceNow;
        handover.restart = true;
        logDebug(handover.sinceEventId == kWatchSinceNow
                     ? std::string("watch: restarting the stream from now; the reload's status follows")
                     : std::string("watch: restarting the stream from the reload's status call"));
        settings.onWatchSet(handover);
    }

    // --- mounts ---

    // Returns whether the mount table differs from the last one read.
    bool readMounts(bool publishChange) {
        std::vector<MountEntry> entries;
        if (settings.readMounts) entries = settings.readMounts();
        const bool tableChanged = !sameMountEntries(entries, mountEntries);
        if (tableChanged) {
            mountEntries = entries;
            watchDirty = true;
        }
        // B11: the links, read with this same table (see the header).
        std::vector<ShareLinkRead> links;
        if (!settings.shareLinks.empty()) {
            links.reserve(settings.shareLinks.size());
            for (const std::string &link : settings.shareLinks) {
                links.push_back(readShareLink(link, entries, settings.readLink, style));
            }
        }
        std::shared_ptr<const MountAliases> next = MountAliases::build(entries, links, style);
        const bool firstRead = !mountsRead;
        mountsRead = true;
        if (next->sameAs(*aliases)) {
            if (firstRead) {
                logDebug("mount aliases: " + next->describe());
                logNewNotes(*next, nullptr);
            }
            return tableChanged;
        }
        const std::shared_ptr<const MountAliases> previous = aliases;
        aliases = next;
        if (firstRead) {
            logDebug("mount aliases: " + aliases->describe());
        } else {
            logInfo("mount aliases changed: " + aliases->describe());
        }
        logNewNotes(*aliases, firstRead ? nullptr : previous.get());
        if (!publishChange || !lastGood || stopped) return tableChanged;

        std::vector<IntakeRecord> records = lastGood->records();
        applyMountAliases(records, *aliases, style);
        // Member reuse compares root keys, and the changed folders already
        // queued were keyed with the old table: a root whose own key moved
        // (only one spelled through a share link can, apart from a remount,
        // which lists in full anyway) makes the next load list everything.
        for (size_t i = 0; i < records.size(); i++) {
            if (records[i].rootKey != lastGood->records()[i].rootKey) {
                pendingFull = true;
                break;
            }
        }
        auto rebuilt = IntakeSnapshot::build(std::move(records), lastGood->members(), settings.palette, style);
        // The new table is published either way (rows and roots must be
        // keyed with one table), but invalidated only when a row can change:
        // a share holding no root mounting or unmounting changes none.
        const bool rowsChange = remountChangesRows(*lastGood, *previous, *rebuilt, *aliases);
        lastGood = rebuilt;
        // The library keys follow the aliases too (library rows decorate
        // nothing, so they never decide the invalidation).
        for (const IntakeRecord &rec : rebuilt->records()) {
            auto found = placedFiles.find(rec.id);
            if (found != placedFiles.end()) found->second.rootKey = rec.rootKey;
        }
        rebuildLibrary();
        const std::string reason = published ? published->inertReason() : std::string();
        publish(viewOf(rebuilt, reason), rowsChange, PublishReason::Remount);
        if (!rowsChange) logDebug("mount aliases changed under no intake root: no row changes, no invalidation");
        return tableChanged;
    }

    // B11: each note of `table` that `previous` (null: none) did not have,
    // at Info, so an unchanged bad link is not logged again at every load.
    static void logNewNotes(const MountAliases &table, const MountAliases *previous) {
        for (const std::string &note : table.notes()) {
            if (previous && std::binary_search(previous->notes().begin(), previous->notes().end(), note)) continue;
            logInfo(note);
        }
    }

    // With the aliases and the library index in use.
    std::shared_ptr<const IntakeView> viewOf(std::shared_ptr<const IntakeSnapshot> snapshot, std::string inertReason) const {
        return IntakeView::make(std::move(snapshot), aliases, std::move(inertReason), library, style);
    }

    void publish(std::shared_ptr<const IntakeView> view, bool invalidate, PublishReason reason) {
        if (stopped) return;
        published = view;
        if (settings.publish) settings.publish(std::move(view), invalidate, reason);
    }
};

IntakeLoader::IntakeLoader(LoaderSettings settings) : impl_(std::make_shared<Impl>(std::move(settings))) {}

IntakeLoader::~IntakeLoader() {
    shutdown();
}

void IntakeLoader::reload(bool recheckVersion, LoadFinishedHandler served) {
    impl_->lane->post([impl = impl_, recheckVersion, served = std::move(served)]() mutable {
        impl->requestLoad(recheckVersion, std::move(served));
    });
}

void IntakeLoader::reloadForChanges(std::vector<std::string> directories, bool rescan) {
    impl_->lane->post([impl = impl_, directories = std::move(directories), rescan] {
        impl->requestChangeLoad(directories, rescan);
    });
}

void IntakeLoader::remount() {
    impl_->lane->post([impl = impl_] {
        if (impl->stopped) return;
        impl->readMounts(true);
        // A mount change may move keys and folders: the next load lists all.
        impl->pendingFull = true;
        // Which income folders exist may have changed.
        impl->needIncome = true;
        if (!impl->loading) impl->updateWatchSet();
    });
}

void IntakeLoader::relink() {
    impl_->lane->post([impl = impl_] { impl->applyRelink(); });
}

void IntakeLoader::restartWatch() {
    impl_->lane->post([impl = impl_] { impl->applyRestartWatch(); });
}

void IntakeLoader::reconfigure(CliConfig cli) {
    impl_->lane->post([impl = impl_, cli = std::move(cli)]() mutable { impl->applyReconfigure(std::move(cli)); });
}

void IntakeLoader::setWatchFolders(std::vector<std::string> folders) {
    impl_->lane->post([impl = impl_, folders = std::move(folders)]() mutable {
        impl->applyWatchFolders(std::move(folders));
    });
}

void IntakeLoader::setShareLinks(std::vector<std::string> links) {
    impl_->lane->post([impl = impl_, links = std::move(links)]() mutable { impl->applyShareLinks(std::move(links)); });
}

void IntakeLoader::setPalette(IntakePalette palette) {
    impl_->lane->post([impl = impl_, palette] { impl->applyPalette(palette); });
}

void IntakeLoader::shutdown() {
    if (impl_->stopped.exchange(true)) return;
    // Closed, not only cancelled: a call the lane starts after the
    // `stopped` check it already passed is refused instead of outliving
    // the sweep.
    impl_->settings.processes->closeReadLane();
    std::lock_guard<std::mutex> lock(impl_->statusMutex);
    impl_->status.state = LoaderState::Stopped;
}

LoaderStatus IntakeLoader::status() const {
    return impl_->currentStatus();
}

std::string IntakeLoader::statusLine() const {
    return jl::intake::statusLine(status());
}

JL_COMPONENT_END
