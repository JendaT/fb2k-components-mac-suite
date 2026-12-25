#define _CRT_SECURE_NO_WARNINGS                                    // getenv
#include "biography/BiographyPanel.h"
#include "FakeServices.h"
#include "Recorded.h"
#include "TemporaryFile.h"
using namespace jl;
using namespace jl::biography;

namespace {
const std::string kId = "0a1b2c3d-1111-2222-3333-444455556666";
constexpr Millis kSettle{300};

// The panel, as lines of what it was told.
struct View final : PanelView {
    std::vector<std::string> told;
    std::function<void()> whileOpening;                            // what a modal lightbox lets happen before it reads its pictures
    std::string take() {                                           // what came since the last time
        std::string all;
        for (const std::string& s : told) all += (all.empty() ? "" : "; ") + s;
        told.clear();
        return all;
    }
    void showState(PanelState state) override {
        const char* names[] = {"EMPTY", "LOADING", "CONTENT", "OFFLINE", "ERROR"};
        told.push_back(names[static_cast<int>(state)]);
    }
    void setEmptyMessage(const std::string& text) override { told.push_back(text); }
    void setLoadingMessage(const std::string& text) override { told.push_back(text); }
    void setError(const std::string& title, const std::string& detail) override { told.push_back(title + " / " + detail); }
    void setBiography(const Biography& b) override { told.push_back(b.artistName + ": " + b.biography.value_or("-")); }
    void setGalleryLoading(bool loading) override { told.push_back(loading ? "strip loads" : "strip loaded"); }
    void setGallery(const std::vector<ArtistImage>& images) override { told.push_back("strip" + list(images)); }
    void openLightbox(const std::vector<ArtistImage>& images, std::size_t index) override {
        if (whileOpening) whileOpening();
        told.push_back("lightbox" + list(images) + " at " + std::to_string(index));
    }
    static std::string list(const std::vector<ArtistImage>& images) {
        std::string all;
        for (const ArtistImage& i : images) all += " " + i.url;
        return all;
    }
};

struct World {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>(clock);
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(clock);
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    FakeServices services;
    TemporaryFile file;
    std::shared_ptr<ArtistSources> sources = std::make_shared<ArtistSources>(services.http, *executor, clock, std::make_shared<Lines>(), ServiceKeys{});
    std::shared_ptr<BiographyStore> store = std::make_shared<BiographyStore>(file.path, *executor, clock, std::make_shared<Lines>());
    std::shared_ptr<GalleryCache> cache =
        std::make_shared<GalleryCache>("/gallery", galleryJson(), files, executor, clock, std::make_shared<Lines>(), path::Style::Posix);
    std::shared_ptr<BiographyLookup> lookup = std::make_shared<BiographyLookup>(sources, store, executor, std::make_shared<Lines>());
    View view;
    std::unique_ptr<BiographyPanel> panel = open(view);

    World() {
        view.take();
        knows("Quiet Harbour", "Slow songs.");
    }
    std::unique_ptr<BiographyPanel> open(View& v) {
        auto made = std::make_unique<BiographyPanel>(v, lookup, sources, cache, executor, clock, log);
        made->open();
        return made;
    }
    // Last.fm has this, and Fanart.tv a picture.
    void knows(const std::string& name, const std::string& text) {
        services.says("lastfm", R"({"artist": {"name": ")" + name + R"(", "mbid": ")" + kId + R"(", "bio": {"content": ")" + text + R"("}}})");
        services.says("fanarttv", R"({"artistbackground": [{"id": "1", "url": "http://f", "likes": "3"}, {"id": "2", "url": "http://g", "likes": "1"}]})");
    }
    // Time passes, since some services allow one request a second, and a lost connection is asked again.
    void settle() {
        for (int i = 0; i < 110; ++i) { executor->runAll(); services.http->deliverAll(); executor->advance(Millis(100)); }
        executor->runAll();
    }
    std::string after(const std::string& artist) {
        panel->setArtist(artist);
        settle();
        return view.take();
    }
};
const std::string kWhole = "LOADING; Loading biography for Quiet Harbour...; Quiet Harbour: Slow songs.; CONTENT; strip loads; strip loads; strip loaded; strip loaded; "
                           "strip http://f http://g";
}

TEST(from_the_start_to_the_pictures) {
    World w;
    View view;
    const auto panel = w.open(view);
    CHECK_EQ(view.take(), "EMPTY");
    w.executor->runAll();
    CHECK_EQ(view.take(), "");
    CHECK_EQ(w.services.asked(), "");
    CHECK_EQ(w.after("Quiet Harbour"), kWhole);
    CHECK_EQ(w.services.asked(), "lastfm fanarttv audiodb deezer");
    CHECK(w.log->all.size() > 1 && w.log->all[0] == "[Gallery] Fetching gallery for: Quiet Harbour (mbid: " + kId + ", fallback: no)");
    CHECK_EQ(w.after("Quiet Harbour"), "");                        // the next track
    CHECK_EQ(w.after(""), "No track playing; EMPTY");
    CHECK_EQ(w.after(""), "No track playing");
    // What is kept comes without a start or an end of the pictures' lookup.
    CHECK_EQ(w.after("Quiet Harbour"), "LOADING; Loading biography for Quiet Harbour...; Quiet Harbour: Slow songs.; CONTENT; strip loads; strip loaded; strip http://f http://g");
    CHECK_EQ(w.services.http->requests().size(), 4);
}

TEST(a_moment_passes_before_the_lookup) {
    World w;
    w.panel->setArtist("First");
    w.executor->advance(kSettle - Millis(1));
    CHECK_EQ(w.view.take(), "");
    w.panel->setArtist("Second");                                  // the time begins anew
    w.executor->advance(kSettle - Millis(1));
    CHECK_EQ(w.view.take(), "");
    w.executor->advance(Millis(1));
    CHECK_EQ(w.view.take(), "LOADING; Loading biography for Second...");
    w.panel->setArtist("Third");
    w.panel->setArtist("");
    w.executor->advance(Millis(1000));
    CHECK_EQ(w.view.take(), "No track playing; EMPTY");
}

TEST(not_while_a_menu_is_open) {
    World w;
    w.executor->setTracking(true);
    w.panel->setArtist("Quiet Harbour");
    w.executor->advance(Millis(5000));
    CHECK_EQ(w.view.take(), "");
    w.executor->setTracking(false);
    w.executor->advance(Millis(0));
    CHECK_EQ(w.view.take(), "LOADING; Loading biography for Quiet Harbour...");
}

TEST(there_and_back) {
    World w;
    w.after("Quiet Harbour");
    w.panel->setArtist("Other");
    w.executor->advance(kSettle - Millis(1));
    w.panel->setArtist("Quiet Harbour");
    w.executor->advance(kSettle);
    CHECK_EQ(w.view.take(), "");
    CHECK_EQ(w.after("Other").substr(0, 7), "LOADING");
}

TEST(no_biography) {
    World w;
    w.knows("Quiet Harbour", "");
    CHECK_EQ(w.after("quiet harbour"), "LOADING; Loading biography for quiet harbour...; No biography found for quiet harbour; EMPTY");
    CHECK_EQ(w.services.asked(), "lastfm links");                  // no pictures either
}

TEST(errors_and_retry) {
    World w;
    w.services.fails("lastfm");
    const std::string failed = "LOADING; Loading biography for Quiet Harbour...; Unable to load biography / Check your internet connection and try again.; ERROR";
    CHECK_EQ(w.after("Quiet Harbour"), failed);
    CHECK_EQ(w.after("Quiet Harbour"), "");                        // the artist didn't change
    w.panel->retry();
    CHECK_EQ(w.view.take(), "LOADING; Loading biography for Quiet Harbour...");
    w.settle();
    CHECK_EQ("LOADING; Loading biography for Quiet Harbour...; " + w.view.take(), failed);
    w.knows("Quiet Harbour", "Slow songs.");
    w.panel->retry();
    w.settle();
    CHECK_EQ(w.view.take(), kWhole);

    // Retry goes past what is kept.
    w.knows("Quiet Harbour", "New songs.");
    w.panel->retry();
    w.settle();
    CHECK(w.view.take().find("Quiet Harbour: New songs.; CONTENT") != std::string::npos);

    // Without an artist there is nothing to retry.
    w.after("");
    const std::size_t asked = w.services.http->requests().size();
    w.panel->retry();
    w.settle();
    CHECK_EQ(w.view.take(), "");
    CHECK_EQ(w.services.http->requests().size(), asked);
}

TEST(an_old_biography) {
    World w;
    w.after("Quiet Harbour");
    w.after("");
    w.clock->sleep(std::chrono::hours(24 * 8));
    w.services.fails("lastfm");
    w.services.fails("fanarttv");
    CHECK_EQ(w.after("Quiet Harbour"), "LOADING; Loading biography for Quiet Harbour...; Quiet Harbour: Slow songs.; OFFLINE; strip loads; strip loads; strip loaded; "
                                       "strip loaded; strip");
}

TEST(pictures_that_fail) {
    World w;
    for (const char* name : {"fanarttv", "audiodb", "deezer"}) w.services.fails(name);
    CHECK_EQ(w.after("Quiet Harbour"), "LOADING; Loading biography for Quiet Harbour...; Quiet Harbour: Slow songs.; CONTENT; strip loads; strip loads; strip loaded; "
                                       "strip loaded; strip");
    CHECK(w.log->all.back().starts_with("[Gallery] Coordinator failed with error: "));
    w.panel->pickImage(0);
    CHECK_EQ(w.view.take(), "");
}

// Last.fm's name counts for the pictures, and its picture steps in.
TEST(what_the_pictures_are_asked_with) {
    World w;
    w.services.says("lastfm", R"({"artist": {"name": "Quiet Harbour", "image": [{"#text": "http://l", "size": "mega"}], "bio": {"content": "x"}}})");
    w.services.says("audiodb", R"({"artists": null})");
    w.services.says("deezer", R"({"data": [{"name": "Quiet Harbour", "picture_xl": "http://d"}]})");
    CHECK(w.after("QUIET harbour").ends_with("strip http://d"));
    CHECK_EQ(w.services.asked(), "lastfm id audiodb deezer");      // without an id Fanart.tv isn't asked
    for (const HttpRequest& r : w.services.http->requests())
        if (const std::string name = FakeServices::nameOf(r); name == "deezer" || name == "audiodb") CHECK(r.url.find("Quiet%20Harbour") != r.url.npos);
    CHECK(std::ranges::find(w.log->all, "[Gallery] Fetching gallery for: Quiet Harbour (mbid: nil, fallback: yes)") != w.log->all.end());
    w.services.says("lastfm", R"({"artist": {"name": "Other", "image": [{"#text": "http://l", "size": "mega"}], "bio": {"content": "x"}}})");
    CHECK(w.after("other").ends_with("strip http://l"));
}

TEST(a_click_on_a_picture) {
    World w;
    w.panel->pickImage(0);
    CHECK_EQ(w.view.take(), "");
    w.after("Quiet Harbour");
    w.panel->pickImage(1);
    CHECK_EQ(w.view.take(), "lightbox http://f http://g at 1");
    w.panel->pickImage(2);
    CHECK_EQ(w.view.take(), "");
}

TEST(the_artist_changes_while_the_lightbox_is_open) {
    World w;
    w.after("Quiet Harbour");
    w.services.says("lastfm", R"({"artist": {"name": "Other", "bio": {"content": "x"}}})");
    w.services.says("deezer", R"({"data": [{"name": "Other", "picture_xl": "http://d"}]})");
    w.view.whileOpening = [&] { CHECK(w.after("Other").ends_with("strip http://d")); };
    w.panel->pickImage(1);
    CHECK_EQ(w.view.take(), "lightbox http://f http://g at 1");
    // Or the panel is closed.
    w.view.whileOpening = [&] { w.panel.reset(); };
    w.panel->pickImage(0);
    CHECK_EQ(w.view.take(), "lightbox http://d at 0");
}

TEST(old_answers_are_dropped) {
    World w;
    w.panel->setArtist("Quiet Harbour");
    w.executor->advance(kSettle);
    w.executor->runAll();
    w.services.http->deliver();
    w.executor->runAll();
    CHECK_EQ(w.view.take(), "LOADING; Loading biography for Quiet Harbour...; Quiet Harbour: Slow songs.; CONTENT; strip loads; strip loads");

    // One that is on its way to the main thread when the artist goes.
    w.panel->setArtist("Quiet HARBOUR");
    w.executor->advance(kSettle);
    w.view.take();
    w.executor->runLane("com.foobar2000.biography.fetcher");       // from what is kept
    w.panel->setArtist("");
    CHECK_EQ(w.view.take(), "No track playing; EMPTY");
    w.executor->runMain();
    CHECK_EQ(w.view.take(), "");

    // The same if another lookup begins.
    w.panel->setArtist("Quiet HARBOUR");
    w.executor->advance(kSettle);
    w.executor->runLane("com.foobar2000.biography.fetcher");
    w.view.take();
    w.panel->retry();
    w.executor->runMain();
    CHECK_EQ(w.view.take(), "Loading biography for Quiet HARBOUR...");
}

TEST(a_stop_stops_the_request) {
    World w;
    w.panel->setArtist("Quiet Harbour");
    w.executor->advance(kSettle);
    w.executor->runAll();
    CHECK_EQ(w.services.http->waiting(), 1);
    w.panel->setArtist("");
    w.settle();
    CHECK_EQ(w.services.answered, 0);
}

// Until the next one's time has come, the answer to the one before is shown.
TEST(an_answer_while_the_next_one_waits) {
    World w;
    w.panel->setArtist("Quiet Harbour");
    w.executor->advance(kSettle);
    w.executor->runAll();
    w.view.take();
    w.panel->setArtist("Next");
    w.services.http->deliver();
    w.executor->runAll();
    CHECK(w.view.take().starts_with("Quiet Harbour: Slow songs.; CONTENT"));
    w.executor->advance(kSettle);
    CHECK(w.view.take().ends_with("LOADING; Loading biography for Next..."));
}

TEST(known_fault_a_stop_leaves_the_pictures_lookup) {
    World w;
    w.panel->setArtist("Quiet Harbour");
    w.executor->advance(kSettle);
    w.executor->runAll();
    w.services.http->deliver();
    w.executor->runAll();
    CHECK_EQ(w.services.http->waiting(), 3);
    w.view.take();
    w.panel->setArtist("");
    CHECK_EQ(w.view.take(), "No track playing; EMPTY");
    w.settle();
    CHECK_EQ(w.view.take(), "strip loaded; strip loaded; strip http://f http://g");
}

TEST(known_fault_two_panels_with_one_lookup) {
    World w;
    View second;
    auto other = w.open(second);
    w.panel->setArtist("Quiet Harbour");
    other->setArtist("Quiet Harbour");
    w.settle();
    CHECK_EQ(w.view.take(), "LOADING; Loading biography for Quiet Harbour...");   // and stays so
    CHECK(second.take().find("CONTENT") != std::string::npos);
    CHECK_EQ(w.after("Quiet Harbour"), "");

    // One that is closed takes the other's along.
    w.after("");
    w.panel->setArtist("Quiet HARBOUR");
    w.executor->advance(kSettle);
    w.view.take();
    other.reset();
    w.settle();
    CHECK_EQ(w.view.take(), "");
}

TEST(panels_with_a_lookup_each) {
    World w;
    View second;
    BiographyPanel other(second, std::make_shared<BiographyLookup>(w.sources, w.store, w.executor, w.log), w.sources, w.cache, w.executor, w.clock, w.log);
    w.panel->setArtist("Quiet Harbour");
    other.setArtist("Quiet Harbour");
    w.settle();
    CHECK(w.view.take().find("CONTENT") != std::string::npos);
    CHECK(second.take().find("CONTENT") != std::string::npos);
}

TEST(gone) {
    for (const int until : {0, 1, 2, 3, 4}) {                      // while it waits, asks, has the answer, asks for pictures, has them
        World w;
        w.panel->setArtist("Quiet Harbour");
        if (until > 0) w.executor->advance(kSettle);
        if (until > 1) { w.executor->runLane("com.foobar2000.biography.fetcher"); w.services.http->deliverAll(); w.executor->runLane("com.foobar2000.biography.fetcher"); }
        if (until > 2) w.executor->runAll();
        if (until > 3) w.services.http->deliverAll();
        w.view.take();
        w.panel.reset();
        w.settle();
        CHECK_EQ(w.view.take(), "");
        CHECK(until > 0 || w.services.asked().empty());
    }
}
