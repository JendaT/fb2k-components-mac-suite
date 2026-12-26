//
//  IntakeExitWatchTests.cpp
//  foo_jl_intake
//
//  The rules of watchExit() over a system that the test plays.
//

#include "common/tests/Fakes.h"
#include "intake/IntakeExitWatch.h"
#include "intake/tests/Suite.h"

#include <string>
#include <vector>

using namespace jl::intake;

namespace {

struct System {
    jl::ManualExecutor executor;
    std::shared_ptr<jl::Lane> lane = executor.makeLane("runs", jl::Priority::Utility);
    std::string log;
    jl::Task seen;
    ProcessStartTime started{100, 5};  // of the process that has pid 7 now
    bool alive = true;
    int armed = 0;
    bool atOnce = false;  // the end is seen and reported while the watch is being armed

    std::unique_ptr<ExitWatch> watch(ProcessStartTime start) {
        ExitWatchSystem system;
        system.arm = [this](std::int64_t pid, jl::Task tell) {
            log += "arm " + std::to_string(pid) + ";";
            seen = std::move(tell);
            armed++;
            if (atOnce) {
                seen();
                executor.runAll();
            }
            return std::shared_ptr<void>(&armed, [](void *count) { --*static_cast<int *>(count); });
        };
        system.live = [this](std::int64_t, const ProcessStartTime &expected) {
            log += "check;";
            return alive && expected == started;
        };
        system.ended = [this](std::int64_t pid, bool wasSeen) { log += std::string(wasSeen ? "seen " : "gone ") + std::to_string(pid) + ";"; };
        return watchExit(system, 7, start, lane, [this] { log += executor.onMain() ? "report on main;" : "report;"; });
    }
    std::string take() { return std::exchange(log, {}); }
};

} // namespace

TEST(oneThatRuns) {
    g_context = "running";
    System s;
    const auto watch = s.watch({100, 5});
    CHECK_EQ(s.take(), "arm 7;", "armed before anything is asked");
    s.executor.runAll();
    CHECK_EQ(s.take(), "check;", "checked once, and alive");
    s.seen();
    CHECK_EQ(s.take(), "", "nothing on the system's thread");
    s.executor.runAll();
    CHECK_EQ(s.take(), "seen 7;report;", "its end, on the lane");
    CHECK_EQ(s.armed, 0, "and the system's watch is let go");
    s.seen();
    s.executor.runAll();
    CHECK_EQ(s.take(), "", "once");
}

TEST(oneThatHasEnded) {
    g_context = "ended";
    System gone;
    gone.alive = false;
    const auto first = gone.watch({100, 5});
    gone.executor.runAll();
    CHECK_EQ(gone.take(), "arm 7;check;gone 7;report;", "before the watch");
    System reused;
    const auto second = reused.watch({100, 4});
    reused.executor.runAll();
    CHECK_EQ(reused.take(), "arm 7;check;gone 7;report;", "another process has its pid");
    CHECK_EQ(gone.armed + reused.armed, 0, "nothing stays armed");
    System fast;
    fast.atOnce = true;
    const auto during = fast.watch({100, 5});
    fast.executor.runAll();
    CHECK_EQ(fast.take(), "arm 7;seen 7;report;", "while it is being armed");
    CHECK_EQ(fast.armed, 0, "let go all the same");
    System both;
    both.alive = false;
    const auto third = both.watch({100, 5});
    both.seen();
    both.executor.runAll();
    CHECK_EQ(both.take(), "arm 7;check;gone 7;report;", "reported by both ways, told once");
}

TEST(cancelled) {
    g_context = "cancelled";
    System s;
    auto watch = s.watch({100, 5});
    s.executor.runAll();
    s.seen();
    watch->cancel();
    CHECK_EQ(s.armed, 0, "let go at once");
    s.executor.runAll();
    CHECK_EQ(s.take(), "arm 7;check;", "a report on its way is dropped");
    watch = s.watch({100, 4});
    watch.reset();
    s.executor.runAll();
    CHECK_EQ(s.take(), "arm 7;", "the watch's end cancels too, the check included");
    CHECK_EQ(s.armed, 0, "and lets go");
}
