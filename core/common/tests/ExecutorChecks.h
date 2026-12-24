#pragma once
#include <algorithm>
#include <atomic>
#include <mutex>
#include <set>
#include <thread>
#include "common/Executor.h"
#include "common/ShutdownGate.h"
#include "common/tests/Check.h"
// What every real Executor and Clock has to do. An adapter's test includes this once and defines the two functions. Time
// is real here, so a check never says that something came soon enough, only that it came, in order and not too early.

std::shared_ptr<jl::Executor> newExecutor();
std::shared_ptr<jl::Clock> newClock();
void pumpMain(jl::Millis atMost);                                  // lets the main thread do what it has, waiting for more up to this

namespace {
using namespace jl;
using namespace std::chrono_literals;

constexpr Millis kLong = 60s;                                      // a loaded machine still makes it

// Turns the main thread until then. False: it never came.
template <class F> bool pumpUntil(F there) {
    const auto end = std::chrono::steady_clock::now() + kLong;
    while (!there()) {
        if (std::chrono::steady_clock::now() > end) return false;
        pumpMain(5ms);
    }
    return true;
}
struct Flag {                                                      // holds a worker until it is set
    std::atomic<bool> on = false;
    void set() { on = true; on.notify_all(); }
    void wait() { on.wait(false); }
};
struct Counted {                                                   // counts its end, as a captured host object would
    explicit Counted(std::atomic<int>& n) : ended(n) {}
    ~Counted() { ++ended; }
    std::atomic<int>& ended;
};
}

TEST(mainTasksRunInOrderAndNeverInside) {
    const auto x = newExecutor();
    CHECK(x->onMain());
    std::vector<int> seen;
    bool allOnMain = true;
    for (int i = 0; i < 100; ++i) x->postMain([&, i] {
        allOnMain = allOnMain && x->onMain();
        seen.push_back(i);
        if (i == 50) { x->postMain([&] { seen.push_back(100); }); CHECK_EQ(seen.back(), 50); }
    });
    CHECK(seen.empty());
    CHECK(pumpUntil([&] { return seen.size() == 101; }));
    CHECK(std::ranges::is_sorted(seen));
    CHECK(allOnMain);
}

TEST(mainTasksFromAThreadKeepItsOrder) {
    const auto x = newExecutor();
    std::vector<int> seen;
    std::thread other([&] {
        CHECK(!x->onMain());
        for (int i = 0; i < 500; ++i) x->postMain([&, i] { seen.push_back(i); });
    });
    CHECK(pumpUntil([&] { return seen.size() == 500; }));
    other.join();
    CHECK(std::ranges::is_sorted(seen));
}

TEST(postedTasksRunOffMain) {
    const auto x = newExecutor();
    std::atomic<int> ran = 0, onMain = 0;
    for (const Priority p : {Priority::UserInitiated, Priority::Default, Priority::Utility, Priority::Background})
        for (int i = 0; i < 10; ++i) x->post(p, [&] { onMain += x->onMain(); ++ran; });
    CHECK(pumpUntil([&] { return ran == 40; }));
    CHECK_EQ(onMain, 0);
}

TEST(serialLaneKeepsOrder) {
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.serial", Priority::Default);
    std::vector<int> seen;                                         // without a lock: the lane is one
    for (int i = 0; i < 2000; ++i) lane->post([&, i] { seen.push_back(i); });
    CHECK(lane->waitIdle(kLong));
    CHECK_EQ(seen.size(), 2000);
    CHECK(std::ranges::is_sorted(seen));
}

TEST(wideLaneRunsThatManyAtOnce) {
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.wide", Priority::Default, 3);
    std::atomic<int> inside = 0, most = 0, ran = 0;
    Flag go;
    for (int i = 0; i < 30; ++i) lane->post([&] {
        const int now = ++inside;
        for (int m = most; now > m && !most.compare_exchange_weak(m, now);) {}
        go.wait();
        --inside;
        ++ran;
    });
    CHECK(pumpUntil([&] { return inside == 3; }));                 // three wait for each other's company
    go.set();
    CHECK(lane->waitIdle(kLong));
    CHECK_EQ(ran, 30);
    CHECK_EQ(most, 3);
}

TEST(laneDelay) {
    const auto x = newExecutor();
    const auto clock = newClock();
    const auto lane = x->makeLane("test.delay", Priority::Default);
    Flag ran;
    std::atomic<std::int64_t> took = 0;
    std::atomic<bool> onMain = true;
    const MonoTime start = clock->awake();
    const TimerToken t = lane->after(60ms, [&] { took = (clock->awake() - start).count(); onMain = x->onMain(); ran.set(); });
    CHECK(lane->waitIdle(0ms));                                    // a delay that runs doesn't keep it busy
    ran.wait();
    CHECK(took >= MonoTime(59ms).count());
    CHECK(!onMain);
}

TEST(laneDelayCancelled) {
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.cancel", Priority::Default);
    std::atomic<int> ran = 0, ended = 0;
    TimerToken gone = lane->after(20ms, [&, c = std::make_shared<Counted>(ended)] { ++ran; });
    gone.reset();
    CHECK_EQ(ended, 1);                                            // what it held goes at once
    Flag later;
    const TimerToken t = lane->after(80ms, [&] { later.set(); });
    later.wait();
    CHECK_EQ(ran, 0);
}

// Tasks that block all threads of a shared pool don't hold up a lane's delay.
TEST(laneDelayWhileThePoolIsBlocked) {
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.blocked", Priority::Default);
    std::atomic<int> left = 200;
    std::atomic<bool> ran = false;
    Flag go;
    for (int i = 0; i < 200; ++i) x->post(Priority::Default, [&] { go.wait(); --left; });
    std::this_thread::sleep_for(100ms);                            // so that they have the threads
    const TimerToken t = lane->after(10ms, [&] { ran = true; });
    CHECK(pumpUntil([&] { return ran.load(); }));
    go.set();
    CHECK(pumpUntil([&] { return left == 0; }));
}

TEST(delaysKeepTheirOrder) {
    const auto x = newExecutor();
    const std::vector<int> expected{0, 1, 2, 3};
    for (const int first : {0, 4}) {                               // four at once, or a millisecond apart
        const auto delay = [&](int i) { return Millis(first ? first + i : 0); };
        int wrongOnMain = 0, wrongOnLane = 0;
        for (int round = 0; round < 100; ++round) {
            for (const WhileTracking w : {WhileTracking::Fire, WhileTracking::Wait}) {
                std::vector<int> seen;
                std::vector<TimerToken> tokens;
                for (int i = 0; i < 4; ++i) tokens.push_back(x->after(delay(i), [&, i] { seen.push_back(i); }, w));
                CHECK(pumpUntil([&] { return seen.size() == 4; }));
                wrongOnMain += seen != expected;
            }
            const auto lane = x->makeLane("test.order", Priority::Default);
            std::vector<int> seen;
            std::vector<TimerToken> tokens;
            Flag all;
            for (int i = 0; i < 4; ++i) tokens.push_back(lane->after(delay(i), [&, i] { seen.push_back(i); if (seen.size() == 4) all.set(); }));
            all.wait();
            CHECK(lane->waitIdle(kLong));
            wrongOnLane += seen != expected;
        }
        CHECK_EQ(wrongOnMain, 0);
        CHECK_EQ(wrongOnLane, 0);
    }
}

// Whether a task ran or was dropped: what it captured may still call the host as it goes.
TEST(laneIsBusyUntilCapturesAreGone) {
    struct Slow { Flag& in; Flag& go; ~Slow() { in.set(); go.wait(); } };
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.captures", Priority::Default);
    {
        Flag in, go;
        lane->post([s = std::make_shared<Slow>(in, go)] {});
        in.wait();
        CHECK(!lane->waitIdle(0ms));
        go.set();
        CHECK(lane->waitIdle(kLong));
    }
    Flag in, go;
    lane->suspend();
    lane->post([s = std::make_shared<Slow>(in, go)] {});
    std::thread dropper([&] { lane->dropPending(); });
    in.wait();
    CHECK(!lane->waitIdle(0ms));
    go.set();
    CHECK(lane->waitIdle(kLong));
    dropper.join();
}

TEST(laneDrop) {
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.drop", Priority::Default);
    std::atomic<int> ran = 0, ended = 0;
    Flag in, go;
    lane->post([&] { in.set(); go.wait(); ++ran; });
    in.wait();
    for (int i = 0; i < 50; ++i) lane->post([&, c = std::make_shared<Counted>(ended)] { ++ran; });
    const TimerToken t = lane->after(1ms, [&, c = std::make_shared<Counted>(ended)] { ++ran; });
    lane->dropPending();
    CHECK_EQ(ended, 51);
    go.set();
    CHECK(lane->waitIdle(kLong));
    CHECK_EQ(ran, 1);
    lane->post([&] { ++ran; });
    CHECK(lane->waitIdle(kLong));
    CHECK_EQ(ran, 2);
}

TEST(laneSuspend) {
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.suspend", Priority::Default);
    std::atomic<int> ran = 0;
    lane->suspend();
    lane->suspend();
    for (int i = 0; i < 10; ++i) lane->post([&] { ++ran; });
    CHECK(!lane->waitIdle(50ms));
    CHECK_EQ(ran, 0);
    lane->resume();
    CHECK(lane->waitIdle(kLong));
    CHECK_EQ(ran, 10);
}

TEST(laneWaitRunsOut) {
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.stuck", Priority::Default);
    Flag go;
    lane->post([&] { go.wait(); });
    const auto start = std::chrono::steady_clock::now();
    CHECK(!lane->waitIdle(30ms));
    CHECK(std::chrono::steady_clock::now() - start >= 29ms);
    go.set();
    CHECK(lane->waitIdle(kLong));
}

TEST(runAndWaitComesAfterWhatWasPosted) {
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.wait", Priority::Default);
    std::vector<int> seen;
    for (int round = 0; round < 200; ++round) {
        seen.clear();
        for (int i = 0; i < 5; ++i) lane->post([&, i] { seen.push_back(i); });
        lane->runAndWait([&] { seen.push_back(5); });
        if (seen != std::vector<int>{0, 1, 2, 3, 4, 5}) CHECK(false);
    }
    CHECK_EQ(seen.size(), 6);
}

// Only its own task may run on the calling thread, which is often main.
TEST(runAndWaitLeavesTheOthersToWorkers) {
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.wait-workers", Priority::Default);
    int ran = 0, onMain = 0;                                       // without a lock: the lane is one
    for (int round = 1; round <= 100; ++round) {
        for (int i = 0; i < 20; ++i) lane->post([&] { ++ran; onMain += x->onMain(); });
        int before = 0;
        lane->runAndWait([&] { before = ran; });
        if (before != round * 20) CHECK_EQ(before, round * 20);
    }
    CHECK_EQ(ran, 2000);
    CHECK_EQ(onMain, 0);
}

TEST(runAndWaitOnASuspendedLane) {
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.wait-suspended", Priority::Default);
    lane->suspend();
    std::vector<int> seen;
    lane->post([&] { seen.push_back(1); });
    std::atomic<bool> resumed = false;
    std::thread other([&] {
        std::this_thread::sleep_for(20ms);
        lane->post([&] { seen.push_back(3); });
        resumed = true;
        lane->resume();
    });
    lane->runAndWait([&] { CHECK(resumed); seen.push_back(2); });
    other.join();
    CHECK(lane->waitIdle(kLong));
    CHECK_EQ(seen.size(), 3);
    CHECK_EQ(seen.front(), 1);
}

TEST(runAndWaitIsNotDropped) {
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.wait-drop", Priority::Default);
    std::atomic<int> ran = 0;
    Flag in, go;
    lane->post([&] { in.set(); go.wait(); });
    in.wait();
    std::thread waiter([&] { lane->runAndWait([&] { ++ran; }); });
    std::this_thread::sleep_for(20ms);
    lane->dropPending();
    go.set();
    waiter.join();
    CHECK_EQ(ran, 1);
}

TEST(laneOutlivesItsOwner) {
    const auto x = newExecutor();
    std::atomic<int> ran = 0;
    Flag go;
    {
        const auto lane = x->makeLane("test.gone", Priority::Default);
        lane->post([&] { go.wait(); });
        for (int i = 0; i < 10; ++i) lane->post([&] { ++ran; });
    }
    go.set();
    CHECK(pumpUntil([&] { return ran == 10; }));
}

// Many threads on one lane, with every call it has: mostly for the thread sanitizer.
TEST(laneUnderPressure) {
    const auto x = newExecutor();
    for (const int width : {1, 4}) {
        const auto lane = x->makeLane("test.pressure", Priority::UserInitiated, width);
        std::atomic<int> made = 0, ended = 0;
        const auto task = [&] { ++made; return [c = std::make_shared<Counted>(ended)] {}; };
        std::vector<std::thread> threads;
        for (int k = 0; k < 6; ++k) threads.emplace_back([&, k] {
            std::vector<TimerToken> tokens;
            for (int i = 0; i < 300; ++i) {
                lane->post(task());
                if (i % 3 == 0) tokens.push_back(lane->after(Millis(i % 5), task()));
                if (i % 40 == k) tokens.clear();
                if (i % 50 == k) lane->dropPending();
                if (i % 60 == k) { lane->suspend(); lane->resume(); }
                if (width == 1 && i % 20 == k) lane->runAndWait(task());
                if (i % 70 == k) lane->waitIdle(1ms);
            }
        });
        for (auto& t : threads) t.join();
        CHECK(lane->waitIdle(kLong));
        CHECK_EQ(made, ended);
    }
}

TEST(mainTimers) {
    const auto x = newExecutor();
    const auto clock = newClock();
    const MonoTime start = clock->awake();
    std::vector<int> seen;
    MonoTime took{};
    const TimerToken b = x->after(120ms, [&] { CHECK(x->onMain()); took = clock->awake() - start; seen.push_back(2); });
    const TimerToken a = x->after(20ms, [&] { seen.push_back(1); });
    const TimerToken now = x->after(-5ms, [&] { seen.push_back(0); });
    CHECK(seen.empty());
    CHECK(pumpUntil([&] { return seen.size() == 3; }));
    CHECK(seen == std::vector<int>{0, 1, 2});
    CHECK(took >= 119ms);
}

TEST(cancelledMainTimerNeverFires) {
    const auto x = newExecutor();
    for (const WhileTracking w : {WhileTracking::Fire, WhileTracking::Wait}) {
        std::atomic<int> ended = 0;
        int ran = 0;
        TimerToken t = x->after(1ms, [&, c = std::make_shared<Counted>(ended)] { ++ran; }, w);
        TimerToken r = x->every(1ms, 0ms, [&, c = std::make_shared<Counted>(ended)] { ++ran; }, w);
        std::this_thread::sleep_for(30ms);                         // both are due, but main is here
        t.reset();
        r.reset();
        bool later = false;
        const TimerToken end = x->after(30ms, [&] { later = true; });
        CHECK(pumpUntil([&] { return later; }));
        CHECK_EQ(ran, 0);
        CHECK(pumpUntil([&] { return ended == 2; }));
    }
}

TEST(repeatingTimer) {
    const auto x = newExecutor();
    const auto clock = newClock();
    for (const WhileTracking w : {WhileTracking::Fire, WhileTracking::Wait}) {
        const MonoTime start = clock->awake();
        int ran = 0;
        TimerToken t = x->every(20ms, 1ms, [&] { if (++ran == 5) t.reset(); }, w);   // stops itself
        CHECK(pumpUntil([&] { return ran == 5; }));
        CHECK(clock->awake() - start >= 99ms);
        bool later = false;
        const TimerToken end = x->after(60ms, [&] { later = true; });
        CHECK(pumpUntil([&] { return later; }));
        CHECK_EQ(ran, 5);
        CHECK(!t);
    }
}

TEST(missedTurnsDontPileUp) {
    const auto x = newExecutor();
    int ran = 0;
    const TimerToken t = x->every(5ms, 0ms, [&] { ++ran; });
    std::this_thread::sleep_for(200ms);                            // main is busy for 40 turns
    pumpMain(0ms);
    CHECK(ran <= 5);
    CHECK(pumpUntil([&] { return ran > 5; }));
}

TEST(wallTimer) {
    const auto x = newExecutor();
    const auto clock = newClock();
    std::vector<int> seen;
    const WallTime when = clock->wall() + 60ms;
    bool early = false;
    const TimerToken b = x->atWall(when, [&] { early = clock->wall() < when; seen.push_back(2); });
    const TimerToken a = x->atWall(clock->wall() - 1h, [&] { seen.push_back(1); });
    const TimerToken never = x->atWall(WallTime::max(), [&] { seen.push_back(3); });
    const TimerToken ages = x->atWall(WallTime::min(), [&] { seen.push_back(1); });
    CHECK(seen.empty());
    CHECK(pumpUntil([&] { return seen.size() == 3; }));
    CHECK(seen == std::vector<int>{1, 1, 2});
    CHECK(!early);
}

TEST(longestDelaysDontOverflow) {
    const auto x = newExecutor();
    int ran = 0;
    const TimerToken a = x->after(Millis::max(), [&] { ++ran; });
    const TimerToken b = x->every(Millis::max(), Millis::max(), [&] { ++ran; });
    const TimerToken c = x->after(Millis::max(), [&] { ++ran; }, WhileTracking::Wait);
    pumpMain(20ms);
    CHECK_EQ(ran, 0);
}

TEST(timersOfManyThreads) {
    const auto x = newExecutor();
    std::atomic<int> made = 0, ended = 0;
    std::vector<std::thread> threads;
    std::atomic<int> running = 4;
    for (int k = 0; k < 4; ++k) threads.emplace_back([&] {
        for (int i = 0; i < 200; ++i) {
            ++made;
            TimerToken t = x->after(Millis(i % 3), [c = std::make_shared<Counted>(ended)] {}, i % 2 ? WhileTracking::Wait : WhileTracking::Fire);
            if (i % 5 == 0) std::this_thread::sleep_for(1ms);
        }
        --running;
    });
    CHECK(pumpUntil([&] { return running == 0 && ended == made; }));
    for (auto& t : threads) t.join();
    CHECK_EQ(made, 800);
}

TEST(parallelForVisitsEachOnce) {
    const auto x = newExecutor();
    x->parallelFor(0, [](std::size_t) { CHECK(false); });
    for (const std::size_t n : {1u, 7u, 5000u}) {
        std::vector<std::atomic<int>> visits(n);
        x->parallelFor(n, [&](std::size_t i) { ++visits[i]; });
        CHECK(std::ranges::all_of(visits, [](const auto& v) { return v == 1; }));
    }
    std::atomic<int> inner = 0;
    x->parallelFor(8, [&](std::size_t) { x->parallelFor(8, [&](std::size_t) { ++inner; }); });
    CHECK_EQ(inner, 64);
}

// What on_quit does: close the gate, drop what waits, and wait for what runs.
TEST(quitWithLanesAndAGate) {
    const auto x = newExecutor();
    ShutdownGate gate;
    std::atomic<int> ended = 0, wentOn = 0, inside = 0;
    const auto lane = x->makeLane("test.quit", Priority::Utility, 4);
    for (int i = 0; i < 200; ++i) lane->post([&, held = std::make_shared<GateHeld<Counted>>(gate, ended)] {
        if (gate.isShuttingDown()) return;
        ++inside;
        while (!gate.pauseUnlessClosing(10s)) {}
        --inside;
        if (!gate.isShuttingDown()) ++wentOn;
    });
    CHECK(pumpUntil([&] { return inside == 4; }));
    CHECK_EQ(gate.waitForDrain(0ms), 200);
    gate.beginShutdown();
    lane->dropPending();
    CHECK_EQ(gate.waitForDrain(kLong), 0);
    CHECK_EQ(ended, 200);
    CHECK_EQ(inside, 0);
    CHECK_EQ(wentOn, 0);
    CHECK(!gate.hasTimedOut());
}

TEST(clocks) {
    const auto clock = newClock();
    MonoTime awake = clock->awake(), continuous = clock->continuous();
    for (int i = 0; i < 1000; ++i) {
        const MonoTime a = clock->awake(), c = clock->continuous();
        if (a < awake || c < continuous) CHECK(false);
        awake = a;
        continuous = c;
    }
    // They go on, and not faster than time does. Old Windows and Wine move their clocks in
    // steps of some 16 ms.
    const MonoTime a = clock->awake(), c = clock->continuous();
    const WallTime w = clock->wall();
    const auto start = std::chrono::steady_clock::now();
    CHECK(pumpUntil([&] { return clock->awake() - a >= 200ms && clock->continuous() - c >= 200ms && clock->wall() - w >= 200ms; }));
    CHECK(std::chrono::steady_clock::now() - start >= 150ms);
    CHECK(clock->wall() > WallTime(std::chrono::days(20000)));
}
