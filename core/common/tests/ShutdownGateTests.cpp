#include "common/ShutdownGate.h"
#include "common/tests/Check.h"
#include <limits>
#include <thread>

// From the tests of the two copies, Album Art's and SimPlaylist's. The gate waits in real time, so a few checks measure
// it: never shorter than asked for, and woken long before a limit that would tell a wait which ran out.

using namespace jl;
using namespace std::chrono_literals;

namespace {
constexpr Millis kLong = 60s;
struct Stopwatch {
    std::chrono::steady_clock::time_point start = std::chrono::steady_clock::now();
    auto passed() const { return std::chrono::steady_clock::now() - start; }
};
struct Probe {                                                     // counts its release and says how many were inside then
    std::atomic<int>& released; ShutdownGate* gate = nullptr; std::size_t* inside = nullptr;
    ~Probe() { if (gate) *inside = gate->waitForDrain(0ms); ++released; }
};
}

TEST(entryCountsWhileOpen) {
    ShutdownGate gate;
    CHECK(!gate.isShuttingDown());
    CHECK_EQ(gate.waitForDrain(0ms), 0);
    {
        const auto first = gate.enter();
        auto second = gate.enter();
        CHECK(first);
        CHECK(second);
        CHECK_EQ(gate.waitForDrain(0ms), 2);
        const auto moved = std::move(second);
        CHECK(moved);
        CHECK(!second);
        CHECK_EQ(gate.waitForDrain(0ms), 2);
    }
    CHECK_EQ(gate.waitForDrain(0ms), 0);
}

TEST(closedGateRefuses) {
    ShutdownGate gate;
    gate.beginShutdown();
    CHECK(gate.isShuttingDown());
    {
        const auto refused = gate.enter();
        CHECK(!refused);
        CHECK_EQ(gate.waitForDrain(0ms), 0);
    }
    CHECK_EQ(gate.waitForDrain(0ms), 0);                           // a refused one doesn't leave either
    gate.beginShutdown();
    CHECK(gate.isShuttingDown());
}

TEST(holderFromBeforeStaysCounted) {
    ShutdownGate gate;
    {
        const auto held = gate.enter();
        gate.beginShutdown();
        CHECK(held);
        CHECK_EQ(gate.waitForDrain(0ms), 1);
    }
    CHECK_EQ(gate.waitForDrain(0ms), 0);
}

TEST(waitWakesOnTheLastLeave) {
    ShutdownGate gate;
    auto first = std::make_unique<ShutdownGate::Entry>(gate.enter()), second = std::make_unique<ShutdownGate::Entry>(gate.enter());
    gate.beginShutdown();
    std::thread leaver([&] {
        std::this_thread::sleep_for(10ms);
        first.reset();
        std::this_thread::sleep_for(10ms);
        second.reset();
    });
    const Stopwatch watch;
    CHECK_EQ(gate.waitForDrain(kLong), 0);
    CHECK(watch.passed() < kLong);
    CHECK(!gate.hasTimedOut());
    leaver.join();
}

TEST(waitWithNobodyInsideIsFree) {
    ShutdownGate gate;
    { const auto finished = gate.enter(); }
    gate.beginShutdown();
    const Stopwatch watch;
    CHECK_EQ(gate.waitForDrain(kLong), 0);
    CHECK(gate.pauseUnlessClosing(kLong));                         // nor does a pause on a closed gate take time
    CHECK(watch.passed() < kLong / 2);
    CHECK(!gate.hasTimedOut());
}

TEST(waitIsLimited) {
    ShutdownGate gate;
    auto stuck = std::make_unique<ShutdownGate::Entry>(gate.enter());
    gate.beginShutdown();
    const Stopwatch watch;
    CHECK_EQ(gate.waitForDrain(30ms), 1);
    CHECK(watch.passed() >= 29ms);
    CHECK(gate.hasTimedOut());
    stuck.reset();                                                 // one that outlasts the wait still leaves
    CHECK_EQ(gate.waitForDrain(0ms), 0);
    CHECK(gate.hasTimedOut());
}

TEST(timingOutNeedsAClosedGate) {
    ShutdownGate gate;
    {
        const auto held = gate.enter();
        CHECK_EQ(gate.waitForDrain(0ms), 1);
        CHECK(!gate.hasTimedOut());
    }
    gate.beginShutdown();
    CHECK_EQ(gate.waitForDrain(kLong), 0);
    CHECK(!gate.hasTimedOut());
}

TEST(pauseTakesAnyDuration) {
    ShutdownGate gate;
    const Stopwatch watch;
    CHECK(!gate.pauseUnlessClosing(std::chrono::duration<double>(0.0015)));
    CHECK(watch.passed() >= 1500us);                               // not cut to a whole millisecond
    CHECK(!gate.pauseUnlessClosing(std::chrono::duration<double>(-1)));
    CHECK(!gate.pauseUnlessClosing(std::chrono::duration<double>(std::numeric_limits<double>::quiet_NaN())));
    CHECK(!gate.pauseUnlessClosing(200us));
    gate.beginShutdown();
    CHECK(gate.pauseUnlessClosing(std::chrono::duration<double>(1e300)));
    CHECK(gate.pauseUnlessClosing(std::chrono::hours::max()));
}

TEST(largestLimitsDontOverflow) {
    ShutdownGate gate;
    std::thread closer([&] { std::this_thread::sleep_for(10ms); gate.beginShutdown(); });
    CHECK(gate.pauseUnlessClosing(Millis::max()));
    closer.join();
    CHECK_EQ(gate.waitForDrain(Millis::max()), 0);
}

TEST(pauseWakesAtTheClose) {
    ShutdownGate gate;
    std::atomic<bool> closed = false, in = false;
    std::thread worker([&] {
        const auto place = gate.enter();
        in = true;
        closed = gate.pauseUnlessClosing(kLong);
    });
    while (!in) std::this_thread::yield();
    const Stopwatch watch;
    gate.beginShutdown();
    CHECK_EQ(gate.waitForDrain(kLong), 0);
    worker.join();
    CHECK(watch.passed() < kLong / 2);
    CHECK(closed);
}

TEST(pauseOnAnOpenGateTakesItsTime) {
    ShutdownGate gate;
    const Stopwatch watch;
    CHECK(!gate.pauseUnlessClosing(30ms));
    CHECK(watch.passed() >= 29ms);
}

// What on_quit relies on, whichever way the workers and the close interleave.
TEST(nobodyInsideAfterTheDrain) {
    for (int round = 0; round < 50; ++round) {
        ShutdownGate gate;
        std::atomic<int> inside = 0, started = 0;
        std::vector<std::thread> workers;
        for (int i = 0; i < 8; ++i) workers.emplace_back([&] {
            for (;;) {
                const auto entry = gate.enter();
                if (!entry) return;
                ++inside;
                ++started;
                std::this_thread::yield();
                --inside;
            }
        });
        while (started < round) std::this_thread::yield();
        gate.beginShutdown();
        CHECK_EQ(gate.waitForDrain(kLong), 0);
        CHECK_EQ(inside, 0);
        const int then = started;
        for (auto& w : workers) w.join();
        CHECK_EQ(started, then);
    }
}

// The last one to leave is done with the gate before the waiter can return and destroy it.
TEST(gateMayGoRightAfterTheWait) {
    for (int round = 0; round < 500; ++round) {
        auto gate = std::make_unique<ShutdownGate>();
        std::thread worker([entry = std::make_unique<ShutdownGate::Entry>(gate->enter())]() mutable { entry.reset(); });
        gate->beginShutdown();
        const std::size_t left = gate->waitForDrain(kLong);
        gate.reset();
        if (left != 0) CHECK_EQ(left, 0);
        worker.join();
    }
    CHECK(true);
}

TEST(heldValueGoesBeforeThePlace) {
    ShutdownGate gate;
    std::atomic<int> released = 0;
    std::size_t inside = 99;
    {
        GateHeld<Probe> held(gate, released, &gate, &inside);
        CHECK(held);
        CHECK(held.value().gate == &gate);
        CHECK_EQ(gate.waitForDrain(0ms), 1);
    }
    CHECK_EQ(released, 1);
    CHECK_EQ(inside, 1);
    CHECK_EQ(gate.waitForDrain(0ms), 0);
}

TEST(heldValueIsReleasedWhileTheWaitGoesOn) {
    ShutdownGate gate;
    std::atomic<int> released = 0;
    auto held = std::make_unique<GateHeld<Probe>>(gate, released);
    gate.beginShutdown();
    held.reset();
    CHECK_EQ(released, 1);
    CHECK_EQ(gate.waitForDrain(0ms), 0);
}

TEST(heldValueIsLeakedOnceTheWaitGaveUp) {
    ShutdownGate gate;
    std::atomic<int> released = 0;
    auto held = std::make_unique<GateHeld<Probe>>(gate, released);
    gate.beginShutdown();
    CHECK_EQ(gate.waitForDrain(5ms), 1);
    held.reset();
    CHECK_EQ(released, 0);
    CHECK_EQ(gate.waitForDrain(0ms), 0);                           // its place still goes
}

TEST(heldValueRefused) {
    ShutdownGate gate;
    gate.beginShutdown();
    std::atomic<int> released = 0;
    {
        const GateHeld<Probe> held(gate, released);
        CHECK(!held);
        CHECK_EQ(gate.waitForDrain(0ms), 0);
    }
    CHECK_EQ(released, 1);                                         // the value is there all the same, and goes
}

namespace {
struct CountingLock {                                              // no lock() of its own, as the probe's
    static inline std::atomic<int> taken = 0;
    explicit CountingLock(std::mutex& m) : lock(m) { ++taken; }
    std::lock_guard<std::mutex> lock;
};
struct CountingTraits { using Mutex = std::mutex; using Lock = CountingLock; };
}

TEST(anotherLockForEnteringAndLeaving) {
    BasicShutdownGate<CountingTraits> gate;
    std::atomic<int> released = 0;
    { const GateHeld<Probe, BasicShutdownGate<CountingTraits>> held(gate, released); }
    CHECK_EQ(CountingLock::taken, 2);
    gate.beginShutdown();
    CHECK_EQ(gate.waitForDrain(kLong), 0);
    CHECK_EQ(CountingLock::taken, 2);
}
