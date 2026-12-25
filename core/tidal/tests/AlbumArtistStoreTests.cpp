//
//  AlbumArtistStoreTests.mm
//  foo_jl_tidal_mac
//
//  JLTidalAlbumArtistStore over the real API client and an NSURLProtocol
//  stub: one request per album and one at a time, answers remembered, a
//  failure not, and nothing asked while quitting.
//

#import <Foundation/Foundation.h>
#import "../src/Services/TidalAlbumArtistStore.h"
#import "../src/Core/TidalModels.h"
#include "../src/Core/TidalNamespace.h"
#include "tidal/TidalQuit.h"
#import "StubURLProtocol.h"
#include "TestHarness.h"

static JLTidalAlbumArtistStore *makeStore(void) {
    return [[JLTidalAlbumArtistStore alloc] initWithAPI:makeStubbedAPI()];
}

static void lookUp(JLTidalAlbumArtistStore *store, NSString *albumID, Outcome *o) {
    [store lookUpArtistForAlbumID:albumID completion:^(NSString *artist) { [o record:artist error:nil]; }];
}

static BOOL answered(Outcome *o) {
    return waitUntil(5, ^BOOL { return o.calls > 0; });
}

// "R<id>" is the artist of album <id>.
static StubReply *albumReply(NSURLRequest *r) {
    NSString *albumID = r.URL.lastPathComponent;
    if ([albumID isEqualToString:@"404"]) return [StubReply status:404 json:nil];
    if ([albumID isEqualToString:@"403"]) return [StubReply status:403 json:nil];
    if ([albumID isEqualToString:@"50"]) return [StubReply status:200 json:@{@"id": @50, @"title": @"No artist"}];
    return [StubReply status:200 json:@{@"id": albumID, @"title": @"A",
                                        @"artist": @{@"id": @1, @"name": [@"R" stringByAppendingString:albumID]}}];
}

static void testOnePerAlbum(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; }];
    JLTidalAlbumArtistStore *store = makeStore();
    CHECK([store cachedArtistForAlbumID:@"77"] == nil && [store cachedArtistForAlbumID:nil] == nil,
          "nothing known at first");
    NSMutableArray<Outcome *> *tracks = [NSMutableArray array];
    for (int i = 0; i < 12; ++i) {
        [tracks addObject:[Outcome new]];
        lookUp(store, @"77", tracks.lastObject);
    }
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 1; }), "one album: asked");
    CHECK_STREQ([StubURLProtocol requests].firstObject.path, @"/v1/albums/77", "one album: its record");
    spin(0.1);
    [StubURLProtocol releaseHungWithStatus:200 json:@{@"id": @77, @"title": @"A",
                                                      @"artist": @{@"id": @5, @"name": @"Various Artists"}}];
    for (Outcome *o in tracks) {
        CHECK(answered(o), "one album: every track answered");
        CHECK_STREQ((NSString *)o.value, @"Various Artists", "one album: the album's artist");
    }
    CHECK_EQ([StubURLProtocol requests].count, 1u, "one album: one request for 12 tracks");
    CHECK_STREQ([store cachedArtistForAlbumID:@"77"], @"Various Artists", "one album: known now");

    Outcome *again = [Outcome new];
    lookUp(store, @"77", again);
    CHECK_EQ(again.calls, 1, "known: answered inside the call");
    CHECK_EQ([StubURLProtocol requests].count, 1u, "known: no request");
}

static void testOneAtATime(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return i == 0 ? [StubReply hang] : albumReply(r);
    }];
    JLTidalAlbumArtistStore *store = makeStore();
    NSMutableArray<Outcome *> *albums = [NSMutableArray array];
    for (int i = 0; i < 100; ++i) {
        [albums addObject:[Outcome new]];
        lookUp(store, [NSString stringWithFormat:@"%d", 1000 + i], albums.lastObject);
    }
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 1; }), "100 albums: the first asked");
    spin(0.2);
    CHECK_EQ([StubURLProtocol requests].count, 1u, "100 albums: the others wait for it");
    CHECK_EQ([JLTidalAPI requestSlotsInUse], 1, "100 albums: one slot");
    [StubURLProtocol releaseHungWithStatus:200 json:@{@"id": @1000, @"artist": @{@"name": @"R1000"}}];
    for (int i = 0; i < 100; ++i) {
        CHECK(answered(albums[i]), "100 albums: %d answered", i);
        CHECK_STREQ((NSString *)albums[i].value, ([NSString stringWithFormat:@"R%d", 1000 + i]), "100 albums: %d", i);
    }
    CHECK_EQ([StubURLProtocol requests].count, 100u, "100 albums: one request each");
}

static void testNoArtistAndFailures(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return albumReply(r); }];
    JLTidalAlbumArtistStore *store = makeStore();
    // Twice each: a definite "none" is asked for once, a failure again.
    struct Row { NSString *albumID; NSUInteger requests; };
    const Row rows[] = {{@"50", 1}, {@"404", 1}, {@"403", 2}};
    for (const Row &row : rows) {
        const NSUInteger before = [StubURLProtocol requests].count;
        for (int i = 0; i < 2; ++i) {
            Outcome *o = [Outcome new];
            lookUp(store, row.albumID, o);
            CHECK(answered(o) && o.value == nil, "album %s: no artist", row.albumID.UTF8String);
        }
        CHECK([store cachedArtistForAlbumID:row.albumID] == nil, "album %s: none known", row.albumID.UTF8String);
        CHECK_EQ([StubURLProtocol requests].count - before, row.requests, "album %s: requests",
                 row.albumID.UTF8String);
    }

    const NSUInteger before = [StubURLProtocol requests].count;
    Outcome *none = [Outcome new];
    lookUp(store, @"", none);
    CHECK(none.calls == 1 && none.value == nil && [StubURLProtocol requests].count == before, "no album id: nothing");

    Outcome *after = [Outcome new];
    lookUp(store, @"8", after);
    CHECK(answered(after), "after failures: answered");
    CHECK_STREQ((NSString *)after.value, @"R8", "after failures: the next album is asked");
}

static void testNoteAlbums(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return albumReply(r); }];
    JLTidalAlbumArtistStore *store = makeStore();
    JLTidalAlbum *named = [[JLTidalAlbum alloc] initWithDictionary:@{@"id": @5, @"artist": @{@"name": @"N"}}];
    JLTidalAlbum *bare = [[JLTidalAlbum alloc] initWithDictionary:@{@"id": @5}];
    [store noteAlbums:@[bare]];
    CHECK(![store hasAnswerForAlbumID:@"5"], "note: no artist is no answer");
    [store noteAlbums:@[named, bare]];
    CHECK_STREQ([store cachedArtistForAlbumID:@"5"], @"N", "note: kept over an empty one");
    Outcome *o = [Outcome new];
    lookUp(store, @"5", o);
    CHECK(o.calls == 1 && [StubURLProtocol requests].count == 0, "note: a lookup needs no request");
}

// Last: the flag is process-wide and stays set.
static void testQuit(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; }];
    JLTidalAlbumArtistStore *store = makeStore();
    NSArray<Outcome *> *outcomes = @[[Outcome new], [Outcome new], [Outcome new]];
    for (NSUInteger i = 0; i < outcomes.count; ++i) {
        lookUp(store, [NSString stringWithFormat:@"%lu", (unsigned long)i + 1], outcomes[i]);
    }
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 1; }), "quit: the first asked");
    tidal::setQuitting();
    [StubURLProtocol releaseHungWithStatus:200 json:@{@"id": @1, @"artist": @{@"name": @"R1"}}];
    for (Outcome *o in outcomes) CHECK(answered(o), "quit: nobody is left waiting");
    CHECK_EQ([StubURLProtocol requests].count, 1u, "quit: nothing more asked");
}

int main(void) {
    @autoreleasepool {
        testOnePerAlbum();
        testOneAtATime();
        testNoArtistAndFailures();
        testNoteAlbums();
        testQuit();
        CHECK(waitUntil(2, ^BOOL { return [JLTidalAPI requestSlotsInUse] == 0; }), "no slot left taken at the end");
    }
    return testHarnessFinish("AlbumArtistStore");
}
