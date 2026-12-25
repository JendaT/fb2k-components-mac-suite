//
//  ScrobbleConfig.h
//  foo_jl_scrobble_mac
//
//  The stored settings, for the views. The keys and defaults are in core.
//

#pragma once

#include "scrobble/Scrobbler.h"

namespace scrobble_config {

namespace Settings = jl::scrobble::Settings;

template <class Setting> auto get(const Setting& s) { return jl::scrobble::scrobbler().settings.get(s); }
template <class Setting, class Value> void set(const Setting& s, const Value& v) { jl::scrobble::scrobbler().settings.set(s, v); }

inline bool isScrobblingEnabled() { return get(Settings::kScrobbling); }
inline void setScrobblingEnabled(bool on) { set(Settings::kScrobbling, on); }
inline bool isNowPlayingEnabled() { return get(Settings::kNowPlaying); }
inline void setNowPlayingEnabled(bool on) { set(Settings::kNowPlaying, on); }
inline bool isLibraryOnlyEnabled() { return get(Settings::kLibraryOnly); }
inline void setLibraryOnlyEnabled(bool on) { set(Settings::kLibraryOnly, on); }
inline bool isDynamicSourcesEnabled() { return get(Settings::kDynamicSources); }
inline void setDynamicSourcesEnabled(bool on) { set(Settings::kDynamicSources, on); }

// Widget
inline int64_t getWidgetCacheDuration() { return get(Settings::kCacheDuration); }
inline void setWidgetCacheDuration(int64_t seconds) { set(Settings::kCacheDuration, seconds); }
inline std::string getWidgetDisplayStyle() { return get(Settings::kDisplayStyle); }
inline void setWidgetDisplayStyle(const std::string& style) { set(Settings::kDisplayStyle, style); }
inline int64_t getWidgetBackgroundColor() { return get(Settings::kBackgroundColor); }
inline void setWidgetBackgroundColor(int64_t argb) { set(Settings::kBackgroundColor, argb); }
inline bool isWidgetGlassBackground() { return get(Settings::kGlassBackground); }
inline void setWidgetGlassBackground(bool on) { set(Settings::kGlassBackground, on); }

// Streak
inline bool isStreakDisplayEnabled() { return get(Settings::kStreakDisplay); }
inline void setStreakDisplayEnabled(bool on) { set(Settings::kStreakDisplay, on); }

} // namespace scrobble_config
