#include "album_art/ArtworkSearch.h"
#include "album_art/Deezer.h"
#include "common/Text.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::album_art;

namespace {

struct FakeSource final : ArtworkSource {
    FakeSource(std::string i, std::string n) : id_(std::move(i)), name_(std::move(n)) {}
    const char* id() const override { return id_.c_str(); }
    const char* name() const override { return name_.c_str(); }
    bool configured() const override { return on; }
    void search(const TrackInfo& track, Done done) override {
        artists.push_back(track.artist);
        if (atOnce) done(*atOnce, std::nullopt); else waiting.push_back(std::move(done));
    }
    void cancel() override { ++cancels; }
    void end(std::vector<RemoteArtwork> artwork, std::optional<SourceError> error = {}) {
        const Done done = std::move(waiting.front());
        waiting.erase(waiting.begin());
        done(std::move(artwork), std::move(error));
    }

    std::string id_, name_;
    bool on = true;
    std::optional<std::vector<RemoteArtwork>> atOnce;
    std::vector<Done> waiting;
    std::vector<std::string> artists;
    int cancels = 0;
};

struct TestLog final : Log {
    void line(std::string_view text) override { lines.emplace_back(text); }
    std::vector<std::string> lines;
};

RemoteArtwork picture(std::string source, std::optional<std::string> link, RemoteType type = RemoteType::Front, double size = 0) {
    RemoteArtwork a;
    a.sourceId = std::move(source);
    a.fullUrl = std::move(link);
    a.type = type;
    a.resolution = {size, size};
    return a;
}

TrackInfo track(std::string artist = "Artist") {
    TrackInfo t;
    t.artist = t.albumArtist = std::move(artist);
    t.album = "Album";
    return t;
}

struct Panel {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<TestLog> log = std::make_shared<TestLog>();
    std::vector<std::string> events;
    std::vector<RemoteArtwork> found;
    bool online = true;
    std::shared_ptr<ArtworkSearch> search;

    explicit Panel(ArtworkSources sources, std::shared_ptr<ManualExecutor> shared = nullptr) {
        if (shared) executor = std::move(shared);
        search = std::make_shared<ArtworkSearch>(std::move(sources), executor, [this] { return online; }, log, SearchEvents{
            .started = [this] { events.push_back("start"); },
            .progress = [this](const std::string& text) { events.push_back(text); },
            .found = [this](const std::vector<RemoteArtwork>& a) {
                std::string names;
                for (const RemoteArtwork& each : a) names += " " + each.fullUrl.value_or("");
                events.push_back("found" + names);
                found = a;
            },
            .failed = [this](const SourceError& e) { events.push_back("failed " + std::to_string(static_cast<int>(e.code)) + " " + e.message); },
            .completed = [this] { events.push_back("complete"); }});
    }
    // What has happened since the last look, once all has settled.
    std::string look() {
        executor->runMain();
        const std::string out = text::join(events, "|");
        events.clear();
        return out;
    }
};

struct Two : Panel {
    std::shared_ptr<FakeSource> a, b;
    explicit Two(std::shared_ptr<FakeSource> first = std::make_shared<FakeSource>("alpha", "Alpha"), std::shared_ptr<FakeSource> second = std::make_shared<FakeSource>("beta", "Beta"))
        : Panel({first, second}), a(first), b(second) {}
};

TEST(findsAndMerges) {
    Two t;
    t.a->atOnce = {picture("alpha", "1", RemoteType::Front, 1000), picture("alpha", "shared", RemoteType::Front, 500)};
    t.b->atOnce = {picture("beta", "shared", RemoteType::Front, 500), picture("beta", "2", RemoteType::Back, 800)};
    t.search->search(track());
    CHECK(t.events.empty());                                       // nothing from inside the call
    CHECK(t.search->searching());
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|found 1 shared|Searching Beta|found 1 shared 2|3 images found|complete");
    CHECK(!t.search->searching());
    CHECK_EQ(t.found.size(), 3u);
    CHECK_EQ(t.found[1].sourceId, "alpha");
    CHECK(t.found[2].type == RemoteType::Back);
    CHECK_EQ(t.a->artists.size(), 1u);
    CHECK_EQ(t.a->cancels, 0);
    CHECK(t.log->lines.empty());
}

TEST(order) {
    Two t;
    t.search->search(track());
    t.b->end({picture("beta", "b1", RemoteType::Booklet), picture("beta", "b2", RemoteType::Front, 10), picture("beta", std::nullopt, RemoteType::Front, 10),
              picture("beta", "", RemoteType::Front, 10)});
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|found b2 b1|Searching Alpha");
    t.a->end({picture("alpha", "a1", RemoteType::Front, 10), picture("unknown", "a2", RemoteType::Front, 10), picture("alpha", "b1", RemoteType::Front, 99),
              picture("alpha", "a3", RemoteType::Front, 11), picture("alpha", "a4", RemoteType::Front, 10)});
    CHECK_EQ(t.look(), "found a3 a1 a4 b2 a2 b1|6 images found|complete");
}

// So many, of three sizes in turn, that an unstable sort would mix up the equal ones.
TEST(equalOnesStayInTheirOrder) {
    Two t;
    t.search->search(track());
    std::vector<RemoteArtwork> all;
    for (int i = 0; i < 300; ++i) all.push_back(picture("alpha", std::to_string(i), RemoteType::Front, 3 - i % 3));
    t.a->end(all);
    t.b->end({});
    t.look();
    CHECK_EQ(t.found.size(), 300u);
    for (std::size_t i = 0; i < t.found.size(); ++i) CHECK_EQ(t.found[i].fullUrl.value_or(""), std::to_string(i % 100 * 3 + i / 100));
}

TEST(errors) {
    Two t;
    t.search->search(track());
    t.a->end({picture("alpha", "a1")});
    t.b->end({}, SourceError{ArtworkError::Timeout, "Request timed out"});
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|found a1|Searching Beta|found a1|1 images found|complete");
    CHECK_EQ(text::join(t.log->lines, "|"), "Beta search failed: Request timed out");

    t.search->search(track());
    t.a->end({}, SourceError{ArtworkError::Timeout, "Request timed out"});
    t.b->end({});
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|Searching Beta|0 images found|failed 1005 No artwork found|complete");
    CHECK(!t.search->searching());
}

TEST(refused) {
    Two t;
    TrackInfo noAlbum = track(), noArtist = track("");
    noAlbum.album.clear();
    noArtist.albumArtist = "Somebody";
    for (const TrackInfo& bad : {noAlbum, noArtist}) {
        t.search->search(bad);
        CHECK(t.events.empty());
        CHECK_EQ(t.look(), "failed 1006 Missing artist or album");
    }
    t.online = false;
    t.search->search(track());
    CHECK_EQ(t.look(), "failed 1001 Network unavailable");
    t.online = true;
    t.a->on = t.b->on = false;
    t.search->search(track());
    CHECK_EQ(t.look(), "failed 1003 No artwork sources configured");
    CHECK(!t.search->searching());
    CHECK(t.a->artists.empty());

    // One that ends a running search ends it all the same.
    t.a->on = true;
    t.search->search(track());
    t.search->search(noAlbum);
    CHECK_EQ(t.look(), "failed 1006 Missing artist or album");
    CHECK_EQ(t.a->cancels, 1);
}

TEST(sourceThatIsOff) {
    Two t;
    t.b->on = false;
    t.a->atOnce = {picture("alpha", "a")};
    t.search->search(track());
    CHECK_EQ(t.look(), "start|Searching Alpha|found a|1 images found|complete");
    CHECK(t.b->artists.empty());
    // A cancel goes to all, also to the ones that weren't asked.
    t.a->atOnce.reset();
    t.search->search(track());
    t.search->cancel();
    CHECK_EQ(t.b->cancels, 1);
}

TEST(lateAnswerOfAnOlderSearch) {
    Two t;
    t.b->on = false;
    t.search->search(track());
    t.search->cancel();
    CHECK_EQ(t.a->cancels, 1);
    t.search->search(track());
    t.a->end({picture("alpha", "stale")});
    CHECK_EQ(t.look(), "start|Searching Alpha");
    CHECK(t.search->searching());
    t.a->end({picture("alpha", "fresh")});
    CHECK_EQ(t.look(), "found fresh|1 images found|complete");
}

TEST(cancelled) {
    Two t;
    t.search->cancel();
    CHECK_EQ(t.a->cancels, 0);
    t.search->search(track());
    t.search->cancel();
    CHECK(!t.search->searching());
    CHECK_EQ(t.look(), "");
    t.a->end({picture("alpha", "late")});
    CHECK_EQ(t.look(), "");

    // Between the last answer and its events.
    t.search->search(track());
    t.look();
    t.b->end({});
    t.a->waiting.erase(t.a->waiting.begin(), t.a->waiting.end() - 1);
    t.a->end({picture("alpha", "a")});
    t.search->cancel();
    CHECK_EQ(t.look(), "");
    t.executor->advance(Millis(60000));
    CHECK_EQ(t.look(), "");
}

TEST(timeout) {
    Two t;
    t.search->search(track());
    t.a->end({picture("alpha", "a")});
    t.look();
    t.executor->advance(Millis(44999));
    CHECK_EQ(t.look(), "");
    t.executor->advance(Millis(1));
    CHECK_EQ(t.look(), "failed 1002 Search timed out|complete");
    CHECK_EQ(t.a->cancels, 1);
    CHECK_EQ(t.b->cancels, 1);
    CHECK(!t.search->searching());
    CHECK_EQ(text::join(t.log->lines, "|"), "Global search timeout after 45s");
    t.b->end({picture("beta", "late")});
    CHECK_EQ(t.look(), "");

    // Each search has its own time.
    t.search->search(track());
    t.executor->advance(Millis(30000));
    t.search->search(track());
    t.look();
    t.executor->advance(Millis(30000));
    CHECK_EQ(t.look(), "");
    t.executor->advance(Millis(15000));
    CHECK_EQ(t.look(), "failed 1002 Search timed out|complete");
}

TEST(panelGone) {
    Two t;
    t.search->search(track());
    t.b->end({picture("beta", "b")});
    t.search.reset();
    t.a->end({});
    t.executor->advance(Millis(60000));
    CHECK_EQ(t.look(), "");
    CHECK_EQ(t.a->cancels, 0);
}

// A cancel in one panel stops the request of the other, whose search then runs out of time.
TEST(twoPanelsShareTheSources) {
    const auto executor = std::make_shared<ManualExecutor>();
    const auto http = std::make_shared<FakeHttp>([](const HttpRequest&) { return FakeHttp::text(200, R"({"data":[{"cover_xl":"https://img.example/a.jpg"}]})"); });
    const auto deezer = std::make_shared<AlbumSearchSource>(kDeezer, http, executor);
    Panel one({deezer}, executor), two({deezer}, executor);
    one.search->search(track("One"));
    two.search->search(track("Two"));
    one.search->cancel();
    http->deliverAll();
    CHECK_EQ(two.look(), "start|Searching Deezer");
    CHECK_EQ(one.look(), "");
    executor->advance(Millis(45000));
    CHECK_EQ(two.look(), "failed 1002 Search timed out|complete");

    // If the first searches again at once, the other hears that its request was cancelled.
    one.search->search(track("One"));
    two.search->search(track("Two"));
    one.search->search(track("One again"));
    http->deliverAll();
    CHECK_EQ(two.look(), "start|Searching Deezer|0 images found|failed 1005 No artwork found|complete");
    CHECK_EQ(two.log->lines.back(), "Deezer search failed: cancelled");
    CHECK_EQ(one.look(), "start|Searching Deezer|found https://img.example/a.jpg|1 images found|complete");

    // Without it both are answered.
    one.search->search(track("One"));
    two.search->search(track("Two"));
    http->deliverAll();
    CHECK_EQ(two.look(), "start|Searching Deezer|found https://img.example/a.jpg|1 images found|complete");
    CHECK_EQ(one.look(), "start|Searching Deezer|found https://img.example/a.jpg|1 images found|complete");
}

}  // namespace
