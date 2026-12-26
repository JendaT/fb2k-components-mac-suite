#include "scrobble/WidgetMenus.h"

#include "scrobble/WidgetSlideshow.h"

JL_COMPONENT_BEGIN(scrobble)

namespace {

// Above every interval in seconds
constexpr int kFirstScreenId = 1'000'000;

// In the context menu a period has its own number
enum ContextId { kFirstStyleId = 10, kRefreshId = 20, kStatsId, kFirstKindId = 30 };

MenuItem item(int id, std::string title, bool checked, bool enabled = true) {
    MenuItem made;
    made.id = id;
    made.title = std::move(title);
    made.checked = checked;
    made.enabled = enabled;
    return made;
}
MenuItem separator() {
    MenuItem made;
    made.kind = MenuItem::Kind::Separator;
    return made;
}
MenuItem submenu(std::string title, std::vector<MenuItem> items) {
    MenuItem made;
    made.kind = MenuItem::Kind::Submenu;
    made.title = std::move(title);
    made.children = std::move(items);
    return made;
}
// Not Kind::Heading: these look like items that can't be picked
MenuItem caption(std::string title) { return item(0, std::move(title), false, false); }

template <class Values, class Value> std::vector<MenuItem> choices(const Values& values, Value now) {
    std::vector<MenuItem> items;
    for (const auto value : values) items.push_back(item(static_cast<int>(value), title(value), value == now));
    return items;
}

const char* screenTitle(int screen) {
    switch (screen) {
        case WidgetSlideshow::RecentTracks: return "Recent Tracks";
        case WidgetSlideshow::TopAlbums: return "Top Albums";
        case WidgetSlideshow::TopArtists: return "Top Artists";
        case WidgetSlideshow::TopTracks: return "Top Tracks";
        default: return "";
    }
}

std::vector<MenuItem> slideshowItems(const WidgetChoices& now) {
    std::vector<MenuItem> items{caption("Interval")};
    for (const int seconds : WidgetSlideshow::kSlideshowIntervals)
        items.push_back(item(seconds, WidgetSlideshow::intervalLabel(seconds), now.interval == seconds));
    items.push_back(separator());
    items.push_back(caption("Screens"));
    for (int screen = 0; screen < WidgetSlideshow::Count; ++screen) {
        // The last checked screen can't be unchecked
        const bool enabled = WidgetSlideshow::toggledMask(now.screens, screen) != now.screens;
        items.push_back(item(kFirstScreenId + screen, screenTitle(screen), (now.screens & WidgetSlideshow::screenBit(screen)) != 0, enabled));
    }
    return items;
}

std::vector<MenuItem> contextItems(const WidgetChoices& now) {
    const auto style = [&](DisplayStyle s, const char* title) { return item(kFirstStyleId + static_cast<int>(s), title, now.style == s); };
    std::vector<MenuItem> kinds = choices(kChartKinds, now.kind);
    for (MenuItem& kind : kinds) kind.id += kFirstKindId;
    return {
        submenu("Chart Period", choices(kChartPeriods, now.period)),
        submenu("Chart Type", kinds),                           // narrow widgets have no room for its button
        submenu("Display Style", {style(DisplayStyle::Grid, "Grid (Default)"), style(DisplayStyle::Bubbles, "Bubbles (Playback 2025)")}),
        separator(),
        item(kRefreshId, "Refresh Now", false),
        separator(),
        item(kStatsId, "Show Stats", now.stats),
    };
}

} // namespace

std::vector<MenuItem> itemsOf(WidgetMenu menu, const WidgetChoices& now) {
    switch (menu) {
        case WidgetMenu::Mode: return choices(kWidgetModes, now.mode);
        case WidgetMenu::Period: return choices(kChartPeriods, now.period);
        case WidgetMenu::Kind: return choices(kChartKinds, now.kind);
        case WidgetMenu::TrackCount: {
            std::vector<MenuItem> items;
            for (const int count : kRecentTrackCounts) items.push_back(item(count, std::to_string(count), now.trackCount == count));
            return items;
        }
        case WidgetMenu::Slideshow: return slideshowItems(now);
        case WidgetMenu::Context: return contextItems(now);
    }
    return {};
}

WidgetAction actionFor(WidgetMenu menu, int id) {
    using Do = WidgetAction::Do;
    switch (menu) {
        case WidgetMenu::Mode: return {Do::SelectMode, id};
        case WidgetMenu::Period: return {Do::SelectPeriod, id};
        case WidgetMenu::Kind: return {Do::SelectKind, id};
        case WidgetMenu::TrackCount: return {Do::SelectTrackCount, id};
        case WidgetMenu::Slideshow: break;
        case WidgetMenu::Context:
            if (id == kRefreshId) return {Do::RefreshNow};
            if (id == kStatsId) return {Do::ToggleStats};
            if (id >= kFirstKindId) return {Do::SelectKind, id - kFirstKindId};
            if (id >= kFirstStyleId) return {Do::SelectStyle, id - kFirstStyleId};
            return {Do::SelectPeriod, id};
    }
    if (id >= kFirstScreenId) return {Do::ToggleScreen, id - kFirstScreenId};
    return {Do::SelectInterval, id};
}

JL_COMPONENT_END
