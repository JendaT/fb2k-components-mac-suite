#include "album_art/CoverFinder.h"
#include "album_art/Deezer.h"
#include "common/Text.h"
#include "common/tests/Check.h"
#include "PictureSamples.h"

using namespace samples;

namespace {

TrackList tracks(int n) {
    TrackList out;
    for (int i = 1; i <= n; ++i) out.push_back({1, i, "Song " + std::to_string(i), 100.0 + i});
    return out;
}
const AlbumFacts kMine{.artist = "Artist", .album = "Album", .year = 1980, .releaseId = "tagged", .tracks = tracks(10)};

RemoteArtwork offer(std::string id, std::string album = "Album") {
    RemoteArtwork a;
    a.fullUrl = "full/" + id;
    a.thumbnailUrl = "small/" + id;
    a.claim = {.id = std::move(id), .artist = "Artist", .album = std::move(album), .trackCount = 10};
    return a;
}

struct Source final : ArtworkSource {
    explicit Source(std::string name) : name_(std::move(name)) {}
    const char* id() const override { return name_.c_str(); }
    const char* name() const override { return name_.c_str(); }
    bool configured() const override { return on; }
    void search(const TrackInfo& t, Millis budget, Done done) override {
        CHECK_EQ(budget.count(), 90000);
        track = t;
        ++searches;
        if (silent) waiting = std::move(done);
        else done(artwork, error);
    }
    void tracks(const std::string& id, TracksDone done) override {
        const auto list = lists.find(id);
        const bool fails = listError && (failing.empty() || failing == id);
        done(list == lists.end() || fails ? std::nullopt : std::optional(list->second), fails ? listError : std::nullopt);
    }
    void cancel() override { ++cancels; }
    std::vector<RemoteArtwork> artwork;
    std::map<std::string, TrackList> lists;
    std::optional<SourceError> error, listError;
    std::string failing;                                           // whose list has listError. Empty: all
    bool on = true, silent = false;
    int searches = 0, cancels = 0;
    TrackInfo track;
    Done waiting;
private:
    const std::string name_;
};

struct Codec final : ImageCodec {
    Result<Size> readSize(ByteView file) override { return fake.readSize(file); }
    Result<Image> decode(ByteView file, int maxSide) override {
        if (nameOf(file) == "broken") return Error{ErrorKind::Malformed, 0, "broken"};
        return fake.decode(file, maxSide);
    }
    Result<Bytes> encodeJpeg(const Image& i, double q) override { return fake.encodeJpeg(i, q); }
    Result<Bytes> encodePng(const Image& i) override { return fake.encodePng(i); }
    FakeCodec fake;
};

struct TestLog final : Log {
    std::vector<std::string> lines;
    void line(std::string_view s) override { lines.emplace_back(s); }
};

struct Bench {
    Bench() {
        http->setAnswer([this](const HttpRequest& r) -> Result<HttpResponse> {
            const auto found = pictures.find(r.url);
            return found == pictures.end() ? FakeHttp::text(404, "") : FakeHttp::text(200, found->second);
        });
    }
    void find(const AlbumFacts& album = kMine) {
        said.clear();
        finder->find(album, 600, [this](FinderResult r) { result = std::move(r); ++calls; said = line(result); });
    }
    static std::string line(const FinderResult& r) {
        std::string s = r.cover ? nameOf(*r.cover->picture.bytes) + " of " + r.cover->artwork.claim.id : "none";
        s += r.everySourceAnswered ? "" : ", not all answered";
        for (const RejectedCover& c : r.rejected) s += " | " + c.artwork.claim.id + ": " + c.why;
        return s;
    }
    void run() { do executor->runAll(); while (http->deliver()); }
    std::string found(const AlbumFacts& album = kMine) {
        find(album);
        run();
        return said;
    }
    std::string asked() const {
        std::string s;
        for (const HttpRequest& r : http->requests()) s += r.url + " ";
        return s;
    }

    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    std::shared_ptr<Codec> codec = std::make_shared<Codec>();
    std::shared_ptr<TestLog> log = std::make_shared<TestLog>();
    std::map<std::string, std::string> pictures;
    std::shared_ptr<Source> a = std::make_shared<Source>("a"), b = std::make_shared<Source>("b"), c = std::make_shared<Source>("c");
    std::shared_ptr<Clock> clock{std::shared_ptr<void>(), &executor->clock()};
    std::shared_ptr<CoverFinder> finderOf(CoverFinder::MakeSources sources) {
        return std::make_shared<CoverFinder>(std::move(sources), std::make_shared<PictureLoader>(http, executor, codec), codec, executor, clock, log);
    }
    std::shared_ptr<CoverFinder> finder = finderOf([this] { return ArtworkSources{a, b, c}; });
    FinderResult result;
    std::string said;
    int calls = 0;
};

TEST(stopsAtTheFirstProof) {
    Bench t;
    t.a->artwork = {offer("a1", "Album (Live)"), offer("a2")};     // no track list, so it is only likely
    t.b->artwork = {offer("b1", "Album (Deluxe)"), offer("b2")};
    t.b->lists = {{"b2", tracks(10)}};
    t.c->artwork = {offer("c")};
    t.pictures = {{"full/b2", jpeg("B", 1000, 1010)}};
    CHECK_EQ(t.found(), "B of b2 | a2: Same artist and title");
    CHECK_EQ(t.asked(), "full/b2 ");
    CHECK_EQ(t.a->searches, 1);
    CHECK_EQ(t.c->searches, 0);
    CHECK(t.result.best && t.result.best->level == MatchLevel::Proved);
    CHECK_EQ(t.a->track.artist, "Artist");
    CHECK_EQ(t.a->track.album, "Album");
    CHECK_EQ(t.a->track.releaseId.value_or(""), "tagged");
    CHECK(t.a->track.year == 1980 && t.a->track.albumTracks == 10);
}

// Below kLarge it goes on, and takes the largest
TEST(aLargerOne) {
    Bench t;
    t.a->artwork = {offer("a")};
    t.b->artwork = {offer("b1"), offer("b2")};
    t.c->artwork = {offer("c")};
    t.a->lists = {{"a", tracks(10)}};
    t.b->lists = {{"b1", tracks(10)}, {"b2", tracks(10)}};
    t.c->lists = {{"c", tracks(10)}};
    t.pictures = {{"full/a", jpeg("A", 640, 640)}, {"full/b1", jpeg("B", 800, 800)}, {"full/b2", jpeg("small", 300, 300)}, {"full/c", jpeg("C", 700, 700)}};
    CHECK_EQ(t.found(), "B of b1");
    CHECK_EQ(t.asked(), "full/a full/b1 full/b2 full/c ");
    t.pictures["full/b1"] = jpeg("B", 1400, 1400);
    CHECK_EQ(t.found(), "B of b1");
    CHECK_EQ(t.c->searches, 1);                                    // no need for it
    // The release that the tags name keeps its own.
    t.a->artwork = {offer("tagged")};
    t.a->artwork[0].claim.byReleaseId = true;
    t.pictures["full/tagged"] = jpeg("T", 640, 640);
    CHECK_EQ(t.found(), "T of tagged");
}

TEST(theReleaseOfTheTags) {
    Bench t;
    RemoteArtwork back = offer("tagged"), front = offer("tagged");
    back.type = RemoteType::Back;
    back.fullUrl = "full/back";
    back.claim.byReleaseId = front.claim.byReleaseId = true;
    t.a->artwork = {offer("other"), back, front};
    t.a->lists = {{"other", tracks(10)}};
    t.pictures = {{"full/tagged", jpeg("T", 1000, 1000)}, {"full/other", jpeg("O", 1000, 1000)}, {"full/back", jpeg("back", 1000, 1000)}};
    CHECK_EQ(t.found(), "T of tagged");
    CHECK(t.result.best && t.result.best->level == MatchLevel::Exact);
}

// The next picture, and then the next source
TEST(picturesThatWontDo) {
    Bench t;
    for (const char* id : {"small", "oblong", "broken", "preview", "gone"}) t.a->artwork.push_back(offer(id));
    for (RemoteArtwork& a : t.a->artwork) a.claim.byReleaseId = true, a.claim.id = "tagged";
    t.pictures = {{"full/small", jpeg("S", 599, 599)}, {"full/oblong", jpeg("O", 1000, 940)}, {"full/broken", jpeg("broken", 1000, 1000)}, {"small/preview", jpeg("P", 1000, 1000)}};
    t.b->artwork = {offer("b")};
    t.b->lists = {{"b", tracks(10)}};
    t.pictures["full/b"] = jpeg("B", 1000, 951);
    CHECK_EQ(t.found(), "B of b, not all answered | tagged: Too small: 599 x 599");
    t.a->artwork.resize(3);
    t.b->artwork.clear();
    CHECK_EQ(t.found(), "none | tagged: Too small: 599 x 599");    // these answers stand
    CHECK_EQ(t.calls, 2);
}

TEST(flaws) {
    const auto flaw = [](double w, double h, bool thumbnail = false) { return coverFlaw({.bytes = {}, .pixels = {w, h}, .url = {}, .thumbnail = thumbnail}, 600).value_or("-"); };
    CHECK_EQ(flaw(600, 600), "-");
    CHECK_EQ(flaw(600, 599), "Too small: 600 x 599");
    CHECK_EQ(flaw(950, 1000), "-");
    CHECK_EQ(flaw(1000, 949), "Not square: 1000 x 949");
    CHECK_EQ(flaw(1000, 1000, true), "Only a small preview could be loaded");
}

TEST(whoAnswered) {
    Bench t;
    t.find();                                                      // not inside the call, although all have answered
    CHECK_EQ(t.calls, 0);
    CHECK_EQ(t.found(), "none");
    CHECK(!t.result.best);
    t.a->error = SourceError{ArtworkError::NoResults, "nothing"};
    CHECK_EQ(t.found(), "none");
    t.a->error = SourceError{ArtworkError::NetworkUnavailable, "offline"};
    CHECK_EQ(t.found(), "none, not all answered");
    CHECK_EQ(text::join(t.log->lines, "|"), "a failed: nothing|a failed: offline");
    t.a->error.reset();
    t.a->listError = SourceError{ArtworkError::RateLimited, "busy"};
    t.a->artwork = {offer("a")};
    CHECK_EQ(t.found(), "none, not all answered | a: Same artist and title");
    t.a->listError = SourceError{ArtworkError::ApiError, "500"};   // of the likeliest album, and the next one doesn't match
    t.a->failing = "a";
    t.a->artwork = {offer("a"), offer("a2")};
    t.a->lists = {{"a2", tracks(11)}};
    CHECK_EQ(t.found(), "none, not all answered | a: Same artist and title");
    CHECK_EQ(t.log->lines.back(), "a failed: 500");
    t.a->on = false;
    CHECK_EQ(t.found(), "none");
    t.b->on = t.c->on = false;
    CHECK_EQ(t.found(), "none, not all answered");
}

// Over http, with Deezer's quota error, which comes with status 200: another day may bring a cover.
TEST(aServiceThatRefuses) {
    Bench t;
    t.finder = t.finderOf([&t] { return ArtworkSources{std::make_shared<AlbumSearchSource>(kDeezer, t.http, t.executor, t.clock)}; });
    TrackInfo track;
    track.artist = track.albumArtist = "Artist";
    track.album = "Album";
    const std::string quota = R"({"error":{"message":"Quota limit exceeded","code":4}})";
    const auto found = [&t] {
        t.find();
        t.run();
        for (const int wait : {2000, 3000, 5000, 8000, 10000}) {
            t.executor->advance(Millis(wait));
            t.run();
        }
        return t.said;
    };
    t.pictures = {{deezerUrl(track), quota}};
    CHECK_EQ(found(), "none, not all answered");
    t.pictures = {{deezerUrl(track), R"({"data":[{"id":7,"title":"Album","nb_tracks":10,"cover_xl":"https://img.example/a.jpg","artist":{"name":"Artist"}}]})"}, {deezerTracksUrl("7"), quota}};
    CHECK_EQ(found(), "none, not all answered | 7: Same artist and title");
    t.pictures = {{deezerUrl(track), R"({"data":[],"total":0})"}, {deezerWiderUrl(track), R"({"data":[],"total":0})"}};
    CHECK_EQ(found(), "none");
}

// The source ends itself. What it had found still counts, but there is no time for a picture.
TEST(aSourceOutOfTime) {
    Bench t;
    t.a->silent = true;
    t.b->artwork = {offer("b")};
    t.b->lists = {{"b", tracks(10)}};
    t.pictures = {{"full/b", jpeg("B", 700, 700)}};
    t.find();
    t.run();
    CHECK_EQ(t.calls + t.b->searches, 0);
    t.executor->advance(CoverFinder::kSourceTime);
    t.a->waiting({}, SourceError{ArtworkError::Timeout, "late"});
    t.run();
    CHECK_EQ(t.said, "B of b, not all answered");
}

TEST(aPictureOutOfTime) {
    Bench t;
    t.a->artwork = {offer("a"), offer("a")};
    t.a->artwork[1].fullUrl = "full/second";
    t.a->lists = {{"a", tracks(10)}};
    t.b->artwork = {offer("b")};
    t.b->lists = {{"b", tracks(10)}};
    t.pictures = {{"full/a", jpeg("A", 700, 700)}, {"full/b", jpeg("B", 700, 700)}};
    t.find();
    t.executor->advance(Millis(89999));
    CHECK_EQ(t.asked(), "full/a ");
    t.executor->advance(Millis(1));
    CHECK_EQ(t.asked(), "full/a full/b ");
    t.run();                                                       // the first comes late
    CHECK_EQ(t.said, "B of b, not all answered | a: The picture couldn't be loaded");
}

TEST(cancelled) {
    Bench t;
    t.a->silent = true;
    t.find();
    t.finder->cancel();
    CHECK_EQ(t.a->cancels, 1);
    t.a->waiting({offer("a")}, std::nullopt);
    t.run();
    t.a->silent = false;
    t.a->artwork = {offer("a")};
    t.a->lists = {{"a", tracks(10)}};
    t.pictures = {{"full/a", jpeg("A", 700, 700)}};
    t.find();
    t.finder->cancel();                                            // while the picture loads
    t.run();
    t.find();
    while (t.executor->runMain(), t.http->deliver()) {}
    t.executor->runWorkers();                                      // it is decoded
    t.finder->cancel();
    t.run();
    CHECK_EQ(t.calls, 0);
    CHECK_EQ(t.found(), "A of a");
    t.find();
    t.finder.reset();
    t.run();
    CHECK_EQ(t.calls, 1);
}

// The next album, from inside the answer
TEST(oneAfterTheOther) {
    Bench t;
    t.a->artwork = {offer("a")};
    t.a->lists = {{"a", tracks(10)}};
    t.pictures = {{"full/a", jpeg("A", 700, 700)}};
    int more = 2, answers = 0;
    std::function<void(FinderResult)> next = [&](FinderResult r) {
        CHECK(r.cover.has_value());
        ++answers;
        if (more-- > 0) t.finder->find(kMine, 600, next);
    };
    t.finder->find(kMine, 600, next);
    CHECK_EQ(answers, 0);
    t.run();
    CHECK_EQ(answers, 3);
    AlbumFacts various = kMine;
    various.artist.clear();
    various.various = true;
    t.found(various);
    CHECK_EQ(t.a->track.albumArtist, "Various Artists");
}

}  // namespace
