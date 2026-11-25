//
//  FrameStatsTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for jlshell::FrameStats: no SDK, no Xcode.
//  Built and run by Scripts/run_tests.sh, which gates Scripts/build.sh.
//

#include "../src/Core/FrameStats.h"

#include <cmath>
#include <cstdio>

static int g_checks = 0;
static int g_failures = 0;

#define CHECK(cond)                                                              \
    do {                                                                         \
        ++g_checks;                                                              \
        if (!(cond)) {                                                           \
            ++g_failures;                                                        \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);          \
        }                                                                        \
    } while (0)

#define CHECK_NEAR(actual, expected, eps)                                        \
    do {                                                                         \
        ++g_checks;                                                              \
        const double a_ = (actual), e_ = (expected);                             \
        if (std::fabs(a_ - e_) > (eps)) {                                        \
            ++g_failures;                                                        \
            std::printf("FAIL %s:%d: %s = %.9f, expected %.9f\n", __FILE__,      \
                        __LINE__, #actual, a_, e_);                              \
        }                                                                        \
    } while (0)

using jlshell::FrameStats;
using jlshell::FrameSummary;

static void testEmpty() {
    FrameStats stats;
    const FrameSummary s = stats.summarize(1.0 / 120.0);
    CHECK(s.frames == 0);
    CHECK(s.slowFrames == 0);
    CHECK_NEAR(s.meanFps, 0.0, 1e-12);
    CHECK_NEAR(s.expectedIntervalMs, 1000.0 / 120.0, 1e-9);
}

static void testSteady60() {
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

static void testOneStallAt120Hz() {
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

static void testP95PicksTheTail() {
    FrameStats stats;
    // 90 smooth frames and 10 frames at 30 ms: the 95th percentile is 30 ms.
    for (int i = 0; i < 90; ++i) stats.addInterval(0.008);
    for (int i = 0; i < 10; ++i) stats.addInterval(0.030);
    const FrameSummary s = stats.summarize(1.0 / 120.0);
    CHECK_NEAR(s.p95IntervalMs, 30.0, 1e-9);
    CHECK(s.slowFrames == 10); // 30 ms > 1.5 x 8.33 ms
}

static void testIgnoresNonPositive() {
    FrameStats stats;
    stats.addInterval(0.0);
    stats.addInterval(-0.01);
    stats.addInterval(0.01);
    CHECK(stats.intervalCount() == 1);
    stats.reset();
    CHECK(stats.intervalCount() == 0);
}

static void testDefaultExpected() {
    FrameStats stats;
    stats.addInterval(0.05);
    const FrameSummary s = stats.summarize(0.0);
    CHECK_NEAR(s.expectedIntervalMs, 1000.0 / 60.0, 1e-9);
    CHECK(s.slowFrames == 1); // 50 ms > 1.5 x 16.7 ms
}

static void testSlowFactorBoundary() {
    FrameStats stats;
    const double dt = 0.010;
    stats.addInterval(dt * 1.5);         // exactly at the threshold: not slow
    stats.addInterval(dt * 1.5 + 1e-6);  // just over: slow
    const FrameSummary s = stats.summarize(dt);
    CHECK(s.slowFrames == 1);
}

int main() {
    testEmpty();
    testSteady60();
    testOneStallAt120Hz();
    testP95PicksTheTail();
    testIgnoresNonPositive();
    testDefaultExpected();
    testSlowFactorBoundary();
    std::printf("FrameStats: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
