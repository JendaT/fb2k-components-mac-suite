//
//  PlaybackWatcherTests.cpp
//  foo_jl_scrobble_mac
//
//  Tags. What becomes of playback is in fixtures/scenarios.txt.
//

#include "FakeWorld.h"

using namespace fake;

TEST(tags) {
    const WallTime now = fromUnixSeconds(scenarios::kStart + 0.75);
    const auto track = trackFrom({"Vela Norn", "Slow Tide", "Low Water", "Vela Norn & Co", "3/12", 200.9}, now);
    CHECK(track.has_value());
    CHECK_EQ(track->displayText(), "Vela Norn - Slow Tide");
    CHECK(track->album == "Low Water");
    CHECK(track->albumArtist == "Vela Norn & Co");
    CHECK_EQ(track->trackNumber, 3);
    CHECK_EQ(track->duration, 200);
    CHECK_EQ(track->timestamp, scenarios::kStart);
    CHECK(!track->submissionId.empty());

    // Missing ones are empty, not absent: the queue's file has both
    const auto bare = trackFrom({"Vela Norn", "Slow Tide", {}, "\xFF", {}, 30}, now);
    CHECK(bare.has_value());
    CHECK(bare->album == "");
    CHECK(bare->albumArtist == "");
    CHECK_EQ(bare->trackNumber, 0);

    CHECK(!trackFrom({{}, "Slow Tide", {}, {}, {}, 200}, now));
    CHECK(!trackFrom({"Vela Norn", "", {}, {}, {}, 200}, now));
    CHECK(!trackFrom({"Vela\xFF", "Slow Tide", {}, {}, {}, 200}, now));
    CHECK(!trackFrom({"Vela Norn", "Slow Tide", {}, {}, {}, 29.99}, now));
    CHECK(!trackFrom({"Vela Norn", "Slow Tide", {}, {}, {}, 86400.5}, now));
}

TEST(track_numbers) {
    const auto number = [](const char* tag) { return trackFrom({"a", "b", {}, {}, tag, 200}, fromUnixSeconds(scenarios::kStart))->trackNumber; };
    CHECK_EQ(number("7"), 7);
    CHECK_EQ(number(" 07 of 9"), 7);
    CHECK_EQ(number("+4"), 4);
    CHECK_EQ(number("-2"), -2);
    CHECK_EQ(number("A3"), 0);
    CHECK_EQ(number(""), 0);
}

// As the releases sent them; NSString read the tags
TEST(tags_that_are_not_plain_utf_8) {
    const auto shown = [](const char* artist, const char* title) {
        const auto track = trackFrom({artist, title, title, artist, {}, 200}, fromUnixSeconds(scenarios::kStart));
        if (track) CHECK(track->album == track->title && track->albumArtist == track->artist);
        return track ? track->displayText() : "none";
    };
    CHECK_EQ(shown("\xEF\xBB\xBFVela Norn", "Slow Tide"), "Vela Norn - Slow Tide");
    CHECK_EQ(shown("Vela Norn", "\xEF\xBB\xBF"), "none");
    CHECK_EQ(shown("Vela Norn", "\xEF\xBB\xBF\xEF\xBB\xBFTide"), "Vela Norn - \uFEFFTide");
    CHECK_EQ(shown("Vela Norn", "Slow \xA9"), "Vela Norn - Slow \uFFFD");
    CHECK_EQ(shown("Vela Norn", "\xA9 2001"), "Vela Norn - \uFFFD 2001");
    CHECK_EQ(shown("Vela Norn", "\u00A9 2001"), "Vela Norn - \u00A9 2001");
    CHECK_EQ(shown("Vela Norn", "Slow \xE9 x"), "none");
    CHECK_EQ(shown("Vela Norn", "\xA9 Slow \xE9"), "none");
    CHECK_EQ(shown("Vela Norn", "Slow \xE2"), "none");
}
