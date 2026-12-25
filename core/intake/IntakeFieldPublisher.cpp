//
//  IntakeFieldPublisher.cpp
//  foo_jl_intake
//

#include "intake/IntakeFieldPublisher.h"

#include "common/Numbers.h"
#include "common/Text.h"
#include "intake/IntakeFields.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeSlowVolumeGuard.h"

#include <algorithm>
#include <chrono>
#include <unordered_set>
#include <utility>

JL_COMPONENT_BEGIN(intake)

namespace {

// A replaced state is deleted this long after the swap: far beyond any
// value() call (microseconds).
constexpr Millis kRetireDelay{10000};
// At most one refresh per this interval (SimPlaylist re-lays out, and v2
// regroups, on every refresh).
constexpr MonoTime kRefreshInterval = std::chrono::seconds(1);
// The first refresh after a quiet spell waits this long, so a burst of
// publishes (a load right after a seed) costs one refresh.
constexpr MonoTime kRefreshCoalesce = std::chrono::milliseconds(250);

constexpr std::string_view kVolumesPrefix = "/Volumes/";

bool containsId(const std::vector<std::string> &ids, std::string_view id) {
    return std::any_of(ids.begin(), ids.end(), [id](const std::string &s) { return text::equalsAsciiCase(s, id); });
}

uint64_t micros(MonoTime t) {
    return static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::microseconds>(t).count());
}

std::string millisText(uint64_t us) {
    return num::fixed(static_cast<double>(us) / 1000.0, 1) + " ms";
}

bool underVolumes(const std::string &mountPoint) {
    return mountPoint.size() > kVolumesPrefix.size() && text::startsWithAsciiCase(mountPoint, kVolumesPrefix);
}

void noteSlowCall(const char *what, const std::string &argument, uint64_t us) {
    if (!isSlowNativePathCall(us)) return;
    logInfo(std::string("fields: ") + what + " took " + std::to_string(us / 1000) + " ms for " + argument);
}

} // anonymous namespace

struct FieldPublisher::RefreshJob {
    FieldDirtySet dirty;
    std::shared_ptr<const VolumeTable> volumes;
    std::shared_ptr<FieldRows> rows;
    size_t rowCount = 0;
    size_t matchedRows = 0;
    bool anyKept = false;
    MonoTime started{};
    uint64_t mainMicros = 0;
};

struct FieldPublisher::SeedResult {
    std::vector<VolumeEntry> entries;
    std::vector<std::string> mountPoints;  // every mount point, for mergeSeededVolumes
    size_t volumeMounts = 0;               // mounts under /Volumes
    uint64_t micros = 0;
};

FieldPublisher::FieldPublisher(Host host)
    : host_(std::move(host)),
      seedLane_(host_.executor->makeLane("com.foobar2000.intake.fields-seed", Priority::Utility)),
      filterLane_(host_.executor->makeLane("com.foobar2000.intake.fields-refresh", Priority::Utility)) {}

FieldPublisher::~FieldPublisher() {
    delete state_.load();
    for (const auto &old : retired_) delete old.first;
}

// --- values ---

bool FieldPublisher::value(uint32_t index, const std::function<const char *()> &readPath, std::string_view &out) {
    if (index >= kIntakeFieldCount) return false;
    // Sequentially consistent with swapState(): either that publish sees the
    // flag and diffs, or this load returns its state (or a later one).
    if (!used_.load(std::memory_order_seq_cst)) used_.store(true, std::memory_order_seq_cst);
    const FieldState *state = state_.load(std::memory_order_seq_cst);
    if (state == nullptr || !state->showsValues()) return false;
    const char *path = readPath();
    if (path == nullptr) return false;
    thread_local FieldScratch scratch;
    return state->value(index, path, scratch, out);
}

// --- publication (main thread) ---

void FieldPublisher::retire(const FieldState *old) {
    if (old == nullptr) return;
    retired_[old] = host_.executor->after(kRetireDelay, [this, old] {
        if (quitting_.load()) return;
        const std::unique_ptr<const FieldState> last(old);
        retired_.erase(last.get());
    });
}

// Swaps in a state built from view_ and volumes_ and retires the old one.
// True when the fields are in use: the caller then adds its diff.
bool FieldPublisher::swapState() {
    const FieldState *next = new FieldState(view_, volumes_);
    const FieldState *old = state_.exchange(next, std::memory_order_seq_cst);
    const bool used = used_.load(std::memory_order_seq_cst);
    retire(old);
    return used;
}

void FieldPublisher::scheduleRefresh() {
    if (quitting_.load() || refreshScheduled_ || refreshRunning_ || dirty_.empty()) return;
    MonoTime delay = kRefreshCoalesce;
    if (lastRefresh_) delay = std::max(delay, kRefreshInterval - (now() - *lastRefresh_));
    refreshScheduled_ = true;
    refreshTimer_ = host_.executor->after(std::chrono::ceil<Millis>(delay), [this] {
        refreshScheduled_ = false;
        runRefresh();
    });
}

void FieldPublisher::swapView(std::shared_ptr<const IntakeView> view) {
    const std::shared_ptr<const IntakeView> previous = std::exchange(view_, std::move(view));
    if (!swapState()) return;
    addViewChanges(previous.get(), view_.get(), dirty_);
    scheduleRefresh();
}

void FieldPublisher::publishVolumes(std::shared_ptr<const VolumeTable> next) {
    if (next->sameAs(*volumes_)) return;
    const std::shared_ptr<const VolumeTable> previous = std::exchange(volumes_, std::move(next));
    if (!swapState()) return;
    addVolumeChanges(*previous, *volumes_, view_.get(), dirty_);
    scheduleRefresh();
}

// --- refresh ---

void FieldPublisher::finishRefresh(RefreshJob &job) {
    refreshRunning_ = false;
    if (quitting_.load()) return;
    const MonoTime start = now();
    if (job.anyKept) job.rows->refresh();
    job.mainMicros += micros(now() - start);
    lastRefresh_ = now();
    if (isLogEnabled(LogLevel::Debug)) {
        logDebug("fields: refreshed " + std::to_string(job.matchedRows) + " of " + std::to_string(job.rowCount) +
                 " playlist rows in " + millisText(micros(now() - job.started)) + " (main thread " +
                 millisText(job.mainMicros) + ", " + std::to_string(job.dirty.keyCount()) + " root key(s))");
    }
    scheduleRefresh();  // what changed while this one ran
}

void FieldPublisher::filterRows(RefreshJob &job) const {
    FieldScratch scratch;
    std::unordered_set<const void *> seen;
    for (size_t row = 0; row < job.rowCount; row++) {
        if (quitting_.load(std::memory_order_relaxed)) break;
        const char *path = job.rows->path(row);
        if (path == nullptr || !job.dirty.matches(path, *job.volumes, scratch)) continue;
        job.matchedRows++;
        if (seen.insert(job.rows->track(row)).second) job.rows->keep(row);
    }
    job.anyKept = !seen.empty();
    job.rows->releaseRows();  // the references to every row, dropped here rather than on the main thread
}

void FieldPublisher::runRefresh() {
    if (quitting_.load() || refreshRunning_ || dirty_.empty()) return;
    auto job = std::make_shared<RefreshJob>();
    job->started = now();
    job->dirty = std::exchange(dirty_, FieldDirtySet());
    job->volumes = volumes_;
    job->rows = host_.readRows();
    job->rowCount = job->rows->count();
    job->mainMicros = micros(now() - job->started);
    refreshRunning_ = true;
    // The row tests (one path mapping per row, tens of milliseconds for
    // 80k rows) run off the main thread.
    filterLane_->post([this, job] {
        filterRows(*job);
        host_.executor->postMain([this, job] { finishRefresh(*job); });
    });
}

// --- volume seed ---

// The seed's lane: two timed calls per mount under /Volumes.
FieldPublisher::SeedResult FieldPublisher::seed() const {
    SeedResult r;
    const MonoTime start = now();
    // The time a call took and what it gave; "" when it threw.
    const auto timed = [this](const auto &call, const std::string &argument, const char *name) {
        std::string out;
        const MonoTime from = now();
        try {
            out = call(argument);
        } catch (...) {
            out.clear();
        }
        noteSlowCall(name, argument, micros(now() - from));
        return out;
    };
    for (const MountEntry &m : host_.readMounts()) {
        r.mountPoints.push_back(m.mountPoint);
        if (!underVolumes(m.mountPoint)) continue;
        r.volumeMounts++;
        if (quitting_.load()) continue;  // no foobar2000 call during shutdown
        const std::string root = m.mountPoint + "/";
        const std::string canonical = timed(host_.canonicalPath, root, "g_get_canonical_path");
        const std::string_view uuid = volumeIdOfRoot(canonical);
        if (uuid.empty()) {
            logDebug("fields: " + root + " has no volume id (canonical form \"" + canonical + "\")");
            continue;
        }
        const std::string native = timed(host_.nativePath, canonical, "g_get_native_path");
        std::string volumeRoot = native.empty() ? std::string() : volumeRootFromNative(native);
        if (volumeRoot.empty()) {
            logDebug("fields: " + canonical + " (from " + root + ") does not convert back to a native path");
            continue;
        }
        r.entries.push_back({std::string(uuid), std::move(volumeRoot)});
    }
    r.micros = micros(now() - start);
    return r;
}

void FieldPublisher::finishSeed(SeedResult &result, const std::string &why) {
    seedRunning_ = false;
    if (quitting_.load()) return;
    std::shared_ptr<const VolumeTable> next = mergeSeededVolumes(result.entries, *volumes_, result.mountPoints);
    if (isLogEnabled(LogLevel::Debug)) {
        logDebug("fields: volume table (" + why + "): " + std::to_string(next->size()) + " volume id(s), " +
                 std::to_string(result.volumeMounts) + " mount(s) under /Volumes, " + millisText(result.micros) + ": " +
                 next->describe());
    }
    publishVolumes(std::move(next));
    if (std::exchange(seedAgain_, false)) startSeed("again");
}

void FieldPublisher::startSeed(std::string why) {
    seedRunning_ = true;
    seedLane_->post([this, why = std::move(why)] {
        auto result = std::make_shared<SeedResult>(seed());
        host_.executor->postMain([this, result, why] { finishSeed(*result, why); });
    });
}

// --- learning from the decorate path ---

void FieldPublisher::learnOnMain(const std::string &id, const std::string &root) {
    {
        std::lock_guard<std::mutex> lock(learnMutex_);
        std::erase(learnPending_, id);
    }
    if (quitting_.load() || volumes_->rootFor(id) != nullptr) return;
    logDebug("fields: learned mac-volume " + id + " at " + root + " from a decorated row");
    publishVolumes(volumes_->withVolume(id, root));
}

// Any thread; out of line from noteNativePath (an unknown volume).
// The rows of an id already on its way, or refused, stop at the first
// check, before anything is allocated.
void FieldPublisher::learnVolume(std::string_view itemPath, std::string_view uuid, const char *native) {
    {
        std::lock_guard<std::mutex> lock(learnMutex_);
        if (containsId(learnPending_, uuid) || containsId(learnRefused_, uuid)) return;
    }
    const std::string id(uuid);
    const std::string root = learnedVolumeRoot(itemPath, native);
    {
        std::lock_guard<std::mutex> lock(learnMutex_);
        if (containsId(learnPending_, id) || containsId(learnRefused_, id)) return;
        (root.empty() ? learnRefused_ : learnPending_).push_back(id);
    }
    if (root.empty()) {
        logDebug("fields: mac-volume " + id + " not learned: \"" + native +
                 "\" does not end with the row's path after the volume id");
        return;
    }
    host_.executor->postMain([this, id, root] { learnOnMain(id, root); });
}

// --- entry points ---

void FieldPublisher::noteUsed() {
    used_.store(true, std::memory_order_seq_cst);
}

void FieldPublisher::start() {
    if (started_ || quitting_.load()) return;
    started_ = true;
    startSeed("start");
}

void FieldPublisher::publishView(std::shared_ptr<const IntakeView> view) {
    if (quitting_.load()) return;
    host_.executor->postMain([this, view = std::move(view)] {
        if (!quitting_.load()) swapView(view);
    });
}

void FieldPublisher::reseedVolumes(const char *why) {
    if (!started_ || quitting_.load()) return;
    {
        std::lock_guard<std::mutex> lock(learnMutex_);
        learnRefused_.clear();
    }
    if (seedRunning_) {
        seedAgain_ = true;
        return;
    }
    startSeed(why != nullptr ? why : "reseed");
}

void FieldPublisher::noteNativePath(const char *itemPath, const char *native) {
    // Not gated on used_: a host keeps the decorations of rows it already
    // drew and does not decorate them again when a field is first used, so
    // a volume skipped before then would stay unknown (and its rows without
    // a value) until something else re-decorated one of them.
    if (itemPath == nullptr || native == nullptr || itemPath == native || quitting_.load(std::memory_order_relaxed)) {
        return;
    }
    std::string_view uuid;
    std::string_view rest;
    if (!splitMacVolumePath(itemPath, uuid, rest)) return;
    // A retired state lives 10 s after its swap: far beyond this lookup.
    const FieldState *state = state_.load(std::memory_order_acquire);
    if (state != nullptr && state->volumes()->rootFor(uuid) != nullptr) return;
    learnVolume(itemPath, uuid, native);
}

void FieldPublisher::shutdown() {
    quitting_.store(true);
}

JL_COMPONENT_END
