//
//  StepVolumeTests.cpp
//
//  What the volume control shows (StepVolume.h): the dB slider when
//  custom volume is off, "-" value "+" when it is on, the buttons at the ends
//  of the device's range and a device with no usable range. Then the
//  stepper's size against the sliders it replaces.
//

#include "common/tests/Check.h"
#include "playback_controls/ArrangementLayout.h"
#include "playback_controls/BuiltIns.h"
#include "playback_controls/StepVolume.h"

using namespace jl::playback_controls;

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
    int sliders = 0;
    for (const Arrangement& a : builtIns()) {
        eachItem(a, [&](const Item& i) {
            if (i.type != ItemType::Volume) return;
            sliders++;
            CHECK(stepper::kMinWidth <= i.width);
            CHECK(stepper::kButtonHeight <= measureOf(i).height);
        });
    }
    CHECK_EQ(sliders, 6);
}

TEST(muteBesideTheSteps) {
    const VolumeDisplay on = displayFor(true, 0.0f, 40, 0, 100, false), muted = displayFor(true, 0.0f, 40, 0, 100, true);
    CHECK(on.deviceMuted == std::optional(false) && muted.deviceMuted == std::optional(true));
    CHECK(stepper::showsMute(on, 84) && stepper::showsMute(muted, 84));
    CHECK(!stepper::showsMute(on, 83) && !stepper::showsMute(muted, 83));
    CHECK(!stepper::showsMute(displayFor(true, 0.0f, 40, 0, 100), 200));   // the device can't tell
    CHECK(!displayFor(false, 0.0f, 40, 0, 100, true).deviceMuted);
}
