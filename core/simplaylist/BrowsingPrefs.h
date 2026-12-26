//
//  BrowsingPrefs.h
//  foo_simplaylist_mac
//
//  Browsing's switch as SimPlaylist reads it, and what Preferences' Browsing box said (p7-design W14, 3.12, D210).
//
//  D250 (p9-design P9-1) hid Browsing in 2.0: with kBrowsingOffered (Core/BrowsingOffered.h) false, effectiveBrowsingMode
//  makes the play router read its switch, jl_router::kModeKey ("jl.browsing.enabled", N16), as a probe's value when there
//  is one and as 0 otherwise. Unified search brings it back (U2-2, design 4.2): kBrowsingOffered is true, so the stored
//  value counts, and the "Browsing and Search" card (S20) of Preferences' Behavior page (S47) holds the checkbox, the
//  search engine, the search mode and Local's split (S43), and the panel lines: Search, Browser,
//  Now Playing, and File Info (display-profiles design B.5).
//  Integration/PlayRouterService.mm's browsingModeRead is effectiveBrowsingMode's one caller. The Welcome Sheet button's
//  title (p8-design Z7, 4.6) is the page's.
//
//  The router reads the switch as on only at 1, and any other value as off (jl_router::Router::browsingOn), so the box
//  was checked exactly then, and a click wrote 1 or 0 and nothing else.
//
//  Pure C++. Tested by Tests/BrowsingPrefsTests.cpp.
//

#pragma once

#include "BrowsingOffered.h"
#include "RolePanelPlan.h"
#include "common/Base.h"

#include <cstdint>
#include <functional>
#include <optional>
#include <string>

JL_COMPONENT_BEGIN(simplaylist)

// S20: the Behavior page's second card (S47).
inline constexpr const char *kBrowsingSearchCardTitle = "Browsing and Search";
inline constexpr const char *kBrowsingCheckboxTitle =
    "Play from the Browser in a Now Playing playlist (your playlists stay untouched)";
inline constexpr const char *kBrowsingNote =
    "Adds two playlists, Browser and Now Playing, the first time they're needed. ⌘Z in Now Playing brings back what "
    "a Play replaced. Turning this off leaves them as ordinary playlists; turning it on again uses the same two and "
    "replaces what is in them. Other JL components follow this setting once they support it.";
inline constexpr const char *kCopyBrowserLineTitle = "Copy Browser Panel Line";
inline constexpr const char *kCopyNowPlayingLineTitle = "Copy Now Playing Panel Line";
inline constexpr const char *kCopySearchLineTitle = "Copy Search Panel Line";
inline constexpr const char *kCopyFileInfoLineTitle = "Copy File Info Panel Line";
// The search engine (S30): the config key search_engine, 0 foobar2000's index, 1 SimPlaylist's own. The pop-up's items are
// in the key's order.
inline constexpr const char *kSearchEngineHeading = "Search engine";
inline constexpr const char *kSearchEngineItems[] = {"foobar2000", "SimPlaylist (fast)"};
inline constexpr const char *kSearchEngineHint =
    "A search with field syntax, such as artist HAS bach, always uses foobar2000's.";
// The search mode (S43, K2): the config key search_mode, 0 Preview, 1 Instant. The pop-up's items, in the key's order, are
// the search strip's two radio items too.
inline constexpr const char *kSearchModeHeading = "Search results";
inline constexpr const char *kSearchModeItems[] = {"Preview while typing", "Fill the Browser as you type"};
inline constexpr const char *kSearchModeHint =
    "Fill needs Browsing, a Browser panel and a local source; Return always shows.";
// Under it the split's checkbox (K5): search_split_local, with the strip's own title and tooltip (Core/LocalScope.h).
inline constexpr const char *kSplitLocalHint =
    "Local lists two sources: tracks in your Media Library, and tracks only your playlists hold.";
inline constexpr const char *kPanelLinesHeading = "Panel lines";
inline constexpr const char *kPanelLinesHint = "Copies a line to paste into the layout editor or a JL Shell layout.";
// The heading's (?): what each of the four panels is, then how to place one.
inline constexpr const char *kPanelLinesTopic = "Panel lines";
inline constexpr const char *kPanelLinesHelp =
    "Each button copies one line that adds a panel to your layout. JL Shell's Playlist page choice \"SimPlaylist with "
    "Search\" adds the search panel for you; these lines are for any other layout.\n"
    "\n"
    "Search panel: a search field, a line per source under it, and a Browser below them. Return shows the results in "
    "its Browser.\n"
    "\n"
    "Browser panel: shows the Browser playlist on its own, where search results and Show in Browser land. Use it with a "
    "search panel that has no Browser of its own, or to see results somewhere else in the window.\n"
    "\n"
    "Now Playing panel: shows the Now Playing playlist, which a Play from the Browser fills, so what plays stays in view "
    "while you browse.\n"
    "\n"
    "File Info panel: the selected track's tags, technical details and file location, or the playing track's when nothing "
    "is selected.\n"
    "\n"
    "To add one:\n"
    "1. Click its button.\n"
    "2. Open View › Layout › Edit Layout…\n"
    "3. Paste the line where the panel should go, indented like its neighbours (one space per level).\n"
    "4. Click Apply.";
// jl_search's prompt at the first verb while Browsing is off (unified-search design 3.2, line 433). [Turn On Browsing]
// writes what the card's checkbox writes; [Not Now] clears the prompt.
inline constexpr const char *kSearchBrowsingPrompt =
    "Search results go into a Browser playlist, and playing from it fills a Now Playing playlist. Your own playlists stay "
    "untouched. A Browser playlist is added now, and a Now Playing playlist when you first play.";
inline constexpr const char *kTurnOnBrowsingTitle = "Turn On Browsing";
inline constexpr const char *kNotNowTitle = "Not Now";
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
// "simplaylist jl_bind=role:nowplaying". PanelHostParams.h's parse reads it back to that role.
inline std::string roleLayoutLine(PanelRole role) {
    return role == PanelRole::Browser ? "simplaylist jl_bind=role:browser" : "simplaylist jl_bind=role:nowplaying";
}

// The search element's layout line (U2-2): its name alone, which match_name takes (Integration/SearchElement.mm).
inline std::string searchLayoutLine() {
    return "jl_search";
}

// The File Info element's layout line (display-profiles design B.5): its name alone, Core/FileInfoModel.h's kLayoutLine,
// which match_name takes (Integration/FileInfoElement.mm).
inline std::string fileInfoLayoutLine() {
    return "jl_fileinfo";
}

// The engine pop-up's item for the key's value: 1 SimPlaylist's own, any other value foobar2000's, as Local reads it.
inline int searchEngineItem(int64_t value) {
    return value == 1 ? 1 : 0;
}

JL_COMPONENT_END
