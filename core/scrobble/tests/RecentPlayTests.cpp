//
//  RecentPlayTests.cpp
//  foo_jl_scrobble_mac
//
//  Parsing of recent tracks and their relative time
//

#include "scrobble/RecentPlay.h"

#include "common/tests/Check.h"

using namespace jl;
using namespace jl::scrobble;

static std::optional<RecentPlay> parsed(std::string_view text) {
    Result<Json> r = parseJson(text);
    CHECK(static_cast<bool>(r));
    return r ? recentPlayFrom(r.value()) : std::nullopt;
}

// user.getRecentTracks shape
TEST(artist_object) {
    const auto t = parsed(R"({"name":"Karma Police","artist":{"#text":"Radiohead","mbid":"x"},"album":{"#text":"OK Computer"},
        "url":"https://www.last.fm/music/Radiohead/_/Karma+Police","date":{"uts":"1751000000","#text":"whenever"}})");
    CHECK(t.has_value());
    if (!t) return;
    CHECK_EQ(t->name, "Karma Police");
    CHECK_EQ(t->artist, "Radiohead");
    CHECK_EQ(t->albumName.value_or("none"), "OK Computer");
    CHECK_EQ(t->pageUrl, "https://www.last.fm/music/Radiohead/_/Karma+Police");
    CHECK(!t->isNowPlaying);
    CHECK(t->playedAt == WallTime(std::chrono::seconds(1751000000)));
}

TEST(artist_string) {
    const auto t = parsed(R"({"name":"Song","artist":"Some Artist"})");
    CHECK(t.has_value());
    if (!t) return;
    CHECK_EQ(t->artist, "Some Artist");
    CHECK(!t->albumName);
    CHECK(!t->playedAt);
}

TEST(now_playing_wins_over_date) {
    const auto t = parsed(R"({"name":"Live One","artist":{"#text":"Band"},"@attr":{"nowplaying":"true"},"date":{"uts":"1751000000"}})");
    CHECK(t && t->isNowPlaying);
    CHECK(t && !t->playedAt);
}

TEST(refused) {
    CHECK(!parsed("{}"));
    CHECK(!parsed(R"({"name":""})"));
    CHECK(!parsed(R"({"name":123})"));
    const auto t = parsed(R"({"name":"X","artist":42})");
    CHECK_EQ(t ? t->artist : "none", "");
}

TEST(relative_time) {
    using std::chrono::seconds;
    const WallTime now{seconds(2000000000)};
    RecentPlay t;
    const auto ago = [&](std::int64_t s) { t.playedAt = now - seconds(s); return relativeTimeText(t, now); };
    CHECK_EQ(ago(-3600), "now");
    CHECK_EQ(ago(30), "now");
    CHECK_EQ(ago(60), "1m ago");
    CHECK_EQ(ago(3599), "59m ago");
    CHECK_EQ(ago(3600), "1h ago");
    CHECK_EQ(ago(86399), "23h ago");
    CHECK_EQ(ago(86400), "1d ago");
    CHECK_EQ(ago(86400 * 10), "10d ago");
    t.isNowPlaying = true;
    CHECK_EQ(relativeTimeText(t, now), "Now Playing");
    t.isNowPlaying = false;
    t.playedAt.reset();
    CHECK_EQ(relativeTimeText(t, now), "Now Playing");
}

// A time too large for the clock counts as the future
TEST(absurd_time) {
    const auto t = parsed(R"({"name":"X","date":{"uts":"1e400"}})");
    CHECK(t && t->playedAt);
    if (t) CHECK_EQ(relativeTimeText(*t, WallTime{std::chrono::seconds(2000000000)}), "now");
}

TEST(now_playing_line) {
    Track track = makeTrack("Vela Norn", "Glass Tide", 222, WallTime{});
    track.album = "Low Water";
    const RecentPlay t = nowPlayingLine(track);
    CHECK_EQ(t.name, "Glass Tide");
    CHECK_EQ(t.artist, "Vela Norn");
    CHECK_EQ(t.albumName.value_or("none"), "Low Water");
    CHECK(t.isNowPlaying);
    CHECK(!t.playedAt);
    CHECK_EQ(t.imageUrl, "");
}
