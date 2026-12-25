//
//  ScrobbleSettings.h
//  foo_jl_scrobble_mac
//
//  The stored settings: keys, types and what holds without one
//

#pragma once

#include "common/Settings.h"

JL_COMPONENT_BEGIN(scrobble)

struct BoolSetting { const char* key; bool fallback; };
struct IntSetting { const char* key; std::int64_t fallback; };
struct TextSetting { const char* key; const char* fallback; };

namespace Settings {

inline constexpr BoolSetting kScrobbling{"foo_scrobble.enable_scrobbling", true};
inline constexpr BoolSetting kNowPlaying{"foo_scrobble.enable_now_playing", true};
inline constexpr BoolSetting kLibraryOnly{"foo_scrobble.submit_only_library", false};
inline constexpr BoolSetting kDynamicSources{"foo_scrobble.submit_dynamic", true};

// Widget
inline constexpr BoolSetting kStatsEnabled{"foo_scrobble.widget_stats_enabled", true};
inline constexpr IntSetting kMaxAlbums{"foo_scrobble.widget_max_albums", 10};
inline constexpr IntSetting kRefreshInterval{"foo_scrobble.widget_refresh_interval", 300};   // seconds
inline constexpr IntSetting kCacheDuration{"foo_scrobble.widget_cache_duration", 300};       // seconds
inline constexpr TextSetting kDisplayStyle{"foo_scrobble.widget_display_style", "default"};  // or "playback2025"
inline constexpr IntSetting kBackgroundColor{"foo_scrobble.widget_bg_color", 0};             // ARGB; 0 is the system's background
inline constexpr BoolSetting kGlassBackground{"foo_scrobble.widget_glass_bg", false};
inline constexpr TextSetting kViewMode{"foo_scrobble.widget_view_mode", "charts"};           // or "tracks"
inline constexpr IntSetting kRecentTrackCount{"foo_scrobble.widget_recent_track_count", 10}; // 10, 30 or 50
inline constexpr BoolSetting kSlideshow{"foo_scrobble.widget_slideshow_enabled", false};
// As stored; WidgetSlideshow.h says what of it is used
inline constexpr IntSetting kSlideshowInterval{"foo_scrobble.widget_slideshow_interval", 30};   // seconds
inline constexpr IntSetting kSlideshowScreens{"foo_scrobble.widget_slideshow_screens", 0xF};    // a bit for each

// Streak
inline constexpr BoolSetting kStreakDisplay{"foo_scrobble.streak_display_enabled", true};
inline constexpr IntSetting kStreakCacheDuration{"foo_scrobble.streak_cache_duration", 3600};   // seconds
inline constexpr IntSetting kStreakRequestInterval{"foo_scrobble.streak_request_interval", 5};  // seconds

/// Of these an open widget is told
inline constexpr const char* kShownAtOnce[] = {kDisplayStyle.key, kGlassBackground.key, kBackgroundColor.key, kStreakDisplay.key};

} // namespace Settings

class ScrobbleSettings {
public:
    explicit ScrobbleSettings(std::shared_ptr<SettingsStore> store) : store_(std::move(store)) {}

    bool get(const BoolSetting& s) const { return store_->getBool(s.key, s.fallback); }
    std::int64_t get(const IntSetting& s) const { return store_->getInt(s.key, s.fallback); }
    std::string get(const TextSetting& s) const { return store_->getString(s.key, s.fallback); }
    void set(const BoolSetting& s, bool v) { store_->setBool(s.key, v); }
    void set(const IntSetting& s, std::int64_t v) { store_->setInt(s.key, v); }
    void set(const TextSetting& s, const std::string& v) { store_->setString(s.key, v); }

    SettingsStore& store() const { return *store_; }

private:
    std::shared_ptr<SettingsStore> store_;
};

JL_COMPONENT_END
