//
//  ModelFacadeTests.mm
//  foo_jl_scrobble_mac
//
//  The Foundation objects that carry values of the core to the views and
//  the queue's file. What the values mean is tested in core/scrobble/tests.
//

#import <Foundation/Foundation.h>
#import "../src/Core/CoreBridge.h"
#import "../src/Core/ScrobbleTrack.h"
#import "../src/LastFm/LastFmNSError.h"

#include "common/tests/Check.h"

using namespace jl::scrobble;

TEST(dates) {
    @autoreleasepool {
        CHECK(!jl::wallTime(nil));
        CHECK(jl::nsOrNil(std::nullopt) == nil);
        const jl::WallTime t{std::chrono::microseconds(1751000000250000)};
        CHECK(jl::wallTime(jl::nsOrNil(t)) == t);
        CHECK_EQ(jl::nsOrNil(t).timeIntervalSince1970, 1751000000.25);
    }
}

TEST(links) {
    @autoreleasepool {
        CHECK(ScrobbleURL("") == nil);
        CHECK(ScrobbleURL("http://[broken") == nil);
        CHECK([ScrobbleURL("https://img.example/a.png").absoluteString isEqualToString:@"https://img.example/a.png"]);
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
