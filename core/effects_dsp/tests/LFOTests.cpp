#include "common/tests/Check.h"
#include "effects_dsp/LFO.h"

using namespace jl::effects_dsp;

namespace {

LFO eighths(LFOWaveform waveform) {
    LFO lfo;
    lfo.set_waveform(waveform);
    lfo.set_sample_rate(8);
    lfo.set_frequency(1);
    return lfo;
}

} // namespace

TEST(sineStartsAtZero) {
    LFO lfo = eighths(LFOWaveform::Sine);
    for (const double expected : {0.0, 0.70710678, 1.0, 0.70710678, 0.0, -0.70710678, -1.0, -0.70710678, 0.0}) {
        CHECK_NEAR(lfo.value(), expected, 1e-7);
        CHECK_NEAR(lfo.tick(), expected, 1e-7);
    }
}

TEST(triangleStartsAtMinusOne) {
    LFO lfo = eighths(LFOWaveform::Triangle);
    for (const double expected : {-1.0, -0.5, 0.0, 0.5, 1.0, 0.5, 0.0, -0.5, -1.0}) {
        CHECK_EQ(lfo.value(), expected);
        CHECK_EQ(lfo.tick(), expected);
    }
}

TEST(phase) {
    LFO lfo = eighths(LFOWaveform::Sine);
    lfo.set_phase(0.9375);
    lfo.tick();
    CHECK_EQ(lfo.phase(), 0.0625);
    lfo.reset();
    CHECK_EQ(lfo.phase(), 0.0);
    // A new rate goes on from the same phase.
    lfo.tick();
    lfo.set_sample_rate(16);
    lfo.tick();
    CHECK_EQ(lfo.phase(), 0.1875);
}
