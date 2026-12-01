//
//  HeroSettings.h
//  foo_jl_album_art_mac
//
//  Which view a panel shows (Hero or Classic), which track it follows, and the
//  Hero view's Slideshow settings: the rules, with no storage. The controller
//  reads the stored strings and numbers through AlbumArtConfig.h (configStore,
//  prefix "foo_jl_album_art.") and hands them here.
//
//  View
//  - Keys: "view.layout" outside JL Shell, "view.shell.<slot>" inside it
//    (contextName: page, sidebar, inspector, drawer, pane, top, bar, and
//    "shell" for a slot this build doesn't know). Values "hero" or
//    "classic"; anything else means no stored choice. Instance GUIDs don't
//    persist, so every layout panel shares one choice, and so does every
//    panel in one kind of shell slot.
//  - Order: the layout parameter view= (hero or classic, ASCII
//    case-insensitive), else the stored choice, else Hero. So every panel that
//    never chose, including existing ones and JL Shell's Now Playing page,
//    shows Hero.
//  - A menu choice made while view= decides lasts for that panel's session
//    and writes nothing; otherwise it writes the key (the controller does).
//
//  Track
//  - Classic keeps today's rule everywhere: the selection first, then the
//    playing track. Hero does the same, except on JL Shell's page slot when
//    kPageFollowsPlayback is set (the playing track first). It is false until
//    the user decides (P13 decision 1).
//
//  Slideshow (Hero only)
//  - "hero.slideshow": int, 0 is off, anything else on; absent is on.
//  - "hero.slideshow_seconds": int, 5, 10, 20 or 30; absent or anything else
//    is 10.
//
//  Pure C++17 (ShellHostParams.h's parse half). Tested by
//  Tests/HeroSettingsTests.mm.
//

#pragma once

#include "ShellHostParams.h"

#include <optional>
#include <string>

// Which track a panel shows. SelectionFirst: the active playlist's first
// selected item, else the playing track. PlayingFirst: the playing track, else
// the selection.
enum class TrackSource { SelectionFirst, PlayingFirst };

namespace albumart_hero {

enum class ViewChoice { Hero, Classic };

// P13 decision 1, unanswered: the page keeps today's rule.
inline constexpr bool kPageFollowsPlayback = false;

inline constexpr const char* kSlideshowKey = "hero.slideshow";
inline constexpr const char* kSlideshowSecondsKey = "hero.slideshow_seconds";
inline constexpr int kSlideshowSecondsDefault = 10;
inline constexpr int kSlideshowSecondsChoices[] = {5, 10, 20, 30};

// "hero" or "classic", ASCII case-insensitive; anything else is no choice.
inline std::optional<ViewChoice> parseView(const std::string& s) {
    if (albumart_host::detail::equalsAsciiNoCase(s, "hero")) return ViewChoice::Hero;
    if (albumart_host::detail::equalsAsciiNoCase(s, "classic")) return ViewChoice::Classic;
    return std::nullopt;
}

inline std::optional<ViewChoice> parseView(const std::optional<std::string>& s) {
    if (!s) return std::nullopt;
    return parseView(*s);
}

inline const char* viewStoredName(ViewChoice v) { return v == ViewChoice::Classic ? "classic" : "hero"; }

// True when the layout parameter names a view, so it decides and a menu
// choice lasts only for the session.
inline bool viewParamDecides(const std::optional<std::string>& param) { return parseView(param).has_value(); }

inline ViewChoice resolveView(const std::optional<std::string>& param, const std::optional<std::string>& stored) {
    if (const auto p = parseView(param)) return *p;
    if (const auto s = parseView(stored)) return *s;
    return ViewChoice::Hero;
}

// The configStore key (after the component's prefix) for a slot's view.
inline std::string viewKey(albumart_host::HostSlot slot) {
    if (!albumart_host::inShell(slot)) return "view.layout";
    return std::string("view.shell.") + albumart_host::contextName(slot);
}

inline TrackSource trackSourceFor(albumart_host::HostSlot slot, ViewChoice view,
                                  bool pageFollowsPlayback = kPageFollowsPlayback) {
    if (pageFollowsPlayback && slot == albumart_host::HostSlot::Page && view == ViewChoice::Hero) {
        return TrackSource::PlayingFirst;
    }
    return TrackSource::SelectionFirst;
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

}  // namespace albumart_hero
