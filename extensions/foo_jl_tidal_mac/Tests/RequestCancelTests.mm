//
//  RequestCancelTests.mm
//  foo_jl_tidal_mac
//
//  The real request pipeline (TidalAPI.mm) against an NSURLProtocol stub:
//  cancel while queued, in flight, in the retry wait and during a 401 token
//  refresh; a quit-time session cancel is never retried; paged fetches stop
//  on cancel. After every case all request slots must be back (a leaked slot
//  deadlocks the client after four), and every completion must have run
//  exactly once.
//

#import <Foundation/Foundation.h>
#import "../src/Core/TidalErrors.h"
#import "../src/Core/TidalModels.h"
#import "StubURLProtocol.h"
#include "TestHarness.h"

static NSURL *apiURL(NSString *path) {
    return [NSURL URLWithString:[@"https://api.tidal.com" stringByAppendingString:path]];
}

static NSInteger requestsTo(NSString *path) {
    NSInteger n = 0;
    for (NSURL *url in [StubURLProtocol requests]) {
        if ([url.path isEqualToString:path]) ++n;
    }
    return n;
}

static BOOL slotsBack(void) {
    return waitUntil(2.0, ^BOOL { return [JLTidalAPI requestSlotsInUse] == 0; });
}

static void testPlainRequest(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:@{@"ok": @1}];
    }];
    JLTidalAPI *api = makeStubbedAPI();
    Outcome *o = [Outcome new];
    JLTidalRequestHandle *h = [api requestWithURL:apiURL(@"/v1/plain") method:@"GET" body:nil
                                       completion:^(NSDictionary *json, NSError *error) {
        [o record:json error:error];
    }];
    CHECK(h != nil, "plain: a handle comes back");
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "plain: completes");
    CHECK(o.error == nil && [o.value[@"ok"] isEqual:@1], "plain: data delivered");
    CHECK_EQ(h.state, JLTidalRequestStateDone, "plain: handle done");
    [h cancel];
    spin(0.05);
    CHECK_EQ(o.calls, 1, "plain: cancel after the ending changes nothing");
    CHECK(!h.isCancelled, "plain: late cancel is a no-op");
    CHECK(slotsBack(), "plain: slots back (%ld)", (long)[JLTidalAPI requestSlotsInUse]);
    NSURL *seen = [StubURLProtocol requests].firstObject;
    CHECK([seen.query isEqualToString:@"countryCode=US"], "plain: countryCode injected (%s)",
          seen.query.UTF8String ?: "nil");
}

static void testCancelInFlight(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; }];
    JLTidalAPI *api = makeStubbedAPI();
    Outcome *o = [Outcome new];
    JLTidalRequestHandle *h = [api requestWithURL:apiURL(@"/v1/hang") method:@"GET" body:nil
                                       completion:^(NSDictionary *json, NSError *error) {
        [o record:json error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 1; }), "in flight: request sent");
    CHECK_EQ(h.state, JLTidalRequestStateRunning, "in flight: running at cancel time");
    [h cancel];
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "in flight: completes after cancel");
    CHECK_EQ(o.error.code, JLTidalErrorCancelled, "in flight: 901 (%ld)", (long)o.error.code);
    CHECK([o.error.domain isEqualToString:JLTidalErrorDomain], "in flight: TIDAL error domain");
    CHECK(waitUntil(2, ^BOOL { return [StubURLProtocol stoppedCount] == 1; }), "in flight: the stub saw the abort");
    spin(0.1);
    CHECK_EQ(o.calls, 1, "in flight: exactly one completion");
    CHECK_EQ([StubURLProtocol requests].count, 1u, "in flight: no retry after the cancel");
    CHECK(slotsBack(), "in flight: slots back (%ld)", (long)[JLTidalAPI requestSlotsInUse]);
}

// Four requests take every slot; the fifth and sixth wait. Cancelling those
// two while they wait: they never reach the stub, and they report 901 once a
// slot frees up, giving it straight back.
static void testCancelWhileQueued(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; }];
    JLTidalAPI *api = makeStubbedAPI();
    NSMutableArray<Outcome *> *outcomes = [NSMutableArray array];
    NSMutableArray<JLTidalRequestHandle *> *handles = [NSMutableArray array];
    for (int i = 0; i < 6; ++i) {
        Outcome *o = [Outcome new];
        [outcomes addObject:o];
        NSString *path = [NSString stringWithFormat:@"/v1/q%d", i];
        [handles addObject:[api requestWithURL:apiURL(path) method:@"GET" body:nil
                                    completion:^(NSDictionary *json, NSError *error) {
            [o record:json error:error];
        }]];
        if (i == 3) {
            // The first four hold the slots before the last two are issued.
            waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 4; });
        }
    }
    spin(0.2);
    CHECK_EQ([StubURLProtocol requests].count, 4u, "queued: only four sent (%lu)",
             (unsigned long)[StubURLProtocol requests].count);
    CHECK_EQ([JLTidalAPI requestSlotsInUse], 4, "queued: four slots taken");
    for (int i = 4; i < 6; ++i) {
        CHECK_EQ(handles[i].state, JLTidalRequestStateQueued, "queued: request %d queued at cancel time", i);
        [handles[i] cancel];
    }
    spin(0.1);
    CHECK(outcomes[4].calls == 0 && outcomes[5].calls == 0,
          "queued: a cancelled waiter completes only once it gets a slot");

    [StubURLProtocol releaseHungWithStatus:200 json:@{@"ok": @1}];
    BOOL allDone = waitUntil(5, ^BOOL {
        for (Outcome *o in outcomes) if (o.calls == 0) return NO;
        return YES;
    });
    CHECK(allDone, "queued: all six complete");
    for (int i = 0; i < 4; ++i) {
        CHECK(outcomes[i].error == nil && [outcomes[i].value[@"ok"] isEqual:@1], "queued: request %d got its data", i);
    }
    for (int i = 4; i < 6; ++i) {
        CHECK_EQ(outcomes[i].error.code, JLTidalErrorCancelled, "queued: request %d reports 901", i);
        CHECK_EQ(requestsTo([NSString stringWithFormat:@"/v1/q%d", i]), 0, "queued: request %d never sent", i);
    }
    spin(0.1);
    for (Outcome *o in outcomes) CHECK_EQ(o.calls, 1, "queued: one completion each");
    CHECK(slotsBack(), "queued: slots back (%ld)", (long)[JLTidalAPI requestSlotsInUse]);
}

// A GET answered 503 is retried after 500 ms. Cancelling in that wait: the
// retry is never sent.
static void testCancelInRetryWait(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:503 json:@{@"status": @503}];
    }];
    JLTidalAPI *api = makeStubbedAPI();
    Outcome *o = [Outcome new];
    JLTidalRequestHandle *h = [api requestWithURL:apiURL(@"/v1/flaky") method:@"GET" body:nil
                                       completion:^(NSDictionary *json, NSError *error) {
        [o record:json error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 1; }), "retry wait: first attempt sent");
    spin(0.15);  // the 503 has been read; the retry is due at 0.5 s
    CHECK_EQ(o.calls, 0, "retry wait: still waiting to retry");
    [h cancel];
    CHECK(waitUntil(0.25, ^BOOL { return o.calls > 0 && [JLTidalAPI requestSlotsInUse] == 0; }),
          "retry wait: ends and gives its slot back before the retry was due");
    CHECK_EQ(o.error.code, JLTidalErrorCancelled, "retry wait: 901 (%ld)", (long)o.error.code);
    spin(0.7);
    CHECK_EQ([StubURLProtocol requests].count, 1u, "retry wait: the retry was never sent (%lu)",
             (unsigned long)[StubURLProtocol requests].count);
    CHECK_EQ(o.calls, 1, "retry wait: one completion");
    CHECK(slotsBack(), "retry wait: slots back (%ld)", (long)[JLTidalAPI requestSlotsInUse]);
}

// The uncancelled ladder still works: three attempts, then the server error.
static void testRetryLadderUncancelled(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:503 json:nil];
    }];
    JLTidalAPI *api = makeStubbedAPI();
    Outcome *o = [Outcome new];
    [api requestWithURL:apiURL(@"/v1/down") method:@"GET" body:nil completion:^(NSDictionary *json, NSError *error) {
        [o record:json error:error];
    }];
    CHECK(waitUntil(6, ^BOOL { return o.calls > 0; }), "ladder: completes");
    CHECK_EQ(o.error.code, JLTidalErrorServerError, "ladder: server error (%ld)", (long)o.error.code);
    CHECK_EQ([StubURLProtocol requests].count, 3u, "ladder: three attempts");
    CHECK(slotsBack(), "ladder: slots back");
}

// A 401 starts a forced token refresh. Cancelling while the refresh runs: the
// request is not replayed, even though the refresh then succeeds.
static void testCancelDuringRefresh(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:401 json:@{@"status": @401}];
    }];
    JLTidalAPI *api = makeStubbedAPI();
    __block void (^pendingRefresh)(BOOL) = nil;
    __block BOOL forced = NO;
    NSObject *lock = [NSObject new];
    api.tokenRefreshHandler = ^(BOOL force, void (^completion)(BOOL)) {
        @synchronized (lock) {
            forced = force;
            pendingRefresh = [completion copy];
        }
    };
    Outcome *o = [Outcome new];
    JLTidalRequestHandle *h = [api requestWithURL:apiURL(@"/v1/auth") method:@"GET" body:nil
                                       completion:^(NSDictionary *json, NSError *error) {
        [o record:json error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { @synchronized (lock) { return pendingRefresh != nil; } }), "refresh: started");
    CHECK(forced, "refresh: forced by the 401");
    [h cancel];
    void (^refresh)(BOOL);
    @synchronized (lock) { refresh = pendingRefresh; }
    refresh(YES);
    CHECK(waitUntil(3, ^BOOL { return o.calls > 0; }), "refresh: completes");
    CHECK_EQ(o.error.code, JLTidalErrorCancelled, "refresh: 901 (%ld)", (long)o.error.code);
    spin(0.2);
    CHECK_EQ([StubURLProtocol requests].count, 1u, "refresh: no replay after the cancel");
    CHECK_EQ(o.calls, 1, "refresh: one completion");
    CHECK(slotsBack(), "refresh: slots back (%ld)", (long)[JLTidalAPI requestSlotsInUse]);
}

// Uncancelled, the 401 refresh replays the request once.
static void testRefreshReplayUncancelled(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return i == 0 ? [StubReply status:401 json:nil] : [StubReply status:200 json:@{@"ok": @2}];
    }];
    JLTidalAPI *api = makeStubbedAPI();
    api.tokenRefreshHandler = ^(BOOL force, void (^completion)(BOOL)) { completion(YES); };
    Outcome *o = [Outcome new];
    [api requestWithURL:apiURL(@"/v1/auth") method:@"GET" body:nil completion:^(NSDictionary *json, NSError *error) {
        [o record:json error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "replay: completes");
    CHECK(o.error == nil && [o.value[@"ok"] isEqual:@2], "replay: data from the replay");
    CHECK_EQ([StubURLProtocol requests].count, 2u, "replay: sent twice");
    CHECK(slotsBack(), "replay: slots back");
}

// on_quit's invalidateAndCancel cancels tasks the request never cancelled.
// That is final: reported as a network failure, never retried.
static void testQuitCancelNotRetried(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; }];
    JLTidalAPI *api = makeStubbedAPI();
    Outcome *o = [Outcome new];
    JLTidalRequestHandle *h = [api requestWithURL:apiURL(@"/v1/quit") method:@"GET" body:nil
                                       completion:^(NSDictionary *json, NSError *error) {
        [o record:json error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 1; }), "quit: request sent");
    [api cancelAllRequests];
    CHECK(waitUntil(3, ^BOOL { return o.calls > 0; }), "quit: completes");
    CHECK_EQ(o.error.code, JLTidalErrorNetworkFailure, "quit: network failure (%ld)", (long)o.error.code);
    CHECK(!h.isCancelled, "quit: the handle itself was not cancelled");
    spin(1.2);
    CHECK_EQ([StubURLProtocol requests].count, 1u, "quit: never retried");
    CHECK_EQ(o.calls, 1, "quit: one completion");
    CHECK(slotsBack(), "quit: slots back");
}

// Paged album fetch: page 1 full, page 2 hangs. Cancelling the operation
// aborts page 2 and starts no page 3.
static void testPagedFetchCancel(void) {
    NSMutableArray *page = [NSMutableArray array];
    for (int i = 0; i < 100; ++i) [page addObject:@{@"id": @(1000 + i), @"title": @"t"}];
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return i == 0 ? [StubReply status:200 json:@{@"items": page}] : [StubReply hang];
    }];
    JLTidalAPI *api = makeStubbedAPI();
    Outcome *o = [Outcome new];
    JLTidalOperationHandle *op = [api getAlbumTracksForAlbumID:@"77" completion:^(NSArray *tracks, NSError *error) {
        [o record:tracks error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 2; }), "paged: second page requested");
    [op cancel];
    CHECK(waitUntil(3, ^BOOL { return o.calls > 0; }), "paged: completes");
    CHECK_EQ(o.error.code, JLTidalErrorCancelled, "paged: 901 (%ld)", (long)o.error.code);
    CHECK(o.value == nil, "paged: no partial list");
    spin(0.2);
    CHECK_EQ([StubURLProtocol requests].count, 2u, "paged: no third page");
    CHECK(waitUntil(2, ^BOOL { return [StubURLProtocol stoppedCount] == 1; }), "paged: page in flight aborted");
    CHECK_EQ(o.calls, 1, "paged: one completion");
    CHECK(slotsBack(), "paged: slots back");

    // Uncancelled: 100 + 3 tracks over two pages, offsets 0 and 100.
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        if (i == 0) return [StubReply status:200 json:@{@"items": page}];
        return [StubReply status:200 json:@{@"items": @[@{@"id": @1}, @{@"id": @2}, @{@"id": @3}]}];
    }];
    Outcome *full = [Outcome new];
    [api getAlbumTracksForAlbumID:@"77" completion:^(NSArray *tracks, NSError *error) {
        [full record:tracks error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { return full.calls > 0; }), "paged full: completes");
    CHECK(full.error == nil && [full.value count] == 103, "paged full: 103 tracks (%lu)",
          (unsigned long)[full.value count]);
    NSArray<NSURL *> *seen = [StubURLProtocol requests];
    CHECK(seen.count == 2 && [seen[1].query containsString:@"offset=100"], "paged full: second page at 100");
    CHECK(slotsBack(), "paged full: slots back");
}

static void testSearchURLs(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:@{@"tracks": @{@"items": @[@{@"id": @5}], @"totalNumberOfItems": @9}}];
    }];
    JLTidalAPI *api = makeStubbedAPI();
    Outcome *o = [Outcome new];
    [api searchTracksWithQuery:@"a b&c" limit:50 offset:0 completion:^(NSArray *tracks, NSError *error) {
        [o record:tracks error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "search: completes");
    CHECK_EQ([o.value count], 1u, "search: one track");
    NSString *url = [StubURLProtocol requests].firstObject.absoluteString;
    CHECK_STREQ(url, @"https://api.tidal.com/v1/search?query=a%20b%26c&types=TRACKS&limit=50&offset=0&countryCode=US",
                "search: one-kind URL unchanged (%s)", url.UTF8String);

    Outcome *m = [Outcome new];
    [api searchWithQuery:@"q" kinds:JLTidalSearchKindsAll limit:10 offset:20
              completion:^(JLTidalSearchResults *results, NSError *error) {
        [m record:results error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { return m.calls > 0; }), "multi: completes");
    NSString *multi = [StubURLProtocol requests].lastObject.absoluteString;
    CHECK_STREQ(multi,
                @"https://api.tidal.com/v1/search?query=q&types=TRACKS,ALBUMS,ARTISTS,PLAYLISTS&limit=10&offset=20&countryCode=US",
                "multi: one request for all kinds (%s)", multi.UTF8String);
    JLTidalSearchResults *r = m.value;
    CHECK_EQ(r.presentKinds, JLTidalSearchKindTracks, "multi: only the tracks block came back");

    __block BOOL sync = NO;
    JLTidalRequestHandle *none = [api searchTracksWithQuery:@"" limit:50 offset:0 completion:^(NSArray *t, NSError *e) {
        sync = (t.count == 0 && e == nil);
    }];
    CHECK(none == nil && sync, "search: empty query answers at once with no request");
    CHECK(slotsBack(), "search: slots back");
}

int main(void) {
    @autoreleasepool {
        testPlainRequest();
        testCancelInFlight();
        testCancelWhileQueued();
        testCancelInRetryWait();
        testRetryLadderUncancelled();
        testCancelDuringRefresh();
        testRefreshReplayUncancelled();
        testQuitCancelNotRetried();
        testPagedFetchCancel();
        testSearchURLs();
        CHECK_EQ([JLTidalAPI requestSlotsInUse], 0, "no slot left taken at the end");
    }
    return testHarnessFinish("RequestCancel");
}
