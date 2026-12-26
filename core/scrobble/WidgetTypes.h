//
//  WidgetTypes.h
//  foo_jl_scrobble_mac
//
//  What the stats widget can show, and what that is called
//

#pragma once

#include "scrobble/ChartItem.h"

JL_COMPONENT_BEGIN(scrobble)

enum class WidgetState { Loading, SignedOut, Empty, Ready, Error };
enum class WidgetMode { Charts, Tracks };                       // top charts, or the recent tracks
enum class ChartPeriod { Weekly, Monthly, Overall };
enum class DisplayStyle { Grid, Bubbles };                      // square tiles, or circles as in Last.fm's Playback 2025

inline constexpr WidgetMode kWidgetModes[] = {WidgetMode::Charts, WidgetMode::Tracks};
inline constexpr ChartPeriod kChartPeriods[] = {ChartPeriod::Weekly, ChartPeriod::Monthly, ChartPeriod::Overall};
inline constexpr ChartKind kChartKinds[] = {ChartKind::Albums, ChartKind::Artists, ChartKind::Tracks};
inline constexpr int kRecentTrackCounts[] = {10, 30, 50};

inline constexpr const char* kBubblesSetting = "playback2025";
/// Anything else that is stored means the grid
inline DisplayStyle styleOfSetting(std::string_view stored) { return stored == kBubblesSetting ? DisplayStyle::Bubbles : DisplayStyle::Grid; }
inline const char* settingOf(DisplayStyle style) { return style == DisplayStyle::Bubbles ? kBubblesSetting : "default"; }

/// As Last.fm's requests want it
inline const char* apiPeriod(ChartPeriod period) {
    return period == ChartPeriod::Monthly ? "1month" : period == ChartPeriod::Overall ? "overall" : "7day";
}

inline const char* title(WidgetMode mode) { return mode == WidgetMode::Tracks ? "Tracks" : "Charts"; }
inline const char* title(ChartPeriod period) {
    return period == ChartPeriod::Monthly ? "Monthly" : period == ChartPeriod::Overall ? "All Time" : "Weekly";
}
inline const char* title(ChartKind kind) {
    return kind == ChartKind::Artists ? "Artists" : kind == ChartKind::Tracks ? "Tracks" : "Albums";
}

JL_COMPONENT_END
