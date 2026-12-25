#define _CRT_SECURE_NO_WARNINGS                                    // getenv
#include "biography/BiographyLookup.h"
#include "FakeServices.h"
#include "Recorded.h"
#include "TemporaryFile.h"
using namespace jl;
using namespace jl::biography;

namespace {
const std::string kId = "0a1b2c3d-1111-2222-3333-444455556666";

std::string artist(const std::string& name, const std::string& mbid, const std::string& text) {
    return R"({"artist": {"name": ")" + name + R"(", "mbid": ")" + mbid + R"(", "bio": {"content": ")" + text + R"("}}})";
}

struct World {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>(clock);
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    FakeServices services;
    TemporaryFile file;
    std::shared_ptr<ArtistSources> sources = std::make_shared<ArtistSources>(services.http, *executor, clock, log, ServiceKeys{});
    std::shared_ptr<BiographyStore> store = std::make_shared<BiographyStore>(file.path, *executor, clock, log);
    std::unique_ptr<BiographyLookup> lookup = std::make_unique<BiographyLookup>(sources, store, executor, log);
    std::vector<std::string> answers;                              // "id | text | source | flags", or the error

    World() {
        services.says("lastfm", artist("Quiet Harbour", "", ""));
        services.says("id", R"({"artists": [{"id": ")" + kId + R"(", "name": "Quiet Harbour", "score": 100}]})");
        services.says("links", R"({"relations": [{"type": "wikidata", "url": {"resource": "https://www.wikidata.org/wiki/Q1"}}]})");
        services.says("wikidata", R"({"entities": {"Q1": {"sitelinks": {"enwiki": {"title": "Quiet Harbour"}}}}})");
        services.says("wikipedia", R"({"type": "standard", "extract": "A band."})");
    }
    void start(const std::string& name = "Quiet Harbour", bool renew = false) {
        lookup->start(name, renew, [this](const Result<Biography>& b) {
            CHECK(executor->onMain());
            answers.push_back(b ? shown(b.value()) : (b.error().kind == ErrorKind::Unreachable ? "unreachable: " : b.error().kind == ErrorKind::Cancelled ? "cancelled: " : "not found: ") + b.error().message);
        });
    }
    static std::string shown(const Biography& b) {
        return b.mbid.value_or("-") + " | " + b.biography.value_or("-") + " | " + std::to_string(static_cast<int>(b.source)) + (b.fromCache ? " kept" : "")
            + (b.stale ? " stale" : "");
    }
    // Until the request with this name waits for its answer. MusicBrainz allows one a second.
    void until(const std::string& name) {
        for (int i = 0; i < 100; ++i) {
            executor->runAll();
            if (services.http->waiting() > 0) {
                if (FakeServices::nameOf(services.http->requests().back()) == name) return;
                services.http->deliver();
            } else {
                executor->advance(Millis(100));
            }
        }
        CHECK(false);
    }
    void settle() {
        for (int i = 0; i < 80; ++i) { executor->runAll(); services.http->deliverAll(); executor->advance(Millis(100)); }
        executor->runAll();
    }
    std::string kept(const std::string& name = "Quiet Harbour") { const auto b = store->find(name); return b ? shown(*b) : "nothing"; }
};
const std::string kWhole = kId + " | A band. | 2";
}

TEST(the_whole_way) {
    World w;
    w.start("quiet HARBOUR");
    CHECK(w.answers.empty());
    w.settle();
    CHECK(w.answers == std::vector<std::string>({kWhole}));
    CHECK_EQ(w.services.asked(), "lastfm id links wikidata wikipedia");
    CHECK_EQ(w.store->find("Quiet Harbour")->language.value_or("-"), "en");
    w.start();
    w.settle();
    CHECK_EQ(w.answers.back(), kWhole + " kept");
    CHECK_EQ(w.services.http->requests().size(), 5);
    CHECK(w.log->all == std::vector<std::string>({"[Biography] Fetching artist info for: quiet HARBOUR", "[Biography] Got completion - error: none",
                                                  "[Biography] MusicBrainz resolved MBID for Quiet Harbour", "[Biography] Using Wikipedia biography for Quiet Harbour"}));
}

TEST(only_what_is_missing_is_asked) {
    const std::vector<std::tuple<std::string, std::string, std::string, std::string>> cases = {
        {kId, "Text.", "lastfm", kId + " | Text. | 1"}, {"", "Text.", "lastfm id", kId + " | Text. | 1"},
        {kId, "", "lastfm links wikidata wikipedia", kWhole}};
    for (const auto& [mbid, text, asked, found] : cases) {
        World w;
        w.services.says("lastfm", artist("Quiet Harbour", mbid, text));
        w.start();
        w.settle();
        CHECK_EQ(w.services.asked(), asked);
        CHECK(w.answers == std::vector<std::string>({found}));
        CHECK_EQ(w.kept(), found + " kept");
    }
}

// A known defect: what is missing because a service failed is kept as missing, for a week.
TEST(half_of_it_is_kept) {
    const std::vector<std::tuple<std::string, std::string, std::string>> cases = {
        {"id", "lastfm id", "- | - | 1"}, {"links", "lastfm id links", kId + " | - | 1"}, {"wikidata", "lastfm id links wikidata", kId + " | - | 1"},
        {"wikipedia", "lastfm id links wikidata wikipedia", kId + " | - | 1"}};
    for (const auto& [failing, asked, found] : cases) {
        World w;
        w.services.fails(failing);
        w.start();
        w.settle();
        CHECK_EQ(w.services.asked(), asked + " " + failing + " " + failing);   // three tries
        CHECK(w.answers == std::vector<std::string>({found}));
        CHECK_EQ(w.kept(), found + " kept");
    }
}

// The same if it is cancelled, but for Last.fm's request.
TEST(cancelled_at_each_step) {
    const std::vector<std::tuple<std::string, std::string, std::string>> cases = {
        {"lastfm", "cancelled: Request cancelled", "nothing"}, {"id", "- | - | 1", "- | - | 1 kept"}, {"links", kId + " | - | 1", kId + " | - | 1 kept"},
        {"wikidata", kId + " | - | 1", kId + " | - | 1 kept"}, {"wikipedia", kId + " | - | 1", kId + " | - | 1 kept"}};
    for (const auto& [at, answer, kept] : cases) {
        World w;
        w.start();
        w.until(at);
        w.lookup->cancel();
        w.lookup->cancel();
        w.settle();
        CHECK(w.answers == std::vector<std::string>({answer}));
        CHECK_EQ(FakeServices::nameOf(w.services.http->requests().back()), at);
        CHECK_EQ(w.kept(), kept);
    }
}

TEST(cancelled_before_it_begins) {
    World w;
    w.store->keep({.artistName = "Quiet Harbour"}, "Quiet Harbour");
    w.start();
    w.lookup->cancel();
    w.settle();
    CHECK(w.answers == std::vector<std::string>({"cancelled: Request cancelled"}));
    CHECK_EQ(w.services.asked(), "");
}

TEST(the_next_one_cancels) {
    World w;
    w.start("First");
    w.until("lastfm");
    w.start("Second");
    w.start("Third");
    w.start("");                                                   // doesn't count
    w.settle();
    CHECK(w.answers == std::vector<std::string>({"not found: Artist name is required", "cancelled: Request cancelled", "cancelled: Request cancelled", kWhole}));
    CHECK(w.kept("First") == "nothing" && w.kept("Second") == "nothing" && w.kept("Third") == kWhole + " kept");
}

TEST(what_is_kept_steps_in_if_lastfm_fails) {
    World w;
    w.services.fails("lastfm");
    w.start();
    w.settle();
    CHECK_EQ(w.answers.back(), "unreachable: no luck");
    w.services.says("lastfm", R"({"error": 6, "message": "The artist you supplied could not be found"})");
    w.start();
    w.settle();
    CHECK_EQ(w.answers.back(), "unreachable: The artist you supplied could not be found");   // a known defect: not a matter of the network
    CHECK_EQ(w.services.asked(), "lastfm lastfm lastfm lastfm");   // three tries, then one. Nor is Wikipedia asked

    Biography old{.artistName = "Quiet Harbour"};
    old.biography = "Old.";
    w.store->keep(old, "Quiet Harbour");
    w.executor->runAll();
    w.start("Quiet Harbour", true);
    w.settle();
    CHECK_EQ(w.answers.back(), "- | Old. | 0 kept");
    w.clock->advance(kBiographyFresh + std::chrono::seconds(1));
    w.log->all.clear();
    w.start();
    w.settle();
    CHECK_EQ(w.answers.back(), "- | Old. | 0 kept stale");
    CHECK_EQ(w.services.http->requests().size(), 6);
    CHECK_EQ(w.log->all.front(), "[Biography] Have stale cache for Quiet Harbour, will fetch fresh");
    CHECK_EQ(w.log->all.back(), "[Biography] API error, returning stale cache for Quiet Harbour");
}

TEST(renewed) {
    World w;
    Biography old{.artistName = "Quiet Harbour"};
    old.biography = "Old.";
    w.store->keep(old, "Quiet Harbour");
    w.start("Quiet Harbour", true);
    w.settle();
    CHECK(w.answers == std::vector<std::string>({kWhole}));
    CHECK_EQ(w.kept(), kWhole + " kept");
}

TEST(gone_while_it_asks) {
    for (const char* at : {"lastfm", "id", "wikipedia"}) {
        World w;
        w.start();
        w.until(at);
        const std::size_t asked = w.services.http->requests().size();
        const int answered = w.services.answered;
        w.lookup.reset();
        w.settle();
        CHECK_EQ(w.services.answered, answered);                   // the request on its way is stopped
        CHECK(w.answers.empty());
        CHECK_EQ(w.services.http->requests().size(), asked);
        CHECK_EQ(w.kept(), "nothing");
    }
    World w;
    w.start();
    w.lookup.reset();
    w.settle();
    CHECK(w.answers.empty() && w.services.asked().empty());
}

// The answer is posted, but the main thread hasn't seen it yet.
TEST(gone_at_the_last_moment) {
    World nameless;
    nameless.start("");
    nameless.lookup.reset();
    nameless.executor->runAll();
    CHECK(nameless.answers.empty());

    World kept;
    kept.store->keep({.artistName = "Quiet Harbour"}, "Quiet Harbour");
    kept.start();
    kept.executor->runLane("com.foobar2000.biography.fetcher");
    kept.lookup.reset();
    kept.executor->runAll();
    CHECK(kept.answers.empty() && kept.services.asked().empty());

    World found;
    found.start();
    found.until("wikipedia");
    found.services.http->deliverAll();
    found.executor->runLane("com.foobar2000.biography.fetcher");
    found.lookup.reset();
    found.settle();
    CHECK(found.answers.empty());
    CHECK_EQ(found.kept(), kWhole + " kept");
}
