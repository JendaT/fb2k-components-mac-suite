//
//  TrackTests.cpp
//  foo_jl_scrobble_mac
//
//  Validation, texts and creation of a track to scrobble
//

#include "scrobble/Track.h"

#include "common/Codec.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::scrobble;

namespace {
constexpr std::int64_t kNow = 1751000000;
const WallTime kWall = WallTime(std::chrono::seconds(kNow)) + std::chrono::microseconds(999999);

Track track(const std::string& artist = "A", const std::string& title = "T", std::int64_t duration = 180) {
    return makeTrack(artist, title, duration, kWall);
}
std::string repeated(std::string_view s, int count) {
    std::string out;
    for (int i = 0; i < count; i++) out += s;
    return out;
}
}

TEST(new_track) {
    const Track t = track("A", "T", 222);
    CHECK_EQ(t.artist, "A");
    CHECK_EQ(t.title, "T");
    CHECK_EQ(t.duration, 222);
    CHECK_EQ(t.timestamp, kNow);
    CHECK(t.status == Track::Status::Queued);
    CHECK_EQ(t.retryCount, 0);
    CHECK_EQ(t.trackNumber, 0);
    CHECK(!t.album && !t.albumArtist && !t.musicBrainzId && !t.lastError);

    const std::optional<Uuid> id = Uuid::parse(t.submissionId);
    CHECK(id.has_value());
    if (id) CHECK_EQ(t.submissionId, id->text(true));
    CHECK(t.submissionId != track().submissionId);
}

TEST(valid) {
    CHECK(track().isValid(kNow));
    CHECK(!track("").isValid(kNow));
    CHECK(!track("A", "").isValid(kNow));
}

TEST(duration_limits) {
    CHECK(!track("A", "T", 29).isValid(kNow));
    CHECK(track("A", "T", 30).isValid(kNow));
    CHECK(track("A", "T", 86400).isValid(kNow));
    CHECK(!track("A", "T", 86401).isValid(kNow));
}

TEST(timestamp_limits) {
    Track t = track();
    t.timestamp = 100;                              // before Last.fm existed
    CHECK(!t.isValid(kNow));
    t.timestamp = kNow + 60;
    CHECK(t.isValid(kNow));
    t.timestamp = kNow + 61;
    CHECK(!t.isValid(kNow));
}

// Characters as NSString counted them, not bytes
TEST(length_limits) {
    CHECK(track(repeated("a", 1024)).isValid(kNow));
    CHECK(!track(repeated("a", 1025)).isValid(kNow));
    CHECK(track("A", repeated("\xD0\x96", 1024)).isValid(kNow));
    CHECK(!track("A", repeated("\xD0\x96", 1025)).isValid(kNow));
    CHECK(track("A", repeated("\xF0\x9F\x8E\xB5", 512)).isValid(kNow));
    CHECK(!track("A", repeated("\xF0\x9F\x8E\xB5", 513)).isValid(kNow));
}

TEST(texts) {
    CHECK_EQ(track().deduplicationKey(), "A|T|1751000000");
    CHECK_EQ(track("Vela Norn", "Glass Tide").displayText(), "Vela Norn - Glass Tide");
    CHECK_EQ(Track().displayText(), "? - ?");
}
