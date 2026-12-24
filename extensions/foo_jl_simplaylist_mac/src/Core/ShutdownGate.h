//
//  ShutdownGate.h
//  foo_simplaylist_mac
//
//  Keeps worker threads out of the host while it shuts down.
//
//  A worker holds an Entry for as long as it may call the host. on_quit closes
//  the gate, which refuses new entries and turns on the flag that running
//  workers poll between host calls, and wakes a worker pausing between them
//  (pauseUnlessClosing), then waits a bounded time for the holders to leave.
//  Once the wait returns 0, no holder is left and none can come.
//
//  An entry the gate refused still needs its holder to stop: test it.
//
//  A worker whose block owns host objects holds its place through a GateHeld, so
//  they go before the place does.
//
//  Free of the foobar2000 SDK, so it can be tested standalone.
//

#pragma once

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <mutex>
#include <utility>

#if SIMPLAYLIST_PROBE
#include "ProbeMainTime.h"
#endif

namespace simplaylist {

class ShutdownGate {
public:
    // A place in the gate, given up on destruction. False if the gate refused it.
    class Entry {
    public:
        explicit Entry(ShutdownGate &gate) : m_gate(gate.tryEnter() ? &gate : nullptr) {}
        ~Entry() {
            if (m_gate) m_gate->leave();
        }
        Entry(const Entry &) = delete;
        Entry &operator=(const Entry &) = delete;

        explicit operator bool() const { return m_gate != nullptr; }

    private:
        ShutdownGate *m_gate;
    };

    ShutdownGate() = default;
    ShutdownGate(const ShutdownGate &) = delete;
    ShutdownGate &operator=(const ShutdownGate &) = delete;

    bool isShuttingDown() const { return m_closed.load(std::memory_order_acquire); }

    // Holders from before the call stay counted until they leave, and a pause is woken. Repeat calls do nothing.
    void beginShutdown() {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_closed.store(true, std::memory_order_release);
        m_closing.notify_all();
    }

    // A worker's pause between host calls: up to timeout, or until the gate closes, whichever comes first. True if it's
    // closed. So a quit waits for the call in flight, not for the rest of a pause asked for, nor for however much
    // longer the system makes it (N1's pacing sleep ran up to about 150 ms past what it asked).
    template <typename Rep, typename Period>
    bool pauseUnlessClosing(std::chrono::duration<Rep, Period> timeout) {
        std::unique_lock<std::mutex> lock(m_mutex);
        return m_closing.wait_for(lock, timeout, [this] { return m_closed.load(std::memory_order_relaxed); });
    }

    // Waits up to timeout for the holders to leave, and returns how many are left.
    // The mutex is free during the wait, so a leaving holder can't be blocked by it.
    size_t waitForDrain(std::chrono::milliseconds timeout) {
        std::unique_lock<std::mutex> lock(m_mutex);
        m_drained.wait_for(lock, timeout, [this] { return m_holders == 0; });
        if (m_holders > 0 && m_closed.load(std::memory_order_relaxed)) {
            m_timedOut.store(true, std::memory_order_release);
        }
        return m_holders;
    }

    // Whether a wait on the closed gate gave up with holders left. From then on the
    // host may be inside exit().
    bool hasTimedOut() const { return m_timedOut.load(std::memory_order_acquire); }

private:
    // In one critical section with the count, so a worker either is counted before
    // the wait starts or is refused. Nothing can slip in between the two.
    bool tryEnter() {
#if SIMPLAYLIST_PROBE
        // Unified-search U3-2 P1: main's wait for it, when a worker held it, is timed (ProbeMainTime.h).
        probe_time::TimedLock lock(m_mutex, probe_time::state().gate);
#else
        std::lock_guard<std::mutex> lock(m_mutex);
#endif
        if (m_closed.load(std::memory_order_relaxed)) return false;
        m_holders++;
        return true;
    }

    // Notifies under the lock: the waiter can't return, and a gate with a shorter
    // life than the process can't go away, until this has finished with both.
    void leave() {
#if SIMPLAYLIST_PROBE
        probe_time::TimedLock lock(m_mutex, probe_time::state().gate);
#else
        std::lock_guard<std::mutex> lock(m_mutex);
#endif
        if (--m_holders == 0) m_drained.notify_all();
    }

    std::mutex m_mutex;
    std::condition_variable m_drained;
    std::condition_variable m_closing;  // what a pause waits on
    size_t m_holders = 0;
    std::atomic<bool> m_closed{false};
    std::atomic<bool> m_timedOut{false};
};

// A value owned along with a place in the gate. Make it when the worker's block is
// queued and let the block own it, so the wait covers the block until it's gone,
// whether it ran or was dropped unstarted. A place on the worker's stack would be
// given up before the block's captures are released, and there would be none at all
// for a block still queued. No hop to main may capture one, or the wait would be
// waiting for main.
template <typename T>
class GateHeld {
public:
    template <typename... Args>
    explicit GateHeld(ShutdownGate &gate, Args &&...args)
        : m_gate(gate), m_entry(gate), m_value(new T(std::forward<Args>(args)...)) {}

    // Releasing the value is a run of host calls, so it comes before the place is given
    // up. Unless the wait has given up already: the host may then be inside exit(), with
    // its static destructors running, and a release there is the crash this gate exists
    // to prevent. So the value is leaked on purpose. The process is on its way out, and
    // the last reference staying held also makes the stack's copies safe to drop. A
    // release that began just before the wait gave up can't be recalled.
    ~GateHeld() {
        if (!m_gate.hasTimedOut()) delete m_value;
    }

    GateHeld(const GateHeld &) = delete;
    GateHeld &operator=(const GateHeld &) = delete;

    explicit operator bool() const { return bool(m_entry); }
    T &value() { return *m_value; }

private:
    ShutdownGate &m_gate;
    ShutdownGate::Entry m_entry;
    T *m_value;
};

// The process's gate. Never destroyed: exit() runs this image's static destructors
// too, and a worker that outlasted the wait still has to leave.
inline ShutdownGate &hostShutdownGate() {
    static ShutdownGate *gate = new ShutdownGate();
    return *gate;
}

// Cheap enough to poll per track.
inline bool hostIsShuttingDown() {
    return hostShutdownGate().isShuttingDown();
}

}  // namespace simplaylist
