//
//  FrameStatsTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for jl::shell::FrameStats: no SDK, no Xcode.
//  Built and run by Scripts/run_tests.sh, which gates Scripts/build.sh.
//

#include "common/tests/Check.h"
#include "shell/FrameStats.h"

using jl::shell::FrameStats;
using jl::shell::FrameSummary;

TEST(Empty) {
    FrameStats stats;
    const FrameSummary s = stats.summarize(1.0 / 120.0);
    CHECK(s.frames == 0);
    CHECK(s.slowFrames == 0);
    CHECK_NEAR(s.meanFps, 0.0, 1e-12);
    CHECK_NEAR(s.expectedIntervalMs, 1000.0 / 120.0, 1e-9);
}

TEST(Steady60) {
    FrameStats stats;
    const double dt = 1.0 / 60.0;
    for (int i = 0; i < 60; ++i) stats.addInterval(dt);
    const FrameSummary s = stats.summarize(dt);
    CHECK(s.frames == 60);
    CHECK_NEAR(s.durationSec, 1.0, 1e-9);
    CHECK_NEAR(s.meanFps, 60.0, 1e-6);
    CHECK(s.slowFrames == 0);
    CHECK_NEAR(s.worstIntervalMs, 1000.0 / 60.0, 1e-9);
    CHECK_NEAR(s.p95IntervalMs, 1000.0 / 60.0, 1e-9);
}

TEST(OneStallAt120Hz) {
    FrameStats stats;
    const double dt = 1.0 / 120.0;
    for (int i = 0; i < 99; ++i) stats.addInterval(dt);
    stats.addInterval(0.1); // one 100 ms stall
    const FrameSummary s = stats.summarize(dt);
    CHECK(s.frames == 100);
    CHECK(s.slowFrames == 1);
    CHECK_NEAR(s.worstIntervalMs, 100.0, 1e-9);
    // 99 of 100 intervals are one refresh, so the 95th percentile stays there.
    CHECK_NEAR(s.p95IntervalMs, 1000.0 / 120.0, 1e-9);
    CHECK_NEAR(s.meanFps, 100.0 / (99.0 * dt + 0.1), 1e-9);
    CHECK(s.meanFps < 120.0);
}

TEST(P95PicksTheTail) {
    FrameStats stats;
    // 90 smooth frames and 10 frames at 30 ms: the 95th percentile is 30 ms.
    for (int i = 0; i < 90; ++i) stats.addInterval(0.008);
    for (int i = 0; i < 10; ++i) stats.addInterval(0.030);
    const FrameSummary s = stats.summarize(1.0 / 120.0);
    CHECK_NEAR(s.p95IntervalMs, 30.0, 1e-9);
    CHECK(s.slowFrames == 10); // 30 ms > 1.5 x 8.33 ms
}

TEST(IgnoresNonPositive) {
    FrameStats stats;
    stats.addInterval(0.0);
    stats.addInterval(-0.01);
    stats.addInterval(0.01);
    CHECK(stats.intervalCount() == 1);
    stats.reset();
    CHECK(stats.intervalCount() == 0);
}

TEST(DefaultExpected) {
    FrameStats stats;
    stats.addInterval(0.05);
    const FrameSummary s = stats.summarize(0.0);
    CHECK_NEAR(s.expectedIntervalMs, 1000.0 / 60.0, 1e-9);
    CHECK(s.slowFrames == 1); // 50 ms > 1.5 x 16.7 ms
}

TEST(SlowFactorBoundary) {
    FrameStats stats;
    const double dt = 0.010;
    stats.addInterval(dt * 1.5);         // exactly at the threshold: not slow
    stats.addInterval(dt * 1.5 + 1e-6);  // just over: slow
    const FrameSummary s = stats.summarize(dt);
    CHECK(s.slowFrames == 1);
}

using jl::shell::FrameMeterSession;

TEST(SessionReport) {
    FrameMeterSession s;
    CHECK(!s.running() && !s.tick(1));
    CHECK(!s.note(10));
    s.begin("window resize", 100);
    double now = 10;
    for (int i = 0; i < 4; ++i) {
        CHECK(s.note(now + 0.005));
        CHECK(!s.tick(now += i == 3 ? 0.03 : 0.01));
    }
    // Idle ticks don't count; the end comes 0.35 s after the last step.
    CHECK(!s.tick(10.38));
    CHECK(s.running());
    CHECK(s.tick(10.39));
    CHECK(!s.running());
    CHECK_EQ(s.report().value(), "window resize: 0.06 s, 4 frames, 66.7 fps on a 100 Hz display; p95 30.0 ms, worst 30.0 ms, 1 slow (> 15.0 ms)");
}

TEST(SessionTooShortOrStopped) {
    FrameMeterSession s;
    (void)s.note(1);
    s.begin("divider drag", 0);
    (void)s.note(1.005);
    CHECK(!s.tick(1.01));
    (void)s.note(1.015);
    CHECK(!s.tick(1.02));
    CHECK(s.tick(2));
    CHECK(!s.report());
    // The next interaction starts from nothing.
    CHECK(!s.note(3));
    s.begin("divider drag", 0);
    for (int i = 0; i < 3; ++i) {
        (void)s.note(3.001 + i * 0.02);
        CHECK(!s.tick(3.02 + i * 0.02));
    }
    CHECK_EQ(s.report().value(), "divider drag: 0.06 s, 3 frames, 50.0 fps on a 60 Hz display; p95 20.0 ms, worst 20.0 ms, 0 slow (> 25.0 ms)");
    s.stop();
    CHECK(!s.running() && !s.tick(9));
}
