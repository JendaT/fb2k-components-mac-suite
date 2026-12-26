// The component's start, its end and its covers, on stand-ins.

#include "ServiceHarness.h"
#include "common/tests/Check.h"
#include "tidal/Arrival.h"
#include "tidal/TidalComponent.h"
#include "tidal/TidalQuit.h"

using namespace jl;
using namespace jl::tidal;

namespace {

struct Harness : ServiceHarness {
    LogCapture log;
    std::vector<std::string> steps;
    bool isAuthenticated = true;
    RefreshOutcome lastRefresh;
    std::shared_ptr<Clock> clock{executor, &executor->clock()};
    TidalServices services{api, executor, clock, std::make_shared<StreamCache>(),
                           StreamHost{.ensureValidToken = [](const std::function<void(const std::optional<Failure> &)> &done) { done(std::nullopt); },
                                      .preferredQuality = [] { return Quality::High; },
                                      .isDashEnabled = [] { return true; }},
                           hasSession()};
    DashCache dash{DashServices{http, executor, clock}};
    TidalComponent component{TidalPlatform{.api = api,
                                           .services = services,
                                           .dash = dash,
                                           .coverHttp = http,
                                           .executor = executor,
                                           .clock = clock,
                                           .syncMapFile = {},
                                           .lookupCacheFile = {},
                                           .downloadHttp = http,
                                           .files = {},
                                           .processes = {},
                                           .temporaryFolder = {},
                                           .comesBefore = {},
                                           .hasSession = hasSession(),
                                           .isAuthenticated = [this] { return isAuthenticated; },
                                           .lastRefresh = [this] { return lastRefresh; },
                                           .rateLimitDelay = [] { return 0.0; },
                                           .loadStoredSession = step("session"),
                                           .openDownloads = step("downloads"),
                                           .endLookups = step("end of lookups"),
                                           .closeClient = [this] { step("close")(); api.close(); },
                                           .endDownloads = step("end of downloads")}};

    /// Written down with what was logged before it.
    Task step(std::string name) {
        return [this, name] {
            takeLines();
            steps.push_back(name + (isQuitting() ? ", quitting" : ""));
        };
    }
    void takeLines() {
        for (std::string &line : takeLog({"Component", "StreamResolver shutdown"})) steps.push_back("log " + line);
    }
    std::string takeSteps() {
        takeLines();
        return text::join(std::exchange(steps, {}), " / ");
    }

    // MARK: Covers

    int looks = 0;
    int abortAt = 0;
    /// Every look at the abort lets one request have its answer.
    std::string cover(const std::string &trackId, bool isAnswered = true) {
        looks = 0;
        const CoverStore::Answer answer = component.covers.coverOfTrack(trackId, [this, isAnswered] {
            ++looks;
            settle();
            if (isAnswered) http->deliver();
            return looks == abortAt;
        });
        if (answer.wasAborted) return "aborted";
        return answer.image ? std::string(answer.image->begin(), answer.image->end()) : "none";
    }
    void know(const std::string &id, const OptionalText &coverId) {
        Track track;
        track.id = id;
        track.title = "t";
        track.coverId = coverId;
        services.streams.seedTracks({std::make_shared<const Track>(track)});
    }
    std::string lastLine() {
        const auto lines = takeLog({"TidalAlbumArtExtractor: ", "Invalid"});
        return lines.empty() ? "" : lines.back();
    }

    Harness() { lookInterval = Millis(1); }
    ~Harness() {
        lookInterval = Millis(100);
        quittingFlag() = false;
    }
};

struct Completion {
    int calls = 0;
    ts_status status = ts_status_ok;
    SourceSearchSink sink() {
        return {.page = [](ts_kind, const std::vector<TidalEntityView> &, uint32_t) {},
                .done = [this](ts_status s, const std::string &) { ++calls; status = s; }};
    }
};

}

TEST(start) {
    Harness h;
    h.component.start();
    CHECK_EQ(h.takeSteps(), "session / downloads / log Component loaded (authenticated)");
    h.isAuthenticated = false;
    h.component.start();
    CHECK_EQ(h.takeSteps(), "session / downloads / log Component loaded (not authenticated - configure in Preferences)");
}

// The searches end silently, before anything else; the console goes last.
TEST(quit) {
    Harness h;
    Completion before;
    h.component.sourceEngine().search("q", 1u << ts_kind_track, 10, before.sink());
    h.settle();
    CHECK_EQ(h.http->waiting(), 1u);
    h.component.quit();
    CHECK_EQ(h.takeSteps(), "log Component unloading / end of lookups, quitting / close, quitting / log StreamResolver shutdown / end of downloads, quitting");
    logInfo("Component gone");
    CHECK_EQ(h.takeSteps(), "");
    h.answerAll();
    CHECK_EQ(before.calls, 0);

    // Nothing is kept or asked any more.
    const std::size_t sent = h.sent();
    h.dash.prefetch({.id = "1", .mediaTemplate = "https://cdn.example/$Number$.mp4", .segmentCount = 2});
    SharedOutcome<Track> track;
    h.services.streams.fetchTrack("5", track.done());
    h.answerAll();
    CHECK_EQ(h.sent(), sent);
}

TEST(quitWithoutASearch) {
    Harness h;
    h.component.quit();
    CHECK_EQ(h.takeSteps(), "log Component unloading / end of lookups, quitting / close, quitting / log StreamResolver shutdown / end of downloads, quitting");
}

TEST(stateOfTheSource) {
    Harness h;
    SourceEngine &engine = h.component.sourceEngine();
    CHECK(&engine == &h.component.sourceEngine());
    CHECK(engine.state() == ts_state_ready);
    h.lastRefresh.error = "offline";
    CHECK(engine.state() == ts_state_ready);
    h.lastRefresh.wasTerminal = true;
    CHECK(engine.state() == ts_state_signed_out);
}

TEST(coversAreKept) {
    Harness h;
    h.http->setAnswer([](const HttpRequest &) { return FakeHttp::text(200, "jpeg"); });
    h.know("1", "ab-cd");
    h.know("2", "ab-cd");
    CHECK_EQ(h.cover("1"), "jpeg");
    CHECK_EQ(h.lastLine(), "TidalAlbumArtExtractor: got image data, 4 bytes");
    CHECK_EQ(h.sent(), 1u);
    const HttpRequest asked = h.http->requests().at(0);
    CHECK_EQ(asked.url, "https://resources.tidal.com/images/ab/cd/640x640.jpg");
    CHECK(asked.idleTimeout == kCoverIdleTimeout && asked.totalTimeout == kCoverTotalTimeout);
    CHECK_EQ(h.cover("2"), "jpeg");
    CHECK_EQ(h.lastLine(), "TidalAlbumArtExtractor: raw-data cache hit for cover ab-cd");
    CHECK_EQ(h.sent(), 1u);
    h.know("3", "abc-xyz9");  // not only hex digits
    CHECK_EQ(h.cover("3"), "jpeg");
    CHECK_EQ(h.http->requests().back().url, "https://resources.tidal.com/images/abc/xyz9/640x640.jpg");
}

TEST(noCover) {
    Harness h;
    h.know("1", std::nullopt);
    CHECK_EQ(h.cover("1"), "none");
    CHECK_EQ(h.lastLine(), "TidalAlbumArtExtractor: no coverID in track metadata");
    h.know("2", "../x");
    CHECK_EQ(h.cover("2"), "none");
    CHECK_EQ(h.lastLine(), "Invalid cover ID rejected: ../x");
    CHECK_EQ(h.sent(), 0u);
    CHECK_EQ(h.cover("3"), "none");  // TIDAL has no such track
    CHECK_EQ(h.lastLine(), "TidalAlbumArtExtractor: metadata fetch failed");

    // An answer without an image isn't kept.
    h.know("4", "ab");
    for (const HttpResponse &bad : {FakeHttp::text(404, "sorry"), FakeHttp::text(200, "")}) {
        h.http->setAnswer([bad](const HttpRequest &) { return bad; });
        CHECK_EQ(h.cover("4"), "none");
        CHECK_EQ(h.lastLine(), "TidalAlbumArtExtractor: download failed or empty response");
    }
    h.http->setAnswer([](const HttpRequest &) { return Error{ErrorKind::Unreachable, 0, ""}; });
    CHECK_EQ(h.cover("4"), "none");
    CHECK_EQ(h.sent(), 4u);
}

TEST(coversTheUserDoesNotWaitFor) {
    Harness h;
    h.know("1", "ab");
    h.abortAt = 3;
    CHECK_EQ(h.cover("1", false), "aborted");
    CHECK_EQ(h.lastLine(), "TidalAlbumArtExtractor: aborted during download");
    CHECK_EQ(h.cover("2", false), "aborted");
    CHECK_EQ(h.lastLine(), "TidalAlbumArtExtractor: aborted during metadata fetch");
    h.abortAt = 0;
    CHECK_EQ(h.cover("1", false), "none");
    CHECK_EQ(h.lastLine(), "TidalAlbumArtExtractor: download timed out");
    CHECK_EQ(h.looks, 151);
    CHECK_EQ(h.cover("3", false), "none");
    CHECK_EQ(h.lastLine(), "TidalAlbumArtExtractor: metadata fetch timed out");
    CHECK_EQ(h.looks, 101);
}
