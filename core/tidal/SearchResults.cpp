//
//  SearchResults.cpp
//

#include "tidal/SearchResults.h"

#include "tidal/AnswerParser.h"
#include "tidal/JsonValues.h"

JL_COMPONENT_BEGIN(tidal)

// Request order of the `types=` value.
static constexpr std::pair<SearchKind, std::string_view> kTypeNames[] = {
    {SearchTracks, "TRACKS"},
    {SearchAlbums, "ALBUMS"},
    {SearchArtists, "ARTISTS"},
    {SearchPlaylists, "PLAYLISTS"},
};

std::size_t searchKindCount(SearchKinds kinds) {
    std::size_t count = 0;
    for (const auto &[kind, name] : kTypeNames) count += (kinds & kind) != 0;
    return count;
}

std::string searchTypes(SearchKinds kinds) {
    std::string types;
    for (const auto &[kind, name] : kTypeNames) {
        if (!(kinds & kind)) continue;
        if (!types.empty()) types += ',';
        types += name;
    }
    return types;
}

std::string searchUrl(std::string_view baseUrl, std::string_view encodedQuery, SearchKinds kinds, std::int64_t limit,
                      std::int64_t offset) {
    return std::string(baseUrl) + "/v1/search?query=" + std::string(encodedQuery) + "&types=" + searchTypes(kinds) +
           "&limit=" + std::to_string(limit) + "&offset=" + std::to_string(offset);
}

std::size_t SearchResults::count(SearchKinds kind) const {
    switch (kind) {
        case SearchTracks: return tracks.items.size();
        case SearchAlbums: return albums.items.size();
        case SearchArtists: return artists.items.size();
        case SearchPlaylists: return playlists.items.size();
        default: return 0;
    }
}

SearchResults SearchResults::mergedWith(const SearchResults &other) const {
    SearchResults merged = *this;
    merged.requested |= other.requested;
    merged.present |= other.present;
    if (other.present & SearchTracks) merged.tracks = other.tracks;
    if (other.present & SearchAlbums) merged.albums = other.albums;
    if (other.present & SearchArtists) merged.artists = other.artists;
    if (other.present & SearchPlaylists) merged.playlists = other.playlists;
    return merged;
}

SearchResults readSearchResults(const Json *json, SearchKinds kinds) {
    SearchResults results{.requested = kinds};
    const auto read = [&](SearchKind kind, std::string_view key, auto &block, auto readItems) {
        const Json *answer = kinds & kind ? member(json, key) : nullptr;
        const Json *items = member(answer, "items");
        if (!items || !items->asArray()) return;
        results.present |= kind;
        block.items = readItems(items);
        const Json *total = answer->find("totalNumberOfItems");
        if (isNumber(total)) block.total = *total->numberAsInt();
    };
    read(SearchTracks, "tracks", results.tracks, readTracks);
    read(SearchAlbums, "albums", results.albums, readAlbums);
    read(SearchArtists, "artists", results.artists, readArtists);
    read(SearchPlaylists, "playlists", results.playlists, readPlaylists);
    return results;
}

JL_COMPONENT_END
