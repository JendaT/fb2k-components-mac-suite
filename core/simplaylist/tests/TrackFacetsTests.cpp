//
//  TrackFacetsTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/TrackFacets.h (S48): the rows a year, a genre and a BPM range find, sets of genres that tracks share, a
//  replaced row, and an abort.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/TrackFacets.h"
#include "TestHarness.h"

using namespace jl::simplaylist;

namespace {

using Rows = std::vector<uint32_t>;

Rows year(const TrackFacets &table, uint16_t value) {
    Rows out;
    CHECK(table.year(value, out, nullptr), "ran to the end");
    return out;
}

Rows genre(const TrackFacets &table, const char *key) {
    Rows out;
    CHECK(table.genre(key, out, nullptr), "ran to the end");
    return out;
}

Rows bpm(const TrackFacets &table, const char *typed) {
    Rows out;
    CHECK(table.bpm(TagValues::bpmRange(typed), out, nullptr), "ran to the end");
    return out;
}

TrackFacets sample() {
    TrackFacets table;
    table.reserve(6);
    table.add(2001, 128, {"house"});
    table.add(2001, 129, {"techno", "house"});
    table.add(1999, 0, {});
    table.add(0, 128, {"house", "techno"});
    table.add(2001, 90, {"deep house", "house", "house"});
    table.add(0, 0, {""});
    return table;
}

void testSearches() {
    g_context = "searches";
    const TrackFacets table = sample();
    CHECK_EQ(table.size(), 6, "a row a track");
    CHECK(year(table, 2001) == Rows({0, 1, 4}), "a year");
    CHECK(year(table, 2002).empty(), "a year no track has");
    CHECK(year(table, 0).empty(), "no year finds nothing");
    CHECK(bpm(table, "128") == Rows({0, 3}), "a BPM");
    CHECK(bpm(table, "90-128") == Rows({0, 3, 4}), "a range");
    CHECK(bpm(table, "x").empty(), "an empty range");
    CHECK(genre(table, "house") == Rows({0, 1, 3, 4}), "a genre in several sets");
    CHECK(genre(table, "techno") == Rows({1, 3}), "a set in either order");
    CHECK(genre(table, "deep house") == Rows({4}), "a genre with another's name in it");
    CHECK(genre(table, "jazz").empty(), "a genre no track has");
    CHECK(genre(table, "").empty(), "no genre finds nothing");
    CHECK_EQ(table.bpm(1), 129, "a row's BPM");
    CHECK_EQ(table.bpm(6), 0, "past the end");
}

void testReplace() {
    g_context = "replace";
    TrackFacets table = sample();
    table.replace(0, 1987, 100, {"jazz"});
    table.replace(3, 0, 0, {});
    table.replace(6, 2001, 128, {"house"});
    CHECK_EQ(table.size(), 6, "past the end adds nothing");
    CHECK(year(table, 1987) == Rows({0}), "the new year");
    CHECK(year(table, 2001) == Rows({1, 4}), "not the old one");
    CHECK(genre(table, "jazz") == Rows({0}), "the new genre");
    CHECK(genre(table, "house") == Rows({1, 4}), "nor the old, nor the removed");
    CHECK(bpm(table, "128").empty(), "nor the old BPM");
}

void testAbort() {
    g_context = "abort";
    TrackFacets table;
    for (size_t i = 0; i < 3 * TrackFacets::kAbortStride; i++) table.add(2001, 128, {"house"});
    int asked = 0;
    const auto second = [&asked] { return ++asked == 2; };
    Rows out;
    CHECK(!table.year(2001, out, second), "a year");
    CHECK_EQ(out.size(), TrackFacets::kAbortStride, "asked every stride");
    asked = 0;
    CHECK(!table.genre("house", out, second), "a genre");
    asked = 0;
    CHECK(!table.bpm(TagValues::bpmRange("128"), out, second), "a BPM");
    out.clear();
    asked = 10;
    CHECK(table.year(2001, out, second), "never told to stop");
    CHECK_EQ(out.size(), table.size(), "every row");
}

}  // namespace

int main() {
    testSearches();
    testReplace();
    testAbort();
    TEST_MAIN_END();
}
