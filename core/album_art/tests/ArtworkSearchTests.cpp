#include "album_art/ArtworkSearch.h"
#include "album_art/Deezer.h"
#include "album_art/ITunes.h"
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
    void search(const TrackInfo& track, Millis budget, Done done) override {
        CHECK_EQ(budget.count(), 35000);
        artists.push_back(track.artist);
        if (atOnce) done(*atOnce, std::nullopt); else waiting.push_back(std::move(done));
    }
    void tracks(const std::string& albumId, TracksDone done) override {
        story += (story.empty() ? "" : " ") + albumId;
        waitingTracks.push_back(std::move(done));
    }
    void cancel() override { ++cancels; }
    void endTracks(std::optional<TrackList> tracks, std::optional<SourceError> error = {}) {
        const TracksDone done = std::move(waitingTracks.front());
        waitingTracks.erase(waitingTracks.begin());
        done(std::move(tracks), std::move(error));
    }
    void end(std::vector<RemoteArtwork> artwork, std::optional<SourceError> error = {}) {
        const Done done = std::move(waiting.front());
        waiting.erase(waiting.begin());
        done(std::move(artwork), std::move(error));
    }

    std::string id_, name_;
    bool on = true;
    std::optional<std::vector<RemoteArtwork>> atOnce;
    std::vector<Done> waiting;
    std::vector<TracksDone> waitingTracks;
    std::string story;                                             // the albums whose tracks it was asked for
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
    std::string last;                                              // failure
    std::vector<RemoteArtwork> found;
    bool online = true;
    std::shared_ptr<ArtworkSearch> search;

    explicit Panel(ArtworkSearch::MakeSources sources, std::shared_ptr<ManualExecutor> shared = nullptr) {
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
            .failed = [this](const SourceError& e) {
                last = std::to_string(static_cast<int>(e.code)) + " " + e.message;
                events.push_back("failed " + last);
            }});
    }
    // The album stays unknown.
    void start(const TrackInfo& t) {
        search->search(t);
        search->setAlbum(std::nullopt);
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
        : Panel([first, second] { return ArtworkSources{first, second}; }), a(first), b(second) {}
};

TEST(findsAndMerges) {
    Two t;
    t.a->atOnce = {picture("alpha", "1", RemoteType::Front, 1000), picture("alpha", "shared", RemoteType::Front, 500)};
    t.b->atOnce = {picture("beta", "shared", RemoteType::Front, 500), picture("beta", "2", RemoteType::Back, 800)};
    t.start(track());
    CHECK(t.events.empty());                                       // nothing from inside the call
    CHECK(t.search->searching());
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|found 1 shared|Searching Beta|found 1 shared 2|3 images found");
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
    t.start(track());
    t.b->end({picture("beta", "b1", RemoteType::Booklet), picture("beta", "b2", RemoteType::Front, 10), picture("beta", std::nullopt, RemoteType::Front, 10),
              picture("beta", "", RemoteType::Front, 10)});
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|found b2 b1|Searching Alpha");
    t.a->end({picture("alpha", "a1", RemoteType::Front, 10), picture("unknown", "a2", RemoteType::Front, 10), picture("alpha", "b1", RemoteType::Front, 99),
              picture("alpha", "a3", RemoteType::Front, 11), picture("alpha", "a4", RemoteType::Front, 10)});
    CHECK_EQ(t.look(), "found a3 a1 a4 b2 a2 b1|6 images found");
}

// So many, of three sizes in turn, that an unstable sort would mix up the equal ones.
TEST(equalOnesStayInTheirOrder) {
    Two t;
    t.start(track());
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
    t.start(track());
    t.a->end({picture("alpha", "a1")});
    t.b->end({}, SourceError{ArtworkError::Timeout, "Request timed out"});
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|found a1|Searching Beta|found a1|1 images found|failed 1002 Beta didn't answer in time.");
    CHECK_EQ(text::join(t.log->lines, "|"), "Beta search failed: Request timed out");

    t.start(track());
    t.a->end({});
    t.b->end({});
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|Searching Beta|0 images found|failed 1005 No cover found.");
    CHECK(!t.search->searching());
}

// What the user reads when some of three sources fail
TEST(whatFailed) {
    using enum ArtworkError;
    using Ends = std::vector<std::optional<SourceError>>;
    const auto say = [](const Ends& ends, bool found = false) {
        std::vector<std::shared_ptr<FakeSource>> s{std::make_shared<FakeSource>("a", "Alpha"), std::make_shared<FakeSource>("b", "Beta"), std::make_shared<FakeSource>("c", "Gamma")};
        Panel p([s] { return ArtworkSources(s.begin(), s.end()); });
        p.start(track());
        for (std::size_t i = 0; i < 3; ++i) s[i]->end(found && i == 2 ? std::vector{picture("c", "x")} : std::vector<RemoteArtwork>(), ends[i]);
        p.look();
        CHECK(!p.search->searching());
        return p.last;
    };
    const auto e = [](ArtworkError code, std::string service = {}) { return std::optional(SourceError{code, "for the log", std::move(service)}); };
    const std::nullopt_t ok = std::nullopt;
    CHECK_EQ(say({ok, ok, ok}), "1005 No cover found.");
    CHECK_EQ(say({ok, ok, ok}, true), "");
    CHECK_EQ(say({e(NoResults), e(InvalidMetadata), ok}), "1005 No cover found.");
    CHECK_EQ(say({e(NoResults), ok, ok}, true), "");
    CHECK_EQ(say({e(ApiError), ok, ok}), "1003 Alpha didn't answer. Nothing in the other sources.");
    CHECK_EQ(say({e(ApiError), ok, ok}, true), "1003 Alpha didn't answer.");
    CHECK_EQ(say({e(RateLimited, "MusicBrainz"), ok, ok}), "1004 MusicBrainz is busy. Try again in a minute.");
    CHECK_EQ(say({e(RateLimited, "MusicBrainz"), e(RateLimited), ok}, true), "1004 MusicBrainz and Beta are busy. Try again in a minute.");
    CHECK_EQ(say({ok, e(Timeout), e(Timeout)}), "1002 Beta and Gamma didn't answer in time. Nothing in the other sources.");
    CHECK_EQ(say({e(ApiError), e(Timeout), e(RateLimited)}), "1003 Gamma is busy. Beta didn't answer in time. Alpha didn't answer. Try again in a minute.");
    CHECK_EQ(say({e(SignedOut), ok, ok}), "1007 Alpha needs you to sign in again. Nothing in the other sources.");
    CHECK_EQ(say({e(ApiError), e(ApiError), e(NetworkUnavailable)}), "1003 Alpha, Beta and Gamma didn't answer.");
    CHECK_EQ(say({e(NetworkUnavailable), e(NetworkUnavailable), e(NetworkUnavailable)}), "1001 Offline.");
    CHECK_EQ(say({e(NetworkUnavailable), e(NetworkUnavailable), ok}), "1001 Alpha and Beta didn't answer. Nothing in the other sources.");
}

// With an error a source may have found something all the same.
TEST(picturesAndAnError) {
    Two t;
    t.start(track());
    t.a->end({picture("alpha", "a")}, SourceError{ArtworkError::Timeout, "Out of time"});
    t.b->end({});
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|found a|Searching Beta|found a|1 images found|failed 1002 Alpha didn't answer in time.");
}

TEST(refused) {
    Two t;
    TrackInfo noAlbum = track(), noArtist = track("");
    noAlbum.album.clear();
    for (const TrackInfo& bad : {noAlbum, noArtist}) {
        t.start(bad);
        CHECK(t.events.empty());
        CHECK_EQ(t.look(), "failed 1006 Missing artist or album");
    }
    t.online = false;
    t.start(track());
    CHECK_EQ(t.look(), "failed 1001 Offline.");
    t.online = true;
    t.a->on = t.b->on = false;
    t.start(track());
    CHECK_EQ(t.look(), "failed 1003 No source to ask. See Preferences > Display > Album Art.");
    CHECK(!t.search->searching());
    CHECK(t.a->artists.empty());

    // One that ends a running search ends it all the same.
    t.a->on = true;
    t.start(track());
    t.start(noAlbum);
    CHECK_EQ(t.look(), "failed 1006 Missing artist or album");
    CHECK_EQ(t.a->cancels, 1);
}

TEST(sourceThatIsOff) {
    Two t;
    t.b->on = false;
    t.a->atOnce = {picture("alpha", "a")};
    t.start(track());
    CHECK_EQ(t.look(), "start|Searching Alpha|found a|1 images found");
    CHECK(t.b->artists.empty());
}

TEST(anAlbumArtistIsEnough) {
    Two t;
    TrackInfo onlyAlbumArtist = track("");
    onlyAlbumArtist.albumArtist = "Somebody";
    t.start(onlyAlbumArtist);
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta");
}

TEST(lateAnswerOfAnOlderSearch) {
    Two t;
    t.b->on = false;
    t.start(track());
    t.search->cancel();
    CHECK_EQ(t.a->cancels, 1);
    t.start(track());
    t.a->end({picture("alpha", "stale")});
    CHECK_EQ(t.look(), "start|Searching Alpha");
    CHECK(t.search->searching());
    t.a->end({picture("alpha", "fresh")});
    CHECK_EQ(t.look(), "found fresh|1 images found");
}

TEST(cancelled) {
    Two t;
    t.search->cancel();
    CHECK_EQ(t.a->cancels, 0);
    t.start(track());
    t.search->cancel();
    CHECK(!t.search->searching());
    CHECK_EQ(t.look(), "");
    t.a->end({picture("alpha", "late")});
    CHECK_EQ(t.look(), "");

    // Between the last answer and its events.
    t.start(track());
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
    t.start(track());
    t.a->end({picture("alpha", "a")});
    t.look();
    t.executor->advance(Millis(44999));
    CHECK_EQ(t.look(), "");
    t.executor->advance(Millis(1));
    CHECK_EQ(t.look(), "found a|1 images found|failed 1002 Beta didn't answer in time.");   // the pictures stay
    CHECK_EQ(t.a->cancels, 1);
    CHECK_EQ(t.b->cancels, 1);
    CHECK(!t.search->searching());
    CHECK_EQ(text::join(t.log->lines, "|"), "Global search timeout after 45s");
    t.b->end({picture("beta", "late")});
    CHECK_EQ(t.look(), "");

    // Each search has its own time.
    t.start(track());
    t.executor->advance(Millis(30000));
    t.start(track());
    t.look();
    t.executor->advance(Millis(30000));
    CHECK_EQ(t.look(), "");
    t.executor->advance(Millis(15000));
    CHECK_EQ(t.look(), "failed 1002 Alpha and Beta didn't answer in time.");
}

TEST(panelGone) {
    Two t;
    t.start(track());
    t.b->end({picture("beta", "b")});
    t.search.reset();
    t.a->end({});
    t.executor->advance(Millis(60000));
    CHECK_EQ(t.look(), "");
    CHECK_EQ(t.a->cancels, 1);
}

// Each search has its own sources, so a cancel in one panel doesn't touch the other.
TEST(twoPanels) {
    const auto executor = std::make_shared<ManualExecutor>();
    const auto http = std::make_shared<FakeHttp>([](const HttpRequest&) { return FakeHttp::text(200, R"({"data":[{"cover_xl":"https://img.example/a.jpg"}]})"); });
    const auto deezer = [&] { return ArtworkSources{std::make_shared<AlbumSearchSource>(kDeezer, http, executor, std::shared_ptr<Clock>(executor, &executor->clock()))}; };
    constexpr const char* kFound = "start|Searching Deezer|found https://img.example/a.jpg|1 images found";
    Panel one(deezer, executor), two(deezer, executor);
    one.start(track("One"));
    two.start(track("Two"));
    one.search->cancel();
    http->deliverAll();
    CHECK_EQ(two.look(), kFound);
    CHECK_EQ(one.look(), "");

    one.start(track("One"));
    two.start(track("Two"));
    one.start(track("One again"));
    http->deliverAll();
    CHECK_EQ(two.look(), kFound);
    CHECK_EQ(one.look(), kFound);
    CHECK(two.log->lines.empty());

    // Nor does one that goes.
    one.start(track("One"));
    two.start(track("Two"));
    one.search.reset();
    http->deliverAll();
    CHECK_EQ(two.look(), kFound);
}

// A source that runs out of time keeps what the others have found.
TEST(oneIsOutOfTime) {
    const auto executor = std::make_shared<ManualExecutor>();
    const auto http = std::make_shared<FakeHttp>([](const HttpRequest&) { return FakeHttp::text(200, R"({"data":[{"cover_xl":"https://img.example/a.jpg"}]})"); });
    const auto clock = std::shared_ptr<Clock>(executor, &executor->clock());
    Panel p([&] { return ArtworkSources{std::make_shared<AlbumSearchSource>(kDeezer, http, executor, clock), std::make_shared<AlbumSearchSource>(kITunes, http, executor, clock)}; }, executor);
    p.start(track());
    http->deliver();
    CHECK_EQ(p.look(), "start|Searching Deezer, iTunes|found https://img.example/a.jpg|Searching iTunes");
    executor->advance(Millis(34999));
    CHECK_EQ(p.look(), "");
    executor->advance(Millis(1));
    CHECK_EQ(p.look(), "found https://img.example/a.jpg|1 images found|failed 1002 iTunes didn't answer in time.");
}

// The album

TrackList threeTracks(double longer = 0) { return {{1, 1, "One", 100 + longer}, {1, 2, "Two", 200}, {1, 3, "Three", 300}}; }
AlbumFacts album(std::string artist = "Artist") { return {.artist = std::move(artist), .album = "Album", .tracks = threeTracks()}; }
RemoteArtwork cover(std::string source, std::string link, std::string title = "Album", std::string artist = "Artist", double size = 0) {
    RemoteArtwork a = picture(std::move(source), link, RemoteType::Front, size);
    a.claim = {.id = "id-" + link, .artist = std::move(artist), .album = std::move(title)};
    return a;
}

TEST(theBetterMatchComesFirst) {
    Two t;
    t.search->search(track());
    t.b->end({cover("beta", "other", "Another", "Artist", 3000), cover("beta", "deluxe", "Album (Deluxe)", "Artist", 2000), cover("beta", "b", "Album", "Artist", 10)});
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|found b deluxe other|Searching Alpha");
    RemoteArtwork back = cover("alpha", "back", "Album");
    back.type = RemoteType::Back;
    t.a->end({back, cover("alpha", "a", "Album", "Artist", 10)});
    CHECK_EQ(t.look(), "found a b deluxe back other|4 images found");   // others behind all, whatever their type
    CHECK_EQ(t.found[0].match.reason, "Same artist and title");
    CHECK(t.search->searching());                                  // the album may still come

    t.search->setAlbum(album());
    CHECK(t.events.empty());                                       // nothing from inside the call
    t.search->setAlbum(std::nullopt);                              // only the first counts
    CHECK_EQ(t.a->story + "/" + t.b->story, "id-back/id-b");
    CHECK_EQ(t.look(), "");
    t.b->endTracks(threeTracks(2));
    CHECK_EQ(t.look(), "found b a deluxe back other");
    CHECK_EQ(t.found[0].match.reason, "Same artist, title and 3 tracks");
    t.a->endTracks(std::nullopt);
    CHECK_EQ(t.a->story, "id-back id-a");
    CHECK(t.search->searching());
    t.a->endTracks(threeTracks());
    CHECK_EQ(t.look(), "found a b deluxe back other");
    CHECK(!t.search->searching());
    CHECK(t.last.empty());
}

TEST(theAlbumComesFirst) {
    Two t;
    t.search->search(track("Guest"));
    t.search->setAlbum(album());
    t.a->end({cover("alpha", "a")});
    CHECK_EQ(t.a->story, "id-a");
    t.b->end({}, SourceError{ArtworkError::Timeout, "Request timed out"});
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|found a|Searching Beta|found a|1 images found|failed 1002 Beta didn't answer in time.");
    t.a->endTracks(std::nullopt, SourceError{ArtworkError::Timeout, "Out of time"});
    CHECK_EQ(t.look(), "");                                        // the picture is there all the same
    CHECK_EQ(text::join(t.log->lines, "|"), "Beta search failed: Request timed out|Alpha track list failed: Out of time");
    CHECK(!t.search->searching());
}

// Nothing but other albums is held back until nothing can change it.
TEST(onlyOtherAlbums) {
    Two t;
    t.search->search(track());
    t.a->end({cover("alpha", "a", "Album", "Various Artists")});
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|Searching Beta");
    t.b->end({});
    CHECK_EQ(t.look(), "Comparing the albums");
    CHECK(t.search->searching());
    t.search->setAlbum(std::nullopt);
    CHECK_EQ(t.look(), "found a|1 images found|failed 1005 Only other albums found.");
    CHECK(!t.search->searching());

    // The folder tells that it is a compilation.
    t.search->search(track());
    t.a->end({cover("alpha", "a", "Album", "Various Artists")});
    t.b->end({});
    t.look();
    AlbumFacts compilation = album("");
    compilation.various = true;
    t.search->setAlbum(compilation);
    CHECK_EQ(t.look(), "found a");
    t.a->endTracks(threeTracks());
    CHECK_EQ(t.look(), "found a");
    CHECK_EQ(t.found[0].match.reason, "Same artist, title and 3 tracks");

    // Or that what was shown is of another one.
    t.search->search(track());
    t.a->end({cover("alpha", "a")});
    t.b->end({}, SourceError{ArtworkError::ApiError, "x"});
    CHECK_EQ(t.look(), "start|Searching Alpha, Beta|found a|Searching Beta|found a|1 images found|failed 1003 Beta didn't answer.");
    t.search->setAlbum(compilation);
    CHECK_EQ(t.look(), "found a|1 images found|failed 1003 Beta didn't answer. Only other albums found.");

    // It doesn't wait for ever.
    t.search->search(track());
    t.a->end({cover("alpha", "a", "Another")});
    t.b->end({});
    t.look();
    t.executor->advance(Millis(45000));
    CHECK_EQ(t.look(), "found a|1 images found|failed 1005 Only other albums found.");
}

// Two editions with one picture: the one that fits decides, whichever comes first.
TEST(onePictureOfSeveralAlbums) {
    Two t;
    t.search->search(track());
    RemoteArtwork deluxe = cover("alpha", "a", "Album (Deluxe)"), standard = cover("alpha", "a");
    standard.claim.id = "standard";
    t.a->end({deluxe, standard});
    t.b->end({});
    t.look();
    CHECK_EQ(t.found.size(), 1u);
    CHECK_EQ(t.found[0].match.reason, "Same artist and title");
    t.search->setAlbum(album());
    t.a->endTracks(threeTracks());
    t.look();
    CHECK(t.found[0].match.level == MatchLevel::Proved);
    CHECK_EQ(t.found[0].claim.id, "standard");
}

TEST(cancelledWhileItCompares) {
    for (const bool late : {false, true}) {
        Two t;
        t.search->search(track());
        t.a->end({cover("alpha", "a")});
        t.b->end({});
        t.search->setAlbum(album());
        t.look();
        if (late) t.executor->advance(Millis(45000)); else t.search->cancel();
        CHECK_EQ(t.a->cancels, 1);
        CHECK(!t.search->searching());
        t.a->endTracks(threeTracks());
        t.search->setAlbum(album());
        CHECK_EQ(t.look(), "");
        CHECK(t.log->lines.empty());
    }
}

}  // namespace
