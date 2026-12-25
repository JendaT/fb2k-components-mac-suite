#include "cloud_streamer/TrackInfo.h"
#include <limits>
#include "common/tests/Check.h"

using namespace jl::cloud_streamer;

static bool contains(const std::string& haystack, const std::string& needle) {
    return haystack.find(needle) != std::string::npos;
}

// No chapters -> empty CUE
TEST(empty) {
    TrackInfo info;
    info.title = "Mix";
    CHECK(info.generateCueSheet().empty());  // no chapters -> empty string
}

// Full CUE: header, numbering, frame math, per-track performer
TEST(full) {
    TrackInfo info;
    info.title = "My Mix";
    info.artist = "DJ Test";

    Chapter a; a.title = "Song A"; a.artist = "Artist A"; a.startTime = 0.0;
    Chapter b; b.title = "Song B"; b.startTime = 90.5;  // 01:30 + 0.5*75 = 37 frames
    info.chapters.push_back(a);
    info.chapters.push_back(b);

    std::string cue = info.generateCueSheet();

    CHECK(contains(cue, "TITLE \"My Mix\""));  // header TITLE
    CHECK(contains(cue, "PERFORMER \"DJ Test\""));  // header PERFORMER
    CHECK(contains(cue, "FILE \"stream\" WAVE"));  // single FILE entry
    CHECK(contains(cue, "TRACK 01 AUDIO"));  // first track zero-padded
    CHECK(contains(cue, "TRACK 02 AUDIO"));  // second track
    CHECK(contains(cue, "INDEX 01 00:00:00"));  // first index at zero
    CHECK(contains(cue, "INDEX 01 01:30:37"));  // MM:SS:FF frame math (90.5s)
    CHECK(contains(cue, "TITLE \"Song A\""));  // chapter title A
    CHECK(contains(cue, "PERFORMER \"Artist A\""));  // chapter performer A
    CHECK(!contains(cue, "PERFORMER \"Artist B\""));  // no performer for chapter B (empty artist)
}

// Quote escaping
TEST(escaping) {
    TrackInfo info;
    info.title = "Say \"Hi\"";
    info.artist = "DJ";
    Chapter c; c.title = "Track \"One\""; c.startTime = 0.0;
    info.chapters.push_back(c);

    std::string cue = info.generateCueSheet();
    CHECK(contains(cue, "TITLE \"Say \\\"Hi\\\"\""));  // escaped quotes in header title
    CHECK(contains(cue, "TITLE \"Track \\\"One\\\"\""));  // escaped quotes in chapter title
}

// Track >= 10 keeps two-digit numbering (no extra zero)
TEST(numbering) {
    TrackInfo info;
    info.title = "Long Mix";
    for (int i = 0; i < 11; i++) {
        Chapter c; c.title = "T"; c.startTime = i * 10.0;
        info.chapters.push_back(c);
    }
    std::string cue = info.generateCueSheet();
    CHECK(contains(cue, "TRACK 09 AUDIO"));  // track 9 zero-padded
    CHECK(contains(cue, "TRACK 10 AUDIO"));  // track 10 two digits
    CHECK(contains(cue, "TRACK 11 AUDIO"));  // track 11 two digits
    CHECK(!contains(cue, "TRACK 010"));  // no over-padding past 9
}

// Start times at the edges
TEST(startTimes) {
    const auto index = [](double start) {
        TrackInfo info;
        info.chapters.push_back({"T", "", start, 0});
        const std::string cue = info.generateCueSheet();
        const std::string key = "INDEX 01 ";
        return cue.substr(cue.find(key) + key.size());
    };
    const auto shows = [&](double start, const char* expected) {
        const std::string text = index(start);
        if (text != std::string(expected) + "\n") std::printf("  %g: %s", start, text.c_str());
        return text == std::string(expected) + "\n";
    };
    CHECK(shows(0.999, "00:00:74"));  // frames are cut, not rounded
    CHECK(shows(0.987, "00:00:74"));  // 75 frames per second
    CHECK(shows(5999.5, "99:59:37"));  // 99 minutes
    CHECK(shows(6000, "100:00:00"));  // minutes may pass 99
    CHECK(shows(-0.5, "00:00:0-37"));  // negative
    CHECK(shows(-61.5, "0-1:0-1:0-37"));  // negative minutes
    CHECK(shows(1e30, "35791394:07:2147483647"));  // too large
    CHECK(shows(-1e30, "0-35791394:0-8:0-2147483648"));  // too small
    CHECK(shows(std::numeric_limits<double>::quiet_NaN(), "00:00:00"));  // no number
}

// What stands in for missing names; a stream link's end
TEST(helpers) {
    TrackInfo info;
    info.internalURL = "soundcloud://dj-one/late-night_set";
    CHECK(info.getDisplayTitle() == "late night set" && info.getDisplayArtist() == "dj-one");  // from the address
    info.uploader = "U";
    CHECK(info.getDisplayArtist() == "U");  // uploader
    info.artist = "A";
    info.title = "T";
    CHECK(info.getDisplayTitle() == "T" && info.getDisplayArtist() == "A");  // its own

    const std::chrono::system_clock::time_point end{std::chrono::hours(1)};
    info.streamURLExpiry = end;
    CHECK(!info.isStreamURLValid(end - std::chrono::seconds(1)));  // no link
    info.streamURL = "l";
    CHECK(info.isStreamURLValid(end - std::chrono::seconds(1)) && !info.isStreamURLValid(end));  // until its end
    info.clearStreamURLIfExpired(end - std::chrono::seconds(1));
    CHECK(info.streamURL == "l");  // kept
    info.clearStreamURLIfExpired(end);
    CHECK(info.streamURL.empty());  // cleared
}
