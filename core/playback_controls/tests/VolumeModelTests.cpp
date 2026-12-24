#include "common/tests/Check.h"
#include "playback_controls/VolumeModel.h"
#include <limits>

using namespace jl::playback_controls;

TEST(sliderAndDb) {
    struct { float db; double slider; } const rows[] = {{-120, 0}, {-100, 0}, {-75, 25}, {-0.5f, 99.5}, {0, 100}, {3, 100}};
    for (const auto& r : rows) CHECK_EQ(VolumeModel::sliderFromDb(r.db), r.slider);
    struct { double slider; float db; } const back[] = {{-1, -100}, {0, -100}, {25, -75}, {99.5, -0.5f}, {100, 0}, {101, 0}};
    for (const auto& r : back) CHECK_EQ(VolumeModel::dbFromSlider(r.slider), r.db);
    // The player takes a float.
    CHECK_EQ(VolumeModel::dbFromSlider(25.3), -74.7f);
}

TEST(speaker) {
    struct { float db; Speaker speaker; } const rows[] = {
        {-120, Speaker::Muted}, {-100, Speaker::Muted}, {-99.99f, Speaker::NoWaves}, {-50.01f, Speaker::NoWaves},
        {-50, Speaker::OneWave}, {-20.01f, Speaker::OneWave}, {-20, Speaker::TwoWaves}, {-5.01f, Speaker::TwoWaves},
        {-5, Speaker::ThreeWaves}, {0, Speaker::ThreeWaves}, {std::numeric_limits<float>::quiet_NaN(), Speaker::ThreeWaves},
    };
    for (const auto& r : rows) {
        VolumeModel m;
        m.setDb(r.db);
        CHECK_EQ(m.speaker(), r.speaker);
    }
}

TEST(tooltip) {
    VolumeModel m;
    CHECK_EQ(m.tooltip(), "0.0 dB");
    struct { float db; const char* text; } const rows[] = {
        {-12.5f, "-12.5 dB"}, {-0.04f, "-0.0 dB"}, {-0.05f, "-0.1 dB"}, {-99.99f, "-100.0 dB"}, {3, "3.0 dB"}, {-100, "Muted"}};
    for (const auto& r : rows) {
        m.setDb(r.db);
        CHECK_EQ(m.tooltip(), r.text);
    }
}

TEST(muteAndBack) {
    VolumeModel m;
    m.setDb(-12.5f);
    CHECK_EQ(m.toggleMute(), -100.0f);
    CHECK(m.muted());
    CHECK_EQ(m.slider(), 0.0);
    CHECK_EQ(m.toggleMute(), -12.5f);
    CHECK(!m.muted());
    CHECK_EQ(m.slider(), 87.5);

    m.toggleMute();
    m.setDb(-30);                                              // the player says otherwise: no longer muted
    CHECK(!m.muted());
    CHECK_EQ(m.toggleMute(), -100.0f);
    CHECK_EQ(m.toggleMute(), -30.0f);

    m.toggleMute();
    CHECK_EQ(m.drag(60), -40.0f);                              // so does a drag
    CHECK_EQ(m.toggleMute(), -100.0f);
}

// Defect 1: only this button remembers a volume, so unmuting what was silenced another way can be far too loud.
TEST(unmuteJumpsToFullVolume) {
    VolumeModel silentAtStart;
    silentAtStart.setDb(-100);
    CHECK_EQ(silentAtStart.toggleMute(), 0.0f);

    VolumeModel dragged;
    dragged.setDb(-40);
    CHECK_EQ(dragged.drag(0), -100.0f);
    CHECK_EQ(dragged.toggleMute(), 0.0f);

    VolumeModel older;
    older.setDb(-10);
    older.toggleMute();
    older.toggleMute();
    older.setDb(-60);
    older.setDb(-100);                                         // muted elsewhere
    CHECK_EQ(older.toggleMute(), -10.0f);                      // not -60
}

TEST(steps) {
    VolumeModel m;
    m.setDb(-7);
    CHECK(!m.display().stepped);
    m.setSteps(40, true, false);
    CHECK(m.display().stepped);
    CHECK_EQ(m.display().value, 40);
    CHECK(m.display().canStepDown && !m.display().canStepUp);
    CHECK_EQ(m.display().db, -7.0f);
    m.setDb(-8);
    CHECK(!m.display().stepped);
}
