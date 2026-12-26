#include "SourceFixtures.h"
#include "album_art/Deezer.h"
#include "common/Url.h"

using namespace fixtures;

namespace {

constexpr Millis kBudget{35000};

std::shared_ptr<AlbumSearchSource> make(Bench& b) { return std::make_shared<AlbumSearchSource>(kDeezer, b.http, b.executor, b.clock); }

TEST(replies) { checkArtwork("deezer", 10, deezerArtwork); }
TEST(addresses) { checkUrls("deezer", deezerUrl); }
TEST(searches) { checkSearches("deezer", 10, make); }

TEST(noOperatorsFromNames) {
    const auto query = [](std::string album) {
        TrackInfo t;
        t.artist = t.albumArtist = "A";
        t.album = std::move(album);
        const std::string url = deezerUrl(t);
        return url::parseQuery(url.substr(url.find('?') + 1)).front().second.value_or("");
    };
    CHECK_EQ(query("Album \"Deluxe\""), "artist:\"A\" album:\"Album Deluxe\"");
    CHECK_EQ(query("Album\\"), "artist:\"A\" album:\"Album\"");
    CHECK_EQ(query("\\\"\\"), "artist:\"A\" album:\"\"");
}

// The search with fields doesn't know every album.
TEST(asksAgainWithoutFields) {
    const auto album = [](std::string artist, std::string title, std::string picture) {
        return R"({"cover_xl":"https://img.example/)" + picture + R"(.jpg","title":")" + title + R"(","artist":{"name":")" + artist + "\"}}";
    };
    const auto searched = [&](std::string strict, std::string plain, int plainStatus = 200) {
        Bench b;
        std::string asked;
        b.http->setAnswer([&](const HttpRequest& r) {
            const std::string q = url::parseQuery(r.url.substr(r.url.find('?') + 1)).front().second.value_or("");
            asked += q + "; ";
            const bool fields = q.starts_with("artist:");
            return FakeHttp::text(fields ? 200 : plainStatus, "{\"data\":[" + (fields ? strict : plain) + "]}");
        });
        TrackInfo t;
        t.artist = t.albumArtist = "Bj\xC3\xB6rk";
        t.album = "Post";
        const auto outcome = std::make_shared<Outcome>();
        const auto source = make(b);
        source->search(t, Millis(1000), into(outcome));
        b.run();
        CHECK_EQ(outcome->calls, 1);
        for (const RemoteArtwork& a : outcome->artwork) asked += a.claim.artist + " ";
        return asked + (outcome->error ? "error" : "");
    };
    const std::string fields = "artist:\"Bj\xC3\xB6rk\" album:\"Post\"; ", plain = "\"Bj\xC3\xB6rk\" \"Post\"; ";
    const std::string right = album("Bj\xC3\xB6rk", "Post", "a"), wrong = album("Urban", "Other", "b");
    CHECK_EQ(searched(right, ""), fields + "Bj\xC3\xB6rk ");
    CHECK_EQ(searched("", right), fields + plain + "Bj\xC3\xB6rk ");
    CHECK_EQ(searched(wrong, wrong + "," + right), fields + plain + "Urban Bj\xC3\xB6rk ");
    CHECK_EQ(searched(wrong, "", 500), fields + plain + "Urban error");
}

// What a source does with a cancel, whatever the service.
TEST(cancel) {
    Bench b;
    b.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, R"({"data":[{"cover_xl":"https://img.example/a.jpg"}]})"); });
    const auto source = make(b);
    TrackInfo track;
    track.artist = track.albumArtist = track.album = "x";

    const auto first = std::make_shared<Outcome>(), second = std::make_shared<Outcome>(), third = std::make_shared<Outcome>();
    source->search(track, kBudget, into(first));
    source->cancel();
    b.run();
    CHECK_EQ(first->calls, 0);

    // Also if the reply was there already
    source->search(track, kBudget, into(second));
    b.http->deliver();
    source->cancel();
    b.run();
    CHECK_EQ(second->calls, 0);

    // Cancelled and asked again before the first request has ended
    const auto fourth = std::make_shared<Outcome>();
    source->search(track, kBudget, into(third));
    source->cancel();
    source->search(track, kBudget, into(fourth));
    b.run();
    CHECK_EQ(third->calls, 0);
    CHECK_EQ(fourth->artwork.size(), 1u);
}

TEST(gone) {
    Bench b;
    auto source = make(b);
    TrackInfo track;
    track.artist = track.album = "x";
    const auto outcome = std::make_shared<Outcome>();
    source->search(track, kBudget, into(outcome));
    source.reset();
    b.run();
    CHECK_EQ(outcome->calls, 0);
}

TEST(claims) {
    const auto artwork = deezerArtwork(R"x({"data":[{"id":12114248,"title":"The Wall","nb_tracks":26,"cover_xl":"https://img.example/a.jpg","artist":{"name":"Pink Floyd"}},
        {"id":2,"title":"The Wall (Deluxe)","cover_xl":"https://img.example/a.jpg"},{"id":2,"title":"The Wall (Deluxe)","cover_xl":"https://img.example/a.jpg"}]})x");
    CHECK_EQ(artwork.size(), 2u);                                  // one picture for two albums, and a repeated row
    CHECK(artwork.at(0).claim == (AlbumClaim{.id = "12114248", .artist = "Pink Floyd", .album = "The Wall", .trackCount = 26}));
    CHECK(artwork.at(1).claim == (AlbumClaim{.id = "2", .artist = "", .album = "The Wall (Deluxe)"}));
}

TEST(trackPages) {
    const TrackPage page = deezerTracks(R"x({"data":[{"title":"Hey You (2011 Remastered Version)","disk_number":2,"track_position":1,"duration":280},{}],"total":26,"next":"https://api.deezer.com/x"})x");
    CHECK_EQ(page.tracks->size(), 2u);
    const TrackFact& t = page.tracks->at(0);
    CHECK_EQ(t.title, "Hey You (2011 Remastered Version)");
    CHECK(t.disc == 2 && t.number == 1 && t.seconds == 280);
    CHECK(page.tracks->at(1).number == 0 && page.tracks->at(1).seconds == 0);
    CHECK_EQ(page.total, 26u);
    CHECK_EQ(page.next, "https://api.deezer.com/x");
    CHECK(!deezerTracks(R"({"error":{"message":"Quota limit exceeded","code":4}})").tracks);
    CHECK(!deezerTracks("oops").tracks);
}

// Track lists over http, whatever the service

struct Listed { int calls = 0; std::optional<TrackList> tracks; std::optional<SourceError> error; };
struct Lists : Bench {
    Lists() {
        http->setAnswer([this](const HttpRequest& r) -> Result<HttpResponse> {
            const auto reply = replies.find(r.url);
            return FakeHttp::text(reply == replies.end() ? 200 : reply->second.first, reply == replies.end() ? "{}" : reply->second.second);
        });
        TrackInfo track;
        track.artist = track.albumArtist = track.album = "x";
        source->search(track, kBudget, into(std::make_shared<Outcome>()));
        run();
    }
    std::shared_ptr<Listed> tracks() {
        const auto listed = std::make_shared<Listed>();
        source->tracks("7", [listed](std::optional<TrackList> t, std::optional<SourceError> e) { ++listed->calls; listed->tracks = std::move(t); listed->error = std::move(e); });
        return listed;
    }
    void page(const std::string& url, int rows, const std::string& more) {
        std::string body;
        for (int i = 0; i < rows; ++i) body += std::string(i ? "," : "") + R"({"title":"t","track_position":1,"duration":60})";
        replies[url] = {200, R"({"data":[)" + body + "]" + more + "}"};
    }
    std::map<std::string, std::pair<int, std::string>> replies;
    std::shared_ptr<AlbumSearchSource> source = make(*this);
};
const std::string kFirst = "https://api.deezer.com/album/7/tracks?limit=200", kSecond = "https://api.deezer.com/album/7/tracks?index=2";

TEST(wholeLists) {
    Lists l;
    l.page(kFirst, 2, R"(,"total":2)");
    auto got = l.tracks();
    l.run();
    CHECK(got->calls == 1 && got->tracks && got->tracks->size() == 2 && !got->error);
    l.page(kFirst, 2, R"(,"total":3,"next":")" + kSecond + "\"");
    l.page(kSecond, 1, R"(,"total":3)");
    got = l.tracks();
    l.run();
    CHECK(got->tracks && got->tracks->size() == 3);
}

// One that may be cut is no list.
TEST(cutLists) {
    Lists l;
    const auto isCut = [&l] {
        const auto got = l.tracks();
        l.run();
        CHECK_EQ(got->calls, 1);
        CHECK(!got->error);
        return !got->tracks;
    };
    l.page(kFirst, 2, R"(,"total":3)");
    CHECK(isCut());
    l.page(kFirst, 2, R"(,"total":2,"next":"https://elsewhere.example/")");
    CHECK(isCut());
    CHECK_EQ(l.http->requests().back().url, kFirst);               // the other server isn't asked
    l.page(kFirst, 2, R"(,"next":")" + kFirst + "\"");             // for ever
    CHECK(isCut());
    l.page(kFirst, 0, "");
    CHECK(isCut());
    l.replies[kFirst] = {200, "oops"};
    CHECK(isCut());
}

TEST(listsThatFail) {
    Lists l;
    l.replies[kFirst] = {404, ""};
    const auto got = l.tracks();
    l.run();
    CHECK(got->calls == 1 && !got->tracks && got->error && got->error->code == ArtworkError::ApiError);
}

// Deezer sends its errors with status 200.
TEST(refusals) {
    const std::string quota = R"({"error":{"type":"Exception","message":"Quota limit exceeded","code":4}})";
    const auto code = [](std::string_view reply) { const auto e = deezerRefusal(reply); return e ? e->message : "-"; };
    CHECK_EQ(code(quota), "Rate limited by Deezer");
    CHECK_EQ(code(R"({"error":{"type":"DataException","message":"no data","code":800}})"), "Deezer error: 800");
    CHECK_EQ(code(R"({"error":{}})"), "Deezer error: 0");
    for (const char* other : {R"({"data":[],"total":0})", R"({"error":[]})", "[]", "oops", ""}) CHECK_EQ(code(other), "-");

    Lists l;
    l.replies[kFirst] = {200, quota};
    auto got = l.tracks();
    l.run(Millis(1999));
    CHECK_EQ(l.http->requests().size(), 3u);                       // the search, without fields too, the list
    l.page(kFirst, 2, R"(,"total":2)");
    l.run(Millis(1));
    CHECK(got->calls == 1 && got->tracks && !got->error);
    l.replies[kFirst] = {200, quota};
    got = l.tracks();
    for (const int wait : {2000, 3000, 5000, 8000, 10000}) l.run(Millis(wait));
    CHECK(got->calls == 1 && !got->tracks && got->error && got->error->code == ArtworkError::RateLimited);
    CHECK_EQ(l.http->requests().size(), 10u);

    for (const auto& [reply, expected, asked] : {std::tuple(quota, ArtworkError::RateLimited, 6u), std::tuple(std::string(R"({"error":{"code":800}})"), ArtworkError::ApiError, 1u)}) {
        Bench b;
        b.http->setAnswer([&reply](const HttpRequest&) { return FakeHttp::text(200, reply); });
        const auto source = make(b);
        TrackInfo track;
        track.artist = track.albumArtist = track.album = "x";
        const auto outcome = std::make_shared<Outcome>();
        source->search(track, kBudget, into(outcome));
        for (const int wait : {2000, 3000, 5000, 8000, 10000}) b.run(Millis(wait));
        CHECK(outcome->calls == 1 && outcome->artwork.empty() && outcome->error && outcome->error->code == expected);
        CHECK_EQ(b.http->requests().size(), asked);
    }
}

// The time of the search counts for its track lists too.
TEST(listsWithinTheBudget) {
    Lists l;
    l.executor->advance(Millis(30000));
    const auto got = l.tracks();
    l.executor->advance(Millis(4999));
    CHECK_EQ(got->calls, 0);
    l.executor->advance(Millis(1));
    CHECK(got->calls == 1 && got->error && got->error->code == ArtworkError::Timeout);
    const auto late = l.tracks();
    CHECK(late->calls == 1 && late->error && late->error->code == ArtworkError::Timeout);
    CHECK_EQ(l.http->requests().size(), 3u);
}

TEST(cancelledLists) {
    Lists l;
    const auto got = l.tracks();
    l.source->cancel();
    l.run(Millis(60000));
    CHECK_EQ(got->calls, 0);
}

}  // namespace
