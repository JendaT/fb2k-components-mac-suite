#include "scrobble/WidgetMenus.h"

#include "scrobble/WidgetSlideshow.h"

JL_COMPONENT_BEGIN(scrobble)

namespace {

// Above every interval in seconds
constexpr int kFirstScreenId = 1'000'000;

MenuItem item(int id, std::string title, bool checked, bool enabled = true) {
    MenuItem made;
    made.id = id;
    made.title = std::move(title);
    made.checked = checked;
    made.enabled = enabled;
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
    items.emplace_back().kind = MenuItem::Kind::Separator;
    items.push_back(caption("Screens"));
    for (int screen = 0; screen < WidgetSlideshow::Count; ++screen) {
        // The last checked screen can't be unchecked
        const bool enabled = WidgetSlideshow::toggledMask(now.screens, screen) != now.screens;
        items.push_back(item(kFirstScreenId + screen, screenTitle(screen), (now.screens & WidgetSlideshow::screenBit(screen)) != 0, enabled));
    }
    return items;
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
    }
    if (id >= kFirstScreenId) return {Do::ToggleScreen, id - kFirstScreenId};
    return {Do::SelectInterval, id};
}

JL_COMPONENT_END
