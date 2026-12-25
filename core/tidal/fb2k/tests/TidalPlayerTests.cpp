//
//  TidalPlayerTests.cpp
//
//  The scenarios of PlayerScenarios.h on what the component registers with
//  foobar2000, with real threads and a made-up TIDAL. Then a resolve of the
//  search source, whose services are the platform's.
//

#include "PlayerScenarios.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "tidal/Arrival.h"
#include "tidal/TidalQuit.h"
#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalMenuActions.h"
#include "tidal/fb2k/TidalSources.h"
#include "tidal/fb2k/TidalTrackInfo.h"
#include "tidal/tests/ThreadExecutor.h"

// What the SDK calls of foobar2000's shared.dll here; the linker takes these in place of the DLL's.
static HANDLE __stdcall infiniteWait() {
    static const HANDLE never = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    return never;
}
static void *beginCall(void *tracker, const char *) { return tracker; }
static void endCall(void *) {}
static int __stdcall compareNames(const char *a, t_size lengthA, const char *b, t_size lengthB) {
    return pfc::stricmp_ascii_ex(a, lengthA, b, lengthB);
}
extern "C" void *const __imp_GetInfiniteWaitEvent = reinterpret_cast<void *>(infiniteWait);
extern "C" void *const __imp_stricmp_utf8_ex = reinterpret_cast<void *>(compareNames);
extern "C" void *const beginCallImport __asm__("__imp_??0uCallStackTracker@@QEAA@PEBD@Z") = reinterpret_cast<void *>(beginCall);
extern "C" void *const endCallImport __asm__("__imp_??1uCallStackTracker@@QEAA@XZ") = reinterpret_cast<void *>(endCall);
extern "C" foobar2000_client *_cdecl foobar2000_get_interface(foobar2000_api *, HINSTANCE);

using namespace jl;
using namespace jl::tidal;
using namespace jl::tidal::player;

namespace {

struct TestRig final : Rig {
    foobar2000_client &client = *foobar2000_get_interface(&program(), nullptr);
    foobar2000_client &component() override { return client; }
    void setTick(Millis tick) override { lookInterval = tick; }
    bool isDownloaded(const std::string &trackId, Quality quality) override {
        return tidal::component().platform.dash.cached(trackId, quality) != nullptr;
    }
    bool isKnown(const std::string &trackId) override { return tidal::component().platform.services.streams.cachedTrack(trackId) != nullptr; }
    std::size_t stripReplayGain() override { return stripStoredReplayGain(); }
};
// These outlive every thread.
TestRig &rig() {
    static TestRig &r = *new TestRig;
    return r;
}
const std::shared_ptr<ThreadExecutor> &executor() {
    static auto &e = *new std::shared_ptr<ThreadExecutor>(std::make_shared<ThreadExecutor>());
    return e;
}
bool isSignedIn = true;

struct RealClock final : Clock {
    WallTime wall() const override { return std::chrono::time_point_cast<WallTime::duration>(std::chrono::system_clock::now()); }
    MonoTime awake() const override { return std::chrono::duration_cast<MonoTime>(std::chrono::steady_clock::now().time_since_epoch()); }
    MonoTime continuous() const override { return awake(); }
};

/// Asks Net, on a thread for each request.
struct NetHttp final : HttpClient {
    static Result<HttpResponse> ask(const std::string &key, const std::function<bool()> &isCancelled) {
        while (!isCancelled()) {
            if (const auto answer = rig().net.answer(key)) return FakeHttp::text(answer->status, answer->body);
            std::this_thread::sleep_for(std::chrono::milliseconds(2));
        }
        return Error{ErrorKind::Cancelled, 0, "cancelled"};
    }
    void send(HttpRequest request, CancelToken cancel, HttpDone done) override {
        const std::string key = Net::keyOf(request.url);
        if (!cancel.cancelled()) rig().net.arrived(key);
        std::thread([key, cancel, done = std::move(done)] { done(ask(key, [&] { return cancel.cancelled(); })); }).detach();
    }
    Result<HttpResponse> sendAndWait(HttpRequest request, const std::function<bool()> &aborted) override {
        const std::string key = Net::keyOf(request.url);
        rig().net.arrived(key);
        return ask(key, [&] { return aborted && aborted(); });
    }
};

const ApiClient &api() {
    static const ApiClient &client = *[] {
        auto *const made = new ApiClient(ApiServices{.http = std::make_shared<NetHttp>(),
                                                     .executor = executor(),
                                                     .clock = std::make_shared<RealClock>(),
                                                     .limiter = std::make_shared<RateLimiter>(),
                                                     .gates = std::make_shared<ApiGates>()});
        Session session;
        session.accessToken = "test-access";
        session.refreshToken = "test-refresh";
        session.expiry = std::chrono::time_point_cast<WallTime::duration>(std::chrono::system_clock::now() + std::chrono::hours(1));
        session.userId = "1";
        session.countryCode = "US";
        made->setSession(session);
        return made;
    }();
    return client;
}

const std::map<std::string, std::vector<std::string>> &recorded() {
    static const auto all = readRecorded(JL_FIXTURES "/player_scenarios.txt");
    return all;
}
void compare(const Scenario &scenario) {
    const auto found = recorded().find(scenario.name);
    CHECK_EQ(found == recorded().end() ? std::string(scenario.name) + " isn't recorded" : difference(rig(), scenario, found->second), "");
}

void begin() {
    static const bool begun = [] {
        startProgram(rig().component());
        rig().component().services_init(true);
        return true;
    }();
    (void)begun;
}

initquit::ptr startAndQuit() { return registered<initquit>(rig().component()).at(0); }

}

JL_COMPONENT_BEGIN(tidal)
void copyTextToClipboard(const std::string &) {}
void showMessage(std::string_view, const std::string &) {}
bool confirmSync(std::string_view, const std::string &) { return false; }

TidalPlatform tidalPlatform() {
    const auto clock = std::make_shared<RealClock>();
    const auto http = std::make_shared<NetHttp>();
    static const auto &services = *new TidalServices(
        api(), executor(), clock, std::make_shared<StreamCache>(),
        StreamHost{.ensureValidToken = [](const std::function<void(const std::optional<Failure> &)> &done) { done(std::nullopt); },
                   .preferredQuality = [] { return TidalConfig::getPreferredQuality(); },
                   .isDashEnabled = [] { return TidalConfig::isDASHEnabled(); }},
        [] { return isSignedIn; });
    static auto &dash = *new DashCache(DashServices{http, executor(), clock});
    const auto says = [](const char *what) { return [what] { world().line(std::string("[") + what + "]"); }; };
    return {.api = api(),
            .services = services,
            .dash = dash,
            .coverHttp = http,
            .executor = executor(),
            .clock = clock,
            .syncMapFile = {},
            .hasSession = [] { return isSignedIn; },
            .isAuthenticated = [] { return isSignedIn; },
            .lastRefresh = [] { return RefreshOutcome{}; },
            .rateLimitDelay = [] { return 0.0; },
            .loadStoredSession = says("the stored session is loaded"),
            .openDownloads = says("the downloads window follows"),
            .endLookups = says("the lookups end"),
            .closeClient = [] { api().close(); },
            .endDownloads = says("the downloads end")};
}
JL_COMPONENT_END

TEST(aStart) {
    begin();
    compare({"start", [](Host &) {
                 TidalConfig::setDebugLoggingEnabled(true);
                 startAndQuit()->on_init();
                 isSignedIn = false;
                 startAndQuit()->on_init();
                 isSignedIn = true;
             }});
}

TEST(bScenarios) {
    begin();
    for (const Scenario &scenario : scenarios()) compare(scenario);
    std::size_t shared = 0;
    for (const auto &[name, lines] : recorded()) shared += !name.starts_with(kSource) && name != "start" && name != "quit";
    CHECK_EQ(scenarios().size(), shared);
}

TEST(cResolve) {
    begin();
    Host h(rig());
    h.track("1902", 5);
    h.readInfo("tidal://track/1902");  // known from now on
    h.store("tidal://track/1901", "Stored before");
    Track row;
    row.id = "1900";
    row.title = "Row";
    row.duration = 3;
    const ResolvedTracks tracks{{"tidal://track/1900", "tidal://track/1901", "tidal://track/1900", "tidal://track/1902", "tidal://track/1903"},
                                {{"tidal://track/1900", std::make_shared<const Track>(row)}}};
    const auto say = [&h](ts_status status, metadb_handle_list_cref got, const std::string &message) {
        std::string line = "resolved " + std::to_string(status) + " \"" + message + "\"";
        for (t_size i = 0; i < got.get_count(); ++i) line += std::string(" ") + got[i]->get_path();
        h.w.line(line);
    };
    const auto run = [&](bool isCancelled, bool isStopped) {
        h.w.written.clear();
        const auto resolve = std::make_shared<TidalResolve>(say);
        resolve->prepare()(tracks, [=] { return isStopped; });
        if (isCancelled) resolve->cancel();
        resolve->done(ts_status_ok, "");
        resolve->done(ts_status_ok, "again");
        return h.w.written;
    };
    CHECK_EQ(run(false, false),
             "  hint for tidal://track/1900, fresh, no size\n"
             "    length 3.000\n"
             "    TITLE=Row\n"
             "    <TIDAL_TRACK_ID> 1900\n"
             "  hint for tidal://track/1902, fresh, no size\n"
             "    length 5.000\n"
             "    TITLE=T 1902\n"
             "    <TIDAL_TRACK_ID> 1902\n"
             "  hints done\n"
             "  resolved 0 \"\" tidal://track/1900 tidal://track/1901 tidal://track/1900 tidal://track/1902 tidal://track/1903\n"
             "  reads the info of tidal://track/1903, type 0 flags 19\n");
    CHECK_EQ(run(true, false), "  resolved 1 \"\"\n");
    CHECK_EQ(run(false, true), "  resolved 0 \"\"\n");
    h.w.hintFailure = "no hints today";
    CHECK_EQ(run(false, false), "  log E TIDAL source: preparing tracks failed: no hints today\n  resolved 2 \"\"\n");

    // After a cancel the worker may hold its part longer than anyone.
    h.w.hintFailure = "";
    h.w.written.clear();
    auto sink = std::make_shared<int>();
    const std::weak_ptr<int> hostsSink = sink;
    auto cancelled = std::make_shared<TidalResolve>([say, sink = std::move(sink)](ts_status status, metadb_handle_list_cref got, const std::string &message) {
        say(status, got, message);
    });
    const ResolvePrepare worker = cancelled->prepare();
    cancelled->cancel();
    cancelled->done(ts_status_ok, "");
    cancelled.reset();
    CHECK(hostsSink.expired());
    worker(tracks, [] { return false; });
    CHECK_EQ(h.w.written, "  resolved 1 \"\"\n");

    CHECK(relatedToTrack(ts_relation_radio, "tidal://track/1902"));
    CHECK(!relatedToTrack(ts_relation_radio, nullptr));
    CHECK(!relatedToTrack(ts_relation_album, "/music/a.flac"));
}

TEST(textOfTheHost) {
    CHECK_EQ(textFromHost("\xEF\xBB\xBFlamp \xC3\xA9"), "lamp \xC3\xA9");
    CHECK_EQ(textFromHost("\xFF\xFE"), "");
    CHECK_EQ(textFromHost(""), "");
    CHECK_EQ(textFromHost(nullptr), "");
}

TEST(dQuit) {
    begin();
    Host h(rig());
    int answers = 0;
    component().sourceEngine().search("unanswered", 1u << ts_kind_track, 10,
                                      {.page = [&](ts_kind, const std::vector<TidalEntityView> &, uint32_t) { ++answers; },
                                       .done = [&](ts_status, const std::string &) { ++answers; }});
    startAndQuit()->on_quit();
    CHECK_EQ(h.w.written, "  log Component unloading\n  [the lookups end]\n  log StreamResolver shutdown\n  [the downloads end]\n");
    CHECK(isQuitting());
    executor()->spinUntil([] { return false; }, Millis(100));
    CHECK_EQ(answers, 0);
}
