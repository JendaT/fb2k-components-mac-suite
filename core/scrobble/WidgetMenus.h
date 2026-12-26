//
//  WidgetMenus.h
//  foo_jl_scrobble_mac
//
//  The menus that open from the widget, and what it asks for
//

#pragma once

#include "common/Input.h"
#include "scrobble/WidgetTypes.h"

JL_COMPONENT_BEGIN(scrobble)

enum class WidgetMenu { Mode, Period, Kind, TrackCount, Slideshow, Context };   // Context: a right-click anywhere else

struct WidgetAction {
    enum class Do {
        OpenProfile, Refresh, ToggleSlideshow, PreviousMode, NextMode,
        OpenAlbum, OpenTrack,                                   // value: which one
        ShowMenu, ShowContextMenu,                              // at
        SelectMode, SelectPeriod, SelectKind, SelectTrackCount, SelectInterval, ToggleScreen,   // value: the enum's number, the count, seconds, the screen
        SelectStyle, RefreshNow, ToggleStats,                   // from the context menu
    };
    Do what;
    std::int64_t value = 0;
    WidgetMenu menu = WidgetMenu::Mode;
    Point at{};
    bool operator==(const WidgetAction&) const = default;
};

/// What the menus show as chosen
struct WidgetChoices {
    WidgetMode mode = WidgetMode::Charts;
    ChartPeriod period = ChartPeriod::Weekly;
    ChartKind kind = ChartKind::Albums;
    std::int64_t trackCount = 10;
    std::int64_t interval = 30;                                 // of the slideshow, seconds
    int screens = 0xF;                                          // its screens, a bit for each
    DisplayStyle style = DisplayStyle::Grid;
    bool stats = true;
};

std::vector<MenuItem> itemsOf(WidgetMenu menu, const WidgetChoices& now);

/// `id` is the item's
WidgetAction actionFor(WidgetMenu menu, int id);

JL_COMPONENT_END
