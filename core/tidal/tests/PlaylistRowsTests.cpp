//
//  PlaylistRowsTests.cpp
//

#include "common/tests/Check.h"
#include "tidal/PlaylistRows.h"

using namespace jl;
using namespace jl::tidal;

static PlaylistRow file(const std::string &path, const std::string &trackId = "", const std::string &isrc = "") {
    return {.path = path, .trackIdTag = trackId, .isrcTag = isrc, .hasInfo = true};
}
static PlaylistRow onTidal(const std::string &id) { return {.path = "tidal://track/" + id}; }

using Kept = std::vector<std::optional<std::size_t>>;
static const std::vector<std::string> kBoth = {"tidal://track/1", "tidal://track/2"};

TEST(whichTrackARowIs) {
    CHECK_EQ(trackIdOf(onTidal("7")).value_or(""), "7");
    CHECK_EQ(trackIdOf(file("/a.flac", " 8 ")).value_or(""), "8");
    CHECK(!trackIdOf(file("/a.flac", "eight")));
    CHECK(!trackIdOf(file("/a.flac")));
    CHECK(!trackIdOf(file("tidal://album/3", "8")));
    CHECK_EQ(fileIsrc(file("/a.flac", "", "qz-ab1-24-00001")).value_or(""), "QZAB12400001");
    CHECK(!fileIsrc(file("/a.flac")));
    CHECK(!fileIsrc(file("tidal://track/7", "", "QZAB12400001")));
}

TEST(whatAPullCompares) {
    LocalPlaylist playlist;
    playlist.otherRowCount = 9;
    readTracks(playlist, {onTidal("1"), onTidal("1"), file("/a.flac", "2"), file("/b.flac", "", "QZAB12400001"), file("/c.flac")});
    CHECK((playlist.trackIds == TextSet{"1", "2"}));
    CHECK_EQ(playlist.otherRowCount, 2);
    CHECK((playlist.otherRowIsrcs == std::vector<std::string>{"QZAB12400001"}));
    readTracks(playlist, {});
    CHECK(playlist.trackIds && playlist.trackIds->empty() && playlist.otherRowCount == 0 && playlist.otherRowIsrcs.empty());
}

TEST(whichRowsStay) {
    CHECK((rowsToKeep({}, kBoth, kBoth, {}) == Kept{std::nullopt, std::nullopt}));
    // A file by its tag, one by its ISRC; a TIDAL entry gives way to the new one.
    CHECK((rowsToKeep({file("/x.flac"), file("/two.flac", "2"), onTidal("1")}, kBoth, kBoth, {}) == Kept{std::nullopt, 1}));
    CHECK((rowsToKeep({file("/one.flac", "", "qzab12400001")}, kBoth, kBoth, {{"QZAB12400001", "1"}}) == Kept{0, std::nullopt}));
    CHECK((rowsToKeep({file("/a.flac", "1"), file("/b.flac", "1")}, kBoth, kBoth, {}) == Kept{0, std::nullopt}));
}

TEST(whenNoRowMayGo) {
    const std::vector<std::string> first = {kBoth[0]};
    CHECK(!rowsToKeep({}, {}, kBoth, {}));
    CHECK(!rowsToKeep({onTidal("2")}, first, kBoth, {}));
    CHECK(!rowsToKeep({file("/two.flac", "2")}, first, kBoth, {}));
    CHECK(!rowsToKeep({file("/two.flac", "", "QZAB12400002")}, first, kBoth, {{"QZAB12400002", "2"}}));
    // What isn't there yet may be missing, and so may what TIDAL no longer has.
    CHECK((rowsToKeep({onTidal("1")}, first, kBoth, {}) == Kept{std::nullopt}));
    CHECK((rowsToKeep({onTidal("1"), onTidal("9")}, first, kBoth, {}) == Kept{std::nullopt}));
}

TEST(whatAPushSends) {
    PlaylistRow unread{.path = "/unread.flac"};
    PushedRows rows = readForPush({onTidal("1"), file("/a.flac", "2", "QZAB12400009"), file("/b.flac", "", "QZAB12400002"), unread,
                                   file("/c.flac"), file("/d.flac", "", "QZAB12400001"), file("/e.flac", "", "QZAB12400002")});
    CHECK((rows.trackIds == std::vector<std::string>{"1", "2", "", "", "", "", ""}));
    CHECK_EQ(rows.lookups.size(), 2u);
    // In the playlist's order.
    CHECK((rows.lookups[0] == std::pair<std::string, std::vector<std::size_t>>{"QZAB12400002", {2, 6}}));
    CHECK((rows.lookups[1] == std::pair<std::string, std::vector<std::size_t>>{"QZAB12400001", {5}}));
    rows.trackIds[6] = "7";
    CHECK((rows.found() == std::vector<std::string>{"1", "2", "7"}));

    // Damaged tags are never sent.
    CHECK(readForPush({file("/a.flac", "", "\xff\xfe")}).lookups.empty());
    CHECK_EQ(readForPush({file("/a.flac", "", "\xEF\xBB\xBFQZAB12400001")}).lookups.at(0).first, "QZAB12400001");
}
