//
//  LocalScope.h
//  foo_simplaylist_mac
//
//  The split of Local's results (U3-1 P6, H7; a test setting, search_split_local, off by default): Library, the tracks
//  that came from the Media Library, and Elsewhere, the tracks only playlists hold, shown as "Only in Playlists" (S46).
//
//  The rule is the corpus's own (CorpusDedup.h, as fb2k/LocalCorpus.h takes it): the library's tracks first,
//  then the playlists', each track kept at its first place. So a Build's row says its scope: the rows below libraryRows
//  (CorpusDedup::libraryKept()) are the library's. A track the library holds stays Library when a playlist holds it too,
//  under another Unicode form of its path included (CorpusDedupTests); a library file a playlist reaches through another
//  path (a link, a /Volumes path against mac-volume://) is another track, so that one counts as Elsewhere (D27).
//
//  With the split on, the host lists Local as two sources, Library then Elsewhere, each searched and resolved in its
//  scope; off, as one, All.
//
//  Pure C++: checked by Scripts/check_sdk_free.sh.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

enum class LocalScope { All, Library, Elsewhere };

namespace search {
// The core engine's debounce_ms() (S30). The host waits it for query syntax under either engine too (S36): syntax
// always runs on the core.
inline constexpr uint32_t kLocalCoreDebounceMs = 150;
// The corpus snapshot's slice: at most this many playlist tracks a turn on main (S30). The search trial reads playlists in the
// same slices (snap_slice_ms).
inline constexpr size_t kLocalSliceTracks = 8192;
}  // namespace search

// A Build row's scope.
inline LocalScope scopeOf(size_t row, size_t libraryRows) {
    return row < libraryRows ? LocalScope::Library : LocalScope::Elsewhere;
}

// Whether a scope holds a Build row: All holds every row.
inline bool inScope(LocalScope scope, size_t row, size_t libraryRows) {
    return scope == LocalScope::All || scopeOf(row, libraryRows) == scope;
}

// Local's sources in a session, in order: one, All, or with the split on, Library then Elsewhere.
inline std::vector<LocalScope> localScopes(bool split) {
    if (split) return {LocalScope::Library, LocalScope::Elsewhere};
    return {LocalScope::All};
}

// Elsewhere's name as shown (S46: "Elsewhere" didn't say where).
inline constexpr const char *kPlaylistsOnlyName = "Only in Playlists";

// A Local source's name on its line and header: the provider's for All.
inline std::string localScopeName(LocalScope scope, const std::string &providerName) {
    switch (scope) {
        case LocalScope::Library: return "Library";
        case LocalScope::Elsewhere: return kPlaylistsOnlyName;
        case LocalScope::All: break;
    }
    return providerName;
}

// What a Local source searches, its line's tooltip (S46).
inline const char *localScopeNote(LocalScope scope) {
    switch (scope) {
        case LocalScope::Library: return "Tracks in your Media Library.";
        case LocalScope::Elsewhere: return "Tracks your playlists hold that aren't in your Media Library.";
        case LocalScope::All: break;
    }
    return "Your Media Library and all your playlists.";
}

// The search strip's right-click menu item that turns the split on and off (D17), and its tooltip (D27).
inline constexpr const char *kSplitLocalTitle = "Split Local Results (Test)";
inline constexpr const char *kSplitLocalToolTip =
    "Splits Local into Library and Only in Playlists. A library file reached through another path, such as a link or a "
    "/Volumes path, counts as Only in Playlists.";

JL_COMPONENT_END
