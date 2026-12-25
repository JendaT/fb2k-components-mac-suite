//
//  QueueStore.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/QueueStore.h"

JL_COMPONENT_BEGIN(scrobble)

static constexpr Millis kSaveDelay{2000};

QueueStore::QueueStore(std::shared_ptr<Clock> clock, std::shared_ptr<Executor> executor, std::shared_ptr<QueueFile> file)
    : clock_(std::move(clock)), executor_(std::move(executor)), file_(std::move(file)),
      writes_(executor_->makeLane("scrobble.queue", Priority::Default)) {}

void QueueStore::enqueue(const Track& track) {
    if (!track.isValid(wholeSeconds(clock_->wall()))) return;
    {
        const std::lock_guard lock(mutex_);
        queue_.enqueue(track);
    }
    notify();
}

std::vector<Track> QueueStore::dequeue(std::size_t count) {
    const std::lock_guard lock(mutex_);
    return queue_.dequeue(count);
}

void QueueStore::markSubmitted(const std::vector<Track>& tracks) {
    if (tracks.empty()) return;
    {
        const std::lock_guard lock(mutex_);
        queue_.markSubmitted(tracks, clock_->wall());
    }
    notify();
    saveSoon();
}

void QueueStore::requeue(const std::vector<Track>& tracks) {
    if (tracks.empty()) return;
    {
        const std::lock_guard lock(mutex_);
        queue_.requeue(tracks);
    }
    notify();
    saveSoon();
}

void QueueStore::remove(const std::set<std::string>& submissionIds) {
    if (submissionIds.empty()) return;
    {
        const std::lock_guard lock(mutex_);
        queue_.remove(submissionIds);
    }
    notify();
    saveSoon();
}

bool QueueStore::isDuplicate(const Track& track) {
    const std::lock_guard lock(mutex_);
    return queue_.isDuplicate(track, clock_->wall());
}

std::vector<Track> QueueStore::pending() const {
    const std::lock_guard lock(mutex_);
    return queue_.pending();
}

std::size_t QueueStore::pendingCount() const {
    const std::lock_guard lock(mutex_);
    return queue_.pending().size();
}

std::size_t QueueStore::inFlightCount() const {
    const std::lock_guard lock(mutex_);
    return queue_.inFlightCount();
}

void QueueStore::load() {
    std::optional<std::vector<Track>> saved = file_->load();
    if (!saved) return;
    const std::lock_guard lock(mutex_);
    queue_.replacePending(std::move(*saved));
}

// Posted under the lock, so an older state is never written over a newer one
void QueueStore::save() {
    const std::lock_guard lock(mutex_);
    writes_->post([file = file_, pending = queue_.pending()] { file->save(pending); });
}

void QueueStore::saveNow() {
    save();
    writes_->runAndWait([] {});
}

void QueueStore::saveSoon() {
    executor_->postMain(life_.guard([this] {
        saveTimer_ = executor_->after(kSaveDelay, [this] { save(); }, WhileTracking::Wait);
    }));
}

void QueueStore::notify() {
    executor_->postMain(life_.guard([this] { changed.notify(); }));
}

JL_COMPONENT_END
