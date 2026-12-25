#include "common/tests/Check.h"
#include "playback_controls/ControlsSettings.h"

using namespace jl;
using namespace jl::playback_controls;

TEST(defaults) {
    const std::shared_ptr<SettingsStore> store = makeMemorySettings();
    const ControlsSettings s(store);
    CHECK_EQ(s.topRowFormat(), "%artist% - %title%");
    CHECK_EQ(s.bottomRowFormat(), "%playback_time% / %length%");
    CHECK_EQ(s.buttonOrder(), "[0,1,2,3,4,5]");
    CHECK_EQ(s.displayMode(), DisplayMode::Full);
    CHECK_EQ(s.volumeOrientation(), VolumeOrientation::Horizontal);
    CHECK(s.showsVolume());
    CHECK(s.showsTrackInfo());
    CHECK(store->keys("foo_playback_controls.").empty());
}

// The names and types are in the profiles of users.
TEST(storedKeys) {
    const std::pair<std::optional<std::string>, std::string> panels[] = {
        {std::nullopt, "foo_playback_controls."}, {"top bar", "foo_playback_controls.top bar."}, {"", "foo_playback_controls.."}};
    for (const auto& [instance, prefix] : panels) {
        const std::shared_ptr<SettingsStore> store = makeMemorySettings();
        ControlsSettings s(store, instance);
        s.setTopRowFormat("%title%");
        s.setBottomRowFormat("");
        s.setButtonOrder("[2]");
        s.setDisplayMode(DisplayMode::Compact);
        s.setVolumeOrientation(VolumeOrientation::Vertical);
        s.setShowsVolume(false);
        s.setShowsTrackInfo(false);
        CHECK_EQ(store->keys("foo_playback_controls.").size(), 7u);
        CHECK_EQ(store->getString(prefix + "top_row_format", "-"), "%title%");
        CHECK_EQ(store->getString(prefix + "bottom_row_format", "-"), "");
        CHECK_EQ(store->getString(prefix + "button_order", "-"), "[2]");
        CHECK_EQ(store->getInt(prefix + "display_mode", 7), 1);
        CHECK_EQ(store->getInt(prefix + "volume_orientation", 7), 1);
        CHECK_EQ(store->getInt(prefix + "show_volume", 7), 0);
        CHECK_EQ(store->getInt(prefix + "show_track_info", 7), 0);

        const ControlsSettings again(store, instance);
        CHECK_EQ(again.topRowFormat(), "%title%");
        CHECK_EQ(again.bottomRowFormat(), "");
        CHECK_EQ(again.buttonOrder(), "[2]");
        CHECK_EQ(again.displayMode(), DisplayMode::Compact);
        CHECK_EQ(again.volumeOrientation(), VolumeOrientation::Vertical);
        CHECK(!again.showsVolume());
        CHECK(!again.showsTrackInfo());
    }
}

TEST(otherNumbersAsDisplayMode) {
    const std::shared_ptr<SettingsStore> store = makeMemorySettings();
    const ControlsSettings s(store);
    struct { std::int64_t stored, read; } const rows[] = {{2, 2}, {-1, 4294967295}, {4294967296, 0}, {4294967297, 1}};
    for (const auto& r : rows) {
        store->setInt("foo_playback_controls.display_mode", r.stored);
        CHECK_EQ(static_cast<std::int64_t>(s.displayMode()), r.read);
    }
}
