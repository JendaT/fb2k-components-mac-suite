#include "common/QueuedLane.h"
#include <algorithm>
#include <cassert>
#include <condition_variable>
#include <deque>
#include <map>
#include <mutex>
JL_BEGIN
namespace {
thread_local const void* currentLane = nullptr;

void run(Task& t, const void* lane) noexcept {
    const void* outer = std::exchange(currentLane, lane);
    t();
    t = nullptr;
    currentLane = outer;
}
}

struct QueuedLane::State : std::enable_shared_from_this<State> {
    struct Entry { std::uint64_t id = 0; Task task; bool* done = nullptr; };   // done: somebody waits for it
    struct Delayed { Task task; TimerToken timer; };

    State(std::unique_ptr<LaneHost> h, int w) : host(std::move(h)), width(static_cast<std::size_t>(w)) {}

    const std::unique_ptr<LaneHost> host;
    const std::size_t width;
    std::mutex mutex;
    std::condition_variable changed;
    std::deque<Entry> pending;
    std::map<std::uint64_t, Delayed> delayed;
    std::uint64_t lastId = 0;
    std::size_t started = 0;                                       // calls of runOne that the host still owes or is in
    std::size_t running = 0, discarding = 0;
    bool suspended = false;

    // With the lock held: how many more runOne the host has to start. One too many finds nothing to do.
    std::size_t claim() {
        if (suspended || running >= width) return 0;
        const std::size_t n = std::min(width - started, pending.size());
        started += n;
        return n;
    }
    void start(std::size_t n) {
        for (; n > 0; --n) host->start([self = shared_from_this()] { self->runOne(); });
    }
    // Takes the lock away while the first task runs.
    void runFront(std::unique_lock<std::mutex>& lock) {
        Entry e = std::move(pending.front());
        pending.pop_front();
        lock.unlock();
        run(e.task, this);
        lock.lock();
        if (e.done) *e.done = true;
    }
    void runOne() {
        std::unique_lock lock(mutex);
        if (suspended || pending.empty() || running >= width) { --started; return; }
        ++running;
        runFront(lock);
        --running;
        --started;
        const std::size_t n = claim();
        changed.notify_all();
        lock.unlock();
        start(n);
    }
    void push(Entry e) {
        std::unique_lock lock(mutex);
        pending.push_back(std::move(e));
        const std::size_t n = claim();
        lock.unlock();
        start(n);
    }
    // Captures are destroyed without the lock, since they may call back, but before the lane is idle.
    template <class Tasks> void discard(std::unique_lock<std::mutex>& lock, Tasks&& tasks) {
        ++discarding;
        lock.unlock();
        tasks.clear();
        lock.lock();
        --discarding;
        changed.notify_all();
    }
    void fire(std::uint64_t id) {
        TimerToken timer;                                          // outlives the lock
        std::unique_lock lock(mutex);
        const auto it = delayed.find(id);
        if (it == delayed.end()) return;
        timer = std::move(it->second.timer);
        pending.push_back({id, std::move(it->second.task)});
        delayed.erase(it);
        const std::size_t n = claim();
        lock.unlock();
        start(n);
    }
    void cancel(std::uint64_t id) {
        std::unique_lock lock(mutex);
        std::vector<Delayed> gone;
        if (const auto it = delayed.find(id); it != delayed.end()) {
            gone.push_back(std::move(it->second));
            delayed.erase(it);
        } else if (const auto p = std::ranges::find(pending, id, &Entry::id); p != pending.end()) {
            gone.push_back({std::move(p->task), {}});
            pending.erase(p);
        } else {
            return;
        }
        discard(lock, gone);
    }
};

QueuedLane::QueuedLane(std::unique_ptr<LaneHost> host, int width)
    : state_(std::make_shared<State>(std::move(host), std::max(width, 1))) {}

void QueuedLane::post(Task t) { state_->push({0, std::move(t)}); }

void QueuedLane::runAndWait(Task t) {
    State& s = *state_;
    assert(s.width == 1);
    assert(currentLane != &s);                                     // it would wait for itself
    bool done = false;
    {
        std::lock_guard lock(s.mutex);
        s.pending.push_back({0, std::move(t), &done});
    }
    // This thread works off the queue up to its own task. A worker may get there first.
    s.host->sync([&s, &done] {
        std::unique_lock lock(s.mutex);
        while (!done) {
            s.changed.wait(lock, [&] { return done || (!s.suspended && s.running == 0); });
            if (done) break;
            s.running = 1;
            while (!done && !s.suspended) s.runFront(lock);
            s.running = 0;
            s.changed.notify_all();
        }
    });
    std::unique_lock lock(s.mutex);
    const std::size_t n = s.claim();
    lock.unlock();
    s.start(n);
}

TimerToken QueuedLane::after(Millis delay, Task t) {
    State& s = *state_;
    std::unique_lock lock(s.mutex);
    const std::uint64_t id = ++s.lastId;
    s.delayed[id].task = std::move(t);
    lock.unlock();
    TimerToken timer = s.host->timer(delay, [self = state_, id] { self->fire(id); });
    lock.lock();
    if (const auto it = s.delayed.find(id); it != s.delayed.end()) it->second.timer = std::move(timer);
    lock.unlock();
    return TimerToken([weak = std::weak_ptr(state_), id] { if (const auto self = weak.lock()) self->cancel(id); });
}

void QueuedLane::dropPending() {
    State& s = *state_;
    std::unique_lock lock(s.mutex);
    std::vector<State::Delayed> gone;
    for (auto& [id, d] : s.delayed) gone.push_back(std::move(d));
    s.delayed.clear();
    std::deque<State::Entry> kept;
    for (auto& e : s.pending) {
        if (e.done) kept.push_back(std::move(e));
        else gone.push_back({std::move(e.task), {}});
    }
    s.pending = std::move(kept);
    s.discard(lock, gone);
}

void QueuedLane::suspend() {
    std::lock_guard lock(state_->mutex);
    state_->suspended = true;
}

void QueuedLane::resume() {
    std::unique_lock lock(state_->mutex);
    state_->suspended = false;
    const std::size_t n = state_->claim();
    state_->changed.notify_all();
    lock.unlock();
    state_->start(n);
}

bool QueuedLane::waitIdle(Millis limit) {
    State& s = *state_;
    std::unique_lock lock(s.mutex);
    // The library adds the limit to the time now, which the largest ones would overflow.
    return s.changed.wait_for(lock, std::clamp<Millis>(limit, Millis(0), std::chrono::hours(24 * 365)),
                              [&] { return s.pending.empty() && s.running == 0 && s.discarding == 0; });
}
JL_END
