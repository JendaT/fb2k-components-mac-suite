//
//  PlayerTests.mm
//  foo_jl_tidal_mac
//
//  The scenarios of core/tidal/fb2k/tests/PlayerScenarios.h on what the
//  component registers with foobar2000, over the SDK, the real API client and
//  an NSURLProtocol for the network. The sign-in, the windows, the downloads
//  and the lookups are stand-ins. With a path the program writes the recorded
//  text there instead of comparing with it.
//

#include "../src/fb2k_sdk.h"
#include "tidal/fb2k/tests/PlayerScenarios.h"
#import "../src/API/TidalAPI.h"
#import "../src/API/TidalAPIPrivate.h"
#import "../src/API/TidalAPITesting.h"
#import "../src/Integration/SharedDashCache.h"
#import "../src/Services/TidalAuthService.h"
#import "../src/Services/TidalSharedServices.h"
#import "../src/UI/TidalBrowserController.h"
#import "../src/UI/TidalDownloadPanel.h"
#import "../src/UI/TidalPreferencesController.h"
#include "../../../shared/jl_source_api_v2.h"
#include "tidal/Arrival.h"
#include "tidal/TidalQuit.h"
#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalLookupService.h"
#include "tidal/fb2k/TidalSaver.h"
#include "tidal/fb2k/TidalTrackInfo.h"
#include "TestHarness.h"
#include <objc/runtime.h>

using namespace tidal;
using namespace tidal::player;

#pragma mark - Stand-ins

static std::atomic<bool> g_signedIn{true};

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
#pragma clang diagnostic ignored "-Wprotocol"
@implementation JLTidalAuthService
@dynamic state, session, userCode, verificationURL, errorMessage, browserSignInPending, browserExchangeInFlight, browserSignInMessage,
    lastRefreshAttempt;
+ (instancetype)shared {
    static JLTidalAuthService *const service = [[JLTidalAuthService alloc] init];
    return service;
}
- (BOOL)hasSession { return g_signedIn; }
- (BOOL)isAuthenticated { return g_signedIn; }
- (BOOL)lastRefreshWasTerminal { return NO; }
- (NSError *)lastRefreshError { return nil; }
- (void)loadStoredSession { world().line("[the stored session is loaded]"); }
- (void)ensureValidTokenWithCompletion:(void (^)(NSError *))completion { completion(nil); }
@end

@implementation JLTidalDownloadPanel
+ (void)install { world().line("[the downloads window follows]"); }
@end

@implementation JLTidalPreferencesController
@end
@implementation JLTidalBrowserController
@end
#pragma clang diagnostic pop

// The component asks for them here only to end them.
jl::tidal::LookupEngine &jl::tidal::lookupEngine() {
    world().line(isQuitting() ? "[the lookups end, quitting]" : "[the lookups end]");
    const TidalPlatform &platform = component().platform;
    static auto &engine = *new LookupEngine({.api = platform.api, .executor = platform.executor, .clock = platform.clock, .file = platform.lookupCacheFile});
    return engine;
}
jl::tidal::LibrarySaver &jl::tidal::librarySaver() {
    world().line("[the downloads end]");
    const TidalPlatform &platform = component().platform;
    static auto &saver = *new LibrarySaver({.api = platform.api, .streams = platform.services.streams, .dash = platform.dash, .executor = platform.executor});
    return saver;
}

#pragma mark - The network

static Net *g_net = nullptr;
static std::mutex g_searchMutex;
static std::string g_searchUrl;  // of the last search

/// Answers what the scenario has for the address, on the thread that loads.
@interface ScenarioProtocol : NSURLProtocol
@end
@implementation ScenarioProtocol {
    NSTimer *_look;
}
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    const std::string key = Net::keyOf(self.request.URL.absoluteString.UTF8String);
    if (key == "/v1/search") {
        const std::lock_guard lock(g_searchMutex);
        g_searchUrl = self.request.URL.absoluteString.UTF8String;
    }
    g_net->arrived(key);
    __weak ScenarioProtocol *weakSelf = self;
    _look = [NSTimer timerWithTimeInterval:0.002 repeats:YES block:^(NSTimer *) {
        ScenarioProtocol *me = weakSelf;
        if (!me) return;
        const auto answer = g_net->answer(key);
        if (!answer) return;
        [me stopLoading];
        NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:me.request.URL statusCode:answer->status HTTPVersion:@"HTTP/1.1" headerFields:@{}];
        [me.client URLProtocol:me didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        if (!answer->body.empty()) [me.client URLProtocol:me didLoadData:[NSData dataWithBytes:answer->body.data() length:answer->body.size()]];
        [me.client URLProtocolDidFinishLoading:me];
    }];
    [NSRunLoop.currentRunLoop addTimer:_look forMode:NSRunLoopCommonModes];
}
- (void)stopLoading {
    [_look invalidate];
    _look = nil;
}
@end

/// Every session from now on loads through ScenarioProtocol.
static void replaceNetwork(void) {
    for (NSString *name in @[@"defaultSessionConfiguration", @"ephemeralSessionConfiguration"]) {
        const Method method = class_getClassMethod(NSURLSessionConfiguration.class, NSSelectorFromString(name));
        using Make = NSURLSessionConfiguration *(*)(id, SEL);
        const Make original = reinterpret_cast<Make>(method_getImplementation(method));
        const SEL selector = method_getName(method);
        method_setImplementation(method, imp_implementationWithBlock(^(id type) {
            NSURLSessionConfiguration *configuration = original(type, selector);
            configuration.protocolClasses = @[ScenarioProtocol.class];
            return configuration;
        }));
    }
}

#pragma mark - foobar2000's window

struct Window : ui_control {
    void show_preferences(const GUID &page) override { world().line(std::string("preferences ") + pfc::print_guid(page).c_str()); }
    bool is_visible() override { return true; }
    void activate() override {}
    void hide() override {}
    bool override_status_text_create(service_ptr_t<ui_status_text_override> &) override { return false; }
};

#pragma mark - The rig

extern "C" foobar2000_client *foobar2000_get_interface(foobar2000_api *, void *);

struct MacRig final : Rig {
    foobar2000_client &client = *foobar2000_get_interface(&program(), nullptr);
    foobar2000_client &component() override { return client; }
    void setTick(jl::Millis tick) override { lookInterval = tick; }
    bool isDownloaded(const std::string &trackId, Quality quality) override { return sharedDashCache().cached(trackId, quality) != nullptr; }
    bool isKnown(const std::string &trackId) override { return sharedServices().streams.cachedTrack(trackId) != nullptr; }
    std::size_t stripReplayGain() override { return stripStoredReplayGain(); }
};

static service_ptr_t<initquit> startAndQuit(MacRig &rig) {
    for (const auto &own : registered<initquit>(rig.component())) return own;
    return {};
}

#pragma mark - SimPlaylist's side of the search source

static int g_completions = 0;

struct SearchSink : jl_search_sink {
    bool fails = false;
    void on_page(jl_entity_kind kind, const jl_entity_view *rows, size_t count, uint32_t total) override {
        World &w = world();
        w.line(std::string("page of ") + jl::jl_kind_name(kind) + ", total " + (total == jl::jl_total_unknown ? "unknown" : std::to_string(total)));
        for (size_t i = 0; i < count; ++i) {
            const jl_entity_view &r = rows[i];
            std::string line = std::string("  ") + jl::jl_kind_name(r.kind) + " " + r.id + " flags " + std::to_string(r.flags) + " at " + r.location + "#" +
                               std::to_string(r.subsong);
            for (const char *field : {r.title, r.subtitle, r.detail, r.isrc, r.badge, r.badge_note, r.artwork}) line += std::string(" | ") + field;
            w.line(line + " | " + jl::num::fixed(r.duration, 1) + (r.handle ? " with a handle" : ""));
        }
        if (fails) throw std::runtime_error("the list is gone");
    }
    void on_done(jl_source_status status, const char *message) override {
        world().line("done " + std::to_string(status) + " \"" + message + "\"");
        ++g_completions;
    }
};

struct ResolveNotify : jl_resolve_notify {
    std::function<void()> onGone;
    ~ResolveNotify() {
        if (onGone) onGone();
    }
    void on_resolved(jl_source_status status, metadb_handle_list_cref tracks, const char *message) override {
        std::string line = "resolved " + std::to_string(status) + " \"" + message + "\"";
        for (t_size i = 0; i < tracks.get_count(); ++i) line += std::string(" ") + tracks[i]->get_path();
        world().line(line);
        ++g_completions;
    }
};

/// Runs the main loop until `done`.
static bool spinUntil(bool (^done)(void), double seconds = 30) {
    NSDate *const end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!done()) {
        if (end.timeIntervalSinceNow <= 0) return false;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.005, true);
    }
    return true;
}

struct SourceHost {
    Host &h;
    service_ptr_t<jl_source_provider> source = registered<jl_source_provider>(h.rig.component()).at(0);

    void await(int before) {
        if (!spinUntil(^{ return g_completions > before; })) h.w.line("never completed");
    }
    jl_source_task::ptr startSearch(const char *words, uint32_t kinds = ~0u, bool fails = false) {
        h.say(std::string("search ") + (words[0] == '\xff' ? "what is no UTF-8" : words));
        const service_ptr_t<service_impl_t<SearchSink>> sink = new service_impl_t<SearchSink>();
        sink->fails = fails;
        const auto task = source->search({words, kinds, 10, 0}, sink);
        h.w.line("returned");
        return task;
    }
    void search(const char *words, uint32_t kinds = ~0u, bool fails = false) {
        const int before = g_completions;
        const auto task = startSearch(words, kinds, fails);
        await(before);
        h.asked();
    }
    jl_source_task::ptr startResolve(const std::vector<std::pair<jl_entity_kind, const char *>> &wanted, std::function<void()> onGone = nullptr) {
        std::vector<jl_entity_ref> refs;
        std::string all;
        for (const auto &[kind, id] : wanted) {
            refs.push_back({kind, id, "", 0});
            all += std::string(" ") + jl::jl_kind_name(kind) + " " + id;
        }
        h.say("resolve" + all);
        const service_ptr_t<service_impl_t<ResolveNotify>> notify = new service_impl_t<ResolveNotify>();
        notify->onGone = std::move(onGone);
        const auto task = source->resolve(refs.data(), refs.size(), notify);
        h.w.line("returned");
        return task;
    }
    void resolve(const std::vector<std::pair<jl_entity_kind, const char *>> &wanted) {
        const int before = g_completions;
        const auto task = startResolve(wanted);
        await(before);
        h.asked();
    }
};

static const char *const kSearchAnswer = R"({"tracks":{"totalNumberOfItems":120,"items":[
    {"id":1700,"title":"Row","version":"Mix","duration":61,"isrc":"QZAB12400002","explicit":true,"audioQuality":"HI_RES_LOSSLESS","replayGain":-3,
     "artist":{"id":8,"name":"Cy"},"album":{"id":71700,"title":"Rows","cover":"aa-bb","releaseDate":"2021-05-06"}},
    {"id":1701,"title":"Not here","duration":5,"allowStreaming":false}]},
    "albums":{"totalNumberOfItems":1,"items":[{"id":71700,"title":"Rows","numberOfTracks":2,"releaseDate":"2021-05-06","artist":{"id":8,"name":"Cy"}}]},
    "artists":{"items":[{"id":8,"name":"Cy"}]}})";

static const std::vector<Scenario> &sourceScenarios() {
    static const std::vector<Scenario> all = {
        {"source: what it is",
         [](Host &h) {
             SourceHost s{h};
             pfc::string8 name, reason = "?";
             s.source->get_name(name);
             h.w.line(std::string(pfc::print_guid(s.source->get_guid()).c_str()) + " " + name.c_str() + ", can " + std::to_string(s.source->get_capabilities()) +
                      ", kinds " + std::to_string(s.source->get_kinds()));
             h.w.line("context " + std::to_string(s.source->natural_context(jl_kind_track)) + std::to_string(s.source->natural_context(jl_kind_album)) + ", waits " +
                      std::to_string(s.source->debounce_ms()) + " " + std::to_string(s.source->search_deadline_ms()) + " " +
                      std::to_string(s.source->resolve_deadline_ms()));
             h.w.line("state " + std::to_string(s.source->get_state(reason)) + " \"" + reason.c_str() + "\"");
             g_signedIn = false;
             h.w.line("signed out: state " + std::to_string(s.source->get_state(reason)) + " \"" + reason.c_str() + "\"");
             s.search("lamp");
             g_signedIn = true;
             s.source->open_settings();
         }},
        {"source: a search that is cancelled",
         [](Host &h) {
             SourceHost s{h};
             h.rig.net.hold("/v1/search", true);
             const int before = g_completions;
             const auto task = s.startSearch("lamp", jl::jl_kind_bit(jl_kind_track));
             h.awaitAsked("/v1/search");
             task->cancel();
             task->cancel();
             s.await(before);
             task->cancel();
             h.asked();
         }},
        {"source: search",
         [](Host &h) {
             SourceHost s{h};
             h.answer("/v1/search", kSearchAnswer);
             // Kind by kind: together they take two requests at once.
             for (const jl_entity_kind kind : {jl_kind_track, jl_kind_album, jl_kind_artist, jl_kind_playlist}) s.search("lamp", jl::jl_kind_bit(kind));
             s.search("lamp", jl::jl_kind_bit(jl_kind_artist), true);
             s.search("\xff\xfe");
             h.answer("/v1/search", "", 404);
             s.search("gone");
         }},
        {"source: resolve",
         [](Host &h) {
             SourceHost s{h};
             h.store("tidal://track/1701", "Stored before");
             // From the rows of the last search, one track twice, one nobody knows.
             s.resolve({{jl_kind_track, "1700"}, {jl_kind_track, "1701"}, {jl_kind_track, "1700"}, {jl_kind_track, "1799"}});
             h.answer("/v1/albums/71710/tracks",
                      R"({"totalNumberOfItems":2,"items":[{"id":1710,"title":"One","trackNumber":1,"duration":3,"album":{"id":71710,"title":"Pair"}},)"
                      R"({"id":1711,"title":"Two","trackNumber":2,"duration":4,"album":{"id":71710,"title":"Pair"}}]})");
             h.answer("/v1/albums/71710", R"({"id":71710,"title":"Pair","artist":{"id":9,"name":"Dee"}})");
             s.resolve({{jl_kind_album, "71710"}});
             const int soFar = g_completions;
             s.startResolve({{jl_kind_album, "71711"}});  // no such album
             s.await(soFar);
             h.forgetAsked();
             s.resolve({});
             const int before = g_completions;
             const auto task = s.startResolve({{jl_kind_track, "1700"}});
             task->cancel();
             s.await(before);
             h.w.stored.clear();
             h.w.hintFailure = "no hints today";
             s.resolve({{jl_kind_track, "1700"}});
             h.forgetAsked();
         }},
        {"source: what stands beside a track",
         [](Host &h) {
             SourceHost s{h};
             jl_source_provider_v2::ptr v2;
             h.w.line(s.source->service_query_t(v2) ? "v2" : "v1");
             for (const char *path : {"tidal://track/1700", "tidal://track/1799", "/music/a.flac"}) {
                 for (const jl::jl_relation relation : {jl::jl_relation_radio, jl::jl_relation_album, jl::jl_relation_artist, static_cast<jl::jl_relation>(9)}) {
                     jl_entity_kind kind = jl_kind_query;
                     pfc::string8 id = "-";
                     const bool found = v2->related(path, 0, relation, kind, id);
                     h.w.line(std::string(path) + " " + std::to_string(relation) + ": " + (found ? "yes " : "no ") + jl::jl_kind_name(kind) + " " + id.c_str());
                 }
             }
             h.w.line(std::string("no path: ") + ([&] {
                          jl_entity_kind kind = jl_kind_query;
                          pfc::string8 id;
                          return v2->related(nullptr, 0, jl::jl_relation_radio, kind, id);
                      }() ? "yes" : "no"));
         }},
    };
    return all;
}

#pragma mark - Beyond the recording

// What the host gave is let go on the main thread, also when the worker is
// still busy with a resolve that was cancelled.
static void testCancelWhilePreparing(MacRig &rig) {
    Host h(rig);
    SourceHost s{h};
    struct Shared {
        std::atomic<bool> isBusy{false}, isHeld{true}, isGone{false}, wentOnMain{false};
    };
    const auto shared = std::make_shared<Shared>();
    h.w.onHints = [shared] {
        shared->isBusy = true;
        while (shared->isHeld) std::this_thread::sleep_for(std::chrono::milliseconds(1));
    };
    const int before = g_completions;
    {
        const auto task = s.startResolve({{jl_kind_track, "1700"}}, [shared] {
            shared->wentOnMain = world().onMain();
            shared->isGone = true;
        });
        CHECK(spinUntil(^{ return shared->isBusy.load(); }), "the worker prepares");
        task->cancel();
        s.await(before);
    }
    CHECK(spinUntil(^{ return shared->isGone.load(); }, 5), "the sink goes while the worker is busy");
    shared->isHeld = false;
    CHECK(spinUntil(^{ return shared->isGone.load(); }), "the sink goes");
    CHECK(shared->wentOnMain, "on the main thread");
    CHECK_EQ(g_completions, before + 1, "completed once");
    CHECK(h.w.written.find("resolved 1 \"\"\n") != std::string::npos, "as cancelled: %s", h.w.written.c_str());
}

static void testSearchWithByteOrderMark(MacRig &rig) {
    Host h(rig);
    SourceHost s{h};
    s.search("\xEF\xBB\xBFlamp", jl::jl_kind_bit(jl_kind_track));
    const std::lock_guard lock(g_searchMutex);
    CHECK(g_searchUrl.find("query=lamp") != std::string::npos, "sent without the mark: %s", g_searchUrl.c_str());
}

static void testCoverIdBeyondHex(MacRig &rig) {
    Host h(rig);
    h.track("1520", 1, R"("title":"T","album":{"id":71520,"title":"A","cover":"abc-xyz9"})");
    h.answer("https://resources.tidal.com/images/abc/xyz9/640x640.jpg", "a picture");
    h.art("tidal://track/1520");
    CHECK(h.w.written.find("cover \"a picture\"") != std::string::npos, "%s", h.w.written.c_str());
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        replaceNetwork();
        MacRig rig;
        g_net = &rig.net;
        startProgram(rig.component());
        program().add(ui_control::class_guid, new service_impl_t<Window>());
        rig.component().services_init(true);
        [[JLTidalAPI shared] updateSession:[[JLTidalSession alloc] initWithAccessToken:@"test-access" refreshToken:@"test-refresh" expiresIn:3600
                                                                                userId:@"1" username:nil countryCode:@"US"]];

        std::vector<Scenario> all{{"start", [](Host &h) {
                                       TidalConfig::setDebugLoggingEnabled(true);
                                       startAndQuit(static_cast<MacRig &>(h.rig))->on_init();
                                       g_signedIn = false;
                                       startAndQuit(static_cast<MacRig &>(h.rig))->on_init();
                                       g_signedIn = true;
                                   }}};
        all.insert(all.end(), scenarios().begin(), scenarios().end());
        all.insert(all.end(), sourceScenarios().begin(), sourceScenarios().end());
        all.push_back({"quit", [](Host &h) {
                           SourceHost s{h};
                           const auto before = s.startSearch("unanswered");
                           h.say("quit");
                           startAndQuit(static_cast<MacRig &>(h.rig))->on_quit();
                           const auto after = s.startSearch("too late");
                           spinUntil(^{ return false; }, 0.1);
                           after->cancel();
                           h.forgetAsked();
                           h.open("tidal://track/1001");
                           h.w.line(isQuitting() ? "quitting" : "not quitting");
                       }});

        std::ofstream record;
        if (argc > 1) {
            record.open(argv[1], std::ios::binary);
            record << "# What the component does with TIDAL tracks in foobar2000, scenario by scenario.\n"
                      "# See ../../fb2k/tests/PlayerScenarios.h. Recorded, never edited.\n";
        }
        const auto recorded = readRecorded(JL_FIXTURES "/player_scenarios.txt");
        for (const Scenario &scenario : all) {
            @autoreleasepool {
                if (argc == 1 && std::string_view(scenario.name) == "quit") {
                    testCancelWhilePreparing(rig);
                    testSearchWithByteOrderMark(rig);
                    testCoverIdBeyondHex(rig);
                    const std::string said = saidOfSignedAddresses(rig);
                    CHECK(said == kSaidOfSignedAddresses, "%s", said.c_str());
                }
                if (argc > 1) {
                    (void)difference(rig, scenario, {});
                    record << "== " << scenario.name << "\n" << world().written << std::flush;
                    continue;
                }
                const auto found = recorded.find(scenario.name);
                CHECK(found != recorded.end(), "%s: recorded", scenario.name);
                if (found == recorded.end()) continue;
                const std::string different = difference(rig, scenario, found->second);
                CHECK(different.empty(), "%s", different.c_str());
            }
        }
        if (argc == 1) CHECK_EQ(recorded.size(), all.size(), "every scenario recorded");
        fflush(stdout);
    }
    return testHarnessFinish("Player");
}
