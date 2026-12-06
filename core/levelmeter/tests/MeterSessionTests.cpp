//
//  MeterSessionTests.cpp
//  core/levelmeter
//

#include "levelmeter/LevelMeterConfig.h"
#include "levelmeter/MeterSession.h"
#include "levelmeter/tests/RecordingStore.h"
#include "common/tests/Check.h"
#include <cmath>
#include <vector>

using namespace jl;
using namespace jl::levelmeter;

namespace {

constexpr double kFrame = 1.0 / 60;
constexpr double kRate = 48000;

std::vector<float> tone(float level, double seconds = kFrame) {
    std::vector<float> lr((std::size_t)std::lround(seconds * kRate) * 2);
    for (std::size_t i = 0; i < lr.size() / 2; ++i)
        lr[2 * i] = lr[2 * i + 1] = level * (float)std::sin(2 * 3.14159265358979 * 1000 * (double)i / kRate);
    return lr;
}

// A session on a clock that goes on by one frame a tick.
struct Panel {
    RecordingStore store;
    MeterSession session;
    double now = 100;
    int drawn = 0;

    explicit Panel(std::map<std::string, std::int64_t> values = {}) {
        for (const auto &[key, value] : values) store.values[kConfigPrefix + key] = value;
        session.applySettings(store);
        session.start(now);
    }
    bool tick(const std::vector<float> &lr = {}, bool visible = true, int channels = 2) {
        now += kFrame;
        const bool draw = session.tick(now, lr, kRate, channels, visible);
        drawn += draw;
        return draw;
    }
    void play(int frames, bool visible = true) { for (int i = 0; i < frames; ++i) tick(tone(0.5f), visible); }
    // Ticks without sound until nothing is drawn any more; -1 if that doesn't come.
    int fall() {
        for (int i = 0; i < 6000; ++i) if (!tick()) return i;
        return -1;
    }
    const Snapshot &shown() const { return session.snapshot(); }
};

} // namespace

TEST(sound_is_measured_and_drawn_each_tick) {
    Panel p;
    for (int i = 0; i < 60; ++i) CHECK(p.tick(tone(0.5f)));
    CHECK(p.shown().active);
    CHECK_NEAR(p.shown().ch[0].peakDb, -6.02, 0.1);
    CHECK_NEAR(p.shown().ch[1].maxDb, -6.02, 0.1);
    CHECK_NEAR(p.shown().measuredSeconds, 1.0, 0.02);
}

TEST(drawing_stops_once_the_settled_picture_was_shown) {
    Panel p;
    CHECK(p.tick());                                 // the empty meter, once
    CHECK(!p.tick());
    p.play(60);
    const int ticks = p.fall();
    CHECK(ticks > 60);                               // from -6 to -60 dB at 11.8 dB/s
    CHECK(!p.shown().active);
    CHECK(p.shown().ch[0].peakDb <= -60);
    CHECK(!p.tick());
    CHECK(p.tick(tone(0.5f)));
}

// Two samples at full scale end one tick and one begins the next: three in a
// row only if the sound went on.
TEST(a_run_at_full_scale_ends_with_a_break) {
    const auto lit = [](bool continues, bool newTrack, int silentTicks) {
        Panel p({{"over_samples", 3}, {"true_peak", 0}, {"reset_peaks_on_track", 0}});
        std::vector<float> before = tone(0.5f), after = tone(0.5f);
        before[before.size() - 2] = before[before.size() - 4] = after[0] = 1.0f;
        p.tick(before);
        CHECK(!p.shown().ch[0].clip);
        if (newTrack) p.session.newTrack(p.store);
        for (int i = 0; i < silentTicks; ++i) p.tick();
        p.session.tick(p.now += kFrame, after, kRate, 2, true, continues);
        return p.shown().ch[0].clip;
    };
    CHECK(lit(true, false, 0));
    CHECK(!lit(false, false, 0));
    CHECK(!lit(true, true, 0));
    CHECK(!lit(true, false, 1));
}

TEST(a_covered_panel_measures_and_does_not_draw) {
    Panel p, q;
    p.play(120, false);
    q.play(120, true);
    CHECK_EQ(p.drawn, 0);
    CHECK_EQ(q.drawn, 120);
    CHECK_EQ(p.shown().integrated, q.shown().integrated);
    CHECK_EQ(p.shown().measuredSeconds, q.shown().measuredSeconds);
    CHECK(p.tick(tone(0.5f)));
}

TEST(settling_while_covered_is_drawn_when_it_is_uncovered) {
    Panel p;
    p.play(60);
    for (int i = 0; i < 6000; ++i) p.tick({}, false);
    CHECK_EQ(p.drawn, 60);
    CHECK(p.tick());
    CHECK(!p.tick());
}

// Known and kept: sound that comes and goes while the panel is covered, after
// it was at rest, leaves the old maxima and loudness on the screen.
TEST(readings_from_sound_heard_only_while_covered_are_not_drawn) {
    Panel p;
    CHECK(p.tick());
    CHECK(!p.tick());
    p.play(120, false);
    for (int i = 0; i < 6000; ++i) p.tick({}, false);
    CHECK_NEAR(p.shown().ch[0].maxDb, -6.02, 0.1);
    CHECK(!p.tick());
    CHECK_EQ(p.drawn, 1);
}

TEST(a_stall_lets_the_bars_fall_by_a_quarter_second_at_most) {
    const auto fallAfter = [](double seconds) {
        Panel p({ { "peak_hold_ms", 0 } });
        p.play(30);
        p.tick();                                    // the end of the tone still rings in the true peak filter
        const double before = p.shown().ch[0].peakDb;
        p.session.tick(p.now + seconds, {}, 0, 2, true);
        return before - p.shown().ch[0].peakDb;
    };
    CHECK_NEAR(fallAfter(0.1), 1.18, 1e-3);
    CHECK_NEAR(fallAfter(0.25), 2.95, 1e-3);
    CHECK_NEAR(fallAfter(10), 2.95, 1e-3);
    CHECK_NEAR(fallAfter(-5), 0, 1e-6);              // a clock that goes back
}

TEST(settings_reach_the_engine) {
    Panel p({ { "peak_hold_ms", 0 }, { "peak_fall_tenths", 600 } });
    p.play(30);
    p.tick();
    const double before = p.shown().ch[0].peakDb;
    p.session.tick(p.now + 0.1, {}, 0, 2, true);
    CHECK_NEAR(before - p.shown().ch[0].peakDb, 6.0, 1e-3);
}

TEST(start_leaves_out_the_time_before_it) {
    Panel p;
    p.play(30);
    const double before = p.shown().ch[0].peakDb;
    p.session.start(p.now + 50);
    p.session.tick(p.now + 50, {}, 0, 2, true);
    CHECK_EQ(p.shown().ch[0].peakDb, before);
}

TEST(rest_is_where_the_display_ends) {
    // To -24 dB the bars fall in less time than to -120 dB.
    Panel shallow({ { "floor_db", -24 }, { "peak_hold_ms", 0 } }), deep({ { "floor_db", -120 }, { "peak_hold_ms", 0 } });
    shallow.play(30);
    deep.play(30);
    const int a = shallow.fall(), b = deep.fall();
    CHECK(a > 0 && b > 0);
    CHECK(b > a);
    CHECK(shallow.shown().ch[0].peakDb <= -24);
    CHECK(deep.shown().ch[0].peakDb <= -120);
}

TEST(a_new_track_resets_what_the_settings_say) {
    for (int loudness : { 0, 1 }) for (int peaks : { 0, 1 }) {
        Panel p({ { "reset_loudness_on_track", loudness }, { "reset_peaks_on_track", peaks } });
        p.play(60);
        p.session.newTrack(p.store);
        CHECK_EQ(p.shown().measuredSeconds == 0, loudness == 1);
        CHECK_EQ(p.shown().ch[0].maxDb <= kFloorDb, peaks == 1);
    }
    Panel p;                                         // both by default
    p.play(60);
    p.session.newTrack(p.store);
    CHECK_EQ(p.shown().measuredSeconds, 0);
    CHECK(p.shown().ch[0].maxDb <= kFloorDb);
}

TEST(a_click_resets_the_part_it_hits) {
    Panel p;
    p.play(60);
    CHECK(!p.session.reset(HitArea::None));
    CHECK(p.shown().ch[0].maxDb > -7 && p.shown().measuredSeconds > 0);
    CHECK(p.session.reset(HitArea::Peaks));
    CHECK(p.shown().ch[0].maxDb <= kFloorDb && p.shown().measuredSeconds > 0);
    p.play(1);
    CHECK(p.session.reset(HitArea::Loudness));
    CHECK(p.shown().ch[0].maxDb > -7 && p.shown().measuredSeconds == 0);
}

TEST(mono_reaches_the_snapshot) {
    Panel p;
    p.tick(tone(0.5f), true, 1);
    CHECK_EQ(p.shown().channels, 1);
    p.tick(tone(0.5f), true, 2);
    CHECK_EQ(p.shown().channels, 2);
}

TEST(new_settings_keep_the_loudness_measurement) {
    Panel p;
    p.play(60);
    const double measured = p.shown().measuredSeconds, integrated = p.shown().integrated;
    p.store.values["foo_jl_levelmeter.bg_color_dark"] = 0;
    p.session.applySettings(p.store);
    CHECK_EQ(p.shown().measuredSeconds, measured);
    CHECK_EQ(p.shown().integrated, integrated);
}
