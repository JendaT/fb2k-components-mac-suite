#include "SourceFixtures.h"
#include "album_art/CoverArtArchive.h"

using namespace fixtures;

namespace {

std::shared_ptr<CoverArtArchive> make(Bench& b) {
    return std::make_shared<CoverArtArchive>(b.http, b.executor, std::make_shared<MusicBrainz>(b.http, b.executor, b.clock, musicBrainzUserAgent({}, {})));
}

TEST(replies) { checkArtwork("caa", 13, coverArtArchiveArtwork); }
TEST(searches) { checkSearches("caa", 21, make); }

// The Mac doesn't load http://, and the archive's own replies have it.
TEST(linksAreSecure) {
    const auto links = [](const std::string& full, const std::string& reduced) {
        const auto artwork = coverArtArchiveArtwork(R"({"images":[{"image":")" + full + R"(","thumbnails":{"500":")" + reduced + R"("}}]})");
        CHECK_EQ(artwork.size(), 1u);
        return artwork.at(0).fullUrl.value_or("-") + " " + artwork.at(0).thumbnailUrl.value_or("-");
    };
    CHECK_EQ(links("http://coverartarchive.org/release/1/2.jpg", "HTTP://CoverArtArchive.org/release/1/2-500.jpg"),
             "https://coverartarchive.org/release/1/2.jpg https://CoverArtArchive.org/release/1/2-500.jpg");
    CHECK_EQ(links("http://archive.org/a.jpg", "http://ia800.us.archive.org/a.jpg?b=http://c"), "https://archive.org/a.jpg https://ia800.us.archive.org/a.jpg?b=http://c");
    for (const char* other : {"http://img.example/1.jpg", "http://notarchive.org/1.jpg", "http://archive.org.example/1.jpg", "http://archive.org:8080/1.jpg", "https://archive.org/1.jpg"})
        CHECK_EQ(links(other, other), std::string(other) + " " + other);
}

TEST(cancelDuringTheLookup) {
    Bench b;
    const auto source = make(b);
    TrackInfo track;
    track.artist = track.albumArtist = track.album = "x";
    const auto outcome = std::make_shared<Outcome>();
    source->search(track, into(outcome));
    b.executor->runAll();
    CHECK_EQ(b.http->waiting(), 1u);
    source->cancel();
    b.run();
    CHECK_EQ(outcome->calls, 0);
    CHECK_EQ(b.http->requests().size(), 1u);

    // The id of the tags comes later too, and a cancel before that counts.
    track.releaseId = "01234567-89ab-cdef-0123-456789abcdef";
    source->search(track, into(outcome));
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
    source->search(track, into(outcome));
    b.run();
    CHECK_EQ(outcome->calls, 1);
    source->search(track, into(outcome));
    b.run();
    source->cancel();
    b.run(Millis(1000));
    CHECK_EQ(outcome->calls, 1);
    CHECK_EQ(b.http->requests().size(), 1u);
}

}  // namespace
