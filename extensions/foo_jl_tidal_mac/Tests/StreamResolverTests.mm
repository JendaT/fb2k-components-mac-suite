//
//  StreamResolverTests.mm
//  foo_jl_tidal_mac
//
//  The component's one set of services over the real API client and an
//  NSURLProtocol stub: which qualities are asked for and in which order, what is
//  remembered, what fails at once, what the console says, how the album lists of
//  a drag are fetched and waited for, and what the browser's search hands back.
//  The sign-in, the settings and the shared API client are stand-ins.
//

#include "../src/fb2k_sdk.h"
#import <Foundation/Foundation.h>
#import "../src/Core/SharedStreamCache.h"
#import "../src/Core/TidalErrors.h"
#import "../src/Core/TidalModels.h"
#import "../src/Core/TidalSearchResults.h"
#import "../src/Services/TidalAuthService.h"
#import "../src/Services/TidalSharedServices.h"
#include "tidal/TidalLog.h"
#include "tidal/fb2k/TidalConfig.h"
#import "StubURLProtocol.h"
#include "TestHarness.h"
#include <mutex>
#include <objc/runtime.h>
#include <string>
#include <vector>

using Lines = std::vector<std::string>;

#pragma mark - Stand-ins

static std::atomic<bool> g_dash{true};
static std::atomic<tidal::Quality> g_preferred{tidal::Quality::HiResLossless};

tidal::Quality tidal::TidalConfig::getPreferredQuality() { return g_preferred; }
bool tidal::TidalConfig::isDASHEnabled() { return g_dash; }

static NSError *g_tokenError = nil;
static std::atomic<bool> g_signedIn{true};
static std::atomic<int> g_tokenChecks{0};

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
@implementation JLTidalAuthService
@dynamic state, session, userCode, verificationURL, errorMessage, authenticated, lastRefreshWasTerminal, lastRefreshAttempt,
    lastRefreshError, browserSignInPending, browserExchangeInFlight, browserSignInMessage;
+ (instancetype)shared {
    static JLTidalAuthService *const service = [[JLTidalAuthService alloc] init];
    return service;
}
- (BOOL)hasSession { return g_signedIn; }
- (void)ensureValidTokenWithCompletion:(void (^)(NSError *))completion {
    ++g_tokenChecks;
    completion(g_tokenError);
}
@end
#pragma clang diagnostic pop

static void clearStreams(void) { tidal::sharedStreamCache().clear(); }

#pragma mark - Log

static std::mutex g_logLock;
static Lines g_log;

static void keepLine(tidal::LogLevel level, const char *line) {
    const std::lock_guard lock(g_logLock);
    g_log.push_back((level == tidal::LogLevel::Error ? "E " : "") + std::string(line).substr(std::string("[Tidal] ").size()));
}

/// The lines so far but those of the modules below.
static Lines takeLog(void) {
    const std::lock_guard lock(g_logLock);
    Lines out;
    for (const std::string &line : g_log) {
        bool isOther = line.find(" quality fields: ") != std::string::npos;
        for (const char *start : {"API request: ", "StreamCache ", "Playback info: ", "Manifest", "DASH SegmentTemplate: ",
                                  "DASH manifest", "BTS manifest", "Using direct URL", "Retrying "}) {
            isOther = isOther || line.starts_with(start);
        }
        if (!isOther) out.push_back(line);
    }
    g_log.clear();
    return out;
}

static void checkLog(const Lines &expected, const char *name) {
    const Lines got = takeLog();
    CHECK(got == expected, "%s: log of %zu lines, not %zu", name, got.size(), expected.size());
    if (got == expected) return;
    for (const std::string &line : got) printf("    %s\n", line.c_str());
}

#pragma mark - Fixtures

static NSString *queryValue(NSURL *url, NSString *name) {
    for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
        if ([item.name isEqualToString:name]) return item.value;
    }
    return nil;
}

static NSString *base64(NSString *text) {
    return [[text dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
}

static NSDictionary *direct(NSString *quality) {
    return @{@"assetPresentation": @"FULL", @"audioQuality": quality, @"bitDepth": @16, @"sampleRate": @44100,
             @"url": [@"https://cdn.example/" stringByAppendingString:quality]};
}

static NSDictionary *encrypted(NSString *quality) {
    NSString *manifest = @"{\"urls\":[\"https://cdn.example/a\"],\"encryptionType\":\"OLD_AES\"}";
    return @{@"assetPresentation": @"FULL", @"audioQuality": quality, @"manifestMimeType": @"application/vnd.tidal.bts",
             @"manifest": base64(manifest)};
}

/// `note` lies in a comment, to make the document as long as wanted.
static NSString *mpd(NSString *note) {
    return [NSString stringWithFormat:@"<?xml version=\"1.0\"?><!--%@--><MPD><Period><AdaptationSet><Representation>"
            @"<SegmentTemplate timescale=\"44100\" media=\"https://cdn.example/$Number$.mp4\" startNumber=\"1\"><SegmentTimeline>"
            @"<S d=\"100\" r=\"2\"/></SegmentTimeline></SegmentTemplate></Representation></AdaptationSet></Period></MPD>", note];
}

static NSDictionary *dash(NSString *quality, NSString *note) {
    return @{@"assetPresentation": @"FULL", @"audioQuality": quality, @"manifestMimeType": @"application/dash+xml",
             @"manifest": base64(mpd(note))};
}

/// The qualities asked for, in order.
static std::string asked(void) {
    std::string out;
    for (NSURL *url in [StubURLProtocol requests]) {
        out += (out.empty() ? "" : " ") + jl::str(queryValue(url, @"audioquality") ?: url.path);
    }
    return out;
}

/// `answers` by quality; what is missing answers 403.
static void answerWith(NSDictionary<NSString *, id> *answers) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        id answer = answers[queryValue(r.URL, @"audioquality") ?: r.URL.path];
        if ([answer isKindOfClass:[StubReply class]]) return answer;
        return answer ? [StubReply status:200 json:answer] : [StubReply status:403 json:nil];
    }];
    clearStreams();
    g_tokenChecks = 0;
    takeLog();
}

static const tidal::StreamResolver &streams(void) { return tidal::sharedServices().streams; }

static NSError *errorFrom(const std::optional<tidal::Failure> &failure) { return failure ? JLTidalErrorFrom(*failure) : nil; }

static JLTidalTrack *trackFrom(const tidal::Shared<tidal::Track> &track) { return track ? [[JLTidalTrack alloc] initWithCore:track] : nil; }

static JLTidalTrack *cachedTrack(NSString *trackID) { return trackFrom(streams().cachedTrack(jl::str(trackID))); }

static tidal::ListOf<tidal::Track> coreTracks(NSArray<JLTidalTrack *> *tracks) {
    tidal::ListOf<tidal::Track> list;
    for (JLTidalTrack *track in tracks) list.push_back(track.core);
    return list;
}

static tidal::StreamDone recorder(Outcome *o) {
    return [o](const tidal::Shared<tidal::PlaybackInfo> &info, const std::optional<tidal::Failure> &failure) {
        [o record:info ? [[JLTidalPlaybackInfo alloc] initWithCore:info] : nil error:errorFrom(failure)];
    };
}

static Outcome *resolve(NSString *trackID, JLTidalQuality quality) {
    Outcome *o = [Outcome new];
    streams().resolveStream(jl::str(trackID), JLTidalCoreQuality(quality), recorder(o));
    return o;
}

static BOOL answered(Outcome *o) {
    return waitUntil(10, ^BOOL { return o.calls > 0; });
}

/// Whether it is answered inside the call. Waits for the answer otherwise.
static bool isRemembered(NSString *trackID, JLTidalQuality quality) {
    Outcome *o = resolve(trackID, quality);
    const bool atOnce = o.calls == 1;
    CHECK(answered(o), "answered in the end");
    return atOnce;
}

static std::string streamOf(Outcome *o) {
    return jl::str(((JLTidalPlaybackInfo *)o.value).streamURL.absoluteString ?: @"(none)");
}

static JLTidalTrack *track(NSDictionary *json) { return [[JLTidalTrack alloc] initWithDictionary:json]; }

#pragma mark - Streams

static void testRemembered(void) {
    answerWith(@{@"LOSSLESS": direct(@"LOSSLESS"), @"HIGH": direct(@"HIGH")});
    Outcome *first = resolve(@"100", JLTidalQualityLossless);
    CHECK(answered(first) && first.error == nil, "stream: resolved");
    CHECK(!first.onMain, "stream: never through main, whose callers may wait there");
    CHECK(streamOf(first) == "https://cdn.example/LOSSLESS", "stream: its address");
    checkLog({"Trying quality LOSSLESS for track 100", "Resolved track 100 at Lossless (16-bit/44.1kHz)"}, "stream");

    Outcome *again = resolve(@"100", JLTidalQualityLossless);
    CHECK_EQ(again.calls, 1, "remembered: answered inside the call");
    CHECK(streamOf(again) == "https://cdn.example/LOSSLESS", "remembered: the same address");
    CHECK_EQ(g_tokenChecks, 1, "remembered: no token needed");
    Outcome *pinned = resolve(@"100", JLTidalQualityHigh);
    CHECK(answered(pinned) && streamOf(pinned) == "https://cdn.example/HIGH", "another quality: a stream of its own");
    CHECK(asked() == "LOSSLESS HIGH", "remembered: %s", asked().c_str());

    streams().forgetStreams("100");
    CHECK(answered(resolve(@"100", JLTidalQualityLossless)) && answered(resolve(@"100", JLTidalQualityHigh)), "forgotten: resolved");
    CHECK(asked() == "LOSSLESS HIGH LOSSLESS HIGH", "forgotten: every quality asked again: %s", asked().c_str());
}

static void testPreferredQuality(void) {
    answerWith(@{@"HIGH": direct(@"HIGH")});
    g_preferred = tidal::Quality::High;
    Outcome *o = [Outcome new];
    streams().resolveStream("100", recorder(o));
    CHECK(answered(o) && asked() == "HIGH", "preferred quality: asked for");
    CHECK(isRemembered(@"100", JLTidalQualityHigh), "preferred quality: remembered as that quality");
    g_preferred = tidal::Quality::HiResLossless;
}

static void testLowerQualities(void) {
    // Refused at the top. Remembered as what was asked for.
    answerWith(@{@"HIGH": direct(@"HIGH")});
    Outcome *o = resolve(@"100", JLTidalQualityHiResLossless);
    CHECK(answered(o) && streamOf(o) == "https://cdn.example/HIGH", "refused: the first that TIDAL gives");
    CHECK(asked() == "HI_RES_LOSSLESS LOSSLESS HIGH", "refused: %s", asked().c_str());
    checkLog({"Trying quality HI_RES_LOSSLESS for track 100", "Quality HI_RES_LOSSLESS: API error 205 - Subscription required",
              "Trying quality LOSSLESS for track 100", "Quality LOSSLESS: API error 205 - Subscription required",
              "Trying quality HIGH for track 100", "Resolved track 100 at High (320kbps)"}, "refused");
    CHECK(isRemembered(@"100", JLTidalQualityHiResLossless), "refused: remembered as the quality asked for");
    CHECK(!isRemembered(@"100", JLTidalQualityHigh), "refused: not as the one it came at");

    // Refused all the way.
    answerWith(@{});
    Outcome *none = resolve(@"100", JLTidalQualityLossless);
    CHECK(answered(none) && none.value == nil, "refused everywhere: no stream");
    CHECK_EQ(none.error.code, JLTidalErrorSubscriptionRequired, "refused everywhere: %ld", (long)none.error.code);
    CHECK(asked() == "LOSSLESS HIGH LOW", "refused everywhere: %s", asked().c_str());
    CHECK(!isRemembered(@"100", JLTidalQualityLossless), "refused everywhere: not remembered");

    // Any other error ends it.
    answerWith(@{@"HI_RES_LOSSLESS": [StubReply status:404 json:nil]});
    Outcome *missing = resolve(@"100", JLTidalQualityHiResLossless);
    CHECK(answered(missing) && missing.error.code == JLTidalErrorTrackNotFound, "not found: %ld", (long)missing.error.code);
    CHECK(asked() == "HI_RES_LOSSLESS", "not found: asked once");

    // TIDAL answers with less than asked for.
    answerWith(@{@"HI_RES_LOSSLESS": direct(@"HIGH")});
    Outcome *less = resolve(@"100", JLTidalQualityHiResLossless);
    CHECK(answered(less) && less.error == nil && asked() == "HI_RES_LOSSLESS", "less than asked: taken");
    checkLog({"Trying quality HI_RES_LOSSLESS for track 100",
              "Resolved track 100 at High (320kbps) (HI_RES_LOSSLESS not available for this track)"}, "less than asked");
}

static void testUnplayableAnswers(void) {
    answerWith(@{@"HI_RES_LOSSLESS": encrypted(@"HI_RES_LOSSLESS"), @"LOSSLESS": @{@"assetPresentation": @"FULL"}, @"HIGH": direct(@"HIGH")});
    Outcome *o = resolve(@"100", JLTidalQualityHiResLossless);
    CHECK(answered(o) && streamOf(o) == "https://cdn.example/HIGH", "encrypted, empty: the next quality");
    checkLog({"Trying quality HI_RES_LOSSLESS for track 100", "Quality HI_RES_LOSSLESS is DRM-protected for track 100; falling back",
              "Trying quality LOSSLESS for track 100",
              "Quality LOSSLESS unavailable for track 100 (no direct URL and no DASH SegmentTemplate); falling back",
              "Trying quality HIGH for track 100", "Resolved track 100 at High (320kbps)"}, "encrypted, empty");

    answerWith(@{@"LOW": encrypted(@"LOW")});
    Outcome *drm = resolve(@"100", JLTidalQualityLow);
    CHECK(answered(drm) && drm.value == nil && drm.error.code == JLTidalErrorDRMProtected, "encrypted everywhere: %ld", (long)drm.error.code);
    CHECK_STREQ(drm.error.localizedDescription, @"Track is DRM protected at all quality levels", "encrypted everywhere: message");

    answerWith(@{@"LOW": @{@"assetPresentation": @"FULL"}});
    Outcome *empty = resolve(@"100", JLTidalQualityLow);
    CHECK(answered(empty) && empty.error.code == JLTidalErrorStreamNotAvailable, "no address: %ld", (long)empty.error.code);
    CHECK_STREQ(empty.error.localizedDescription, @"No stream URL in response at any quality", "no address: message");

    // A sample is no quality problem.
    answerWith(@{@"LOSSLESS": @{@"assetPresentation": @"PREVIEW", @"previewReason": @"FULL_REQUIRES_PURCHASE",
                                @"audioQuality": @"LOSSLESS", @"url": @"https://cdn.example/sample"}});
    Outcome *preview = resolve(@"100", JLTidalQualityLossless);
    CHECK(answered(preview) && preview.value == nil && preview.error.code == JLTidalErrorPreviewOnly, "preview: %ld", (long)preview.error.code);
    CHECK_STREQ(preview.error.localizedDescription,
                @"TIDAL returned a preview clip, not the full track (FULL_REQUIRES_PURCHASE)", "preview: message");
    CHECK(asked() == "LOSSLESS", "preview: asked once");
    checkLog({"Trying quality LOSSLESS for track 100", "Track 100 returned a PREVIEW asset (reason: FULL_REQUIRES_PURCHASE)",
              "E Track 100: TIDAL returned a preview clip, not the full track (FULL_REQUIRES_PURCHASE)"}, "preview");
}

static void testDash(void) {
    answerWith(@{@"LOSSLESS": dash(@"LOSSLESS", @""), @"HIGH": direct(@"HIGH")});
    Outcome *o = resolve(@"100", JLTidalQualityLossless);
    CHECK(answered(o), "dash: answered");
    JLTidalPlaybackInfo *info = o.value;
    CHECK(o.error == nil && info.streamURL == nil && info.dashSegmentCount == 4, "dash: segments");
    CHECK_STREQ(info.dashMediaTemplate, @"https://cdn.example/$Number$.mp4", "dash: template");
    const std::string document = jl::str(mpd(@""));
    checkLog({"Trying quality LOSSLESS for track 100", "DASH MPD raw (len=" + std::to_string(document.size()) + "):\n" + document,
              "Resolved track 100 at Lossless (16-bit/44.1kHz)"}, "dash");

    // The console gets 4096 characters, of any size in bytes.
    NSString *note = [@"" stringByPaddingToLength:5000 withString:@"\u017e" startingAtIndex:0];
    answerWith(@{@"LOSSLESS": dash(@"LOSSLESS", note)});
    CHECK(answered(resolve(@"100", JLTidalQualityLossless)), "long manifest: answered");
    const Lines lines = takeLog();
    NSString *whole = mpd(note);
    CHECK(lines.size() == 3 && lines[1] == "DASH MPD raw (len=" + std::to_string(whole.length) + "):\n" +
                                               jl::str([whole substringToIndex:4096]), "long manifest: cut");

    // Off in the settings: such an answer is none, and its document isn't shown.
    g_dash = false;
    answerWith(@{@"LOSSLESS": dash(@"LOSSLESS", @""), @"HIGH": direct(@"HIGH")});
    Outcome *off = resolve(@"100", JLTidalQualityLossless);
    CHECK(answered(off) && streamOf(off) == "https://cdn.example/HIGH", "dash off: the next quality");
    checkLog({"Trying quality LOSSLESS for track 100",
              "Quality LOSSLESS unavailable for track 100 (no direct URL and no DASH SegmentTemplate); falling back",
              "Trying quality HIGH for track 100", "Resolved track 100 at High (320kbps)"}, "dash off");
    g_dash = true;
}

static void testNotStarted(void) {
    answerWith(@{@"LOSSLESS": direct(@"LOSSLESS")});
    streams().seedTracks(coreTracks(@[track(@{@"id": @201, @"allowStreaming": @NO}), track(@{@"id": @202, @"streamReady": @NO}),
                                        track(@{@"id": @203})]));
    CHECK(cachedTrack(@"203") != nil, "withdrawn: known");
    takeLog();
    for (NSString *trackID in @[@"201", @"202"]) {
        Outcome *o = resolve(trackID, JLTidalQualityLossless);
        CHECK_EQ(o.calls, 1, "withdrawn: answered inside the call");
        CHECK(o.value == nil && o.error.code == JLTidalErrorStreamNotAvailable, "withdrawn: %ld", (long)o.error.code);
        CHECK_STREQ(o.error.localizedDescription, @"Track is not available for streaming", "withdrawn: message");
    }
    CHECK([StubURLProtocol requests].count == 0 && g_tokenChecks == 0, "withdrawn: nothing asked");
    checkLog({"Track 201 is not streamable (allowStreaming=0 streamReady=1)", "Track 202 is not streamable (allowStreaming=1 streamReady=0)"},
             "withdrawn");
    CHECK(answered(resolve(@"203", JLTidalQualityLossless)) && asked() == "LOSSLESS", "a known track: resolved");

    g_tokenError = JLTidalError(JLTidalErrorTokenRefreshFailed, @"Failed to refresh token");
    answerWith(@{});
    Outcome *o = resolve(@"100", JLTidalQualityLossless);
    CHECK_EQ(o.calls, 1, "no token: answered");
    CHECK(o.value == nil && o.error.code == JLTidalErrorTokenRefreshFailed, "no token: %ld", (long)o.error.code);
    CHECK_STREQ(o.error.localizedDescription, @"Failed to refresh token", "no token: the sign-in's words");
    CHECK_EQ([StubURLProtocol requests].count, 0u, "no token: nothing asked");
    g_tokenError = nil;
}

// A sign-in clears the streams: an answer that the previous session asked for
// is handed over, but not kept.
static void testClearedMeanwhile(void) {
    answerWith(@{@"LOSSLESS": [StubReply hang]});
    Outcome *o = resolve(@"100", JLTidalQualityLossless);
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 1; }), "cleared: asked");
    clearStreams();
    [StubURLProtocol releaseHungWithStatus:200 json:direct(@"LOSSLESS")];
    CHECK(answered(o) && streamOf(o) == "https://cdn.example/LOSSLESS", "cleared: answered all the same");
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply status:404 json:nil]; }];
    CHECK(!isRemembered(@"100", JLTidalQualityLossless), "cleared: not remembered");
}

#pragma mark - Metadata

static Outcome *metadata(NSString *trackID) {
    Outcome *o = [Outcome new];
    streams().fetchTrack(jl::str(trackID), [o](const tidal::Shared<tidal::Track> &t, const std::optional<tidal::Failure> &failure) {
        [o record:trackFrom(t) error:errorFrom(failure)];
    });
    return o;
}

static void testMetadata(void) {
    answerWith(@{@"/v1/tracks/301": @{@"id": @301, @"title": @"Tide", @"artist": @{@"id": @9, @"name": @"Ondra"}},
                 @"/v1/tracks/302": @{@"title": @"No id"}});
    CHECK(cachedTrack(@"301") == nil && cachedTrack(@"") == nil, "metadata: unknown at first");
    Outcome *o = metadata(@"301");
    CHECK(answered(o) && o.error == nil, "metadata: answered");
    CHECK(!o.onMain, "metadata: never through main");
    CHECK_STREQ(((JLTidalTrack *)o.value).title, @"Tide", "metadata: the track");
    CHECK_STREQ(cachedTrack(@"301").title, @"Tide", "metadata: known now");
    CHECK_EQ(metadata(@"301").calls, 1, "metadata: then answered inside the call");
    CHECK(asked() == "/v1/tracks/301", "metadata: asked once");
    checkLog({"getMetadataForTrackID: 301", "getMetadataForTrackID: token valid, fetching from API",
                            "getMetadataForTrackID: got JSON with 3 keys", "getMetadataForTrackID: parsed track - title=Tide, artist=Ondra",
                            "getMetadataForTrackID: 301", "getMetadataForTrackID: returning cached metadata"}, "metadata");

    // An answer without an id is neither a track nor an error.
    Outcome *none = metadata(@"302");
    CHECK(answered(none) && none.value == nil && none.error == nil, "metadata without an id: nothing");
    CHECK(cachedTrack(@"302") == nil, "metadata without an id: not kept");
    checkLog({"getMetadataForTrackID: 302", "getMetadataForTrackID: token valid, fetching from API",
              "getMetadataForTrackID: got JSON with 1 keys", "getMetadataForTrackID: parsed track - title=(nil), artist=(nil)"},
             "metadata without an id");

    Outcome *refused = metadata(@"303");
    CHECK(answered(refused) && refused.value == nil && refused.error.code == JLTidalErrorSubscriptionRequired, "metadata refused");
    checkLog({"getMetadataForTrackID: 303", "getMetadataForTrackID: token valid, fetching from API",
              "getMetadataForTrackID: API error: Subscription required"}, "metadata refused");

    g_tokenError = JLTidalError(JLTidalErrorNotAuthenticated, @"Not authenticated");
    Outcome *signedOut = metadata(@"303");
    CHECK(signedOut.calls == 1 && signedOut.error.code == JLTidalErrorNotAuthenticated, "metadata without a token");
    checkLog({"getMetadataForTrackID: 303", "getMetadataForTrackID: token error: Not authenticated"}, "metadata without a token");
    g_tokenError = nil;
}

static void testSeeds(void) {
    answerWith(@{});
    streams().seedTracks(coreTracks(@[]));
    streams().seedTracks(coreTracks(@[track(@{@"id": @401, @"title": @"A"}), track(@{@"id": @402, @"title": @"B"})]));
    CHECK_STREQ(cachedTrack(@"402").title, @"B", "seeds: known at once");
    streams().seedTracks(coreTracks(@[track(@{@"id": @401, @"title": @"Other"})]));
    CHECK_STREQ(cachedTrack(@"401").title, @"A", "seeds: never over what is there");
    const Lines lines = takeLog();
    CHECK(lines.size() == 2 && lines[0].starts_with("Seeded metadata cache with 2 track(s), now ") &&
          lines[1].starts_with("Seeded metadata cache with 1 track(s), now "), "seeds: log");
    CHECK_EQ([StubURLProtocol requests].count, 0u, "seeds: nothing asked");
}

#pragma mark - Album lists

static const tidal::AlbumTrackStore &albums(void) { return tidal::sharedServices().albumTracks; }

static NSArray<JLTidalTrack *> *cachedAlbum(const char *albumID) {
    const tidal::TrackList tracks = albums().cachedTracks(albumID);
    return tracks ? JLTidalTracks(*tracks) : nil;
}

static NSDictionary<NSString *, NSArray<JLTidalTrack *> *> *waitForAlbums(NSArray<NSString *> *albumIDs, jl::Millis limit) {
    NSMutableDictionary *found = [NSMutableDictionary dictionary];
    for (const auto &[albumID, tracks] : albums().waitForAlbums(jl::strs(albumIDs), limit)) found[jl::ns(albumID)] = JLTidalTracks(*tracks);
    return found;
}

static NSString *titles(NSArray<JLTidalTrack *> *tracks) {
    return tracks ? [[tracks valueForKey:@"title"] componentsJoinedByString:@" "] : nil;
}

static void testAlbumLists(void) {
    NSDictionary *list = @{@"items": @[@{@"id": @501, @"title": @"One"}, @{@"id": @502, @"title": @"Two"}]};
    answerWith(@{@"/v1/albums/1/tracks": list, @"/v1/albums/3/tracks": @{@"items": @[]}});
    CHECK(cachedAlbum("1") == nil && cachedAlbum("") == nil, "album: unknown at first");
    // Main waits here, so nothing of the fetch may need it.
    NSDictionary *found = waitForAlbums(@[@"1", @"2", @"3", @"", @"1"], jl::Millis(10000));
    CHECK_EQ(found.count, 2u, "album: the lists that arrived");
    CHECK_STREQ(titles(found[@"1"]), @"One Two", "album: in order");
    CHECK(found[@"3"] != nil && [found[@"3"] count] == 0, "album: an empty one is an answer");
    CHECK_EQ([StubURLProtocol requests].count, 3u, "album: asked once each");
    CHECK_STREQ(cachedTrack(@"502").title, @"Two", "album: its tracks are known to the reader");
    const Lines lines = takeLog();
    CHECK(std::ranges::count(lines, "Album 2 track list not fetched: Subscription required") == 1, "album: failure in the log");

    CHECK_STREQ(titles(cachedAlbum("1")), @"One Two", "album: known now");
    albums().prefetch("1");
    albums().prefetch("");
    CHECK_EQ(waitForAlbums(@[@"1"], jl::Millis(10000)).count, 1u, "album: known, not waited for");
    CHECK_EQ([StubURLProtocol requests].count, 3u, "album: not asked again");
    CHECK_EQ(waitForAlbums(@[@"2"], jl::Millis(10000)).count, 0u, "album: the failed one fails again");
    CHECK_EQ([StubURLProtocol requests].count, 4u, "album: after being asked again");
}

static void testAlbumWait(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; }];
    albums().prefetch("11");
    albums().prefetch("11");
    albums().setTracks("12", coreTracks(@[track(@{@"id": @601, @"title": @"Given"})]));
    albums().setTracks("", coreTracks(@[]));
    NSDate *start = [NSDate date];
    NSDictionary *found = waitForAlbums(@[@"11", @"12", @"13"], jl::Millis(300));
    const NSTimeInterval waited = -start.timeIntervalSinceNow;
    CHECK(waited >= 0.29, "wait: as long as allowed (%.3f s)", waited);
    CHECK(found.count == 1 && [titles(found[@"12"]) isEqualToString:@"Given"], "wait: what is known");
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 2; }), "wait: one request per album");

    // An answer that comes late is kept for the next drop.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        [StubURLProtocol releaseHungWithStatus:200 json:@{@"items": @[@{@"id": @602, @"title": @"Late"}]}];
    });
    start = [NSDate date];
    found = waitForAlbums(@[@"11", @"13"], jl::Millis(60000));
    // The lists are found at the limit too, so only the time tells who ended the wait.
    CHECK(-start.timeIntervalSinceNow < 30, "wait: over with the last answer");
    CHECK(found.count == 2 && [titles(found[@"11"]) isEqualToString:@"Late"], "wait: joined the running fetches");
    CHECK_EQ([StubURLProtocol requests].count, 2u, "wait: nothing asked twice");
}

#pragma mark - Search

static Outcome *search(const char *words, tidal::SearchKinds kinds) {
    Outcome *o = [Outcome new];
    tidal::sharedServices().search->search(
        {.text = words, .kinds = kinds, .limit = 50, .offset = 100},
        [o](const tidal::Shared<tidal::SearchResults> &results, const std::optional<tidal::Failure> &failure) {
            [o record:results ? [[JLTidalSearchResults alloc] initWithCore:*results] : nil error:errorFrom(failure)];
        });
    CHECK_EQ(o.calls, 0, "search: never answered inside the call");
    CHECK(answered(o), "search: answered");
    CHECK(o.onMain, "search: on main");
    return o;
}

static void testSearch(void) {
    answerWith(@{@"/v1/search": @{@"tracks": @{@"items": @[@{@"id": @801, @"title": @"Blue"}], @"totalNumberOfItems": @40}}});
    Outcome *found = search("blue train", tidal::SearchTracks);
    JLTidalSearchResults *results = found.value;
    CHECK(found.error == nil && results.tracks.count == 1 && results.totalTracks == 40, "search: results");
    CHECK_STREQ(results.tracks.firstObject.title, @"Blue", "search: the track");
    CHECK_EQ(results.requestedKinds, JLTidalSearchKindTracks, "search: kinds");
    NSURL *url = [StubURLProtocol requests].firstObject;
    CHECK_EQ([StubURLProtocol requests].count, 1u, "search: one request");
    CHECK_STREQ(queryValue(url, @"query"), @"blue train", "search: text");
    CHECK_STREQ(queryValue(url, @"types"), @"TRACKS", "search: types");
    CHECK_STREQ(queryValue(url, @"limit"), @"50", "search: limit");
    CHECK_STREQ(queryValue(url, @"offset"), @"100", "search: offset");

    answerWith(@{});
    Outcome *refused = search("q", tidal::SearchTracks);
    CHECK(refused.value == nil && refused.error.code == JLTidalErrorSubscriptionRequired, "search refused: error");
    CHECK_STREQ(refused.error.localizedDescription, @"Subscription required", "search refused: text");

    g_signedIn = false;
    Outcome *signedOut = search("q", tidal::SearchTracks);
    g_signedIn = true;
    CHECK(signedOut.value == nil && signedOut.error.code == JLTidalErrorNotAuthenticated, "search signed out: error");
    CHECK_EQ([StubURLProtocol requests].count, 1u, "search signed out: nothing asked");
}

#pragma mark - Quit

static void testShutdown(void) {
    answerWith(@{@"LOSSLESS": direct(@"LOSSLESS")});
    CHECK(answered(resolve(@"100", JLTidalQualityLossless)), "shutdown: resolved before");
    streams().seedTracks(coreTracks(@[track(@{@"id": @701})]));
    CHECK(cachedTrack(@"701") != nil, "shutdown: known before");
    takeLog();
    tidal::sharedServices().streams.shutdown();
    checkLog({"StreamResolver shutdown"}, "shutdown");
    CHECK(cachedTrack(@"701") == nil, "shutdown: no track kept");
    CHECK(!isRemembered(@"100", JLTidalQualityLossless), "shutdown: no stream kept");
}

int main(void) {
    @autoreleasepool {
        JLTidalAPI *const api = makeStubbedAPI();
        method_setImplementation(class_getClassMethod([JLTidalAPI class], @selector(shared)),
                                 imp_implementationWithBlock(^(id) { return api; }));
        tidal::setLogBackend(keepLine);
        tidal::debugLoggingCacheRef() = true;
        testRemembered();
        testPreferredQuality();
        testLowerQualities();
        testUnplayableAnswers();
        testDash();
        testNotStarted();
        testClearedMeanwhile();
        testMetadata();
        testSeeds();
        testAlbumLists();
        testAlbumWait();
        testSearch();
        testShutdown();
        spin(0.2);
        CHECK(waitUntil(5, ^BOOL { return [JLTidalAPI requestSlotsInUse] == 0; }), "no slot left taken at the end");
    }
    return testHarnessFinish("StreamResolver");
}
