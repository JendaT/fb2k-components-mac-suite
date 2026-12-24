//
//  SourceMappingTests.mm
//  foo_jl_tidal_mac
//
//  TIDAL models, sign-in state and errors mapped to the source provider
//  shapes: view fields per kind, the quality badge and its note, artwork
//  URLs, state, status, totals and resolve messages, and the API's numbers.
//

#import <Foundation/Foundation.h>
#import "../src/Core/TidalSourceMapping.h"
#import "../src/Core/TidalErrors.h"
#include "TestHarness.h"

using namespace tidal;

static const std::string kDot = " \xC2\xB7 ";

static JLTidalTrack *track(NSDictionary *extra) {
    NSMutableDictionary *d = [@{
        @"id": @123,
        @"title": @"Song",
        @"duration": @245,
        @"explicit": @YES,
        @"isrc": @"USABC1234567",
        @"artist": @{@"name": @"Artist"},
        @"album": @{@"id": @77, @"title": @"Album", @"cover": @"ab12-cd34", @"releaseDate": @"2024-01-01"},
        @"audioQuality": @"LOSSLESS",
    } mutableCopy];
    [d addEntriesFromDictionary:extra];
    return [[JLTidalTrack alloc] initWithDictionary:d];
}

static void testNumbers(void) {
    CHECK_EQ((uint32_t)ts_kind_track, 0u, "kind track");
    CHECK_EQ((uint32_t)ts_kind_playlist, 3u, "kind playlist");
    CHECK_EQ((uint32_t)ts_kind_query, 5u, "kind query");
    CHECK_EQ((uint32_t)ts_state_signed_out, 1u, "state signed_out");
    CHECK_EQ((uint32_t)ts_status_cancelled, 1u, "status cancelled");
    CHECK_EQ((uint32_t)ts_status_signed_out, 4u, "status signed_out");
    CHECK_EQ((uint32_t)ts_status_offline, 5u, "status offline");
    CHECK_EQ((uint32_t)ts_status_rate_limited, 6u, "status rate_limited");
    CHECK_EQ((uint32_t)ts_status_timeout, 7u, "status timeout");
}

static void testTrackView(void) {
    TidalEntityView v = entityViewForTrack(track(@{@"version": @"Live"}));
    CHECK_EQ(v.kind, ts_kind_track, "track kind");
    CHECK(v.id == "123", "track id");
    CHECK(v.location == "tidal://track/123", "track location (%s)", v.location.c_str());
    CHECK_EQ(v.subsong, 0u, "subsong 0");
    CHECK(v.title == "Song (Live)", "title carries the version (%s)", v.title.c_str());
    CHECK(v.subtitle == "Artist", "subtitle is the artist");
    CHECK(v.detail == "Album" + kDot + "2024", "detail album and year (%s)", v.detail.c_str());
    CHECK_EQ(v.duration, 245.0, "duration");
    CHECK(v.isrc == "USABC1234567", "isrc");
    CHECK(v.artwork == "https://resources.tidal.com/images/ab12/cd34/320x320.jpg", "artwork (%s)",
          v.artwork.c_str());
    CHECK(v.isExplicit, "explicit");
    CHECK(!v.isUnavailable, "no availability fields: available");
    CHECK(v.badge.empty(), "lossless: no badge");

    CHECK(entityViewForTrack(track(@{@"allowStreaming": @NO})).isUnavailable, "allowStreaming false: unavailable");
    CHECK(entityViewForTrack(track(@{@"streamReady": @NO})).isUnavailable, "streamReady false: unavailable");
    CHECK(!entityViewForTrack(track(@{@"allowStreaming": @YES, @"streamReady": @YES})).isUnavailable,
          "both true: available");

    TidalEntityView bare = entityViewForTrack([[JLTidalTrack alloc] initWithDictionary:@{@"id": @"9"}]);
    CHECK(bare.title == "Unknown Title", "bare track title");
    CHECK(bare.subtitle.empty() && bare.detail.empty() && bare.artwork.empty() && bare.isrc.empty(),
          "bare track: empty optional fields");
    CHECK(!bare.isExplicit, "bare track not explicit");

    TidalEntityView noYear = entityViewForTrack([[JLTidalTrack alloc] initWithDictionary:@{
        @"id": @"9", @"album": @{@"title": @"Only Album"}}]);
    CHECK(noYear.detail == "Only Album", "detail without a year (%s)", noYear.detail.c_str());
}

static void testBadges(void) {
    CHECK(qualityBadge(@"LOSSLESS", @[@"LOSSLESS", @"DOLBY_ATMOS"]) == "ATMOS", "Atmos first");
    CHECK(qualityBadge(@"HI_RES_LOSSLESS", @[@"DOLBY_ATMOS", @"HIRES_LOSSLESS"]) == "ATMOS",
          "Atmos before hi-res");
    CHECK(qualityBadge(@"LOSSLESS", @[@"LOSSLESS", @"HIRES_LOSSLESS"]) == "HI-RES",
          "HIRES_LOSSLESS tag raises a LOSSLESS audioQuality");
    CHECK(qualityBadge(@"HI_RES", nil) == "HI-RES", "HI_RES without tags");
    CHECK(qualityBadge(@"HI_RES_LOSSLESS", nil) == "HI-RES", "HI_RES_LOSSLESS without tags");
    CHECK(qualityBadge(@"HI_RES_LOSSLESS", @[@"LOSSLESS"]) == "HI-RES", "lossless tag keeps the claim");
    CHECK(qualityBadge(@"HI_RES_LOSSLESS", @[]) .empty(), "no lossless format on offer: capped, no badge");
    CHECK(qualityBadge(@"LOSSLESS", nil).empty(), "LOSSLESS: none");
    CHECK(qualityBadge(@"HIGH", nil).empty(), "HIGH: none");
    CHECK(qualityBadge(nil, nil).empty(), "nothing known: none");

    TidalEntityView hires = entityViewForTrack(track(@{@"mediaMetadata": @{@"tags": @[@"LOSSLESS", @"HIRES_LOSSLESS"]}}));
    CHECK(hires.badge == "HI-RES", "track view badge from mediaTags");
}

static void testBadgeNotes(void) {
    const std::string stereo = "Dolby Atmos mix on TIDAL. Plays here in stereo.";
    const std::string stereoHiRes = "Dolby Atmos mix on TIDAL. Plays here in stereo, Hi-Res.";

    CHECK(qualityBadgeNote(@"LOSSLESS", @[@"LOSSLESS", @"DOLBY_ATMOS"]) == stereo,
          "Atmos over lossless: stereo note");
    CHECK(qualityBadgeNote(@"HI_RES_LOSSLESS", @[@"DOLBY_ATMOS", @"HIRES_LOSSLESS"]) == stereoHiRes,
          "Atmos over hi-res: stereo, Hi-Res note");
    CHECK(qualityBadgeNote(@"LOSSLESS", @[@"LOSSLESS", @"HIRES_LOSSLESS", @"DOLBY_ATMOS"]) == stereoHiRes,
          "HIRES_LOSSLESS tag raises the stereo version to Hi-Res");
    CHECK(qualityBadgeNote(@"HI_RES_LOSSLESS", @[@"DOLBY_ATMOS"]) == stereo,
          "no lossless format on offer: capped, stereo note without Hi-Res");
    CHECK(qualityBadgeNote(@"HI_RES_LOSSLESS", @[@"LOSSLESS", @"HIRES_LOSSLESS"]).empty(),
          "hi-res without Atmos: no note");
    CHECK(qualityBadgeNote(@"HI_RES", nil).empty(), "HI-RES badge without tags: no note");
    CHECK(qualityBadgeNote(@"LOSSLESS", nil).empty(), "no badge: no note");
    CHECK(qualityBadgeNote(nil, nil).empty(), "nothing known: no note");

    TidalEntityView atmos = entityViewForTrack(track(@{@"mediaMetadata": @{@"tags": @[@"LOSSLESS", @"DOLBY_ATMOS"]}}));
    CHECK(atmos.badge == "ATMOS", "track view keeps the ATMOS badge");
    CHECK(atmos.badgeNote == stereo, "track view note (%s)", atmos.badgeNote.c_str());

    TidalEntityView atmosHiRes = entityViewForTrack(track(@{
        @"audioQuality": @"HI_RES_LOSSLESS",
        @"mediaMetadata": @{@"tags": @[@"LOSSLESS", @"HIRES_LOSSLESS", @"DOLBY_ATMOS"]}}));
    CHECK(atmosHiRes.badge == "ATMOS", "hi-res Atmos track keeps the ATMOS badge");
    CHECK(atmosHiRes.badgeNote == stereoHiRes, "hi-res Atmos track note (%s)", atmosHiRes.badgeNote.c_str());

    TidalEntityView hires = entityViewForTrack(track(@{@"mediaMetadata": @{@"tags": @[@"LOSSLESS", @"HIRES_LOSSLESS"]}}));
    CHECK(hires.badge == "HI-RES" && hires.badgeNote.empty(), "hi-res track without Atmos: no note");
    CHECK(entityViewForTrack(track(@{})).badgeNote.empty(), "lossless track: no note");

    JLTidalAlbum *album = [[JLTidalAlbum alloc] initWithDictionary:@{@"id": @55, @"audioQuality": @"HI_RES_LOSSLESS"}];
    CHECK(entityViewForAlbum(album).badgeNote.empty(), "album: no note");
}

static void testAlbumArtistPlaylistViews(void) {
    JLTidalAlbum *album = [[JLTidalAlbum alloc] initWithDictionary:@{
        @"id": @55, @"title": @"Record", @"artist": @{@"name": @"Band"}, @"numberOfTracks": @12,
        @"duration": @3000, @"cover": @"ff00-11aa", @"releaseDate": @"1999-12-31", @"audioQuality": @"HI_RES_LOSSLESS"}];
    TidalEntityView a = entityViewForAlbum(album);
    CHECK_EQ(a.kind, ts_kind_album, "album kind");
    CHECK(a.id == "55", "album id");
    CHECK(a.location.empty(), "album has no playable location");
    CHECK(a.title == "Record" && a.subtitle == "Band", "album title and artist");
    CHECK(a.detail == "1999" + kDot + "12 tracks", "album detail (%s)", a.detail.c_str());
    CHECK_EQ(a.duration, 3000.0, "album duration");
    CHECK(a.badge == "HI-RES", "album badge from audioQuality");
    CHECK(a.artwork == "https://resources.tidal.com/images/ff00/11aa/320x320.jpg", "album artwork");

    JLTidalAlbum *single = [[JLTidalAlbum alloc] initWithDictionary:@{@"id": @56, @"numberOfTracks": @1}];
    CHECK(entityViewForAlbum(single).detail == "1 track", "one track, singular");

    JLTidalArtist *artist = [[JLTidalArtist alloc] initWithDictionary:@{@"id": @7, @"name": @"Singer",
                                                                        @"picture": @"0a0b-0c0d"}];
    TidalEntityView ar = entityViewForArtist(artist);
    CHECK_EQ(ar.kind, ts_kind_artist, "artist kind");
    CHECK(ar.id == "7" && ar.title == "Singer", "artist id and name");
    CHECK(ar.subtitle.empty() && ar.detail.empty() && ar.location.empty(), "artist: no subtitle/detail/location");
    CHECK(ar.artwork == "https://resources.tidal.com/images/0a0b/0c0d/320x320.jpg", "artist picture");

    JLTidalPlaylist *playlist = [[JLTidalPlaylist alloc] initWithDictionary:@{
        @"uuid": @"9f1e-22", @"title": @"Mix", @"numberOfTracks": @40, @"duration": @9000,
        @"squareImage": @"aaaa-bbbb"}];
    TidalEntityView p = entityViewForPlaylist(playlist);
    CHECK_EQ(p.kind, ts_kind_playlist, "playlist kind");
    CHECK(p.id == "9f1e-22" && p.title == "Mix", "playlist id and title");
    CHECK(p.detail == "40 tracks", "playlist detail");
    CHECK_EQ(p.duration, 9000.0, "playlist duration");
    CHECK(p.artwork == "https://resources.tidal.com/images/aaaa/bbbb/320x320.jpg", "playlist square image");
}

static void testArtworkValidation(void) {
    CHECK(artworkURL(nil).empty(), "nil id");
    CHECK(artworkURL(@"").empty(), "empty id");
    CHECK(artworkURL(@"../etc/passwd").empty(), "path characters rejected");
    CHECK(artworkURL(@"ab12?x=1").empty(), "query characters rejected");
    CHECK(!artworkURL(@"AB12-cd34").empty(), "upper-case hex accepted");
}

static void testStateAndStatus(void) {
    CHECK_EQ(sourceState(false, TidalRefresh::ok), ts_state_signed_out, "no session: signed_out");
    CHECK_EQ(sourceState(false, TidalRefresh::failed), ts_state_signed_out, "no session, failed refresh: signed_out");
    CHECK_EQ(sourceState(true, TidalRefresh::ok), ts_state_ready, "session: ready");
    CHECK_EQ(sourceState(true, TidalRefresh::failed), ts_state_ready, "transient refresh failure: still ready");
    CHECK_EQ(sourceState(true, TidalRefresh::rejected), ts_state_signed_out, "rejected refresh: signed_out");

    struct Row { NSInteger code; ts_status status; bool hasMessage; };
    const Row rows[] = {
        {JLTidalErrorNotAuthenticated, ts_status_failed, true},
        {JLTidalErrorTokenRefreshFailed, ts_status_offline, true},
        {JLTidalErrorInvalidGrant, ts_status_signed_out, true},
        {JLTidalErrorNetworkFailure, ts_status_offline, true},
        {JLTidalErrorRateLimited, ts_status_rate_limited, true},
        {JLTidalErrorCancelled, ts_status_cancelled, false},
        {JLTidalErrorInvalidResponse, ts_status_failed, true},
        {JLTidalErrorServerError, ts_status_failed, true},
        {JLTidalErrorTrackNotFound, ts_status_failed, true},
        {JLTidalErrorSubscriptionRequired, ts_status_failed, true},
        {JLTidalErrorAccessDenied, ts_status_failed, true},
        {JLTidalErrorInternal, ts_status_failed, true},
        {JLTidalErrorDeviceCodeExpired, ts_status_failed, true},
    };
    for (const Row &row : rows) {
        TidalSourceStatus s = sourceStatus(JLTidalError((JLTidalErrorCode)row.code, @"the message"),
                                           true, TidalRefresh::ok);
        CHECK_EQ(s.status, row.status, "code %ld -> status %u (%u)", (long)row.code, row.status, s.status);
        CHECK_EQ(s.message == "the message", row.hasMessage, "code %ld message", (long)row.code);
        CHECK_EQ(s.shown.empty(), row.code != JLTidalErrorNotAuthenticated, "code %ld shown", (long)row.code);
    }
    TidalSourceStatus noRadio = sourceStatus(JLTidalError(JLTidalErrorNoRadio, @"No radio for this track"),
                                             true, TidalRefresh::ok);
    CHECK(noRadio.status == ts_status_failed && noRadio.shown == "No radio for this track",
          "no radio: failed, in its own words (%s)", noRadio.shown.c_str());
    TidalSourceStatus none = sourceStatus(nil, true, TidalRefresh::ok);
    CHECK_EQ(none.status, ts_status_ok, "nil error: ok");
    CHECK(none.message.empty() && none.shown.empty(), "ok has no message");

    NSError *foreign = [NSError errorWithDomain:NSURLErrorDomain code:JLTidalErrorNetworkFailure
                                       userInfo:@{NSLocalizedDescriptionKey: @"foreign"}];
    TidalSourceStatus f = sourceStatus(foreign, true, TidalRefresh::ok);
    CHECK_EQ(f.status, ts_status_failed, "another domain's code 200 is not offline");
    CHECK(f.message == "foreign", "another domain keeps its message");
}

// A network failure carries NSURLSession's domain and code (TidalAPI.mm):
// a timeout is timeout, anything else offline.
static NSError *networkFailure(NSError *underlying) {
    NSMutableDictionary *info = [@{NSLocalizedDescriptionKey: @"the message"} mutableCopy];
    if (underlying) info[NSUnderlyingErrorKey] = underlying;
    return [NSError errorWithDomain:JLTidalErrorDomain code:JLTidalErrorNetworkFailure userInfo:info];
}

static void testTimeout(void) {
    NSError *timedOut = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil];
    TidalSourceStatus t = sourceStatus(networkFailure(timedOut), true, TidalRefresh::ok);
    CHECK_EQ(t.status, ts_status_timeout, "timed out: timeout (%u)", t.status);
    CHECK(t.message == "the message" && t.shown.empty(), "timed out: its message for the log, the host's words");

    struct Row { NSString *domain; NSInteger code; };
    const Row offline[] = {
        {NSURLErrorDomain, NSURLErrorNotConnectedToInternet},
        {NSURLErrorDomain, NSURLErrorCannotFindHost},
        {NSURLErrorDomain, NSURLErrorNetworkConnectionLost},
        {NSPOSIXErrorDomain, NSURLErrorTimedOut},  // -1001 of another domain is no timeout
    };
    for (const Row &row : offline) {
        NSError *underlying = [NSError errorWithDomain:row.domain code:row.code userInfo:nil];
        TidalSourceStatus s = sourceStatus(networkFailure(underlying), true, TidalRefresh::ok);
        CHECK_EQ(s.status, ts_status_offline, "%s %ld: offline (%u)", row.domain.UTF8String, (long)row.code, s.status);
    }
    CHECK_EQ(sourceStatus(networkFailure(nil), true, TidalRefresh::ok).status, ts_status_offline,
             "no underlying error: offline");
    NSError *notAnError = [NSError errorWithDomain:JLTidalErrorDomain code:JLTidalErrorNetworkFailure
                                          userInfo:@{NSUnderlyingErrorKey: @"timed out"}];
    CHECK_EQ(sourceStatus(notAnError, true, TidalRefresh::ok).status, ts_status_offline,
             "an underlying value that is no error: offline");
    // Whatever the sign-in state: the request itself never got an answer.
    CHECK_EQ(sourceStatus(networkFailure(timedOut), true, TidalRefresh::rejected).status, ts_status_timeout,
             "timed out after a rejected refresh: timeout");
    // Only a network failure looks at its underlying error.
    NSError *server = [NSError errorWithDomain:JLTidalErrorDomain code:JLTidalErrorServerError
                                      userInfo:@{NSUnderlyingErrorKey: timedOut}];
    CHECK_EQ(sourceStatus(server, true, TidalRefresh::ok).status, ts_status_failed, "a server error stays failed");
}

// Why a sign-in error happened decides what the user is told.
static void testSignInErrors(void) {
    struct Row { NSInteger code; bool hasSession; TidalRefresh refresh; ts_status status; const char *shown; };
    const Row rows[] = {
        {JLTidalErrorNotAuthenticated, false, TidalRefresh::ok, ts_status_signed_out, ""},
        {JLTidalErrorNotAuthenticated, false, TidalRefresh::failed, ts_status_signed_out, ""},
        {JLTidalErrorNotAuthenticated, true, TidalRefresh::rejected, ts_status_signed_out, ""},
        {JLTidalErrorNotAuthenticated, true, TidalRefresh::failed, ts_status_offline, ""},
        {JLTidalErrorNotAuthenticated, true, TidalRefresh::ok, ts_status_failed, "TIDAL refused the sign-in"},
        {JLTidalErrorTokenRefreshFailed, false, TidalRefresh::failed, ts_status_signed_out, ""},
        {JLTidalErrorTokenRefreshFailed, true, TidalRefresh::rejected, ts_status_signed_out, ""},
        {JLTidalErrorTokenRefreshFailed, true, TidalRefresh::failed, ts_status_offline, ""},
        {JLTidalErrorTokenRefreshFailed, true, TidalRefresh::ok, ts_status_offline, ""},
        {JLTidalErrorInvalidGrant, true, TidalRefresh::ok, ts_status_signed_out, ""},
        {JLTidalErrorInvalidGrant, true, TidalRefresh::failed, ts_status_signed_out, ""},
        {JLTidalErrorNetworkFailure, true, TidalRefresh::rejected, ts_status_offline, ""},
    };
    int i = 0;
    for (const Row &row : rows) {
        TidalSourceStatus s = sourceStatus(JLTidalError((JLTidalErrorCode)row.code, @"m"), row.hasSession, row.refresh);
        CHECK_EQ(s.status, row.status, "sign-in row %d: status %u", i, s.status);
        CHECK(s.shown == row.shown, "sign-in row %d: shown (%s)", i, s.shown.c_str());
        ++i;
    }
}

static void testTotals(void) {
    CHECK_EQ(sourceTotal(-1, 0), ts_total_unknown, "absent: unknown");
    CHECK_EQ(sourceTotal(-1, 10), ts_total_unknown, "absent with rows: unknown");
    CHECK_EQ(sourceTotal(9, 10), ts_total_unknown, "below the rows: unknown");
    CHECK_EQ(sourceTotal(0, 1), ts_total_unknown, "zero with a row: unknown");
    CHECK_EQ(sourceTotal(300, 10), ts_total_unknown, "300: unknown");
    CHECK_EQ(sourceTotal(0, 0), 0u, "zero without rows: zero");
    CHECK_EQ(sourceTotal(10, 10), 10u, "as many as the rows");
    CHECK_EQ(sourceTotal(299, 10), 299u, "299");
    CHECK_EQ(sourceTotal(301, 10), 301u, "301");
    CHECK_EQ(sourceTotal(1204, 10), 1204u, "1204");
    CHECK_EQ(sourceTotal((NSInteger)UINT32_MAX + 5, 10), ts_total_unknown, "past 32 bits: unknown");
}

static void testResolveMessages(void) {
    CHECK(resolveMessage(ts_status_signed_out) == "Sign in to TIDAL in Preferences", "resolve: signed_out");
    CHECK(resolveMessage(ts_status_offline) == "TIDAL is offline", "resolve: offline");
    CHECK(resolveMessage(ts_status_rate_limited) == "TIDAL is busy. Try again in a moment.", "resolve: rate_limited");
    CHECK(resolveMessage(ts_status_timeout) == "TIDAL isn't answering", "resolve: timeout");
    CHECK(resolveMessage(ts_status_failed).empty(), "resolve: failed, the host's words");
    CHECK(resolveMessage(ts_status_ok).empty() && resolveMessage(ts_status_cancelled).empty(),
          "resolve: ok and cancelled say nothing");
}

int main(void) {
    @autoreleasepool {
        testNumbers();
        testTrackView();
        testBadges();
        testBadgeNotes();
        testAlbumArtistPlaylistViews();
        testArtworkValidation();
        testStateAndStatus();
        testTimeout();
        testSignInErrors();
        testTotals();
        testResolveMessages();
    }
    return testHarnessFinish("SourceMapping");
}
