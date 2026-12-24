#include <algorithm>
#include <cmath>
#include "common/tests/Check.h"
#include "effects_dsp/PhaserProcessor.h"

using namespace jl::effects_dsp;

namespace {

struct Run { double loudest = 0; int finiteFrames = 0; };

// One second of a quiet square wave, 0.01 high, up to the first value that isn't finite.
Run quietSecond(const PhaserParams& params) {
    PhaserProcessor phaser(params);
    Run run;
    for (; run.finiteFrames < 44100; ++run.finiteFrames) {
        double sample = run.finiteFrames % 100 < 50 ? 0.01 : -0.01;
        phaser.process(&sample, 1, 1, 44100);
        if (!std::isfinite(sample)) break;
        run.loudest = std::max(run.loudest, std::fabs(sample));
    }
    return run;
}

} // namespace

// Today's results: each stage amplifies instead of only shifting the phase, so the feedback runs away. An allpass chain
// should keep the loudness, and feedback below 1 should die away.
TEST(feedbackRunsAwayByDefault) {
    const Run run = quietSecond({});
    CHECK(run.finiteFrames < 100);
    CHECK(run.loudest > 1e30);
}

TEST(eachStageAmplifies) {
    const Run one = quietSecond({.feedback = 0, .stages = 1, .wet_dry = 1});
    const Run six = quietSecond({.feedback = 0, .stages = 6, .wet_dry = 1});
    CHECK_EQ(one.finiteFrames, 44100);
    CHECK_EQ(six.finiteFrames, 44100);
    CHECK(one.loudest > 0.03);
    CHECK(six.loudest > 10);
}
