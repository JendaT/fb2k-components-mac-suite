//
//  SpectrumMathTests.cpp
//  foo_jl_spectrum_mac
//
//  The analyzer's SDK-free steps (Core/SpectrumMath.h): the Peak smoothing
//  release, the louder of two channels per bin and the 1/3-octave band
//  table. Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#include "../src/Core/SpectrumMath.h"
#include "TestHarness.h"
#include <string>

using namespace spectrum_math;

namespace {

void testPeakRelease() {
    g_context = "peakRelease";
    // A louder target is taken at once, whatever the fall.
    CHECK_FLOAT_EQ(peakRelease(0.2f, 0.9f, 0.01f), 0.9f, "rises at once");
    CHECK_FLOAT_EQ(peakRelease(0.5f, 0.5f, 0.01f), 0.5f, "equal target holds");
    // A quieter one: down by the fall, never below the target.
    CHECK_FLOAT_EQ(peakRelease(0.9f, 0.1f, 0.05f), 0.85f, "falls by the step");
    CHECK_FLOAT_EQ(peakRelease(0.9f, 0.88f, 0.05f), 0.88f, "stops at the target");
    CHECK_FLOAT_EQ(peakRelease(0.02f, 0.0f, 0.05f), 0.0f, "reaches zero, not below");

    // 20 dB/s on a 60 dB range at 60 frames/s for half a second is 10 dB,
    // a sixth of the height, in a straight line.
    const float fall = 20.0f / 60.0f / 60.0f;
    float level = 0.9f;
    for (int f = 0; f < 30; ++f) level = peakRelease(level, 0.0f, fall);
    CHECK_FLOAT_EQ(level, 0.9f - 10.0f / 60.0f, "half a second at 20 dB/s");
}

void testLouderOf() {
    g_context = "louderOf";
    // A tone on the left only, a quieter one on the right only, one that is
    // louder on the right, and silence: each bin keeps the louder channel.
    float left[]        = {1.0f, 0.0f, 0.2f, 0.0f};
    const float right[] = {0.0f, 0.25f, 0.6f, 0.0f};
    louderOf(left, right, 4);
    CHECK_FLOAT_EQ(left[0], 1.0f, "left-only tone at full level");
    CHECK_FLOAT_EQ(left[1], 0.25f, "right-only tone at its level");
    CHECK_FLOAT_EQ(left[2], 0.6f, "the louder channel wins");
    CHECK_FLOAT_EQ(left[3], 0.0f, "silence stays silent");
    CHECK_FLOAT_EQ(right[2], 0.6f, "the second channel is left alone");

    float a[] = {0.5f, 0.7f};
    const float b[] = {0.9f, 0.1f};
    louderOf(a, b, 1);
    CHECK_FLOAT_EQ(a[0], 0.9f, "inside the count");
    CHECK_FLOAT_EQ(a[1], 0.7f, "past the count untouched");
}

void testIsoBandTable() {
    g_context = "isoBandTable";
    CHECK(std::string(isoBandLabel(0)) == "20", "first band");
    CHECK(std::string(isoBandLabel(kIsoBand1k)) == "1k", "1 kHz band");
    CHECK(std::string(isoBandLabel(18)) == "1k25", "1.25 kHz band");
    CHECK(std::string(isoBandLabel(22)) == "3k15", "3.15 kHz band");
    CHECK(std::string(isoBandLabel(kIsoBandCount - 1)) == "20k", "last band");
    CHECK(std::string(isoBandLabel(-1)).empty() && std::string(isoBandLabel(kIsoBandCount)).empty(), "outside");
    CHECK_FLOAT_EQ(isoBandCentreHz(kIsoBand1k), 1000.0, "1 kHz centre");
    CHECK_FLOAT_EQ(isoBandCentreHz(29), 16000.0, "16 kHz centre, four octaves up");
    // Neighbouring bands share an edge, a third of an octave apart.
    for (int i = 0; i + 1 < kIsoBandCount; ++i) {
        CHECK_FLOAT_EQ(isoBandHighHz(i) / isoBandLowHz(i + 1), 1.0, "bands touch");
        CHECK_FLOAT_EQ(isoBandCentreHz(i + 1) / isoBandCentreHz(i), std::pow(2.0, 1.0 / 3.0), "third of an octave");
    }
    // Every exact centre within 3 % of its nominal name.
    const double nominal[kIsoBandCount] = {20, 25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200,
                                           250, 315, 400, 500, 630, 800, 1000, 1250, 1600, 2000, 2500,
                                           3150, 4000, 5000, 6300, 8000, 10000, 12500, 16000, 20000};
    for (int i = 0; i < kIsoBandCount; ++i)
        CHECK(std::fabs(isoBandCentreHz(i) / nominal[i] - 1.0) < 0.03, "centre near its name");
}

void testIsoBandRange() {
    g_context = "isoBandRange";
    // 48 kHz: all 31 bands, 20 to 20k.
    const IsoBandRange all = isoBandRange(20, 20000, 24000);
    CHECK_EQ(all.first, 0, "48k first");
    CHECK_EQ(all.count, kIsoBandCount, "48k count");
    CHECK(std::fabs(all.loHz - 17.54) < 0.01, "48k low edge");
    CHECK(std::fabs(all.hiHz - 22627.4) < 0.5, "48k high edge, below Nyquist");

    // 44.1 kHz: the 20k band reaches 22.6 kHz, past Nyquist (22.05 kHz), so
    // it is dropped; the others keep their edges.
    const IsoBandRange cd = isoBandRange(20, 20000, 22050);
    CHECK_EQ(cd.first, 0, "44.1k first");
    CHECK_EQ(cd.count, kIsoBandCount - 1, "44.1k count");
    CHECK(std::string(isoBandLabel(cd.first + cd.count - 1)) == "16k", "44.1k last band");
    CHECK_FLOAT_EQ(cd.loHz, all.loHz, "44.1k low edge unchanged");
    CHECK_FLOAT_EQ(cd.hiHz, isoBandHighHz(29), "44.1k high edge is the 16k band's");
    CHECK(cd.hiHz <= 22050.0, "44.1k high edge below Nyquist");

    // A log axis from loHz to hiHz in `count` equal steps gives the ISO edges.
    for (int i = 0; i <= cd.count; ++i) {
        const double edge = cd.loHz * std::pow(cd.hiHz / cd.loHz, (double)i / cd.count);
        const double want = i < cd.count ? isoBandLowHz(cd.first + i) : isoBandHighHz(cd.first + cd.count - 1);
        CHECK(std::fabs(edge / want - 1.0) < 1e-9, "even log steps are the band edges");
    }

    // The bands centred within the range.
    const IsoBandRange mid = isoBandRange(100, 5000, 24000);
    CHECK(std::string(isoBandLabel(mid.first)) == "100", "100 Hz to 5 kHz: first");
    CHECK(std::string(isoBandLabel(mid.first + mid.count - 1)) == "5k", "100 Hz to 5 kHz: last");

    // Never fewer than four: extended upwards, or downwards at the top.
    const IsoBandRange narrow = isoBandRange(1000, 1100, 24000);
    CHECK_EQ(narrow.count, 4, "narrow range: four bands");
    CHECK(std::string(isoBandLabel(narrow.first)) == "1k", "narrow range: from 1k");
    const IsoBandRange high = isoBandRange(18000, 24000, 22050);
    CHECK_EQ(high.count, 4, "above the last band: four bands");
    CHECK(std::string(isoBandLabel(high.first + high.count - 1)) == "16k", "above the last band: up to 16k");
    CHECK(high.hiHz <= 22050.0, "above the last band: below Nyquist");
}

} // namespace

int main() {
    testPeakRelease();
    testLouderOf();
    testIsoBandTable();
    testIsoBandRange();
    TEST_MAIN_END();
}
