//
//  PlaylistPageCoreTests.cpp
//  foo_jl_shellvanced_mac
//
//  Unit tests for PlaylistPageCore (mosaic picks, duration/song labels,
//  drag-reorder planning, row filtering, playing-row lookup).
//

#include "../src/Core/PlaylistPageCore.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace playlistpage;
using V = std::vector<size_t>;

static void testMosaic() {
    g_context = "mosaicPicks";
    CHECK(mosaicPicks({"a", "a", "b", "", "c", "d", "e"}) == (V{0, 2, 4, 5}), "first four distinct");
    CHECK(mosaicPicks({"a", "a"}) == (V{0}), "single distinct");
    CHECK(mosaicPicks({}).empty(), "empty");
    CHECK(mosaicPicks({"", ""}).empty(), "all empty keys");
    CHECK(mosaicPicks({"a", "b", "c"}, 2) == (V{0, 1}), "maxTiles");
}

static void testDuration() {
    g_context = "formatTotalDuration";
    CHECK(formatTotalDuration(11520) == "3 h 12 min", "hours");
    CHECK(formatTotalDuration(1120) == "18 min 40 sec", "min sec");
    CHECK(formatTotalDuration(0) == "0 sec", "zero");
    CHECK(formatTotalDuration(-5) == "0 sec", "negative");
    CHECK(formatTotalDuration(59) == "59 sec", "seconds only");
    CHECK(formatTotalDuration(3600) == "1 h 0 min", "exact hour");
    CHECK(formatTotalDuration(3599.6) == "1 h 0 min", "rounds up to hour");
    CHECK(formatTotalDuration(60) == "1 min 0 sec", "exact minute");
}

static void testSongs() {
    g_context = "songsLabel";
    CHECK(songsLabel(1) == "1 song", "singular");
    CHECK(songsLabel(28) == "28 songs", "plural");
    CHECK(songsLabel(0) == "0 songs", "zero");
}

static void testMove() {
    g_context = "planMove";
    auto p = planMove(5, {1, 3}, 0);
    CHECK(p.order == (V{1, 3, 0, 2, 4}), "to top");
    CHECK(p.firstMoved == 0, "to top firstMoved");
    p = planMove(5, {0}, 5);
    CHECK(p.order == (V{1, 2, 3, 4, 0}), "to end");
    CHECK(p.firstMoved == 4, "to end firstMoved");
    p = planMove(5, {3, 1}, 3);
    CHECK(p.order == (V{0, 2, 1, 3, 4}), "unsorted selection");
    CHECK(p.firstMoved == 2, "unsorted firstMoved");
    CHECK(planMove(5, {2}, 2).order == (V{0, 1, 2, 3, 4}), "drop on self is identity");
    CHECK(planMove(5, {2}, 3).order == (V{0, 1, 2, 3, 4}), "drop after self is identity");
    p = planMove(5, {1, 1, 9}, 4);
    CHECK(p.order == (V{0, 2, 3, 1, 4}), "dedupe and drop out of range");
    p = planMove(5, {}, 9);
    CHECK(p.order == (V{0, 1, 2, 3, 4}), "empty selection identity");
    CHECK(p.firstMoved == 5, "empty selection firstMoved clamped");
}

static void testFilter() {
    g_context = "filterRows";
    std::vector<std::string> h{"pipeline pneumatix violent", "synthetic pneumatix"};
    CHECK(filterRows(h, "pneu syn") == (V{1}), "all words");
    CHECK(filterRows(h, "") == (V{0, 1}), "empty needle");
    CHECK(filterRows(h, "   ") == (V{0, 1}), "blank needle");
    CHECK(filterRows(h, "pneumatix") == (V{0, 1}), "shared word");
    CHECK(filterRows(h, "zzz").empty(), "no match");
}

static void testPlaying() {
    g_context = "playingRow";
    CHECK(playingRow({7, 9, 9}, 9, true) == 1, "first match");
    CHECK(playingRow({7, 9}, 9, false) == -1, "source mismatch");
    CHECK(playingRow({7, 9}, 5, true) == -1, "not found");
}

int main() {
    testMosaic();
    testDuration();
    testSongs();
    testMove();
    testFilter();
    testPlaying();
    TEST_MAIN_END();
}
