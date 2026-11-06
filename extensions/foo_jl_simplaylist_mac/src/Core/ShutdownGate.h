//
//  ShutdownGate.h
//  foo_simplaylist_mac
//
//  Keeps worker threads out of the host while it shuts down.
//
//  A worker holds an Entry for as long as it may call the host. on_quit closes
//  the gate, which refuses new entries and turns on the flag that running
//  workers poll between host calls, then waits a bounded time for the holders to
//  leave. Once the wait returns 0, no holder is left and none can come.
//
//  An entry the gate refused still needs its holder to stop: test it.
//
//  Free of the foobar2000 SDK, so it can be tested standalone.
//

#pragma once

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <mutex>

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

    // Holders from before the call stay counted until they leave. Repeat calls do nothing.
    void beginShutdown() {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_closed.store(true, std::memory_order_release);
    }

    // Waits up to timeout for the holders to leave, and returns how many are left.
    // The mutex is free during the wait, so a leaving holder can't be blocked by it.
    size_t waitForDrain(std::chrono::milliseconds timeout) {
        std::unique_lock<std::mutex> lock(m_mutex);
        m_drained.wait_for(lock, timeout, [this] { return m_holders == 0; });
        return m_holders;
    }

private:
    // In one critical section with the count, so a worker either is counted before
    // the wait starts or is refused. Nothing can slip in between the two.
    bool tryEnter() {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (m_closed.load(std::memory_order_relaxed)) return false;
        m_holders++;
        return true;
    }

    // Notifies under the lock: the waiter can't return, and a gate with a shorter
    // life than the process can't go away, until this has finished with both.
    void leave() {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (--m_holders == 0) m_drained.notify_all();
    }

    std::mutex m_mutex;
    std::condition_variable m_drained;
    size_t m_holders = 0;
    std::atomic<bool> m_closed{false};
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
