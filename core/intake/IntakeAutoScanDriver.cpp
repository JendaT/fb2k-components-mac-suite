//
//  IntakeAutoScanDriver.cpp
//  foo_jl_intake
//

#include "intake/IntakeAutoScanDriver.h"

#include "intake/IntakeAutoScanResult.h"  // the no-progress line
#include "intake/IntakeCapabilities.h"
#include "intake/IntakeLog.h"

#include <algorithm>
#include <chrono>

JL_COMPONENT_BEGIN(intake)

namespace {

// How long an ended gc mute stays when no later event passes it.
constexpr std::chrono::minutes kMuteLinger{10};

} // anonymous namespace

AutoScanDriver::AutoScanDriver(Host host)
    : host_(std::move(host)),
      presence_(host_.executor->makeLane("com.foobar2000.intake.autoscan", Priority::Utility)),
      scheduler_(host_.style) {}

// Counts the time the computer slept, like the wakeups.
AutoScanDriver::TimePoint AutoScanDriver::now() const {
    return TimePoint(std::chrono::duration_cast<TimePoint::duration>(host_.clock->continuous()));
}

std::shared_ptr<const AutoScanDriver::Snapshot> AutoScanDriver::currentSnapshot() const {
    std::lock_guard<std::mutex> lock(snapshotMutex_);
    return snapshot_;
}

// What the sink matches from now on.
void AutoScanDriver::publishSnapshot() {
    auto next = std::make_shared<Snapshot>();
    if (!stopped_) {
        if (scheduler_.enabled()) next->incomes = incomes_;
        next->mutes = mutes_;
    }
    std::lock_guard<std::mutex> lock(snapshotMutex_);
    snapshot_ = std::move(next);
}

// The CLI has no `scan` (one Info line per session, only while auto_scan is
// on: off, nothing would be scanned anyway).
void AutoScanDriver::logNotOffered() {
    if (notOfferedLogged_ || !statusSeen_ || scanOffered_ || !scheduler_.enabled()) return;
    notOfferedLogged_ = true;
    logInfo("auto-scan: the CLI" + (cliVersion_.empty() ? std::string() : " " + cliVersion_) +
            " does not offer scan; income folders are not scanned automatically");
}

// The presence lane only: never the main thread or the watcher's lane. The
// mount table decides first; nothing at or under a network mount is examined
// (classifyIncome).
IncomePresence AutoScanDriver::presenceOf(const AutoScanIncome &income, const std::vector<MountEntry> &mounts) const {
    const IncomeCheck check = classifyIncome(income.path, mounts, host_.readLink, host_.style);
    if (check.presence != IncomePresence::Local) return check.presence;
    return host_.isFolder(check.resolved) ? IncomePresence::Local : IncomePresence::Missing;
}

// The job on `token` has ended (`how`; `deferred`: the archives its scan left
// for the next one); the next wakeup follows.
void AutoScanDriver::endJob(uint64_t token, const std::string &name, AutoScanExit how,
                            const std::vector<std::string> &deferred) {
    const AutoScanResult result = scheduler_.exited(token, how, now(), deferred);
    if (result == AutoScanResult::NoProgress) {
        logInfo(autoScanNoProgressLine(name, autoScanDeferredKeys(deferred, host_.style).size()));
    } else if (result == AutoScanResult::Disabled) {
        logInfo("auto-scan: income " + name +
                " is not scanned automatically again this session (its scan was stopped at the 15-minute cap)");
    } else if (result == AutoScanResult::Pending && how != AutoScanExit::LaneTaken) {
        logDebug("auto-scan: new files in income " + name + " during its scan; scanning it again once they "
                 "stopped for 60 s");
    }
    scheduleWakeup();
}

void AutoScanDriver::afterPresence(const AutoScanJob &job, IncomePresence presence) {
    if (stopped_) return;
    const uint64_t token = job.token;
    const std::string name = job.income.name;
    if (!scheduler_.wanted(token)) {
        // Turned off, or the income removed, during the check: exited()
        // forgets it (whatever the exit), and nothing starts.
        endJob(token, name, AutoScanExit::Missing);
        return;
    }
    if (presence == IncomePresence::Missing) {
        logDebug("auto-scan: income " + name + " is missing or not mounted; not scanned");
        endJob(token, name, AutoScanExit::Missing);
        return;
    }
    const AutoScanDone done = [this, token, name](AutoScanExit how, const std::vector<std::string> &deferred) {
        if (!stopped_) endJob(token, name, how, deferred);
    };
    switch (host_.startScan(job, done)) {
        case AutoScanStart::Started:
            // Same turn of the main thread as wanted() above, so this holds;
            // the exit comes later, through `done`, which reschedules.
            scheduler_.started(token);
            return;
        case AutoScanStart::LaneTaken:
            endJob(token, name, AutoScanExit::LaneTaken);  // retried 5 s after the lane is seen busy
            return;
        case AutoScanStart::Refused:
            endJob(token, name, AutoScanExit::Refused);
            return;
    }
}

// From a wakeup that found an income due with the lane free (the wakeup arms
// nothing after calling this). The presence check runs with a fresh mount
// table; its result comes back to afterPresence, which starts the scan or ends
// the job. Every path ends with the scheduler's exit and scheduleWakeup
// (endJob).
void AutoScanDriver::startDue() {
    std::optional<AutoScanJob> next = scheduler_.next(now(), host_.laneFree());
    if (!next) {
        scheduleWakeup();  // not due after all: the next change, or the retry, arms one
        return;
    }
    presence_->post([this, job = std::make_shared<const AutoScanJob>(std::move(*next))] {
        const IncomePresence presence = presenceOf(job->income, host_.readMounts());
        host_.executor->postMain([this, job, presence] { afterPresence(*job, presence); });
    });
}

void AutoScanDriver::onWakeup() {
    if (stopped_) return;
    armedFor_.reset();
    const TimePoint at = now();
    const std::optional<TimePoint> next = scheduler_.nextWakeup(at, host_.laneFree());
    if (!next) return;  // nothing pending any more, or a job in flight (its exit reschedules)
    if (*next > at) {
        // Not due yet (later events postponed it), or due with the lane
        // busy (the 5 s retry).
        scheduleWakeup();
        return;
    }
    startDue();
}

// Arms the wakeup at the scheduler's nextWakeup, unless one is armed for that
// time or earlier (it re-checks when it fires).
void AutoScanDriver::scheduleWakeup() {
    if (stopped_) return;
    const TimePoint from = now();
    const std::optional<TimePoint> at = scheduler_.nextWakeup(from, host_.laneFree());
    if (!at) return;
    if (armedFor_ && *armedFor_ <= *at) return;
    armedFor_ = *at;
    const auto delay = std::max(std::chrono::ceil<WallTime::duration>(*at - from), WallTime::duration::zero());
    // The wall clock: a timer that stops in sleep would come late by the time
    // slept, which the scheduler's clock counts.
    wakeup_ = host_.executor->atWall(host_.clock->wall() + delay, [this] { onWakeup(); });
}

// One sink post. `snapshot` is the one the hits were found in.
void AutoScanDriver::noteHits(const AutoScanHits &hits, const Snapshot &snapshot) {
    if (stopped_) return;
    // A mute an event of this callback is past: events are delivered in id
    // order, so nothing it mutes can follow.
    if (!hits.passedMutes.empty()) dropMutes(hits.passedMutes);
    if (hits.incomes.empty() && hits.paths.empty()) return;
    std::vector<std::string> fresh;  // incomes that were idle until now
    if (isLogEnabled(LogLevel::Debug)) {
        for (size_t index : hits.incomes) {
            if (index < snapshot.incomes.size() &&
                scheduler_.state(snapshot.incomes[index].name) == AutoScanScheduler::State::Idle) {
                fresh.push_back(snapshot.incomes[index].name);
            }
        }
    }
    scheduler_.noteHits(hits, snapshot.incomes, now());
    for (const std::string &name : fresh) {
        if (scheduler_.state(name) != AutoScanScheduler::State::Pending) continue;  // disabled, or off
        logDebug("auto-scan: new files in income " + name + "; scanning it once they stopped for 60 s");
    }
    scheduleWakeup();
}

// Once per session (after the first Ready load and the leftover-run scan):
// every local income folder is due for one scan at once.
void AutoScanDriver::startupCheck() {
    if (stopped_ || !scheduler_.enabled() || incomes_.empty()) return;
    presence_->post([this, incomes = std::make_shared<const std::vector<AutoScanIncome>>(incomes_)] {
        const std::vector<MountEntry> mounts = host_.readMounts();
        std::vector<std::string> local;
        for (const AutoScanIncome &income : *incomes) {
            const IncomePresence presence = presenceOf(income, mounts);
            if (presence == IncomePresence::Local) local.push_back(income.name);
            logDebug("auto-scan: startup: income " + income.name + " is " + incomePresenceText(presence) +
                     (presence == IncomePresence::Local     ? ": scanning it once"
                      : presence == IncomePresence::Network ? ": scanned on new files only"
                                                            : ": not scanned"));
        }
        host_.executor->postMain([this, local = std::move(local)] {
            if (stopped_ || !scheduler_.enabled() || local.empty()) return;
            scheduler_.noteStartup(local, now());
            scheduleWakeup();
        });
    });
}

void AutoScanDriver::dropMutes(const std::vector<uint64_t> &ids) {
    const auto isOne = [&ids](uint64_t id) { return std::find(ids.begin(), ids.end(), id) != ids.end(); };
    const bool any = std::erase_if(mutes_, [&](const AutoScanMute &m) { return isOne(m.id); }) != 0;
    std::erase_if(lingers_, [&](const auto &linger) { return isOne(linger.first); });
    if (any) publishSnapshot();
}

void AutoScanDriver::sink(const std::vector<AutoScanEvent> &events) {
    std::shared_ptr<const Snapshot> snapshot = currentSnapshot();
    if (snapshot->incomes.empty() && snapshot->mutes.empty()) return;
    AutoScanHits hits = autoScanHits(events, snapshot->incomes, snapshot->mutes, host_.style);
    if (hits.empty()) return;
    host_.executor->postMain(
        [this, hits = std::move(hits), snapshot = std::move(snapshot)] { noteHits(hits, *snapshot); });
}

void AutoScanDriver::afterLoad(const LoaderStatus &status) {
    if (stopped_) return;
    statusSeen_ = true;
    scanOffered_ = cliSupportsCommand(status.cliInfo, CliCommand::Scan);
    cliVersion_ = status.cliInfo.cli;
    if (status.state == LoaderState::Ready) logNotOffered();
    // Without `scan`, or while the provider is inert (doc 03 "Inert state":
    // nothing mutating goes to that CLI; after a failed version gate the
    // status still holds the last passing version's commands and income
    // folders), the scheduler and the sink get no incomes: nothing is
    // counted, scheduled or scanned. The next load that is not inert brings
    // them back.
    const bool inert = status.state == LoaderState::Inert;
    incomes_ = scanOffered_ && !inert ? status.autoScanIncomes : std::vector<AutoScanIncome>();
    scheduler_.setIncomes(incomes_);
    publishSnapshot();
    if (status.state == LoaderState::Ready && !startupConsidered_) {
        startupConsidered_ = true;
        // After the leftover-run scan: a live execute run found there holds
        // the lane first, and the scans wait for it.
        if (scheduler_.enabled() && !incomes_.empty()) host_.afterRunScan([this] { startupCheck(); });
    }
    scheduleWakeup();
}

void AutoScanDriver::setEnabled(bool enabled) {
    if (stopped_ || scheduler_.enabled() == enabled) return;
    scheduler_.setEnabled(enabled);
    publishSnapshot();
    if (enabled) {
        logNotOffered();
        scheduleWakeup();
    }
}

bool AutoScanDriver::wanted(uint64_t token) const {
    return !stopped_ && scheduler_.wanted(token);
}

uint64_t AutoScanDriver::muteGc(const std::vector<std::string> &rootPaths) {
    if (stopped_) return 0;
    AutoScanMute mute;
    mute.paths = autoScanMutePaths(rootPaths, incomes_, host_.style);
    if (mute.paths.empty()) return 0;
    mute.id = nextMuteId_++;
    // Before gc is dispatched: every event of its renames has a later id.
    mute.startId = host_.currentEventId();
    mutes_.push_back(mute);
    publishSnapshot();
    logDebug("auto-scan: gc on " + std::to_string(mute.paths.size()) +
             " folder(s) in income folders: their events are no arrivals from event id " +
             std::to_string(mute.startId) + " until gc exits");
    return mute.id;
}

void AutoScanDriver::unmuteGc(uint64_t muteId) {
    if (stopped_ || muteId == 0) return;
    auto it = std::find_if(mutes_.begin(), mutes_.end(), [muteId](const AutoScanMute &m) { return m.id == muteId; });
    if (it == mutes_.end() || it->endId != kWatchSinceNow) return;
    // gc has exited: its events all have this id or an earlier one.
    it->endId = host_.currentEventId();
    publishSnapshot();
    // The first later event removes it (noteHits); with none, this does.
    lingers_[muteId] = host_.executor->atWall(host_.clock->wall() + kMuteLinger, [this, muteId] {
        if (!stopped_) dropMutes({muteId});
    });
}

void AutoScanDriver::shutdown() {
    if (stopped_) return;
    scheduler_.setEnabled(false);  // Pending dropped, a job in flight dropped at its exit
    stopped_ = true;
    wakeup_.reset();
    armedFor_.reset();
    lingers_.clear();
    incomes_.clear();
    mutes_.clear();
    publishSnapshot();  // empty: the sink matches nothing
}

JL_COMPONENT_END
