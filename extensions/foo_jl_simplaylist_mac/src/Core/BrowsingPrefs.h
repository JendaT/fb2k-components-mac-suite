//
//  BrowsingPrefs.h
//  foo_simplaylist_mac
//
//  Preferences' Browsing box (p7-design W14, 3.12, D210): the suite switch jl.browsing.mode as a checkbox, its note, the
//  two layout lines its buttons copy, and the button that shows the welcome sheet again (p8-design Z7, 4.6). UI/SimPlaylistPreferences.mm builds the box from these, reads the key when the
//  page opens and when the router applies a change (K4), and writes it only when the checkbox is clicked: opening the page
//  writes nothing, so with the key absent it stays absent.
//
//  The router reads the key as on only at 1, and any other value as off (jl_router::Router::browsingOn), so the box is
//  checked exactly then, and a click writes 1 or 0 and nothing else.
//
//  Pure C++. Tested by Tests/BrowsingPrefsTests.cpp.
//

#pragma once

#include "RolePanelPlan.h"

#include <cstdint>
#include <string>

namespace simplaylist {

inline constexpr const char *kBrowsingBoxTitle = "Browsing";
inline constexpr const char *kBrowsingCheckboxTitle =
    "Play from the Browser in a Now Playing playlist (your playlists stay untouched)";
inline constexpr const char *kBrowsingNote =
    "Adds two playlists, Browser and Now Playing, the first time they're needed. ⌘Z in Now Playing brings back what "
    "a Play replaced. Turning this off leaves them as ordinary playlists. Other JL components follow this setting once "
    "they support it.";
inline constexpr const char *kCopyBrowserLineTitle = "Copy Browser Panel Line";
inline constexpr const char *kCopyNowPlayingLineTitle = "Copy Now Playing Panel Line";
// Z7 (p8-design 4.6): shows the welcome sheet again, on the Preferences window.
inline constexpr const char *kWelcomeSheetButtonTitle = "Welcome Sheet…";

// The checkbox for the key's value: checked at 1 only, as the router reads it.
inline bool browsingBoxChecked(int64_t mode) {
    return mode == 1;
}

// What a click writes for the checkbox's new state: 1 checked, 0 not.
inline int64_t browsingModeOfBox(bool checked) {
    return checked ? 1 : 0;
}

// The layout line of a role panel, as its button puts it on the clipboard: "simplaylist jl_bind=role:browser" or
// "simplaylist jl_bind=role:nowplaying". Core/PanelHostParams.h's parse reads it back to that role.
inline std::string roleLayoutLine(PanelRole role) {
    return role == PanelRole::Browser ? "simplaylist jl_bind=role:browser" : "simplaylist jl_bind=role:nowplaying";
}

}  // namespace simplaylist
