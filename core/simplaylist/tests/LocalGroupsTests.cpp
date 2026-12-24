//
//  LocalGroupsTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/LocalGroups.h: the script's fields split, missing ones empty; album and artist keys (no album, no artist:
//  no group); groups by hit count, ties by first appearance, each with its first hit; empty keys join none; the total
//  exact only when the window held every hit; the limit.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/LocalGroups.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace jl::simplaylist;

using namespace LocalGroups;

namespace {

std::string keysOf(const Result &result) {
    std::string out;
    for (const Group &group : result.groups) {
        if (!out.empty()) out += ' ';
        out += group.key + ":" + std::to_string(group.hits) + "@" + std::to_string(group.first);
    }
    return out;
}

void testSplit() {
    g_context = "split";
    const Fields all = split("John Coltrane\x1fGiant Steps\x1fJohn Coltrane\x1f" "1960");
    CHECK(all.albumArtist == "John Coltrane" && all.album == "Giant Steps" && all.artist == "John Coltrane" &&
              all.year == "1960",
          "four fields");
    const Fields missing = split("\x1f\x1fJohn Coltrane\x1f");
    CHECK(missing.albumArtist.empty() && missing.album.empty() && missing.artist == "John Coltrane" && missing.year.empty(),
          "missing fields empty");
    const Fields shortText = split("Various Artists\x1fJazz");
    CHECK(shortText.album == "Jazz" && shortText.artist.empty() && shortText.year.empty(), "fields the text doesn't reach");
    const Fields none = split("");
    CHECK(none.albumArtist.empty() && none.album.empty() && none.artist.empty(), "an empty text");
    CHECK(std::string(kScript).find("$char(31)") != std::string::npos, "the script splits by $char(31)");
}

void testKeys() {
    g_context = "keys";
    CHECK(albumKey(split("Miles Davis\x1fKind of Blue\x1fMiles Davis\x1f" "1959")) == "Miles Davis|Kind of Blue",
          "album artist and album");
    CHECK(albumKey(split("Miles Davis\x1f\x1fMiles Davis\x1f")).empty(), "no album: no album key");
    CHECK(albumKey(split("\x1fUntitled\x1f\x1f")) == "|Untitled", "an album with no album artist still groups");
    CHECK(artistKey(split("Various Artists\x1fJazz Hits\x1f" "Chet Baker\x1f")) == "Chet Baker",
          "the artist, not the album artist");
    CHECK(artistKey(split("Various Artists\x1fJazz Hits\x1f\x1f")).empty(), "no artist: no artist key");
}

void testGroup() {
    g_context = "group";
    const std::vector<std::string> keys = {"b", "a", "", "a", "c", "b", "d", "a"};
    const Result all = group(keys, keys.size(), 10);
    CHECK(keysOf(all) == "a:3@1 b:2@0 c:1@4 d:1@6", "by hits, then first appearance, each with its first hit");
    CHECK(all.total && *all.total == 4, "four groups, exact: the window held every hit");
    const Result limited = group(keys, keys.size(), 2);
    CHECK(keysOf(limited) == "a:3@1 b:2@0", "the limit");
    CHECK(limited.total && *limited.total == 4, "the total counts past the limit");
    const Result window = group(keys, 5000, 10);
    CHECK(!window.total, "a window short of the hits: the total unknown");
    CHECK(keysOf(window) == keysOf(all), "the same groups");
    const Result ties = group({"x", "y", "z", "y", "x"}, 5, 10);
    CHECK(keysOf(ties) == "x:2@0 y:2@1 z:1@2", "ties by first appearance");
    const Result empty = group({"", ""}, 2, 10);
    CHECK(empty.groups.empty() && empty.total && *empty.total == 0, "empty keys join no group");
    const Result none = group({}, 0, 10);
    CHECK(none.groups.empty() && none.total && *none.total == 0, "no hits");
    const Result zero = group({"a"}, 1, 0);
    CHECK(zero.groups.empty() && zero.total && *zero.total == 1, "limit 0: the count alone");
    CHECK_EQ(kWindow, 2000, "the design's window");
    CHECK_EQ(kAbortStride, 256, "the abort stride");
}

}  // namespace

int main() {
    testSplit();
    testKeys();
    testGroup();
    TEST_MAIN_END();
}
