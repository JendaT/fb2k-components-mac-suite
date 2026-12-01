#include "TestHarness.h"
#include "../src/Core/TransitionCore.h"

#include <limits>

int main() {
    g_context = "transition";
    CHECK(milk::clampBlendSeconds(5.0) == 5.0, "blend in range");
    CHECK(milk::clampBlendSeconds(0.2) == 1.0, "blend clamps low");
    CHECK(milk::clampBlendSeconds(42.0) == 10.0, "blend clamps high");
    CHECK(milk::clampBlendSeconds(std::numeric_limits<double>::quiet_NaN()) == 5.0, "blend NaN -> default");
    CHECK(milk::clampBlendSeconds(std::numeric_limits<double>::infinity()) == 5.0, "blend inf -> default");

    CHECK(milk::acceptBeatChange(true, true, true, false, 20.0, 20.0), "beat accepted when due");
    CHECK(!milk::acceptBeatChange(true, true, true, false, 12.0, 20.0), "beat before interval ignored");
    CHECK(!milk::acceptBeatChange(false, true, true, false, 30.0, 20.0), "beat off");
    CHECK(!milk::acceptBeatChange(true, false, true, false, 30.0, 20.0), "beat inactive");
    CHECK(!milk::acceptBeatChange(true, true, false, false, 30.0, 20.0), "beat no presets");
    CHECK(!milk::acceptBeatChange(true, true, true, true, 30.0, 20.0), "beat locked");
    CHECK(milk::autoAdvanceDeadline(20.0, true) == 25.0, "beat on: timer forces after grace");
    CHECK(milk::autoAdvanceDeadline(20.0, false) == 20.0, "beat off: plain interval");

    CHECK(milk::shouldAdoptSharedPreset("/a.milk", "/b.milk"), "adopt different");
    CHECK(milk::shouldAdoptSharedPreset("", "/b.milk"), "adopt when none shown");
    CHECK(!milk::shouldAdoptSharedPreset("/a.milk", "/a.milk"), "same preset");
    CHECK(!milk::shouldAdoptSharedPreset("/a.milk", ""), "no shared preset");
    TEST_MAIN_END();
}
