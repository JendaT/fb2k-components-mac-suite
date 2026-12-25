//
//  PlaylistDeltaTimeTests.mm
//  foo_simplaylist_mac
//
//  How long an edit of thousands of scattered ranges takes to plan. What it plans is
//  core/simplaylist/tests/PlaylistDeltaTests.cpp's.
//

// By itself, after the other suites (run_tests.sh): the walk over 50k runs is held to 20 ms and 100 ms.
// TEST_RUN: alone

#include "simplaylist/PlaylistDelta.h"
#include "../src/Core/CoreNames.h"
#include "TestHarness.h"

#include <chrono>
#include <optional>
#include <vector>

using namespace simplaylist;

int main() {
    g_context = "E1: an edit of many scattered ranges";
    const size_t fiftyK = 50000;
    std::vector<IndexRange> everyOther;
    for (size_t i = 0; i < fiftyK; i += 2) everyOther.push_back({i, i + 1});
    const PlaylistRef list = *PlaylistRef::parse("00000000-0000-0000-0000-000000000001");
    PlaylistChangeAccumulator accumulator;
    accumulator.noteModified(list, everyOther, fiftyK);
    const PlaylistDelta modify = accumulator.take();
    accumulator.noteRemoved(list, everyOther, fiftyK, fiftyK / 2);
    const PlaylistDelta remove = accumulator.take();

    const auto started = std::chrono::steady_clock::now();
    const std::optional<TrackPatch> modifyPatch = trackPatchFor({&modify}, fiftyK);
    const std::optional<TrackPatch> removePatch = trackPatchFor({&remove}, fiftyK);
    const auto took = std::chrono::steady_clock::now() - started;
    CHECK(modifyPatch.has_value() && removePatch.has_value(), "a patch for each");
    if (modifyPatch && removePatch) {
        const auto checkStarted = std::chrono::steady_clock::now();
        const auto modifyChecks = patchCheckPlaces(*modifyPatch);
        const auto removeChecks = patchCheckPlaces(*removePatch);
        const auto checkTook = std::chrono::steady_clock::now() - checkStarted;
        CHECK(!modifyChecks.empty() && !removeChecks.empty(), "some places for each");
        CHECK(checkTook < std::chrono::milliseconds(20), "the places found in one walk");
    }
    // One walk over the runs an edit, not a split and a vector insert a range: that took a third of a second for each of
    // these at -O2, on main in a flush. This is a few milliseconds under the sanitizers.
    CHECK(took < std::chrono::milliseconds(100), "the runs walked once an edit, not once a range");
    TEST_MAIN_END();
}
