//
//  StepVolumeTests.cpp
//  foo_jl_playback_controls_ext
//
//  What the volume control shows (Core/StepVolume.h): the dB slider when
//  custom volume is off, "-" value "+" when it is on, the buttons at the ends
//  of the device's range and a device with no usable range. Then the
//  stepper's width against the slider widths it replaces.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#include "../src/Core/ShellHostParams.h"
#include "../src/Core/StepVolume.h"
#include "TestHarness.h"

using namespace playback_controls_volume;

namespace {

// PlaybackControlsView.mm's volume widths, copied as literals.
constexpr double kClassicVolumeWidth = 100;
constexpr double kClassicCompactVolumeWidth = 60;

void testSlider() {
    g_context = "custom volume off";
    VolumeDisplay d = displayFor(false, -12.5f, 40, 0, 100);
    CHECK(!d.stepped, "the slider");
    CHECK_FLOAT_EQ(d.db, -12.5, "the dB volume");
    CHECK_FLOAT_EQ(displayFor(false, -100.0f, 0, 0, 0).db, -100.0, "muted");
    CHECK_FLOAT_EQ(displayFor(false, 0.0f, 0, 0, 0).db, 0.0, "full volume");
}

void testStepper() {
    g_context = "custom volume on";
    VolumeDisplay d = displayFor(true, 0.0f, 40, 0, 100);
    CHECK(d.stepped, "the stepper");
    CHECK_EQ(d.value, 40, "the device's value");
    CHECK(d.canStepDown && d.canStepUp, "both buttons inside the range");

    d = displayFor(true, -30.0f, 0, 0, 100);
    CHECK(!d.canStepDown, "- off at the minimum");
    CHECK(d.canStepUp, "+ on at the minimum");

    d = displayFor(true, 0.0f, 100, 0, 100);
    CHECK(d.canStepDown, "- on at the maximum");
    CHECK(!d.canStepUp, "+ off at the maximum");

    d = displayFor(true, 0.0f, -40, -80, 0);
    CHECK_EQ(d.value, -40, "negative units");
    CHECK(d.canStepDown && d.canStepUp, "both buttons inside a negative range");

    g_context = "custom volume on: odd ranges";
    d = displayFor(true, 0.0f, 5, 0, 0);
    CHECK(d.canStepDown && d.canStepUp, "no range: both buttons on");
    d = displayFor(true, 0.0f, 5, 10, 3);
    CHECK(d.canStepDown && d.canStepUp, "min above max: both buttons on");
    d = displayFor(true, 0.0f, 120, 0, 100);
    CHECK(d.canStepDown && !d.canStepUp, "above the maximum: down only");
    d = displayFor(true, 0.0f, -5, 0, 100);
    CHECK(!d.canStepDown && d.canStepUp, "below the minimum: up only");
}

void testWidth() {
    g_context = "stepper width";
    CHECK_FLOAT_EQ(stepper::kMinWidth, 60.0, "16 + 2 + 24 + 2 + 16");
    CHECK(stepper::kMinWidth <= playback_controls_host::stacked::kVolumeWidth,
          "fits the stacked layout's 80 pt volume");
    CHECK(stepper::kMinWidth <= kClassicVolumeWidth, "fits the classic 100 pt volume");
    CHECK(stepper::kMinWidth <= kClassicCompactVolumeWidth, "fits the compact 60 pt volume");
    CHECK(stepper::kButtonHeight <= playback_controls_host::stacked::kVolumeHeight,
          "the buttons fit the volume's height");
}

}  // namespace

int main() {
    testSlider();
    testStepper();
    testWidth();
    TEST_MAIN_END();
}
