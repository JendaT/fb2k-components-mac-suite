//
//  ServiceProtocolTests.mm
//  foo_jl_scrobble_mac
//
//  Unit tests for the ListenBrainz and teal.fm requests and for reading
//  their replies. Compiled standalone; gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#import "../src/Core/ScrobbleTrack.h"
#import "../src/Services/AtProtoProtocol.h"
#import "../src/Services/ListenBrainzProtocol.h"

#include <string>

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                             \
        if (!(cond)) {                                                          \
            g_failures++;                                                       \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                  \
        }                                                                       \
    } while (0)

static ScrobbleTrack *makeTrack(NSString *title) {
    ScrobbleTrack *t = [[ScrobbleTrack alloc] initWithArtist:@"Björk & Co" title:title duration:200];
    t.timestamp = 1750000000;
    return t;
}

static ScrobbleSubmitResult *lb(NSInteger status, NSString *body, NSUInteger count = 1, NSDictionary *headers = nil) {
    return [ListenBrainzProtocol resultForStatus:status body:[body dataUsingEncoding:NSUTF8StringEncoding]
                                         headers:headers trackCount:count];
}

static ListenBrainzTokenCheck token(NSInteger status, NSString *body, NSString **name = nil) {
    return [ListenBrainzProtocol tokenCheckForStatus:status
                                                body:[body dataUsingEncoding:NSUTF8StringEncoding] username:name];
}

int main(void) {
    @autoreleasepool {
    {
        g_context = "lb-request";
        ScrobbleTrack *t = makeTrack(@"Song");
        NSDictionary *one = [ListenBrainzProtocol submissionForTracks:@[t] clientVersion:@"9"];
        CHECK([one[@"listen_type"] isEqual:@"single"], "one -> single");
        NSDictionary *listen = one[@"payload"][0], *meta = listen[@"track_metadata"];
        CHECK([listen[@"listened_at"] isEqual:@1750000000], "start time");
        CHECK([meta[@"artist_name"] isEqual:@"Björk & Co"] && [meta[@"track_name"] isEqual:@"Song"], "names");
        CHECK(meta[@"release_name"] == nil, "no empty release name");
        CHECK([meta[@"additional_info"][@"duration"] isEqual:@200], "duration in seconds");
        CHECK(meta[@"additional_info"][@"duration_ms"] == nil, "not both durations");
        t.album = @"Album";
        t.trackNumber = 3;
        meta = [ListenBrainzProtocol nowPlayingForTrack:t clientVersion:@"9"][@"payload"][0][@"track_metadata"];
        CHECK([meta[@"release_name"] isEqual:@"Album"], "release name");
        CHECK([meta[@"additional_info"][@"tracknumber"] isEqual:@"3"], "track number");
        NSDictionary *many = [ListenBrainzProtocol submissionForTracks:@[t, t] clientVersion:@"9"];
        CHECK([many[@"listen_type"] isEqual:@"import"] && [many[@"payload"] count] == 2, "two -> import");
        NSDictionary *now = [ListenBrainzProtocol nowPlayingForTrack:t clientVersion:@"9"];
        CHECK([now[@"listen_type"] isEqual:@"playing_now"] && now[@"payload"][0][@"listened_at"] == nil,
              "playing_now has no time");
        CHECK([NSJSONSerialization isValidJSONObject:many], "valid JSON");
    }
    {
        g_context = "lb-reply";
        ScrobbleSubmitResult *ok = lb(200, @"{\"status\":\"ok\"}", 7);
        CHECK(ok.outcome == ScrobbleSubmitOutcomeAccepted && ok.accepted == 7, "ok");
        CHECK(lb(200, @"<!DOCTYPE html><title>Verifying your browser</title>").outcome == ScrobbleSubmitOutcomeRetry,
              "200 with a web page is not success");
        CHECK(lb(200, @"").outcome == ScrobbleSubmitOutcomeRetry, "200 without a body is not success");
        CHECK(lb(200, @"{\"code\":200,\"error\":\"Invalid Method\"}").outcome == ScrobbleSubmitOutcomeRetry,
              "200 with an error is not success");
        ScrobbleSubmitResult *bad = lb(401, @"{\"code\":401,\"error\":\"Invalid authorization token.\"}");
        CHECK(bad.outcome == ScrobbleSubmitOutcomeNeedsSignIn, "401 -> sign in");
        CHECK([bad.error.localizedDescription isEqual:@"Invalid authorization token."], "server's message kept");
        CHECK(lb(401, @"Invalid token: Invalid token").outcome == ScrobbleSubmitOutcomeNeedsSignIn, "401 as text");
        CHECK(lb(400, @"{}", 5).outcome == ScrobbleSubmitOutcomeSplit, "400 for a batch -> split");
        CHECK(lb(400, @"{}").outcome == ScrobbleSubmitOutcomeDrop, "400 for one -> drop");
        CHECK(lb(413, @"", 5).outcome == ScrobbleSubmitOutcomeSplit, "413 -> split");
        CHECK(lb(409, @"{}", 5).outcome == ScrobbleSubmitOutcomeSplit, "409 for a batch -> split");
        CHECK(lb(409, @"{}").outcome == ScrobbleSubmitOutcomeAccepted, "409 for one -> already there");
        CHECK(lb(404, @"").outcome == ScrobbleSubmitOutcomePause, "404 -> pause");
        CHECK(lb(502, @"").outcome == ScrobbleSubmitOutcomeRetry, "502 -> retry");
        ScrobbleSubmitResult *slow = lb(429, @"{}", 1, @{@"x-ratelimit-reset-in": @"12"});
        CHECK(slow.outcome == ScrobbleSubmitOutcomeRetry && slow.retryAfter == 12, "429 waits as told");
    }
    {
        g_context = "lb-rejection";
        ScrobbleSubmitResult *r = lb(401, @"{\"error\":\"Account paused\"}");
        CHECK([ListenBrainzProtocol resultForRejection:r tokenCheck:ListenBrainzTokenInvalid].outcome == ScrobbleSubmitOutcomeNeedsSignIn, "token really bad");
        CHECK([ListenBrainzProtocol tokenCheck:ListenBrainzTokenInvalid rejectedFor:0] == ListenBrainzTokenUnknown, "first 401: keep the token");
        CHECK([ListenBrainzProtocol tokenCheck:ListenBrainzTokenInvalid rejectedFor:300] == ListenBrainzTokenInvalid, "still 401 after 5 min");
        CHECK([ListenBrainzProtocol tokenCheck:ListenBrainzTokenValid rejectedFor:0] == ListenBrainzTokenValid, "valid stays valid");
        CHECK([ListenBrainzProtocol resultForRejection:r tokenCheck:ListenBrainzTokenUnknown].outcome == ScrobbleSubmitOutcomeRetry, "outage: keep the token");
        r = [ListenBrainzProtocol resultForRejection:r tokenCheck:ListenBrainzTokenValid];
        CHECK(r.outcome == ScrobbleSubmitOutcomePause && [r.error.localizedDescription isEqual:@"Account paused"], "good token: pause, with the reason");
        CHECK(lb(400, @"\n<html>Bad Request</html>").outcome == ScrobbleSubmitOutcomePause, "a proxy's page doesn't drop plays");
    }
    {
        g_context = "lb-token";
        NSString *name = nil;
        CHECK(token(200, @"{\"code\":200,\"valid\":true,\"user_name\":\"ann\"}", &name) == ListenBrainzTokenValid, "valid");
        CHECK([name isEqual:@"ann"], "name");
        CHECK(token(200, @"{\"code\":200,\"valid\":false}", &name) == ListenBrainzTokenInvalid, "invalid");
        CHECK(name == nil, "no name when invalid");
        CHECK(token(401, @"") == ListenBrainzTokenInvalid, "401 invalid");
        CHECK(token(200, @"<html>") == ListenBrainzTokenUnknown, "web page -> unknown, not invalid");
        CHECK(token(503, @"") == ListenBrainzTokenUnknown, "503 -> unknown");
    }
    {
        g_context = "address";
        NSString *lbz = @"/apis/listenbrainz";
        CHECK([ScrobbleNormalizedServer(@" https://m.example.org/ ", lbz) isEqual:@"https://m.example.org/apis/listenbrainz"], "suffix added");
        CHECK([ScrobbleNormalizedServer(@"https://m.example.org/apis/listenbrainz/1/", lbz) isEqual:@"https://m.example.org/apis/listenbrainz"], "full address accepted");
        CHECK([ScrobbleNormalizedServer(@"HTTP://nas:42010", lbz) isEqual:@"http://nas:42010/apis/listenbrainz"], "port kept");
        CHECK([ScrobbleNormalizedServer(@"https://x.org/lb/1", nil) isEqual:@"https://x.org/lb"], "no suffix");
        CHECK(ScrobbleNormalizedServer(@"m.example.org", nil) == nil, "scheme required");
        CHECK(ScrobbleNormalizedServer(@"ftp://x.org", nil) == nil, "other scheme refused");
        CHECK(ScrobbleNormalizedServer(@"https://a:b@x.org", nil) == nil, "credentials in address refused");
        CHECK(ScrobbleNormalizedServer(@"", nil) == nil, "empty");
    }
    {
        g_context = "insecure";
        for (NSString *s in @[@"https://x.org", @"http://localhost:1", @"http://127.0.0.1", @"http://192.168.1.5:42010",
                              @"http://10.0.0.2", @"http://172.20.0.1", @"http://[::1]:80", @"http://[fd00::1]", @"http://nas", @"http://nas.local"]) {
            CHECK(!ScrobbleServerIsInsecure(s), s.UTF8String);
        }
        for (NSString *s in @[@"http://x.org", @"http://8.8.8.8", @"http://172.32.0.1", @"http://10.evil.com", @"http://10.0.0.evil",
                              @"http://100.100.1.1", @"http://[2001:db8::1]"]) {
            CHECK(ScrobbleServerIsInsecure(s), s.UTF8String);
        }
    }
    {
        g_context = "teal-record";
        ScrobbleTrack *t = makeTrack(@"Song");
        NSDictionary *r = [AtProtoProtocol playRecordForTrack:t clientVersion:@"9"];
        CHECK([r[@"playedTime"] isEqual:@"2025-06-15T15:06:40Z"], "UTC start time");
        CHECK([r[@"artists"][0][@"artistName"] isEqual:@"Björk & Co"] && [r[@"duration"] isEqual:@200], "fields");
        NSString *key = [AtProtoProtocol recordKeyForTrack:t];
        CHECK([key rangeOfString:@"^[234567abcdefghij][234567a-z]{12}$" options:NSRegularExpressionSearch].location == 0, "valid TID");
        CHECK([key isEqual:[AtProtoProtocol recordKeyForTrack:makeTrack(@"Song")]], "same play, same key");
        CHECK(![key isEqual:[AtProtoProtocol recordKeyForTrack:makeTrack(@"Other")]], "other title, other key");
        ScrobbleTrack *later = makeTrack(@"Song");
        later.timestamp += 1;
        CHECK([key compare:[AtProtoProtocol recordKeyForTrack:later]] == NSOrderedAscending, "keys sort by time");
        NSString *longName = [@"" stringByPaddingToLength:257 withString:@"x" startingAtIndex:0];
        CHECK([AtProtoProtocol playRecordForTrack:makeTrack(longName) clientVersion:@"9"] == nil, "title too long");
        t.album = longName;
        CHECK([AtProtoProtocol playRecordForTrack:t clientVersion:@"9"][@"releaseName"] == nil, "long album left out");
    }
    {
        g_context = "teal-identity";
        NSString *did = @"did:plc:abcdefghijklmnopqrstuvwx";
        NSDictionary *doc = @{@"id": did, @"alsoKnownAs": @[@"at://ann.bsky.social"],
                              @"service": @[@{@"id": @"#atproto_pds", @"type": @"AtprotoPersonalDataServer",
                                              @"serviceEndpoint": @"https://pds.example"}]};
        CHECK([[AtProtoProtocol serverFromIdentity:doc did:did handle:@"Ann.bsky.social"] isEqual:@"https://pds.example"], "server");
        CHECK([AtProtoProtocol serverFromIdentity:doc did:did handle:@"eve.bsky.social"] == nil, "handle must match");
        CHECK([AtProtoProtocol serverFromIdentity:doc did:@"did:plc:other" handle:@"ann.bsky.social"] == nil, "id must match");
        CHECK([[AtProtoProtocol identityURLForDID:@"did:web:x.org"].absoluteString isEqual:@"https://x.org/.well-known/did.json"], "did:web");
        CHECK([AtProtoProtocol identityURLForDID:@"did:web:x.org/evil"] == nil, "path refused");
    }
    {
        g_context = "teal-reply";
        CHECK([AtProtoProtocol resultForStatus:200 reply:@{@"uri": @"at://x"} headers:nil].outcome == ScrobbleSubmitOutcomeAccepted, "ok");
        CHECK([AtProtoProtocol resultForStatus:200 reply:nil headers:nil].outcome == ScrobbleSubmitOutcomeRetry, "no JSON");
        CHECK([AtProtoProtocol resultForStatus:401 reply:nil headers:nil].outcome == ScrobbleSubmitOutcomeNeedsSignIn, "401");
        CHECK([AtProtoProtocol resultForStatus:400 reply:@{@"error": @"InvalidRequest"} headers:nil].outcome == ScrobbleSubmitOutcomeDrop, "invalid record");
        CHECK([AtProtoProtocol resultForStatus:400 reply:nil headers:nil].outcome == ScrobbleSubmitOutcomePause, "400 from a proxy");
        CHECK([AtProtoProtocol resultForStatus:503 reply:nil headers:nil].outcome == ScrobbleSubmitOutcomeRetry, "503");
        CHECK([AtProtoProtocol needsNewSessionForStatus:400 reply:@{@"error": @"ExpiredToken"}], "expired");
        CHECK([AtProtoProtocol needsNewSessionForStatus:400 reply:@{@"error": @"InvalidToken"}], "invalid token");
        CHECK(![AtProtoProtocol needsNewSessionForStatus:400 reply:@{@"error": @"InvalidRequest"}], "bad record is not the token");
    }
    }  // autoreleasepool

    printf("ServiceProtocolTests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
