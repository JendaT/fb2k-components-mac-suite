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

    CHECK(milk::acceptBeatChange(true, true, true, false), "beat accepted");
    CHECK(!milk::acceptBeatChange(false, true, true, false), "beat off");
    CHECK(!milk::acceptBeatChange(true, false, true, false), "beat inactive");
    CHECK(!milk::acceptBeatChange(true, true, false, false), "beat no presets");
    CHECK(!milk::acceptBeatChange(true, true, true, true), "beat locked");

    CHECK(milk::shouldAdoptSharedPreset("/a.milk", "/b.milk"), "adopt different");
    CHECK(milk::shouldAdoptSharedPreset("", "/b.milk"), "adopt when none shown");
    CHECK(!milk::shouldAdoptSharedPreset("/a.milk", "/a.milk"), "same preset");
    CHECK(!milk::shouldAdoptSharedPreset("/a.milk", ""), "no shared preset");
    TEST_MAIN_END();
}
