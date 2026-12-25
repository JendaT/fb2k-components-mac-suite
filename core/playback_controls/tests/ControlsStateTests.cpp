#include "common/tests/Check.h"
#include "playback_controls/ControlsMenu.h"
#include "playback_controls/ControlsState.h"
#include "playback_controls/PlayButton.h"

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
    s.topRow = "Artist - Title";
    s.bottomRow = "0:10 / 3:20";
    s.time = 10;
    s.headline.clear();
    s.texts["%title%"] = "Title";
    s.showOpening();
    CHECK_EQ(s.topRow, "Opening...");
    CHECK_EQ(s.headline, "Opening...");
    CHECK(s.texts.empty());
    CHECK_EQ(s.bottomRow, "");
    CHECK_EQ(s.time, 0.0);
}

TEST(rows) {
    ControlsState s;
    CHECK_EQ(s.topRow, "Not Playing");
    CHECK_EQ(s.bottomRow, "");
    s.topRow = "Artist - Title";
    s.bottomRow = "0:10 / 3:20";
    s.time = 10;
    s.length = 200;
    s.clearTrack();
    CHECK_EQ(s.topRow, "Not Playing");
    CHECK_EQ(s.bottomRow, "");
    CHECK_EQ(s.time, 0.0);
    CHECK_EQ(s.length, 0.0);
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

TEST(menu) {
    auto items = controlsMenu(false, DisplayMode::Full);
    CHECK_EQ(items.size(), std::size_t{3});
    CHECK_EQ(items[0].title, "Edit Layout");
    CHECK_EQ(items[0].id, int{MenuToggleEditing});
    CHECK(items[1].kind == MenuItem::Kind::Separator);
    CHECK(items[2].kind == MenuItem::Kind::Submenu);
    CHECK_EQ(items[2].title, "Display Mode");
    CHECK_EQ(items[2].children.size(), std::size_t{2});
    CHECK_EQ(items[2].children[0].title, "Full");
    CHECK_EQ(items[2].children[0].id, int{MenuFull});
    CHECK_EQ(items[2].children[1].title, "Compact");
    CHECK_EQ(items[2].children[1].id, int{MenuCompact});
    CHECK(items[2].children[0].checked && !items[2].children[1].checked);

    items = controlsMenu(true, DisplayMode::Compact);
    CHECK_EQ(items[0].title, "Done Editing");
    CHECK(!items[2].children[0].checked && items[2].children[1].checked);

    items = controlsMenu(false, static_cast<DisplayMode>(7));
    CHECK(!items[2].children[0].checked && !items[2].children[1].checked);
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
