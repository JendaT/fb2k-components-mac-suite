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

// Posted messages come before painting, timers and input, so a task that posts itself could keep all three away.
TEST(windowsGoOnWhileTasksPostThemselves) {
    static int paints, ticks;
    paints = ticks = 0;
    WNDCLASSW c{};
    c.lpszClassName = L"jl.test.paint";
    c.lpfnWndProc = [](HWND w, UINT m, WPARAM a, LPARAM b) -> LRESULT {
        if (m == WM_PAINT) { ++paints; ValidateRect(w, nullptr); return 0; }
        if (m == WM_TIMER) { ++ticks; return 0; }
        return DefWindowProcW(w, m, a, b);
    };
    RegisterClassW(&c);
    const HWND w = CreateWindowW(c.lpszClassName, L"", WS_POPUP | WS_VISIBLE, 0, 0, 50, 50, nullptr, nullptr, nullptr, nullptr);
    CHECK(w != nullptr);
    SetTimer(w, 1, 10, nullptr);
    const auto x = newExecutor();
    int turns = 0;
    bool stop = false;
    std::function<void()> again = [&] {
        ++turns;
        InvalidateRect(w, nullptr, FALSE);
        const auto end = std::chrono::steady_clock::now() + 2ms;
        while (std::chrono::steady_clock::now() < end) {}
        if (!stop) x->postMain(again);
    };
    x->postMain(again);
    const auto end = std::chrono::steady_clock::now() + kLong;
    MSG m;
    while ((paints < 20 || ticks < 20) && std::chrono::steady_clock::now() < end && GetMessageW(&m, nullptr, 0, 0)) DispatchMessageW(&m);
    CHECK(paints >= 20);
    CHECK(ticks >= 20);
    CHECK(turns >= 20);                                            // nor do they keep the tasks away
    std::printf("%d turns, %d paints, %d timer messages\n", turns, paints, ticks);
    stop = true;
    pumpMain(20ms);

    // With painting always due, short tasks still go by the slice and not one for each pause.
    stop = false;
    std::vector<int> seen;
    x->postMain([&] { InvalidateRect(w, nullptr, FALSE); });
    for (int i = 0; i < 5000; ++i) x->postMain([&, i] { seen.push_back(i); });
    CHECK(pumpUntil([&] { return seen.size() == 5000; }));
    CHECK(std::ranges::is_sorted(seen));
    KillTimer(w, 1);
    DestroyWindow(w);
    UnregisterClassW(c.lpszClassName, nullptr);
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
