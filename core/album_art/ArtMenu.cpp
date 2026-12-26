#include "album_art/ArtMenu.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

using What = ArtMenuChoice::What;
constexpr int kValues = 1000;                                      // an id is what * kValues + value

MenuItem command(What what, std::string title, int value = 0) {
    MenuItem item;
    item.id = static_cast<int>(what) * kValues + value;
    item.title = std::move(title);
    return item;
}

MenuItem separator() {
    MenuItem item;
    item.kind = MenuItem::Kind::Separator;
    return item;
}

}  // namespace

std::vector<MenuItem> artMenu(const ArtMenuState& state) {
    std::vector<MenuItem> menu;
    menu.push_back(command(What::View, "Hero View", static_cast<int>(ViewChoice::Hero)));
    menu.back().checked = state.hero;
    menu.push_back(command(What::View, "Classic View", static_cast<int>(ViewChoice::Classic)));
    menu.back().checked = !state.hero;
    menu.push_back(separator());

    for (int type = 0; type < static_cast<int>(ArtworkType::Count); ++type) {
        MenuItem item = command(state.hero ? What::HeroType : What::ClassicType, artworkTypeName(static_cast<ArtworkType>(type)), type);
        if (state.hero) {
            item.enabled = std::ranges::find(state.heroTypes, type) != state.heroTypes.end();
            item.checked = item.enabled && type == state.heroShown;
        } else {
            item.checked = type == static_cast<int>(state.classicType);
        }
        menu.push_back(std::move(item));
    }
    menu.push_back(separator());

    if (state.hero) {
        menu.push_back(command(What::Slideshow, "Slideshow"));
        menu.back().checked = state.slideshow.on;
        MenuItem interval;
        interval.kind = MenuItem::Kind::Submenu;
        interval.title = "Slideshow Interval";
        for (int seconds : kSlideshowSecondsChoices) {
            MenuItem item = command(What::Interval, std::to_string(seconds) + " Seconds", seconds);
            item.enabled = state.slideshow.on;
            item.checked = seconds == state.slideshow.seconds;
            interval.children.push_back(std::move(item));
        }
        menu.push_back(std::move(interval));
        menu.push_back(separator());
    }

    if (!state.album.line.empty()) {
        menu.push_back(command(What::None, state.album.line));
        menu.back().enabled = false;
    }
    menu.push_back(command(What::FetchMissing, state.online ? "Find Cover..." : "Find Cover... (Offline)"));
    menu.back().enabled = state.hasTrack && state.online;
    if (!state.album.undo.empty()) menu.push_back(command(What::Undo, state.album.undoIsFront ? "Undo Saved Cover" : "Undo Saved " + state.album.undo));
    menu.push_back(command(What::Automatic, "Automatic Covers..."));
    if (!state.selected.empty()) {
        menu.push_back(separator());
        menu.push_back(command(What::None, "Selected albums: " + state.selected));
        menu.back().enabled = false;
        menu.push_back(command(What::StopSelected, "Stop Looking for Covers"));
    }
    menu.push_back(separator());
    menu.push_back(command(What::Refresh, "Refresh"));
    menu.push_back(separator());
    menu.push_back(command(What::Preferences, "Album Art Preferences..."));
    return menu;
}

ArtMenuChoice artMenuChoice(int id) { return {static_cast<What>(id / kValues), id % kValues}; }

JL_COMPONENT_END
