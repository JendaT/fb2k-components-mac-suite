#pragma once
#include "common/DateTime.h"
#include <atomic>
#include <condition_variable>
#include <mutex>
JL_BEGIN
// Keeps worker threads out of the host while it shuts down. A worker holds an Entry for as long as it may call the host.
// on_quit closes the gate, which refuses new entries, turns on the flag that workers poll and wakes the pausing ones, and
// then waits for the holders a limited time. Once the wait returns 0, no holder is left and none can come.
//
// The process's gate is made with new and never deleted: exit() runs static destructors, and a worker that outlasted the
// wait still has to leave.
struct PlainGateLock { using Mutex = std::mutex; using Lock = std::unique_lock<std::mutex>; };   // Lock is taken to enter and to leave; SimPlaylist's probe passes a timed one
template <class Traits = PlainGateLock> class BasicShutdownGate {
public:
    class Entry {                                                  // a place in the gate. One that was refused still needs its holder to stop: test it
    public:
        Entry(Entry&& o) noexcept : gate_(std::exchange(o.gate_, nullptr)) {}
        Entry& operator=(Entry&&) = delete;
        ~Entry() { if (gate_) gate_->leave(); }
        explicit operator bool() const { return gate_ != nullptr; }
    private:
        friend class BasicShutdownGate;
        explicit Entry(BasicShutdownGate* g) : gate_(g) {}
        BasicShutdownGate* gate_ = nullptr;
    };
    BasicShutdownGate() = default;
    BasicShutdownGate(const BasicShutdownGate&) = delete;
    BasicShutdownGate& operator=(const BasicShutdownGate&) = delete;

    // The check and the count are under one lock, so a worker is either counted before the wait starts or refused.
    [[nodiscard]] Entry enter() {                                  // false once shutdown has begun
        typename Traits::Lock lock(mutex_);
        if (closing_.load(std::memory_order_relaxed)) return Entry(nullptr);
        ++inside_;
        return Entry(this);
    }
    bool isShuttingDown() const { return closing_.load(std::memory_order_acquire); }   // cheap enough to poll per track
    void beginShutdown() {
        std::lock_guard lock(mutex_);
        closing_.store(true, std::memory_order_release);
        changed_.notify_all();
    }
    // A worker's pause between host calls. True: the gate is closed, and the pause ended with that.
    template <class Rep, class Period> bool pauseUnlessClosing(std::chrono::duration<Rep, Period> time) {
        std::unique_lock lock(mutex_);
        return changed_.wait_for(lock, bounded(time), [this] { return closing_.load(std::memory_order_relaxed); });
    }
    std::size_t waitForDrain(Millis limit) {                       // entries still inside
        std::unique_lock lock(mutex_);
        changed_.wait_for(lock, bounded(limit), [this] { return inside_ == 0; });
        if (inside_ > 0 && closing_.load(std::memory_order_relaxed)) timedOut_.store(true, std::memory_order_release);
        return inside_;
    }
    bool hasTimedOut() const { return timedOut_.load(std::memory_order_acquire); }   // a wait on the closed gate gave up: the host may be inside exit() from now on
private:
    // The library adds the limit to the time now, which the largest ones would overflow.
    template <class Rep, class Period> static std::chrono::nanoseconds bounded(std::chrono::duration<Rep, Period> t) {
        constexpr std::chrono::hours most(24 * 365);
        if (!(t > t.zero())) return {};                            // not a number, too
        return t < most ? std::chrono::ceil<std::chrono::nanoseconds>(t) : most;
    }
    // Notifies under the lock: the waiter can't return, and the gate can't go away, until this has finished with both.
    void leave() {
        typename Traits::Lock lock(mutex_);
        if (--inside_ == 0) changed_.notify_all();
    }
    mutable typename Traits::Mutex mutex_; std::condition_variable_any changed_; std::size_t inside_ = 0;
    std::atomic<bool> closing_ = false, timedOut_ = false;
};
using ShutdownGate = BasicShutdownGate<>;

// A value owned along with a place in the gate. Make it when the work is queued and let the task own it, so the wait covers
// the task until it is gone, run or dropped. No hop to main may own one: the wait would be waiting for main.
template <class T, class Gate = ShutdownGate> class GateHeld {
public:
    template <class... Args> explicit GateHeld(Gate& gate, Args&&... args)
        : gate_(gate), entry_(gate.enter()), value_(new T(std::forward<Args>(args)...)) {}
    // Releasing the value may call the host, so it comes before the place is given up. Once the wait has given up, the host
    // may be inside exit() and the release would crash there: the value is leaked on purpose.
    ~GateHeld() { if (!gate_.hasTimedOut()) delete value_; }
    GateHeld(const GateHeld&) = delete;
    GateHeld& operator=(const GateHeld&) = delete;
    explicit operator bool() const { return static_cast<bool>(entry_); }
    T& value() { return *value_; }
private:
    Gate& gate_;
    typename Gate::Entry entry_;
    T* value_;
};
JL_END
