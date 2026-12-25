//
//  ModelFacadeTests.mm
//  foo_jl_scrobble_mac
//
//  The Foundation objects that carry values of the core to the widget and
//  the queue. What the values mean is tested in core/scrobble/tests.
//

#import <Foundation/Foundation.h>
#import "../src/Core/CoreBridge.h"
#import "../src/Core/RecentTrack.h"
#import "../src/Core/ScrobbleTrack.h"
#import "../src/Core/TopAlbum.h"
#import "../src/LastFm/LastFmNSError.h"

#include "common/tests/Check.h"

using namespace jl::scrobble;

TEST(dates) {
    @autoreleasepool {
        CHECK(!ScrobbleWallTime(nil));
        CHECK(ScrobbleDate(std::nullopt) == nil);
        const jl::WallTime t{std::chrono::microseconds(1751000000250000)};
        CHECK(ScrobbleWallTime(ScrobbleDate(t)) == t);
        CHECK_EQ(ScrobbleDate(t).timeIntervalSince1970, 1751000000.25);
    }
}

TEST(links) {
    @autoreleasepool {
        CHECK(ScrobbleURL("") == nil);
        CHECK(ScrobbleURL("http://[broken") == nil);
        CHECK([ScrobbleURL("https://img.example/a.png").absoluteString isEqualToString:@"https://img.example/a.png"]);
    }
}

TEST(top_album) {
    @autoreleasepool {
        ChartItem item;
        item.name = "B\u0159ehy";
        item.artist = "Ko\u017Eich";
        item.playcount = 137;
        item.rank = 2;
        item.imageUrl = "https://img.example/x.png";
        TopAlbum *a = [TopAlbum albumWithItem:item];
        CHECK([a.name isEqualToString:@"B\u0159ehy"]);
        CHECK([a.artist isEqualToString:@"Ko\u017Eich"]);
        CHECK_EQ(a.playcount, 137);
        CHECK_EQ(a.rank, 2);
        CHECK([a.imageURL.absoluteString isEqualToString:@"https://img.example/x.png"]);
        CHECK(a.lastfmURL == nil && a.mbid == nil && a.albumName == nil);

        item.pageUrl = "https://www.last.fm/music/x";
        item.musicBrainzId = "0b1d-77";
        item.albumName = "Low Water";
        a = [TopAlbum albumWithItem:item];
        CHECK([a.lastfmURL.absoluteString isEqualToString:@"https://www.last.fm/music/x"]);
        CHECK([a.mbid isEqualToString:@"0b1d-77"]);
        CHECK([a.albumName isEqualToString:@"Low Water"]);
    }
}

TEST(recent_track) {
    @autoreleasepool {
        RecentPlay play;
        play.name = "Glass Tide";
        play.artist = "Vela Norn";
        play.albumName = "";
        play.imageUrl = "https://img.example/x.png";
        play.pageUrl = "https://www.last.fm/music/x";
        play.playedAt = ScrobbleWallTime([NSDate dateWithTimeIntervalSinceNow:-7250]);
        RecentTrack *t = [RecentTrack trackWithPlay:play];
        CHECK([t.name isEqualToString:@"Glass Tide"]);
        CHECK([t.artist isEqualToString:@"Vela Norn"]);
        CHECK([t.albumName isEqualToString:@""]);
        CHECK([t.imageURL.absoluteString isEqualToString:@"https://img.example/x.png"]);
        CHECK([t.lastfmURL.absoluteString isEqualToString:@"https://www.last.fm/music/x"]);
        CHECK(!t.isNowPlaying);
        CHECK(relativeTimeText(t.play, *ScrobbleWallTime([NSDate date])) == "2h ago");
        t.isNowPlaying = YES;
        CHECK(relativeTimeText(t.play, *ScrobbleWallTime([NSDate date])) == "Now Playing");
        CHECK([RecentTrack trackWithPlay:RecentPlay()].scrobbleDate == nil);
    }
}

TEST(now_playing_line) {
    @autoreleasepool {
        ScrobbleTrack *track = [[ScrobbleTrack alloc] initWithArtist:@"Vela Norn" title:@"Glass Tide" duration:222];
        track.album = @"Low Water";
        RecentTrack *t = [RecentTrack trackFromScrobbleTrack:track];
        CHECK([t.name isEqualToString:@"Glass Tide"]);
        CHECK([t.artist isEqualToString:@"Vela Norn"]);
        CHECK([t.albumName isEqualToString:@"Low Water"]);
        CHECK(t.isNowPlaying);
        CHECK(t.scrobbleDate == nil && t.imageURL == nil);
    }
}

TEST(scrobble_track) {
    @autoreleasepool {
        ScrobbleTrack *t = [[ScrobbleTrack alloc] initWithArtist:@"A" title:@"T" duration:180];
        CHECK(t.isValid);
        CHECK_EQ(t.submissionId.length, 36);
        CHECK([t.displayDescription isEqualToString:@"A - T"]);
        t.timestamp = 1751000000;
        CHECK([t.deduplicationKey isEqualToString:@"A|T|1751000000"]);
        t.timestamp = static_cast<int64_t>(time(nullptr)) + 3600;       // isValid reads the wall clock
        CHECK(!t.isValid);
        CHECK(![[ScrobbleTrack alloc] init].isValid);
    }
}

TEST(every_field_reaches_the_core_and_back) {
    @autoreleasepool {
        Track track;
        track.artist = "Ko\u017Eich";
        track.title = "\U0001F3B5";
        track.album = "";
        track.trackNumber = -1;
        track.musicBrainzId = "id";
        track.duration = 222;
        track.timestamp = 1751000000;
        track.submissionId = "X1";
        track.status = Track::Status::Failed;
        track.retryCount = 4;
        CHECK([ScrobbleTrack trackWithCoreTrack:track].coreTrack == track);
        track.album.reset();
        track.albumArtist = "R\u016Fzn\u00ED";
        track.lastError = "e";
        CHECK([ScrobbleTrack trackWithCoreTrack:track].coreTrack == track);
        CHECK([[ScrobbleTrack trackWithCoreTrack:track] copy] != nil);
        CHECK([[[ScrobbleTrack trackWithCoreTrack:track] copy] coreTrack] == track);
    }
}

// The core has the text of Foundation's error; the widget shows it.
TEST(errors) {
    @autoreleasepool {
        using jl::scrobble::ApiError;
        CHECK(LastFmNSError(std::nullopt) == nil);
        NSError *foundation = nil;
        [NSJSONSerialization JSONObjectWithData:[@"<html>" dataUsingEncoding:NSUTF8StringEncoding] options:0 error:&foundation];
        NSError *own = LastFmNSError(ApiError{ApiError::Source::Reply, 3840, "The data couldn\u2019t be read because it isn\u2019t in the correct format."});
        CHECK([foundation.domain isEqualToString:own.domain]);
        CHECK_EQ(own.code, foundation.code);
        CHECK([foundation.localizedDescription isEqualToString:own.localizedDescription]);
        // The widget passes over this one
        NSError *cancelled = LastFmNSError(ApiError{ApiError::Source::Cancelled, 3072, "x"});
        CHECK([cancelled.domain isEqualToString:NSCocoaErrorDomain]);
        CHECK_EQ(cancelled.code, NSUserCancelledError);
        NSError *offline = LastFmNSError(ApiError{ApiError::Source::Network, -1009, "x"});
        CHECK([offline.domain isEqualToString:NSURLErrorDomain]);
        CHECK_EQ(offline.code, NSURLErrorNotConnectedToInternet);
        NSError *lastFm = LastFmNSError(jl::scrobble::lastFmError(jl::scrobble::LastFmErrorInvalidParameters, "User not found"));
        CHECK([lastFm.domain isEqualToString:LastFmErrorDomain]);
        CHECK_EQ(lastFm.code, 6);
        CHECK([lastFm.localizedDescription isEqualToString:@"User not found"]);
    }
}
