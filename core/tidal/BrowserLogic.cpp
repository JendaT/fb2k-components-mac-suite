//
//  BrowserLogic.cpp
//

#include "tidal/BrowserLogic.h"

#include "common/Text.h"
#include "tidal/URLUtils.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

// MARK: Pasted links

// "https://listen.tidal.com/album/<A>/track/<T>": parseUrl stops at the
// album, so the track segment right after the album ID is read here. It
// goes through the parser as tidal://track/<T>, which applies the same ID
// validation as every other link. Nothing when there is no valid track segment.
static std::optional<std::string> trackIdAfterAlbum(std::string_view link) {
    const std::vector<std::string> parts = urlPathParts(link).value_or(std::vector<std::string>());
    for (std::size_t i = 0; i + 3 < parts.size(); ++i) {
        if (text::lower(parts[i]) != "album") continue;
        if (text::lower(parts[i + 2]) != "track") return std::nullopt;
        const auto parsed = parseUrl("tidal://track/" + parts[i + 3]);
        if (!parsed || parsed->type != ContentType::Track) return std::nullopt;
        return parsed->id;
    }
    return std::nullopt;
}

std::optional<PastedLink> pastedLink(std::string_view query) {
    const std::string_view link = text::trim(query);
    if (link.empty() || !mayBeTidalUrl(link)) return std::nullopt;

    if (const auto parsed = parseUrl(link)) {
        if (parsed->type == ContentType::Track) return PastedLink{PastedLinkKind::Track, parsed->id, {}};
        if (parsed->type == ContentType::Album) {
            const auto trackId = trackIdAfterAlbum(link);
            return PastedLink{trackId ? PastedLinkKind::Track : PastedLinkKind::Album, trackId.value_or(""), parsed->id};
        }
        return PastedLink{};
    }
    // A TIDAL address the parser cannot read (a mix, a video, a malformed ID)
    // is still a link: searching for its text finds nothing.
    return isTidalUrl(link) ? std::optional(PastedLink{}) : std::nullopt;
}

// MARK: Active-list selection

bool isShowingTracks(BrowseMode mode, SearchType type, LibrarySection section) {
    switch (mode) {
        case BrowseMode::AlbumTracks:
        case BrowseMode::ArtistTopTracks:
        case BrowseMode::PlaylistTracks: return true;
        case BrowseMode::LibraryList: return section == LibrarySection::FavTracks;
        case BrowseMode::SearchResults: return type == SearchType::Tracks;
        default: return false;
    }
}

bool isShowingAlbums(BrowseMode mode, SearchType type, LibrarySection section) {
    switch (mode) {
        case BrowseMode::ArtistAlbums: return true;
        case BrowseMode::LibraryList: return section == LibrarySection::FavAlbums;
        case BrowseMode::SearchResults: return type == SearchType::Albums;
        default: return false;
    }
}

bool isShowingArtists(BrowseMode mode, SearchType type) {
    return mode == BrowseMode::SearchResults && type == SearchType::Artists;
}

bool isShowingPlaylists(BrowseMode mode, LibrarySection section) {
    return mode == BrowseMode::LibraryList && section == LibrarySection::Playlists;
}

bool isDrillDown(BrowseMode mode) {
    return mode != BrowseMode::SearchResults && mode != BrowseMode::LibraryList;
}

BrowseMode rootMode(PanelMode mode) {
    return mode == PanelMode::Library ? BrowseMode::LibraryList : BrowseMode::SearchResults;
}

// MARK: Rows and the search field

std::vector<std::int64_t> contextMenuRows(std::int64_t clickedRow, std::span<const std::int64_t> selection) {
    if (clickedRow >= 0 && std::ranges::find(selection, clickedRow) == selection.end()) return {clickedRow};
    return {selection.begin(), selection.end()};
}

std::int64_t contextMenuRow(std::int64_t clickedRow, std::int64_t selectedRow) {
    return clickedRow >= 0 ? clickedRow : selectedRow;
}

bool searchesAtEndOfEditing(bool isEnter, bool isSearchWaiting) { return isEnter || isSearchWaiting; }

// MARK: Pagination

bool shouldLoadMore(const ScrollState &state) {
    if (!state.hasMore || state.isLoadingMore || state.isSearching) return false;
    // Load more when within 100pt of the bottom
    return state.offset + state.visibleHeight >= state.contentHeight - 100;
}

std::int64_t offsetAfterSearchPage(std::int64_t requestOffset, std::int64_t returnedCount) {
    return requestOffset + returnedCount;
}

bool hasMorePages(std::int64_t returnedCount, std::int64_t pageSize) {
    return returnedCount >= pageSize;
}

// MARK: Navigation

bool backReturnsToArtistAlbums(BrowseMode mode, bool hasArtist) {
    // Both of these are reached *from* an artist's album list, so back belongs
    // there. Playlist tracks and library drill-downs have no artist level.
    return hasArtist && (mode == BrowseMode::ArtistTopTracks || mode == BrowseMode::AlbumTracks);
}

// MARK: Quality badge

std::optional<std::string> displayQuality(const std::optional<std::string> &audioQuality,
                                          const std::optional<std::vector<std::string>> &mediaTags) {
    // No mediaMetadata in the response: nothing better to go on.
    if (!mediaTags) return audioQuality;

    // mediaTags lists the formats Tidal actually holds, so it decides in both
    // directions. Previously it could only cap a lossless claim downward, and a
    // release whose audioQuality lagged behind a HIRES_LOSSLESS tag was shown
    // as merely lossless.
    const auto has = [&](std::string_view tag) { return std::ranges::find(*mediaTags, tag) != mediaTags->end(); };
    if (has("HIRES_LOSSLESS")) return "HI_RES_LOSSLESS";
    const bool hasLossless = has("LOSSLESS") || has("MQA");

    const bool claimsLossless =
        audioQuality == "LOSSLESS" || audioQuality == "HI_RES" || audioQuality == "HI_RES_LOSSLESS";
    if (!claimsLossless) {
        // Tags promise lossless while audioQuality says otherwise: believe the tags.
        return hasLossless ? std::optional<std::string>("LOSSLESS") : audioQuality;
    }
    // A lossless claim is only kept when a lossless format is really on offer.
    return hasLossless ? audioQuality : std::optional<std::string>("HIGH");
}

// MARK: Mode-change no-op rules

bool isSearchTypeChangeNoOp(SearchType current, SearchType next, BrowseMode mode) {
    return next == current && mode == BrowseMode::SearchResults;
}

bool isLibrarySectionChangeNoOp(LibrarySection current, LibrarySection next, BrowseMode mode) {
    return next == current && mode == BrowseMode::LibraryList;
}

JL_COMPONENT_END
