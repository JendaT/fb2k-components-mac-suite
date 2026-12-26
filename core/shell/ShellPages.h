//
//  ShellPages.h
//  foo_jl_shell
//
//  Rules for the content pages that come from SimPlaylist 2.1's Browser page
//  (jl_search, the "SimPlaylist with Browser" choice).
//  tests/ShellPagesTests.cpp covers them. ColumnContents,
//  ActivePlaylistWatch and the shell's view apply them.
//
//  - S2: in a layout with a Browser page, the visualisation pane's fold is
//    kept per content page. A page with no fold of its own uses pane_open,
//    the one state every page shared before (and which every toggle still
//    writes); the Browser page starts folded. The first toggle gives every
//    page of the layout without a fold of its own the one it shows then
//    (foldsAfterToggle), so no toggle moves another page through
//    pane_open. A layout without a Browser page keeps the one shared state,
//    as before, and so does "Spectrogram over the Playlist", whose pane
//    covers every page.
//  - S4: SimPlaylist's Cmd+Shift+F asks the shell to show its Browser page
//    (shared/jl_search_page.h).
//  - S5: making the Browser playlist active shows the Browser page; making
//    another playlist active while the Browser page shows shows the Playlist
//    page. Only while Browsing is on. A change made while a mouse button is
//    down (plorg activates a playlist while a drag hovers its row) waits for
//    the button to come up, and is applied then only if it still holds.
//

#pragma once

#include "common/Base.h"

#include <array>
#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(shell)

// --- S2: the pane's fold per content page -----------------------------------

/// Each content page's own fold, by element name: true for open.
using PageFolds = std::map<std::string, bool>;

/// pane_open_pages's stored form: "element=0" or "element=1" entries,
/// comma-separated ("simplaylist=1,jl_search=0"). Entries and their two
/// halves are trimmed; an entry without '=', with an empty name or with a
/// value other than 0 or 1 is skipped; a later entry for a name wins.
PageFolds parsePageFolds(const std::string& stored);

/// The stored form, entries in name order; "" for none. A name that is
/// empty or holds ',' or '=' can't be read back and is left out.
std::string pageFoldsToStored(const PageFolds& folds);

/// Whether pane folds follow the page: only in a layout with a Browser
/// page, and not while the pane mode puts an overlay over the pages.
bool foldFollowsPage(bool hasBrowserPage, bool overlay);

/// Whether `element`'s page wants the pane open: its own fold, else folded
/// for the Browser page, else `shared` (pane_open).
bool pageWantsPaneOpen(const PageFolds& folds, const std::string& element, bool shared);

/// The folds to store after a toggle on `toggled` to `open`: first every
/// page of `pages` (the layout's content pages) without a fold of its own
/// gets the one it shows now, pageWantsPaneOpen with `shared` (pane_open
/// before the toggle), so pane_open changing with the toggle moves no other
/// page; then `toggled` gets `open`. Entries for other pages are kept.
PageFolds foldsAfterToggle(const PageFolds& folds, const std::vector<std::string>& pages, const std::string& toggled,
                           bool open, bool shared);

// --- S4, S5: which page to show -----------------------------------------------

/// The Browser page: the first page whose element is kSearchPageElement
/// (jl_search); -1 for none.
int browserPageIndex(const std::vector<std::string>& pages);

/// The Playlist page: the first page that shows the active playlist,
/// SimPlaylist (simplaylist) or foobar2000's playlist view (playlist);
/// -1 for none.
int playlistPageIndex(const std::vector<std::string>& pages);

/// The suite keys S5 reads, full configStore names as SimPlaylist's play
/// router writes them (shared/JLPlayRouterCore.h on dev/simplaylist).
inline constexpr const char* kBrowsingEnabledKey = "jl.browsing.enabled";      // int: 1 on; absent or 0 off
inline constexpr const char* kBrowserOwnerKey = "jl.browsing.owner.browser";   // string: the Browser playlist's GUID

/// jl.browsing.enabled's stored value: Browsing is on only at 1.
bool browsingEnabled(int64_t stored);

/// A playlist GUID's 16 bytes in text order (Data1 and the rest
/// big-endian), as its 8-4-4-4-12 text reads.
using GuidBytes = std::array<uint8_t, 16>;

/// The owner key's text, as SimPlaylist writes it (pfc::print_guid):
/// exactly 8-4-4-4-12 hex digits, either case, nothing around them.
/// Anything else, and the null GUID, is none.
std::optional<GuidBytes> parseGuidText(const std::string& text);

enum class PageSwitch { None, Browser, Playlist };

/// What S5 decides from, at the moment a change is applied.
struct ActivationFacts {
    bool browsingOn = false;         // jl.browsing.enabled is 1
    bool toBrowserPlaylist = false;  // the playlist now active is the Browser playlist (its owner key)
    bool hasBrowserPage = false;
    bool hasPlaylistPage = false;
    bool browserPageShown = false;   // the Browser page is selected and nothing covers it
};

/// The page to show after the active playlist changed: the Browser page for
/// the Browser playlist unless it shows already; the Playlist page for any
/// other playlist while the Browser page shows; nothing with Browsing off
/// or without a Browser page.
PageSwitch pageForActivePlaylist(const ActivationFacts& facts);

/// The content pages as they show, and what S4 and S5 do with them.
struct ShownPages {
    std::vector<std::string> elements;
    int selected = -1;
    bool covered = false;  // an overlay is over them
};

/// S4: the Browser page's index, or -1 without one or if it shows already.
int requestedBrowserPage(const ShownPages& pages);

/// S5: the page to show and its index, or None and -1.
struct PageChoice {
    PageSwitch page = PageSwitch::None;
    int index = -1;
};
PageChoice activePlaylistPage(const ShownPages& pages, bool toBrowser, bool browsingOn);

/// S5 needs a Browser page and a window, and ends once foobar2000 quits.
bool followsActivePlaylist(const std::vector<std::string>& pages, bool inWindow, bool quitting);

/// The log lines, `shown` false if the pages hadn't loaded yet.
std::string browserRequestText(bool shown);
std::string pageChoiceText(PageSwitch page, bool shown);

/// A change made while a mouse button was down, applied at mouse-up only if
/// it still holds: the playlist active then (none for no active playlist)
/// isn't the one that was active before the change.
bool deferredChangeHolds(const std::optional<GuidBytes>& before, const std::optional<GuidBytes>& now);

JL_COMPONENT_END
