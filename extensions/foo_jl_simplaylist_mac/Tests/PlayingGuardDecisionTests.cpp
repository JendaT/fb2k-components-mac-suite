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
#include <optional>
#include <string>

using simplaylist::playingGuardTarget;
using simplaylist::PlayingGuardInput;

namespace {

// What the host reports as "none" for a playlist number.
constexpr size_t kNone = SIZE_MAX;
// The row expects no target.
constexpr std::nullopt_t kNoTarget = std::nullopt;

struct Row {
    PlayingGuardInput input;
    std::optional<size_t> expected;  // the target playlist, or kNoTarget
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
    // The two rows whose wrong target would be SIZE_MAX, which only has_value() tells from none.
    {{true, kNone, 1, 5},     kNoTarget, "a location of none is out of range"},
    {{true, kNone, kNone, 5}, kNoTarget, "none and none are equal"},
};

}  // namespace

int main() {
    g_context = "decision table";
    for (const Row &row : kRows) {
        const std::optional<size_t> target = playingGuardTarget(row.input);
        // Whether there is a target, then which: as one number, a SIZE_MAX target and none would look the same.
        CHECK_EQ(target.has_value(), row.expected.has_value(), (std::string(row.what) + ": a target or none").c_str());
        if (target && row.expected) CHECK(*target == *row.expected, (std::string(row.what) + ": the target").c_str());
    }

    TEST_MAIN_END();
}
