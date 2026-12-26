// The resolve service: refs resolve in order, one bad ref doesn't cost the others, an album waits a moment for the
// record that names its artist, a cancel answers at once and starts no further page.

#include "ServiceHarness.h"
#include "common/tests/Check.h"
#include "tidal/ResolveService.h"
#include "tidal/TidalQuit.h"

using namespace jl;
using namespace jl::tidal;

namespace {

using Resolved = SharedOutcome<ResolveResult>;

const std::string kRecord = "/v1/albums/77";
bool isRecord(const std::string &url) { return pathOf(url) == kRecord; }

Result<HttpResponse> catalogue(const std::string &url) {
    const std::string path = pathOf(url);
    const std::string offsetText = queryValue(url, "offset");
    const int offset = offsetText.empty() ? 0 : std::stoi(offsetText);
    if (path == "/v1/albums/77/tracks") return json(itemsOf(offset == 0 ? trackItems(1000, 100) : trackItems(1100, 3)));
    if (path == "/v1/playlists/pl-1/tracks") return json(R"({"items":[{"item":{"id":501}},{"item":{"id":502}}]})");
    if (path == "/v1/artists/9/toptracks") return json(itemsOf(trackItems(900, 2)));
    if (path == "/v1/tracks/31") return json(R"({"id":31,"artist":{"id":9},"album":{"id":77}})");
    if (path == "/v1/tracks/34") return json(R"({"id":34})");
    // The seed first, then ids in no order.
    if (path == "/v1/tracks/31/radio") return json(itemsOf(R"([{"id":31},{"id":905},{"id":12},{"id":77}])"));
    if (path == "/v1/tracks/33/radio") return json(itemsOf("[]"));
    // 50 a page, for ever: the 300-track cap ends it.
    if (path == "/v1/search") return json("{\"tracks\":" + itemsOf(trackItems(10000 + offset, 50)) + "}");
    return refusal(404);
}

ServiceHarness::Responder withRecord(HttpResponse record) {
    return [record = std::move(record)](const std::string &url) { return isRecord(url) ? Result<HttpResponse>(record) : catalogue(url); };
}

struct Harness : ServiceHarness {
    Harness() { respond(catalogue); }

    ResolveService service(std::optional<AlbumArtistStore> artists = std::nullopt) {
        return {api.sourceClient(), executor, hasSession(), seeder(), std::move(artists)};
    }
    /// Told of every album record the client sees.
    AlbumArtistStore artists() {
        const AlbumArtistStore store(api);
        api.setAlbumNoter(store.noter());
        return store;
    }
    void run(Resolved &o, std::vector<ResolveRef> refs) {
        service().resolve(std::move(refs), o.done());
        answerAll();
    }
};

std::vector<std::string> ids(const Resolved &o) {
    std::vector<std::string> out;
    for (const std::string &location : o.value->locations) out.push_back(location.substr(std::string("tidal://track/").size()));
    return out;
}

}

TEST(inOrder) {
    Harness h;
    const LogCapture log;
    Resolved o;
    h.service().resolve({{ts_kind_track, "123"}, {ts_kind_album, "77"}, {ts_kind_playlist, "pl-1"}, {ts_kind_artist, "9"}}, o.done());
    CHECK_EQ(o.calls, 0);
    h.answerAll();
    CHECK(o.succeeded());
    const std::vector<std::string> found = ids(o);
    CHECK_EQ(found.size(), 108u);
    CHECK_EQ(found[0] + " " + found[1] + " " + found[103] + " " + found[104] + " " + found[106], "123 1000 1102 501 900");
    CHECK_EQ(o.value->locations[1], "tidal://track/1000");
    CHECK_EQ(o.value->tracksByLocation.size(), 107u);
    CHECK_EQ(o.value->tracksByLocation.at("tidal://track/1102")->id, "1102");
    CHECK(!o.value->tracksByLocation.contains("tidal://track/123"));
    CHECK_EQ(o.value->failedRefCount, 0u);
    CHECK_EQ(o.value->message, "");
    CHECK_EQ(h.seedCalls, 1);
    CHECK_EQ(h.seeded.size(), 107u);
    CHECK(takeLog({"Resolve"}) == std::vector<std::string>{"Resolve: 4 ref(s) -> 108 track(s), 0 failed"});
    CHECK(h.slotsBack());
}

TEST(answersInAnyOrder) {
    Harness h;
    Resolved o;
    h.service().resolve({{ts_kind_playlist, "pl-1"}, {ts_kind_artist, "9"}}, o.done());
    h.answerAllBut([](const std::string &url) { return pathOf(url).starts_with("/v1/playlists"); });
    CHECK_EQ(o.calls, 0);
    h.answerAllBut([](const std::string &) { return false; });
    CHECK(o.succeeded());
    CHECK_EQ(text::join(ids(o), " "), "501 502 900 901");
}

TEST(someFail) {
    Harness h;
    Resolved o;
    h.run(o, {{ts_kind_album, "404"}, {ts_kind_track, "12a"}, {ts_kind_artist, "9"}, {ts_kind_mix, "m"}});
    CHECK(o.succeeded());
    CHECK_EQ(o.value->failedRefCount, 3u);
    CHECK_EQ(o.value->locations.size(), 2u);
    CHECK_EQ(o.value->message, "3 of 4 items could not be resolved");

    Resolved all;
    h.run(all, {{ts_kind_album, "404"}, {ts_kind_track, ""}});
    CHECK(all.failedWith(ErrorCode::TrackNotFound));   // the first one's
    CHECK_EQ(all.value->failedRefCount, 2u);
    CHECK(h.slotsBack());
}

TEST(refusedWithoutARequest) {
    Harness h;
    struct Row { ResolveRef ref; ErrorCode code; const char *message; };
    const Row rows[] = {
        {{ts_kind_track, ""}, ErrorCode::InvalidURL, "Empty TIDAL id"},
        {{ts_kind_query, ""}, ErrorCode::InvalidURL, "Empty TIDAL id"},
        {{ts_kind_track, "12a"}, ErrorCode::InvalidURL, "Not a TIDAL track id"},
        {{ts_kind_artist, "of-track:3x"}, ErrorCode::InvalidURL, "Not a TIDAL track id"},
        {{ts_kind_album, "of-track:"}, ErrorCode::InvalidURL, "Not a TIDAL track id"},
        {{ts_kind_mix, "m"}, ErrorCode::UnsupportedURLType, "TIDAL cannot resolve this mix"},
        {{ts_kind_mix, "31"}, ErrorCode::UnsupportedURLType, "TIDAL cannot resolve this mix"},
        {{ts_kind_mix, "radio:track:"}, ErrorCode::UnsupportedURLType, "TIDAL cannot resolve this mix"},
        {{ts_kind_mix, "radio:track:3x"}, ErrorCode::UnsupportedURLType, "TIDAL cannot resolve this mix"},
        {{ts_kind_mix, "radio:artist:31"}, ErrorCode::UnsupportedURLType, "TIDAL cannot resolve this mix"},
        {{static_cast<ts_kind>(9), "1"}, ErrorCode::UnsupportedURLType, "TIDAL cannot resolve this kind"},
    };
    for (const Row &row : rows) {
        Resolved o;
        h.run(o, {row.ref});
        CHECK(o.failedWith(row.code));
        CHECK_EQ(o.failure->message, row.message);
        CHECK_EQ(o.value->message, "1 of 1 item could not be resolved");
    }
    CHECK_EQ(h.sent(), 0u);
}

TEST(tracksNothingAndSignedOut) {
    Harness h;
    Resolved tracks;
    h.run(tracks, {{ts_kind_track, "1"}, {ts_kind_track, "2"}});
    CHECK(tracks.succeeded());
    CHECK_EQ(tracks.value->locations.size(), 2u);
    CHECK(tracks.value->tracksByLocation.empty());
    CHECK_EQ(h.seedCalls, 0);

    Resolved none;
    h.run(none, {});
    CHECK(none.succeeded());
    CHECK(none.value->locations.empty());

    h.isSignedIn = false;
    Resolved out;
    h.run(out, {{ts_kind_album, "77"}});
    CHECK(out.failedWith(ErrorCode::NotAuthenticated));
    CHECK(out.value == nullptr);
    CHECK_EQ(h.sent(), 0u);
}

TEST(query) {
    Harness h;
    Resolved o;
    h.run(o, {{ts_kind_query, "coltrane"}});
    CHECK_EQ(o.value->locations.size(), 300u);
    CHECK_EQ(o.value->tracksByLocation.size(), 300u);
    CHECK_EQ(h.sent(), 6u);
    CHECK_EQ(queryValue(h.url(5), "offset"), "250");
    CHECK_EQ(queryValue(h.url(5), "limit"), "50");

    // A short page ends it.
    h.respond([](const std::string &url) {
        return json("{\"tracks\":" + itemsOf(queryValue(url, "offset") == "0" ? trackItems(1, 50) : trackItems(51, 7)) + "}");
    });
    Resolved few;
    h.run(few, {{ts_kind_query, "rare"}});
    CHECK_EQ(few.value->locations.size(), 57u);
    CHECK_EQ(h.sent(), 8u);

    // A page that fails costs the ref.
    h.respond([](const std::string &url) { return queryValue(url, "offset") == "0" ? catalogue(url) : Result<HttpResponse>(refusal(403)); });
    Resolved broken;
    h.run(broken, {{ts_kind_query, "coltrane"}});
    CHECK(broken.failedWith(ErrorCode::SubscriptionRequired));
    CHECK(broken.value->locations.empty());
    CHECK(h.slotsBack());
}

TEST(radio) {
    Harness h;
    Resolved o;
    h.run(o, {{ts_kind_mix, "radio:track:31"}});
    CHECK(o.succeeded());
    CHECK_EQ(text::join(ids(o), " "), "31 905 12 77");
    CHECK_EQ(o.value->tracksByLocation.size(), 4u);
    CHECK_EQ(h.seeded.size(), 4u);
    CHECK_EQ(h.sent(), 1u);
    CHECK_EQ(queryValue(h.url(0), "limit"), "100");

    // 404, and an empty list.
    for (const char *id : {"radio:track:32", "radio:track:33"}) {
        Resolved none;
        h.run(none, {{ts_kind_mix, id}});
        CHECK(none.failedWith(ErrorCode::NoRadio));
        CHECK_EQ(none.failure->message, "No radio for this track");
    }
    h.respond([](const std::string &) { return refusal(403); });
    Resolved refused;
    h.run(refused, {{ts_kind_mix, "radio:track:31"}});
    CHECK(refused.failedWith(ErrorCode::SubscriptionRequired));
}

// The album and artist of a track: its record first, then as the plain id.
TEST(ofTrack) {
    Harness h;
    Resolved album;
    h.run(album, {{ts_kind_album, "of-track:31"}});
    CHECK_EQ(album.value->locations.size(), 103u);
    CHECK_EQ(pathOf(h.url(0)), "/v1/tracks/31");
    CHECK_EQ(h.sent(), 3u);
    CHECK_EQ(h.seeded.size(), 103u);

    Resolved artist;
    h.run(artist, {{ts_kind_artist, "of-track:31"}});
    CHECK_EQ(text::join(ids(artist), " "), "900 901");

    Resolved missing, nameless;
    h.run(missing, {{ts_kind_artist, "of-track:404"}});
    CHECK(missing.failedWith(ErrorCode::TrackNotFound));
    h.run(nameless, {{ts_kind_artist, "of-track:34"}});
    CHECK(nameless.failedWith(ErrorCode::InvalidResponse));
    CHECK_EQ(nameless.failure->message, "The track names no album or artist");
    CHECK_EQ(h.sent(), 7u);
}

TEST(cancelBetweenRequests) {
    // During the track's record, the album's first page and its second.
    for (std::size_t running = 0; running < 3; ++running) {
        Harness h;
        Resolved o;
        const auto operation = h.service().resolve({{ts_kind_album, "of-track:31"}}, o.done());
        h.settle();
        for (std::size_t i = 0; i < running; ++i) {
            h.http->deliver();
            h.settle();
        }
        CHECK_EQ(h.sent(), running + 1);
        operation->cancel();
        CHECK_EQ(o.calls, 0);
        h.executor->runMain();
        CHECK(o.failedWith(ErrorCode::Cancelled));
        CHECK(o.value == nullptr);
        h.answerAll();
        CHECK_EQ(o.calls, 1);
        CHECK_EQ(h.sent(), running + 1);
        CHECK_EQ(h.seedCalls, 0);
        CHECK(h.slotsBack());
    }

    Harness h;
    Resolved o;
    const auto operation = h.service().resolve({{ts_kind_query, "coltrane"}}, o.done());
    h.settle();
    operation->cancel();
    h.answerAll();
    CHECK(o.failedWith(ErrorCode::Cancelled));
    CHECK_EQ(h.sent(), 1u);
}

TEST(albumArtistNextToTheTracks) {
    Harness h;
    h.respond(withRecord(json(R"({"id":77,"artist":{"id":1,"name":"Various Artists"}})")));
    const AlbumArtistStore artists = h.artists();
    const ResolveService service = h.service(artists);
    // Unknown: the record, too. Then known: the tracks alone.
    for (const char *id : {"77", "of-track:31"}) {
        Resolved o;
        service.resolve({{ts_kind_album, id}}, o.done());
        h.answerAll();
        CHECK(o.succeeded());
        CHECK_EQ(o.value->locations.size(), 103u);
        CHECK_EQ(artists.cachedArtist("77").value_or(""), "Various Artists");
        CHECK_EQ(h.sentTo(kRecord), 1u);
    }

    // A track's album that isn't known yet.
    const AlbumArtistStore fresh = h.artists();
    Resolved o;
    h.service(fresh).resolve({{ts_kind_album, "of-track:31"}}, o.done());
    h.answerAll();
    CHECK(o.succeeded());
    CHECK_EQ(fresh.cachedArtist("77").value_or(""), "Various Artists");
    CHECK_EQ(h.sentTo(kRecord), 2u);
}

TEST(tracksWaitForTheRecord) {
    Harness h;
    h.respond(withRecord(json(R"({"id":77,"artist":{"name":"Late"}})")));
    const AlbumArtistStore artists = h.artists();
    Resolved o;
    h.service(artists).resolve({{ts_kind_album, "77"}}, o.done());
    h.answerAllBut(isRecord);
    CHECK_EQ(h.sent(), 3u);
    h.pass(1999);
    CHECK_EQ(o.calls, 0);
    h.answerAllBut([](const std::string &) { return false; });
    CHECK(o.succeeded());
    CHECK_EQ(artists.cachedArtist("77").value_or(""), "Late");
}

TEST(recordNeverComes) {
    Harness h;
    const LogCapture log;
    const AlbumArtistStore artists = h.artists();
    Resolved o;
    h.service(artists).resolve({{ts_kind_album, "77"}}, o.done());
    h.answerAllBut(isRecord);
    h.pass(2000);
    h.answerAllBut([](const std::string &) { return false; });   // the network lets go of it
    CHECK(o.succeeded());
    CHECK_EQ(o.value->locations.size(), 103u);
    CHECK_EQ(o.value->failedRefCount, 0u);
    CHECK(!artists.hasAnswer("77"));
    CHECK(takeLog({"Album 77 artist"}) == std::vector<std::string>{"Album 77 artist not fetched: Cancelled"});
    CHECK(h.slotsBack());

    // Cancelled with only the record on its way.
    Resolved dropped;
    const auto operation = h.service(artists).resolve({{ts_kind_album, "77"}}, dropped.done());
    h.answerAllBut(isRecord);
    CHECK_EQ(h.gates->source.inUse(), 1);
    operation->cancel();
    h.executor->runMain();
    CHECK(dropped.failedWith(ErrorCode::Cancelled));
    h.answerAllBut([](const std::string &) { return false; });
    h.pass(5000);
    CHECK_EQ(dropped.calls, 1);
    CHECK(h.slotsBack());
}

TEST(tracksFailWhileTheRecordIsOnItsWay) {
    Harness h;
    h.respond([](const std::string &url) { return isRecord(url) ? json(R"({"id":77,"artist":{"name":"N"}})") : refusal(403); });
    const AlbumArtistStore artists = h.artists();
    Resolved o;
    h.service(artists).resolve({{ts_kind_album, "77"}}, o.done());
    h.answerAllBut(isRecord);
    h.answerAllBut([](const std::string &) { return false; });   // cancelled, without the wait
    CHECK(o.failedWith(ErrorCode::SubscriptionRequired));
    CHECK(!artists.hasAnswer("77"));
    CHECK(h.slotsBack());
}

TEST(recordWithoutUse) {
    // Missing, and naming no artist: as if nobody had asked.
    for (const HttpResponse &record : {refusal(404), json(R"({"id":77})")}) {
        Harness h;
        h.respond(withRecord(record));
        const AlbumArtistStore artists = h.artists();
        Resolved o;
        h.service(artists).resolve({{ts_kind_album, "77"}}, o.done());
        h.answerAll();
        CHECK(o.succeeded());
        CHECK_EQ(o.value->locations.size(), 103u);
        CHECK_EQ(o.value->message, "");
        CHECK(!artists.cachedArtist("77"));
    }
}

TEST(onlyAlbumsAskForARecord) {
    Harness h;
    Resolved o;
    h.service(h.artists()).resolve({{ts_kind_mix, "radio:track:31"}, {ts_kind_artist, "9"}, {ts_kind_playlist, "pl-1"},
                                    {ts_kind_query, "q"}, {ts_kind_track, "1"}}, o.done());
    h.answerAll();
    CHECK(o.succeeded());
    CHECK_EQ(o.value->failedRefCount, 0u);
    for (const std::string &url : h.urls()) CHECK(!pathOf(url).starts_with("/v1/albums"));
}

// Album records that answers to the browser and the search source carried.
TEST(albumsNoted) {
    const std::string album = R"({"id":10,"title":"A","artist":{"id":1,"name":"Noted"}})";
    const auto answer = [&](const std::string &url) {
        const std::string path = pathOf(url);
        if (path.ends_with("/favorites/albums")) return json(itemsOf("[{\"item\":" + album + "}]"));
        if (path.ends_with("/albums")) return json(itemsOf("[" + album + "]"));
        return json("{\"albums\":" + itemsOf("[" + album + R"(,{"id":11,"title":"B"}])") + "}");
    };
    for (int from = 0; from < 3; ++from) {
        Harness h;
        h.respond(answer);
        const AlbumArtistStore artists = h.artists();
        SharedOutcome<SearchResults> o;
        if (from == 0) {
            const SearchService search(h.api.sourceClient(), h.executor, h.hasSession(), nullptr);
            search.search({.text = "q", .kinds = SearchAlbums, .limit = 50}, o.done());
        }
        if (from == 1) h.api.artistAlbums("9", 50, [](const ListOf<Album> *, const std::optional<Failure> &) {});
        if (from == 2) h.api.favoriteAlbums(50, 0, [](const ListOf<Album> *, const std::optional<Failure> &) {});
        h.answerAll();
        CHECK_EQ(artists.cachedArtist("10").value_or(""), "Noted");
        CHECK(!artists.hasAnswer("11"));
        CHECK_EQ(h.sentTo("/v1/albums/10"), 0u);
    }
}

TEST(nothingWhileQuitting) {
    Harness h;
    Resolved o;
    h.service().resolve({{ts_kind_artist, "9"}}, o.done());
    setQuitting();
    h.answerAll();
    CHECK_EQ(o.calls, 0);
    CHECK(h.slotsBack());
    quittingFlag() = false;
}
