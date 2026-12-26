#include "cloud_streamer/CloudTrack.h"
#include "common/tests/Check.h"

using namespace jl::cloud_streamer;

static std::string durationText(double seconds) {
    CloudTrack track;
    track.duration = seconds;
    return formattedDuration(track);
}

TEST(durations) {
    CHECK_EQ(durationText(0), "--:--");
    CHECK_EQ(durationText(-5), "--:--");
    CHECK_EQ(durationText(0.4), "0:00");
    CHECK_EQ(durationText(59.9), "0:59");
    CHECK_EQ(durationText(60), "1:00");
    CHECK_EQ(durationText(187), "3:07");
    CHECK_EQ(durationText(3599.999), "59:59");
    CHECK_EQ(durationText(3600), "1:00:00");
    CHECK_EQ(durationText(3723), "1:02:03");
    CHECK_EQ(durationText(360000), "100:00:00");
}

TEST(internalAddress) {
    CHECK_EQ(trackAddressFor("https://soundcloud.com/dj-one/set-one"), "soundcloud://dj-one/set-one");
    // What isn't a track keeps its web address.
    CHECK_EQ(trackAddressFor("https://soundcloud.com/dj-one"), "https://soundcloud.com/dj-one");
    CHECK_EQ(trackAddressFor("https://example.com/a/b"), "https://example.com/a/b");
    CHECK_EQ(trackAddressFor(""), "");
}

TEST(texts) {
    CloudTrack track;
    CHECK_EQ(playableLocation(track), "");
    track.title = "T";
    track.webURL = "https://example.com/a";
    CHECK_EQ(displayTitle(track), "T");
    CHECK_EQ(playableLocation(track), "https://example.com/a");
    track.artist = "A";
    track.internalURL = "soundcloud://a/b";
    CHECK_EQ(displayTitle(track), "T - A");
    CHECK_EQ(playableLocation(track), "soundcloud://a/b");
}
