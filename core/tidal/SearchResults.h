//
//  SearchResults.h
//
//  The /v1/search request and its answer: which kinds to ask for, the URL,
//  and the per-kind blocks of the response
//

#pragma once

#include "tidal/Models.h"

JL_COMPONENT_BEGIN(tidal)

using SearchKinds = std::uint32_t;  // a mask of SearchKind
enum SearchKind : SearchKinds {
    SearchTracks = 1u << 0,
    SearchAlbums = 1u << 1,
    SearchArtists = 1u << 2,
    SearchPlaylists = 1u << 3,
};
inline constexpr SearchKinds kAllSearchKinds = SearchTracks | SearchAlbums | SearchArtists | SearchPlaylists;

/// Number of kinds in `kinds` (unknown bits are ignored).
std::size_t searchKindCount(SearchKinds kinds);

/// The `types=` value: TRACKS,ALBUMS,ARTISTS,PLAYLISTS, in that order, for the
/// kinds in `kinds`. Empty for none.
std::string searchTypes(SearchKinds kinds);

/// GET <base>/v1/search?query=<q>&types=<types>&limit=<l>&offset=<o>.
/// `encodedQuery` is already percent-encoded as a query value.
std::string searchUrl(std::string_view baseUrl, std::string_view encodedQuery, SearchKinds kinds, std::int64_t limit,
                      std::int64_t offset);

/// One kind's block of the response.
template <class Model> struct SearchBlock {
    ListOf<Model> items;
    std::int64_t total = -1;  // `totalNumberOfItems`; -1 when the block or the field is absent
};

/// One page of a search, per kind.
struct SearchResults {
    /// The kinds the request asked for.
    SearchKinds requested = 0;

    /// The requested kinds whose block the response carried (an object with an
    /// `items` array). A requested kind missing here has no items.
    SearchKinds present = 0;

    SearchBlock<Track> tracks;
    SearchBlock<Album> albums;
    SearchBlock<Artist> artists;
    SearchBlock<Playlist> playlists;

    /// Number of items read for one kind.
    std::size_t count(SearchKinds kind) const;

    /// These results with `other`'s block taken for every kind `other` carries.
    /// Requested kinds are the union.
    SearchResults mergedWith(const SearchResults &other) const;
};

/// Only the requested kinds are read; each from its own block ("tracks",
/// "albums", "artists", "playlists").
SearchResults readSearchResults(const Json *json, SearchKinds kinds);

JL_COMPONENT_END
