#include "biography/GalleryLookup.h"
#include "FakeServices.h"
#include "Recorded.h"
using namespace jl;
using namespace jl::biography;

namespace {
const std::string kId = "0a1b2c3d-1111-2222-3333-444455556666";

struct Listener final : GalleryListener {
    std::vector<std::string> heard;
    void galleryStarted() override { heard.push_back("started"); }
    void galleryFinished() override { heard.push_back("finished"); }
    void galleryChanged(const std::vector<ArtistImage>& images) override {
        std::string all = "images";
        for (const ArtistImage& i : images) all += " " + i.url;
        heard.push_back(all);
    }
    void galleryFailed(const Error& why) override { heard.push_back("failed: " + why.message); }
};
using Heard = std::vector<std::string>;

struct World {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>(clock);
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(clock);
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    FakeServices services;
    Listener listener;
    std::shared_ptr<ArtistSources> sources = std::make_shared<ArtistSources>(services.http, *executor, clock, std::make_shared<Lines>(), ServiceKeys{});
    std::shared_ptr<GalleryCache> cache =
        std::make_shared<GalleryCache>("/gallery", galleryJson(), files, executor, clock, std::make_shared<Lines>(), path::Style::Posix);
    std::unique_ptr<GalleryLookup> lookup = open();

    World() {
        services.says("fanarttv", R"({"artistbackground": [{"id": "1", "url": "http://f", "likes": "3"}]})");
        services.says("audiodb", R"({"artists": [{"strArtist": "Quiet Harbour", "strArtistThumb": "http://a"}]})");
        services.says("deezer", R"({"data": [{"name": "Quiet Harbour", "picture_xl": "http://d"}]})");
    }
    std::unique_ptr<GalleryLookup> open() { return std::make_unique<GalleryLookup>(listener, sources, cache, executor, clock, log); }
    void settle() { for (int i = 0; i < 60; ++i) { executor->runAll(); services.http->deliverAll(); executor->runAll(); if (lookup && lookup->loading()) executor->advance(Millis(100)); } }
    // The answer of one source. The others keep quiet.
    void deliver(const std::string& name) {
        executor->runAll();
        for (std::size_t n = 0; n < services.http->waiting(); ++n)
            if (FakeServices::nameOf(services.http->requests()[n]) == name) { CHECK(services.http->deliver(n)); return; }
        CHECK(false);
    }
};
}

TEST(all_sources_at_once) {
    World w;
    w.lookup->start("Quiet Harbour", kId, "http://l");
    CHECK(w.lookup->loading() && w.listener.heard.empty());
    w.executor->runAll();
    CHECK(w.listener.heard == Heard({"started"}));
    CHECK_EQ(w.services.http->waiting(), 3);
    CHECK(!w.files->exists("/gallery/x"));
    w.services.http->deliver();
    w.services.http->deliver();
    w.executor->runAll();
    CHECK(w.lookup->loading() && w.listener.heard.size() == 1);    // until the last one has answered
    w.services.http->deliver();
    CHECK(w.lookup->loading());
    w.settle();
    CHECK(!w.lookup->loading());
    CHECK(w.listener.heard.size() == 3 && w.listener.heard[1] == "finished" && w.listener.heard[2].starts_with("images http://f "));
    CHECK(w.lookup->gallery()->images.size() == 3 && w.lookup->gallery()->mbid == kId && w.lookup->gallery()->fetchedAt == w.clock->wall());
    CHECK(w.log->all == Heard({"[Gallery/Coordinator] Fetching for Quiet Harbour (mbid: " + kId + ", fallback: yes)", "[Gallery/Coordinator] Fetch complete: 3 images"}));

    const std::string images = w.listener.heard[2];
    w.listener.heard.clear();
    w.lookup->start("quiet harbour", {}, {});                      // kept: no start and no end
    CHECK(!w.lookup->loading() && w.lookup->artist() == "quiet harbour" && w.lookup->gallery());
    w.settle();
    CHECK(w.listener.heard == Heard({images}));
    CHECK_EQ(w.services.http->requests().size(), 3);
}

TEST(without_a_name_or_an_id) {
    World w;
    w.lookup->start("", kId, "http://l");
    w.settle();
    CHECK(w.listener.heard.empty() && !w.lookup->loading() && w.services.asked().empty());
    for (const std::optional<std::string>& none : {std::optional<std::string>(), std::optional<std::string>("")}) {
        World v;
        v.lookup->start("Quiet Harbour", none, {});
        v.settle();
        CHECK(v.services.asked().find("fanarttv") == std::string::npos);
        CHECK_EQ(v.services.http->requests().size(), 2);
        CHECK_EQ(v.lookup->gallery()->images.size(), 2);
    }
}

TEST(the_same_artist_twice) {
    World w;
    w.lookup->start("Quiet Harbour", {}, {});
    w.lookup->start("Quiet Harbour", kId, {});
    w.settle();
    CHECK_EQ(w.services.http->requests().size(), 2);
    CHECK_EQ(w.listener.heard.size(), 3);
    CHECK_EQ(w.log->all[2], "[Gallery/Coordinator] Already loading Quiet Harbour, skipping");
}

TEST(another_artist_meanwhile) {
    World w;
    w.lookup->start("Slow River", {}, {});
    w.executor->runAll();
    w.lookup->start("Quiet Harbour", {}, {});
    w.settle();
    CHECK_EQ(w.listener.heard.size(), 5);
    CHECK(Heard(w.listener.heard.begin(), w.listener.heard.begin() + 4) == Heard({"started", "finished", "started", "finished"}));
    CHECK(w.lookup->artist() == "Quiet Harbour" && w.lookup->gallery()->artistName == "Quiet Harbour");
    CHECK(!w.cache->find("Slow River") && w.cache->find("Quiet Harbour"));
}

// The last answer of the first artist is in, but the main thread hasn't seen it yet.
TEST(another_artist_at_the_last_moment) {
    World w;
    w.lookup->start("Quiet Harbour", {}, {});
    w.executor->runAll();
    w.services.http->deliverAll();
    w.lookup->start("Slow River", {}, {});
    w.executor->runAll();
    CHECK(w.listener.heard == Heard({"started", "finished", "started"}));
    CHECK(w.lookup->loading() && !w.lookup->gallery());
}

TEST(nothing_found) {
    World w;
    w.services.says("deezer", R"({"data": []})");
    w.services.fails("audiodb");
    w.lookup->start("Quiet Harbour", {}, {});
    w.settle();
    CHECK(w.listener.heard == Heard({"started", "finished", "images"}));   // Deezer did answer
    CHECK(w.lookup->gallery() && w.lookup->gallery()->images.empty());
    CHECK_EQ(w.log->all.back(), "[Gallery/Coordinator] Fetch complete: 0 images (first error: no luck)");

    w.listener.heard.clear();
    w.services.fails("deezer");
    w.lookup->start("Quiet Harbour", {}, {});                      // an empty gallery isn't kept
    w.settle();
    CHECK(w.listener.heard == Heard({"started", "finished", "failed: no luck"}));

    w.listener.heard.clear();
    w.lookup->start("Quiet Harbour", {}, "http://l");
    w.settle();
    CHECK(w.listener.heard == Heard({"started", "finished", "images http://l"}));
    w.listener.heard.clear();
    w.lookup->start("Quiet Harbour", {}, {});                      // a known defect: for a day this is all
    w.settle();
    CHECK(w.listener.heard == Heard({"images http://l"}));
}

TEST(after_fifteen_seconds_what_there_is_will_do) {
    World w;
    w.lookup->start("Quiet Harbour", kId, {});
    w.deliver("audiodb");
    w.executor->advance(Millis(14999));
    CHECK(w.lookup->loading());
    w.executor->advance(Millis(1));
    CHECK(!w.lookup->loading());
    w.executor->runAll();
    CHECK(w.listener.heard == Heard({"started", "finished", "images http://a"}));
    w.settle();                                                    // too late
    CHECK_EQ(w.listener.heard.size(), 3);
    CHECK_EQ(w.lookup->gallery()->images.size(), 1);
    CHECK_EQ(w.cache->find("Quiet Harbour")->images.size(), 1);
    CHECK_EQ(w.log->all[1], "[Gallery/Coordinator] Overall timeout reached");
}

TEST(the_limit_of_a_lookup_that_is_over) {
    World w;
    w.lookup->start("Quiet Harbour", {}, {});
    w.settle();
    w.executor->advance(Millis(10000));
    w.lookup->start("Slow River", {}, {});
    w.executor->advance(Millis(10000));
    CHECK(w.lookup->loading());                                    // it has 5 seconds left
    w.executor->advance(Millis(5000));
    CHECK(!w.lookup->loading());
    w.executor->runAll();
    CHECK_EQ(w.listener.heard.back(), "images");
}

TEST(cancelled) {
    World w;
    w.lookup->start("Quiet Harbour", {}, {});
    w.settle();
    w.listener.heard.clear();
    w.lookup->cancel();                                            // nothing to end
    w.lookup->start("Slow River", {}, {});
    w.lookup->cancel();
    w.lookup->cancel();
    CHECK(!w.lookup->loading() && w.listener.heard.empty());
    w.settle();
    w.executor->advance(Millis(20000));
    CHECK(w.listener.heard == Heard({"started", "finished"}));
    CHECK(w.lookup->artist() == "Slow River" && w.lookup->gallery()->artistName == "Quiet Harbour");
}

TEST(gone_while_it_loads) {
    World w;
    w.lookup->start("Quiet Harbour", kId, {});
    w.executor->runAll();
    w.lookup.reset();
    w.settle();
    w.executor->advance(Millis(20000));
    CHECK(w.listener.heard == Heard({"started"}));
    CHECK(!w.cache->find("Quiet Harbour"));
}

// What is said to the listener is posted, but the main thread hasn't seen it yet.
TEST(gone_at_the_last_moment) {
    World w;
    w.lookup->start("Quiet Harbour", kId, {});
    w.lookup->cancel();
    w.lookup.reset();
    w.executor->runAll();
    CHECK(w.listener.heard.empty());
}

TEST(the_requests_stop) {
    World cancelled, gone, next;
    for (World* w : {&cancelled, &gone, &next}) {
        w->lookup->start("Quiet Harbour", kId, {});
        w->executor->runAll();
        CHECK_EQ(w->services.http->waiting(), 3);
    }
    cancelled.lookup->cancel();
    gone.lookup.reset();
    next.lookup->start("Slow River", kId, {});
    for (World* w : {&cancelled, &gone, &next}) {
        for (int i = 0; i < 3; ++i) w->services.http->deliver();
        CHECK_EQ(w->services.answered, 0);
    }
}
