//
//  RequestCancelTests.mm
//  foo_jl_tidal_mac
//
//  The real request pipeline and transport (TidalAPI.mm) against an NSURLProtocol stub:
//  cancel while queued, in flight, in the retry wait and during a 401 token
//  refresh; a quit-time session cancel is never retried; paged fetches stop
//  on cancel. After every case all request slots must be back (a leaked slot
//  deadlocks the client after four), and every completion must have run
//  exactly once. SimPlaylist's search source has a request gate of its own
//  (-sourceClient): it never takes a shared slot and gets its own back.
//  Also the listings sync relies on: what counts as complete.
//

#import <Foundation/Foundation.h>
#import "../src/Core/TidalErrors.h"
#import "../src/API/TidalHttpClient.h"
#import "../src/Core/TidalModels.h"
#import "StubURLProtocol.h"
#include "TestHarness.h"
#include <atomic>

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

// Both gates: the shared one and the search source's.
static BOOL slotsBack(void) {
    return waitUntil(2.0, ^BOOL {
        return [JLTidalAPI requestSlotsInUse] == 0 && [JLTidalAPI sourceRequestSlotsInUse] == 0;
    });
}

static void testPlainRequest(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:@{@"ok": @1}];
    }];
    JLTidalAPI *api = makeStubbedAPI();
    Outcome *o = [Outcome new];
    JLTidalRequestHandle *h = [api requestWithURL:apiURL(@"/v1/plain") method:@"GET"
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
    JLTidalRequestHandle *h = [api requestWithURL:apiURL(@"/v1/hang") method:@"GET"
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
        [handles addObject:[api requestWithURL:apiURL(path) method:@"GET"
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
    CHECK_EQ([JLTidalAPI sourceRequestSlotsInUse], 0, "queued: no source slot taken");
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
    JLTidalRequestHandle *h = [api requestWithURL:apiURL(@"/v1/flaky") method:@"GET"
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
    [api requestWithURL:apiURL(@"/v1/down") method:@"GET" completion:^(NSDictionary *json, NSError *error) {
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
    JLTidalRequestHandle *h = [api requestWithURL:apiURL(@"/v1/auth") method:@"GET"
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
    [api requestWithURL:apiURL(@"/v1/auth") method:@"GET" completion:^(NSDictionary *json, NSError *error) {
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
    JLTidalRequestHandle *h = [api requestWithURL:apiURL(@"/v1/quit") method:@"GET"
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

    // The session is gone by now; it would raise if asked for another task.
    Outcome *late = [Outcome new];
    [api requestWithURL:apiURL(@"/v1/late") method:@"GET" completion:^(NSDictionary *json, NSError *error) {
        [late record:json error:error];
    }];
    CHECK(waitUntil(3, ^BOOL { return late.calls > 0; }), "after quitting: completes");
    CHECK_EQ(late.error.code, JLTidalErrorNetworkFailure, "after quitting: network failure (%ld)", (long)late.error.code);
    CHECK_EQ([StubURLProtocol requests].count, 1u, "after quitting: not sent");
    CHECK(slotsBack(), "after quitting: slots back");
}

// More queued requests than the process has worker threads, while the first
// four wait for their retry: the retries must still run and every request end.
static void testRetryBehindManyQueued(void) {
    const int count = 300;
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return i < 4 ? [StubReply failWithCode:NSURLErrorNetworkConnectionLost] : [StubReply status:200 json:@{@"ok": @1}];
    }];
    JLTidalAPI *api = makeStubbedAPI();
    Outcome *o = [Outcome new];
    for (int i = 0; i < count; ++i) {
        [api requestWithURL:apiURL(@"/v1/many") method:@"GET" completion:^(NSDictionary *json, NSError *error) {
            [o record:json error:error];
        }];
    }
    CHECK(waitUntil(60, ^BOOL { return o.calls >= count; }), "many queued: all complete (%ld of %d)", (long)o.calls, count);
    CHECK_EQ([StubURLProtocol requests].count, 304u, "many queued: four sent twice");
    CHECK(slotsBack(), "many queued: slots back");
}

// The transport alone.
static void testHttpClient(void) {
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.protocolClasses = @[[StubURLProtocol class]];
    tidal::SessionHttpClient http(config);
    const jl::HttpRequest request{.url = "https://api.tidal.com/v1/x?secret=1", .headers = {{"Accept", "a/b"}}, .body = {}};

    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        CHECK_STREQ([r valueForHTTPHeaderField:@"Accept"], @"a/b", "http: the header is sent");
        StubReply *reply = [StubReply status:418 json:@{@"a": @1}];
        reply.headers = @{@"ETag": @"tag"};
        return reply;
    }];
    const auto answer = http.sendAndWait(request, nullptr);
    CHECK(answer && answer.value().status == 418, "http: any status is an answer");
    CHECK(answer && jl::header(answer.value().headers, "etag") == "tag", "http: its headers");
    CHECK(answer && answer.value().body.size() == 7, "http: its body");

    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply failWithCode:NSURLErrorTimedOut];
    }];
    const auto failed = http.sendAndWait(request, nullptr);
    CHECK(!failed && failed.error().kind == jl::ErrorKind::Timeout && failed.error().code == NSURLErrorTimedOut, "http: a timeout");
    CHECK(!failed && failed.error().message.find("secret") == std::string::npos, "http: no URL in the message");

    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; }];
    const auto aborted = http.sendAndWait(request, [] { return [StubURLProtocol requests].count == 1; });
    CHECK(!aborted && aborted.error().kind == jl::ErrorKind::Cancelled, "http: aborted");

    http.close();
    const auto closed = http.sendAndWait(request, nullptr);
    CHECK(!closed && closed.error().kind == jl::ErrorKind::Cancelled, "http: closed");
    CHECK_EQ([StubURLProtocol requests].count, 1u, "http: nothing sent once closed");
}

// A transport failure, after its retries, is a network failure that carries
// NSURLSession's domain and code (a timeout reads as one), never the failing
// URL.
static void testTransportFailureCarriesCode(void) {
    const NSInteger codes[] = {NSURLErrorTimedOut, NSURLErrorNotConnectedToInternet};
    for (NSInteger code : codes) {
        [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
            return [StubReply failWithCode:code];
        }];
        JLTidalAPI *api = makeStubbedAPI();
        Outcome *o = [Outcome new];
        [api requestWithURL:apiURL(@"/v1/search?query=secret") method:@"GET"
                 completion:^(NSDictionary *json, NSError *error) {
            [o record:json error:error];
        }];
        CHECK(waitUntil(6, ^BOOL { return o.calls > 0; }), "transport %ld: completes", (long)code);
        CHECK_EQ([StubURLProtocol requests].count, 3u, "transport %ld: retried twice", (long)code);
        CHECK([o.error.domain isEqualToString:JLTidalErrorDomain] && o.error.code == JLTidalErrorNetworkFailure,
              "transport %ld: still a network failure (%ld)", (long)code, (long)o.error.code);
        CHECK(o.error.localizedDescription.length > 0, "transport %ld: the transport error's message", (long)code);
        NSError *underlying = o.error.userInfo[NSUnderlyingErrorKey];
        CHECK([underlying.domain isEqualToString:NSURLErrorDomain] && underlying.code == code,
              "transport %ld: carries NSURLSession's code (%ld)", (long)code, (long)underlying.code);
        CHECK(underlying.userInfo.count == 0, "transport %ld: and nothing else of it, no failing URL", (long)code);
        NSSet *keys = [NSSet setWithArray:o.error.userInfo.allKeys];
        NSSet *expected = [NSSet setWithObjects:NSLocalizedDescriptionKey, NSUnderlyingErrorKey, nil];
        CHECK([keys isEqualToSet:expected], "transport %ld: message and code only", (long)code);
        CHECK(slotsBack(), "transport %ld: slots back", (long)code);
    }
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

#pragma mark - The search source's gate

static std::atomic<bool> g_hang{true};
static std::atomic<int> g_refreshes{0};

static JLTidalRequestHandle *issue(JLTidalAPI *api, NSString *path, Outcome *o) {
    return [api requestWithURL:apiURL(path) method:@"GET" completion:^(NSDictionary *json, NSError *error) {
        [o record:json error:error];
    }];
}

static BOOL allCalled(NSArray<Outcome *> *outcomes) {
    for (Outcome *o in outcomes) {
        if (o.calls == 0) return NO;
    }
    return YES;
}

// The shared four held by hanging requests: two source requests still go out
// and two more wait for the source gate's two slots. A cancel, queued or
// running, gives a source slot back once, and the shared four are never
// touched.
static void testSourceGate(void) {
    g_hang = true;
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return g_hang ? [StubReply hang] : [StubReply status:200 json:@{@"ok": @1}];
    }];
    JLTidalAPI *api = makeStubbedAPI();
    JLTidalAPI *source = [api sourceClient];
    CHECK(source != api && [source sourceClient] == source, "source gate: a client of its own, made once");

    NSMutableArray<Outcome *> *shared = [NSMutableArray array];
    for (int i = 0; i < 4; ++i) {
        Outcome *o = [Outcome new];
        [shared addObject:o];
        issue(api, [NSString stringWithFormat:@"/v1/shared%d", i], o);
    }
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 4; }), "source gate: the shared four sent");
    CHECK_EQ([JLTidalAPI requestSlotsInUse], 4, "source gate: the shared gate is full");

    NSMutableArray<Outcome *> *outcomes = [NSMutableArray array];
    NSMutableArray<JLTidalRequestHandle *> *handles = [NSMutableArray array];
    for (int i = 0; i < 4; ++i) {
        Outcome *o = [Outcome new];
        [outcomes addObject:o];
        [handles addObject:issue(source, [NSString stringWithFormat:@"/v1/source%d", i], o)];
        if (i == 1) {
            // The first two hold the source slots before the last two are issued.
            waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 6; });
        }
    }
    spin(0.2);
    CHECK_EQ(requestsTo(@"/v1/source0") + requestsTo(@"/v1/source1"), 2,
             "source gate: two source requests sent while the shared gate is full");
    CHECK_EQ([StubURLProtocol requests].count, 6u, "source gate: no third source request sent (%lu)",
             (unsigned long)[StubURLProtocol requests].count);
    CHECK_EQ([JLTidalAPI sourceRequestSlotsInUse], 2, "source gate: two source slots taken (%ld)",
             (long)[JLTidalAPI sourceRequestSlotsInUse]);
    CHECK_EQ([JLTidalAPI requestSlotsInUse], 4, "source gate: no shared slot taken (%ld)",
             (long)[JLTidalAPI requestSlotsInUse]);
    CHECK(handles[2].state == JLTidalRequestStateQueued && handles[3].state == JLTidalRequestStateQueued,
          "source gate: the third and fourth wait");

    // One waiting and one running cancelled. The running one's slot goes to a
    // waiter: the fourth, or first the cancelled third, which gives it
    // straight back.
    [handles[2] cancel];
    [handles[0] cancel];
    CHECK(waitUntil(2, ^BOOL { return outcomes[0].calls > 0; }), "source gate: the running one ends at once");
    CHECK(waitUntil(2, ^BOOL { return requestsTo(@"/v1/source3") == 1; }),
          "source gate: the fourth is sent on the freed slot");
    CHECK_EQ([JLTidalAPI sourceRequestSlotsInUse], 2, "source gate: two running again (%ld)",
             (long)[JLTidalAPI sourceRequestSlotsInUse]);
    CHECK_EQ([JLTidalAPI requestSlotsInUse], 4, "source gate: the shared four untouched by the cancels");

    // The other two cancelled while running; the third, if it still waits,
    // takes a slot then and gives it straight back.
    [handles[1] cancel];
    [handles[3] cancel];
    CHECK(waitUntil(3, ^BOOL { return allCalled(outcomes); }), "source gate: all four complete");
    for (int i = 0; i < 4; ++i) {
        CHECK_EQ(outcomes[i].error.code, JLTidalErrorCancelled, "source gate: request %d reports 901 (%ld)", i,
                 (long)outcomes[i].error.code);
    }
    CHECK_EQ(requestsTo(@"/v1/source2"), 0, "source gate: the cancelled waiter never sent");
    CHECK(waitUntil(2, ^BOOL { return [JLTidalAPI sourceRequestSlotsInUse] == 0; }), "source gate: source slots back");
    spin(0.1);
    for (Outcome *o in outcomes) CHECK_EQ(o.calls, 1, "source gate: one completion each");
    CHECK_EQ([JLTidalAPI sourceRequestSlotsInUse], 0, "source gate: each slot given back once (%ld)",
             (long)[JLTidalAPI sourceRequestSlotsInUse]);
    CHECK_EQ([JLTidalAPI requestSlotsInUse], 4, "source gate: the shared four still held, no more, no less (%ld)",
             (long)[JLTidalAPI requestSlotsInUse]);

    // A slot given back twice would let three through now.
    const NSUInteger before = [StubURLProtocol requests].count;
    NSMutableArray<Outcome *> *again = [NSMutableArray array];
    for (int i = 0; i < 3; ++i) {
        Outcome *o = [Outcome new];
        [again addObject:o];
        issue(source, [NSString stringWithFormat:@"/v1/again%d", i], o);
    }
    spin(0.3);
    CHECK_EQ([StubURLProtocol requests].count - before, 2u, "source gate: still exactly two slots (%lu sent)",
             (unsigned long)([StubURLProtocol requests].count - before));

    g_hang = false;
    [StubURLProtocol releaseHungWithStatus:200 json:@{@"ok": @1}];
    CHECK(waitUntil(5, ^BOOL { return allCalled(shared) && allCalled(again); }), "source gate: the rest answered");
    for (Outcome *o in again) CHECK(o.error == nil && [o.value[@"ok"] isEqual:@1], "source gate: data delivered");
    for (Outcome *o in shared) CHECK(o.error == nil, "source gate: the shared four answered");
    CHECK(slotsBack(), "source gate: slots back (%ld shared, %ld source)", (long)[JLTidalAPI requestSlotsInUse],
          (long)[JLTidalAPI sourceRequestSlotsInUse]);
}

// A source client is its owner's in all but the gate: session, token
// refresh, URL session. Every page of a paged fetch takes the source gate.
static void testSourceClientShares(void) {
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return i == 0 ? [StubReply status:401 json:nil] : [StubReply status:200 json:@{@"ok": @3}];
    }];
    JLTidalAPI *api = makeStubbedAPI();
    g_refreshes = 0;
    api.tokenRefreshHandler = ^(BOOL force, void (^completion)(BOOL)) {
        ++g_refreshes;
        completion(YES);
    };
    JLTidalAPI *source = [api sourceClient];
    Outcome *o = [Outcome new];
    issue(source, @"/v1/auth", o);
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "source client: completes");
    CHECK(o.error == nil && [o.value[@"ok"] isEqual:@3], "source client: replayed after the owner's refresh");
    CHECK_EQ(g_refreshes.load(), 1, "source client: the owner's refresh handler ran once");
    CHECK_EQ([StubURLProtocol requests].count, 2u, "source client: sent twice");
    CHECK_STREQ([StubURLProtocol requests].firstObject.query, @"countryCode=US", "source client: the owner's session");
    CHECK(slotsBack(), "source client: slots back");

    // A new session on the owner is the source client's at once.
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:@{@"ok": @4}];
    }];
    [api updateSession:[[JLTidalSession alloc] initWithAccessToken:@"test-access-2"
                                                      refreshToken:@"test-refresh-2"
                                                         expiresIn:3600
                                                            userId:@"1"
                                                          username:nil
                                                       countryCode:@"SE"]];
    Outcome *after = [Outcome new];
    issue(source, @"/v1/after", after);
    CHECK(waitUntil(5, ^BOOL { return after.calls > 0; }), "new session: completes");
    CHECK_STREQ([StubURLProtocol requests].firstObject.query, @"countryCode=SE", "new session: read at the request");

    // Paged: page 2 hangs, holding a source slot and no shared one. The
    // owner's quit-time cancel ends it: one URL session.
    NSMutableArray *page = [NSMutableArray array];
    for (int i = 0; i < 100; ++i) [page addObject:@{@"id": @(1000 + i), @"title": @"t"}];
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        return i == 0 ? [StubReply status:200 json:@{@"items": page}] : [StubReply hang];
    }];
    Outcome *paged = [Outcome new];
    [source getAlbumTracksForAlbumID:@"77" completion:^(NSArray *tracks, NSError *error) {
        [paged record:tracks error:error];
    }];
    CHECK(waitUntil(5, ^BOOL { return [StubURLProtocol requests].count == 2; }), "source paged: second page requested");
    CHECK(waitUntil(1, ^BOOL { return [JLTidalAPI sourceRequestSlotsInUse] == 1; }),
          "source paged: the page in flight holds a source slot");
    CHECK_EQ([JLTidalAPI requestSlotsInUse], 0, "source paged: and no shared slot");
    [api cancelAllRequests];
    CHECK(waitUntil(3, ^BOOL { return paged.calls > 0; }), "source paged: ended by the owner's cancelAllRequests");
    CHECK_EQ(paged.error.code, JLTidalErrorNetworkFailure, "source paged: network failure (%ld)",
             (long)paged.error.code);
    CHECK(slotsBack(), "source paged: slots back");
}

#pragma mark - Complete listings

typedef void (^ListingFetch)(JLTidalAPI *api, void (^done)(NSArray *entries, NSError *error));

static Outcome *fetchListing(ListingFetch fetch, StubResponder responder) {
    [StubURLProtocol resetWithResponder:responder];
    JLTidalAPI *api = makeStubbedAPI();
    Outcome *o = [Outcome new];
    fetch(api, ^(NSArray *entries, NSError *error) { [o record:entries error:error]; });
    CHECK(waitUntil(5, ^BOOL { return o.calls > 0; }), "listing: completes");
    CHECK(slotsBack(), "listing: slots back");
    return o;
}

static NSArray *trackEntries(int first, int count) {
    NSMutableArray *entries = [NSMutableArray array];
    for (int i = 0; i < count; ++i) [entries addObject:@{@"id": @(first + i), @"title": @"t"}];
    return entries;
}

static void testCompleteTrackFetches(void) {
    ListingFetch playlist = ^(JLTidalAPI *api, void (^done)(NSArray *, NSError *)) {
        [api getCompletePlaylistTracksForPlaylistID:@"p" completion:done];
    };
    ListingFetch favorites = ^(JLTidalAPI *api, void (^done)(NSArray *, NSError *)) {
        [api getAllFavoriteTracksWithCompletion:done];
    };
    ListingFetch album = ^(JLTidalAPI *api, void (^done)(NSArray *, NSError *)) {
        [api getCompleteAlbumTracksForAlbumID:@"77" completion:done];
    };
    NSArray<ListingFetch> *fetches = @[playlist, favorites, album];
    const int limits[] = {200, 200, 100};
    for (NSUInteger k = 0; k < fetches.count; ++k) {
        ListingFetch fetch = fetches[k];
        const int limit = limits[k];

        // Answers that say nothing about the tracks.
        NSArray<StubReply *> *silent = @[[StubReply status:204 json:nil], [StubReply status:200 json:nil],
                                         [StubReply status:200 json:@{}],
                                         [StubReply status:200 json:@{@"items": @[], @"totalNumberOfItems": @9}]];
        for (StubReply *reply in silent) {
            Outcome *o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) { return reply; });
            CHECK(o.value == nil, "tracks %lu: no list", (unsigned long)k);
            CHECK_EQ(o.error.code, JLTidalErrorInvalidResponse, "tracks %lu: an error", (unsigned long)k);
        }
        Outcome *o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) {
            return [StubReply status:200 json:@{@"items": @[]}];
        });
        CHECK(o.error == nil && o.value != nil && [o.value count] == 0, "tracks %lu: really empty", (unsigned long)k);

        // The second page says nothing: not the end of the list.
        o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) {
            return i == 0 ? [StubReply status:200 json:@{@"items": trackEntries(1, limit)}] : [StubReply status:204 json:nil];
        });
        CHECK(o.value == nil && o.error != nil, "tracks %lu: an empty second answer fails", (unsigned long)k);

        // A video in a full page: left out, the next page still follows.
        NSArray *withVideo = [trackEntries(1, limit - 1)
            arrayByAddingObject:@{@"item": @{@"id": @5000}, @"type": @"video"}];
        o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) {
            return [StubReply status:200 json:@{@"items": i == 0 ? withVideo : trackEntries(1000, 3)}];
        });
        CHECK_EQ([o.value count], (NSUInteger)(limit + 2), "tracks %lu: both pages, no video", (unsigned long)k);
        NSString *offset = [NSString stringWithFormat:@"offset=%d", limit];
        CHECK([[StubURLProtocol requests].lastObject.query containsString:offset], "tracks %lu: next offset", (unsigned long)k);

        // A short page below the stated total is not the end.
        o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) {
            return [StubReply status:200 json:@{@"items": i == 0 ? trackEntries(1, 3) : trackEntries(4, 2),
                                                @"totalNumberOfItems": @5}];
        });
        CHECK_EQ([o.value count], (NSUInteger)5, "tracks %lu: paged on to the total", (unsigned long)k);
        CHECK_EQ([StubURLProtocol requests].count, (NSUInteger)2, "tracks %lu: in two requests", (unsigned long)k);
        CHECK([[StubURLProtocol requests].lastObject.query containsString:@"offset=3"],
              "tracks %lu: from what was received", (unsigned long)k);
        o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) {
            NSArray *none = @[];
            return [StubReply status:200 json:@{@"items": i == 0 ? trackEntries(1, 3) : none, @"totalNumberOfItems": @5}];
        });
        CHECK(o.value == nil, "tracks %lu: ending below the total is no list", (unsigned long)k);
        CHECK_EQ(o.error.code, JLTidalErrorInvalidResponse, "tracks %lu: but an error", (unsigned long)k);
        NSArray *oneVideo = @[@{@"id": @1, @"title": @"t"}, @{@"item": @{@"id": @2}, @"type": @"video"}];
        o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) {
            return [StubReply status:200 json:@{@"items": oneVideo, @"totalNumberOfItems": @2}];
        });
        CHECK_EQ([o.value count], (NSUInteger)1, "tracks %lu: a video counts toward the total", (unsigned long)k);

        // An unreadable entry fails the fetch.
        NSArray *withGap = [trackEntries(1, 2) arrayByAddingObject:@{@"title": @"no id"}];
        o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) {
            return [StubReply status:200 json:@{@"items": withGap}];
        });
        CHECK(o.value == nil && o.error != nil, "tracks %lu: an unreadable entry fails", (unsigned long)k);
    }

    // Outside sync such an entry is left out, and doesn't end the paging.
    NSArray *withGap = [trackEntries(1, 199) arrayByAddingObject:@{@"title": @"no id"}];
    Outcome *o = fetchListing(^(JLTidalAPI *api, void (^done)(NSArray *, NSError *)) {
        [api getAllPlaylistTracksForPlaylistID:@"p" completion:done];
    }, ^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:@{@"items": i == 0 ? withGap : trackEntries(1000, 1)}];
    });
    CHECK_EQ([o.value count], (NSUInteger)200, "lenient: both pages without the entry");
}

static void testCompletePlaylistListing(void) {
    ListingFetch fetch = ^(JLTidalAPI *api, void (^done)(NSArray *, NSError *)) {
        [api getUserPlaylistsWithCompletion:done];
    };
    NSDictionary *a = @{@"uuid": @"a", @"title": @"A"};
    NSDictionary *b = @{@"uuid": @"b", @"title": @"B"};
    NSDictionary *good = @{@"items": @[a, b], @"totalNumberOfItems": @2};
    NSDictionary *repeated = @{@"items": @[a, a], @"totalNumberOfItems": @2};
    NSDictionary *tooFew = @{@"items": @[a], @"totalNumberOfItems": @2};

    Outcome *o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:@{@"items": @[a, b]}];
    });
    CHECK_EQ([o.value count], (NSUInteger)2, "playlists: no total stated is fine");
    // {what the first reading answers, page by page}
    NSDictionary *end = @{@"items": @[], @"totalNumberOfItems": @2};
    NSDictionary *silent = @{@"items": @[]};
    NSArray<NSArray<NSDictionary *> *> *bad = @[@[repeated], @[tooFew, end], @[silent]];
    for (NSArray<NSDictionary *> *pages in bad) {
        const NSInteger count = (NSInteger)pages.count;
        o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) {
            return [StubReply status:200 json:i < count ? pages[(NSUInteger)i] : good];
        });
        CHECK_EQ([o.value count], (NSUInteger)2, "playlists: good at the second reading");
        CHECK_EQ([StubURLProtocol requests].count, (NSUInteger)(count + 1), "playlists: read twice");
        o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) {
            return [StubReply status:200 json:pages[(NSUInteger)(i % count)]];
        });
        CHECK(o.value == nil && o.error.code == JLTidalErrorInvalidResponse, "playlists: bad twice is an error");
        CHECK_EQ([StubURLProtocol requests].count, (NSUInteger)(2 * count), "playlists: no third reading");
    }
    o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:i == 0 ? tooFew : @{@"items": @[b], @"totalNumberOfItems": @2}];
    });
    CHECK_EQ([o.value count], (NSUInteger)2, "playlists: a short page below the total is not the end");
    o = fetchListing(fetch, ^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:@{@"items": @[], @"totalNumberOfItems": @0}];
    });
    CHECK(o.error == nil && o.value != nil && [o.value count] == 0, "playlists: none, and TIDAL says so");
}

static void testCreatePlaylistAnswer(void) {
    ListingFetch create = ^(JLTidalAPI *api, void (^done)(NSArray *, NSError *)) {
        [api createPlaylistWithTitle:@"New" description:nil completion:^(JLTidalPlaylist *playlist, NSError *error) {
            done(playlist ? @[playlist] : nil, error);
        }];
    };
    Outcome *o = fetchListing(create, ^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:201 json:@{@"uuid": @"new", @"title": @"New"}];
    });
    CHECK(o.error == nil && [o.value count] == 1, "create: the playlist comes back");
    for (StubReply *reply in @[[StubReply status:204 json:nil], [StubReply status:201 json:@{@"title": @"New"}]]) {
        o = fetchListing(create, ^StubReply *(NSURLRequest *r, NSInteger i) { return reply; });
        CHECK(o.value == nil && o.error.code == JLTidalErrorInvalidResponse, "create: no id is an error");
        CHECK_EQ([StubURLProtocol requests].count, (NSUInteger)1, "create: not sent again");
    }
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
        testRetryBehindManyQueued();
        testHttpClient();
        testTransportFailureCarriesCode();
        testPagedFetchCancel();
        testSearchURLs();
        testSourceGate();
        testSourceClientShares();
        testCompleteTrackFetches();
        testCompletePlaylistListing();
        testCreatePlaylistAnswer();
        CHECK_EQ([JLTidalAPI requestSlotsInUse], 0, "no slot left taken at the end");
        CHECK_EQ([JLTidalAPI sourceRequestSlotsInUse], 0, "no source slot left taken at the end");
    }
    return testHarnessFinish("RequestCancel");
}
