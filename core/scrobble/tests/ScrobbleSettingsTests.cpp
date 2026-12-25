//
//  ScrobbleSettingsTests.cpp
//  foo_jl_scrobble_mac
//
//  Keys and defaults as the releases store them
//

#include "scrobble/ScrobbleSettings.h"

#include "common/tests/Check.h"

using namespace jl;
using namespace jl::scrobble;

TEST(keys_and_defaults) {
    const std::shared_ptr<SettingsStore> store = makeMemorySettings();
    ScrobbleSettings s(store);
    const auto flag = [&](const BoolSetting& setting, const char* name, bool fallback) {
        CHECK_EQ(s.get(setting), fallback);
        store->setInt(std::string("foo_scrobble.") + name, fallback ? 0 : 1);   // stored as a number
        CHECK_EQ(s.get(setting), !fallback);
        s.set(setting, fallback);
        CHECK_EQ(store->getInt(std::string("foo_scrobble.") + name, -1), fallback ? 1 : 0);
    };
    flag(Settings::kScrobbling, "enable_scrobbling", true);
    flag(Settings::kNowPlaying, "enable_now_playing", true);
    flag(Settings::kLibraryOnly, "submit_only_library", false);
    flag(Settings::kDynamicSources, "submit_dynamic", true);
    flag(Settings::kStatsEnabled, "widget_stats_enabled", true);
    flag(Settings::kGlassBackground, "widget_glass_bg", false);
    flag(Settings::kSlideshow, "widget_slideshow_enabled", false);
    flag(Settings::kStreakDisplay, "streak_display_enabled", true);

    const auto number = [&](const IntSetting& setting, const char* name, std::int64_t fallback) {
        CHECK_EQ(s.get(setting), fallback);
        s.set(setting, 4294967295);
        CHECK_EQ(store->getInt(std::string("foo_scrobble.") + name, -1), 4294967295);
        CHECK_EQ(s.get(setting), 4294967295);
    };
    number(Settings::kMaxAlbums, "widget_max_albums", 10);
    number(Settings::kRefreshInterval, "widget_refresh_interval", 300);
    number(Settings::kCacheDuration, "widget_cache_duration", 300);
    number(Settings::kBackgroundColor, "widget_bg_color", 0);
    number(Settings::kRecentTrackCount, "widget_recent_track_count", 10);
    number(Settings::kSlideshowInterval, "widget_slideshow_interval", 30);
    number(Settings::kSlideshowScreens, "widget_slideshow_screens", 15);
    number(Settings::kStreakCacheDuration, "streak_cache_duration", 3600);
    number(Settings::kStreakRequestInterval, "streak_request_interval", 5);

    const auto text = [&](const TextSetting& setting, const char* name, const char* fallback) {
        CHECK_EQ(s.get(setting), fallback);
        s.set(setting, "x");
        CHECK_EQ(store->getString(std::string("foo_scrobble.") + name, ""), "x");
        CHECK_EQ(s.get(setting), "x");
    };
    text(Settings::kDisplayStyle, "widget_display_style", "default");
    text(Settings::kViewMode, "widget_view_mode", "charts");
}
