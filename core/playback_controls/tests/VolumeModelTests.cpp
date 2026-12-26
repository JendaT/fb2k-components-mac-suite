#include "common/tests/Check.h"
#include "playback_controls/VolumeModel.h"
#include <cmath>
#include <limits>

using namespace jl::playback_controls;

TEST(sliderAndDb) {
    struct { float db; double slider; } const rows[] = {{-120, 0}, {-100, 0}, {-60, 10}, {-36.124f, 25}, {-18.062f, 50}, {-7.496f, 75}, {0, 100}, {3, 100}};
    for (const auto& r : rows) CHECK(std::abs(VolumeModel::sliderFromDb(r.db) - r.slider) < 0.001);
    CHECK_EQ(VolumeModel::sliderFromDb(std::numeric_limits<float>::quiet_NaN()), 0.0);
    struct { double slider; float db; } const back[] = {{-1, -100}, {0, -100}, {0.001, -100}, {2, -100}, {10, -60}, {25, -36.124f}, {50, -18.062f}, {100, 0}, {101, 0}};
    for (const auto& r : back) CHECK(std::abs(VolumeModel::dbFromSlider(r.slider) - r.db) < 0.001f);
    for (double at = 3; at < 100; at += 0.5) CHECK(std::abs(VolumeModel::sliderFromDb(VolumeModel::dbFromSlider(at)) - at) < 0.001);
}

TEST(belowTheSlider) {
    VolumeModel m;
    m.setDb(-75);                                              // below the wheel's least one: near the end, and it stays
    CHECK(m.slider() > 5 && m.slider() < 6);
    CHECK_EQ(m.display().db, -75.0f);
    CHECK(!m.muted());
    CHECK_EQ(m.tooltip(), "-75.0 dB");
}

TEST(stepsOfTheWheel) {
    struct { float db; int direction; float step, to; } const rows[] = {
        {-30, 1, 1, -29}, {-30, -1, 1, -31}, {-30, 1, 2.5f, -27.5f}, {-0.5f, 1, 1, 0}, {0, 1, 1, 0},
        {-59, -1, 1, -60}, {-60, -1, 1, -100}, {-59.5f, -1, 1, -100}, {-100, -1, 1, -100}, {-100, 1, 1, -60}, {-75, 1, 1, -60}, {-60, 1, 1, -59}};
    for (const auto& r : rows) CHECK_EQ(VolumeModel::stepped(r.db, r.direction, r.step), r.to);
}

TEST(theWheel) {
    WheelSteps wheel;
    CHECK_EQ(wheel.take({.dy = 0.1}, 10), 1);
    CHECK_EQ(wheel.take({.dy = 5}, 10.049), 0);                // too soon
    CHECK_EQ(wheel.take({.dy = -5}, 10.051), -1);
    CHECK_EQ(wheel.take({.dy = 5, .momentum = true}, 11), 0);
    CHECK_EQ(wheel.take({.dx = 5, .dy = 3}, 12), 0);           // sideways
    CHECK_EQ(wheel.take({}, 13), 0);

    WheelSteps fingers;
    const auto move = [&](double dy, double now) { return fingers.take({.dy = dy, .precise = true}, now); };
    CHECK_EQ(move(6, 1), 0);
    CHECK_EQ(move(6, 1.01), 1);
    CHECK_EQ(move(9, 1.02), 0);
    CHECK_EQ(move(-9, 1.1), 0);                                // the other way: it begins anew
    CHECK_EQ(move(-1, 1.2), -1);
    CHECK_EQ(move(500, 1.21), 0);                              // a fast one makes no steps for later
    CHECK_EQ(move(1, 1.3), 1);
    CHECK_EQ(move(1, 1.4), 0);
    CHECK_EQ(move(9, 1.5), 1);
    int steps = 0;
    for (int i = 0; i < 100; i++) steps += move(50, 2 + i * 0.01);
    CHECK(steps >= 16 && steps <= 20);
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

namespace {
// A model whose player reports each volume, also those that the model sends.
struct Playing {
    std::shared_ptr<jl::SettingsStore> store = jl::makeMemorySettings();
    VolumeMemory memory{store};
    VolumeModel m;
    float reported(float db) { m.setDb(db); memory.heard(db); return db; }
    float toggleMute() { return reported(m.toggleMute(memory)); }
};
}

TEST(muteAndBack) {
    Playing p;
    p.reported(-12.5f);
    CHECK_EQ(p.toggleMute(), -100.0f);
    CHECK(p.m.muted());
    CHECK_EQ(p.m.muteLabel(), std::string("Unmute"));
    CHECK_EQ(p.m.slider(), 0.0);
    CHECK_EQ(p.toggleMute(), -12.5f);
    CHECK(!p.m.muted());
    CHECK_EQ(p.m.muteLabel(), std::string("Mute"));
    CHECK_EQ(p.m.slider(), VolumeModel::sliderFromDb(-12.5f));

    p.toggleMute();
    p.reported(-30);                                           // the player says otherwise: no longer muted
    CHECK(!p.m.muted());
    CHECK_EQ(p.toggleMute(), -100.0f);
    CHECK_EQ(p.toggleMute(), -30.0f);

    p.toggleMute();
    const float dragged = VolumeModel::dbFromSlider(75);
    CHECK_EQ(p.reported(p.m.drag(75)), dragged);               // so does a drag
    CHECK_EQ(p.toggleMute(), -100.0f);
    CHECK_EQ(p.toggleMute(), dragged);
}

TEST(unmuteReturnsToTheLastAudible) {
    Playing silentAtStart;
    silentAtStart.reported(-100);
    CHECK_EQ(silentAtStart.toggleMute(), VolumeMemory::kQuietDb);

    Playing dragged;
    dragged.reported(-40);
    dragged.memory.dragBegan();
    for (const double slider : {40.0, 12.0, 0.0}) dragged.reported(dragged.m.drag(slider));
    dragged.m.endDrag(dragged.memory);
    CHECK_EQ(dragged.toggleMute(), -40.0f);

    Playing older;
    older.reported(-10);
    older.toggleMute();
    older.toggleMute();
    older.reported(-60);
    older.reported(-100);                                      // muted elsewhere
    CHECK_EQ(older.toggleMute(), -60.0f);

    Playing before;
    before.reported(-35);
    before.toggleMute();                                       // saves it
    VolumeMemory next(before.store);
    VolumeModel m;
    m.setDb(-100);
    CHECK_EQ(m.toggleMute(next), -35.0f);
}

TEST(aDragThatEndsInSteps) {
    Playing p;
    p.reported(-40);
    p.memory.dragBegan();
    p.m.drag(90);
    p.m.setSteps(40, true, true);
    p.m.endDrag(p.memory);
    CHECK_EQ(p.memory.audible(), -40.0f);
    p.memory.heard(-30);                                       // and it hears again
    CHECK_EQ(p.memory.audible(), -30.0f);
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

TEST(speakerOfADevice) {
    VolumeModel m;
    m.setDb(-100);
    m.setSteps(40, true, true);
    CHECK_EQ(m.speaker(), Speaker::TwoWaves);                  // the old dB don't count
    m.setSteps(40, true, true, true);
    CHECK_EQ(m.speaker(), Speaker::Muted);
    CHECK_EQ(m.muteLabel(), std::string("Unmute"));
    m.setSteps(40, true, true, false);
    CHECK_EQ(m.speaker(), Speaker::TwoWaves);
    CHECK_EQ(m.muteLabel(), std::string("Mute"));
}
