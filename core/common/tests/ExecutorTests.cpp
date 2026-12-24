#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

// The tokens, and the rules of a lane under the test executor: single steps, no real time.

using namespace jl;
using namespace std::chrono_literals;

TEST(timerTokenCancelsOnce) {
    int cancelled = 0;
    {
        TimerToken a([&] { ++cancelled; });
        CHECK(a);
        TimerToken b = std::move(a);
        CHECK(!a);
        CHECK(b);
        b.reset();
        CHECK_EQ(cancelled, 1);
        CHECK(!b);
    }
    CHECK_EQ(cancelled, 1);
    {
        TimerToken a([&] { cancelled += 10; });
        a = TimerToken([&] { cancelled += 100; });                 // the old one goes first
        CHECK_EQ(cancelled, 11);
    }
    CHECK_EQ(cancelled, 111);
}

TEST(cancelTokenIsShared) {
    const CancelToken a, b = a;
    CHECK(!b.cancelled());
    a.cancel();
    CHECK(b.cancelled());
    CHECK(!CancelToken().cancelled());
}

TEST(lifeTokenDropsCallbacks) {
    std::vector<int> seen;
    std::function<void(int)> before, after;
    std::function<void()> orphan;
    {
        LifeToken life;
        before = life.guard([&](int i) { seen.push_back(i); });
        before(1);
        life.renew();
        before(2);
        after = life.guard([&](int i) { seen.push_back(i); });
        after(3);
        orphan = life.guard([&] { seen.push_back(4); });
        orphan();
    }
    after(5);
    orphan();
    CHECK(seen == std::vector<int>{1, 3, 4});
}

TEST(lifeTokenMayGoInsideItsCallback) {
    auto life = std::make_unique<LifeToken>();
    int calls = 0;
    const std::function<void()> f = life->guard([&] { life.reset(); ++calls; });
    f();
    f();
    CHECK_EQ(calls, 1);
    static_assert(!std::is_copy_constructible_v<LifeToken> && !std::is_move_constructible_v<LifeToken>);
}

TEST(laneRunsInOrderWhenItGetsItsTurn) {
    ManualExecutor x;
    const auto a = x.makeLane("a", Priority::Default), b = x.makeLane("b", Priority::Default);
    std::string seen;
    a->post([&] { seen += '1'; CHECK(!x.onMain()); a->post([&] { seen += '3'; }); });
    a->post([&] { seen += '2'; });
    b->post([&] { seen += 'b'; });
    CHECK(seen.empty());
    x.runLane("a");
    CHECK_EQ(seen, "123");
    x.runLane("b");
    CHECK_EQ(seen, "123b");
    CHECK(x.onMain());
}

TEST(laneDelayFollowsTheAwakeClock) {
    ManualExecutor x;
    const auto lane = x.makeLane("a", Priority::Default);
    int ran = 0;
    const TimerToken t = lane->after(100ms, [&] { ++ran; });
    x.advance(99ms);
    x.runLane("a");
    CHECK_EQ(ran, 0);
    x.sleep(1h);
    x.runLane("a");
    CHECK_EQ(ran, 0);
    x.advance(1ms);
    CHECK_EQ(ran, 0);                                              // it joined the lane
    x.runLane("a");
    CHECK_EQ(ran, 1);
}

TEST(delayedTaskJoinsBehindWhatIsThere) {
    ManualExecutor x;
    const auto lane = x.makeLane("a", Priority::Default);
    std::string seen;
    lane->post([&] { seen += '1'; });
    const TimerToken t = lane->after(5ms, [&] { seen += '2'; });
    x.advance(5ms);
    lane->post([&] { seen += '3'; });
    x.runLane("a");
    CHECK_EQ(seen, "123");
}

TEST(cancelledDelay) {
    ManualExecutor x;
    const auto lane = x.makeLane("a", Priority::Default);
    int ran = 0;
    const auto held = std::make_shared<int>(0);
    TimerToken waiting = lane->after(5ms, [&, held] { ++ran; });
    TimerToken joined = lane->after(1ms, [&, held] { ++ran; });
    x.advance(1ms);
    CHECK_EQ(held.use_count(), 3);
    waiting.reset();
    joined.reset();                                                // its time has come, but it hasn't started
    CHECK_EQ(held.use_count(), 1);
    CHECK(lane->waitIdle(0ms));
    x.advance(1h);
    x.runLane("a");
    CHECK_EQ(ran, 0);
}

TEST(taskMayResetItsOwnToken) {
    ManualExecutor x;
    const auto lane = x.makeLane("a", Priority::Default);
    int ran = 0;
    TimerToken t, m;
    t = lane->after(1ms, [&, held = std::make_shared<int>(5)] { t.reset(); ran += *held; });
    m = x.after(1ms, [&, held = std::make_shared<int>(5)] { m.reset(); ran += *held; });
    x.advance(1ms);
    x.runLane("a");
    CHECK_EQ(ran, 10);
}

TEST(tokenOutlivesTheLane) {
    ManualExecutor x;
    TimerToken t = x.makeLane("a", Priority::Default)->after(1ms, [] { CHECK(false); });
    t.reset();
    x.advance(10ms);
    CHECK(!t);
}

TEST(dropTakesDelayedTasksToo) {
    ManualExecutor x;
    const auto lane = x.makeLane("a", Priority::Default);
    int ran = 0;
    const auto held = std::make_shared<int>(0);
    lane->post([&, held] { ++ran; });
    const TimerToken t = lane->after(1ms, [&, held] { ++ran; });
    lane->dropPending();
    CHECK_EQ(held.use_count(), 1);
    x.advance(10ms);
    x.runLane("a");
    CHECK_EQ(ran, 0);
    lane->post([&] { ++ran; });
    x.runLane("a");
    CHECK_EQ(ran, 1);
}

TEST(dropFromATaskOfTheLane) {
    ManualExecutor x;
    const auto lane = x.makeLane("a", Priority::Default);
    std::string seen;
    lane->post([&] { seen += '1'; lane->dropPending(); lane->post([&] { seen += '3'; }); });
    lane->post([&] { seen += '2'; });
    x.runLane("a");
    CHECK_EQ(seen, "13");
}

// A dropped task may own what calls the lane again as it goes.
TEST(droppedCapturesMayUseTheLane) {
    struct Last { Lane& lane; int& ran; ~Last() { lane.post([&r = ran] { ++r; }); } };
    ManualExecutor x;
    const auto lane = x.makeLane("a", Priority::Default);
    int ran = 0;
    lane->post([last = std::make_shared<Last>(*lane, ran)] {});
    lane->dropPending();
    x.runLane("a");
    CHECK_EQ(ran, 1);
}

TEST(suspendHoldsWhatHasNotStarted) {
    ManualExecutor x;
    const auto lane = x.makeLane("a", Priority::Default);
    std::string seen;
    lane->post([&] { seen += '1'; lane->suspend(); });
    lane->post([&] { seen += '2'; });
    const TimerToken t = lane->after(1ms, [&] { seen += '3'; });
    x.runLane("a");
    x.advance(1ms);
    x.runLane("a");
    CHECK_EQ(seen, "1");
    lane->suspend();
    lane->resume();                                                // one is enough for two suspends
    CHECK_EQ(seen, "1");
    x.runLane("a");
    CHECK_EQ(seen, "123");
}

TEST(waitIdleRunsOutOfTime) {
    ManualExecutor x;
    const auto lane = x.makeLane("a", Priority::Default);
    int ran = 0;
    lane->post([&] { ++ran; });
    MonoTime start = x.clock().awake();
    CHECK(lane->waitIdle(1s));                                     // the lane works while its caller waits
    CHECK_EQ(ran, 1);
    CHECK(x.clock().awake() == start);

    x.stallLane("a", true);
    lane->post([&] { ++ran; });
    CHECK(!lane->waitIdle(1s));
    CHECK(x.clock().awake() - start == 1s);
    CHECK_EQ(ran, 1);
    x.stallLane("a", false);
    CHECK(lane->waitIdle(1s));
    CHECK_EQ(ran, 2);

    lane->suspend();
    lane->post([&] { ++ran; });
    CHECK(!lane->waitIdle(1s));
    lane->dropPending();
    CHECK(lane->waitIdle(1s));                                     // suspended with nothing to do is idle
    CHECK_EQ(ran, 2);
}

TEST(waitIdleInsideTheLaneCantSucceed) {
    ManualExecutor x;
    const auto lane = x.makeLane("a", Priority::Default);
    std::string seen;
    lane->post([&] { CHECK(!lane->waitIdle(5ms)); seen += '1'; });
    lane->post([&] { seen += '2'; });
    x.runLane("a");
    CHECK_EQ(seen, "12");
}

TEST(runAndWaitTakesWhatIsBeforeIt) {
    ManualExecutor x;
    const auto lane = x.makeLane("a", Priority::Default);
    std::string seen;
    lane->post([&] { seen += '1'; lane->post([&] { seen += '3'; }); });
    lane->runAndWait([&] { seen += '2'; });
    CHECK_EQ(seen, "12");
    x.runLane("a");
    CHECK_EQ(seen, "123");
}

TEST(postersMayUseAnotherLane) {
    ManualExecutor x;
    const auto a = x.makeLane("a", Priority::Default), b = x.makeLane("b", Priority::Default);
    std::string seen;
    a->post([&] { b->runAndWait([&] { seen += 'b'; }); seen += 'a'; });
    x.runLane("a");
    CHECK_EQ(seen, "ba");
}

TEST(tasksOfAReleasedLaneStillRun) {
    ManualExecutor x;
    int ran = 0;
    x.makeLane("a", Priority::Default)->post([&] { ++ran; });
    x.runAll();
    CHECK_EQ(ran, 1);
}

TEST(onlyTheTaskWaitedForRunsWithTheCaller) {
    ManualExecutor x;
    const auto lane = x.makeLane("a", Priority::Default);
    std::string seen;
    lane->post([&] { seen += x.onMain() ? 'm' : 'w'; });
    lane->runAndWait([&] { seen += x.onMain() ? 'm' : 'w'; });
    CHECK_EQ(seen, "wm");
}

// The first of two that wait is let go before the second's task ends, which may wait for what the first does next.
TEST(waitersDontHoldUpEachOther) {
    struct Host final : LaneHost {
        explicit Host(std::atomic<int>& n) : waiting(n) {}
        void start(Task) override { CHECK(false); }                // nothing is posted
        void sync(const Task& body) override { ++waiting; body(); }
        TimerToken timer(Millis, Task) override { return {}; }
        std::atomic<int>& waiting;
    };
    for (int round = 0; round < 200; ++round) {
        std::atomic<int> waiting = 0;
        std::atomic<bool> firstIsBack = false;
        QueuedLane lane(std::make_unique<Host>(waiting), 1);
        lane.suspend();
        std::thread first([&] { lane.runAndWait([] {}); firstIsBack = true; firstIsBack.notify_all(); });
        while (waiting < 1) std::this_thread::yield();
        std::thread second([&] { lane.runAndWait([&] { firstIsBack.wait(false); }); });
        while (waiting < 2) std::this_thread::yield();
        lane.resume();
        first.join();
        second.join();
    }
    CHECK(true);
}

// Asks for more starts than tasks and the other way round, as a pool may be slow or quick.
TEST(wideLaneNeverStartsTooMany) {
    struct Pool final : LaneHost {
        explicit Pool(std::deque<Task>& s) : starts(s) {}
        void start(Task t) override { starts.push_back(std::move(t)); }
        TimerToken timer(Millis, Task) override { return {}; }
        std::deque<Task>& starts;
    };
    std::deque<Task> starts;
    QueuedLane lane(std::make_unique<Pool>(starts), 3);
    int ran = 0;
    for (int i = 0; i < 10; ++i) lane.post([&] { ++ran; });
    CHECK_EQ(starts.size(), 3);
    lane.suspend();
    for (; !starts.empty(); starts.pop_front()) starts.front()();
    CHECK_EQ(ran, 0);
    lane.resume();
    CHECK_EQ(starts.size(), 3);
    for (; !starts.empty(); starts.pop_front()) { starts.front()(); CHECK(starts.size() <= 4); }
    CHECK_EQ(ran, 10);
    CHECK(lane.waitIdle(0ms));
}
