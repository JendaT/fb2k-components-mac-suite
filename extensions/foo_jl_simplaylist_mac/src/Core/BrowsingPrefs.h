//
//  BrowsingPrefs.h
//  foo_simplaylist_mac
//
//  Browsing's switch as SimPlaylist reads it, and what Preferences' Browsing box said (p7-design W14, 3.12, D210).
//
//  D250 (p9-design P9-1): Browsing is built but hidden. kBrowsingOffered (Core/BrowsingOffered.h) is false, so
//  effectiveBrowsingMode makes the play router read its switch, jl_router::kModeKey ("jl.browsing.enabled", N16), as a
//  probe's value when there is one and as 0 otherwise, never from the store: a profile that holds 1 from testing behaves
//  as mode 0. Integration/PlayRouterService.mm's browsingModeRead is the one caller. The Browsing box is gone from the
//  page (P9-D3); its texts, the two role layout lines and the box's rules stay here with their tests, for the card
//  Browsing comes back with (unified search). The Welcome Sheet button's title (p8-design Z7, 4.6) is the page's.
//
//  The router reads the switch as on only at 1, and any other value as off (jl_router::Router::browsingOn), so the box
//  was checked exactly then, and a click wrote 1 or 0 and nothing else.
//
//  Pure C++. Tested by Tests/BrowsingPrefsTests.cpp.
//

#pragma once

#include "BrowsingOffered.h"
#include "RolePanelPlan.h"

#include <cstdint>
#include <functional>
#include <optional>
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

// The switch's value as the router reads it (P9-D2): the probe's value when it has one (its pin, or a value its overlay
// holds), else the stored value only while Browsing is offered, else 0. stored is never called while offered is false.
// The router then reads 1 as on and any other value, 7 say, as off.
inline int64_t effectiveBrowsingMode(std::optional<int64_t> probeValue, bool offered,
                                     const std::function<int64_t()> &stored) {
    if (probeValue) return *probeValue;
    return offered ? stored() : 0;
}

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
