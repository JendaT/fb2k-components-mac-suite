//
//  HeroSettings.h
//
//  Which view a panel shows (Hero or Classic), which track it follows, and the
//  Hero view's Slideshow settings: the rules, with no storage. ArtSettings.h
//  reads and writes the stored strings and numbers.
//
//  View
//  - Keys: "view.layout" outside JL Shell, "view.shell.<slot>" inside it
//    (page, sidebar, inspector, drawer, pane, top, bar, and
//    "shell" for a slot this build doesn't know). Values "hero" or
//    "classic"; anything else means no stored choice. Instance GUIDs don't
//    persist, so every layout panel shares one choice, and so does every
//    panel in one kind of shell slot.
//  - Order: the layout parameter view= (hero or classic, ASCII
//    case-insensitive), else Classic when the layout gives type= (a panel set
//    up for one type, such as a front + back pair), else the stored choice,
//    else Hero. So every panel without parameters that never chose, including
//    existing ones and JL Shell's Now Playing page, shows Hero.
//  - A menu choice made while the layout decides (view=, or type=) lasts for
//    that panel's session and writes nothing; otherwise it writes the key
//    (the controller does).
//
//  Track
//  - Classic keeps today's rule everywhere: the selection first, then the
//    playing track. Hero does the same, except on JL Shell's page slot (Now
//    Playing), where it follows the playing track, then the selection when
//    stopped (kPageFollowsPlayback, P13 decision 1, D406).
//
//  Slideshow (Hero only)
//  - "hero.slideshow": int, 0 is off, anything else on; absent is on.
//  - "hero.slideshow_seconds": int, 5, 10, 20 or 30; absent or anything else
//    is 10.
//
//  Tested by tests/HeroSettingsTests.cpp and tests/HeroSlotsTests.cpp.
//

#pragma once

#include "common/Host.h"
#include "common/Text.h"

#include <optional>
#include <string>

JL_COMPONENT_BEGIN(album_art)

// Which track a panel shows. SelectionFirst: the active playlist's first
// selected item, else the playing track. PlayingFirst: the playing track, else
// the selection.
enum class TrackSource { SelectionFirst, PlayingFirst };

enum class ViewChoice { Hero, Classic };

// P13 decision 1 (D406): the Hero on JL Shell's Now Playing page follows the
// playing track.
inline constexpr bool kPageFollowsPlayback = true;

inline constexpr const char* kSlideshowKey = "hero.slideshow";
inline constexpr const char* kSlideshowSecondsKey = "hero.slideshow_seconds";
inline constexpr int kSlideshowSecondsDefault = 10;
inline constexpr int kSlideshowSecondsChoices[] = {5, 10, 20, 30};

// "hero" or "classic", ASCII case-insensitive; anything else is no choice.
inline std::optional<ViewChoice> parseView(const std::string& s) {
    if (text::equalsAsciiCase(s, "hero")) return ViewChoice::Hero;
    if (text::equalsAsciiCase(s, "classic")) return ViewChoice::Classic;
    return std::nullopt;
}

inline std::optional<ViewChoice> parseView(const std::optional<std::string>& s) {
    if (!s) return std::nullopt;
    return parseView(*s);
}

inline const char* viewStoredName(ViewChoice v) { return v == ViewChoice::Classic ? "classic" : "hero"; }

// True when the layout decides the view (view= names one, or type= is given),
// so a menu choice lasts only for the session. typeGiven: the layout gave a
// non-empty type=.
inline bool viewParamDecides(const std::optional<std::string>& param, bool typeGiven) {
    return parseView(param).has_value() || typeGiven;
}

inline ViewChoice resolveView(const std::optional<std::string>& param, bool typeGiven,
                              const std::optional<std::string>& stored) {
    if (const auto p = parseView(param)) return *p;
    if (typeGiven) return ViewChoice::Classic;
    if (const auto s = parseView(stored)) return *s;
    return ViewChoice::Hero;
}

// A slot's name in the settings keys: "layout" outside JL Shell, and "shell" for a slot this build doesn't know.
inline const char* slotName(HostSlot slot) {
    switch (slot) {
        case HostSlot::Classic:   return "layout";
        case HostSlot::Bar:       return "bar";
        case HostSlot::Top:       return "top";
        case HostSlot::Pane:      return "pane";
        case HostSlot::Page:      return "page";
        case HostSlot::Sidebar:   return "sidebar";
        case HostSlot::Inspector: return "inspector";
        case HostSlot::Drawer:    return "drawer";
        case HostSlot::Other:     return "shell";
    }
    return "shell";
}

// The configStore key (after the component's prefix) for a panel's view.
inline std::string viewKey(HostSlot slot) {
    return std::string(inShell(slot) ? "view.shell." : "view.") + slotName(slot);
}

inline TrackSource trackSourceFor(HostSlot slot, ViewChoice view, bool pageFollowsPlayback = kPageFollowsPlayback) {
    if (pageFollowsPlayback && slot == HostSlot::Page && view == ViewChoice::Hero) {
        return TrackSource::PlayingFirst;
    }
    return TrackSource::SelectionFirst;
}

// The track itself. playing and selected each give one, or an empty one (false in a bool test); the second is asked only if
// the first has none.
template <class Playing, class Selected> auto trackFor(TrackSource source, Playing&& playing, Selected&& selected) {
    if (source == TrackSource::PlayingFirst) {
        auto track = playing();
        return track ? track : selected();
    }
    auto track = selected();
    return track ? track : playing();
}

inline bool slideshowOn(std::optional<long long> stored) { return !stored || *stored != 0; }

inline int slideshowSeconds(std::optional<long long> stored) {
    if (stored) {
        for (int choice : kSlideshowSecondsChoices) {
            if (*stored == choice) return choice;
        }
    }
    return kSlideshowSecondsDefault;
}

JL_COMPONENT_END
