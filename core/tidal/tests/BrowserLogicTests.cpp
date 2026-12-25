//
//  BrowserLogicTests.mm
//  foo_jl_tidal_mac
//
//  Unit tests for browser panel decisions: the active-list matrix,
//  pagination gate and math, back-button routing, mode-change
//  no-op rules, and pasted-link recognition.
//

#import <Foundation/Foundation.h>
#import "../src/Core/BrowserLogic.h"
#include "TestHarness.h"

typedef JLTidalBrowserLogic Logic;

static void testActiveListMatrix(void) {
    // Exactly one list is active for every (mode, searchType, section) combo
    JLTidalBrowseMode modes[] = {
        JLTidalBrowseModeSearchResults, JLTidalBrowseModeAlbumTracks,
        JLTidalBrowseModeArtistTopTracks, JLTidalBrowseModeArtistAlbums,
        JLTidalBrowseModeLibraryList, JLTidalBrowseModePlaylistTracks,
    };
    for (size_t m = 0; m < 6; m++) {
        for (NSInteger st = 0; st <= 2; st++) {
            for (NSInteger ls = 0; ls <= 2; ls++) {
                int active = 0;
                active += [Logic isShowingTracksInBrowseMode:modes[m]
                                                  searchType:(JLTidalSearchType)st
                                              librarySection:(JLTidalLibrarySection)ls] ? 1 : 0;
                active += [Logic isShowingAlbumsInBrowseMode:modes[m]
                                                  searchType:(JLTidalSearchType)st
                                              librarySection:(JLTidalLibrarySection)ls] ? 1 : 0;
                active += [Logic isShowingArtistsInBrowseMode:modes[m]
                                                   searchType:(JLTidalSearchType)st] ? 1 : 0;
                active += [Logic isShowingPlaylistsInBrowseMode:modes[m]
                                                 librarySection:(JLTidalLibrarySection)ls] ? 1 : 0;
                CHECK_EQ(active, 1, "exactly one active list for mode=%zu st=%ld ls=%ld (got %d)",
                         m, (long)st, (long)ls, active);
            }
        }
    }

    // Spot-check the specific routing
    CHECK([Logic isShowingTracksInBrowseMode:JLTidalBrowseModeAlbumTracks
                                  searchType:JLTidalSearchTypeAlbums
                              librarySection:JLTidalLibrarySectionPlaylists],
          "album drill-down always shows tracks");
    CHECK([Logic isShowingAlbumsInBrowseMode:JLTidalBrowseModeArtistAlbums
                                  searchType:JLTidalSearchTypeTracks
                              librarySection:JLTidalLibrarySectionFavTracks],
          "artist albums drill-down always shows albums");
    CHECK([Logic isShowingTracksInBrowseMode:JLTidalBrowseModeLibraryList
                                  searchType:JLTidalSearchTypeAlbums
                              librarySection:JLTidalLibrarySectionFavTracks],
          "library fav-tracks shows tracks regardless of search type");
    CHECK([Logic isShowingArtistsInBrowseMode:JLTidalBrowseModeSearchResults
                                   searchType:JLTidalSearchTypeArtists],
          "artist search shows artists");
    CHECK([Logic isShowingPlaylistsInBrowseMode:JLTidalBrowseModeLibraryList
                                 librarySection:JLTidalLibrarySectionPlaylists],
          "library playlists section shows playlists");
}

static void testDrillDownAndRoot(void) {
    CHECK(![Logic isDrillDownMode:JLTidalBrowseModeSearchResults], "search results is root");
    CHECK(![Logic isDrillDownMode:JLTidalBrowseModeLibraryList], "library list is root");
    CHECK([Logic isDrillDownMode:JLTidalBrowseModeAlbumTracks], "album tracks is drill-down");
    CHECK([Logic isDrillDownMode:JLTidalBrowseModeArtistTopTracks], "artist top tracks is drill-down");
    CHECK([Logic isDrillDownMode:JLTidalBrowseModeArtistAlbums], "artist albums is drill-down");
    CHECK([Logic isDrillDownMode:JLTidalBrowseModePlaylistTracks], "playlist tracks is drill-down");

    CHECK_EQ([Logic rootModeForPanelMode:JLTidalPanelModeSearch],
             JLTidalBrowseModeSearchResults, "search panel roots at search results");
    CHECK_EQ([Logic rootModeForPanelMode:JLTidalPanelModeLibrary],
             JLTidalBrowseModeLibraryList, "library panel roots at library list");
}

static void testLoadMoreGate(void) {
    // Within 100pt of bottom, idle -> trigger
    CHECK([Logic shouldTriggerLoadMoreWithHasMore:YES isLoadingMore:NO isSearching:NO
                                     scrollOffset:850 visibleHeight:100 contentHeight:1000],
          "near bottom triggers");
    // Exactly at threshold (offset+visible == content-100) -> trigger
    CHECK([Logic shouldTriggerLoadMoreWithHasMore:YES isLoadingMore:NO isSearching:NO
                                     scrollOffset:800 visibleHeight:100 contentHeight:1000],
          "threshold boundary triggers");
    // Far from bottom -> no
    CHECK(![Logic shouldTriggerLoadMoreWithHasMore:YES isLoadingMore:NO isSearching:NO
                                      scrollOffset:0 visibleHeight:100 contentHeight:1000],
          "far from bottom does not trigger");
    // Gate flags each block independently
    CHECK(![Logic shouldTriggerLoadMoreWithHasMore:NO isLoadingMore:NO isSearching:NO
                                      scrollOffset:900 visibleHeight:100 contentHeight:1000],
          "no more results blocks");
    CHECK(![Logic shouldTriggerLoadMoreWithHasMore:YES isLoadingMore:YES isSearching:NO
                                      scrollOffset:900 visibleHeight:100 contentHeight:1000],
          "in-flight page blocks");
    CHECK(![Logic shouldTriggerLoadMoreWithHasMore:YES isLoadingMore:NO isSearching:YES
                                      scrollOffset:900 visibleHeight:100 contentHeight:1000],
          "active search blocks");
}

static void testPaginationMath(void) {
    CHECK_EQ([Logic offsetAfterSearchPageAtOffset:0 returnedCount:50], (NSInteger)50, "first page offset");
    CHECK_EQ([Logic offsetAfterSearchPageAtOffset:50 returnedCount:37], (NSInteger)87, "short page offset");
    CHECK_EQ([Logic offsetAfterSearchPageAtOffset:100 returnedCount:0], (NSInteger)100, "empty page keeps offset");

    CHECK([Logic hasMorePagesAfterReturnedCount:50 pageSize:50], "full page -> more");
    CHECK([Logic hasMorePagesAfterReturnedCount:51 pageSize:50], "overfull page -> more");
    CHECK(![Logic hasMorePagesAfterReturnedCount:49 pageSize:50], "short page -> done");
    CHECK(![Logic hasMorePagesAfterReturnedCount:0 pageSize:50], "empty page -> done");
}

static void testBackRouting(void) {
    CHECK([Logic backReturnsToArtistAlbumsFromMode:JLTidalBrowseModeArtistTopTracks hasArtist:YES],
          "top tracks with artist goes back to artist albums");
    CHECK(![Logic backReturnsToArtistAlbumsFromMode:JLTidalBrowseModeArtistTopTracks hasArtist:NO],
          "top tracks without artist collapses to root");
    // Was asserted the other way round, which is the bug: opening an album from
    // an artist and pressing back dropped the whole artist context.
    CHECK([Logic backReturnsToArtistAlbumsFromMode:JLTidalBrowseModeAlbumTracks hasArtist:YES],
          "album tracks opened from an artist goes back to that artist's albums");
    CHECK(![Logic backReturnsToArtistAlbumsFromMode:JLTidalBrowseModeAlbumTracks hasArtist:NO],
          "album tracks opened from a search collapses to root");
    CHECK(![Logic backReturnsToArtistAlbumsFromMode:JLTidalBrowseModeArtistAlbums hasArtist:YES],
          "artist albums is the top of the artist path, so back leaves it");
    CHECK(![Logic backReturnsToArtistAlbumsFromMode:JLTidalBrowseModePlaylistTracks hasArtist:YES],
          "playlist tracks ignores stale artist context");
    CHECK(![Logic backReturnsToArtistAlbumsFromMode:JLTidalBrowseModePlaylistTracks hasArtist:NO],
          "playlist tracks collapses to root");
}

static void testModeChangeNoOps(void) {
    CHECK([Logic searchTypeChangeIsNoOpFromType:JLTidalSearchTypeTracks
                                         toType:JLTidalSearchTypeTracks
                                     browseMode:JLTidalBrowseModeSearchResults],
          "same type at search results is no-op");
    CHECK(![Logic searchTypeChangeIsNoOpFromType:JLTidalSearchTypeTracks
                                          toType:JLTidalSearchTypeAlbums
                                      browseMode:JLTidalBrowseModeSearchResults],
          "different type is not no-op");
    CHECK(![Logic searchTypeChangeIsNoOpFromType:JLTidalSearchTypeTracks
                                          toType:JLTidalSearchTypeTracks
                                      browseMode:JLTidalBrowseModeAlbumTracks],
          "same type inside drill-down still exits drill-down");

    CHECK([Logic librarySectionChangeIsNoOpFromSection:JLTidalLibrarySectionPlaylists
                                             toSection:JLTidalLibrarySectionPlaylists
                                            browseMode:JLTidalBrowseModeLibraryList],
          "same section at library list is no-op");
    CHECK(![Logic librarySectionChangeIsNoOpFromSection:JLTidalLibrarySectionPlaylists
                                              toSection:JLTidalLibrarySectionFavTracks
                                             browseMode:JLTidalBrowseModeLibraryList],
          "different section is not no-op");
    CHECK(![Logic librarySectionChangeIsNoOpFromSection:JLTidalLibrarySectionPlaylists
                                              toSection:JLTidalLibrarySectionPlaylists
                                             browseMode:JLTidalBrowseModePlaylistTracks],
          "same section inside drill-down still reloads");
}

// The list must not promise a quality playback cannot deliver: audioQuality
// carries the release's nominal quality, mediaMetadata.tags what really exists.
static void testQualityBadge(void) {
    NSString *q;

    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"LOSSLESS"
                                                mediaTags:@[@"LOSSLESS"]];
    CHECK([q isEqualToString:@"LOSSLESS"], "lossless tag keeps Lossless");

    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"HI_RES_LOSSLESS"
                                                mediaTags:@[@"HIRES_LOSSLESS", @"LOSSLESS"]];
    CHECK([q isEqualToString:@"HI_RES_LOSSLESS"], "hi-res tag keeps Hi-Res");

    // The reported bug: advertised LOSSLESS, but no lossless master exists.
    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"LOSSLESS" mediaTags:@[]];
    CHECK([q isEqualToString:@"HIGH"], "empty tags caps the claim at High");

    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"LOSSLESS"
                                                mediaTags:@[@"DOLBY_ATMOS"]];
    CHECK([q isEqualToString:@"HIGH"], "tags without a lossless format cap at High");

    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"HI_RES_LOSSLESS" mediaTags:@[]];
    CHECK([q isEqualToString:@"HIGH"], "hi-res claim without tags caps at High");

    // MQA counts as lossless-bearing.
    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"HI_RES" mediaTags:@[@"MQA"]];
    CHECK([q isEqualToString:@"HI_RES"], "MQA tag keeps the hi-res claim");

    // No mediaMetadata in the response: nothing better to go on, leave as-is.
    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"LOSSLESS" mediaTags:nil];
    CHECK([q isEqualToString:@"LOSSLESS"], "absent tags leave audioQuality alone");

    // Lossy claims are never rewritten, and nil stays nil.
    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"HIGH" mediaTags:@[]];
    CHECK([q isEqualToString:@"HIGH"], "High claim untouched");
    CHECK([JLTidalBrowserLogic displayQualityForAudioQuality:nil mediaTags:@[]] == nil,
          "nil quality stays nil");
}

// mediaTags describes what Tidal actually holds, so it decides in both
// directions -- not only as a downward cap.
//
// Note: array literals are assigned to locals first. A comma inside @[...] is
// not protected from the preprocessor by the brackets, so passing one straight
// into CHECK_STREQ splits the macro arguments.
static void testQualityBadgeFromTags(void) {
    NSArray<NSString *> *hiResTags = @[@"LOSSLESS", @"HIRES_LOSSLESS"];
    NSArray<NSString *> *losslessTags = @[@"LOSSLESS"];
    NSArray<NSString *> *lossyTags = @[@"SONY_360RA"];
    NSString *q;

    // Tags ahead of audioQuality: believe the tags.
    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"LOSSLESS" mediaTags:hiResTags];
    CHECK_STREQ(q, @"HI_RES_LOSSLESS", "HIRES_LOSSLESS tag raises the badge");

    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"HIGH" mediaTags:losslessTags];
    CHECK_STREQ(q, @"LOSSLESS", "a lossless tag raises a HIGH claim");

    // Tags behind the claim: cap it.
    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"LOSSLESS" mediaTags:lossyTags];
    CHECK_STREQ(q, @"HIGH", "unbacked lossless claim is capped");

    // Nothing to go on: leave it alone.
    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"LOSSLESS" mediaTags:nil];
    CHECK_STREQ(q, @"LOSSLESS", "absent mediaMetadata leaves audioQuality untouched");

    q = [JLTidalBrowserLogic displayQualityForAudioQuality:@"HIGH" mediaTags:@[]];
    CHECK_STREQ(q, @"HIGH", "an empty tag list does not invent a quality");
}

static void checkLink(NSString *query, JLTidalPastedLinkKind kind,
                      NSString *trackID, NSString *albumID) {
    JLTidalPastedLink *link = [Logic pastedLinkForQuery:query];
    CHECK(link != nil, "link recognised: %s", query.UTF8String);
    if (!link) return;
    CHECK_EQ(link.kind, kind, "kind for %s (got %ld)", query.UTF8String, (long)link.kind);
    CHECK_STREQ(link.trackID, trackID, "trackID for %s (got %s)",
                query.UTF8String, link.trackID.UTF8String ?: "nil");
    CHECK_STREQ(link.albumID, albumID, "albumID for %s (got %s)",
                query.UTF8String, link.albumID.UTF8String ?: "nil");
}

static void testPastedLinkOrdinaryText(void) {
    NSArray<NSString *> *texts = @[
        @"", @"   ", @"\n\t", @"daft punk", @"tidal", @"track/123",
        @"https://example.com/track/123", @"http://tidal.com/track/123",
        @"see https://tidal.com/browse/track/123",
    ];
    for (NSString *text in texts) {
        CHECK([Logic pastedLinkForQuery:text] == nil, "ordinary text is not a link: '%s'", text.UTF8String);
    }
    CHECK([Logic pastedLinkForQuery:nil] == nil, "nil query is not a link");
}

static void testPastedTrackAndAlbumLinks(void) {
    typedef JLTidalPastedLinkKind K;
    const K track = JLTidalPastedLinkKindTrack;
    const K album = JLTidalPastedLinkKindAlbum;

    checkLink(@"tidal://track/123", track, @"123", nil);
    checkLink(@"  tidal://track/123\n", track, @"123", nil);
    checkLink(@"tidal://track/123?q=LOSSLESS", track, @"123", nil);
    checkLink(@"tidal://album/456", album, nil, @"456");

    // Share links end in "?u" or "/u"
    checkLink(@"https://tidal.com/browse/track/123", track, @"123", nil);
    checkLink(@"https://tidal.com/browse/track/123?u", track, @"123", nil);
    checkLink(@"https://tidal.com/browse/track/123/u", track, @"123", nil);
    checkLink(@"https://listen.tidal.com/track/123", track, @"123", nil);
    checkLink(@"https://www.tidal.com/album/456", album, nil, @"456");
    checkLink(@"https://tidal.com/browse/album/456/u", album, nil, @"456");

    // Album + track: a track link with both IDs known
    checkLink(@"https://listen.tidal.com/album/456/track/123", track, @"123", @"456");
    checkLink(@"https://tidal.com/browse/album/456/track/123?u", track, @"123", @"456");
    checkLink(@"https://tidal.com/browse/album/456/track/123/u", track, @"123", @"456");

    // A malformed track segment costs the link its track, not its album
    checkLink(@"https://listen.tidal.com/album/456/track/12x", album, nil, @"456");
    checkLink(@"https://listen.tidal.com/album/456/track/", album, nil, @"456");
}

static void testPastedUnsupportedLinks(void) {
    const JLTidalPastedLinkKind unsupported = JLTidalPastedLinkKindUnsupported;
    checkLink(@"https://tidal.com/browse/playlist/0d5165ae-81e3-4864-ab7c-2cd0b03f3d4d",
              unsupported, nil, nil);
    checkLink(@"tidal://playlist/0d5165ae-81e3", unsupported, nil, nil);
    checkLink(@"https://tidal.com/browse/artist/789", unsupported, nil, nil);
    checkLink(@"https://listen.tidal.com/artist/789/u", unsupported, nil, nil);

    // TIDAL addresses the parser does not read are links all the same
    checkLink(@"https://tidal.com/browse/mix/0123abcdef", unsupported, nil, nil);
    checkLink(@"https://tidal.com/browse/track/abc", unsupported, nil, nil);
    checkLink(@"https://tidal.com/", unsupported, nil, nil);

    // An ID smuggling a path never yields an ID to request
    checkLink(@"tidal://track/1%2F..%2Fusers", unsupported, nil, nil);
}

int main(void) {
    @autoreleasepool {
        testPastedLinkOrdinaryText();
        testPastedTrackAndAlbumLinks();
        testPastedUnsupportedLinks();
        testActiveListMatrix();
        testDrillDownAndRoot();
        testLoadMoreGate();
        testPaginationMath();
        testBackRouting();
        testModeChangeNoOps();
        testQualityBadge();
        testQualityBadgeFromTags();
    }
    return testHarnessFinish("BrowserLogic");
}
