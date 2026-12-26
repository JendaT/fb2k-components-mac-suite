//
//  IntakeActivityHub.cpp
//  foo_jl_intake
//

#include "intake/IntakeActivityHub.h"

#include "intake/IntakeActionTable.h"

#include <algorithm>
#include <chrono>

JL_COMPONENT_BEGIN(intake)

namespace {

RunStatusLookup lookupIn(const IntakeView *view) {
    return [view](const std::string &id, IntakeStatus &status) {
        const IntakeRecord *record = view != nullptr ? view->snapshot().recordForId(id) : nullptr;
        if (record == nullptr) return false;
        status = record->status;
        return true;
    };
}

} // anonymous namespace

ActivityHub::ActivityHub(Services services) : services_(std::move(services)) {}

// One timer at the model's next expiry (a result's 10 s or a running entry's
// deadline). On the wall clock, the clock of nowMs: one that stops while the
// computer sleeps would keep the line of a result for another 8 s after a lid
// closed 2 s into its 10 s. Such a timer fires on waking when its time passed
// during sleep. The price: a wall clock set back delays it by as much (rare;
// the next change re-arms it).
void ActivityHub::scheduleExpiry() {
    expiry_.reset();
    if (stopped_) return;
    const int64_t now = nowMs();
    const std::optional<int64_t> next = model_.nextExpiry(now);
    if (!next) return;
    // A deadline already past: at once (1 ms).
    const Millis delay(std::max<int64_t>(*next - now, 0) + 1);
    expiry_ = services_.executor->atWall(services_.clock->wall() + delay, [this] {
        if (stopped_) return;
        model_.prune(nowMs());
        notifyChanged();
    });
}

void ActivityHub::notifyChanged() {
    scheduleExpiry();
    if (onChange_) onChange_();
}

// The label of `id` in `view`, else in the current view (or its id).
std::string ActivityHub::labelIn(const IntakeView *view, const std::string &id) const {
    if (id.empty()) return std::string();
    if (const IntakeRecord *record = view != nullptr ? view->snapshot().recordForId(id) : nullptr) {
        return albumLabel(actionRootFor(*record), services_.style);
    }
    return labelFor(id);
}

// One view against every tracked run.
void ActivityHub::stepRuns(const std::shared_ptr<const IntakeView> &view) {
    if (stopped_ || runs_.empty() || !view) return;
    const RunStatusLookup lookup = lookupIn(view.get());
    bool changed = false;
    for (auto &[key, run] : runs_) {
        if (!run.update(lookup)) continue;
        if (model_.progress(key, run.done(), run.total(), labelIn(view.get(), run.current()))) changed = true;
    }
    if (changed) notifyChanged();
}

int64_t ActivityHub::nowMs() const {
    return std::chrono::duration_cast<Millis>(services_.clock->wall().time_since_epoch()).count();
}

void ActivityHub::setChangeHandler(std::function<void()> handler) {
    onChange_ = std::move(handler);
}

void ActivityHub::begin(const std::string &key, ActivityKind kind, size_t count, const std::string &firstLabel) {
    if (stopped_) return;
    model_.begin(key, kind, count, firstLabel, nowMs());
    notifyChanged();
}

void ActivityHub::beginRun(const std::string &stem, CliCommand command, const std::vector<std::string> &ids,
                           const std::string &firstLabel) {
    if (stopped_) return;
    const std::string key = activityRunKey(stem);
    const bool resume = command == CliCommand::Resume;
    model_.begin(key, resume ? ActivityKind::Resume : ActivityKind::Execute, ids.size(), firstLabel, nowMs());
    const std::shared_ptr<const IntakeView> view = services_.currentView();
    RunProgress run;
    run.start(ids, resume, lookupIn(view.get()));
    // An adopted run may be half done already.
    model_.progress(key, run.done(), run.total(), labelIn(view.get(), run.current()));
    runs_[key] = std::move(run);
    runsTracked_.store(true, std::memory_order_relaxed);
    notifyChanged();
}

void ActivityHub::deadline(const std::string &key, int64_t afterMs, const ActivityResult &result) {
    if (stopped_) return;
    // The line does not change now: only the timer is re-armed.
    if (model_.deadline(key, nowMs() + afterMs, result)) scheduleExpiry();
}

void ActivityHub::rename(const std::string &key, ActivityKind kind, size_t count, const std::string &firstLabel) {
    if (stopped_) return;
    if (model_.rename(key, kind, count, firstLabel)) notifyChanged();
}

void ActivityHub::progress(const std::string &key, uint32_t done, uint32_t total, const std::string &currentLabel) {
    if (stopped_) return;
    if (model_.progress(key, done, total, currentLabel)) notifyChanged();
}

void ActivityHub::end(const std::string &key, const ActivityResult &result, std::optional<size_t> count) {
    if (stopped_) return;
    runs_.erase(key);
    runsTracked_.store(!runs_.empty(), std::memory_order_relaxed);
    if (model_.end(key, result, nowMs(), count)) notifyChanged();
}

void ActivityHub::clear() {
    if (stopped_) return;
    model_.clear();
    runs_.clear();
    runsTracked_.store(false, std::memory_order_relaxed);
    stopped_ = true;
    expiry_.reset();
    if (onChange_) onChange_();
}

void ActivityHub::viewPublished(const std::shared_ptr<const IntakeView> &view) {
    if (!view || !runsTracked_.load(std::memory_order_relaxed)) return;
    services_.executor->postMain([this, view] { stepRuns(view); });
}

std::string ActivityHub::labelFor(const std::string &id, const std::string &rootPath) const {
    const std::shared_ptr<const IntakeView> view = services_.currentView();
    if (const IntakeRecord *record = view ? view->snapshot().recordForId(id) : nullptr) {
        return albumLabel(actionRootFor(*record), services_.style);
    }
    ActionRoot root;
    root.id = id;
    root.rootPath = rootPath;
    return albumLabel(root, services_.style);
}

JL_COMPONENT_END
