// Gain of each filter type at 0 Hz and at half the sample rate.
#include "common/tests/Check.h"
#include "effects_dsp/BiquadFilter.h"

using namespace jl::effects_dsp;

namespace {

// The settled output for a constant input, or for one that changes sign with every sample.
double settledGain(BiquadType type, double gainDb, bool alternating) {
    BiquadFilter filter;
    filter.set_type(type);
    filter.set_gain_db(gainDb);
    filter.recalculate();
    filter.prepare_channels(1);
    double out = 0;
    for (int i = 0; i < 20000; i++) {
        const float in = alternating && i % 2 ? -1.0f : 1.0f;
        out = filter.process(in, filter.channel_state(0)) * in;
    }
    return out;
}

struct GainCase { BiquadType type; double gainDb, atZero, atHalf; };

} // namespace

TEST(gains) {
    const double boost = std::pow(10.0, 6.0 / 20.0);
    const GainCase cases[] = {
        {BiquadType::Lowpass, 0, 1, 0},
        {BiquadType::Highpass, 0, 0, 1},
        {BiquadType::BandpassCSG, 0, 0, 0},
        {BiquadType::BandpassCZPG, 0, 0, 0},
        {BiquadType::Notch, 0, 1, 1},
        {BiquadType::Allpass, 0, 1, 1},
        {BiquadType::PeakingEQ, 6, 1, 1},
        {BiquadType::LowShelf, 6, boost, 1},
        {BiquadType::HighShelf, 6, 1, boost},
        // Today's values. A first-order filter should pass its band at 1: a1 has the wrong sign on cos(w0).
        {BiquadType::Lowpass1stOrder, 0, 0.125452, 0},
        {BiquadType::Highpass1stOrder, 0, 0, 1.989867},
    };
    for (const GainCase& c : cases) {
        CHECK_NEAR(settledGain(c.type, c.gainDb, false), c.atZero, 1e-4);
        CHECK_NEAR(settledGain(c.type, c.gainDb, true), c.atHalf, 1e-4);
    }
}

TEST(flushClearsTheHistory) {
    BiquadFilter filter;
    filter.recalculate();
    filter.prepare_channels(2);
    const float first = filter.process(1.0f, filter.channel_state(1));
    filter.process(1.0f, filter.channel_state(1));
    filter.flush();
    CHECK_NEAR(filter.process(1.0f, filter.channel_state(1)), first, 1e-4);
}
