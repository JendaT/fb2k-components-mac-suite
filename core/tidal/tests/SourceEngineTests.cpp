// The search source over the real services and client. A recorder turns every callback into an event of
// common/SourceTypes.h, and each case checks that the source contract holds: one completion per task, last, on main,
// never inside a call, no page after a cancel, no row over the limit, nothing after quitting.

#include "ServiceHarness.h"
#include "common/SourceTypes.h"
#include "common/tests/Check.h"
#include "tidal/MetadataSeed.h"
#include "tidal/SourceEngine.h"
#include "tidal/TidalQuit.h"

using namespace jl;
using namespace jl::tidal;
using source_contract::Event;
using source_contract::EventType;

namespace {

constexpr std::uint32_t bit(ts_kind kind) { return 1u << kind; }
constexpr std::uint32_t kAllKinds = bit(ts_kind_track) | bit(ts_kind_album) | bit(ts_kind_artist) | bit(ts_kind_playlist);

std::string block(const std::string &items, int total) {
    return "{\"items\":" + items + (total < 0 ? "" : ",\"totalNumberOfItems\":" + std::to_string(total)) + "}";
}

std::string answerFor(const std::string &types, int tracks = 2, int trackTotal = 40) {
    std::vector<std::string> blocks;
    if (hasType(types, "TRACKS")) blocks.push_back("\"tracks\":" + block(trackItems(1, tracks), trackTotal));
    if (hasType(types, "ALBUMS")) blocks.push_back("\"albums\":" + block(R"([{"id":10,"title":"A"}])", 4));
    if (hasType(types, "ARTISTS")) blocks.push_back("\"artists\":" + block("[]", 0));
    if (hasType(types, "PLAYLISTS")) blocks.push_back("\"playlists\":" + block(R"([{"uuid":"p-1","title":"P"}])", 3));
    return "{" + text::join(blocks, ",") + "}";
}

Result<HttpResponse> catalogue(const std::string &url) {
    const std::string path = pathOf(url);
    if (path == "/v1/albums/77/tracks") return json(itemsOf(trackItems(1000, 3)));
    if (path == "/v1/playlists/pl-1/tracks") return json(R"({"items":[{"item":{"id":501}},{"item":{"id":502}}]})");
    if (path == "/v1/artists/9/toptracks") return json(itemsOf(trackItems(900, 2)));
    if (path == "/v1/tracks/31/radio") return json(itemsOf(trackItems(31, 3)));
    if (path == "/v1/search") {
        const std::string query = queryValue(url, "query");
        if (query == "seven") return json("{\"tracks\":" + block(trackItems(1, 7), 7) + "}");
        if (query == "nothing") return json("{\"tracks\":" + block("[]", 0) + "}");
        return json(answerFor(queryValue(url, "types")));
    }
    return refusal(404);
}

struct Page {
    ts_kind kind;
    std::vector<TidalEntityView> rows;
    std::uint32_t total;
};

struct Run {
    std::uint32_t id = 0;
    std::shared_ptr<SourceTask> task;
    std::vector<Page> pages;
    int completions = 0;
    ts_status status = ts_status_ok;
    std::string message;
    int prepares = 0, preparesAtDone = -1;
    bool prepareOnMain = false;
    ResolvedTracks tracks;

    bool ended(ts_status as) const { return completions == 1 && status == as; }
    std::string ids() const {
        std::vector<std::string> out;
        for (const std::string &location : tracks.locations) out.push_back(location.substr(std::string("tidal://track/").size()));
        return text::join(out, " ");
    }
};
using RunPtr = std::shared_ptr<Run>;
using InPrepare = std::function<void(const std::function<bool()> &shouldStop)>;

/// A host that starts tasks and records everything the engine does.
struct Host : ServiceHarness {
    TidalRefresh refresh = TidalRefresh::ok;
    double rateLimitDelay = 0;
    TrackCache cache;
    std::vector<Event> events;
    bool isInside = false;
    std::uint32_t lastId = 0;
    SourceEngine engine{makeDeps()};

    Host() { respond(catalogue); }

    SourceEngineDeps makeDeps() {
        const ApiClient source = api.sourceClient();
        const TrackSeeder seed = [this](const ListOf<Track> &tracks) { seedTracks(cache, tracks, kTrackCacheLimit); };
        return {.executor = executor,
                .search = std::make_shared<const SearchService>(source, executor, hasSession(), seed),
                .resolve = std::make_shared<const ResolveService>(source, executor, hasSession(), seed, std::nullopt),
                .hasSession = hasSession(),
                .lastRefresh = [this] { return refresh; },
                .rateLimitDelay = [this] { return rateLimitDelay; }};
    }

    void record(EventType type, const RunPtr &run, std::uint32_t kind = 0, std::uint32_t count = 0, std::uint32_t status = 0) {
        Event event;
        event.type = type;
        event.task = run ? run->id : 0;
        event.kind = kind;
        event.count = count;
        event.status = status;
        event.onMain = executor->onMain();
        event.insideCall = isInside;
        events.push_back(event);
    }
    void complete(const RunPtr &run, EventType type, ts_status status, const std::string &message) {
        record(type, run, 0, 0, status);
        ++run->completions;
        run->status = status;
        run->message = message;
        run->preparesAtDone = run->prepares;
    }
    RunPtr begin() {
        const auto run = std::make_shared<Run>();
        run->id = ++lastId;
        record(EventType::Start, run);
        return run;
    }

    RunPtr search(const std::string &text, std::uint32_t kinds = kAllKinds, std::uint32_t limit = 10,
                  std::function<void(const RunPtr &)> onPage = nullptr) {
        const RunPtr run = begin();
        SourceSearchSink sink;
        sink.page = [this, run, onPage](ts_kind kind, const std::vector<TidalEntityView> &rows, std::uint32_t total) {
            record(EventType::Page, run, kind, static_cast<std::uint32_t>(rows.size()));
            run->pages.push_back({kind, rows, total});
            if (onPage) onPage(run);
        };
        sink.done = [this, run](ts_status status, const std::string &message) { complete(run, EventType::Done, status, message); };
        isInside = true;
        run->task = engine.search(text, kinds, limit, std::move(sink));
        isInside = false;
        return run;
    }
    RunPtr resolve(std::vector<ResolveRef> refs, InPrepare inPrepare = nullptr) {
        const RunPtr run = begin();
        isInside = true;
        run->task = engine.resolve(
            std::move(refs),
            [this, run, inPrepare](const ResolvedTracks &tracks, const std::function<bool()> &shouldStop) {
                run->prepareOnMain = executor->onMain();
                run->tracks = tracks;
                ++run->prepares;
                if (inPrepare) inPrepare(shouldStop);
            },
            [this, run](ts_status status, const std::string &message) { complete(run, EventType::Resolved, status, message); });
        isInside = false;
        return run;
    }
    void cancel(const RunPtr &run) {
        record(EventType::Cancel, run);
        const bool before = std::exchange(isInside, true);
        run->task->cancel();
        isInside = before;
    }
    void quit() {
        record(EventType::Quit, nullptr);
        engine.shutdown();
    }

    std::size_t violations(std::uint32_t limit = 10) const {
        source_contract::Rules rules;
        rules.kinds = kAllKinds;
        rules.limit = limit;
        const auto broken = source_contract::violations(events, rules);
        for (const auto &v : broken) std::printf("contract: %s\n", source_contract::ruleName(v.rule));
        return broken.size();
    }
};

const std::vector<ResolveRef> kThreeTracks{{ts_kind_track, "1"}, {ts_kind_track, "2"}, {ts_kind_track, "3"}};
const std::vector<ResolveRef> kAlbum{{ts_kind_album, "77"}};

}

TEST(searchDelivers) {
    Host h;
    CHECK_EQ(h.engine.state(), ts_state_ready);
    const RunPtr run = h.search("q");
    h.answerAll();
    CHECK(run->ended(ts_status_ok));
    CHECK_EQ(run->message, "");
    CHECK_EQ(run->pages.size(), 4u);
    CHECK_EQ(run->pages[0].kind, ts_kind_track);
    CHECK_EQ(run->pages[1].kind, ts_kind_album);
    CHECK_EQ(run->pages[2].kind, ts_kind_artist);
    CHECK_EQ(run->pages[3].kind, ts_kind_playlist);
    CHECK_EQ(run->pages[0].rows.size(), 2u);
    CHECK_EQ(run->pages[0].total, 40u);
    CHECK_EQ(run->pages[1].total, 4u);
    CHECK(run->pages[2].rows.empty());   // a kind with no rows has its page
    CHECK_EQ(run->pages[2].total, 0u);
    CHECK_EQ(run->pages[3].total, 3u);
    CHECK_EQ(run->pages[0].rows[0].location, "tidal://track/1");
    CHECK_EQ(h.sent(), 1u);
    CHECK_EQ(queryValue(h.url(0), "limit"), "10");

    // Fewer kinds, one TIDAL doesn't have among them.
    const RunPtr two = h.search("q", bit(ts_kind_track) | bit(ts_kind_artist) | bit(ts_kind_mix));
    h.answerAll();
    CHECK_EQ(two->pages.size(), 2u);
    CHECK_EQ(two->pages[1].kind, ts_kind_artist);

    const RunPtr none = h.search("q", bit(ts_kind_mix));
    h.answerAll();
    CHECK(none->ended(ts_status_ok));
    CHECK(none->pages.empty());
    CHECK_EQ(h.sent(), 2u);
    CHECK_EQ(h.violations(), 0u);
}

TEST(missingKind) {
    Host h;
    h.respond([](const std::string &url) {
        const std::string types = queryValue(url, "types");
        return json(answerFor(types.find(',') != std::string::npos ? "TRACKS,ALBUMS,ARTISTS" : types));
    });
    const RunPtr run = h.search("q");
    h.answerAll();
    CHECK(run->ended(ts_status_ok));
    CHECK_EQ(run->pages.size(), 4u);
    CHECK_EQ(run->pages[3].total, 3u);
    CHECK_EQ(h.sent(), 2u);
    CHECK_EQ(h.violations(), 0u);
}

TEST(limits) {
    struct Row { std::uint32_t limit; std::size_t rows; const char *asked; };
    for (const Row &row : {Row{10, 10, "10"}, Row{0, 0, "1"}, Row{5000, 12, "50"}}) {
        Host h;
        h.respond([](const std::string &url) { return json(answerFor(queryValue(url, "types"), 12)); });
        const RunPtr run = h.search("q", kAllKinds, row.limit);
        h.answerAll();
        CHECK_EQ(run->pages.size(), 4u);
        CHECK_EQ(run->pages[0].rows.size(), row.rows);
        CHECK_EQ(run->pages[0].total, 40u);
        CHECK_EQ(queryValue(h.url(0), "limit"), row.asked);
        CHECK_EQ(h.violations(row.limit), 0u);
    }
}

TEST(totals) {
    struct Row { int total; std::uint32_t expected; };
    for (const Row &row : {Row{-1, ts_total_unknown}, Row{5, ts_total_unknown}, Row{300, ts_total_unknown}, Row{1204, 1204}}) {
        Host h;
        h.respond([row](const std::string &url) { return json(answerFor(queryValue(url, "types"), 10, row.total)); });
        const RunPtr run = h.search("q", bit(ts_kind_track));
        h.answerAll();
        CHECK_EQ(run->pages.size(), 1u);
        CHECK_EQ(run->pages[0].total, row.expected);
        CHECK_EQ(h.violations(), 0u);
    }
}

TEST(notSignedIn) {
    for (const bool isRejected : {false, true}) {
        Host h;
        if (isRejected) h.refresh = TidalRefresh::rejected;
        else h.isSignedIn = false;
        CHECK_EQ(h.engine.state(), ts_state_signed_out);
        const RunPtr run = h.search("q"), resolved = h.resolve(kAlbum);
        h.settle();
        CHECK(run->ended(ts_status_signed_out));
        CHECK_EQ(run->message, "");
        CHECK(resolved->ended(ts_status_signed_out));
        CHECK_EQ(resolved->message, "Sign in to TIDAL in Preferences");
        CHECK_EQ(resolved->prepares, 0);

        // A cancel in the same turn, with the signed-out ending on its way.
        const RunPtr dropped = h.search("q"), droppedResolve = h.resolve({});
        h.cancel(dropped);
        h.cancel(droppedResolve);
        h.settle();
        CHECK(dropped->ended(ts_status_cancelled));
        CHECK(droppedResolve->ended(ts_status_cancelled));
        CHECK_EQ(h.sent(), 0u);
        CHECK_EQ(h.violations(), 0u);
    }
}

TEST(rateLimit) {
    Host h;
    // A long delay: answered at once, but track refs need no request.
    h.rateLimitDelay = 20;
    const RunPtr run = h.search("q"), album = h.resolve({{ts_kind_track, "1"}, {ts_kind_album, "77"}}),
                 query = h.resolve({{ts_kind_query, "seven"}}), tracks = h.resolve(kThreeTracks);
    h.settle();
    CHECK(run->ended(ts_status_rate_limited));
    CHECK(album->ended(ts_status_rate_limited));
    CHECK(query->ended(ts_status_rate_limited));
    CHECK_EQ(album->message, "TIDAL is busy. Try again in a moment.");
    CHECK(tracks->ended(ts_status_ok));
    CHECK_EQ(tracks->ids(), "1 2 3");
    CHECK_EQ(h.sent(), 0u);

    // A short one is waited out without a request slot, 50 ms longer than it lasts.
    h.rateLimitDelay = 0.3;
    const RunPtr waiting = h.search("q"), waitingAlbum = h.resolve(kAlbum);
    h.rateLimitDelay = 0;
    h.pass(349);
    CHECK_EQ(waiting->completions + waitingAlbum->completions, 0);
    CHECK_EQ(h.sent(), 0u);
    CHECK(h.slotsBack());
    h.pass(1);
    h.answerAll();
    CHECK(waiting->ended(ts_status_ok));
    CHECK_EQ(waiting->pages.size(), 4u);
    CHECK(waitingAlbum->ended(ts_status_ok));
    CHECK_EQ(waitingAlbum->ids(), "1000 1001 1002");

    // Cancelled while waiting.
    h.rateLimitDelay = 0.3;
    const RunPtr dropped = h.search("q");
    h.pass(50);
    h.cancel(dropped);
    h.settle();
    CHECK(dropped->ended(ts_status_cancelled));
    h.rateLimitDelay = 0;
    h.pass(1000);
    CHECK_EQ(dropped->completions, 1);
    CHECK_EQ(h.sent(), 2u);

    // Extended while waiting: the waits together stay short.
    h.rateLimitDelay = 1.6;
    const RunPtr extended = h.search("q");
    h.pass(1649);
    CHECK_EQ(extended->completions, 0);
    h.pass(2);
    CHECK(extended->ended(ts_status_rate_limited));
    CHECK_EQ(h.sent(), 2u);
    CHECK_EQ(h.violations(), 0u);
}

TEST(waitInTwoParts) {
    Host h;
    h.rateLimitDelay = 1.4;
    const RunPtr run = h.search("q");
    h.pass(1450);
    h.rateLimitDelay = 0;
    h.pass(1450);
    h.answerAll();
    CHECK(run->ended(ts_status_ok));

    // Signed out while it waited.
    h.rateLimitDelay = 0.3;
    const RunPtr out = h.search("q");
    h.isSignedIn = false;
    h.pass(350);
    CHECK(out->ended(ts_status_signed_out));
    CHECK_EQ(h.violations(), 0u);
}

TEST(failures) {
    Host h;
    const LogCapture log;
    h.respond([](const std::string &) { return refusal(500); });
    const RunPtr server = h.search("q");
    h.runUntil([&] { return server->completions > 0; });
    CHECK(server->ended(ts_status_failed));
    CHECK_EQ(server->message, "");   // the host's own words

    struct Row { ErrorKind kind; ts_status status; const char *message; };
    for (const Row &row : {Row{ErrorKind::Unreachable, ts_status_offline, "TIDAL is offline"},
                           Row{ErrorKind::Timeout, ts_status_timeout, "TIDAL isn't answering"}}) {
        h.respond([row](const std::string &) { return Error{row.kind, 0, "gone"}; });
        const RunPtr run = h.search("q"), resolved = h.resolve(kAlbum);
        h.runUntil([&] { return run->completions + resolved->completions == 2; });
        CHECK(run->ended(row.status));
        CHECK_EQ(run->message, "");
        CHECK(run->pages.empty());
        CHECK(resolved->ended(row.status));
        CHECK_EQ(resolved->message, row.message);
    }
    CHECK_EQ(takeLog({"TIDAL search failed: "}).size(), 3u);
    CHECK_EQ(h.violations(), 0u);
}

TEST(unauthorized) {
    struct Row { TidalRefresh refresh; ts_status status; const char *message; const char *resolveMessage; };
    const Row rows[] = {
        {TidalRefresh::failed, ts_status_offline, "", "TIDAL is offline"},
        {TidalRefresh::rejected, ts_status_signed_out, "", "Sign in to TIDAL in Preferences"},
        // The refresh works and TIDAL still says no.
        {TidalRefresh::ok, ts_status_failed, "TIDAL refused the sign-in", "TIDAL refused the sign-in"},
    };
    for (const Row &row : rows) {
        Host h;
        h.api.setRefreshHandler([&h, row](bool, const std::function<void(bool)> &done) {
            h.refresh = row.refresh;
            done(row.refresh == TidalRefresh::ok);
        });
        h.respond([](const std::string &) { return refusal(401); });
        const RunPtr run = h.search("q");
        h.runUntil([&] { return run->completions > 0; });
        CHECK(run->ended(row.status));
        CHECK_EQ(run->message, row.message);
        h.refresh = TidalRefresh::ok;
        const RunPtr resolved = h.resolve(kAlbum);
        h.runUntil([&] { return resolved->completions > 0; });
        CHECK(resolved->ended(row.status));
        CHECK_EQ(resolved->message, row.resolveMessage);
        CHECK_EQ(h.violations(), 0u);
    }
}

TEST(searchCancel) {
    Host h;
    const RunPtr atOnce = h.search("q");
    h.cancel(atOnce);
    CHECK_EQ(atOnce->completions, 0);
    h.answerAll();
    CHECK(atOnce->ended(ts_status_cancelled));
    CHECK(atOnce->pages.empty());

    // In flight, on the source's gate, and twice.
    const RunPtr flying = h.search("q");
    h.settle();
    CHECK_EQ(h.gates->source.inUse(), 1);
    CHECK_EQ(h.gates->shared.inUse(), 0);
    h.cancel(flying);
    h.cancel(flying);
    h.executor->runMain();
    CHECK(flying->ended(ts_status_cancelled));
    h.answerAll();
    CHECK_EQ(flying->completions, 1);

    const RunPtr over = h.search("q");
    h.answerAll();
    h.cancel(over);
    h.settle();
    CHECK(over->ended(ts_status_ok));

    // After the answer, before its hop to main.
    const RunPtr late = h.search("q");
    h.settle();
    CHECK(h.http->deliver());
    CHECK_EQ(late->completions, 0);
    h.cancel(late);
    h.settle();
    CHECK(late->ended(ts_status_cancelled));
    CHECK(late->pages.empty());

    // Inside the first page.
    const RunPtr inPage = h.search("q", kAllKinds, 10, [&](const RunPtr &run) { h.cancel(run); });
    h.answerAll();
    CHECK(inPage->ended(ts_status_cancelled));
    CHECK_EQ(inPage->pages.size(), 1u);

    // A new search while the cancelled one unwinds.
    const RunPtr old = h.search("q");
    h.settle();
    h.cancel(old);
    const RunPtr fresh = h.search("qu");
    h.answerAll();
    CHECK(old->ended(ts_status_cancelled));
    CHECK(old->pages.empty());
    CHECK(fresh->ended(ts_status_ok));
    CHECK_EQ(fresh->pages.size(), 4u);

    // The host drops its task.
    const RunPtr dropped = h.search("q");
    dropped->task = nullptr;
    h.answerAll();
    CHECK(dropped->ended(ts_status_ok));
    CHECK_EQ(h.violations(), 0u);
    CHECK(h.slotsBack());
}

TEST(resolves) {
    Host h;
    const RunPtr run = h.resolve({{ts_kind_track, "123"}, {ts_kind_album, "77"}, {ts_kind_playlist, "pl-1"}, {ts_kind_artist, "9"},
                                  {ts_kind_query, "seven"}});
    h.answerAll();
    CHECK(run->ended(ts_status_ok));
    CHECK_EQ(run->message, "");
    CHECK_EQ(run->ids(), "123 1000 1001 1002 501 502 900 901 1 2 3 4 5 6 7");
    CHECK(run->tracks.tracksByLocation.contains("tidal://track/1001"));
    CHECK(run->tracks.tracksByLocation.contains("tidal://track/7"));
    CHECK(!run->tracks.tracksByLocation.contains("tidal://track/123"));
    CHECK_EQ(run->prepares, 1);
    CHECK_EQ(run->preparesAtDone, 1);
    CHECK(!run->prepareOnMain);

    const RunPtr some = h.resolve({{ts_kind_track, "1"}, {ts_kind_track, "bad"}, {ts_kind_track, "3"}});
    const RunPtr bad = h.resolve({{ts_kind_track, "bad"}, {ts_kind_mix, "m"}});
    const RunPtr nothing = h.resolve({{ts_kind_query, "nothing"}});
    const RunPtr none = h.resolve({});
    CHECK_EQ(none->completions, 0);
    h.answerAll();
    CHECK(some->ended(ts_status_ok));
    CHECK_EQ(some->ids(), "1 3");
    CHECK_EQ(some->message, "1 of 3 items could not be resolved");
    CHECK(bad->ended(ts_status_failed));
    CHECK_EQ(bad->message, "");
    CHECK_EQ(bad->prepares, 0);
    CHECK(nothing->ended(ts_status_ok));
    CHECK(nothing->tracks.locations.empty());
    CHECK(none->ended(ts_status_ok));
    CHECK_EQ(h.violations(), 0u);
}

TEST(resolvesRadio) {
    Host h;
    const RunPtr run = h.resolve({{ts_kind_mix, "radio:track:31"}});
    h.answerAll();
    CHECK(run->ended(ts_status_ok));
    CHECK_EQ(run->ids(), "31 32 33");
    CHECK_EQ(run->tracks.tracksByLocation.at("tidal://track/32")->title, "t32");

    const RunPtr none = h.resolve({{ts_kind_mix, "radio:track:99"}});   // 404
    h.answerAll();
    CHECK(none->ended(ts_status_failed));
    CHECK_EQ(none->message, "No radio for this track");
    CHECK_EQ(none->prepares, 0);

    // A radio asks TIDAL, so a long rate limit refuses it.
    h.rateLimitDelay = 20;
    const RunPtr limited = h.resolve({{ts_kind_mix, "radio:track:31"}});
    h.settle();
    CHECK(limited->ended(ts_status_rate_limited));
    CHECK_EQ(h.sent(), 2u);
    CHECK_EQ(h.violations(), 0u);
}

// A row still on screen keeps its info when the shared cache has moved on.
TEST(searchedTracksKept) {
    Host h;
    h.respond([](const std::string &url) { return json(answerFor(queryValue(url, "types"), 10)); });
    h.search("q");
    h.answerAll();
    h.cache.clear();
    const RunPtr row = h.resolve(kThreeTracks);
    h.answerAll();
    CHECK_EQ(row->tracks.tracksByLocation.size(), 3u);
    CHECK_EQ(row->tracks.tracksByLocation.at("tidal://track/1")->title, "t1");

    // For eight searches.
    h.respond([](const std::string &) { return json("{\"tracks\":" + block(trackItems(50, 1), 1) + "}"); });
    for (int i = 0; i < 7; ++i) h.search("other", bit(ts_kind_track));
    h.answerAll();
    const RunPtr still = h.resolve(kThreeTracks);
    h.answerAll();
    CHECK_EQ(still->tracks.tracksByLocation.size(), 3u);
    h.search("other", bit(ts_kind_track));
    h.answerAll();
    const RunPtr gone = h.resolve(kThreeTracks);
    h.answerAll();
    CHECK(gone->tracks.tracksByLocation.empty());
    CHECK_EQ(h.violations(), 0u);
}

TEST(resolveCancel) {
    Host h;
    const RunPtr flying = h.resolve(kAlbum);
    h.settle();
    CHECK_EQ(h.sent(), 1u);
    h.cancel(flying);
    h.answerAll();
    CHECK(flying->ended(ts_status_cancelled));
    CHECK_EQ(flying->prepares, 0);

    // During the prepare, which is told to stop.
    std::vector<bool> stops;
    RunPtr preparing;
    preparing = h.resolve(kThreeTracks, [&](const std::function<bool()> &shouldStop) {
        stops.push_back(shouldStop());
        preparing->task->cancel();
        stops.push_back(shouldStop());
    });
    h.settle();
    CHECK(stops == (std::vector<bool>{false, true}));
    CHECK(preparing->ended(ts_status_cancelled));

    // Before the worker got to it.
    const RunPtr queued = h.resolve(kThreeTracks);
    h.executor->runMain();
    h.cancel(queued);
    h.settle();
    CHECK(queued->ended(ts_status_cancelled));
    CHECK_EQ(queued->prepares, 0);

    // A search and a resolve are two tasks.
    const RunPtr searching = h.search("q"), resolving = h.resolve(kAlbum);
    h.cancel(searching);
    h.answerAll();
    CHECK(searching->ended(ts_status_cancelled));
    CHECK(resolving->ended(ts_status_ok));
    CHECK_EQ(resolving->ids(), "1000 1001 1002");
    CHECK_EQ(h.violations(), 0u);
    CHECK(h.slotsBack());
}

// The browser, lookups, sync and playback may hold every shared slot: a search and a resolve still go out.
TEST(sharedGateFull) {
    Host h;
    int answered = 0;
    const auto isBusy = [](const std::string &url) { return pathOf(url).starts_with("/v1/busy"); };
    for (int i = 0; i < 4; ++i) {
        h.api.request({.url = "https://api.tidal.com/v1/busy" + std::to_string(i)},
                      [&](const ApiAnswer *, const std::optional<Failure> &) { ++answered; });
    }
    h.answerAllBut(isBusy);
    CHECK_EQ(h.gates->shared.inUse(), 4);
    const RunPtr run = h.search("q"), album = h.resolve(kAlbum);
    h.answerAllBut(isBusy);
    CHECK(run->ended(ts_status_ok));
    CHECK_EQ(run->pages.size(), 4u);
    CHECK(album->ended(ts_status_ok));
    CHECK_EQ(h.gates->shared.inUse(), 4);
    CHECK_EQ(h.gates->source.inUse(), 0);
    CHECK_EQ(answered, 0);
    CHECK_EQ(h.violations(), 0u);
}

TEST(sourceDelivery) {
    SourceDelivery d;
    CHECK(d.mayPage());
    ts_status status = ts_status_failed;
    std::string message = "m";
    CHECK(d.complete(status, message));
    CHECK_EQ(status, ts_status_failed);
    CHECK_EQ(message, "m");
    CHECK(!d.mayPage());
    CHECK(!d.complete(status, message));
    d.cancel();
    CHECK(!d.complete(status, message));

    // Cancelled, twice, before the failure of a call that threw reached main.
    SourceDelivery early;
    early.cancel();
    early.cancel();
    CHECK(!early.mayPage());
    CHECK(early.complete(status, message));
    CHECK_EQ(status, ts_status_cancelled);
    CHECK_EQ(message, "");
    CHECK(!early.complete(status, message));
}

TEST(shutdownDrainsThePrepares) {
    Host h;
    auto held = std::make_shared<int>();
    const std::weak_ptr<int> ofThePrepare = held;
    const RunPtr first = h.resolve(kThreeTracks, [held](const std::function<bool()> &) {}), waiting = h.search("q");
    held = nullptr;
    h.executor->runMain();   // the prepare is queued, the search on its way
    CHECK(!ofThePrepare.expired());
    h.quit();
    CHECK(ofThePrepare.expired());   // nothing of it is left once shutdown() returns
    CHECK_EQ(first->prepares, 0);
    h.answerAll();
    CHECK_EQ(first->completions + waiting->completions, 0);

    const RunPtr after = h.search("q"), afterResolve = h.resolve(kThreeTracks);
    CHECK(after->task != nullptr);
    CHECK(afterResolve->task != nullptr);
    after->task->cancel();
    h.answerAll();
    CHECK_EQ(after->completions + afterResolve->completions + afterResolve->prepares, 0);
    CHECK_EQ(h.violations(), 0u);
}

TEST(waitEndsWithShutdown) {
    Host h;
    h.rateLimitDelay = 0.3;
    const RunPtr run = h.search("q");
    h.quit();
    h.rateLimitDelay = 0;
    h.pass(1000);
    CHECK_EQ(run->completions, 0);
    CHECK_EQ(h.sent(), 0u);
}

TEST(quitting) {
    Host h;
    const RunPtr searching = h.search("q"), resolving = h.resolve(kAlbum);
    h.settle();
    CHECK_EQ(h.sent(), 2u);
    setQuitting();
    h.quit();
    h.answerAll();
    const RunPtr after = h.search("q");
    h.answerAll();
    CHECK_EQ(searching->completions + resolving->completions + after->completions, 0);
    CHECK_EQ(h.sent(), 2u);
    CHECK_EQ(h.violations(), 0u);
    quittingFlag() = false;
}
