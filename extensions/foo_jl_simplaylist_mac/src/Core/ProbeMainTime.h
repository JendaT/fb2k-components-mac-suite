//
//  ProbeMainTime.h
//  foo_simplaylist_mac
//
//  Probe builds only (unified-search U3-2 P1): the main thread's time in a few kinds of work, for the run-loop busy
//  watch's attribution of a pass (OpenPathProbe.mm). Per kind, totals since launch: calls, wall time, the thread's CPU
//  time, and the time off the CPU inside them (wall minus CPU, per call). Only a kind's outermost span counts, and only
//  on main; elsewhere a span does nothing. Also main's waits for a mutex another thread held (TimedLock: the shutdown
//  gate's, ShutdownGate.h).
//
//  Free of the foobar2000 SDK and of Foundation.
//

#pragma once

#if SIMPLAYLIST_PROBE

#include <cstdint>
#include <mutex>
#include <optional>
#include <pthread.h>
#include <time.h>

namespace simplaylist::probe_time {

enum Kind : int {
    kHost = 0,  // SourceHost's own main-queue blocks: its timer, a Show's later outcome, a resolve's deadline
    kLocal,     // Local's submit (search and resolve) and its snapshot steps
    kCover,     // the jl_search element's cover, applied a hop after focus moves
    kAbort,     // a LocalTask's abort made, cancelled and destroyed: the core's abort registry and the task's mutex
    kKinds
};

struct Totals {
    uint64_t calls = 0;
    uint64_t wallNs = 0;
    uint64_t cpuNs = 0;
    uint64_t offNs = 0;  // wall minus CPU, per call, never below 0
};

// Main's waits for a mutex it found held.
struct LockWaits {
    uint64_t count = 0;
    uint64_t ns = 0;
};

struct State {
    Totals totals[kKinds];
    int depth[kKinds] = {};
    LockWaits gate;
};

// Main's alone.
inline State &state() {
    static State s;
    return s;
}

inline uint64_t wallNs() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
inline uint64_t cpuNs() { return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID); }
inline bool onMain() { return pthread_main_np() != 0; }

class Span {
public:
    explicit Span(Kind kind) : m_kind(kind), m_main(onMain()) {
        if (!m_main || state().depth[kind]++ > 0) return;
        m_outer = true;
        m_wall = wallNs();
        m_cpu = cpuNs();
    }
    ~Span() {
        if (!m_main) return;
        state().depth[m_kind]--;
        if (!m_outer) return;
        const uint64_t wall = wallNs() - m_wall;
        const uint64_t cpu = cpuNs() - m_cpu;
        Totals &t = state().totals[m_kind];
        t.calls++;
        t.wallNs += wall;
        t.cpuNs += cpu;
        if (wall > cpu) t.offNs += wall - cpu;
    }
    Span(const Span &) = delete;
    Span &operator=(const Span &) = delete;

private:
    const Kind m_kind;
    const bool m_main;
    bool m_outer = false;
    uint64_t m_wall = 0;
    uint64_t m_cpu = 0;
};

// A span that a class's members bracket. Declared before the member it times, it is built first and opens; the owner's
// constructor body calls built(). The owner's destructor body calls dying(), and it closes as it is destroyed, after
// that member.
class MemberSpan {
public:
    explicit MemberSpan(Kind kind) : m_kind(kind) { m_span.emplace(kind); }
    void built() { m_span.reset(); }
    void dying() { m_span.emplace(m_kind); }
    MemberSpan(const MemberSpan &) = delete;
    MemberSpan &operator=(const MemberSpan &) = delete;

private:
    const Kind m_kind;
    std::optional<Span> m_span;
};

// Locks m; on main, a wait for it when another thread held it is timed into waits.
class TimedLock {
public:
    TimedLock(std::mutex &m, LockWaits &waits) : m_lock(m, std::try_to_lock) {
        if (m_lock.owns_lock()) return;
        if (!onMain()) {
            m_lock.lock();
            return;
        }
        const uint64_t start = wallNs();
        m_lock.lock();
        waits.count++;
        waits.ns += wallNs() - start;
    }
    TimedLock(const TimedLock &) = delete;
    TimedLock &operator=(const TimedLock &) = delete;

private:
    std::unique_lock<std::mutex> m_lock;
};

}  // namespace simplaylist::probe_time

#endif  // SIMPLAYLIST_PROBE
