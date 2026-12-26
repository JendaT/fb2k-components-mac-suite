// Album artists: one request per album and one at a time, answers remembered, a failure not, nothing asked while quitting.

#include "ServiceHarness.h"
#include "common/tests/Check.h"
#include "tidal/AlbumArtistStore.h"
#include "tidal/TidalQuit.h"

using namespace jl;
using namespace jl::tidal;

namespace {

struct Lookup {
    int calls = 0;
    OptionalText artist;
    AlbumArtistDone done() {
        return [this](const OptionalText &found) {
            ++calls;
            artist = found;
        };
    }
};

/// "R<id>" is the artist of album <id>.
Result<HttpResponse> albumRecord(const std::string &url) {
    const std::string id = pathOf(url).substr(std::string("/v1/albums/").size());
    if (id == "404" || id == "403") return refusal(std::stoi(id));
    if (id == "50") return json(R"({"id":50,"title":"No artist"})");
    return json("{\"id\":" + id + ",\"title\":\"A\",\"artist\":{\"id\":1,\"name\":\"R" + id + "\"}}");
}

Album album(std::string id, OptionalText artist) {
    Album a;
    a.id = std::move(id);
    a.artist = std::move(artist);
    return a;
}

}

TEST(oneRequestPerAlbum) {
    ServiceHarness h;
    h.respond([](const std::string &) { return json(R"({"id":77,"title":"A","artist":{"id":5,"name":"Various Artists"}})"); });
    const AlbumArtistStore store(h.api);
    CHECK(!store.cachedArtist("77"));
    CHECK(!store.cachedArtist(""));
    std::vector<Lookup> tracks(12);
    for (Lookup &track : tracks) store.lookUpArtist("77", track.done());
    h.settle();
    CHECK_EQ(h.sent(), 1u);
    CHECK_EQ(pathOf(h.url(0)), "/v1/albums/77");
    h.answerAll();
    for (const Lookup &track : tracks) {
        CHECK_EQ(track.calls, 1);
        CHECK_EQ(track.artist.value_or(""), "Various Artists");
    }
    CHECK_EQ(h.sent(), 1u);
    CHECK_EQ(store.cachedArtist("77").value_or(""), "Various Artists");
    CHECK(store.hasAnswer("77"));

    Lookup again;
    store.lookUpArtist("77", again.done());
    CHECK_EQ(again.calls, 1);   // inside the call
    CHECK_EQ(h.sent(), 1u);
    CHECK(h.slotsBack());
}

TEST(oneAlbumAtATime) {
    ServiceHarness h;
    h.respond(albumRecord);
    const AlbumArtistStore store(h.api);
    std::vector<Lookup> albums(100);
    for (int i = 0; i < 100; ++i) store.lookUpArtist(std::to_string(1000 + i), albums[static_cast<std::size_t>(i)].done());
    h.settle();
    CHECK_EQ(h.sent(), 1u);
    CHECK_EQ(h.gates->shared.inUse(), 1);
    h.http->deliver();
    h.settle();
    CHECK_EQ(h.sent(), 2u);
    h.answerAll();
    for (int i = 0; i < 100; ++i) {
        const Lookup &lookup = albums[static_cast<std::size_t>(i)];
        CHECK_EQ(lookup.calls, 1);
        CHECK_EQ(lookup.artist.value_or(""), "R" + std::to_string(1000 + i));
        CHECK_EQ(pathOf(h.url(static_cast<std::size_t>(i))), "/v1/albums/" + std::to_string(1000 + i));
    }
    CHECK_EQ(h.sent(), 100u);
}

TEST(noArtistAndFailures) {
    ServiceHarness h;
    h.respond(albumRecord);
    const AlbumArtistStore store(h.api);
    // Twice each: a definite "none" is asked for once, a failure again.
    struct Row { const char *id; std::size_t requests; };
    for (const Row &row : {Row{"50", 1}, Row{"404", 1}, Row{"403", 2}}) {
        const std::size_t before = h.sent();
        for (int i = 0; i < 2; ++i) {
            Lookup lookup;
            store.lookUpArtist(row.id, lookup.done());
            h.answerAll();
            CHECK_EQ(lookup.calls, 1);
            CHECK(!lookup.artist);
        }
        CHECK(!store.cachedArtist(row.id));
        CHECK_EQ(store.hasAnswer(row.id), row.requests == 1);
        CHECK_EQ(h.sent() - before, row.requests);
    }

    const std::size_t before = h.sent();
    Lookup none;
    store.lookUpArtist("", none.done());
    CHECK_EQ(none.calls, 1);
    CHECK(!none.artist);
    CHECK_EQ(h.sent(), before);

    Lookup after;
    store.lookUpArtist("8", after.done());
    h.answerAll();
    CHECK_EQ(after.artist.value_or(""), "R8");
}

TEST(notedAlbums) {
    ServiceHarness h;
    h.respond(albumRecord);
    const AlbumArtistStore store(h.api);
    const auto named = std::make_shared<const Album>(album("5", "N"));
    const auto bare = std::make_shared<const Album>(album("5", std::nullopt));
    store.noteAlbums({bare});
    CHECK(!store.hasAnswer("5"));
    store.noteAlbums({named, bare});
    CHECK_EQ(store.cachedArtist("5").value_or(""), "N");
    Lookup lookup;
    store.lookUpArtist("5", lookup.done());
    CHECK_EQ(lookup.calls, 1);
    CHECK_EQ(h.sent(), 0u);

    // Noted while the record without an artist is on its way: the artist stays.
    Lookup late;
    store.lookUpArtist("50", late.done());
    h.settle();
    store.noteAlbums({std::make_shared<const Album>(album("50", "Noted"))});
    h.answerAll();
    CHECK_EQ(late.calls, 1);
    CHECK_EQ(store.cachedArtist("50").value_or(""), "Noted");
}

TEST(noterDoesNotKeepTheStore) {
    AlbumNoter noter;
    {
        ServiceHarness h;
        const AlbumArtistStore store(h.api);
        noter = store.noter();
        noter({std::make_shared<const Album>(album("5", "N"))});
        CHECK_EQ(store.cachedArtist("5").value_or(""), "N");
    }
    noter({std::make_shared<const Album>(album("6", "N"))});
}

TEST(boundedStore) {
    ServiceHarness h;
    const AlbumArtistStore store(h.api);
    for (int i = 0; i < 2001; ++i) store.noteAlbums({std::make_shared<const Album>(album(std::to_string(i), "N"))});
    CHECK(!store.hasAnswer("0"));
    CHECK(store.hasAnswer("1"));
    CHECK(store.hasAnswer("2000"));
}

TEST(quitting) {
    ServiceHarness h;
    h.respond(albumRecord);
    const AlbumArtistStore store(h.api);
    std::vector<Lookup> lookups(3);
    for (std::size_t i = 0; i < lookups.size(); ++i) store.lookUpArtist(std::to_string(i + 1), lookups[i].done());
    h.settle();
    CHECK_EQ(h.sent(), 1u);
    setQuitting();
    h.answerAll();
    for (const Lookup &lookup : lookups) CHECK_EQ(lookup.calls, 1);   // nobody is left waiting
    CHECK_EQ(h.sent(), 1u);
    quittingFlag() = false;
}
