//
//  SpectrogramEngineTests.cpp
//
//  Unit tests for the column renderer: axis mapping, dBFS calibration,
//  multi-resolution windows, and level mapping, driven by synthetic tones.
//

#include "common/tests/Check.h"
#include "spectrogram/SpectrogramEngine.h"
#include <algorithm>
#include <cmath>
#include <limits>
#include <numbers>
#include <vector>

using jl::spectrogram::SpectrogramEngine;

namespace {

const int kRows = 600;

std::vector<float> tone(int count, double hz, double sampleRate, double amplitude) {
    std::vector<float> x((size_t)count);
    for (int n = 0; n < count; ++n) {
        x[(size_t)n] = (float)(amplitude * std::sin(2.0 * std::numbers::pi * hz * n / sampleRate));
    }
    return x;
}

struct Peak {
    int   row = 0;
    float level = 0.0f;
};

Peak peakOf(const std::vector<float>& column) {
    Peak p;
    for (size_t r = 0; r < column.size(); ++r) {
        if (column[r] > p.level) { p.level = column[r]; p.row = (int)r; }
    }
    return p;
}

// Render one column of a steady tone with the given settings.
std::vector<float> render(const SpectrogramEngine::Settings& s, double hz, double amplitude,
                          double sampleRate = 44100.0) {
    SpectrogramEngine engine;
    engine.configure(s);
    engine.setRows(kRows);
    engine.setSampleRate(sampleRate);
    std::vector<float> column((size_t)kRows, -1.0f);
    engine.renderColumn(tone(engine.windowLength(), hz, sampleRate, amplitude).data(), column.data());
    return column;
}

double rowHz(const SpectrogramEngine::Settings& s, int row) {
    return SpectrogramEngine::hzForFraction(s.scale, s.minHz, s.maxHz, 1.0 - (row + 0.5) / kRows);
}

} // namespace

TEST(axisMapping) {
    const int scales[] = {SpectrogramEngine::ScaleLog, SpectrogramEngine::ScaleMel, SpectrogramEngine::ScaleLinear};
    for (int scale : scales) {
        CHECK_NEAR(SpectrogramEngine::fractionForHz(scale, 20, 20000, 20), 0.0, 0.001);   // minHz at 0
        CHECK_NEAR(SpectrogramEngine::fractionForHz(scale, 20, 20000, 20000), 1.0, 0.001);   // maxHz at 1
        for (double t : {0.1, 0.37, 0.5, 0.92}) {
            const double hz = SpectrogramEngine::hzForFraction(scale, 20, 20000, t);
            CHECK_NEAR(SpectrogramEngine::fractionForHz(scale, 20, 20000, hz), t, 0.001);   // round trip
        }
    }
    // Log scale: each decade takes a third of 20 Hz..20 kHz.
    CHECK_NEAR(SpectrogramEngine::fractionForHz(SpectrogramEngine::ScaleLog, 20, 20000, 200), 1.0 / 3.0, 0.001);   // log decade
    CHECK_NEAR(SpectrogramEngine::fractionForHz(SpectrogramEngine::ScaleLinear, 0, 20000, 5000), 0.25, 0.001);   // linear quarter
}

// The preferences page stores a lowest frequency of 0 for an emptied field.
TEST(aLogarithmicAxisFromZeroHasNoPlaces) {
    for (double hz : {0.0, 20.0, 1000.0, 20000.0}) CHECK(std::isnan(SpectrogramEngine::fractionForHz(SpectrogramEngine::ScaleLog, 0, 20000, hz)));
    for (double t : {0.1, 0.5, 0.9}) CHECK(std::isnan(SpectrogramEngine::hzForFraction(SpectrogramEngine::ScaleLog, 0, 20000, t)));
    CHECK_NEAR(SpectrogramEngine::fractionForHz(SpectrogramEngine::ScaleMel, 0, 20000, 20000), 1.0, 1e-9);
}

TEST(windowLength) {
    SpectrogramEngine engine;
    SpectrogramEngine::Settings s;
    s.mode = SpectrogramEngine::ModeMultiRes;
    engine.configure(s);
    engine.setRows(kRows);
    CHECK_EQ(engine.windowLength(), 16384);   // multi-res reads the 4x window
    engine.setSampleRate(96000.0);
    CHECK_EQ(engine.windowLength(), 32768);   // doubled at 96 kHz
    engine.setSampleRate(192000.0);
    CHECK_EQ(engine.windowLength(), 65536);   // quadrupled at 192 kHz

    s.mode = SpectrogramEngine::ModeStandard;
    engine.configure(s);
    engine.setSampleRate(48000.0);
    CHECK_EQ(engine.windowLength(), 4096);   // single resolution reads the base window

    s.mode = SpectrogramEngine::ModeReassigned;
    engine.configure(s);
    CHECK_EQ(engine.windowLength(), 4096);   // reassigned mode needs no long window
    s.mode = SpectrogramEngine::ModeStandard;

    s.fftSize = 3000;  // not a power of two
    engine.configure(s);
    CHECK_EQ(engine.windowLength(), 4096);   // size rounds up to a power of two
}

// A full-scale sine must read near the top of a 0 dB..-90 dB window at the
// row of its own frequency, whichever FFT stage that row uses.
TEST(calibration) {
    for (int mode : {SpectrogramEngine::ModeStandard, SpectrogramEngine::ModeMultiRes, SpectrogramEngine::ModeReassigned}) {
        const bool multi = mode == SpectrogramEngine::ModeMultiRes;
        for (int window : {SpectrogramEngine::WindowHann, SpectrogramEngine::WindowBlackmanHarris}) {
            SpectrogramEngine::Settings s;
            s.mode = mode;
            s.window = window;
            for (double hz : {40.0, 110.0, 290.0, 1000.0, 2900.0, 9000.0, 15000.0}) {
                const Peak p = peakOf(render(s, hz, 1.0));
                const double db = (p.level - 1.0) * s.rangeDb;
                CHECK(db > -3.0 && db <= 0.01);   // full-scale sine reads within 3 dB of 0 dBFS
                // Within 3%, or a bin and a half of the base window at the low end.
                const double err = std::fabs(rowHz(s, p.row) - hz);
                CHECK(err < std::max(hz * 0.03, multi ? 4.0 : 16.0));   // peak sits at the tone's frequency
            }
        }
    }
}

TEST(levelMapping) {
    SpectrogramEngine::Settings s;

    // -45 dBFS is halfway down a 0..-90 dB window.
    const double amp45 = std::pow(10.0, -45.0 / 20.0);
    Peak p = peakOf(render(s, 1000.0, amp45));
    CHECK(std::fabs(p.level - 0.5f) < 0.03f);   // -45 dB tone at mid level

    // Lowering the top level by 20 dB lifts the same tone by 20 dB of range.
    s.topDb = -20.0f;
    p = peakOf(render(s, 1000.0, amp45));
    CHECK(std::fabs(p.level - (0.5f + 20.0f / 90.0f)) < 0.03f);   // top level shifts the window

    // Louder than the top clamps at 1.
    s.topDb = -40.0f;
    p = peakOf(render(s, 1000.0, 1.0));
    CHECK_NEAR(p.level, 1.0, 0.001);   // clamped at the top

    SpectrogramEngine::Settings quiet;
    const std::vector<float> column = render(quiet, 1000.0, 0.0);
    CHECK_NEAR(peakOf(column).level, 0.0, 0.001);   // silence reads the floor
    bool written = true;
    for (float v : column) written = written && v == 0.0f;
    CHECK(written);   // every row is written
}

// Silence is -200 dB in every mode, seen here on a scale that reaches below it.
TEST(silenceLevel) {
    for (int mode : {SpectrogramEngine::ModeStandard, SpectrogramEngine::ModeMultiRes, SpectrogramEngine::ModeReassigned}) {
        SpectrogramEngine::Settings s;
        s.mode = mode;
        s.topDb = -150.0f;
        s.rangeDb = 100.0f;
        const std::vector<float> column = render(s, 1000.0, 0.0);
        CHECK(std::all_of(column.begin(), column.end(), [](float v) { return std::fabs(v - 0.5f) < 0.001f; }));
    }
}

TEST(slope) {
    SpectrogramEngine::Settings s;
    const double amp = std::pow(10.0, -40.0 / 20.0);
    const float flat = peakOf(render(s, 4000.0, amp)).level;
    s.slopeDb = 3.0f;
    const float tilted = peakOf(render(s, 4000.0, amp)).level;
    // Two octaves above the 1 kHz pivot at 3 dB/octave: +6 dB.
    CHECK(std::fabs((tilted - flat) * s.rangeDb - 6.0f) < 0.5f);   // +6 dB two octaves above 1 kHz

    const float pivotFlat = peakOf(render(SpectrogramEngine::Settings{}, 1000.0, amp)).level;
    const float pivotTilted = peakOf(render(s, 1000.0, amp)).level;
    CHECK(std::fabs(pivotTilted - pivotFlat) * s.rangeDb < 0.3f);   // no change at the pivot
}

TEST(nyquist) {
    SpectrogramEngine::Settings s;
    s.maxHz = 40000.0;  // axis reaches past 22.05 kHz at 44.1 kHz
    const std::vector<float> column = render(s, 15000.0, 1.0);
    bool blank = true;
    for (int r = 0; r < kRows; ++r) {
        if (rowHz(s, r) > 22050.0 && column[(size_t)r] != 0.0f) blank = false;
    }
    CHECK(blank);   // rows above Nyquist stay at the floor
    CHECK(peakOf(column).level > 0.9f);   // the tone below Nyquist still shows
}

// The point of multi-resolution: a bass tone covers fewer rows.
TEST(bassResolution) {
    auto width = [](int mode) {
        SpectrogramEngine::Settings s;
        s.mode = mode;
        const std::vector<float> column = render(s, 50.0, 0.5);
        const float cut = peakOf(column).level - 20.0f / s.rangeDb;
        int rows = 0;
        for (float v : column) rows += v > cut ? 1 : 0;
        return rows;
    };
    const int multi = width(SpectrogramEngine::ModeMultiRes), single = width(SpectrogramEngine::ModeStandard);
    const int reassigned = width(SpectrogramEngine::ModeReassigned);
    CHECK(multi * 2 < single);   // 50 Hz line at least twice as thin with the long window
    CHECK(reassigned * 2 < single);   // 50 Hz line at least twice as thin with reassignment, same window as standard
}

// The point of reassigned mode over multi-resolution: a short bass event (a
// kick) does not smear far in time. A 40 ms burst at 60 Hz, read by a column
// centred 150 ms later, still shows through the 372 ms window but not through
// the 93 ms one.
TEST(bassTimeSmear) {
    const double sr = 44100.0;
    auto levelAt60Hz = [&](int mode) {
        SpectrogramEngine::Settings s;
        s.mode = mode;
        SpectrogramEngine engine;
        engine.configure(s);
        engine.setRows(kRows);
        engine.setSampleRate(sr);
        // One shared timeline, longer than any window; the column is centred
        // at its middle and the burst sits 150 ms earlier.
        const int total = 65536, centre = total / 2;
        std::vector<float> x((size_t)total, 0.0f);
        const int burstStart = centre - (int)(0.150 * sr) - (int)(0.020 * sr);
        for (int n = 0; n < (int)(0.040 * sr); ++n) {
            x[(size_t)(burstStart + n)] = (float)(0.5 * std::sin(2.0 * std::numbers::pi * 60.0 * n / sr));
        }
        std::vector<float> column((size_t)kRows);
        engine.renderColumn(x.data() + centre - engine.windowLength() / 2, column.data());
        float peak = 0.0f;
        for (int r = 0; r < kRows; ++r) {
            const double hz = rowHz(s, r);
            if (hz > 40.0 && hz < 90.0) peak = std::max(peak, column[(size_t)r]);
        }
        return (peak - 1.0f) * s.rangeDb;   // dBFS
    };
    const float multi = levelAt60Hz(SpectrogramEngine::ModeMultiRes);
    const float reassigned = levelAt60Hz(SpectrogramEngine::ModeReassigned);
    CHECK(multi > -50.0f);   // the long window still shows the burst 150 ms later
    CHECK(reassigned < multi - 30.0f);   // reassigned mode: the burst has faded 150 ms later
}

TEST(rows) {
    SpectrogramEngine engine;
    engine.configure(SpectrogramEngine::Settings{});
    engine.setRows(0);
    const std::vector<float> samples = tone(engine.windowLength(), 1000.0, 44100.0, 1.0);
    float guard = 7.0f;
    engine.renderColumn(samples.data(), &guard);
    CHECK_NEAR(guard, 7.0, 0.001);   // zero rows writes nothing

    // Changing the row count re-maps the same tone to the same frequency.
    for (int rows : {37, 240, 1500}) {
        engine.setRows(rows);
        CHECK_EQ(engine.rows(), rows);   // row count applied
        std::vector<float> column((size_t)rows);
        engine.renderColumn(samples.data(), column.data());
        const Peak p = peakOf(column);
        const double hz = SpectrogramEngine::hzForFraction(SpectrogramEngine::ScaleLog, 20, 20000,
                                                           1.0 - (p.row + 0.5) / rows);
        CHECK(std::fabs(hz - 1000.0) < 1000.0 * (rows < 100 ? 0.12 : 0.03));   // peak tracks the tone
    }
}

// A known defect, recorded as it is: one broken sample makes the levels of
// every column that hears it NaN. Reassigned mode isn't tried here, since it
// turns the NaN into a row number, which C++ leaves undefined.
TEST(brokenAudioReachesTheLevels) {
    SpectrogramEngine engine;
    SpectrogramEngine::Settings s;
    s.mode = SpectrogramEngine::ModeStandard;
    engine.configure(s);
    engine.setRows(kRows);
    std::vector<float> samples = tone(engine.windowLength(), 1000.0, 44100.0, 1.0), column((size_t)kRows);
    samples[samples.size() / 2] = std::numeric_limits<float>::quiet_NaN();
    engine.renderColumn(samples.data(), column.data());
    CHECK(std::all_of(column.begin(), column.end(), [](float v) { return std::isnan(v); }));
}

// A known defect, recorded as it is: the engine starts its axis at 5 Hz at the
// least, while the axis functions, and so the labels, take the number as given.
TEST(lowestFrequencyBelow5Hz) {
    SpectrogramEngine::Settings low, five;
    low.minHz = 1.0;
    five.minHz = 5.0;
    CHECK(render(low, 1000.0, 0.5) == render(five, 1000.0, 0.5));
    CHECK_NEAR(SpectrogramEngine::hzForFraction(low.scale, low.minHz, low.maxHz, 0.0), 1.0, 1e-9);
}
