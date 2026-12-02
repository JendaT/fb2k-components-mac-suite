//
//  ScrobbleConfig.h
//  foo_scrobble_mac
//
//  Configuration storage using fb2k::configStore
//  Note: cfg_var does NOT persist on macOS v2 - use configStore instead
//

#pragma once

#include "../fb2k_sdk.h"
#include <string>

namespace scrobble_config {

// Configuration key prefix
static const char* const kPrefix = "foo_scrobble.";

// Configuration keys
static const char* const kEnableScrobbling = "enable_scrobbling";
static const char* const kEnableNowPlaying = "enable_now_playing";
static const char* const kSubmitOnlyInLibrary = "submit_only_library";
static const char* const kSubmitDynamicSources = "submit_dynamic";

// Widget settings
static const char* const kWidgetStatsEnabled = "widget_stats_enabled";
static const char* const kWidgetMaxAlbums = "widget_max_albums";
static const char* const kWidgetRefreshInterval = "widget_refresh_interval";
static const char* const kWidgetCacheDuration = "widget_cache_duration";
static const char* const kWidgetDisplayStyle = "widget_display_style";  // "default" or "playback2025"
static const char* const kWidgetBackgroundColor = "widget_bg_color";    // ARGB as int64_t
static const char* const kWidgetGlassBackground = "widget_glass_bg";    // Use glass effect
static const char* const kWidgetViewMode = "widget_view_mode";          // "charts" or "tracks"
static const char* const kWidgetRecentTrackCount = "widget_recent_track_count"; // 10, 30, or 50
static const char* const kWidgetSlideshowEnabled = "widget_slideshow_enabled";
static const char* const kWidgetSlideshowInterval = "widget_slideshow_interval"; // seconds
static const char* const kWidgetSlideshowScreens = "widget_slideshow_screens";   // screen bit mask

// Streak settings
static const char* const kStreakDisplayEnabled = "streak_display_enabled";
static const char* const kStreakCacheDuration = "streak_cache_duration";
static const char* const kStreakRequestInterval = "streak_request_interval";

// Titleformat mappings (advanced)
static const char* const kArtistFormat = "artist_format";
static const char* const kTitleFormat = "title_format";
static const char* const kAlbumFormat = "album_format";
static const char* const kAlbumArtistFormat = "album_artist_format";
static const char* const kTrackNumberFormat = "track_number_format";
static const char* const kSkipFormat = "skip_format";

// Default titleformat patterns
static const char* const kDefaultArtistFormat = "[%artist%]";
static const char* const kDefaultTitleFormat = "[%title%]";
static const char* const kDefaultAlbumFormat = "[%album%]";
static const char* const kDefaultAlbumArtistFormat = "[%album artist%]";
static const char* const kDefaultTrackNumberFormat = "[%tracknumber%]";
static const char* const kDefaultSkipFormat = "";  // Empty = don't skip

// Helper functions

/// Get full key with prefix
inline pfc::string8 getFullKey(const char* key) {
    pfc::string8 fullKey;
    fullKey << kPrefix << key;
    return fullKey;
}

/// Get boolean config value with default
inline bool getConfigBool(const char* key, bool defaultVal) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return defaultVal;
        return store->getConfigBool(getFullKey(key).c_str(), defaultVal);
    } catch (...) {
        return defaultVal;
    }
}

/// Set boolean config value
inline void setConfigBool(const char* key, bool value) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return;
        store->setConfigBool(getFullKey(key).c_str(), value);
    } catch (...) {
        console::error("[Scrobble] Failed to save config value");
    }
}

/// Get integer config value with default
inline int64_t getConfigInt(const char* key, int64_t defaultVal) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return defaultVal;
        return store->getConfigInt(getFullKey(key).c_str(), defaultVal);
    } catch (...) {
        return defaultVal;
    }
}

/// Set integer config value
inline void setConfigInt(const char* key, int64_t value) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return;
        store->setConfigInt(getFullKey(key).c_str(), value);
    } catch (...) {
        console::error("[Scrobble] Failed to save config value");
    }
}

/// Get string config value with default
inline std::string getConfigString(const char* key, const char* defaultVal) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return defaultVal;
        fb2k::stringRef result = store->getConfigString(getFullKey(key).c_str(), defaultVal);
        if (result.is_valid()) {
            return result->c_str();
        }
        return defaultVal;
    } catch (...) {
        return defaultVal;
    }
}

/// Set string config value
inline void setConfigString(const char* key, const std::string& value) {
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return;
        store->setConfigString(getFullKey(key).c_str(), value.c_str());
    } catch (...) {
        console::error("[Scrobble] Failed to save config value");
    }
}

// Convenience accessors

inline bool isScrobblingEnabled() {
    return getConfigBool(kEnableScrobbling, true);
}

inline void setScrobblingEnabled(bool enabled) {
    setConfigBool(kEnableScrobbling, enabled);
}

inline bool isNowPlayingEnabled() {
    return getConfigBool(kEnableNowPlaying, true);
}

inline void setNowPlayingEnabled(bool enabled) {
    setConfigBool(kEnableNowPlaying, enabled);
}

inline bool isLibraryOnlyEnabled() {
    return getConfigBool(kSubmitOnlyInLibrary, false);
}

inline void setLibraryOnlyEnabled(bool enabled) {
    setConfigBool(kSubmitOnlyInLibrary, enabled);
}

inline bool isDynamicSourcesEnabled() {
    return getConfigBool(kSubmitDynamicSources, true);
}

inline void setDynamicSourcesEnabled(bool enabled) {
    setConfigBool(kSubmitDynamicSources, enabled);
}

inline std::string getArtistFormat() {
    return getConfigString(kArtistFormat, kDefaultArtistFormat);
}

inline std::string getTitleFormat() {
    return getConfigString(kTitleFormat, kDefaultTitleFormat);
}

inline std::string getAlbumFormat() {
    return getConfigString(kAlbumFormat, kDefaultAlbumFormat);
}

// Widget accessors

inline bool isWidgetStatsEnabled() {
    return getConfigBool(kWidgetStatsEnabled, true);
}

inline void setWidgetStatsEnabled(bool enabled) {
    setConfigBool(kWidgetStatsEnabled, enabled);
}

inline int64_t getWidgetMaxAlbums() {
    return getConfigInt(kWidgetMaxAlbums, 10);
}

inline void setWidgetMaxAlbums(int64_t count) {
    setConfigInt(kWidgetMaxAlbums, count);
}

inline int64_t getWidgetRefreshInterval() {
    return getConfigInt(kWidgetRefreshInterval, 300);  // 5 minutes default
}

inline void setWidgetRefreshInterval(int64_t seconds) {
    setConfigInt(kWidgetRefreshInterval, seconds);
}

inline int64_t getWidgetCacheDuration() {
    return getConfigInt(kWidgetCacheDuration, 300);  // 5 minutes default
}

inline void setWidgetCacheDuration(int64_t seconds) {
    setConfigInt(kWidgetCacheDuration, seconds);
}

inline std::string getWidgetDisplayStyle() {
    return getConfigString(kWidgetDisplayStyle, "default");
}

inline void setWidgetDisplayStyle(const std::string& style) {
    setConfigString(kWidgetDisplayStyle, style);
}

// Default: transparent (0x00000000) which means use system background
inline int64_t getWidgetBackgroundColor() {
    return getConfigInt(kWidgetBackgroundColor, 0x00000000);
}

inline void setWidgetBackgroundColor(int64_t argb) {
    setConfigInt(kWidgetBackgroundColor, argb);
}

inline bool isWidgetGlassBackground() {
    return getConfigBool(kWidgetGlassBackground, false);
}

inline void setWidgetGlassBackground(bool enabled) {
    setConfigBool(kWidgetGlassBackground, enabled);
}

inline std::string getWidgetViewMode() {
    return getConfigString(kWidgetViewMode, "charts");
}

inline void setWidgetViewMode(const std::string& mode) {
    setConfigString(kWidgetViewMode, mode);
}

inline int64_t getWidgetRecentTrackCount() {
    return getConfigInt(kWidgetRecentTrackCount, 10);
}

inline void setWidgetRecentTrackCount(int64_t count) {
    setConfigInt(kWidgetRecentTrackCount, count);
}

inline bool isWidgetSlideshowEnabled() {
    return getConfigBool(kWidgetSlideshowEnabled, false);
}

inline void setWidgetSlideshowEnabled(bool enabled) {
    setConfigBool(kWidgetSlideshowEnabled, enabled);
}

// Raw values; the widget sanitizes them with WidgetSlideshow.h
inline int64_t getWidgetSlideshowInterval() {
    return getConfigInt(kWidgetSlideshowInterval, 30);
}

inline void setWidgetSlideshowInterval(int64_t seconds) {
    setConfigInt(kWidgetSlideshowInterval, seconds);
}

inline int64_t getWidgetSlideshowScreens() {
    return getConfigInt(kWidgetSlideshowScreens, 0xF);  // all four screens
}

inline void setWidgetSlideshowScreens(int64_t mask) {
    setConfigInt(kWidgetSlideshowScreens, mask);
}

// Streak accessors

inline bool isStreakDisplayEnabled() {
    return getConfigBool(kStreakDisplayEnabled, true);  // Enabled by default
}

inline void setStreakDisplayEnabled(bool enabled) {
    setConfigBool(kStreakDisplayEnabled, enabled);
}

inline int64_t getStreakCacheDuration() {
    return getConfigInt(kStreakCacheDuration, 3600);  // 1 hour default
}

inline void setStreakCacheDuration(int64_t seconds) {
    setConfigInt(kStreakCacheDuration, seconds);
}

inline int64_t getStreakRequestInterval() {
    return getConfigInt(kStreakRequestInterval, 5);  // 5 seconds default
}

inline void setStreakRequestInterval(int64_t seconds) {
    setConfigInt(kStreakRequestInterval, seconds);
}

} // namespace scrobble_config
