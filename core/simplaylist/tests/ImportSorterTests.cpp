//
//  ImportSorterTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for ImportSorter (ordering of dropped / imported tracks).
//  Pure C++, compiled standalone; run as a gating phase by Scripts/build.sh.
//

#include "simplaylist/ImportSorter.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace jl::simplaylist;

using jl::simplaylist::ImportSortKey;
using jl::simplaylist::folderNaturalLess;
using jl::simplaylist::planImportOrder;

static ImportSortKey key(const char *albumArtist, const char *album, int disc,
                         int track, const char *path = "") {
    ImportSortKey k;
    k.albumArtist = albumArtist;
    k.album = album;
    k.disc = disc;
    k.track = track;
    k.path = path;
    return k;
}

static ImportSortKey keyIn(const char *folder, const char *albumArtist, const char *album, int disc, int track,
                           const char *path = "") {
    ImportSortKey k = key(albumArtist, album, disc, track, path);
    k.folder = folder;
    return k;
}

// The folders in planned order, one entry per run of tracks from the same folder.
static std::vector<std::string> folderRuns(const std::vector<ImportSortKey> &keys) {
    std::vector<std::string> runs;
    for (size_t i : planImportOrder(keys)) {
        if (runs.empty() || runs.back() != keys[i].folder) runs.push_back(keys[i].folder);
    }
    return runs;
}

// Returns the track numbers in planned order, so expectations read like the
// playlist the user ends up looking at.
static std::vector<int> orderedTracks(const std::vector<ImportSortKey> &keys) {
    std::vector<int> out;
    for (size_t i : planImportOrder(keys)) out.push_back(keys[i].track);
    return out;
}

static std::string describe(const std::vector<int> &v) {
    std::string s = "[";
    for (size_t i = 0; i < v.size(); i++) {
        if (i) s += ",";
        s += std::to_string(v[i]);
    }
    return s + "]";
}

static void checkOrderImpl(const std::vector<ImportSortKey> &keys,
                           const std::vector<int> &want, const char *what,
                           const char *file, int line) {
    g_checks++;
    std::vector<int> got = orderedTracks(keys);
    if (got != want) {
        FAIL_AT(file, line, "%s: got %s, expected %s", what, describe(got).c_str(),
                describe(want).c_str());
    }
}
#define checkOrder(...) checkOrderImpl(__VA_ARGS__, __FILE__, __LINE__)

int main() {
    // A normal album keeps working: one album artist, ordered by track.
    checkOrder({key("Mindex", "Lost Empire", 1, 3),
                key("Mindex", "Lost Empire", 1, 1),
                key("Mindex", "Lost Empire", 1, 2)},
               {1, 2, 3}, "single-artist album sorts by track");

    // Multi-disc: disc precedes track, so discs do not interleave.
    checkOrder({key("A", "Las Cartas", 2, 1), key("A", "Las Cartas", 1, 2),
                key("A", "Las Cartas", 2, 2), key("A", "Las Cartas", 1, 1)},
               {1, 2, 1, 2}, "multi-disc album orders disc before track");

    // The reported bug: a compilation whose tracks each report their own artist
    // as the album artist must stay in running order, not alphabetical by artist.
    checkOrder({key("Gabriel Moraes", "Best Of 2025", 1, 7),
                key("Kase Kochen", "Best Of 2025", 1, 3),
                key("Sammy Legs", "Best Of 2025", 1, 1),
                key("Tom Baker", "Best Of 2025", 1, 2),
                key("Kase Kochen", "Best Of 2025", 1, 5)},
               {1, 2, 3, 5, 7}, "compilation sorts by track, not by artist");

    // A compilation stays contiguous when dropped alongside a normal album.
    {
        std::vector<ImportSortKey> keys = {
            key("Zed", "Solo Record", 1, 1), key("Bee", "VA Comp", 1, 2),
            key("Ann", "VA Comp", 1, 1), key("Zed", "Solo Record", 1, 2)};
        std::vector<size_t> order = planImportOrder(keys);
        std::vector<std::string> albums;
        for (size_t i : order) albums.push_back(keys[i].album);
        CHECK(albums[0] == albums[1] && albums[2] == albums[3],
              "each album stays contiguous");
        CHECK(albums[0] == "VA Comp", "compilation sorts ahead of named artist");
    }

    // Album artists that merely differ in case/spacing are still distinct
    // values, so such an album is treated as a compilation; verify it at least
    // stays contiguous and in track order rather than scattering.
    checkOrder({key("The Band", "Split", 1, 2), key("the band", "Split", 1, 1)},
               {1, 2}, "inconsistent album-artist spelling keeps track order");

    // Tracks with no album are never grouped as a compilation: they keep the
    // artist-first ordering so unrelated singles do not get shuffled together.
    checkOrder({key("Bravo", "", 1, 1), key("Alpha", "", 1, 2)}, {2, 1},
               "album-less tracks still sort by artist");

    // Missing disc/track numbers (parsed as 0) sort first, stably.
    checkOrder({key("A", "Album", 0, 0, "b.flac"), key("A", "Album", 1, 1),
                key("A", "Album", 0, 0, "a.flac")},
               {0, 0, 1}, "missing numbers sort first");

    // Equal keys preserve input order (stable).
    {
        std::vector<ImportSortKey> keys = {key("A", "Album", 1, 1, "second"),
                                           key("A", "Album", 1, 1, "second")};
        std::vector<size_t> order = planImportOrder(keys);
        CHECK(order[0] == 0 && order[1] == 1, "equal keys keep input order");
    }

    // Empty input is not a crash.
    {
        std::vector<ImportSortKey> keys;
        CHECK(planImportOrder(keys).empty(), "empty input yields empty order");
    }

    // The reported bug: many folders dropped at once. A folder holding a selection from several albums shares album
    // artists and albums with the other folders; its tracks must stay in their own folder, and no folder may be split.
    {
        std::vector<ImportSortKey> keys = {
            keyIn("/m/Genre/Artist A - Album One", "Artist A", "Album One", 1, 2),
            keyIn("/m/Genre/[Selection]", "Artist A", "Album One", 1, 5),
            keyIn("/m/Genre/Artist B - Album Two", "Artist B", "Album Two", 1, 1),
            keyIn("/m/Genre/[Selection]", "Artist B", "Album Two", 1, 3),
            keyIn("/m/Genre/Artist A - Album One", "Artist A", "Album One", 1, 1),
            keyIn("/m/Genre/Artist B - Album Two", "Artist B", "Album Two", 1, 2),
        };
        const std::vector<std::string> runs = folderRuns(keys);
        CHECK(runs.size() == 3, "three folders give three runs: no folder is split or mixed into another");
        // As in Finder, a name starting with '[' sorts before letters.
        CHECK(runs.size() == 3 && runs[0] == "/m/Genre/[Selection]" && runs[1] == "/m/Genre/Artist A - Album One" &&
                  runs[2] == "/m/Genre/Artist B - Album Two",
              "folders follow each other in path order");
        checkOrder(keys, {5, 3, 1, 2, 1, 2}, "inside each folder: album artist, album, track");
    }

    // Inside one folder, track numbers fix file names that aren't in running order.
    checkOrder({keyIn("/m/Album", "A", "Album", 1, 3, "/m/Album/a.flac"),
                keyIn("/m/Album", "A", "Album", 1, 1, "/m/Album/c.flac"),
                keyIn("/m/Album", "A", "Album", 1, 2, "/m/Album/b.flac")},
               {1, 2, 3}, "a folder's tracks sort by track number, not file name");

    // Subfolders are folders of their own, in natural order: CD2 before CD10.
    {
        std::vector<ImportSortKey> keys = {keyIn("/m/Box/CD10", "A", "Box", 10, 1), keyIn("/m/Box/CD2", "A", "Box", 2, 1),
                                           keyIn("/m/Box/CD1", "A", "Box", 1, 1)};
        const std::vector<std::string> runs = folderRuns(keys);
        CHECK(runs.size() == 3 && runs[0] == "/m/Box/CD1" && runs[1] == "/m/Box/CD2" && runs[2] == "/m/Box/CD10",
              "subfolders in natural order");
    }

    // A compilation is judged per folder: the same album title with one artist elsewhere stays a normal album there.
    checkOrder({keyIn("/m/VA", "Bee", "Comp", 1, 2), keyIn("/m/VA", "Ann", "Comp", 1, 1),
                keyIn("/m/Solo", "Zed", "Comp", 1, 4)},
               {4, 1, 2}, "compilation rule inside its folder, folders in path order");

    // folderNaturalLess: numbers by value, letters without case, a strict order.
    CHECK(folderNaturalLess("Disc 2", "Disc 10"), "2 before 10");
    CHECK(!folderNaturalLess("Disc 10", "Disc 2"), "10 not before 2");
    CHECK(folderNaturalLess("abc", "ABD"), "case is ignored");
    CHECK(folderNaturalLess("a", "a1"), "a prefix first");
    CHECK(folderNaturalLess("x 2", "x 02") != folderNaturalLess("x 02", "x 2"), "leading zeros: a fixed order");
    CHECK(folderNaturalLess("ABC", "abc") != folderNaturalLess("abc", "ABC"), "case variants: a fixed order");
    CHECK(!folderNaturalLess("same", "same"), "irreflexive");
    CHECK(folderNaturalLess("9", "9a") && folderNaturalLess("9a", "10"), "digit runs by value, then the rest");
    CHECK(folderNaturalLess("/m/[Sel]", "/m/A - x"), "'[' sorts before letters, as in Finder");

    TEST_MAIN_END();
}
