//
//  StepVolumeTests.cpp
//
//  What the volume control shows (StepVolume.h): the dB slider when
//  custom volume is off, "-" value "+" when it is on, the buttons at the ends
//  of the device's range and a device with no usable range. Then the
//  stepper's width against the slider widths it replaces.
//

#include "common/tests/Check.h"
#include "playback_controls/StepVolume.h"

using namespace jl::playback_controls;

namespace {
// The classic view's volume widths, full and compact, copied as literals.
constexpr double kClassicVolumeWidth = 100;
constexpr double kClassicCompactVolumeWidth = 60;
}

TEST(customVolumeOff) {
    VolumeDisplay d = displayFor(false, -12.5f, 40, 0, 100);
    CHECK(!d.stepped);
    CHECK_EQ(d.db, -12.5f);
    CHECK_EQ(displayFor(false, -100.0f, 0, 0, 0).db, -100.0f);
    CHECK_EQ(displayFor(false, 0.0f, 0, 0, 0).db, 0.0f);
}

TEST(customVolumeOn) {
    VolumeDisplay d = displayFor(true, 0.0f, 40, 0, 100);
    CHECK(d.stepped);
    CHECK_EQ(d.value, 40);
    CHECK(d.canStepDown && d.canStepUp);

    d = displayFor(true, -30.0f, 0, 0, 100);          // at the minimum
    CHECK(!d.canStepDown);
    CHECK(d.canStepUp);

    d = displayFor(true, 0.0f, 100, 0, 100);          // at the maximum
    CHECK(d.canStepDown);
    CHECK(!d.canStepUp);

    d = displayFor(true, 0.0f, -40, -80, 0);          // negative units
    CHECK_EQ(d.value, -40);
    CHECK(d.canStepDown && d.canStepUp);
}

TEST(oddRanges) {
    VolumeDisplay d = displayFor(true, 0.0f, 5, 0, 0);   // no range: both buttons on
    CHECK(d.canStepDown && d.canStepUp);
    d = displayFor(true, 0.0f, 5, 10, 3);             // the minimum above the maximum: both on
    CHECK(d.canStepDown && d.canStepUp);
    d = displayFor(true, 0.0f, 120, 0, 100);          // above the maximum: down only
    CHECK(d.canStepDown && !d.canStepUp);
    d = displayFor(true, 0.0f, -5, 0, 100);           // below the minimum: up only
    CHECK(!d.canStepDown && d.canStepUp);
}

TEST(stepperWidth) {
    CHECK_EQ(stepper::kMinWidth, 60.0);               // 16 + 2 + 24 + 2 + 16
    CHECK(stepper::kMinWidth <= kClassicVolumeWidth);
    CHECK(stepper::kMinWidth <= kClassicCompactVolumeWidth);
}
