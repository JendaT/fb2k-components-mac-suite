//
//  ShellPages.h
//  foo_jl_shell
//
//  Rules for the content pages that come from SimPlaylist 2.1's Browser page
//  (jl_search, the "SimPlaylist with Browser" choice). SDK-free;
//  Tests/ShellPagesTests.cpp covers them. UI/JLShellColumn applies them.
//
//  - S2: in a layout with a Browser page, the visualisation pane's fold is
//    kept per content page. A page with no fold of its own uses pane_open,
//    the one state every page shared before (and which every toggle still
//    writes); the Browser page starts folded. A layout without a Browser
//    page keeps the one shared state, as before, and so does "Spectrogram
//    over the Playlist", whose pane covers every page.
//

#pragma once

#include <map>
#include <string>
#include <vector>

namespace jlshell {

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

// --- The pages ------------------------------------------------------------------

/// The Browser page: the first page whose element is kSearchPageElement
/// (jl_search); -1 for none.
int browserPageIndex(const std::vector<std::string>& pages);

}  // namespace jlshell
