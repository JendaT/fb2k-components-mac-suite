//
//  SearchServiceTests.mm
//  foo_jl_tidal_mac
//
//  JLTidalSearchService and JLTidalResolveService over the real API client
//  and an NSURLProtocol stub: signed out makes no request, answers always
//  come one main-queue hop later with the caller's generation, one kind sends
//  the browser's URL, several kinds send one request and fall back to one per
//  kind when TIDAL refuses or leaves a kind out, API errors pass through,
//  cancel answers at once, refs resolve in order, and nothing is delivered
//  once quitting.
//

#import <Foundation/Foundation.h>
#import "../src/Services/TidalSearchService.h"
#import "../src/Services/TidalResolveService.h"
#import "../src/Services/TidalAlbumArtistStore.h"
#import "../src/Core/TidalErrors.h"
#include "../src/Core/TidalNamespace.h"
#include "tidal/TidalQuit.h"
#import "StubURLProtocol.h"
#include "TestHarness.h"

#pragma mark - Fixtures

static NSString *queryValue(NSURL *url, NSString *name) {
    for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
        if ([item.name isEqualToString:name]) return item.value;
    }
    return nil;
}

static NSArray *trackItems(NSInteger first, NSInteger count) {
    NSMutableArray *items = [NSMutableArray array];
    for (NSInteger i = 0; i < count; ++i) [items addObject:@{@"id": @(first + i), @"title": @"t"}];
    return items;
}

static NSDictionary *searchBlock(NSArray *items, NSInteger total) {
    return @{@"items": items, @"totalNumberOfItems": @(total)};
}

static NSDictionary *searchAnswer(NSString *types) {
    NSMutableDictionary *answer = [NSMutableDictionary dictionary];
    if ([types containsString:@"TRACKS"]) answer[@"tracks"] = searchBlock(trackItems(1, 2), 40);
    if ([types containsString:@"ALBUMS"]) answer[@"albums"] = searchBlock(@[@{@"id": @10, @"title": @"A"}], 4);
    if ([types containsString:@"ARTISTS"]) answer[@"artists"] = searchBlock(@[@{@"id": @20, @"name": @"R"}], 1);
    if ([types containsString:@"PLAYLISTS"]) {
        answer[@"playlists"] = searchBlock(@[@{@"uuid": @"p-1", @"title": @"P"}], 3);
    }
    return answer;
}

@interface SeedLog : NSObject
@property (atomic, strong) NSMutableArray<NSString *> *trackIDs;
@property (atomic) int calls;
@end
@implementation SeedLog
- (instancetype)init {
    if ((self = [super init])) _trackIDs = [NSMutableArray array];
    return self;
}
- (void)seed:(NSArray<JLTidalTrack *> *)tracks {
    @synchronized (self) {
        self.calls = self.calls + 1;
        for (JLTidalTrack *t in tracks) [self.trackIDs addObject:t.trackID];
    }
}
@end

static BOOL g_signedIn = YES;

static JLTidalSearchService *makeSearch(JLTidalAPI *api, SeedLog *seeds) {
    return [[JLTidalSearchService alloc] initWithAPI:api
                                        sessionCheck:^BOOL { return g_signedIn; }
                                         trackSeeder:^(NSArray<JLTidalTrack *> *tracks) { [seeds seed:tracks]; }];
}

static JLTidalResolveService *makeResolve(JLTidalAPI *api, SeedLog *seeds, JLTidalAlbumArtistStore *artists = nil) {
    return [[JLTidalResolveService alloc] initWithAPI:api
                                         sessionCheck:^BOOL { return g_signedIn; }
                                          trackSeeder:^(NSArray<JLTidalTrack *> *tracks) { [seeds seed:tracks]; }
                                         albumArtists:artists];
}

// A store told of every album record `api` sees, as Main.mm wires the shared one.
static JLTidalAlbumArtistStore *makeArtists(JLTidalAPI *api) {
    JLTidalAlbumArtistStore *store = [[JLTidalAlbumArtistStore alloc] initWithAPI:api];
    api.albumNoter = ^(NSArray<JLTidalAlbum *> *albums) { [store noteAlbums:albums]; };
    return store;
}

@interface SearchOutcome : Outcome
@property (atomic) NSUInteger generation;
@end
@implementation SearchOutcome
@end

static JLTidalOperationHandle *runSearch(JLTidalSearchService *service, NSString *text, JLTidalSearchKinds kinds,
                                         NSUInteger generation, SearchOutcome *o) {
    return [service searchText:text kinds:kinds limit:50 offset:0 generation:generation
                    completion:^(JLTidalSearchResults *results, NSError *error, NSUInteger gen) {
        o.generation = gen;
        [o record:results error:error];
    }];
}

// Both gates: the shared one and the search source's.
static BOOL slotsBack(void) {
    return waitUntil(2.0, ^BOOL {
        return [JLTidalAPI requestSlotsInUse] == 0 && [JLTidalAPI sourceRequestSlotsInUse] == 0;
    });
}

#pragma mark - Search service

static void testSignedOutAndEmpty(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:@{}];
    }];
    JLTidalSearchService *service = makeSearch(makeStubbedAPI(), [SeedLog new]);

    g_signedIn = NO;
    SearchOutcome *o = [SearchOutcome new];
    runSearch(service, @"x", JLTidalSearchKindTracks, 7, o);
    CHECK_EQ(o.calls, 0, "signed out: not answered synchronously");
    CHECK(waitUntil(2, ^BOOL { return o.calls > 0; }), "signed out: answered");
    CHECK_EQ(o.error.code, JLTidalErrorNotAuthenticated, "signed out: 100 (%ld)", (long)o.error.code);
    CHECK(o.onMain, "signed out: on main");
    CHECK_EQ(o.generation, 7u, "signed out: generation handed back");
    g_signedIn = YES;

    SearchOutcome *e = [SearchOutcome new];
    runSearch(service, @"", JLTidalSearchKindsAll, 8, e);
    CHECK_EQ(e.calls, 0, "empty: not answered synchronously");
    CHECK(waitUntil(2, ^BOOL { return e.calls > 0; }), "empty: answered");
    JLTidalSearchResults *r = e.value;
    CHECK(e.error == nil && r.tracks.count == 0 && r.requestedKinds == JLTidalSearchKindsAll, "empty: empty results");
    CHECK(e.onMain, "empty: on main");

    CHECK_EQ([StubURLProtocol requests].count, 0u, "signed out and empty: no request");
}

static void testOneKind(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:searchAnswer(queryValue(r.URL, @"types"))];
    }];
    SeedLog *seeds = [SeedLog new];
    JLTidalSearchService *service = makeSearch(makeStubbedAPI(), seeds);
    SearchOutcome *o = [SearchOutcome new];
    runSearch(service, @"blue train", JLTidalSearchKindTracks, 42, o);
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "one kind: answered");
    CHECK(o.onMain, "one kind: on main");
    CHECK_EQ(o.generation, 42u, "one kind: generation");
    JLTidalSearchResults *r = o.value;
    CHECK(o.error == nil && r.tracks.count == 2, "one kind: two tracks");
    CHECK_EQ(r.totalTracks, 40, "one kind: total");
    CHECK_EQ([StubURLProtocol requests].count, 1u, "one kind: one request");
    CHECK_STREQ([StubURLProtocol requests].firstObject.absoluteString,
                @"https://api.tidal.com/v1/search?query=blue%20train&types=TRACKS&limit=50&offset=0&countryCode=US",
                "one kind: the browser's URL");
    CHECK(seeds.calls == 1 && seeds.trackIDs.count == 2, "one kind: tracks seeded");

    // The same answer for albums seeds nothing.
    SearchOutcome *a = [SearchOutcome new];
    runSearch(service, @"blue train", JLTidalSearchKindAlbums, 1, a);
    CHECK(waitUntil(5, ^BOOL { return a.calls > 0; }), "albums: answered");
    CHECK_EQ(seeds.calls, 1, "albums: no seeding");
    CHECK(slotsBack(), "one kind: slots back");
}

static void testErrorPassesThrough(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:404 json:@{@"status": @404}];
    }];
    JLTidalAPI *api = makeStubbedAPI();
    JLTidalSearchService *service = makeSearch(api, [SeedLog new]);
    SearchOutcome *o = [SearchOutcome new];
    runSearch(service, @"x", JLTidalSearchKindArtists, 3, o);
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "error: answered");

    Outcome *direct = [Outcome new];
    [api searchArtistsWithQuery:@"x" limit:50 offset:0 completion:^(NSArray *artists, NSError *error) {
        [direct record:artists error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { return direct.calls > 0; }), "error: direct API answered");
    CHECK_EQ(o.error.code, direct.error.code, "error: same code as the API's (%ld)", (long)o.error.code);
    CHECK_STREQ(o.error.localizedDescription, direct.error.localizedDescription, "error: same message");
    CHECK(o.value == nil, "error: no results");
    CHECK(slotsBack(), "error: slots back");
}

static void testSeveralKinds(void) {
    // All four blocks in one answer: one request.
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:searchAnswer(queryValue(r.URL, @"types"))];
    }];
    JLTidalSearchService *service = makeSearch(makeStubbedAPI(), [SeedLog new]);
    SearchOutcome *o = [SearchOutcome new];
    runSearch(service, @"q", JLTidalSearchKindsAll, 1, o);
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "all: answered");
    JLTidalSearchResults *r = o.value;
    CHECK_EQ(r.presentKinds, JLTidalSearchKindsAll, "all: four kinds");
    CHECK(r.tracks.count == 2 && r.albums.count == 1 && r.artists.count == 1 && r.playlists.count == 1,
          "all: each kind parsed");
    CHECK_EQ([StubURLProtocol requests].count, 1u, "all: one request");
    CHECK_STREQ(queryValue([StubURLProtocol requests].firstObject, @"types"), @"TRACKS,ALBUMS,ARTISTS,PLAYLISTS",
                "all: every type asked for");

    // Only the tracks block comes back: the other three are asked per kind.
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        NSString *types = queryValue(r.URL, @"types");
        if ([types containsString:@","]) return [StubReply status:200 json:searchAnswer(@"TRACKS")];
        return [StubReply status:200 json:searchAnswer(types)];
    }];
    SearchOutcome *m = [SearchOutcome new];
    runSearch(service, @"q", JLTidalSearchKindsAll, 2, m);
    CHECK(waitUntil(5, ^BOOL { return m.calls > 0; }), "missing: answered");
    JLTidalSearchResults *mr = m.value;
    CHECK(m.error == nil && mr.presentKinds == JLTidalSearchKindsAll, "missing: merged to all four");
    CHECK(mr.albums.count == 1 && mr.playlists.count == 1 && mr.totalPlaylists == 3, "missing: per-kind blocks merged");
    NSArray<NSURL *> *seen = [StubURLProtocol requests];
    CHECK_EQ(seen.count, 4u, "missing: one multi request plus three (%lu)", (unsigned long)seen.count);
    NSMutableSet *fallbackTypes = [NSMutableSet set];
    for (NSUInteger i = 1; i < seen.count; ++i) [fallbackTypes addObject:queryValue(seen[i], @"types") ?: @""];
    NSSet *expectedTypes = [NSSet setWithArray:@[@"ALBUMS", @"ARTISTS", @"PLAYLISTS"]];
    CHECK([fallbackTypes isEqualToSet:expectedTypes], "missing: only the missing kinds asked again");

    // The multi request refused with 400: every kind asked on its own.
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        NSString *types = queryValue(r.URL, @"types");
        if ([types containsString:@","]) return [StubReply status:400 json:@{@"status": @400}];
        return [StubReply status:200 json:searchAnswer(types)];
    }];
    SearchOutcome *f = [SearchOutcome new];
    runSearch(service, @"q", JLTidalSearchKindTracks | JLTidalSearchKindPlaylists, 3, f);
    CHECK(waitUntil(5, ^BOOL { return f.calls > 0; }), "refused: answered");
    JLTidalSearchResults *fr = f.value;
    CHECK(f.error == nil && fr.tracks.count == 2 && fr.playlists.count == 1, "refused: per-kind results");
    CHECK_EQ([StubURLProtocol requests].count, 3u, "refused: one refused request plus two");

    // A per-kind failure fails the whole search.
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        NSString *types = queryValue(r.URL, @"types");
        if ([types containsString:@","]) return [StubReply status:400 json:nil];
        if ([types isEqualToString:@"ALBUMS"]) return [StubReply status:403 json:nil];
        return [StubReply status:200 json:searchAnswer(types)];
    }];
    SearchOutcome *x = [SearchOutcome new];
    runSearch(service, @"q", JLTidalSearchKindTracks | JLTidalSearchKindAlbums, 4, x);
    CHECK(waitUntil(5, ^BOOL { return x.calls > 0; }), "partial failure: answered");
    CHECK_EQ(x.error.code, JLTidalErrorSubscriptionRequired, "partial failure: the failing kind's error (%ld)",
             (long)x.error.code);
    CHECK(x.value == nil, "partial failure: no partial results");
    CHECK(slotsBack(), "several kinds: slots back");
}

static void testSearchCancel(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; }];
    JLTidalSearchService *service = makeSearch(makeStubbedAPI(), [SeedLog new]);
    SearchOutcome *o = [SearchOutcome new];
    JLTidalOperationHandle *op = runSearch(service, @"q", JLTidalSearchKindTracks, 9, o);
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 1; }), "cancel: request sent");
    [op cancel];
    CHECK_EQ(o.calls, 0, "cancel: answered through the main queue, not inside cancel");
    CHECK(waitUntil(1, ^BOOL { return o.calls > 0; }), "cancel: answered at once");
    CHECK_EQ(o.error.code, JLTidalErrorCancelled, "cancel: 901");
    CHECK_EQ(o.generation, 9u, "cancel: generation");
    CHECK(o.onMain, "cancel: on main");
    // The answer comes before the task is torn down; wait for the abort.
    CHECK(waitUntil(2, ^BOOL { return [StubURLProtocol stoppedCount] == 1; }), "cancel: request aborted");
    [StubURLProtocol releaseHungWithStatus:200 json:searchAnswer(@"TRACKS")];
    spin(0.3);
    CHECK_EQ(o.calls, 1, "cancel: nothing after the cancelled answer");
    CHECK(slotsBack(), "cancel: slots back");
}

#pragma mark - Resolve service

static StubReply *resolveResponder(NSURLRequest *r, NSInteger i) {
    NSString *path = r.URL.path;
    NSInteger offset = [queryValue(r.URL, @"offset") integerValue];
    if ([path isEqualToString:@"/v1/albums/77/tracks"]) {
        return [StubReply status:200 json:@{@"items": offset == 0 ? trackItems(1000, 100) : trackItems(1100, 3)}];
    }
    if ([path isEqualToString:@"/v1/albums/404/tracks"]) return [StubReply status:404 json:nil];
    if ([path isEqualToString:@"/v1/playlists/pl-1/tracks"]) {
        return [StubReply status:200 json:@{@"items": @[@{@"item": @{@"id": @501}}, @{@"item": @{@"id": @502}}]}];
    }
    if ([path isEqualToString:@"/v1/artists/9/toptracks"]) {
        return [StubReply status:200 json:@{@"items": trackItems(900, 2)}];
    }
    if ([path isEqualToString:@"/v1/tracks/31"]) {
        return [StubReply status:200 json:@{@"id": @31, @"artist": @{@"id": @9}, @"album": @{@"id": @77}}];
    }
    if ([path isEqualToString:@"/v1/tracks/34"]) return [StubReply status:200 json:@{@"id": @34}];
    if ([path isEqualToString:@"/v1/tracks/404"]) return [StubReply status:404 json:nil];
    if ([path isEqualToString:@"/v1/tracks/31/radio"]) {
        // The seed first, then ids in no order.
        return [StubReply status:200 json:@{@"items": @[@{@"id": @31}, @{@"id": @905}, @{@"id": @12}, @{@"id": @77}],
                                            @"limit": @100, @"offset": @0, @"totalNumberOfItems": @4}];
    }
    if ([path isEqualToString:@"/v1/tracks/32/radio"]) return [StubReply status:404 json:nil];
    if ([path isEqualToString:@"/v1/tracks/33/radio"]) return [StubReply status:200 json:@{@"items": @[]}];
    if ([path isEqualToString:@"/v1/search"]) {
        // 50 a page, for ever: the 300-track cap ends it.
        return [StubReply status:200 json:@{@"tracks": searchBlock(trackItems(10000 + offset, 50), 100000)}];
    }
    return [StubReply status:500 json:nil];
}

static JLTidalOperationHandle *runResolve(JLTidalResolveService *service, NSArray *refs, Outcome *o) {
    return [service resolveRefs:refs completion:^(JLTidalResolveResult *result, NSError *error) {
        [o record:result error:error];
    }];
}

static JLTidalResolveRef *ref(tidal::ts_kind kind, NSString *identifier) {
    return [JLTidalResolveRef refWithKind:kind identifier:identifier];
}

static void testResolveInOrder(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return resolveResponder(r, i); }];
    SeedLog *seeds = [SeedLog new];
    JLTidalResolveService *service = makeResolve(makeStubbedAPI(), seeds);
    Outcome *o = [Outcome new];
    runResolve(service, @[ref(tidal::ts_kind_track, @"123"), ref(tidal::ts_kind_album, @"77"),
                          ref(tidal::ts_kind_playlist, @"pl-1"), ref(tidal::ts_kind_artist, @"9")], o);
    CHECK_EQ(o.calls, 0, "order: not answered synchronously");
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "order: answered");
    CHECK(o.onMain, "order: on main");
    JLTidalResolveResult *r = o.value;
    CHECK(o.error == nil, "order: no error");
    CHECK_EQ(r.locations.count, 1u + 103u + 2u + 2u, "order: every track (%lu)", (unsigned long)r.locations.count);
    if (r.locations.count == 108) {
        CHECK_STREQ(r.locations[0], @"tidal://track/123", "order: the track ref first");
        CHECK_STREQ(r.locations[1], @"tidal://track/1000", "order: then the album, from its first track");
        CHECK_STREQ(r.locations[103], @"tidal://track/1102", "order: the album's last track (page 2)");
        CHECK_STREQ(r.locations[104], @"tidal://track/501", "order: then the playlist");
        CHECK_STREQ(r.locations[106], @"tidal://track/900", "order: then the artist's top tracks");
    }
    CHECK_EQ(r.tracksByLocation.count, 107u, "order: the fetched tracks by location (%lu)",
             (unsigned long)r.tracksByLocation.count);
    CHECK_STREQ(r.tracksByLocation[@"tidal://track/1102"].trackID, @"1102", "order: an album track by location");
    CHECK_STREQ(r.tracksByLocation[@"tidal://track/900"].trackID, @"900", "order: an artist's track by location");
    CHECK(r.tracksByLocation[@"tidal://track/123"] == nil, "order: the track ref has none");
    CHECK_EQ(r.failedRefCount, 0u, "order: nothing failed");
    CHECK(r.message == nil, "order: no message");
    CHECK(seeds.trackIDs.count == 107 && ![seeds.trackIDs containsObject:@"123"],
          "order: fetched tracks seeded, the track ref not (%lu)", (unsigned long)seeds.trackIDs.count);
    CHECK(slotsBack(), "order: slots back");
}

static void testResolveFailures(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return resolveResponder(r, i); }];
    JLTidalResolveService *service = makeResolve(makeStubbedAPI(), [SeedLog new]);

    Outcome *o = [Outcome new];
    runResolve(service, @[ref(tidal::ts_kind_album, @"404"), ref(tidal::ts_kind_track, @"12a"),
                          ref(tidal::ts_kind_artist, @"9"), ref(tidal::ts_kind_mix, @"m")], o);
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "failures: answered");
    JLTidalResolveResult *r = o.value;
    CHECK(o.error == nil, "failures: a partial resolve is not an error");
    CHECK_EQ(r.failedRefCount, 3u, "failures: three refs skipped");
    CHECK_EQ(r.locations.count, 2u, "failures: the artist's tracks kept");
    CHECK_STREQ(r.message, @"3 of 4 items could not be resolved", "failures: message");

    Outcome *all = [Outcome new];
    runResolve(service, @[ref(tidal::ts_kind_album, @"404"), ref(tidal::ts_kind_track, @"")], all);
    CHECK(waitUntil(5, ^BOOL { return all.calls > 0; }), "all failed: answered");
    CHECK_EQ(all.error.code, JLTidalErrorTrackNotFound, "all failed: the first ref's error (%ld)", (long)all.error.code);
    CHECK_EQ(((JLTidalResolveResult *)all.value).failedRefCount, 2u, "all failed: result still counts");

    Outcome *tracksOnly = [Outcome new];
    runResolve(service, @[ref(tidal::ts_kind_track, @"1"), ref(tidal::ts_kind_track, @"2")], tracksOnly);
    CHECK(waitUntil(2, ^BOOL { return tracksOnly.calls > 0; }), "track refs: answered");
    JLTidalResolveResult *tr = tracksOnly.value;
    CHECK(tr.locations.count == 2 && tr.tracksByLocation != nil && tr.tracksByLocation.count == 0,
          "track refs: locations, no fetched tracks");

    Outcome *none = [Outcome new];
    runResolve(service, @[], none);
    CHECK(waitUntil(2, ^BOOL { return none.calls > 0; }), "no refs: answered");
    CHECK(none.error == nil && ((JLTidalResolveResult *)none.value).locations.count == 0, "no refs: empty");

    g_signedIn = NO;
    NSUInteger before = [StubURLProtocol requests].count;
    Outcome *out = [Outcome new];
    runResolve(service, @[ref(tidal::ts_kind_album, @"77")], out);
    CHECK(waitUntil(2, ^BOOL { return out.calls > 0; }), "signed out: answered");
    CHECK_EQ(out.error.code, JLTidalErrorNotAuthenticated, "signed out: 100");
    CHECK_EQ([StubURLProtocol requests].count, before, "signed out: no request");
    g_signedIn = YES;
    CHECK(slotsBack(), "failures: slots back");
}

static void testResolveQuery(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return resolveResponder(r, i); }];
    JLTidalResolveService *service = makeResolve(makeStubbedAPI(), [SeedLog new]);
    Outcome *o = [Outcome new];
    runResolve(service, @[ref(tidal::ts_kind_query, @"coltrane")], o);
    CHECK(waitUntil(10, ^BOOL { return o.calls > 0; }), "query: answered");
    JLTidalResolveResult *r = o.value;
    CHECK_EQ(r.locations.count, (NSUInteger)kTidalResolveQueryMaxTracks, "query: capped at 300 (%lu)",
             (unsigned long)r.locations.count);
    CHECK_EQ(r.tracksByLocation.count, (NSUInteger)kTidalResolveQueryMaxTracks, "query: every track by location");
    CHECK_EQ([StubURLProtocol requests].count, 6u, "query: six pages of 50");
    CHECK_STREQ(queryValue([StubURLProtocol requests].lastObject, @"offset"), @"250", "query: last page at 250");

    // A short page ends it early.
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:@{@"tracks": searchBlock(trackItems(1, i == 0 ? 50 : 7), 57)}];
    }];
    Outcome *s = [Outcome new];
    runResolve(service, @[ref(tidal::ts_kind_query, @"rare")], s);
    CHECK(waitUntil(5, ^BOOL { return s.calls > 0; }), "short: answered");
    CHECK_EQ(((JLTidalResolveResult *)s.value).locations.count, 57u, "short: 57 tracks");
    CHECK_EQ([StubURLProtocol requests].count, 2u, "short: two pages");
    CHECK(slotsBack(), "query: slots back");
}

static void testResolveRadio(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return resolveResponder(r, i); }];
    SeedLog *seeds = [SeedLog new];
    JLTidalResolveService *service = makeResolve(makeStubbedAPI(), seeds);
    Outcome *o = [Outcome new];
    runResolve(service, @[ref(tidal::ts_kind_mix, @"radio:track:31")], o);
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "radio: answered");
    JLTidalResolveResult *r = o.value;
    NSArray *expected = @[@"tidal://track/31", @"tidal://track/905", @"tidal://track/12", @"tidal://track/77"];
    CHECK(o.error == nil && [r.locations isEqualToArray:expected], "radio: TIDAL's order, the seed first");
    CHECK_EQ(r.tracksByLocation.count, 4u, "radio: the fetched tracks by location");
    CHECK_EQ(seeds.trackIDs.count, 4u, "radio: seeded");
    CHECK_EQ([StubURLProtocol requests].count, 1u, "radio: one request");
    CHECK_STREQ(queryValue([StubURLProtocol requests].firstObject, @"limit"), @"100", "radio: 100 asked for");

    for (NSString *identifier in @[@"radio:track:32", @"radio:track:33"]) {
        Outcome *none = [Outcome new];
        runResolve(service, @[ref(tidal::ts_kind_mix, identifier)], none);
        CHECK(waitUntil(5, ^BOOL { return none.calls > 0; }), "no radio: answered");
        CHECK_EQ(none.error.code, JLTidalErrorNoRadio, "no radio: 207 (%ld)", (long)none.error.code);
        CHECK_STREQ(none.error.localizedDescription, @"No radio for this track", "no radio: message");
    }

    const NSUInteger before = [StubURLProtocol requests].count;
    for (NSString *identifier in @[@"m", @"31", @"radio:track:", @"radio:track:3x", @"radio:artist:31"]) {
        Outcome *bad = [Outcome new];
        runResolve(service, @[ref(tidal::ts_kind_mix, identifier)], bad);
        CHECK(waitUntil(2, ^BOOL { return bad.calls > 0; }), "other mix: answered");
        CHECK_EQ(bad.error.code, JLTidalErrorUnsupportedURLType, "other mix: refused '%s'", identifier.UTF8String);
    }
    CHECK_EQ([StubURLProtocol requests].count, before, "other mix: no request");

    // In flight.
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; }];
    Outcome *c = [Outcome new];
    JLTidalOperationHandle *op = runResolve(service, @[ref(tidal::ts_kind_mix, @"radio:track:31")], c);
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 1; }), "radio cancel: request sent");
    [op cancel];
    CHECK(waitUntil(1, ^BOOL { return c.calls > 0; }), "radio cancel: answered at once");
    CHECK_EQ(c.error.code, JLTidalErrorCancelled, "radio cancel: 901");
    CHECK(waitUntil(2, ^BOOL { return [StubURLProtocol stoppedCount] == 1; }), "radio cancel: request aborted");
    CHECK(slotsBack(), "radio: slots back");
}

// The album and artist of a track: its record first, then as the plain id.
static void testResolveOfTrack(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return resolveResponder(r, i); }];
    SeedLog *seeds = [SeedLog new];
    JLTidalResolveService *service = makeResolve(makeStubbedAPI(), seeds);
    Outcome *album = [Outcome new];
    runResolve(service, @[ref(tidal::ts_kind_album, @"of-track:31")], album);
    CHECK(waitUntil(5, ^BOOL { return album.calls > 0; }), "album of a track: answered");
    JLTidalResolveResult *a = album.value;
    CHECK(album.error == nil && a.locations.count == 103, "album of a track: the whole album (%lu)",
          (unsigned long)a.locations.count);
    CHECK_STREQ([StubURLProtocol requests].firstObject.path, @"/v1/tracks/31", "album of a track: the track first");
    CHECK_EQ([StubURLProtocol requests].count, 3u, "album of a track: the track and two pages");
    CHECK_EQ(seeds.trackIDs.count, 103u, "album of a track: seeded");

    Outcome *artist = [Outcome new];
    runResolve(service, @[ref(tidal::ts_kind_artist, @"of-track:31")], artist);
    CHECK(waitUntil(5, ^BOOL { return artist.calls > 0; }), "artist of a track: answered");
    JLTidalResolveResult *t = artist.value;
    CHECK(artist.error == nil && t.locations.count == 2, "artist of a track: the top tracks");
    CHECK_STREQ(t.locations.firstObject, @"tidal://track/900", "artist of a track: in order");

    struct Row { NSString *identifier; NSInteger code; NSUInteger requests; };
    const Row rows[] = {
        {@"of-track:404", JLTidalErrorTrackNotFound, 1},
        {@"of-track:34", JLTidalErrorInvalidResponse, 1},  // a track that names neither
        {@"of-track:3x", JLTidalErrorInvalidURL, 0},
        {@"of-track:", JLTidalErrorInvalidURL, 0},
    };
    for (const Row &row : rows) {
        const NSUInteger before = [StubURLProtocol requests].count;
        Outcome *bad = [Outcome new];
        runResolve(service, @[ref(tidal::ts_kind_artist, row.identifier)], bad);
        CHECK(waitUntil(5, ^BOOL { return bad.calls > 0; }), "%s: answered", row.identifier.UTF8String);
        CHECK_EQ(bad.error.code, row.code, "%s: error %ld", row.identifier.UTF8String, (long)bad.error.code);
        CHECK_EQ([StubURLProtocol requests].count - before, row.requests, "%s: requests", row.identifier.UTF8String);
    }

    // Cancelled during the lookup, then during what follows it.
    for (NSUInteger hangAt = 0; hangAt < 2; ++hangAt) {
        [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
            return i == (NSInteger)hangAt ? [StubReply hang] : resolveResponder(r, i);
        }];
        Outcome *c = [Outcome new];
        JLTidalOperationHandle *op = runResolve(service, @[ref(tidal::ts_kind_album, @"of-track:31")], c);
        CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == hangAt + 1; }),
              "of-track cancel %lu: request sent", (unsigned long)hangAt);
        [op cancel];
        CHECK(waitUntil(1, ^BOOL { return c.calls > 0; }), "of-track cancel: answered at once");
        CHECK_EQ(c.error.code, JLTidalErrorCancelled, "of-track cancel: 901");
        CHECK(waitUntil(2, ^BOOL { return [StubURLProtocol stoppedCount] == 1; }), "of-track cancel: aborted");
        spin(0.2);
        CHECK(c.calls == 1 && [StubURLProtocol requests].count == hangAt + 1, "of-track cancel: nothing more");
    }
    CHECK(slotsBack(), "of-track: slots back");
}

static void testResolveCancel(void) {
    // Album page 1 answers, page 2 hangs.
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        if ([r.URL.path isEqualToString:@"/v1/albums/77/tracks"] && [queryValue(r.URL, @"offset") integerValue] > 0) {
            return [StubReply hang];
        }
        return resolveResponder(r, i);
    }];
    JLTidalResolveService *service = makeResolve(makeStubbedAPI(), [SeedLog new]);
    Outcome *o = [Outcome new];
    JLTidalOperationHandle *op = runResolve(service, @[ref(tidal::ts_kind_album, @"77"),
                                                       ref(tidal::ts_kind_artist, @"9")], o);
    CHECK(waitUntil(5, ^BOOL {
        for (NSURL *url in [StubURLProtocol requests]) {
            if ([queryValue(url, @"offset") isEqualToString:@"100"]) return YES;
        }
        return NO;
    }), "cancel: album page 2 requested");
    NSUInteger sent = [StubURLProtocol requests].count;
    [op cancel];
    CHECK(waitUntil(1, ^BOOL { return o.calls > 0; }), "cancel: answered at once");
    CHECK_EQ(o.error.code, JLTidalErrorCancelled, "cancel: 901");
    CHECK(o.value == nil, "cancel: no result");
    CHECK(waitUntil(2, ^BOOL { return [StubURLProtocol stoppedCount] == 1; }), "cancel: the page in flight aborted");
    spin(0.3);
    CHECK_EQ(o.calls, 1, "cancel: one answer");
    CHECK_EQ([StubURLProtocol requests].count, sent, "cancel: no further page");
    CHECK(slotsBack(), "cancel: slots back");
}

#pragma mark - Album artists

static NSUInteger requestsFor(NSString *path) {
    NSUInteger count = 0;
    for (NSURL *url in [StubURLProtocol requests]) count += [url.path isEqualToString:path];
    return count;
}

static void testAlbumsNoted(void) {
    NSDictionary *album = @{@"id": @10, @"title": @"A", @"artist": @{@"id": @1, @"name": @"Noted"}};
    NSDictionary *bare = @{@"id": @11, @"title": @"B"};
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        if ([r.URL.path hasSuffix:@"/favorites/albums"]) {
            return [StubReply status:200 json:@{@"items": @[@{@"item": album}]}];
        }
        if ([r.URL.path hasSuffix:@"/albums"]) return [StubReply status:200 json:@{@"items": @[album]}];
        return [StubReply status:200 json:@{@"albums": searchBlock(@[album, bare], 2)}];
    }];
    // The search source's client passes them on to its owner's noter.
    JLTidalAPI *api = makeStubbedAPI();
    JLTidalAlbumArtistStore *artists = makeArtists(api);
    SearchOutcome *o = [SearchOutcome new];
    runSearch(makeSearch([api sourceClient], [SeedLog new]), @"q", JLTidalSearchKindAlbums, 1, o);
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "noted, search: answered");
    CHECK_STREQ([artists cachedArtistForAlbumID:@"10"], @"Noted", "noted, search: the album's artist");
    CHECK(![artists hasAnswerForAlbumID:@"11"], "noted, search: an album without one is not remembered");
    CHECK_EQ([StubURLProtocol requests].count, 1u, "noted, search: no request of its own");

    JLTidalAPI *other = makeStubbedAPI();
    JLTidalAlbumArtistStore *fromArtist = makeArtists(other);
    Outcome *a = [Outcome new];
    [other getArtistAlbumsForArtistID:@"9" limit:50 completion:^(NSArray *albums, NSError *error) {
        [a record:albums error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { return a.calls > 0; }), "noted, artist's albums: answered");
    CHECK_STREQ([fromArtist cachedArtistForAlbumID:@"10"], @"Noted", "noted, artist's albums");

    JLTidalAPI *third = makeStubbedAPI();
    JLTidalAlbumArtistStore *fromFavourites = makeArtists(third);
    Outcome *f = [Outcome new];
    [third getFavoriteAlbumsWithLimit:50 offset:0 completion:^(NSArray *albums, NSError *error) {
        [f record:albums error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { return f.calls > 0; }), "noted, favourites: answered");
    CHECK_STREQ([fromFavourites cachedArtistForAlbumID:@"10"], @"Noted", "noted, favourites");
    CHECK(slotsBack(), "noted: slots back");
}

static void testResolveAlbumArtist(void) {
    StubReply *(^record)(void) = ^{
        return [StubReply status:200 json:@{@"id": @77, @"artist": @{@"id": @1, @"name": @"Various Artists"}}];
    };
    // Unknown: the record next to the tracks. Then known: the tracks alone.
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [r.URL.path isEqualToString:@"/v1/albums/77"] ? record() : resolveResponder(r, i);
    }];
    JLTidalAPI *api = makeStubbedAPI();
    JLTidalAlbumArtistStore *artists = makeArtists(api);
    JLTidalResolveService *service = makeResolve([api sourceClient], [SeedLog new], artists);
    for (NSString *identifier in @[@"77", @"of-track:31"]) {
        Outcome *o = [Outcome new];
        runResolve(service, @[ref(tidal::ts_kind_album, identifier)], o);
        CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "album artist: answered");
        CHECK(o.error == nil && ((JLTidalResolveResult *)o.value).locations.count == 103, "album artist: the tracks");
        CHECK_STREQ([artists cachedArtistForAlbumID:@"77"], @"Various Artists", "album artist: known at delivery");
        CHECK_EQ(requestsFor(@"/v1/albums/77"), 1u, "album artist: asked once, not again when known");
    }

    // An of-track ref whose album isn't known yet.
    JLTidalAlbumArtistStore *fresh = makeArtists(api);
    Outcome *of = [Outcome new];
    runResolve(makeResolve([api sourceClient], [SeedLog new], fresh), @[ref(tidal::ts_kind_album, @"of-track:31")], of);
    CHECK(waitUntil(5, ^BOOL { return of.calls > 0; }), "album artist of a track's album: answered");
    CHECK_STREQ([fresh cachedArtistForAlbumID:@"77"], @"Various Artists", "album artist of a track's album: known");

    // The tracks wait for the record.
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [r.URL.path isEqualToString:@"/v1/albums/77"] ? [StubReply hang] : resolveResponder(r, i);
    }];
    JLTidalAlbumArtistStore *late = makeArtists(api);
    JLTidalResolveService *waiting = makeResolve([api sourceClient], [SeedLog new], late);
    Outcome *w = [Outcome new];
    runResolve(waiting, @[ref(tidal::ts_kind_album, @"77")], w);
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 3; }), "record late: all requested");
    spin(0.2);
    CHECK_EQ(w.calls, 0, "record late: not delivered yet");
    [StubURLProtocol releaseHungWithStatus:200 json:@{@"id": @77, @"artist": @{@"name": @"Late"}}];
    CHECK(waitUntil(5, ^BOOL { return w.calls > 0; }), "record late: answered");
    CHECK_STREQ([late cachedArtistForAlbumID:@"77"], @"Late", "record late: known at delivery");

    // The record never answers: the tracks come without it, and it is let go.
    const NSInteger stopped = [StubURLProtocol stoppedCount];
    JLTidalAlbumArtistStore *never = makeArtists(api);
    Outcome *n = [Outcome new];
    runResolve(makeResolve([api sourceClient], [SeedLog new], never), @[ref(tidal::ts_kind_album, @"77")], n);
    CHECK(waitUntil(5, ^BOOL { return n.calls > 0; }), "record never: tracks after the wait");
    JLTidalResolveResult *without = n.value;
    CHECK(n.error == nil && without.locations.count > 0 && without.failedRefCount == 0, "record never: delivered as usual");
    CHECK(waitUntil(2, ^BOOL { return [StubURLProtocol stoppedCount] == stopped + 1; }), "record never: aborted");

    // Cancelled with only the record in flight.
    JLTidalResolveService *dropped = makeResolve([api sourceClient], [SeedLog new], makeArtists(api));
    Outcome *c = [Outcome new];
    JLTidalOperationHandle *op = runResolve(dropped, @[ref(tidal::ts_kind_album, @"77")], c);
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 9; }), "record cancel: all requested");
    CHECK(waitUntil(2, ^BOOL { return [JLTidalAPI sourceRequestSlotsInUse] == 1; }), "record cancel: tracks are in");
    [op cancel];
    CHECK(waitUntil(1, ^BOOL { return c.calls > 0; }), "record cancel: answered at once");
    CHECK_EQ(c.error.code, JLTidalErrorCancelled, "record cancel: 901");
    CHECK(waitUntil(2, ^BOOL { return [StubURLProtocol stoppedCount] == stopped + 2; }), "record cancel: aborted");
    spin(0.2);
    CHECK_EQ(c.calls, 1, "record cancel: one answer");

    // Failing, and naming no artist: as if nobody had asked.
    for (int fails = 0; fails < 2; ++fails) {
        [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
            if (![r.URL.path isEqualToString:@"/v1/albums/77"]) return resolveResponder(r, i);
            return fails ? [StubReply status:404 json:nil] : [StubReply status:200 json:@{@"id": @77}];
        }];
        JLTidalAlbumArtistStore *none = makeArtists(api);
        Outcome *o = [Outcome new];
        runResolve(makeResolve([api sourceClient], [SeedLog new], none), @[ref(tidal::ts_kind_album, @"77")], o);
        CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "no record %d: answered", fails);
        JLTidalResolveResult *result = o.value;
        CHECK(o.error == nil && result.locations.count == 103, "no record %d: the tracks all the same", fails);
        CHECK(result.failedRefCount == 0 && result.message == nil, "no record %d: nothing said", fails);
        CHECK([none cachedArtistForAlbumID:@"77"] == nil, "no record %d: no artist", fails);
    }
    CHECK(slotsBack(), "album artist: slots back");
}

// Only an album ref asks for a record.
static void testNoAlbumRequests(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return resolveResponder(r, i); }];
    JLTidalAPI *api = makeStubbedAPI();
    JLTidalResolveService *service = makeResolve([api sourceClient], [SeedLog new], makeArtists(api));
    Outcome *o = [Outcome new];
    runResolve(service, @[ref(tidal::ts_kind_mix, @"radio:track:31"), ref(tidal::ts_kind_artist, @"9"),
                          ref(tidal::ts_kind_playlist, @"pl-1"), ref(tidal::ts_kind_query, @"q"),
                          ref(tidal::ts_kind_track, @"1")], o);
    CHECK(waitUntil(10, ^BOOL { return o.calls > 0; }), "no album requests: answered");
    CHECK(o.error == nil && ((JLTidalResolveResult *)o.value).failedRefCount == 0, "no album requests: resolved");
    for (NSURL *url in [StubURLProtocol requests]) {
        CHECK(![url.path hasPrefix:@"/v1/albums"], "no album requests: %s", url.path.UTF8String);
    }
    CHECK(slotsBack(), "no album requests: slots back");
}

#pragma mark - Quit

// Last: the flag is process-wide and stays set.
static void testNothingDeliveredWhileQuitting(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return resolveResponder(r, i); }];
    JLTidalAPI *api = makeStubbedAPI();
    JLTidalSearchService *search = makeSearch(api, [SeedLog new]);
    JLTidalResolveService *resolve = makeResolve(api, [SeedLog new]);
    SearchOutcome *s = [SearchOutcome new];
    Outcome *r = [Outcome new];
    tidal::setQuitting();
    runSearch(search, @"q", JLTidalSearchKindTracks, 1, s);
    runResolve(resolve, @[ref(tidal::ts_kind_artist, @"9")], r);
    JLTidalOperationHandle *cancelled = runSearch(search, @"q", JLTidalSearchKindTracks, 2, [SearchOutcome new]);
    [cancelled cancel];
    spin(0.5);
    CHECK_EQ(s.calls, 0, "quitting: no search answer");
    CHECK_EQ(r.calls, 0, "quitting: no resolve answer");
    CHECK(slotsBack(), "quitting: slots back");
}

int main(void) {
    @autoreleasepool {
        testSignedOutAndEmpty();
        testOneKind();
        testErrorPassesThrough();
        testSeveralKinds();
        testSearchCancel();
        testResolveInOrder();
        testResolveFailures();
        testResolveQuery();
        testResolveRadio();
        testResolveOfTrack();
        testResolveCancel();
        testAlbumsNoted();
        testResolveAlbumArtist();
        testNoAlbumRequests();
        testNothingDeliveredWhileQuitting();
        CHECK_EQ([JLTidalAPI requestSlotsInUse], 0, "no slot left taken at the end");
        CHECK_EQ([JLTidalAPI sourceRequestSlotsInUse], 0, "no source slot left taken at the end");
    }
    return testHarnessFinish("SearchService");
}
