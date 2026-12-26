//
//  SourceEngineTests.mm
//  foo_jl_tidal_mac
//
//  tidal::SourceEngine over the real services, the real API client and an
//  NSURLProtocol stub. A recorder turns every callback into an event of
//  shared/jl_source_contract.h, and each case checks that the contract holds:
//  one completion per task, last, on main, never inside a call, no page after
//  a cancel, no row over the limit, nothing after quitting. The services run
//  on the API's source client, as the provider's do: the source's own
//  request gate, free while the shared one is full.
//

#import <Foundation/Foundation.h>
#include "tidal/SourceEngine.h"
#import "../../../shared/mac/Services.h"
#import "../src/Core/TidalConvert.h"
#import "../src/Core/TidalModels.h"
#import "../src/Core/TidalErrors.h"
#include "../src/Core/TidalNamespace.h"
#include "tidal/MetadataSeed.h"
#include "tidal/TidalQuit.h"
#include "../../../shared/jl_source_contract.h"
#import "StubURLProtocol.h"
#include "TestHarness.h"
#include <atomic>
#include <unistd.h>

using namespace tidal;
using jl_source_contract::Event;
using jl_source_contract::EventType;

static const uint32_t kAllKinds = (1u << ts_kind_track) | (1u << ts_kind_album) | (1u << ts_kind_artist) |
                                  (1u << ts_kind_playlist);

#pragma mark - Recorder

struct PageRecord {
    ts_kind kind;
    std::vector<TidalEntityView> rows;
    uint32_t total;
    int turn;
};

struct Run {
    uint32_t id = 0;
    std::shared_ptr<SourceTask> task;
    std::vector<PageRecord> pages;
    int completions = 0;
    ts_status status = ts_status_ok;
    std::string message;
    int doneTurn = -1;
    int preparesAtDone = -1;
    // Written by the prepare worker, read on main once it has left.
    std::atomic<int> prepares{0};
    std::atomic<bool> preparing{false};
    std::atomic<bool> prepareLeft{false};
    std::atomic<bool> prepareOnMain{false};
    NSArray<NSString *> *locations = nil;
    NSDictionary<NSString *, JLTidalTrack *> *tracks = nil;
};
using RunPtr = std::shared_ptr<Run>;

// Main-queue turns, counted by the blocks each page queues.
static int g_turn = 0;

// A fake host: starts tasks and records everything the engine does.
struct Host {
    std::vector<Event> events;
    bool inside = false;
    uint32_t nextID = 1;

    void record(EventType type, const RunPtr &run, uint32_t kind = 0, uint32_t count = 0, uint32_t status = 0) {
        Event event;
        event.type = type;
        event.task = run ? run->id : 0;
        event.kind = kind;
        event.count = count;
        event.status = status;
        event.onMain = [NSThread isMainThread];
        event.insideCall = inside;
        events.push_back(event);
    }

    void complete(const RunPtr &run, EventType type, ts_status status, const std::string &message) {
        record(type, run, 0, 0, status);
        ++run->completions;
        run->status = status;
        run->message = message;
        run->doneTurn = g_turn;
        run->preparesAtDone = run->prepares;
    }

    void cancel(const RunPtr &run) {
        record(EventType::Cancel, run);
        const bool before = inside;
        inside = true;
        run->task->cancel();
        inside = before;
    }
};
using HostPtr = std::shared_ptr<Host>;

static RunPtr search(const HostPtr &host, SourceEngine &engine, NSString *text, uint32_t kinds = kAllKinds,
                     uint32_t limit = 10, std::function<void(RunPtr)> onPage = nullptr) {
    auto run = std::make_shared<Run>();
    run->id = host->nextID++;
    SourceSearchSink sink;
    sink.page = [host, run, onPage](ts_kind kind, const std::vector<TidalEntityView> &rows, uint32_t total) {
        host->record(EventType::Page, run, kind, (uint32_t)rows.size());
        run->pages.push_back({kind, rows, total, g_turn});
        dispatch_async(dispatch_get_main_queue(), ^{ ++g_turn; });
        if (onPage) onPage(run);
    };
    sink.done = [host, run](ts_status status, const std::string &message) {
        host->complete(run, EventType::Done, status, message);
    };
    host->record(EventType::Start, run);
    host->inside = true;
    run->task = engine.search(jl::str(text), kinds, limit, std::move(sink));
    host->inside = false;
    return run;
}

using StopCheck = std::function<bool()>;

static RunPtr resolve(const HostPtr &host, SourceEngine &engine, std::vector<ResolveRef> refs,
                      std::function<void(const StopCheck &)> inPrepare = nullptr) {
    auto run = std::make_shared<Run>();
    run->id = host->nextID++;
    host->record(EventType::Start, run);
    host->inside = true;
    run->task = engine.resolve(std::move(refs),
        [run, inPrepare](const ResolvedTracks &tracks, const StopCheck &shouldStop) {
            run->prepareOnMain = [NSThread isMainThread];
            NSMutableArray<NSString *> *locations = [NSMutableArray array];
            for (const std::string &location : tracks.locations) [locations addObject:jl::ns(location)];
            run->locations = locations;
            NSMutableDictionary<NSString *, JLTidalTrack *> *known = [NSMutableDictionary dictionary];
            for (const auto &[location, track] : tracks.tracksByLocation) {
                known[jl::ns(location)] = [[JLTidalTrack alloc] initWithCore:track];
            }
            run->tracks = known;
            ++run->prepares;
            run->preparing = true;
            if (inPrepare) inPrepare(shouldStop);
            run->prepareLeft = true;
        },
        [host, run](ts_status status, const std::string &message) {
            host->complete(run, EventType::Resolved, status, message);
        });
    host->inside = false;
    return run;
}

static bool ended(RunPtr run, NSTimeInterval timeout = 5) {
    return waitUntil(timeout, ^BOOL { return run->completions > 0; });
}

static void checkContract(const HostPtr &host, const char *name, uint32_t limit = 10) {
    jl_source_contract::Rules rules;
    rules.kinds = kAllKinds;
    rules.limit = limit;
    const auto broken = jl_source_contract::violations(host->events, rules);
    CHECK(broken.empty(), "%s: %zu contract violation(s), first: %s", name, broken.size(),
          broken.empty() ? "" : jl_source_contract::ruleName(broken.front().rule));
}

#pragma mark - Fixtures

static std::atomic<bool> g_signedIn{true};
static std::atomic<TidalRefresh> g_refresh{TidalRefresh::ok};
static double g_rateLimitDelay = 0;
static std::atomic<int> g_seedCalls{0};

static void reset(StubResponder responder) {
    [StubURLProtocol resetWithResponder:responder];
    g_signedIn = true;
    g_refresh = TidalRefresh::ok;
    g_rateLimitDelay = 0;
    g_seedCalls = 0;
}

typedef void (^Seeder)(NSArray<JLTidalTrack *> *tracks);

// As TidalServices wires the provider's: on `api`'s source client.
static SourceEngine makeEngine(JLTidalAPI *api, Seeder seeder = nil) {
    const SessionCheck session = [] { return g_signedIn.load(); };
    const TrackSeeder seed = [seeder](const ListOf<Track> &tracks) {
        if (seeder) seeder(JLTidalTracks(tracks));
        ++g_seedCalls;
    };
    const ApiClient source = api.core.sourceClient();
    SourceEngineDeps deps;
    deps.executor = jl::makeExecutor();
    deps.search = std::make_shared<const SearchService>(source, deps.executor, session, seed);
    deps.resolve = std::make_shared<const ResolveService>(source, deps.executor, session, seed, std::nullopt);
    deps.hasSession = session;
    deps.lastRefresh = [] { return g_refresh.load(); };
    deps.rateLimitDelay = [] { return g_rateLimitDelay; };
    return SourceEngine(std::move(deps));
}

static NSString *queryValue(NSURL *url, NSString *name) {
    for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
        if ([item.name isEqualToString:name]) return item.value;
    }
    return nil;
}

static NSUInteger requestCount(void) {
    return [StubURLProtocol requests].count;
}

static bool requested(NSUInteger count) {
    return waitUntil(5, ^BOOL { return requestCount() >= count; });
}

static NSArray *trackItems(NSInteger first, NSInteger count) {
    NSMutableArray *items = [NSMutableArray array];
    for (NSInteger i = 0; i < count; ++i) {
        [items addObject:@{@"id": @(first + i), @"title": [NSString stringWithFormat:@"t%ld", (long)(first + i)]}];
    }
    return items;
}

// `total` nil leaves the field out.
static NSDictionary *block(NSArray *items, NSNumber *total) {
    return total ? @{@"items": items, @"totalNumberOfItems": total} : @{@"items": items};
}

static NSDictionary *answer(NSString *types, NSInteger tracks = 2, NSNumber *trackTotal = @40) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    if ([types containsString:@"TRACKS"]) out[@"tracks"] = block(trackItems(1, tracks), trackTotal);
    if ([types containsString:@"ALBUMS"]) out[@"albums"] = block(@[@{@"id": @10, @"title": @"A"}], @4);
    if ([types containsString:@"ARTISTS"]) out[@"artists"] = block(@[], @0);
    if ([types containsString:@"PLAYLISTS"]) out[@"playlists"] = block(@[@{@"uuid": @"p-1", @"title": @"P"}], @3);
    return out;
}

static StubReply *searchReply(NSURLRequest *request) {
    return [StubReply status:200 json:answer(queryValue(request.URL, @"types"))];
}

// Searches as searchReply; containers and query pages for resolves.
static StubReply *catalogueReply(NSURLRequest *request) {
    NSString *path = request.URL.path;
    if ([path isEqualToString:@"/v1/albums/77/tracks"]) {
        return [StubReply status:200 json:@{@"items": trackItems(1000, 3)}];
    }
    if ([path isEqualToString:@"/v1/playlists/pl-1/tracks"]) {
        return [StubReply status:200 json:@{@"items": @[@{@"item": @{@"id": @501}}, @{@"item": @{@"id": @502}}]}];
    }
    if ([path isEqualToString:@"/v1/artists/9/toptracks"]) {
        return [StubReply status:200 json:@{@"items": trackItems(900, 2)}];
    }
    if ([path isEqualToString:@"/v1/tracks/31/radio"]) {
        return [StubReply status:200 json:@{@"items": trackItems(31, 3)}];
    }
    if ([path isEqualToString:@"/v1/search"]) {
        NSString *query = queryValue(request.URL, @"query");
        if ([query isEqualToString:@"seven"]) {
            return [StubReply status:200 json:@{@"tracks": block(trackItems(1, 7), @7)}];
        }
        if ([query isEqualToString:@"nothing"]) return [StubReply status:200 json:@{@"tracks": block(@[], @0)}];
        return searchReply(request);
    }
    return [StubReply status:404 json:nil];
}

static ResolveRef ref(ts_kind kind, NSString *identifier) { return {kind, jl::str(identifier)}; }

static std::vector<ResolveRef> trackRefs(void) {
    return {ref(ts_kind_track, @"1"), ref(ts_kind_track, @"2"), ref(ts_kind_track, @"3")};
}

// Both gates: the shared one and the source's.
static bool slotsBack(void) {
    return waitUntil(2, ^BOOL {
        return [JLTidalAPI requestSlotsInUse] == 0 && [JLTidalAPI sourceRequestSlotsInUse] == 0;
    });
}

#pragma mark - Search

static void testSearchDelivers(void) {
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return searchReply(r); });
    SourceEngine engine = makeEngine(makeStubbedAPI());
    auto host = std::make_shared<Host>();
    CHECK_EQ(engine.state(), ts_state_ready, "search: ready");

    RunPtr run = search(host, engine, @"q");
    CHECK(ended(run), "search: completed");
    CHECK_EQ(run->status, ts_status_ok, "search: ok (%u)", run->status);
    CHECK(run->message.empty(), "search: no message");
    CHECK_EQ(run->pages.size(), 4u, "search: four pages (%zu)", run->pages.size());
    if (run->pages.size() == 4) {
        CHECK(run->pages[0].kind == ts_kind_track && run->pages[1].kind == ts_kind_album &&
              run->pages[2].kind == ts_kind_artist && run->pages[3].kind == ts_kind_playlist, "search: page order");
        CHECK(run->pages[0].rows.size() == 2 && run->pages[0].total == 40, "search: tracks");
        CHECK(run->pages[1].rows.size() == 1 && run->pages[1].total == 4, "search: albums");
        CHECK(run->pages[2].rows.empty() && run->pages[2].total == 0, "search: a kind with no rows has its page");
        CHECK(run->pages[3].rows.size() == 1 && run->pages[3].total == 3, "search: playlists");
        CHECK(run->pages[0].rows[0].location == "tidal://track/1", "search: a playable location");
        CHECK_EQ(run->doneTurn, run->pages[3].turn, "search: done in the last page's turn");
    }
    CHECK_EQ(requestCount(), 1u, "search: one request");
    CHECK_STREQ(queryValue([StubURLProtocol requests].firstObject, @"limit"), @"10", "search: the host's limit");

    // Fewer kinds, one TIDAL doesn't have among them.
    RunPtr two = search(host, engine, @"q", (1u << ts_kind_track) | (1u << ts_kind_artist) | (1u << ts_kind_mix));
    CHECK(ended(two), "two kinds: completed");
    CHECK(two->pages.size() == 2 && two->pages[0].kind == ts_kind_track && two->pages[1].kind == ts_kind_artist,
          "two kinds: their pages only");

    const NSUInteger before = requestCount();
    RunPtr none = search(host, engine, @"q", 1u << ts_kind_mix);
    CHECK(ended(none), "no known kind: completed");
    CHECK(none->status == ts_status_ok && none->pages.empty(), "no known kind: ok, no page");
    CHECK_EQ(requestCount(), before, "no known kind: no request");
    checkContract(host, "search");
}

static void testMissingKind(void) {
    reset(^StubReply *(NSURLRequest *r, NSInteger i) {
        NSString *types = queryValue(r.URL, @"types");
        return [StubReply status:200 json:answer([types containsString:@","] ? @"TRACKS,ALBUMS,ARTISTS" : types)];
    });
    SourceEngine engine = makeEngine(makeStubbedAPI());
    auto host = std::make_shared<Host>();
    RunPtr run = search(host, engine, @"q");
    CHECK(ended(run), "missing kind: completed");
    CHECK(run->status == ts_status_ok && run->pages.size() == 4, "missing kind: four pages");
    CHECK(run->pages.size() == 4 && run->pages[3].total == 3, "missing kind: playlists asked on their own");
    CHECK_EQ(requestCount(), 2u, "missing kind: two requests");
    spin(0.1);
    CHECK_EQ(run->completions, 1, "missing kind: one completion");
    checkContract(host, "missing kind");
}

static void testLimits(void) {
    reset(^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:answer(queryValue(r.URL, @"types"), 12)];
    });
    SourceEngine engine = makeEngine(makeStubbedAPI());
    auto host = std::make_shared<Host>();
    RunPtr run = search(host, engine, @"q");
    CHECK(ended(run), "limit: completed");
    CHECK(run->pages.size() == 4 && run->pages[0].rows.size() == 10 && run->pages[0].total == 40, "limit: rows cut");
    checkContract(host, "limit");

    auto totals = std::make_shared<Host>();
    RunPtr zero = search(totals, engine, @"q", kAllKinds, 0);
    CHECK(ended(zero), "limit 0: completed");
    CHECK_EQ(zero->pages.size(), 4u, "limit 0: a page per kind");
    CHECK(zero->pages.size() == 4 && zero->pages[0].rows.empty() && zero->pages[0].total == 40 &&
          zero->pages[1].rows.empty() && zero->pages[1].total == 4, "limit 0: totals without rows");
    CHECK_STREQ(queryValue([StubURLProtocol requests].lastObject, @"limit"), @"1", "limit 0: one row asked for");
    checkContract(totals, "limit 0", 0);

    auto many = std::make_shared<Host>();
    RunPtr big = search(many, engine, @"q", kAllKinds, 5000);
    CHECK(ended(big), "large limit: completed");
    CHECK_STREQ(queryValue([StubURLProtocol requests].lastObject, @"limit"), @"50", "large limit: 50 asked for");
    checkContract(many, "large limit", 5000);
}

static void testTotals(void) {
    struct Row { NSNumber *total; uint32_t expected; };
    const Row rows[] = {{nil, ts_total_unknown}, {@5, ts_total_unknown}, {@300, ts_total_unknown}, {@1204, 1204}};
    for (const Row &row : rows) {
        NSNumber *total = row.total;
        reset(^StubReply *(NSURLRequest *r, NSInteger i) {
            return [StubReply status:200 json:answer(queryValue(r.URL, @"types"), 10, total)];
        });
        SourceEngine engine = makeEngine(makeStubbedAPI());
        auto host = std::make_shared<Host>();
        RunPtr run = search(host, engine, @"q", 1u << ts_kind_track);
        CHECK(ended(run), "total: completed");
        CHECK(run->pages.size() == 1 && run->pages[0].total == row.expected, "total %s: %u",
              (total.stringValue ?: @"absent").UTF8String, run->pages.empty() ? 0 : run->pages[0].total);
        checkContract(host, "total");
    }
}

static void testNotSignedIn(void) {
    for (int rejected = 0; rejected < 2; ++rejected) {
        reset(^StubReply *(NSURLRequest *r, NSInteger i) { return catalogueReply(r); });
        if (rejected) {
            g_refresh = TidalRefresh::rejected;
        } else {
            g_signedIn = false;
        }
        SourceEngine engine = makeEngine(makeStubbedAPI());
        auto host = std::make_shared<Host>();
        CHECK_EQ(engine.state(), ts_state_signed_out, "signed out %d: state", rejected);
        RunPtr run = search(host, engine, @"q");
        RunPtr resolved = resolve(host, engine, {ref(ts_kind_album, @"77")});
        CHECK(ended(run) && ended(resolved), "signed out %d: completed", rejected);
        CHECK(run->status == ts_status_signed_out && run->pages.empty(), "signed out %d: search", rejected);
        CHECK_EQ(resolved->status, ts_status_signed_out, "signed out %d: resolve", rejected);
        CHECK(resolved->message == "Sign in to TIDAL in Preferences", "signed out %d: resolve message", rejected);
        CHECK_EQ(resolved->prepares, 0, "signed out %d: nothing prepared", rejected);
        CHECK_EQ(requestCount(), 0u, "signed out %d: no request", rejected);
        checkContract(host, "signed out");

        // A cancel in the same turn, with the signed-out ending on its way.
        RunPtr dropped = search(host, engine, @"q");
        dropped->task->cancel();
        RunPtr droppedResolve = resolve(host, engine, {});
        droppedResolve->task->cancel();
        CHECK(ended(dropped) && ended(droppedResolve), "signed out %d: cancelled ones complete", rejected);
        CHECK(dropped->status == ts_status_cancelled && droppedResolve->status == ts_status_cancelled,
              "signed out %d: a cancel is said, not the earlier ending", rejected);
        CHECK(dropped->completions == 1 && droppedResolve->completions == 1, "signed out %d: once each", rejected);
    }
}

static void testRateLimit(void) {
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return catalogueReply(r); });
    SourceEngine engine = makeEngine(makeStubbedAPI());
    auto host = std::make_shared<Host>();

    // A long delay: answered at once.
    g_rateLimitDelay = 20;
    RunPtr run = search(host, engine, @"q");
    RunPtr album = resolve(host, engine, {ref(ts_kind_track, @"1"), ref(ts_kind_album, @"77")});
    RunPtr query = resolve(host, engine, {ref(ts_kind_query, @"seven")});
    CHECK(ended(run, 1) && ended(album, 1) && ended(query, 1), "long delay: answered at once");
    CHECK(run->status == ts_status_rate_limited && run->pages.empty(), "long delay: search");
    CHECK(album->status == ts_status_rate_limited && query->status == ts_status_rate_limited, "long delay: resolve");
    CHECK(album->message == "TIDAL is busy. Try again in a moment.", "long delay: resolve message");

    // Track refs need no request, so the limit doesn't touch them.
    RunPtr tracks = resolve(host, engine, trackRefs());
    CHECK(ended(tracks, 1), "track refs: completed");
    CHECK(tracks->status == ts_status_ok && tracks->locations.count == 3, "track refs: resolved while limited");
    CHECK_EQ(requestCount(), 0u, "long delay: no request");

    // A short one: waited out without a request slot, then searched.
    g_rateLimitDelay = 0.3;
    RunPtr waiting = search(host, engine, @"q");
    RunPtr waitingAlbum = resolve(host, engine, {ref(ts_kind_album, @"77")});
    spin(0.1);
    CHECK(waiting->completions == 0 && requestCount() == 0, "short delay: waiting");
    CHECK(([JLTidalAPI requestSlotsInUse] == 0 && [JLTidalAPI sourceRequestSlotsInUse] == 0),
          "short delay: no slot taken");
    g_rateLimitDelay = 0;
    CHECK(ended(waiting) && ended(waitingAlbum), "short delay: completed");
    CHECK(waiting->status == ts_status_ok && waiting->pages.size() == 4, "short delay: results");
    CHECK(waitingAlbum->status == ts_status_ok && waitingAlbum->locations.count == 3, "short delay: album resolved");

    // Cancelled while waiting: one completion, no request.
    const NSUInteger before = requestCount();
    g_rateLimitDelay = 0.3;
    RunPtr dropped = search(host, engine, @"q");
    spin(0.05);
    host->cancel(dropped);
    CHECK(ended(dropped, 0.2), "cancel while waiting: answered before the delay ends");
    CHECK_EQ(dropped->status, ts_status_cancelled, "cancel while waiting: cancelled");
    g_rateLimitDelay = 0;
    spin(0.5);
    CHECK(dropped->completions == 1 && requestCount() == before, "cancel while waiting: nothing sent later");

    // The limit is extended while waiting: the waits together stay short.
    g_rateLimitDelay = 1.6;
    RunPtr extended = search(host, engine, @"q");
    CHECK(ended(extended, 3), "extended delay: completed");
    CHECK_EQ(extended->status, ts_status_rate_limited, "extended delay: rate_limited");
    CHECK_EQ(requestCount(), before, "extended delay: no request");
    checkContract(host, "rate limit");
}

static void testSearchErrors(void) {
    auto host = std::make_shared<Host>();

    // Both are retried twice by the client (0.5 s and 1 s apart).
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply status:500 json:nil]; });
    SourceEngine engine = makeEngine(makeStubbedAPI());
    RunPtr server = search(host, engine, @"q");
    CHECK(ended(server, 10), "HTTP 500: completed");
    CHECK(server->status == ts_status_failed && server->message.empty() && server->pages.empty(),
          "HTTP 500: failed, the host's words (%u)", server->status);

    reset(^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply failWithCode:NSURLErrorNotConnectedToInternet];
    });
    RunPtr offline = search(host, engine, @"q");
    RunPtr offlineResolve = resolve(host, engine, {ref(ts_kind_album, @"77")});
    CHECK(ended(offline, 10) && ended(offlineResolve, 10), "network error: completed");
    CHECK_EQ(offline->status, ts_status_offline, "network error: offline (%u)", offline->status);
    CHECK_EQ(offlineResolve->status, ts_status_offline, "network error: resolve offline");
    CHECK(offlineResolve->message == "TIDAL is offline", "network error: resolve message");

    // A timeout is said as one, not as offline.
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply failWithCode:NSURLErrorTimedOut]; });
    RunPtr slow = search(host, engine, @"q");
    RunPtr slowResolve = resolve(host, engine, {ref(ts_kind_album, @"77")});
    CHECK(ended(slow, 10) && ended(slowResolve, 10), "timeout: completed");
    CHECK(slow->status == ts_status_timeout && slow->message.empty() && slow->pages.empty(),
          "timeout: search timeout, the host's words (%u)", slow->status);
    CHECK_EQ(slowResolve->status, ts_status_timeout, "timeout: resolve timeout (%u)", slowResolve->status);
    CHECK(slowResolve->message == "TIDAL isn't answering", "timeout: resolve message (%s)",
          slowResolve->message.c_str());
    checkContract(host, "errors");
}

static void testUnauthorized(void) {
    struct Row { TidalRefresh refresh; ts_status status; const char *message; const char *resolveMessage; };
    const Row rows[] = {
        {TidalRefresh::failed, ts_status_offline, "", "TIDAL is offline"},
        {TidalRefresh::rejected, ts_status_signed_out, "", "Sign in to TIDAL in Preferences"},
        // The refresh works and TIDAL still says no.
        {TidalRefresh::ok, ts_status_failed, "TIDAL refused the sign-in", "TIDAL refused the sign-in"},
    };
    for (const Row &row : rows) {
        const TidalRefresh refresh = row.refresh;
        JLTidalAPI *api = makeStubbedAPI();
        api.tokenRefreshHandler = ^(BOOL force, void (^completion)(BOOL)) {
            g_refresh = refresh;
            completion(refresh == TidalRefresh::ok);
        };
        SourceEngine engine = makeEngine(api);
        auto host = std::make_shared<Host>();

        reset(^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply status:401 json:nil]; });
        RunPtr run = search(host, engine, @"q");
        CHECK(ended(run), "401: completed");
        CHECK_EQ(run->status, row.status, "401, refresh %d: search status %u", (int)refresh, run->status);
        CHECK(run->message == row.message, "401, refresh %d: search message (%s)", (int)refresh,
              run->message.c_str());

        reset(^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply status:401 json:nil]; });
        RunPtr resolved = resolve(host, engine, {ref(ts_kind_album, @"77")});
        CHECK(ended(resolved), "401: resolve completed");
        CHECK_EQ(resolved->status, row.status, "401, refresh %d: resolve status %u", (int)refresh, resolved->status);
        CHECK(resolved->message == row.resolveMessage, "401, refresh %d: resolve message (%s)", (int)refresh,
              resolved->message.c_str());
        checkContract(host, "401");
    }
}

static void testSearchCancel(void) {
    // At once.
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return searchReply(r); });
    SourceEngine engine = makeEngine(makeStubbedAPI());
    auto host = std::make_shared<Host>();
    RunPtr atOnce = search(host, engine, @"q");
    host->cancel(atOnce);
    CHECK_EQ(atOnce->completions, 0, "cancel at once: not answered inside cancel");
    CHECK(ended(atOnce, 1), "cancel at once: completed");
    CHECK(atOnce->status == ts_status_cancelled && atOnce->pages.empty(), "cancel at once: cancelled");
    // Its request may be on its way out; let it end before the stub is reset.
    CHECK(slotsBack(), "cancel at once: slots back");
    spin(0.1);

    // In flight, and twice.
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; });
    RunPtr flying = search(host, engine, @"q");
    CHECK(requested(1), "cancel in flight: request sent");
    CHECK(waitUntil(1, ^BOOL { return [JLTidalAPI sourceRequestSlotsInUse] == 1; }),
          "cancel in flight: the search holds a source slot");
    CHECK_EQ([JLTidalAPI requestSlotsInUse], 0, "cancel in flight: and no shared slot");
    host->cancel(flying);
    host->cancel(flying);
    CHECK(ended(flying, 1), "cancel in flight: completed");
    CHECK_EQ(flying->status, ts_status_cancelled, "cancel in flight: cancelled");
    CHECK(waitUntil(2, ^BOOL { return [StubURLProtocol stoppedCount] == 1; }), "cancel in flight: request aborted");
    spin(0.2);
    CHECK_EQ(flying->completions, 1, "cancel twice: one completion");

    // After done.
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return searchReply(r); });
    RunPtr over = search(host, engine, @"q");
    CHECK(ended(over), "cancel after done: completed");
    over->task->cancel();
    spin(0.1);
    CHECK(over->completions == 1 && over->status == ts_status_ok, "cancel after done: nothing more");

    // After the answer, before its main-queue hop: main is held here until
    // the service has seeded, which it does right before queueing the hop.
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return searchReply(r); });
    RunPtr late = search(host, engine, @"q");
    for (int i = 0; i < 500 && g_seedCalls == 0; ++i) usleep(10000);
    CHECK_EQ(g_seedCalls, 1, "late cancel: the answer is in");
    usleep(50000);
    host->cancel(late);
    CHECK(ended(late, 1), "late cancel: completed");
    spin(0.1);
    CHECK(late->status == ts_status_cancelled && late->pages.empty() && late->completions == 1,
          "late cancel: no page, one cancelled");

    // Inside the first page.
    RunPtr inPage = search(host, engine, @"q", kAllKinds, 10, [host](RunPtr run) { host->cancel(run); });
    CHECK(ended(inPage), "cancel in a page: completed");
    spin(0.1);
    CHECK(inPage->pages.size() == 1 && inPage->status == ts_status_cancelled && inPage->completions == 1,
          "cancel in a page: no second page, one cancelled");

    // A new search while the cancelled one unwinds.
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return i == 0 ? [StubReply hang] : searchReply(r); });
    RunPtr old = search(host, engine, @"q");
    CHECK(requested(1), "replaced: request sent");
    host->cancel(old);
    RunPtr fresh = search(host, engine, @"qu");
    CHECK(ended(old) && ended(fresh), "replaced: both completed");
    CHECK(old->status == ts_status_cancelled && fresh->status == ts_status_ok, "replaced: cancelled and ok");
    CHECK(old->pages.empty() && fresh->pages.size() == 4, "replaced: only the new one's pages");
    spin(0.1);
    CHECK(old->completions == 1 && fresh->completions == 1, "replaced: once each");

    // The host drops its task.
    RunPtr dropped = search(host, engine, @"q");
    dropped->task = nullptr;
    CHECK(ended(dropped), "dropped task: completed");
    CHECK(dropped->status == ts_status_ok && dropped->pages.size() == 4, "dropped task: delivered");

    checkContract(host, "search cancel");
    CHECK(slotsBack(), "search cancel: slots back");
}

#pragma mark - Resolve

static void testResolve(void) {
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return catalogueReply(r); });
    SourceEngine engine = makeEngine(makeStubbedAPI());
    auto host = std::make_shared<Host>();

    RunPtr run = resolve(host, engine, {ref(ts_kind_track, @"123"), ref(ts_kind_album, @"77"),
                                         ref(ts_kind_playlist, @"pl-1"), ref(ts_kind_artist, @"9"),
                                         ref(ts_kind_query, @"seven")});
    CHECK(ended(run), "resolve: completed");
    CHECK(run->status == ts_status_ok && run->message.empty(), "resolve: ok, no message");
    NSArray *expected = @[@"123", @"1000", @"1001", @"1002", @"501", @"502", @"900", @"901",
                          @"1", @"2", @"3", @"4", @"5", @"6", @"7"];
    NSMutableArray *ids = [NSMutableArray array];
    for (NSString *location in run->locations) [ids addObject:location.lastPathComponent];
    CHECK([ids isEqualToArray:expected], "resolve: in order (%s)", [ids componentsJoinedByString:@" "].UTF8String);
    CHECK(run->tracks[@"tidal://track/1001"] != nil && run->tracks[@"tidal://track/7"] != nil,
          "resolve: the fetched tracks");
    CHECK(run->tracks[@"tidal://track/123"] == nil, "resolve: nothing known about a track never seen");
    CHECK(run->prepares == 1 && !run->prepareOnMain, "resolve: prepared once, off main");
    CHECK_EQ(run->preparesAtDone, 1, "resolve: prepared before the completion");

    RunPtr some = resolve(host, engine, {ref(ts_kind_track, @"1"), ref(ts_kind_track, @"bad"),
                                          ref(ts_kind_track, @"3")});
    CHECK(ended(some), "one bad: completed");
    CHECK(some->status == ts_status_ok && some->locations.count == 2, "one bad: the others resolved");
    CHECK(some->message == "1 of 3 items could not be resolved", "one bad: message (%s)", some->message.c_str());

    RunPtr bad = resolve(host, engine, {ref(ts_kind_track, @"bad"), ref(ts_kind_mix, @"m")});
    CHECK(ended(bad), "all bad: completed");
    CHECK(bad->status == ts_status_failed && bad->message.empty() && bad->prepares == 0, "all bad: failed");

    RunPtr nothing = resolve(host, engine, {ref(ts_kind_query, @"nothing")});
    CHECK(ended(nothing), "empty query result: completed");
    CHECK(nothing->status == ts_status_ok && nothing->locations.count == 0 && nothing->message.empty(),
          "empty query result: ok with no tracks");

    RunPtr none = resolve(host, engine, {});
    CHECK_EQ(none->completions, 0, "no refs: not answered inside the call");
    CHECK(ended(none, 1), "no refs: completed");
    CHECK_EQ(none->status, ts_status_ok, "no refs: ok");
    checkContract(host, "resolve");
}

// On the source's gate, and a track without a radio is said in those words.
static void testResolveRadio(void) {
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return catalogueReply(r); });
    SourceEngine engine = makeEngine(makeStubbedAPI());
    auto host = std::make_shared<Host>();
    RunPtr run = resolve(host, engine, {ref(ts_kind_mix, @"radio:track:31")});
    CHECK(ended(run), "radio: completed");
    CHECK(run->status == ts_status_ok && run->message.empty() && run->locations.count == 3, "radio: resolved");
    CHECK_STREQ(run->locations.firstObject, @"tidal://track/31", "radio: the seed first");
    CHECK_STREQ(run->tracks[@"tidal://track/32"].title, @"t32", "radio: with its tracks");

    // catalogueReply answers 404.
    RunPtr none = resolve(host, engine, {ref(ts_kind_mix, @"radio:track:99")});
    CHECK(ended(none), "no radio: completed");
    CHECK(none->status == ts_status_failed && none->message == "No radio for this track", "no radio: message (%s)",
          none->message.c_str());
    CHECK_EQ(none->prepares, 0, "no radio: nothing prepared");

    // A radio asks TIDAL, so a long rate limit refuses it.
    const NSUInteger before = requestCount();
    g_rateLimitDelay = 20;
    RunPtr limited = resolve(host, engine, {ref(ts_kind_mix, @"radio:track:31")});
    CHECK(ended(limited, 1), "radio while limited: completed");
    CHECK(limited->status == ts_status_rate_limited && requestCount() == before, "radio while limited: refused");
    g_rateLimitDelay = 0;

    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; });
    RunPtr flying = resolve(host, engine, {ref(ts_kind_mix, @"radio:track:31")});
    CHECK(waitUntil(5, ^BOOL { return requestCount() == 1 && [JLTidalAPI sourceRequestSlotsInUse] == 1; }),
          "radio: holds a source slot");
    CHECK_EQ([JLTidalAPI requestSlotsInUse], 0, "radio: and no shared slot");
    host->cancel(flying);
    CHECK(ended(flying, 1) && flying->status == ts_status_cancelled, "radio: cancelled");
    checkContract(host, "radio");
    CHECK(slotsBack(), "radio: slots back");
}

// A row still on screen keeps its info when the shared cache has moved on.
static void testSearchedTracksKept(void) {
    reset(^StubReply *(NSURLRequest *r, NSInteger i) {
        return [StubReply status:200 json:answer(queryValue(r.URL, @"types"), 10)];
    });
    NSObject *lock = [[NSObject alloc] init];
    const auto cache = std::make_shared<TrackCache>();
    Seeder seeder = ^(NSArray<JLTidalTrack *> *tracks) {
        ListOf<Track> listed;
        for (JLTidalTrack *track in tracks) listed.push_back(track.core);
        @synchronized (lock) { seedTracks(*cache, listed, kTrackCacheLimit); }
    };
    SourceEngine engine = makeEngine(makeStubbedAPI(), seeder);
    auto host = std::make_shared<Host>();
    RunPtr run = search(host, engine, @"q");
    CHECK(ended(run), "kept: search completed");
    NSMutableArray<JLTidalTrack *> *others = [NSMutableArray array];
    for (NSDictionary *item in trackItems(5000, 600)) {
        [others addObject:[[JLTidalTrack alloc] initWithDictionary:item]];
    }
    seeder(others);
    @synchronized (lock) { CHECK(!cache->contains("1"), "kept: the row left the shared cache"); }

    RunPtr row = resolve(host, engine, trackRefs());
    CHECK(ended(row), "kept: resolve completed");
    CHECK_EQ(row->tracks.count, 3u, "kept: every row's track is supplied (%lu)", (unsigned long)row->tracks.count);
    CHECK_STREQ(row->tracks[@"tidal://track/1"].title, @"t1", "kept: with its title");
    checkContract(host, "kept");
}

static void testResolveCancel(void) {
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; });
    SourceEngine engine = makeEngine(makeStubbedAPI());
    auto host = std::make_shared<Host>();
    RunPtr flying = resolve(host, engine, {ref(ts_kind_album, @"77")});
    CHECK(requested(1), "resolve cancel: request sent");
    host->cancel(flying);
    CHECK(ended(flying, 1), "resolve cancel: completed");
    spin(0.1);
    CHECK(flying->status == ts_status_cancelled && flying->completions == 1 && flying->prepares == 0,
          "resolve cancel: one cancelled, nothing prepared");

    // During the prepare: it is told to stop.
    RunPtr preparing = resolve(host, engine, trackRefs(), [](const StopCheck &shouldStop) {
        for (int i = 0; i < 500 && !shouldStop(); ++i) usleep(10000);
    });
    CHECK(waitUntil(5, ^BOOL { return preparing->preparing; }), "cancel in prepare: preparing");
    host->cancel(preparing);
    CHECK(ended(preparing, 1), "cancel in prepare: completed");
    CHECK(waitUntil(1, ^BOOL { return preparing->prepareLeft; }), "cancel in prepare: the worker stopped");
    spin(0.1);
    CHECK(preparing->status == ts_status_cancelled && preparing->completions == 1,
          "cancel in prepare: one cancelled");

    // A search and a resolve are two tasks.
    reset(^StubReply *(NSURLRequest *r, NSInteger i) {
        return [r.URL.path isEqualToString:@"/v1/search"] ? [StubReply hang] : catalogueReply(r);
    });
    RunPtr searching = search(host, engine, @"q");
    RunPtr resolving = resolve(host, engine, {ref(ts_kind_album, @"77")});
    host->cancel(searching);
    CHECK(ended(searching) && ended(resolving), "both: completed");
    CHECK(searching->status == ts_status_cancelled, "both: the search cancelled");
    CHECK(resolving->status == ts_status_ok && resolving->locations.count == 3, "both: the resolve unaffected");
    checkContract(host, "resolve cancel");
    CHECK(slotsBack(), "resolve cancel: slots back");
}

#pragma mark - Request gates

// The browser, lookups, sync and playback may hold every shared slot: a search
// and a resolve still go out, on the source's own gate.
static void testSharedGateFull(void) {
    reset(^StubReply *(NSURLRequest *r, NSInteger i) {
        return [r.URL.path hasPrefix:@"/v1/busy"] ? [StubReply hang] : catalogueReply(r);
    });
    JLTidalAPI *api = makeStubbedAPI();
    auto busy = std::make_shared<std::atomic<int>>(0);
    for (int i = 0; i < 4; ++i) {
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://api.tidal.com/v1/busy%d", i]];
        [api requestWithURL:url method:@"GET" completion:^(NSDictionary *json, NSError *error) { ++*busy; }];
    }
    CHECK(requested(4) && waitUntil(2, ^BOOL { return [JLTidalAPI requestSlotsInUse] == 4; }),
          "shared gate full: four slots held");
    SourceEngine engine = makeEngine(api);
    auto host = std::make_shared<Host>();
    RunPtr run = search(host, engine, @"q");
    RunPtr album = resolve(host, engine, {ref(ts_kind_album, @"77")});
    CHECK(ended(run) && ended(album), "shared gate full: search and resolve completed");
    CHECK(run->status == ts_status_ok && run->pages.size() == 4, "shared gate full: search results (%u, %zu pages)",
          run->status, run->pages.size());
    CHECK(album->status == ts_status_ok && album->locations.count == 3, "shared gate full: album resolved (%u)",
          album->status);
    CHECK_EQ([JLTidalAPI requestSlotsInUse], 4, "shared gate full: still the four, none taken by the source");
    CHECK(waitUntil(2, ^BOOL { return [JLTidalAPI sourceRequestSlotsInUse] == 0; }),
          "shared gate full: source slots back");
    CHECK_EQ(busy->load(), 0, "shared gate full: the four still hang");
    checkContract(host, "shared gate full");
    [StubURLProtocol releaseHungWithStatus:200 json:@{}];
    CHECK(waitUntil(5, ^BOOL { return busy->load() == 4; }), "shared gate full: the four answered");
    CHECK(slotsBack(), "shared gate full: slots back");
}

#pragma mark - The provider shell's guard

// SourceDelivery, which TidalSourceProvider.mm puts between the engine and
// the host's sink. The case it is for: search() or resolve() threw before the
// engine had a task, the failure is on its way to main, and the host cancels
// first. The shell's wiring (jl_source_task::cancel) needs the SDK and is not
// built here.
static void testSourceDelivery(void) {
    {
        SourceDelivery d;
        CHECK(d.mayPage(), "delivery: pages before anything");
        ts_status status = ts_status_failed;
        std::string message = "m";
        CHECK(d.complete(status, message), "delivery: the completion goes out");
        CHECK(status == ts_status_failed && message == "m", "delivery: unchanged without a cancel");
        CHECK(!d.mayPage(), "delivery: no page after the completion");
        ts_status again = ts_status_ok;
        std::string none;
        CHECK(!d.complete(again, none), "delivery: one completion");
        d.cancel();
        CHECK(!d.complete(again, none), "delivery: a cancel after the completion adds none");
    }
    {
        // The early throw: cancelled, twice, before the failure reached main.
        SourceDelivery d;
        d.cancel();
        d.cancel();
        CHECK(!d.mayPage(), "early throw: no page after a cancel");
        ts_status status = ts_status_failed;
        std::string message = "x";
        CHECK(d.complete(status, message), "early throw: one completion");
        CHECK(status == ts_status_cancelled && message.empty(), "early throw: said as cancelled (%u)", status);
        CHECK(!d.complete(status, message), "early throw: exactly once");
        CHECK(!d.mayPage(), "early throw: and no page after it");
    }
}

#pragma mark - Quit

// shutdown() waits for the prepare that runs and starts none that is queued.
static void testShutdownDrainsPrepare(void) {
    for (int cancelFirst = 0; cancelFirst < 2; ++cancelFirst) {
        reset(^StubReply *(NSURLRequest *r, NSInteger i) { return catalogueReply(r); });
        SourceEngine engine = makeEngine(makeStubbedAPI());
        auto host = std::make_shared<Host>();
        RunPtr running = resolve(host, engine, trackRefs(), [](const StopCheck &shouldStop) {
            for (int i = 0; i < 500 && !shouldStop(); ++i) usleep(10000);
            usleep(100000);  // the call it was in when told to stop
        });
        CHECK(waitUntil(5, ^BOOL { return running->preparing; }), "drain %d: preparing", cancelFirst);
        RunPtr queued = resolve(host, engine, trackRefs());
        spin(0.1);
        if (cancelFirst) host->cancel(running);
        CHECK(!running->prepareLeft, "drain %d: still preparing", cancelFirst);
        host->record(EventType::Quit, nullptr);
        engine.shutdown();
        CHECK(running->prepareLeft, "drain %d: shutdown waited for the prepare", cancelFirst);
        CHECK_EQ(queued->prepares, 0, "drain %d: the queued prepare never ran", cancelFirst);
        spin(0.2);
        CHECK(running->completions == 0 && queued->completions == 0, "drain %d: nothing delivered", cancelFirst);
        checkContract(host, "drain");
    }
}

// Last: the quit flag is process-wide and stays set.
static void testQuit(void) {
    reset(^StubReply *(NSURLRequest *r, NSInteger i) { return [StubReply hang]; });
    SourceEngine engine = makeEngine(makeStubbedAPI());
    auto host = std::make_shared<Host>();
    RunPtr searching = search(host, engine, @"q");
    RunPtr resolving = resolve(host, engine, {ref(ts_kind_album, @"77")});
    CHECK(requested(2), "quit: both running");
    host->record(EventType::Quit, nullptr);
    setQuitting();
    engine.shutdown();
    [StubURLProtocol releaseHungWithStatus:200 json:answer(@"TRACKS")];
    const NSUInteger before = requestCount();
    RunPtr after = search(host, engine, @"q");
    RunPtr afterResolve = resolve(host, engine, trackRefs());
    CHECK(after->task != nullptr && afterResolve->task != nullptr, "quit: a task all the same");
    after->task->cancel();
    spin(0.4);
    CHECK(searching->completions == 0 && searching->pages.empty() && resolving->completions == 0,
          "quit: nothing delivered");
    CHECK(after->completions == 0 && afterResolve->completions == 0 && afterResolve->prepares == 0,
          "quit: nothing for new tasks");
    CHECK_EQ(requestCount(), before, "quit: no request");
    checkContract(host, "quit");
}

int main(void) {
    @autoreleasepool {
        testSearchDelivers();
        testMissingKind();
        testLimits();
        testTotals();
        testNotSignedIn();
        testRateLimit();
        testSearchErrors();
        testUnauthorized();
        testSearchCancel();
        testResolve();
        testResolveRadio();
        testSearchedTracksKept();
        testResolveCancel();
        testSharedGateFull();
        testSourceDelivery();
        testShutdownDrainsPrepare();
        testQuit();
        CHECK(slotsBack(), "no slot left taken at the end");
    }
    return testHarnessFinish("SourceEngine");
}
