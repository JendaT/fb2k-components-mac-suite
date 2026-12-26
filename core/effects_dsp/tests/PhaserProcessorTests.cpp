#include <algorithm>
#include <cmath>
#include <numbers>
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

// A sine through the effect, from the first second on, in relation to what went in.
double gainOf(const PhaserParams& params, double hertz, unsigned rate) {
    PhaserProcessor phaser(params);
    double in = 0, out = 0;
    for (unsigned i = 0; i < 2 * rate; ++i) {
        const double was = 0.1 * std::sin(2 * std::numbers::pi * hertz * i / rate);
        double sample = was;
        phaser.process(&sample, 1, 1, rate);
        if (i >= rate) { in += was * was; out += sample * sample; }
    }
    return std::sqrt(out / in);
}

} // namespace

TEST(feedbackStaysInBounds) {
    const Run run = quietSecond({});
    CHECK_EQ(run.finiteFrames, 44100);
    CHECK(run.loudest < 0.05);                              // 0.01 went in, and feedback of 0.7 can add up to 3.3 times it
    const Run strongest = quietSecond({.rate = 5, .depth = 1, .feedback = 0.99f, .stages = 12, .wet_dry = 1});
    CHECK_EQ(strongest.finiteFrames, 44100);
    CHECK(strongest.loudest < 2);
}

TEST(stagesKeepTheLoudness) {
    for (const std::int32_t stages : {1, 6, 12}) {
        for (const double hertz : {100.0, 1000.0, 10000.0}) {
            CHECK_NEAR(gainOf({.depth = 0, .feedback = 0, .stages = stages, .wet_dry = 1}, hertz, 44100), 1.0, 0.001);
        }
    }
}

// Two stages turn the phase by half a circle at the frequency they are set to, 2050 Hz without depth: half dry and half
// wet then cancel out there. This is the sound of a phaser.
TEST(halfWetMakesANotch) {
    const PhaserParams two{.depth = 0, .feedback = 0, .stages = 2, .wet_dry = 0.5f};
    CHECK(gainOf(two, 2050, 44100) < 0.001);
    CHECK(gainOf(two, 50, 44100) > 0.99);
    CHECK(gainOf(two, 15000, 44100) > 0.9);
}

// The textbook's allpass filter, y = x1 - c * (x - y1), computed in another way than the effect does.
TEST(sameAsTheTextbook) {
    PhaserProcessor phaser({.depth = 0, .feedback = 0.7f, .stages = 6, .wet_dry = 0.5f});
    const double t = std::tan(std::numbers::pi * 2050 / 44100), c = (1 - t) / (1 + t);
    double x1[6] = {}, y1[6] = {}, back = 0;
    for (int i = 0; i < 20000; ++i) {
        const double in = i % 97 < 40 ? 0.3 : -0.2;
        double value = in + back * 0.7;
        for (int st = 0; st < 6; ++st) {
            const double out = x1[st] - c * (value - y1[st]);
            x1[st] = value;
            y1[st] = value = out;
        }
        back = value;
        double sample = in;
        phaser.process(&sample, 1, 1, 44100);
        CHECK_NEAR(sample, 0.5 * in + 0.5 * value, 1e-5);
    }
}

// The sweep goes up to 4000 Hz, which is half of 8 kHz.
TEST(lowSampleRates) {
    for (const unsigned rate : {2000u, 8000u}) {
        const double gain = gainOf({.rate = 5, .depth = 1, .feedback = 0.7f}, 300, rate);
        CHECK(gain > 0.1 && gain < 4);
    }
}
