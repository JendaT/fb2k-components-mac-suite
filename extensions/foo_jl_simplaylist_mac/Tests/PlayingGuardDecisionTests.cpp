//
//  PlayingGuardDecisionTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for PlayingGuardDecision (whether the playing-playlist guard
//  points continuation back, and where). Pure C++, compiled standalone; run by
//  Scripts/build.sh.
//

#include "../src/Core/PlayingGuardDecision.h"
#include "TestHarness.h"

#include <cstdint>
#include <cstdio>

using simplaylist::playingGuardTarget;
using simplaylist::PlayingGuardInput;

namespace {

// What the host reports as "none" for a playlist number.
constexpr size_t kNone = SIZE_MAX;
// The row expects no target.
constexpr long kNoTarget = -1;

struct Row {
    PlayingGuardInput input;
    long expected;  // the target playlist, or kNoTarget
    const char *what;
};

const Row kRows[] = {
    // {hasLocation, itemPlaylist, playingPlaylist, playlistCount}
    {{false, kNone, 2, 5},    kNoTarget, "nothing playing from a playlist"},
    {{false, 1, 2, 5},        kNoTarget, "no location: the other values aren't read as one"},
    {{false, kNone, kNone, 0}, kNoTarget, "no location, no playlists"},

    {{true, 2, 2, 5},         kNoTarget, "continuation already goes where the track plays from"},
    {{true, 0, 0, 1},         kNoTarget, "the only playlist, playing from it"},

    {{true, 0, 3, 5},         0,         "redirected: back to where the track plays from"},
    {{true, 4, 1, 5},         4,         "the last playlist is in range"},
    {{true, 2, kNone, 5},     2,         "no playing playlist at all is a redirect too"},
    {{true, 0, 7, 5},         0,         "redirected to a number out of range: still restored"},

    {{true, 5, 1, 5},         kNoTarget, "the track's playlist is one past the end"},
    {{true, 9, 1, 5},         kNoTarget, "the track's playlist is out of range"},
    {{true, 0, 1, 0},         kNoTarget, "no playlists"},
    {{true, kNone, 1, 5},     kNoTarget, "a location of none is out of range"},
    {{true, kNone, kNone, 5}, kNoTarget, "none and none are equal"},
};

}  // namespace

int main() {
    g_context = "decision table";
    for (const Row &row : kRows) {
        const std::optional<size_t> target = playingGuardTarget(row.input);
        CHECK_EQ(target ? (long)*target : kNoTarget, row.expected, row.what);
    }

    TEST_MAIN_END();
}
