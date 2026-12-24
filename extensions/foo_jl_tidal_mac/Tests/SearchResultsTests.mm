//
//  SearchResultsTests.mm
//  foo_jl_tidal_mac
//
//  The /v1/search request and answer: the types parameter, the URL (one kind
//  must be the exact URL the per-kind searches always sent), each kind's
//  block including playlists, totals, missing blocks and merging.
//

#import <Foundation/Foundation.h>
#import "../src/Core/TidalSearchResults.h"
#include "TestHarness.h"

static void testTypesParameter(void) {
    CHECK_STREQ(JLTidalSearchTypesParameter(JLTidalSearchKindTracks), @"TRACKS", "tracks");
    CHECK_STREQ(JLTidalSearchTypesParameter(JLTidalSearchKindPlaylists), @"PLAYLISTS", "playlists");
    CHECK_STREQ(JLTidalSearchTypesParameter(JLTidalSearchKindsAll), @"TRACKS,ALBUMS,ARTISTS,PLAYLISTS",
                "all four in fixed order");
    CHECK_STREQ(JLTidalSearchTypesParameter(JLTidalSearchKindPlaylists | JLTidalSearchKindTracks),
                @"TRACKS,PLAYLISTS", "order does not follow the caller");
    CHECK_STREQ(JLTidalSearchTypesParameter(0), @"", "none");
    CHECK_EQ(JLTidalSearchKindCount(JLTidalSearchKindsAll), 4u, "count all");
    CHECK_EQ(JLTidalSearchKindCount(JLTidalSearchKindAlbums), 1u, "count one");
    CHECK_EQ(JLTidalSearchKindCount((JLTidalSearchKinds)(1u << 9)), 0u, "unknown bits ignored");
}

static void testURL(void) {
    NSString *base = @"https://api.tidal.com";
    // The literal formats of the per-kind methods before the service existed.
    NSString *legacyTracks = [NSString stringWithFormat:@"%@/v1/search?query=%@&types=TRACKS&limit=%ld&offset=%ld",
                              base, @"a%20b", (long)50, (long)100];
    NSString *legacyAlbums = [NSString stringWithFormat:@"%@/v1/search?query=%@&types=ALBUMS&limit=%ld&offset=%ld",
                              base, @"q", (long)50, (long)0];
    NSString *legacyArtists = [NSString stringWithFormat:@"%@/v1/search?query=%@&types=ARTISTS&limit=%ld&offset=%ld",
                               base, @"q", (long)25, (long)0];
    CHECK_STREQ(JLTidalSearchURLString(base, @"a%20b", JLTidalSearchKindTracks, 50, 100), legacyTracks,
                "one kind: today's track URL");
    CHECK_STREQ(JLTidalSearchURLString(base, @"q", JLTidalSearchKindAlbums, 50, 0), legacyAlbums,
                "one kind: today's album URL");
    CHECK_STREQ(JLTidalSearchURLString(base, @"q", JLTidalSearchKindArtists, 25, 0), legacyArtists,
                "one kind: today's artist URL");
    CHECK_STREQ(JLTidalSearchURLString(base, @"q", JLTidalSearchKindsAll, 10, 0),
                @"https://api.tidal.com/v1/search?query=q&types=TRACKS,ALBUMS,ARTISTS,PLAYLISTS&limit=10&offset=0",
                "multi-kind URL");
    CHECK([NSURL URLWithString:JLTidalSearchURLString(base, @"q", JLTidalSearchKindsAll, 10, 0)] != nil,
          "multi-kind URL parses");
}

static NSDictionary *block(NSArray *items, id total) {
    NSMutableDictionary *d = [@{@"limit": @50, @"offset": @0, @"items": items} mutableCopy];
    if (total) d[@"totalNumberOfItems"] = total;
    return d;
}

static NSDictionary *fullResponse(void) {
    return @{
        @"tracks": block(@[@{@"id": @1, @"title": @"T1"}, @{@"id": @2, @"title": @"T2"}], @120),
        @"albums": block(@[@{@"id": @10, @"title": @"A1", @"artist": @{@"name": @"X"}}], @7),
        @"artists": block(@[@{@"id": @20, @"name": @"Ar"}], @1),
        @"playlists": block(@[@{@"uuid": @"pl-1", @"title": @"P1", @"numberOfTracks": @12,
                                @"squareImage": @"aa-bb"},
                              @{@"title": @"no id"}], @33),
        @"videos": block(@[@{@"id": @99}], @5),
        @"topHit": @{@"type": @"TRACKS", @"value": @{@"id": @1}},
    };
}

static void testParseAllKinds(void) {
    JLTidalSearchResults *r = [JLTidalSearchResults resultsFromResponse:fullResponse() kinds:JLTidalSearchKindsAll];
    CHECK_EQ(r.requestedKinds, JLTidalSearchKindsAll, "requested");
    CHECK_EQ(r.presentKinds, JLTidalSearchKindsAll, "all four blocks present");
    CHECK_EQ(r.tracks.count, 2u, "tracks");
    CHECK_STREQ(r.tracks[1].trackID, @"2", "track order kept");
    CHECK_EQ(r.albums.count, 1u, "albums");
    CHECK_STREQ(r.albums[0].artist, @"X", "album artist");
    CHECK_EQ(r.artists.count, 1u, "artists");
    CHECK_EQ(r.playlists.count, 1u, "playlist without an id dropped");
    CHECK_STREQ(r.playlists[0].playlistUUID, @"pl-1", "playlist uuid");
    CHECK_EQ(r.playlists[0].numberOfTracks, 12, "playlist track count");
    CHECK_EQ(r.totalTracks, 120, "track total");
    CHECK_EQ(r.totalAlbums, 7, "album total");
    CHECK_EQ(r.totalArtists, 1, "artist total");
    CHECK_EQ(r.totalPlaylists, 33, "playlist total");
    CHECK_EQ([r countForKind:JLTidalSearchKindTracks], 2u, "countForKind tracks");
    CHECK_EQ([r countForKind:JLTidalSearchKindPlaylists], 1u, "countForKind playlists");
    CHECK_EQ([r countForKind:JLTidalSearchKindsAll], 0u, "countForKind takes one kind");
}

static void testParseOnlyRequested(void) {
    JLTidalSearchResults *r = [JLTidalSearchResults resultsFromResponse:fullResponse() kinds:JLTidalSearchKindTracks];
    CHECK_EQ(r.presentKinds, JLTidalSearchKindTracks, "only the requested block is read");
    CHECK_EQ(r.albums.count, 0u, "unrequested albums ignored");
    CHECK_EQ(r.totalAlbums, -1, "unrequested total unknown");
}

static void testMissingAndMalformedBlocks(void) {
    NSDictionary *json = @{
        @"tracks": block(@[@{@"id": @1}], nil),
        @"albums": @{@"items": @"not an array"},
        @"artists": @[@"not a dictionary"],
    };
    JLTidalSearchResults *r = [JLTidalSearchResults resultsFromResponse:json kinds:JLTidalSearchKindsAll];
    CHECK_EQ(r.presentKinds, JLTidalSearchKindTracks, "only a dictionary with an items array counts");
    CHECK_EQ(r.totalTracks, -1, "absent total is -1");
    CHECK(r.albums != nil && r.albums.count == 0, "malformed block: empty, never nil");
    CHECK(r.playlists != nil && r.playlists.count == 0, "missing block: empty");
    CHECK_EQ(r.totalPlaylists, -1, "missing block total -1");

    JLTidalSearchResults *bad = [JLTidalSearchResults resultsFromResponse:@[@1] kinds:JLTidalSearchKindsAll];
    CHECK_EQ(bad.presentKinds, 0u, "non-dictionary response: nothing present");
    JLTidalSearchResults *none = [JLTidalSearchResults resultsFromResponse:nil kinds:JLTidalSearchKindTracks];
    CHECK(none.tracks != nil && none.tracks.count == 0, "nil response: empty arrays");

    NSDictionary *nullTotal = @{@"tracks": @{@"items": @[], @"totalNumberOfItems": [NSNull null]}};
    JLTidalSearchResults *n = [JLTidalSearchResults resultsFromResponse:nullTotal kinds:JLTidalSearchKindTracks];
    CHECK_EQ(n.totalTracks, -1, "NSNull total is -1");
    CHECK_EQ(n.presentKinds, JLTidalSearchKindTracks, "empty items still present");
}

static void testEmptyAndMerge(void) {
    JLTidalSearchResults *empty = [JLTidalSearchResults emptyResultsForKinds:JLTidalSearchKindsAll];
    CHECK_EQ(empty.requestedKinds, JLTidalSearchKindsAll, "empty keeps requested kinds");
    CHECK_EQ(empty.presentKinds, 0u, "empty has nothing present");
    CHECK_EQ(empty.totalTracks, -1, "empty totals unknown");

    JLTidalSearchResults *tracksOnly =
        [JLTidalSearchResults resultsFromResponse:fullResponse() kinds:JLTidalSearchKindTracks];
    JLTidalSearchResults *albumsOnly =
        [JLTidalSearchResults resultsFromResponse:fullResponse() kinds:JLTidalSearchKindAlbums];
    JLTidalSearchResults *missingAlbums =
        [JLTidalSearchResults resultsFromResponse:@{} kinds:JLTidalSearchKindAlbums];

    JLTidalSearchResults *merged = [[empty resultsByMergingResults:tracksOnly] resultsByMergingResults:albumsOnly];
    CHECK_EQ(merged.presentKinds, JLTidalSearchKindTracks | JLTidalSearchKindAlbums, "merged present kinds");
    CHECK_EQ(merged.requestedKinds, JLTidalSearchKindsAll, "requested is the union");
    CHECK_EQ(merged.tracks.count, 2u, "tracks taken");
    CHECK_EQ(merged.albums.count, 1u, "albums taken");
    CHECK_EQ(merged.totalAlbums, 7, "album total taken");
    CHECK_EQ(merged.totalArtists, -1, "artists untouched");

    JLTidalSearchResults *kept = [merged resultsByMergingResults:missingAlbums];
    CHECK_EQ(kept.albums.count, 1u, "a block the other lacks is not overwritten");
    CHECK_EQ(kept.totalAlbums, 7, "nor its total");
}

int main(void) {
    @autoreleasepool {
        testTypesParameter();
        testURL();
        testParseAllKinds();
        testParseOnlyRequested();
        testMissingAndMalformedBlocks();
        testEmptyAndMerge();
    }
    return testHarnessFinish("SearchResults");
}
