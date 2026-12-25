// The /v1/search request and answer: types, URL, each kind's block, totals, missing blocks and merging.
#include "tidal/SearchResults.h"
#include "common/Url.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

namespace {

SearchResults read(const std::string& text, SearchKinds kinds = kAllSearchKinds) {
    const auto json = parseJson(text);
    return readSearchResults(&json.value(), kinds);
}

const std::string kFull = R"({
    "tracks":{"limit":50,"offset":0,"items":[{"id":1,"title":"T1"},{"id":2,"title":"T2"}],"totalNumberOfItems":120},
    "albums":{"limit":50,"offset":0,"items":[{"id":10,"title":"A1","artist":{"name":"X"}}],"totalNumberOfItems":7},
    "artists":{"items":[{"id":20,"name":"Ar"}],"totalNumberOfItems":1},
    "playlists":{"items":[{"uuid":"pl-1","title":"P1","numberOfTracks":12,"squareImage":"aa-bb"},{"title":"no id"}],"totalNumberOfItems":33},
    "videos":{"items":[{"id":99}],"totalNumberOfItems":5},"topHit":{"type":"TRACKS","value":{"id":1}}})";

}

TEST(types) {
    CHECK_EQ(searchTypes(SearchTracks), "TRACKS");
    CHECK_EQ(searchTypes(SearchPlaylists), "PLAYLISTS");
    CHECK_EQ(searchTypes(kAllSearchKinds), "TRACKS,ALBUMS,ARTISTS,PLAYLISTS");
    CHECK_EQ(searchTypes(SearchPlaylists | SearchTracks), "TRACKS,PLAYLISTS");
    CHECK_EQ(searchTypes(0), "");
    CHECK_EQ(searchKindCount(kAllSearchKinds), 4u);
    CHECK_EQ(searchKindCount(SearchAlbums), 1u);
    CHECK_EQ(searchKindCount(1u << 9), 0u);
}

TEST(addresses) {
    const std::string base = "https://api.tidal.com";
    CHECK_EQ(searchUrl(base, "a%20b", SearchTracks, 50, 100), base + "/v1/search?query=a%20b&types=TRACKS&limit=50&offset=100");
    CHECK_EQ(searchUrl(base, "q", SearchAlbums, 50, 0), base + "/v1/search?query=q&types=ALBUMS&limit=50&offset=0");
    CHECK_EQ(searchUrl(base, "q", SearchArtists, 25, 0), base + "/v1/search?query=q&types=ARTISTS&limit=25&offset=0");
    const std::string all = searchUrl(base, "q", kAllSearchKinds, 10, 0);
    CHECK_EQ(all, base + "/v1/search?query=q&types=TRACKS,ALBUMS,ARTISTS,PLAYLISTS&limit=10&offset=0");
    CHECK(url::cleanLikeNSURL(all) == all);
}

TEST(allKinds) {
    const SearchResults r = read(kFull);
    CHECK_EQ(r.requested, kAllSearchKinds);
    CHECK_EQ(r.present, kAllSearchKinds);
    CHECK_EQ(r.tracks.items.size(), 2u);
    CHECK_EQ(r.tracks.items[1]->id, "2");
    CHECK_EQ(r.albums.items.size(), 1u);
    CHECK(r.albums.items[0]->artist == "X");
    CHECK_EQ(r.artists.items.size(), 1u);
    CHECK_EQ(r.playlists.items.size(), 1u);
    CHECK_EQ(r.playlists.items[0]->uuid, "pl-1");
    CHECK_EQ(r.playlists.items[0]->numberOfTracks, 12);
    CHECK_EQ(r.tracks.total, 120);
    CHECK_EQ(r.albums.total, 7);
    CHECK_EQ(r.artists.total, 1);
    CHECK_EQ(r.playlists.total, 33);
    CHECK_EQ(r.count(SearchTracks), 2u);
    CHECK_EQ(r.count(SearchPlaylists), 1u);
    CHECK_EQ(r.count(kAllSearchKinds), 0u);
}

TEST(onlyRequestedKinds) {
    const SearchResults r = read(kFull, SearchTracks);
    CHECK_EQ(r.present, SearchKinds(SearchTracks));
    CHECK_EQ(r.albums.items.size(), 0u);
    CHECK_EQ(r.albums.total, -1);
}

TEST(missingAndMalformedBlocks) {
    const SearchResults r = read(R"({"tracks":{"items":[{"id":1}]},"albums":{"items":"not an array"},"artists":["not an object"]})");
    CHECK_EQ(r.present, SearchKinds(SearchTracks));
    CHECK_EQ(r.tracks.total, -1);
    CHECK(r.albums.items.empty());
    CHECK(r.playlists.items.empty());
    CHECK_EQ(r.playlists.total, -1);
    CHECK_EQ(read("[1]").present, 0u);
    CHECK(readSearchResults(nullptr, SearchTracks).tracks.items.empty());

    const SearchResults noTotal = read(R"({"tracks":{"items":[],"totalNumberOfItems":null}})", SearchTracks);
    CHECK_EQ(noTotal.tracks.total, -1);
    CHECK_EQ(noTotal.present, SearchKinds(SearchTracks));
}

TEST(merging) {
    const SearchResults empty{.requested = kAllSearchKinds};
    CHECK_EQ(empty.present, 0u);
    CHECK_EQ(empty.tracks.total, -1);

    const SearchResults merged = empty.mergedWith(read(kFull, SearchTracks)).mergedWith(read(kFull, SearchAlbums));
    CHECK_EQ(merged.present, SearchTracks | SearchAlbums);
    CHECK_EQ(merged.requested, kAllSearchKinds);
    CHECK_EQ(merged.tracks.items.size(), 2u);
    CHECK_EQ(merged.albums.items.size(), 1u);
    CHECK_EQ(merged.albums.total, 7);
    CHECK_EQ(merged.artists.total, -1);

    // A block the other lacks is not overwritten.
    const SearchResults kept = merged.mergedWith(read("{}", SearchAlbums));
    CHECK_EQ(kept.albums.items.size(), 1u);
    CHECK_EQ(kept.albums.total, 7);
    CHECK_EQ((SearchResults{.requested = SearchTracks}).mergedWith(read("{}", SearchAlbums)).requested, SearchTracks | SearchAlbums);
}
