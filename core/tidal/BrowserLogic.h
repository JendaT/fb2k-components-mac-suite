//
//  BrowserLogic.h
//
//  Decisions of the browser panel: which result list is active for a given
//  (browseMode, searchType, librarySection), pagination gating and
//  offset/hasMore math, back-button routing, mode-change no-op rules, and
//  recognising a TIDAL link pasted into the search field. The panel owns the
//  state.
//

#pragma once

#include "tidal/BrowserState.h"
#include "common/Base.h"
#include <span>

JL_COMPONENT_BEGIN(tidal)

// MARK: Pasted links

/// What a TIDAL link typed or pasted into the search field points to.
enum class PastedLinkKind {
    Track,        // trackId set; albumId set when the link names it
    Album,        // albumId set
    Unsupported,  // a TIDAL link the browser cannot open (playlist, artist, ...)
};

struct PastedLink {
    PastedLinkKind kind = PastedLinkKind::Unsupported;
    std::string trackId, albumId;   // empty: none
};

/// The TIDAL link a search query is, or nothing for ordinary search text.
/// The query is trimmed of whitespace and newlines first. Track and album
/// links (tidal://, tidal.com, listen.tidal.com, with or without "browse/"
/// and share suffixes such as "?u") give their numeric IDs;
/// ".../album/<A>/track/<T>" is a track link with both IDs. Playlist,
/// artist and any other TIDAL link (mix, video, malformed ID) are
/// Unsupported, so the caller does not search for the URL's text.
std::optional<PastedLink> pastedLink(std::string_view query);

// MARK: Active-list selection

bool isShowingTracks(BrowseMode mode, SearchType type, LibrarySection section);
bool isShowingAlbums(BrowseMode mode, SearchType type, LibrarySection section);
bool isShowingArtists(BrowseMode mode, SearchType type);
bool isShowingPlaylists(BrowseMode mode, LibrarySection section);
bool isDrillDown(BrowseMode mode);

/// The mode a drill-down collapses back to.
BrowseMode rootMode(PanelMode mode);

// MARK: Rows and the search field

/// The rows a context-menu command acts on: the selection when the
/// right-clicked row is in it or no row was clicked (-1), otherwise the
/// clicked row alone. A right-click does not select a row.
std::vector<std::int64_t> contextMenuRows(std::int64_t clickedRow, std::span<const std::int64_t> selection);

/// The row of a command that takes one: the clicked one, otherwise the
/// selected one, or -1.
std::int64_t contextMenuRow(std::int64_t clickedRow, std::int64_t selectedRow);

/// Whether the end of editing in the search field searches. Enter does, at
/// once. Every other end, such as a click into the results, only runs a search
/// still waiting for its debounce: running the last one again would empty the
/// list under that click.
bool searchesAtEndOfEditing(bool isEnter, bool isSearchWaiting);

// MARK: Pagination

struct ScrollState {
    bool hasMore = false, isLoadingMore = false, isSearching = false;
    double offset = 0, visibleHeight = 0, contentHeight = 0;
};

/// Scroll-driven load-more gate: only when more pages exist, nothing is in
/// flight, and the view is within 100pt of the bottom.
bool shouldLoadMore(const ScrollState &state);

/// Search pagination is absolute: next offset = request offset + returned count.
std::int64_t offsetAfterSearchPage(std::int64_t requestOffset, std::int64_t returnedCount);

/// A full page implies more may exist; a short page ends pagination.
bool hasMorePages(std::int64_t returnedCount, std::int64_t pageSize);

// MARK: Navigation

/// Back steps one level: a drill-down entered from an artist returns to that
/// artist's album list, not all the way out to the search results. Only when
/// there is no artist context does back collapse to the root.
bool backReturnsToArtistAlbums(BrowseMode mode, bool hasArtist);

// MARK: Quality badge

/// Which quality label the browser should show for a track/album.
///
/// `audioQuality` reports the release's nominal quality, so a compilation whose
/// streamable master is lossy is still advertised as LOSSLESS — the list then
/// promises lossless that playback cannot deliver. `mediaTags` (Tidal's
/// mediaMetadata.tags) lists the formats that actually exist, so when it is
/// present and names no lossless format, the label is capped at "HIGH".
/// Missing `mediaTags` (field absent from the response) leave audioQuality alone.
///
/// Returns the raw quality token ("HI_RES_LOSSLESS", "LOSSLESS", "HIGH", ...)
/// for the caller to style.
std::optional<std::string> displayQuality(const std::optional<std::string> &audioQuality,
                                          const std::optional<std::vector<std::string>> &mediaTags);

// MARK: Mode-change no-op rules

/// Same type while already showing search results changes nothing.
bool isSearchTypeChangeNoOp(SearchType current, SearchType next, BrowseMode mode);

/// Same section while already showing the library list changes nothing.
bool isLibrarySectionChangeNoOp(LibrarySection current, LibrarySection next, BrowseMode mode);

JL_COMPONENT_END
