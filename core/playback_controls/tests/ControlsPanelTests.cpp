#include "common/tests/Check.h"
#include "playback_controls/tests/ControlsFakes.h"

using namespace jl;
using namespace jl::playback_controls;
using namespace jl::playback_controls::fakes;

namespace {
const std::string kPrefix = "foo_playback_controls.";
}

TEST(classicPanelOpens) {
    Setup s;
    s.store->setString(kPrefix + "button_order", "[3,2,1,5]");
    auto panel = s.panel();
    CHECK_EQ(s.take(), "formats %artist% - %title%|%playback_time% / %length%;");
    CHECK_EQ(panel->layout(), Layout::Classic);
    panel->open();
    CHECK_EQ(s.take(), "");
    CHECK(!panel->order()->compact());
    CHECK((panel->order()->shown() == std::vector{Button::Next, Button::PlayPause, Button::Stop, Button::TrackInfo}));
    panel->shown();
    CHECK_EQ(s.take(), "pause 0 dim;db 0;track Not Playing|;");

    s.store->setInt(kPrefix + "display_mode", 1);
    s.store->setString(kPrefix + "button_order", "broken");
    panel = s.panel();
    panel->open();
    CHECK(panel->order()->compact());
    CHECK_EQ(panel->order()->json(), "[0,1,2,3,4,5]");
}

TEST(settingsOfOneInstance) {
    Setup s;
    s.store->setString(kPrefix + "a.top_row_format", "%title%");
    s.store->setInt(kPrefix + "a.display_mode", 1);
    const auto panel = s.panel({{"instance_id", "a"}});
    CHECK_EQ(s.take(), "formats %title%|%playback_time% / %length%;");
    panel->open();
    CHECK(panel->order()->compact());
    panel->saveOrder();
    CHECK_EQ(s.store->getString(kPrefix + "a.button_order", "-"), "[0,1,2,3,4,5]");
    CHECK_EQ(s.store->getString(kPrefix + "button_order", "-"), "-");
}

TEST(stackedPanelHasNoOrder) {
    Setup s;
    const auto panel = s.panel(kBar);
    s.take();
    CHECK_EQ(panel->layout(), Layout::Stacked);
    panel->open();
    CHECK_EQ(s.take(), "'JL Shell: stacked layout';");
    CHECK(!panel->order());
    panel->toggleEditing();
    panel->saveOrder();
    CHECK_EQ(s.take(), "");
    CHECK(s.store->keys(kPrefix).empty());
}

TEST(whatPlays) {
    Setup s;
    const auto panel = s.panel(kBar);
    panel->open();
    s.take();
    s.player->stateNow = Player::State{true, false};
    s.player->trackNow = Player::Track{true, "Artist - Title", "0:01 / 3:00", 1, 180};
    panel->shown();
    CHECK_EQ(s.take(), "pause 1;db 0;track Artist - Title|0:01 / 3:00;");
    s.player->stateNow = Player::State{true, true};
    panel->playbackChanged();
    CHECK_EQ(s.take(), "pause 0;db 0;");
    s.player->trackNow = Player::Track{true, std::nullopt, "0:02 / 3:00", 2, std::nullopt};
    panel->trackChanged();
    CHECK_EQ(s.take(), "track Artist - Title|0:02 / 3:00;");   // a row without a format stays
    s.player->trackNow = Player::Track{};
    panel->trackChanged();
    CHECK_EQ(s.take(), "track Not Playing|;");
}

TEST(twoPanelsShowTheSame) {
    Setup s;
    const auto first = s.panel(kBar);
    FakePlayer* const firstPlayer = s.player;
    const auto second = s.panel();
    second->open();
    first->shown();
    second->shown();
    s.take();
    firstPlayer->trackNow = s.player->trackNow = Player::Track{true, "A", "0:01", 1, 180};
    s.updates.moved();
    s.executor->runMain();
    CHECK_EQ(s.take(), "track A|0:01;track A|0:01;");
}

TEST(refreshDoesNotFollow) {
    Setup s;
    const auto panel = s.panel(kBar);
    s.take();
    panel->refresh();
    CHECK_EQ(s.take(), "pause 0 dim;db 0;track Not Playing|;");
    s.updates.moved();
    s.executor->runMain();
    CHECK_EQ(s.take(), "");
}

TEST(theNextTrackOpens) {
    Setup s;
    const auto panel = s.panel(kBar);
    const auto plays = [&](const char* title) {
        s.player->stateNow = Player::State{title != nullptr, false};
        s.player->trackNow = title ? Player::Track{true, title, "0:00", 0, 180} : Player::Track{};
    };
    plays("A");
    panel->shown();
    s.take();

    plays(nullptr);
    s.updates.stopped(true);
    s.updates.starting();
    s.executor->runMain();
    CHECK_EQ(s.take(), "");
    s.updates.moved();                                         // whatever reports: the old text stays
    s.executor->runMain();
    CHECK_EQ(s.take(), "track A|0:00;");
    plays("B");
    s.updates.trackStarted();
    s.executor->runMain();
    CHECK_EQ(s.take(), "pause 1;db 0;track B|0:00;");

    plays(nullptr);
    s.updates.stopped(true);
    s.updates.starting();
    s.executor->advance(Millis(400));
    CHECK_EQ(s.take(), "pause 1;db 0;track Opening...|;");
    const auto late = s.panel(kBar);                           // one shown meanwhile says so too
    s.take();
    late->shown();
    CHECK_EQ(s.take(), "pause 1;db 0;track Opening...|;");
    late->hidden();
    s.executor->advance(PlayerUpdates::kOpeningLimit);
    CHECK_EQ(s.take(), "pause 0 dim;db 0;track Not Playing|;");
}

// The limit passed, and foobar2000 says that it plays but has no text.
TEST(openingWithoutText) {
    Setup s;
    const auto panel = s.panel(kBar);
    panel->shown();
    s.player->stateNow = Player::State{true, false};
    s.player->trackNow = Player::Track{.playing = true};
    s.updates.starting();
    s.executor->advance(Millis(400));
    s.take();
    s.executor->advance(PlayerUpdates::kOpeningLimit);
    CHECK_EQ(s.take(), "pause 1;db 0;track Not Playing|;");
}

TEST(aPlayerThatFails) {
    Setup s;
    const auto panel = s.panel(kBar);
    s.take();
    s.player->stateNow.reset();
    s.player->trackNow.reset();
    panel->shown();
    CHECK_EQ(s.take(), "");                                    // nor is the volume asked for
    s.player->stateNow = Player::State{};
    s.player->volumeNow.reset();
    panel->shown();
    CHECK_EQ(s.take(), "pause 0 dim;");
}

// What the view throws ends there, on the console, and the panel goes on.
TEST(aViewThatFails) {
    Setup s;
    const auto panel = s.panel(kBar);
    s.take();
    s.display.fail = [] { throw 5; };
    panel->shown();
    CHECK_EQ(s.take(), "failed to update playback state;failed to update track info;");   // the volume isn't shown then
    s.player->volumeNow = Player::Volume{true, std::nullopt, 40, 0, 100};
    panel->volumeChanged();
    CHECK_EQ(s.take(), "failed to read the volume;");
    s.display.fail = nullptr;
    panel->volumeChanged();
    CHECK_EQ(s.take(), "steps 40-+;'Output device volume: steps, 40 (0 to 100)';");       // only now the line
    panel->shown();
    CHECK_EQ(s.take(), "pause 0 dim;steps 40-+;track Not Playing|;");
}

TEST(volume) {
    Setup s;
    const auto panel = s.panel(kBar);
    s.take();
    s.player->volumeNow->db = -20;
    panel->volumeChanged();
    CHECK_EQ(s.take(), "db -20;");
    panel->setVolume(-30);
    CHECK_EQ(s.take(), "set -30;");

    // The output has a volume of its own now, but the slider still showed.
    s.player->takesDb = false;
    s.player->volumeNow = Player::Volume{true, std::nullopt, 40, 0, 100};
    panel->setVolume(-10);
    CHECK_EQ(s.take(), "set -10;steps 40-+;'Output device volume: steps, 40 (0 to 100)';");
    s.player->volumeNow->value = 100;
    panel->stepVolume(1);
    CHECK_EQ(s.take(), "step 1;steps 100-;");
    s.player->volumeNow.reset();
    panel->stepVolume(-1);
    CHECK_EQ(s.take(), "step -1;");
    s.player->volumeNow = Player::Volume{.db = 0.0f};
    panel->volumeChanged();
    CHECK_EQ(s.take(), "db 0;'Volume: dB slider';");
}

TEST(whatTheMemoryHears) {
    Setup s;
    const auto panel = s.panel(kBar);
    const auto told = [&](Player::Volume v) { s.player->volumeNow = v; panel->volumeChanged(); return s.memory.audible(); };
    CHECK_EQ(told({.db = -30.0f}), -30.0f);
    CHECK_EQ(told({true, std::nullopt, 40, 0, 100}), -30.0f);  // steps of a device
    CHECK_EQ(told({.db = -25.0f}), -25.0f);
    CHECK_EQ(told({.db = -100.0f}), -25.0f);
}

TEST(muteOfTheDevice) {
    Setup s;
    const auto panel = s.panel(kBar);
    s.player->volumeNow = Player::Volume{true, std::nullopt, 40, 0, 100, false};
    panel->volumeChanged();
    s.take();
    s.player->volumeNow->muted = true;
    panel->toggleDeviceMute();
    CHECK_EQ(s.take(), "mute device;steps 40-+ muted;");
}

TEST(editing) {
    Setup s;
    const auto panel = s.panel();
    panel->open();
    s.take();
    const auto title = [&] { return panel->menu().at(0).title; };
    CHECK_EQ(title(), "Edit Layout");
    panel->choose(MenuToggleEditing);
    CHECK_EQ(s.take(), "edit;");
    CHECK_EQ(title(), "Done Editing");
    CHECK(s.store->keys(kPrefix).empty());
    panel->order()->move(0, 6);
    panel->saveOrder();
    CHECK_EQ(s.store->getString(kPrefix + "button_order", "-"), "[1,2,3,4,5,0]");
    s.store->setString(kPrefix + "button_order", "-");
    panel->toggleEditing();
    CHECK_EQ(s.take(), "done;");
    CHECK_EQ(s.store->getString(kPrefix + "button_order", "-"), "[1,2,3,4,5,0]");
}

TEST(displayModeFromTheMenu) {
    Setup s;
    const auto panel = s.panel();
    panel->open();
    const auto checked = [&] { const auto modes = panel->menu().at(2).children; return std::pair(modes.at(0).checked, modes.at(1).checked); };
    CHECK(checked() == std::pair(true, false));
    panel->choose(MenuCompact);
    CHECK_EQ(s.store->getInt(kPrefix + "display_mode", 7), 1);
    CHECK(checked() == std::pair(false, true));
    CHECK(!panel->order()->compact());                         // not before the panel is made again
    panel->choose(MenuFull);
    CHECK_EQ(s.store->getInt(kPrefix + "display_mode", 7), 0);
    panel->choose(99);
    s.store->setInt(kPrefix + "display_mode", 2);
    CHECK(checked() == std::pair(false, false));
}

TEST(followsThePlayerWhileShown) {
    Setup s;
    auto panel = s.panel(kBar);
    s.take();
    const auto told = [&] { s.updates.volumeChanged(); s.executor->runMain(); return s.take(); };
    CHECK_EQ(told(), "");
    panel->shown();
    s.take();
    CHECK_EQ(told(), "db 0;");
    panel->hidden();
    CHECK_EQ(told(), "");
    panel->shown();
    s.take();
    panel.reset();
    CHECK_EQ(told(), "");
}
