#include "SourceFixtures.h"
#include "album_art/CoverArtArchive.h"

using namespace fixtures;

namespace {

std::shared_ptr<CoverArtArchive> make(Bench& b) {
    return std::make_shared<CoverArtArchive>(b.http, b.executor, std::make_shared<MusicBrainz>(b.http, b.executor, b.clock, musicBrainzUserAgent({}, {})));
}

TEST(replies) { checkArtwork("caa", 13, coverArtArchiveArtwork); }
TEST(searches) { checkSearches("caa", 21, make); }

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
