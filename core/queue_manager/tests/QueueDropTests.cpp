#include "queue_manager/QueueDrop.h"
#include "queue_manager/QueuePersistence.h"
#include "common/tests/Check.h"
#include <chrono>

using namespace jl;
using namespace jl::queue_manager;

namespace {
using Rows = std::vector<std::size_t>;
using Links = std::vector<std::string>;
Rows rows(std::vector<std::string> texts) { return draggedRows(texts); }
}

// The names are in the drags of other components and of older versions.
TEST(formatNames) {
    CHECK_EQ(kOwnRowsFormat, "com.foobar2000.queue-manager.queue-item");
    CHECK_EQ(kPlaylistRowsFormat, "com.foobar2000.simplaylist.rows");
}

TEST(theFirstKindOfferedCounts) {
    CHECK_EQ(dropKind({}), DropKind::None);
    CHECK_EQ(dropKind({.ownRows = true, .playlistRows = true, .files = true, .text = true}), DropKind::OwnRows);
    CHECK_EQ(dropKind({.playlistRows = true, .tracks = true, .files = true, .text = true}), DropKind::PlaylistRows);
    CHECK_EQ(dropKind({.tracks = true, .files = true, .text = true}), DropKind::Tracks);   // a result from the Browser
    CHECK_EQ(dropKind({.files = true, .text = true}), DropKind::Files);
    CHECK_EQ(dropKind({.text = true}), DropKind::Text);
}

TEST(hover) {
    CHECK_EQ(hoverEffect(DropKind::None, "tidal://track/1"), DropEffect::None);
    CHECK_EQ(hoverEffect(DropKind::OwnRows, ""), DropEffect::Move);
    CHECK_EQ(hoverEffect(DropKind::PlaylistRows, ""), DropEffect::Copy);
    CHECK_EQ(hoverEffect(DropKind::Tracks, ""), DropEffect::Copy);
    CHECK_EQ(hoverEffect(DropKind::Files, ""), DropEffect::Copy);   // although the drop is refused then
    CHECK_EQ(hoverEffect(DropKind::Text, "tidal://track/1"), DropEffect::Copy);
    CHECK_EQ(hoverEffect(DropKind::Text, "see tidal://track/1"), DropEffect::Copy);   // the same: no line begins with it
    CHECK_EQ(hoverEffect(DropKind::Text, "TIDAL://track/1"), DropEffect::None);
    CHECK_EQ(hoverEffect(DropKind::Text, "tidal://album/1"), DropEffect::None);
    CHECK_EQ(hoverEffect(DropKind::Text, ""), DropEffect::None);
}

TEST(ownRows) {
    CHECK_EQ(draggedRowText(0), "0");
    CHECK_EQ(draggedRowText(12345), "12345");
    CHECK(rows({"7", "2", "11", "2"}) == Rows({2, 7, 11}));
    CHECK(rows({"-1", "3"}) == Rows({3}));
    CHECK(rows({"abc"}) == Rows({0}));                             // no number is 0
    CHECK(rows({}).empty());
    CHECK_EQ(rowToInsertBefore(-1), 0);
    CHECK_EQ(rowToInsertBefore(0), 0);
    CHECK_EQ(rowToInsertBefore(9), 9);
}

TEST(sourceOfPlaylistRows) {
    const PlaylistRows named{.playlist = 3, .rows = {0}}, unnamed{.playlist = {}, .rows = {0}};
    CHECK(named.source(4, 0) == 3);
    CHECK(!named.source(3, 0));                                    // deleted during the drag: the active one is no substitute
    CHECK(named.source(4, kNoPlaylist) == 3);
    CHECK(unnamed.source(4, 2) == 2);
    CHECK(!unnamed.source(4, kNoPlaylist));
    CHECK(!PlaylistRows{.playlist = UINT64_MAX}.source(4, 1));
}

TEST(playlistRowsThatExist) {
    const PlaylistRows r{.playlist = 0, .rows = {9, 2, 10, 0}};
    CHECK(r.below(10) == Rows({9, 2, 0}));
    CHECK(r.below(0).empty());
    CHECK(r.below(11) == Rows({9, 2, 10, 0}));
    CHECK((PlaylistRows{.rows = {static_cast<std::uint64_t>(-1), 2}}.below(10)) == Rows({2}));
    CHECK((PlaylistRows{.rows = {3, 3}}.below(10)) == Rows({3, 3}));
}

TEST(links) {
    CHECK(trackLinks("tidal://track/1") == Links({"tidal://track/1"}));
    CHECK(trackLinks("tidal://track/1\ntidal://track/2\n") == Links({"tidal://track/1", "tidal://track/2"}));
    CHECK(trackLinks(" \ttidal://track/1 \r\n\r\n\xC2\xA0tidal://track/2\xC2\xA0") == Links({"tidal://track/1", "tidal://track/2"}));
    CHECK(trackLinks("tidal://track/1\rtidal://track/2") == Links({"tidal://track/1\rtidal://track/2"}));   // only a line feed ends a line
    CHECK(trackLinks("tidal://track/1\ntidal://track/1") == Links({"tidal://track/1", "tidal://track/1"}));
    CHECK(trackLinks("tidal://track/") == Links({"tidal://track/"}));
    CHECK(trackLinks("see tidal://track/1").empty());
    CHECK(trackLinks("TIDAL://track/1\ntidal://album/2\nhttps://tidal.com/track/3").empty());
    CHECK(trackLinks("").empty());
    CHECK(trackLinks("\n\n").empty());
}

// Dragging 200 rows out of TIDAL's browser arrives as 40,000 lines. They take milliseconds. Looking through the whole text
// for every line takes minutes once one character isn't ASCII, so the limit is far from both.
TEST(manyLinks) {
    for (const std::string first : {"", "\xC4\x8D\n", "\n\xCC\x81\n"}) {
        std::string text = first;
        Links expected;
        for (int i = 0; i < 40000; ++i) {
            expected.push_back("tidal://track/" + std::to_string(100000000 + i));
            text += expected.back() + '\n';
        }
        const auto began = std::chrono::steady_clock::now();
        const Links found = trackLinks(text);
        CHECK(std::chrono::steady_clock::now() - began < std::chrono::seconds(10));
        CHECK(found == expected);
    }
}

TEST(aMarkedLineFeedEndsNoLine) {
    CHECK(trackLinks("tidal://track/1\n\xCC\x81\ntidal://track/2") == Links({"tidal://track/1\n\xCC\x81", "tidal://track/2"}));
    CHECK(trackLinks("a\n\xCC\x81tidal://track/1").empty());
    CHECK(trackLinks("tidal://track/1\n\n\xCC\x81") == Links({"tidal://track/1"}));
}
