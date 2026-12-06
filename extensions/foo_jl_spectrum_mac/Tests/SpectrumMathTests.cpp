//
//  SpectrumMathTests.cpp
//  foo_jl_spectrum_mac
//
//  The analyzer's SDK-free steps (Core/SpectrumMath.h): the Peak smoothing
//  release and the louder of two channels per bin. Compiled standalone (no
//  SDK); gating phase of Scripts/build.sh.
//

#include "../src/Core/SpectrumMath.h"
#include "TestHarness.h"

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

} // namespace

int main() {
    testPeakRelease();
    testLouderOf();
    TEST_MAIN_END();
}
