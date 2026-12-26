// The services put together: who tells whom, and who takes which gate.

#include "ServiceHarness.h"
#include "common/tests/Check.h"
#include "tidal/TidalServices.h"

using namespace jl;
using namespace jl::tidal;

namespace {

struct Harness : ServiceHarness {
    TidalServices services{api, executor, std::shared_ptr<Clock>(executor, &executor->clock()), std::make_shared<StreamCache>(),
                           StreamHost{.ensureValidToken = [](const std::function<void(const std::optional<Failure> &)> &done) { done(std::nullopt); },
                                      .preferredQuality = [] { return Quality::High; },
                                      .isDashEnabled = [] { return true; }},
                           hasSession()};

    Harness() {
        respond([](const std::string &url) -> Result<HttpResponse> {
            const std::string path = pathOf(url);
            if (path == "/v1/albums/77") return json(R"({"id":77,"artist":{"name":"N"}})");
            if (path == "/v1/albums/77/tracks") return json(itemsOf(trackItems(1, 2)));
            if (path == "/v1/search") return json("{\"tracks\":" + itemsOf(trackItems(10, 1)) + R"(,"albums":{"items":[{"id":5,"artist":{"name":"S"}}]}})");
            return refusal(404);
        });
    }
};

}

TEST(searchesFillTheCaches) {
    Harness h;
    SharedOutcome<SearchResults> browser, source;
    h.services.search->search({.text = "q", .kinds = SearchTracks | SearchAlbums, .limit = 10}, browser.done());
    h.settle();
    CHECK_EQ(h.gates->shared.inUse(), 1);
    CHECK_EQ(h.gates->source.inUse(), 0);
    h.answerAll();
    CHECK(browser.succeeded());
    CHECK(h.services.streams.cachedTrack("10") != nullptr);
    CHECK_EQ(h.services.albumArtists.cachedArtist("5").value_or(""), "S");

    h.services.sourceSearch->search({.text = "q", .kinds = SearchTracks, .limit = 10}, source.done());
    h.settle();
    CHECK_EQ(h.gates->shared.inUse(), 0);
    CHECK_EQ(h.gates->source.inUse(), 1);
    h.isSignedIn = false;
    SharedOutcome<SearchResults> signedOut;
    h.services.search->search({.text = "q", .kinds = SearchTracks, .limit = 10}, signedOut.done());
    h.answerAll();
    CHECK(source.succeeded());
    CHECK(signedOut.failedWith(ErrorCode::NotAuthenticated));
}

TEST(resolvesAndAlbumListsToo) {
    Harness h;
    SharedOutcome<ResolveResult> o;
    h.services.sourceResolve->resolve({{ts_kind_album, "77"}}, o.done());
    h.settle();
    CHECK_EQ(h.gates->source.inUse(), 2);   // the tracks and the record
    CHECK_EQ(h.gates->shared.inUse(), 0);
    h.answerAll();
    CHECK(o.succeeded());
    CHECK_EQ(h.services.albumArtists.cachedArtist("77").value_or(""), "N");
    CHECK(h.services.streams.cachedTrack("2") != nullptr);

    h.services.streams.shutdown();
    h.services.albumTracks.prefetch("77");
    h.answerAll();
    CHECK(h.services.albumTracks.cachedTracks("77") != nullptr);
    CHECK(h.services.streams.cachedTrack("2") != nullptr);
}
