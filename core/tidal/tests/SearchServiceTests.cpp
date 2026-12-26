// The search service: signed out makes no request, answers come one main-thread hop later at least, one kind sends the
// browser's URL, several kinds send one request and fall back to one per kind when TIDAL refuses or leaves a kind out,
// failures pass through, a cancel answers at once, and nothing is delivered once quitting.

#include "ServiceHarness.h"
#include "common/tests/Check.h"
#include "tidal/SearchService.h"
#include "tidal/TidalQuit.h"

using namespace jl;
using namespace jl::tidal;

namespace {

using Searched = SharedOutcome<SearchResults>;

std::string block(const std::string &items, int total) {
    return "{\"items\":" + items + ",\"totalNumberOfItems\":" + std::to_string(total) + "}";
}

std::string answerFor(const std::string &types) {
    std::vector<std::string> blocks;
    if (hasType(types, "TRACKS")) blocks.push_back("\"tracks\":" + block(trackItems(1, 2), 40));
    if (hasType(types, "ALBUMS")) blocks.push_back("\"albums\":" + block(R"([{"id":10,"title":"A"}])", 4));
    if (hasType(types, "ARTISTS")) blocks.push_back("\"artists\":" + block(R"([{"id":20,"name":"R"}])", 1));
    if (hasType(types, "PLAYLISTS")) blocks.push_back("\"playlists\":" + block(R"([{"uuid":"p-1","title":"P"}])", 3));
    return "{" + text::join(blocks, ",") + "}";
}

std::string typesOf(const std::string &url) { return queryValue(url, "types"); }
bool asksForSeveral(const std::string &url) { return typesOf(url).find(',') != std::string::npos; }

struct Harness : ServiceHarness {
    SearchService service{api, executor, hasSession(), seeder()};

    Harness() { respond([](const std::string &url) { return json(answerFor(typesOf(url))); }); }
    std::shared_ptr<OperationHandle> start(Searched &o, std::string text, SearchKinds kinds) {
        return service.search({.text = std::move(text), .kinds = kinds, .limit = 50}, o.done());
    }
    void run(Searched &o, std::string text, SearchKinds kinds) {
        start(o, std::move(text), kinds);
        answerAll();
    }
};

}

TEST(signedOutAndEmpty) {
    Harness h;
    h.isSignedIn = false;
    Searched out;
    h.start(out, "x", SearchTracks);
    CHECK_EQ(out.calls, 0);
    h.settle();
    CHECK(out.failedWith(ErrorCode::NotAuthenticated));
    CHECK_EQ(out.failure->message, "Not authenticated");
    h.isSignedIn = true;

    Searched empty, noKinds;
    h.start(empty, "", kAllSearchKinds);
    h.start(noKinds, "x", 0);
    CHECK_EQ(empty.calls + noKinds.calls, 0);
    h.settle();
    CHECK(empty.succeeded());
    CHECK(empty.value->tracks.items.empty());
    CHECK_EQ(empty.value->requested, kAllSearchKinds);
    CHECK_EQ(empty.value->present, 0u);
    CHECK(noKinds.succeeded());
    CHECK_EQ(h.sent(), 0u);
}

TEST(answersOnMainOnly) {
    Harness h;
    Searched o;
    h.start(o, "x", SearchTracks);
    h.executor->runWorkers();
    while (h.sent() == 0) h.settle();
    h.http->deliver();
    CHECK_EQ(o.calls, 0);
    h.executor->runMain();
    CHECK(o.succeeded());
}

TEST(oneKind) {
    Harness h;
    Searched o;
    h.run(o, "blue train", SearchTracks);
    CHECK(o.succeeded());
    CHECK_EQ(o.value->tracks.items.size(), 2u);
    CHECK_EQ(o.value->tracks.total, 40);
    CHECK_EQ(h.sent(), 1u);
    CHECK_EQ(h.url(0), "https://api.tidal.com/v1/search?query=blue%20train&types=TRACKS&limit=50&offset=0&countryCode=US");
    CHECK_EQ(h.seedCalls, 1);
    CHECK_EQ(h.seeded.size(), 2u);

    Searched albums;
    h.run(albums, "blue train", SearchAlbums);
    CHECK(albums.succeeded());
    CHECK_EQ(h.seedCalls, 1);

    // One kind left out of its own answer is no reason to ask again.
    h.respond([](const std::string &) { return json("{}"); });
    Searched bare;
    h.run(bare, "x", SearchTracks);
    CHECK(bare.succeeded());
    CHECK_EQ(h.sent(), 3u);
    CHECK_EQ(h.seedCalls, 1);
    CHECK(h.slotsBack());
}

TEST(offsetAndLimit) {
    Harness h;
    Searched o;
    h.service.search({.text = "x", .kinds = SearchAlbums, .limit = 7, .offset = 21}, o.done());
    h.answerAll();
    CHECK_EQ(queryValue(h.url(0), "limit"), "7");
    CHECK_EQ(queryValue(h.url(0), "offset"), "21");
}

TEST(failurePassesThrough) {
    Harness h;
    h.respond([](const std::string &) { return FakeHttp::text(404, R"({"status":404})"); });
    Searched o;
    h.run(o, "x", SearchArtists);
    std::optional<Failure> direct;
    h.api.searchArtists("x", 50, 0, [&](const ListOf<Artist> *, const std::optional<Failure> &failure) { direct = failure; });
    h.answerAll();
    CHECK(direct.has_value());
    CHECK(o.failedWith(*direct->code));
    CHECK_EQ(o.failure->message, direct->message);
    CHECK(o.value == nullptr);

    // A 400 for one kind is an error like any other.
    h.respond([](const std::string &) { return refusal(400); });
    const std::size_t before = h.sent();
    Searched refused;
    h.run(refused, "x", SearchArtists);
    CHECK(refused.failedWith(ErrorCode::InvalidResponse));
    CHECK_EQ(h.sent(), before + 1);
    CHECK(h.slotsBack());
}

TEST(severalKindsInOneAnswer) {
    Harness h;
    Searched o;
    h.run(o, "q", kAllSearchKinds);
    CHECK(o.succeeded());
    CHECK_EQ(o.value->present, kAllSearchKinds);
    CHECK_EQ(o.value->tracks.items.size(), 2u);
    CHECK_EQ(o.value->albums.items.size(), 1u);
    CHECK_EQ(o.value->artists.items.size(), 1u);
    CHECK_EQ(o.value->playlists.items.size(), 1u);
    CHECK_EQ(h.sent(), 1u);
    CHECK_EQ(typesOf(h.url(0)), "TRACKS,ALBUMS,ARTISTS,PLAYLISTS");
}

TEST(kindsLeftOut) {
    Harness h;
    const LogCapture log;
    h.respond([](const std::string &url) { return json(answerFor(asksForSeveral(url) ? "TRACKS" : typesOf(url))); });
    Searched o;
    h.run(o, "q", kAllSearchKinds);
    CHECK(o.succeeded());
    CHECK_EQ(o.value->present, kAllSearchKinds);
    CHECK_EQ(o.value->tracks.items.size(), 2u);
    CHECK_EQ(o.value->albums.items.size(), 1u);
    CHECK_EQ(o.value->playlists.total, 3);
    CHECK_EQ(h.sent(), 4u);
    CHECK_EQ(typesOf(h.url(1)) + " " + typesOf(h.url(2)) + " " + typesOf(h.url(3)), "ALBUMS ARTISTS PLAYLISTS");
    CHECK(takeLog({"TIDAL search"}) ==
          std::vector<std::string>{"TIDAL search: the answer left out 3 of 4 kinds; asking for those per kind"});
    CHECK_EQ(h.seedCalls, 1);
}

TEST(severalKindsRefused) {
    Harness h;
    const LogCapture log;
    h.respond([](const std::string &url) { return asksForSeveral(url) ? refusal(400) : json(answerFor(typesOf(url))); });
    Searched o;
    h.run(o, "q", SearchTracks | SearchPlaylists);
    CHECK(o.succeeded());
    CHECK_EQ(o.value->tracks.items.size(), 2u);
    CHECK_EQ(o.value->playlists.items.size(), 1u);
    CHECK_EQ(o.value->requested, SearchTracks | SearchPlaylists);
    CHECK_EQ(h.sent(), 3u);
    CHECK(takeLog({"TIDAL search"}) ==
          std::vector<std::string>{"TIDAL search: the multi-kind request was refused; asking per kind"});

    // Another failure of the first request is the answer.
    h.respond([](const std::string &) { return refusal(403); });
    Searched denied;
    h.run(denied, "q", kAllSearchKinds);
    CHECK(denied.failedWith(ErrorCode::SubscriptionRequired));
    CHECK_EQ(h.sent(), 4u);

    // A kind that fails on its own fails the search.
    h.respond([](const std::string &url) {
        if (asksForSeveral(url)) return refusal(400);
        return typesOf(url) == "ALBUMS" ? refusal(403) : json(answerFor(typesOf(url)));
    });
    Searched partial;
    h.run(partial, "q", SearchTracks | SearchAlbums);
    CHECK(partial.failedWith(ErrorCode::SubscriptionRequired));
    CHECK(partial.value == nullptr);
    CHECK(h.slotsBack());
}

TEST(cancel) {
    Harness h;
    Searched o;
    const auto operation = h.start(o, "q", SearchTracks);
    h.settle();
    CHECK_EQ(h.sent(), 1u);
    operation->cancel();
    CHECK_EQ(o.calls, 0);
    h.executor->runMain();
    CHECK(o.failedWith(ErrorCode::Cancelled));
    h.answerAll();
    CHECK_EQ(o.calls, 1);
    CHECK_EQ(h.seedCalls, 0);
    CHECK(h.slotsBack());

    // Between the refused request and its replacements.
    h.respond([](const std::string &) { return refusal(400); });
    Searched several;
    const auto second = h.start(several, "q", kAllSearchKinds);
    h.settle();
    second->cancel();
    h.answerAll();
    CHECK(several.failedWith(ErrorCode::Cancelled));
    CHECK_EQ(h.sent(), 2u);

    // While the replacements run.
    Searched perKind;
    const auto third = h.start(perKind, "q", kAllSearchKinds);
    h.settle();
    h.http->deliver();
    h.settle();
    CHECK_EQ(h.sent(), 7u);
    third->cancel();
    h.answerAll();
    CHECK(perKind.failedWith(ErrorCode::Cancelled));
    CHECK(h.slotsBack());
}

TEST(nothingWhileQuitting) {
    Harness h;
    Searched running, cancelled;
    h.start(running, "q", SearchTracks);
    const auto operation = h.start(cancelled, "q", SearchTracks);
    setQuitting();
    operation->cancel();
    h.answerAll();
    CHECK_EQ(running.calls, 0);
    CHECK_EQ(cancelled.calls, 0);
    CHECK(h.slotsBack());
    quittingFlag() = false;
}
