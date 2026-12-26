#include "SourceFixtures.h"
#include "album_art/AlbumProof.h"
#include "album_art/CoverArtArchive.h"
#include "common/Text.h"

using namespace fixtures;

namespace {

std::shared_ptr<CoverArtArchive> make(Bench& b) {
    return std::make_shared<CoverArtArchive>(b.http, b.executor, b.clock, std::make_shared<MusicBrainz>(b.http, b.executor, b.clock, musicBrainzUserAgent({}, {})));
}

TEST(replies) { checkArtwork("caa", 13, coverArtArchiveArtwork); }
TEST(searches) { checkSearches("caa", 21, make); }

// The Mac doesn't load http://, and the archive's own replies have it.
TEST(linksAreSecure) {
    const auto links = [](const std::string& full, const std::string& reduced) {
        const auto artwork = coverArtArchiveArtwork(R"({"images":[{"approved":true,"image":")" + full + R"(","thumbnails":{"500":")" + reduced + R"("}}]})");
        CHECK_EQ(artwork.size(), 1u);
        return artwork.at(0).fullUrl.value_or("-") + " " + artwork.at(0).thumbnailUrl.value_or("-");
    };
    CHECK_EQ(links("http://coverartarchive.org/release/1/2.jpg", "HTTP://CoverArtArchive.org/release/1/2-500.jpg"),
             "https://coverartarchive.org/release/1/2.jpg https://CoverArtArchive.org/release/1/2-500.jpg");
    CHECK_EQ(links("http://archive.org/a.jpg", "http://ia800.us.archive.org/a.jpg?b=http://c"), "https://archive.org/a.jpg https://ia800.us.archive.org/a.jpg?b=http://c");
    for (const char* other : {"http://img.example/1.jpg", "http://notarchive.org/1.jpg", "http://archive.org.example/1.jpg", "http://archive.org:8080/1.jpg", "https://archive.org/1.jpg"})
        CHECK_EQ(links(other, other), std::string(other) + " " + other);
}

TEST(whichPicturesAndTypes) {
    const auto types = [](const std::string& fields) {
        std::string out;
        for (const RemoteArtwork& a : coverArtArchiveArtwork(R"({"images":[{"image":"https://img.example/1.jpg")" + fields + "}]}")) out += remoteTypeName(a.type);
        return out;
    };
    CHECK_EQ(types(""), "");
    CHECK_EQ(types(R"(,"approved":false,"front":true)"), "");
    CHECK_EQ(types(R"(,"approved":true)"), "Other");
    CHECK_EQ(types(R"(,"approved":true,"types":["Tray"])"), "Other");
    CHECK_EQ(types(R"(,"approved":true,"types":["Front","Booklet"],"front":true,"back":true)"), "Front");
    CHECK_EQ(types(R"(,"approved":true,"types":["Back","Medium"],"front":false,"back":true)"), "Back");
    CHECK_EQ(types(R"(,"approved":true,"types":["Front"],"front":false,"back":false)"), "Front");
}

std::string uuid(char c) { return std::string(8, c) + "-1111-1111-1111-111111111111"; }
std::string release(char id, char group) { return R"({"id":")" + uuid(id) + R"(","release-group":{"id":")" + uuid(group) + R"("}})"; }
std::string releases(std::string_view ids, char group) {
    std::string out;
    for (const char c : ids) out += (out.empty() ? "" : ",") + release(c, group);
    return R"({"releases":[)" + out + "]}";
}
std::string image(const std::string& name, const std::string& type) {
    return R"({"images":[{"approved":true,"image":"https://img.example/)" + name + R"(","types":[")" + type + R"("]}]})";
}

// A search whose archive answers as told by the first letter of the id; without a word it has no pictures.
struct Archive : Bench {
    std::map<char, HttpResponse> has;
    HttpResponse lookup = FakeHttp::text(200, releases("abcde", 'f'));
    std::shared_ptr<Outcome> outcome = std::make_shared<Outcome>();
    std::string asked;                                             // the letters, a group's as a capital

    std::string search(std::optional<std::string> group = {}, std::optional<std::string> release = {}) {
        http->setAnswer([this](const HttpRequest& r) {
            if (r.url.starts_with("https://musicbrainz.org")) return lookup;
            const bool ofGroup = r.url.find("/release-group/") != std::string::npos;
            const char c = r.url[r.url.rfind('/') + 1];
            asked += ofGroup ? static_cast<char>(c - 'a' + 'A') : c;
            const auto found = has.find(c);
            return found == has.end() ? HttpResponse{.status = 404} : found->second;
        });
        TrackInfo track;
        track.artist = track.albumArtist = track.album = "x";
        track.releaseGroupId = std::move(group);
        track.releaseId = std::move(release);
        const auto source = make(*this);
        source->search(track, Millis(35000), into(outcome));
        run(Millis(35000));
        CHECK_EQ(outcome->calls, 1);
        std::string out = asked;
        for (const RemoteArtwork& a : outcome->artwork) out += " " + a.fullUrl.value_or("-").substr(20);
        return out + (outcome->error ? " " + outcome->error->message : "");
    }
};

TEST(severalReleases) {
    { Archive a; CHECK_EQ(a.search(), "abcF"); }
    { Archive a; a.has['b'] = FakeHttp::text(200, image("b", "Front")); CHECK_EQ(a.search(), "abc b"); }   // the group isn't needed then
    { Archive a; for (const char c : {'a', 'b', 'c'}) a.has[c] = FakeHttp::text(200, image({c}, "Front")); CHECK_EQ(a.search(), "ab a b"); }
    { Archive a; a.has['f'] = FakeHttp::text(200, image("f", "Front")); CHECK_EQ(a.search(), "abcF f f"); }   // for each of two releases
    // Without a front cover it goes on, and keeps what it has.
    { Archive a; a.has['a'] = FakeHttp::text(200, image("a", "Back")); a.has['c'] = FakeHttp::text(200, image("c", "Front")); CHECK_EQ(a.search(), "abc a c"); }
    // One that is broken doesn't keep the others from being asked, but is told: it may have been the right one.
    { Archive a; a.has['a'] = {.status = 500}; a.has['b'] = FakeHttp::text(200, image("b", "Front")); CHECK_EQ(a.search(), "abc b CAA error: 500"); }
    { Archive a; a.has['a'] = {.status = 500}; for (const char c : {'b', 'c'}) a.has[c] = FakeHttp::text(200, image({c}, "Front")); CHECK_EQ(a.search(), "abc b c CAA error: 500"); }
    { Archive a; a.has['a'] = {.status = 500}; CHECK_EQ(a.search(), "abcF CAA error: 500"); }
    // An archive that is busy won't do better with the next.
    { Archive a; a.has['a'] = {.status = 503, .headers = {{"Retry-After", "31"}}}; CHECK_EQ(a.search(), "a Rate limited by CAA"); }
    { Archive a; a.has['a'] = FakeHttp::text(200, image("a", "Front")); a.has['b'] = {.status = 503, .headers = {{"Retry-After", "31"}}}; CHECK_EQ(a.search(), "ab a Rate limited by CAA"); }
    { Archive a; a.lookup = FakeHttp::text(200, R"({"releases":[{"id":"../x"},{"id":")" + uuid('b') + R"(","release-group":{"id":"../y"}}]})"); CHECK_EQ(a.search(), "b"); }
}

// Another album's cover would end the search before the tags' own group is asked.
TEST(noReleasesOfAnotherGroup) {
    { Archive a; for (const char c : {'a', 'd'}) a.has[c] = FakeHttp::text(200, image({c}, "Front")); CHECK_EQ(a.search(uuid('d')), "D d"); }
    // Those of the tags' group are looked for beyond the first three. One whose group isn't told may be of it.
    const std::string mixed = R"({"releases":[)" + text::join(std::vector<std::string>{release('a', 'f'), release('b', 'f'), release('c', 'f'), release('e', 'D'), R"({"id":")" + uuid('b') + R"("})"}, ",") + "]}";
    { Archive a; a.lookup = FakeHttp::text(200, mixed); CHECK_EQ(a.search(uuid('d')), "ebD"); }
}

TEST(theTagsOwnIds) {
    { Archive a; CHECK_EQ(a.search(uuid('f')), "abcF"); }
    { Archive a; CHECK_EQ(a.search("../x"), "abcF"); }
    { Archive a; CHECK_EQ(a.search(uuid('d'), uuid('e')), "eD"); }
    // The group is asked also if MusicBrainz knows nothing.
    { Archive a; a.lookup = FakeHttp::text(200, "{}"); a.has['d'] = FakeHttp::text(200, image("d", "Front")); CHECK_EQ(a.search(uuid('d')), "D d"); }
    { Archive a; a.lookup = FakeHttp::text(200, "{}"); CHECK_EQ(a.search(uuid('d')), "D No matching release found"); }
    { Archive a; a.lookup = {.status = 500}; a.has['d'] = FakeHttp::text(200, image("d", "Front")); CHECK_EQ(a.search(uuid('d')), "D d MusicBrainz error: 500"); }
}

// What it has found by then stays.
TEST(outOfTime) {
    Bench b;
    b.http->setAnswer([](const HttpRequest& r) { return FakeHttp::text(200, r.url.starts_with("https://musicbrainz.org") ? releases("ab", 'f') : image("a", "Back")); });
    const auto source = make(b);
    TrackInfo track;
    track.artist = track.albumArtist = track.album = "x";
    const auto outcome = std::make_shared<Outcome>();
    source->search(track, Millis(35000), into(outcome));
    b.http->deliver();
    b.executor->runAll();
    b.http->deliver();
    b.executor->advance(Millis(34999));
    CHECK_EQ(outcome->calls, 0);
    b.executor->advance(Millis(1));
    CHECK_EQ(outcome->calls, 1);
    CHECK_EQ(outcome->artwork.size(), 1u);
    CHECK(outcome->error && outcome->error->code == ArtworkError::Timeout && outcome->error->service.empty());
    b.run(Millis(60000));
    CHECK_EQ(outcome->calls, 1);
    CHECK_EQ(b.http->requests().size(), 3u);
}

// Its lookup too, also one that only waits for its turn. It is MusicBrainz that hasn't answered then.
TEST(outOfTimeInTheLookup) {
    Bench b;
    const auto source = make(b);
    TrackInfo track;
    track.artist = track.albumArtist = track.album = "x";
    const auto outcome = std::make_shared<Outcome>();
    source->search(track, Millis(500), into(outcome));
    b.executor->advance(Millis(500));
    CHECK(outcome->error && outcome->error->code == ArtworkError::Timeout);
    CHECK_EQ(outcome->error->service, "MusicBrainz");
    source->search(track, Millis(400), into(outcome));
    b.executor->advance(Millis(10000));
    CHECK_EQ(outcome->calls, 2);
    CHECK_EQ(outcome->error->service, "MusicBrainz");
    CHECK_EQ(b.http->requests().size(), 1u);
}

TEST(cancelDuringTheLookup) {
    Bench b;
    const auto source = make(b);
    TrackInfo track;
    track.artist = track.albumArtist = track.album = "x";
    const auto outcome = std::make_shared<Outcome>();
    source->search(track, Millis(35000), into(outcome));
    b.executor->runAll();
    CHECK_EQ(b.http->waiting(), 1u);
    source->cancel();
    b.run();
    CHECK_EQ(outcome->calls, 0);
    CHECK_EQ(b.http->requests().size(), 1u);

    // The id of the tags comes later too, and a cancel before that counts.
    track.releaseId = "01234567-89ab-cdef-0123-456789abcdef";
    source->search(track, Millis(35000), into(outcome));
    source->cancel();
    b.run();
    CHECK_EQ(outcome->calls, 0);
    CHECK_EQ(b.http->requests().size(), 1u);
}

// A cancel reaches the lookup too, also one that waits for its turn.
TEST(cancelWhileTheLookupWaits) {
    Bench b;
    const auto source = make(b);
    TrackInfo track;
    track.artist = track.albumArtist = track.album = "x";
    const auto outcome = std::make_shared<Outcome>();
    source->search(track, Millis(35000), into(outcome));
    b.run();
    CHECK_EQ(outcome->calls, 1);
    source->search(track, Millis(35000), into(outcome));
    b.run();
    source->cancel();
    b.run(Millis(1000));
    CHECK_EQ(outcome->calls, 1);
    CHECK_EQ(b.http->requests().size(), 1u);
}

// Releases of the album come before others that MusicBrainz takes for alike, and what each is goes along.
TEST(theFittingReleases) {
    const auto named = [](char id, const std::string& title, char group = 'f') {
        return R"({"id":")" + uuid(id) + R"(","title":")" + title + R"(","date":"1999","track-count":9,"artist-credit":[{"name":"X"}],"release-group":{"id":")" + uuid(group) + R"("}})";
    };
    const auto of = [](const std::vector<std::string>& all) { return FakeHttp::text(200, R"({"releases":[)" + text::join(all, ",") + "]}"); };
    { Archive a; a.lookup = of({named('a', "Other"), named('b', "x (Live)"), named('c', "x (Deluxe)"), named('d', "X", 'e')}); CHECK_EQ(a.search(), "dcE"); }
    { Archive a; a.lookup = of({named('a', "Other")}); CHECK_EQ(a.search(), "aF"); }

    Archive a;
    a.lookup = of({named('a', "x")});
    a.has['a'] = FakeHttp::text(200, image("a", "Back"));
    a.has['f'] = FakeHttp::text(200, image("f", "Front"));
    CHECK_EQ(a.search(), "aF a f");
    const AlbumClaim claim{.id = uuid('a'), .artist = "X", .album = "x", .year = 1999, .trackCount = 9};
    CHECK(a.outcome->artwork.at(0).claim == claim && a.outcome->artwork.at(1).claim == claim);

    Archive tagged;
    tagged.lookup = of({named('a', "x"), named('b', "x", 'd')});
    tagged.has['d'] = FakeHttp::text(200, image("d", "Front"));
    CHECK_EQ(tagged.search(uuid('d')), "bD d");
    CHECK(tagged.outcome->artwork.at(0).claim.byGroupId && tagged.outcome->artwork.at(0).claim.id == uuid('b'));

    Archive release;
    release.has['e'] = FakeHttp::text(200, image("e", "Front"));
    CHECK_EQ(release.search({}, uuid('e')), "e e");
    CHECK(release.outcome->artwork.at(0).claim == (AlbumClaim{.id = uuid('e'), .byReleaseId = true}));
}

// MusicBrainz names seven releases that are called the same, and the user's comes second or last.
TEST(theEditionOfTheFolder) {
    struct Edition { char id; int tracks, year; };
    const auto proved = [](const std::vector<Edition>& editions, const std::string& covers, int year = 0) {
        Bench b;
        std::string asked;
        b.http->setAnswer([&](const HttpRequest& r) {
            const auto count = [&](char id) { return std::ranges::find(editions, id, &Edition::id)->tracks; };
            if (r.url.find("?inc=recordings") != std::string::npos) {
                std::string rows;
                for (int n = 1; n <= count(r.url[r.url.find("/release/") + 9]); ++n)
                    rows += (n > 1 ? "," : "") + std::string(R"({"position":)") + std::to_string(n) + R"(,"title":"t","length":100000})";
                return FakeHttp::text(200, R"({"media":[{"position":1,"tracks":[)" + rows + "]}]}");
            }
            if (r.url.starts_with("https://musicbrainz.org")) {
                std::string all;
                for (const Edition& e : editions)
                    all += (all.empty() ? "" : ",") + std::string(R"({"id":")") + uuid(e.id) + R"(","title":"x","date":")" + std::to_string(e.year) + R"(","track-count":)" + std::to_string(e.tracks) +
                           R"(,"artist-credit":[{"name":"x"}],"release-group":{"id":")" + uuid('f') + R"("}})";
                return FakeHttp::text(200, R"({"releases":[)" + all + "]}");
            }
            const char c = r.url[r.url.rfind('/') + 1];
            asked += c;
            return covers.find(c) == std::string::npos ? HttpResponse{.status = 404} : FakeHttp::text(200, image({c}, "Front"));
        });
        AlbumFacts mine{.artist = "x", .album = "x", .year = year, .tracks = {}};
        for (int n = 1; n <= 10; ++n) mine.tracks.push_back({1, n, "t", 100});
        TrackInfo track;
        track.artist = track.albumArtist = track.album = "x";
        track.year = year;
        track.albumTracks = 10;
        const auto source = make(b);
        const auto outcome = std::make_shared<Outcome>();
        source->search(track, Millis(35000), into(outcome));
        b.run();
        std::string out = asked + ":";
        proveAlbum(*source, mine, outcome->artwork, [&out](std::vector<RemoteArtwork> artwork, std::optional<SourceError>) {
            for (const RemoteArtwork& a : artwork) if (a.match.level == MatchLevel::Proved) out += " " + a.claim.id.substr(0, 1) + "/" + a.fullUrl.value_or("-").substr(20);
        });
        for (int i = 0; i < 3; ++i) b.run(Millis(1000));
        return out;
    };
    const std::vector<Edition> editions = {{'a', 12, 1999}, {'b', 12, 1999}, {'c', 14, 1999}, {'d', 12, 1999}, {'e', 10, 2005}, {'1', 15, 1999}, {'2', 10, 1999}};
    CHECK_EQ(proved(editions, "abcde12"), "e2: e/e 2/2");
    CHECK_EQ(proved(editions, "abcde12", 1999), "2e: 2/2 e/e");
    CHECK_EQ(proved({{'a', 12, 1999}, {'b', 10, 1999}}, "ab"), "ba: b/b");
    CHECK_EQ(proved(editions, "f", 1999), "2eaf: 2/f e/f");          // the group's picture
}

// Two of the same length, and the second is the album.
TEST(theSecondFinalist) {
    Bench b;
    b.http->setAnswer([](const HttpRequest& r) {
        const auto named = [](char id) { return R"({"id":")" + uuid(id) + R"(","title":"x","track-count":3,"artist-credit":[{"name":"x"}]})"; };
        if (r.url.find("?inc=recordings") != std::string::npos) {
            const std::string length = r.url.find(uuid('b')) != std::string::npos ? "100000" : "200000";
            std::string rows;
            for (int n = 1; n <= 3; ++n) rows += (n > 1 ? "," : "") + std::string(R"({"position":)") + std::to_string(n) + R"(,"title":"t","length":)" + length + "}";
            return FakeHttp::text(200, R"({"media":[{"position":1,"tracks":[)" + rows + "]}]}");
        }
        if (r.url.starts_with("https://musicbrainz.org")) return FakeHttp::text(200, R"({"releases":[)" + named('a') + "," + named('b') + "]}");
        return FakeHttp::text(200, image({r.url[r.url.rfind('/') + 1]}, "Front"));
    });
    TrackInfo track;
    track.artist = track.albumArtist = track.album = "x";           // without a count, as in a search by hand
    const auto source = make(b);
    const auto outcome = std::make_shared<Outcome>();
    source->search(track, Millis(35000), into(outcome));
    b.run();
    std::string levels;
    proveAlbum(*source, {.artist = "x", .album = "x", .tracks = {{1, 1, "t", 100}, {1, 2, "t", 100}, {1, 3, "t", 100}}}, outcome->artwork,
               [&levels](std::vector<RemoteArtwork> artwork, std::optional<SourceError>) { for (const RemoteArtwork& a : artwork) levels += "EPLOW"[static_cast<int>(a.match.level)]; });
    for (int i = 0; i < 3; ++i) b.run(Millis(1000));
    CHECK_EQ(levels, "LP");
}

TEST(trackListsAreMusicBrainzs) {
    Bench b;
    b.http->setAnswer([](const HttpRequest& r) {
        return FakeHttp::text(200, r.url.find("?inc=recordings") != std::string::npos ? R"({"media":[{"position":1,"tracks":[{"position":1,"title":"One","length":1000}]}]})"
                                   : r.url.starts_with("https://musicbrainz.org") ? releases("a", 'f') : image("a", "Front"));
    });
    const auto source = make(b);
    TrackInfo track;
    track.artist = track.albumArtist = track.album = "x";
    source->search(track, Millis(35000), into(std::make_shared<Outcome>()));
    b.run(Millis(1000));
    std::optional<TrackList> got;
    source->tracks(uuid('a'), [&got](std::optional<TrackList> t, std::optional<SourceError>) { got = std::move(t); });
    b.run();
    CHECK(got && got->size() == 1);
    int calls = 0;
    source->tracks(uuid('a'), [&calls](auto&&...) { ++calls; });
    source->cancel();
    b.run(Millis(2000));
    CHECK_EQ(calls, 0);
    CHECK_EQ(b.http->requests().size(), 3u);                       // the cancelled one never went out
}

}  // namespace
