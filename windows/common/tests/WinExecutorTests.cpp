#include <windows.h>
#include "Services.h"
#include "common/tests/ExecutorChecks.h"

std::shared_ptr<jl::Executor> newExecutor() { return jl::makeExecutor(); }
std::shared_ptr<jl::Clock> newClock() { return jl::makeClock(); }

void pumpMain(jl::Millis atMost) {
    MsgWaitForMultipleObjects(0, nullptr, FALSE, static_cast<DWORD>(atMost.count()), QS_ALLINPUT);
    MSG m;
    while (PeekMessageW(&m, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&m);
}

TEST(captureHoldsBackOnlyTheWaitingTimers) {
    const auto x = newExecutor();
    const HWND w = CreateWindowExW(0, L"STATIC", nullptr, WS_POPUP, 0, 0, 10, 10, nullptr, nullptr, nullptr, nullptr);
    CHECK(w != nullptr);
    SetCapture(w);
    CHECK(GetCapture() == w);
    int fire = 0, wait = 0, waitOften = 0;
    const TimerToken a = x->after(5ms, [&] { ++fire; });
    const TimerToken b = x->after(5ms, [&] { ++wait; }, WhileTracking::Wait);
    const TimerToken c = x->every(5ms, 0ms, [&] { ++waitOften; }, WhileTracking::Wait);
    bool later = false;
    const TimerToken end = x->after(150ms, [&] { later = true; });
    CHECK(pumpUntil([&] { return later; }));
    CHECK_EQ(fire, 1);
    CHECK_EQ(wait, 0);
    CHECK_EQ(waitOften, 0);
    ReleaseCapture();
    CHECK(pumpUntil([&] { return wait == 1 && waitOften > 0; }));
    DestroyWindow(w);
}

// A task that opens a modal window runs a message loop of its own.
TEST(tasksGoOnInsideAModalLoop) {
    const auto x = newExecutor();
    std::vector<int> seen;
    int turns = 0, deepest = 0, depth = 0;
    TimerToken often;
    x->postMain([&] {
        CHECK(pumpUntil([&] { return seen.size() == 2; }));
        seen.push_back(3);
    });
    x->postMain([&] { seen.push_back(1); });
    x->postMain([&] { seen.push_back(2); });
    CHECK(pumpUntil([&] { return seen.size() == 3; }));
    CHECK(seen == std::vector<int>{1, 2, 3});

    often = x->every(2ms, 0ms, [&] {                               // its own loop doesn't start it again
        deepest = std::max(deepest, ++depth);
        const auto end = std::chrono::steady_clock::now() + 20ms;
        while (std::chrono::steady_clock::now() < end) pumpMain(2ms);
        --depth;
        ++turns;
    });
    CHECK(pumpUntil([&] { return turns >= 3; }));
    CHECK_EQ(deepest, 1);
}

// A thread's message queue holds 10,000. A task that finds it full must still arrive.
TEST(fullMessageQueue) {
    const auto x = newExecutor();
    int posted = 0;
    while (posted < 200000 && PostThreadMessageW(GetCurrentThreadId(), WM_APP + 5, 0, 0)) ++posted;
    int ran = 0;
    x->postMain([&] { ++ran; });
    x->postMain([&] { ++ran; });
    CHECK(pumpUntil([&] { return ran == 2; }));
    std::printf("the queue took %d messages\n", posted);
}

TEST(executorGoesWithTasksWaiting) {
    std::atomic<int> ended = 0;
    TimerToken t;
    {
        const auto x = newExecutor();
        x->postMain([c = std::make_shared<Counted>(ended)] { CHECK(false); });
        t = x->after(1ms, [c = std::make_shared<Counted>(ended)] { CHECK(false); });
    }
    CHECK_EQ(ended, 1);
    std::this_thread::sleep_for(30ms);
    pumpMain(0ms);
    t.reset();
    CHECK_EQ(ended, 2);
}
