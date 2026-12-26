#include "common/tests/Check.h"
#include "playback_controls/ControlsState.h"
#include "playback_controls/PlayButton.h"
#include "playback_controls/TrackInfo.h"

using namespace jl;
using namespace jl::playback_controls;

TEST(playAndPause) {
    struct { bool playing, paused, showsPause, dims; } const rows[] = {
        {false, false, false, true}, {true, false, true, false}, {true, true, false, false}, {false, true, false, true}};
    for (const auto& r : rows) {
        ControlsState s;
        s.playing = r.playing;
        s.paused = r.paused;
        CHECK_EQ(s.showsPause(), r.showsPause);
        CHECK_EQ(s.dimsTrack(), r.dims);
    }
}

TEST(opening) {
    ControlsState s;
    s.opening = true;
    CHECK(s.showsPause() && !s.dimsTrack());
    s.headline.clear();
    s.texts["%title%"] = "Title";
    s.showOpening();
    CHECK_EQ(s.headline, "Opening...");
    CHECK(s.texts.empty());
}

TEST(noTrack) {
    ControlsState s;
    CHECK_EQ(s.headline, "Not Playing");
    s.headline.clear();
    s.texts["%title%"] = "Title";
    s.clearTrack();
    CHECK_EQ(s.headline, "Not Playing");
    CHECK(s.texts.empty());
}

TEST(volumeModeLine) {
    const VolumeDisplay slider = displayFor(false, -3, 0, 0, 0), steps = displayFor(true, 0, 40, -5, 100);
    VolumeModeLog log;
    CHECK(!log.line(slider, 0, 0));
    CHECK(!log.line(slider, 0, 0));
    CHECK_EQ(log.line(steps, -5, 100).value_or("nothing"), "Output device volume: steps, 40 (-5 to 100)");
    CHECK(!log.line(steps, -5, 100));
    CHECK_EQ(log.line(slider, 0, 0).value_or("nothing"), "Volume: dB slider");
    CHECK(!log.line(slider, 0, 0));

    VolumeModeLog stepsFirst;
    CHECK_EQ(stepsFirst.line(steps, 0, 50).value_or("nothing"), "Output device volume: steps, 40 (0 to 50)");
}

TEST(playButton) {
    CHECK(play_button::circle({0, 0, 32, 32}, 32) == Rect{0, 0, 32, 32});
    CHECK(play_button::circle({0, 0, 40, 32}, 32) == Rect{4, 0, 32, 32});
    CHECK(play_button::circle({0, 0, 20, 32}, 32) == Rect{0, 6, 20, 20});
    CHECK(play_button::circle({0, 0, 0, 0}, 32) == Rect{0, 0, 0, 0});
    CHECK(play_button::icon({0, 0, 32, 32}, {13, 14}, true) == Rect{10, 9, 13, 14});    // 9.5 goes up
    CHECK(play_button::icon({0, 0, 32, 32}, {13, 14}, false) == Rect{11, 9, 13, 14});
    CHECK_EQ(play_button::alpha(true, false), 1.0);
    CHECK_EQ(play_button::alpha(true, true), 0.7);
    CHECK_EQ(play_button::alpha(false, true), 0.35);
}

// Plain numbers and texts, so that a change of one is seen here.
TEST(looks) {
    using std::string;
    CHECK(track_info::topFont(false) == (Font{FontRole::Body, 13, 500}));
    CHECK(track_info::topFont(true) == (Font{FontRole::Body, 13, 600}));
    CHECK(track_info::bottomFont() == (Font{FontRole::Body, 10, 400}));
    CHECK(track_info::timeFont() == (Font{.role = FontRole::Body, .size = 11, .weight = 400, .fixedDigits = true}));
    CHECK_EQ(track_info::kInset, 4.0);
    CHECK_EQ(track_info::kSingleInset, 2.0);
    CHECK_EQ(track_info::kHoverRadius, 4.0);
    CHECK_EQ(track_info::kHoverGrey, 0.5);
    CHECK_EQ(track_info::hoverAlpha(false), 0.1);
    CHECK_EQ(track_info::hoverAlpha(true), 0.06);
    CHECK_EQ(track_info::kPressedAlpha, 0.7);

    CHECK_EQ(play_button::kIconSize, 13.0);
    CHECK_EQ(string(play_button::label(false)), "Play");
    CHECK_EQ(string(play_button::label(true)), "Pause");

    CHECK_EQ(slider::kMuteSize, 20.0);
    CHECK_EQ(slider::kGap, 4.0);
    CHECK_EQ(stepper::kButtonWidth, 16.0);
    CHECK_EQ(stepper::kButtonHeight, 20.0);
    CHECK_EQ(stepper::kGap, 2.0);
    CHECK_EQ(stepper::kTextSize, 11.0);
    CHECK_EQ(string(stepper::kDownLabel), "Volume Down");
    CHECK_EQ(string(stepper::kUpLabel), "Volume Up");
    CHECK_EQ(string(stepper::kValueLabel), "Output device volume");
}
