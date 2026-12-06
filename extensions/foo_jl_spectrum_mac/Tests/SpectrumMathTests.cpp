//
//  SpectrumMathTests.cpp
//  foo_jl_spectrum_mac
//
//  The analyzer's SDK-free steps (Core/SpectrumMath.h): the Peak smoothing
//  release. Compiled standalone (no SDK); gating phase of Scripts/build.sh.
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

} // namespace

int main() {
    testPeakRelease();
    TEST_MAIN_END();
}
