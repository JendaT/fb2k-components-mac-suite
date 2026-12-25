//
//  IntakeAutoScanDriver.h
//  foo_jl_intake
//
//  B12, the working side of the automatic income scan (the rules are in
//  IntakeAutoScan): `intake scan <income>` runs by itself when new
//  files land in an income folder. This module owns the session's
//  AutoScanScheduler and the snapshot the watcher's sink matches events
//  against, and feeds the scheduler from three places:
//   - The watcher's event sink (IntakeService gives IntakeWatcher
//     sink()): on the watcher's lane, one callback's events
//     against the snapshot (the income entries and gc's mutes;
//     autoScanHits, pure string work), and one block to the main thread
//     only when something counted (an income with new files, a file opened
//     or closed, a mute passed), which notes it in the scheduler.
//   - Every load attempt (IntakeService's onLoadFinished hands the status to
//     afterLoad on the main thread): the income entries
//     (LoaderStatus::autoScanIncomes, the loader's watch set spelling) go to
//     the scheduler and the snapshot, or none while the CLI's `version`
//     does not list `scan` (then nothing is scanned automatically; one Info
//     line per session while auto_scan is on) and none while the load left
//     the provider inert (doc 03 "Inert state", e.g. a failed version gate:
//     nothing mutating goes to that CLI). After the first Ready load
//     of the session, with auto_scan on, once the leftover-run scan is done
//     (Host::afterRunScan), the presence check runs for every income
//     folder on a lane of its own: each local one is due for one startup scan
//     at once (noteStartup); one on a network volume is scanned on events
//     only, a missing one not at all.
//   - The auto_scan setting (setEnabled, from on_init and
//     IntakeService::applySettings): off drops the pending scans, the sink
//     matches nothing and a scan in flight is dropped when it exits; on
//     starts nothing by itself (the next event does).
//  After each of them the next wakeup is armed at the scheduler's
//  nextWakeup: one timer on the wall clock (so it fires on time
//  after the computer slept), replaced only by an earlier one. A wakeup that
//  finds nothing due yet (later events postponed it; the lane is busy: the
//  5 s retry) arms the next one; one that finds an income due with the
//  lane free starts the job.
//
//  A job (PLAN-B12 step 5): next() hands out the income; its presence is
//  checked on that lane; back on the main thread, a job dropped
//  meanwhile (auto_scan off, the income removed) ends there, a missing or
//  unmounted folder ends it (one Debug line; Idle), and otherwise
//  Host::startScan (IntakeActions) takes the lane (LaneHolder::Scan)
//  and starts `scan <income> --json`: a lane taken meanwhile (a click, the
//  leftover-run scan, an Execute follow-up waiting for its reload) puts it
//  back (Pending, retried 5 s later), no CLI configuration or an inert
//  provider ends it (Refused). A started scan is Running until
//  IntakeActions hands back its exit (Finished, Refused for E_NO_CLI or a
//  refused request, CapKilled at the 15-minute cap, after which the income
//  is not scanned again this session: one Info line). Every path ends with
//  the scheduler's exit and the next wakeup. The scan's own lines, status
//  bar entry and refresh are IntakeActions'. With CLI 0.5.0 the exit also
//  carries the archives the scan left (`deferred`): the scheduler makes
//  the income due again 5 s later, or, when they are the ones the scan
//  before it left, logs one Info line and waits for new files. Such an
//  exit comes only once the propose after the scan has ended, a chunked
//  one included, so nothing is scanned between its chunks.
//
//  gc mutes (PLAN-B12 step 6): gc renames a root's files into its staging
//  folder, and those renames at the old paths would look like arrivals.
//  IntakeActions' runMutation calls muteGc before it dispatches a
//  gc (a click, or the Execute follow-up's delete on its held token): the
//  roots' folders, rewritten to the spelling FSEvents reports through the
//  income entries (autoScanMutePaths), are muted from the current FSEvents
//  event id on; unmuteGc, when gc exits or does not start, sets the
//  end id. The sink drops the events under those folders with ids in
//  between, whenever it sees them; the mute goes with the first callback
//  that carries a later id, or 10 minutes after gc exited.
//
//  Presence (the presence lane only, never the main thread or the watcher's
//  lane): the mount table first (Host::readMounts), then
//  classifyIncome with Host::readLink, which never examines anything at or
//  under a network mount point, and Host::isFolder when the
//  folder is local.
//
//  Shutdown (shutdown(), on_quit right after actionsShutdown): the
//  scheduler is turned off, the snapshot and the mutes emptied and a
//  stopped flag set; every task on the main thread (sink posts, presence results,
//  scan exits, wakeups, mute timers) checks it. A scan still running goes
//  on (mutating calls are not killed before the 15-minute cap) and its
//  result is dropped. Tasks may still come after on_quit: whoever makes the
//  session's driver never destroys it.
//
//  Thread-safety: everything here is main-thread only except sink(),
//  which runs on the watcher's lane.
//

#pragma once

#include "common/Base.h"
#include "common/Executor.h"
#include "common/Path.h"

#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

#include "intake/IntakeAutoScan.h"
#include "intake/IntakeLoadPolicy.h"

JL_COMPONENT_BEGIN(intake)

// How Host::startScan went.
enum class AutoScanStart {
    Started,   // the scan is on its way; `done` runs once, later
    LaneTaken, // the lane is not free (see Host::laneFree): nothing started
    Refused,   // no CLI configuration (intake not running, no CLI path) or intake is inert: nothing started,
               // one Info line
};

// The exit of a started scan, and with Finished the archives it left for the
// next one (CLI 0.5.0).
using AutoScanDone = std::function<void(AutoScanExit how, const std::vector<std::string> &deferred)>;

class AutoScanDriver {
public:
    // All of it is required.
    struct Host {
        std::shared_ptr<Executor> executor;
        std::shared_ptr<Clock> clock;
        path::Style style = path::kNative;

        // On the presence lane, where a disk may take its time.
        MountReader readMounts;
        LinkReader readLink;
        std::function<bool(const std::string &path)> isFolder;  // of a local path; a link is none

        // Main thread. Every change to a watched folder from now on gets a
        // later id than this one.
        EventIdReader currentEventId;
        // Main thread: a mutating call could take the lane now.
        std::function<bool()> laneFree;
        // Main thread: `scan <income>` for the job. `done` runs once on the
        // main thread, later, and only after Started.
        std::function<AutoScanStart(const AutoScanJob &job, AutoScanDone done)> startScan;
        // Main thread: runs `fn` once the leftover-run scan is done, at once
        // when it is; never after on_quit.
        std::function<void(std::function<void()> fn)> afterRunScan;
    };
    explicit AutoScanDriver(Host host);
    AutoScanDriver(const AutoScanDriver &) = delete;
    AutoScanDriver &operator=(const AutoScanDriver &) = delete;

    // The watcher's lane (IntakeWatcher's event sink): see the top of this
    // file. Reads only the snapshot; posts to the main thread.
    void sink(const std::vector<AutoScanEvent> &events);

    // Main thread, after every load attempt (see the top of this file).
    void afterLoad(const LoaderStatus &status);

    // Main thread: the auto_scan setting, from on_init (before the service
    // starts) and on every change.
    void setEnabled(bool enabled);

    // Main thread (IntakeActions): the job on `token` (AutoScanJob) is in
    // flight and not dropped, so the archives its scan left bring a rescan.
    bool wanted(uint64_t token) const;

    // Main thread (IntakeActions runMutation): a gc on `rootPaths` (the CLI's
    // spelling) is about to be dispatched; its renames under those folders are
    // no arrivals from now on (see the top of this file). Returns the mute's
    // handle for unmuteGc, or 0 when nothing was muted (no root in an
    // income folder, the CLI has no scan, after on_quit).
    uint64_t muteGc(const std::vector<std::string> &rootPaths);

    // Main thread: that gc has exited (or did not start). 0 does nothing.
    void unmuteGc(uint64_t muteId);

    // Main thread (on_quit, after actionsShutdown). Idempotent.
    void shutdown();

private:
    using TimePoint = AutoScanScheduler::TimePoint;

    // What the sink matches one callback against. Immutable once published: a
    // sink call keeps the one it took, and its post hands that same one to
    // noteHits (hits name incomes by index into it).
    struct Snapshot {
        std::vector<AutoScanIncome> incomes;  // empty while auto-scan is off, the CLI has no scan, or after quit
        std::vector<AutoScanMute> mutes;      // gc's (PLAN-B12 step 6)
    };

    TimePoint now() const;
    std::shared_ptr<const Snapshot> currentSnapshot() const;
    void publishSnapshot();
    void logNotOffered();
    IncomePresence presenceOf(const AutoScanIncome &income, const std::vector<MountEntry> &mounts) const;
    void endJob(uint64_t token, const std::string &name, AutoScanExit how, const std::vector<std::string> &deferred = {});
    void afterPresence(const AutoScanJob &job, IncomePresence presence);
    void startDue();
    void onWakeup();
    void scheduleWakeup();
    void noteHits(const AutoScanHits &hits, const Snapshot &snapshot);
    void startupCheck();
    void dropMutes(const std::vector<uint64_t> &ids);

    const Host host_;
    const std::shared_ptr<Lane> presence_;

    // Main thread.
    AutoScanScheduler scheduler_;
    std::vector<AutoScanIncome> incomes_;     // the scheduler's: the last load's, none while the CLI has no scan
    std::vector<AutoScanMute> mutes_;         // in force (PLAN-B12 step 6)
    std::map<uint64_t, TimerToken> lingers_;  // the ends of the mutes whose gc has exited
    bool stopped_ = false;                    // after shutdown() (on_quit)
    bool statusSeen_ = false;                 // a load attempt has ended
    bool scanOffered_ = false;                // its CLI lists `scan`
    std::string cliVersion_;                  // its `cli`, for the Info line below
    bool notOfferedLogged_ = false;           // that Info line, once per session
    bool startupConsidered_ = false;          // the session's first Ready load has come
    TimerToken wakeup_;
    std::optional<TimePoint> armedFor_;       // when it fires; none: nothing armed
    uint64_t nextMuteId_ = 1;                 // the next gc mute's handle

    // Main writes, the watcher's lane reads.
    mutable std::mutex snapshotMutex_;
    std::shared_ptr<const Snapshot> snapshot_ = std::make_shared<const Snapshot>();
};

JL_COMPONENT_END
