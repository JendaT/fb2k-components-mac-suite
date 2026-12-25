// Album lists for a drag: fetched once, waited for only as long as allowed, failures asked for again.

#include "ServiceHarness.h"
#include "common/tests/Check.h"
#include "tidal/AlbumTrackStore.h"
#include <chrono>
#include <thread>

using namespace jl;
using namespace jl::tidal;

namespace {

/// "1": two tracks, "3": none, others 403.
Result<HttpResponse> albumList(const std::string &url) {
    const std::string path = pathOf(url);
    if (path == "/v1/albums/1/tracks") return json(itemsOf(trackItems(501, 2)));
    if (path == "/v1/albums/3/tracks") return json(itemsOf("[]"));
    return refusal(403);
}

std::string titles(const TrackList &tracks) {
    if (!tracks) return "(unknown)";
    std::vector<std::string> out;
    for (const Shared<Track> &track : *tracks) out.push_back(track->title);
    return text::join(out, " ");
}

Track track(std::string id) {
    Track t;
    t.id = std::move(id);
    t.title = "t" + t.id;
    return t;
}

}

TEST(fetchedOnce) {
    ServiceHarness h;
    h.respond(albumList);
    const LogCapture log;
    const AlbumTrackStore store(h.api, h.seeder());
    CHECK_EQ(titles(store.cachedTracks("1")), "(unknown)");
    CHECK_EQ(titles(store.cachedTracks("")), "(unknown)");
    for (const char *id : {"1", "2", "3", "", "1"}) store.prefetch(id);
    h.answerAll();
    CHECK_EQ(h.sent(), 3u);
    CHECK_EQ(titles(store.cachedTracks("1")), "t501 t502");
    CHECK_EQ(titles(store.cachedTracks("3")), "");
    CHECK_EQ(titles(store.cachedTracks("2")), "(unknown)");
    CHECK_EQ(h.seedCalls, 2);
    CHECK_EQ(h.seeded.size(), 2u);
    CHECK(takeLog({"Album 2 track"}) == std::vector<std::string>{"Album 2 track list not fetched: Subscription required"});

    store.prefetch("1");
    store.prefetch("3");
    h.settle();
    CHECK_EQ(h.sent(), 3u);
    store.prefetch("2");   // the failed one
    h.answerAll();
    CHECK_EQ(h.sent(), 4u);
    CHECK(h.slotsBack());
}

TEST(waitTakesWhatIsKnown) {
    ServiceHarness h;
    h.respond(albumList);
    const AlbumTrackStore store(h.api, h.seeder());
    store.setTracks("12", {std::make_shared<const Track>(track("601"))});
    store.setTracks("", {});
    const std::vector<std::string> ids{"1", "12", ""};
    // Nobody answers on this thread, so the wait runs out.
    const auto start = std::chrono::steady_clock::now();
    auto found = store.waitForAlbums(ids, Millis(100));
    CHECK(std::chrono::steady_clock::now() - start >= std::chrono::milliseconds(95));
    CHECK_EQ(found.size(), 1u);
    CHECK_EQ(titles(found["12"]), "t601");

    // The late answer is there for the next one.
    h.answerAll();
    found = store.waitForAlbums(ids, Millis(60'000));
    CHECK_EQ(found.size(), 2u);
    CHECK_EQ(titles(found["1"]), "t501 t502");
    CHECK_EQ(h.sent(), 1u);
}

TEST(waitEndsWithTheLastAnswer) {
    ServiceHarness h;
    h.respond(albumList);
    const AlbumTrackStore store(h.api, h.seeder());
    const std::vector<std::string> ids{"1", "3"};
    std::map<std::string, TrackList> found;
    std::atomic<bool> hasStarted = false;
    std::chrono::steady_clock::duration waited{};
    for (const std::string &id : ids) store.prefetch(id);
    std::thread waiter([&] {
        const auto start = std::chrono::steady_clock::now();
        hasStarted = true;
        found = store.waitForAlbums(ids, Millis(60'000));
        waited = std::chrono::steady_clock::now() - start;
    });
    while (!hasStarted) std::this_thread::yield();
    std::this_thread::sleep_for(std::chrono::milliseconds(50));   // so that it is waiting by now
    h.answerAll();
    waiter.join();
    // The lists are found at the limit too, so only the time tells who ended the wait.
    CHECK(waited < std::chrono::seconds(30));
    CHECK_EQ(found.size(), 2u);
    CHECK_EQ(titles(found["1"]), "t501 t502");
    CHECK_EQ(titles(found["3"]), "");
}

TEST(boundedStore) {
    ServiceHarness h;
    const AlbumTrackStore store(h.api, h.seeder());
    for (int i = 0; i < 301; ++i) store.setTracks(std::to_string(i), {});
    CHECK(!store.cachedTracks("0"));
    CHECK(store.cachedTracks("1") != nullptr);
    CHECK(store.cachedTracks("300") != nullptr);
}
