//
//  FocusEchoTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for FocusEcho (own focus push versus outside focus change), and
//  for its pushes kept one a playlist (D208): a panel's switch forgets only the
//  playlists it left and opened, so another panel's push in its own playlist
//  stays. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/FocusEcho.h"
#include "TestHarness.h"

#include <cstdint>
#include <cstdio>

using namespace jl::simplaylist;

using jl::simplaylist::focusEchoAction;
using jl::simplaylist::FocusEchoAction;
using jl::simplaylist::FocusEchoPushes;
using jl::simplaylist::FocusPusher;
using jl::simplaylist::kNoFocusPusher;
using jl::simplaylist::kNoPushedFocus;
using jl::simplaylist::PlaylistRef;

namespace {

struct Row {
    int64_t pushed;
    bool isOrigin;
    int64_t to;
    FocusEchoAction expected;
    const char *what;
};

const Row kRows[] = {
    {5, true,  5, FocusEchoAction::Ignore,       "own echo is ignored"},
    {5, false, 5, FocusEchoAction::Set,          "another panel's echo sets focus without a scroll"},
    {0, true,  0, FocusEchoAction::Ignore,       "index 0 is a real push, origin"},
    {0, false, 0, FocusEchoAction::Set,          "index 0 is a real push, other panel"},

    {5, true,  7, FocusEchoAction::SetAndScroll, "a different index is external, origin"},
    {5, false, 7, FocusEchoAction::SetAndScroll, "a different index is external, other panel"},
    {5, true, -1, FocusEchoAction::SetAndScroll, "focus cleared after a push is external"},

    // The first panel to see an external change clears the value, so the next
    // panel in the same fan-out gets here. It must act the same.
    {kNoPushedFocus, false, 7, FocusEchoAction::SetAndScroll, "nothing pushed: external, other panel"},
    {kNoPushedFocus, true,  7, FocusEchoAction::SetAndScroll, "nothing pushed: external, last pusher"},
    {kNoPushedFocus, false, 0, FocusEchoAction::SetAndScroll, "nothing pushed: index 0 is external"},

    // -1 is the host's "no focus", so it can't double as "nothing pushed".
    {kNoPushedFocus, false, -1, FocusEchoAction::SetAndScroll, "nothing pushed: no focus is not an echo"},
    {kNoPushedFocus, true,  -1, FocusEchoAction::SetAndScroll, "nothing pushed: no focus is not an echo, last pusher"},
};

const PlaylistRef kA = *PlaylistRef::parse("00000000-0000-0000-0000-00000000000A");
const PlaylistRef kB = *PlaylistRef::parse("00000000-0000-0000-0000-00000000000B");
const PlaylistRef kC = *PlaylistRef::parse("00000000-0000-0000-0000-00000000000C");
const FocusPusher kPanelA = 1;  // an Active panel, showing A and then C
const FocusPusher kPanelB = 2;  // a bound panel, showing B

// What a panel that follows the active playlist does at activeOpened: the playlist it left and the one it opened.
void activeOpened(FocusEchoPushes &pushes, const PlaylistRef &left, const PlaylistRef &opened) {
    pushes.forget(left);
    pushes.forget(opened);
}

void testPerPlaylist() {
    g_context = "per playlist: panel A's switch doesn't clear panel B's push";
    {
        FocusEchoPushes pushes;
        pushes.pushed(kA, 4, kPanelA);
        pushes.pushed(kB, 9, kPanelB);
        CHECK_EQ(pushes.size(), 2, "one push in each playlist");

        activeOpened(pushes, kA, kC);
        CHECK_EQ((int)pushes.actionFor(kB, kPanelB, 9), (int)FocusEchoAction::Ignore, "B's own echo still ignored");
        CHECK_EQ((int)pushes.actionFor(kB, kPanelA, 9), (int)FocusEchoAction::Set,
                 "and another panel takes it, no scroll");
        CHECK_EQ((int)pushes.actionFor(kA, kPanelA, 4), (int)FocusEchoAction::SetAndScroll, "A's push is forgotten");
        CHECK_EQ(pushes.size(), 1, "B's alone");
    }

    g_context = "per playlist: a push in one playlist doesn't overwrite another's";
    {
        FocusEchoPushes pushes;
        pushes.pushed(kB, 9, kPanelB);
        pushes.pushed(kA, 9, kPanelA);
        CHECK_EQ((int)pushes.actionFor(kB, kPanelB, 9), (int)FocusEchoAction::Ignore, "B's pusher still B");
        CHECK_EQ((int)pushes.actionFor(kA, kPanelA, 9), (int)FocusEchoAction::Ignore, "A's pusher A");
        CHECK_EQ((int)pushes.actionFor(kA, kPanelB, 9), (int)FocusEchoAction::Set,
                 "B's panel takes A's echo, no scroll");
    }

    g_context = "per playlist: a change from outside forgets only its playlist's push";
    {
        FocusEchoPushes pushes;
        pushes.pushed(kA, 4, kPanelA);
        pushes.pushed(kB, 9, kPanelB);
        CHECK_EQ((int)pushes.actionFor(kA, kPanelA, 7), (int)FocusEchoAction::SetAndScroll,
                 "another value in A: outside");
        CHECK_EQ((int)pushes.actionFor(kA, kPanelB, 4), (int)FocusEchoAction::SetAndScroll,
                 "A's push forgotten for the panels after it in the fan-out");
        CHECK_EQ((int)pushes.actionFor(kB, kPanelB, 9), (int)FocusEchoAction::Ignore, "B's kept");
    }

    g_context = "per playlist: the same as one value while one playlist is pushed to";
    {
        // Every push in the active playlist, every panel following it: the decision table's rows through the map.
        for (const Row &row : kRows) {
            FocusEchoPushes pushes;
            if (row.pushed != kNoPushedFocus) pushes.pushed(kA, row.pushed, kPanelA);
            const FocusPusher asker = row.isOrigin ? kPanelA : kPanelB;
            CHECK_EQ((int)pushes.actionFor(kA, asker, row.to), (int)row.expected, row.what);
        }
    }

    g_context = "per playlist: a later push in a playlist replaces the one there";
    {
        FocusEchoPushes pushes;
        pushes.pushed(kA, 4, kPanelA);
        pushes.pushed(kA, 6, kPanelB);
        CHECK_EQ(pushes.size(), 1, "one a playlist");
        CHECK_EQ((int)pushes.actionFor(kA, kPanelB, 6), (int)FocusEchoAction::Ignore, "the newer pusher's echo");
        CHECK_EQ((int)pushes.actionFor(kA, kPanelA, 6), (int)FocusEchoAction::Set, "not the older one's");
        CHECK_EQ((int)pushes.actionFor(kA, kPanelA, 4), (int)FocusEchoAction::SetAndScroll, "the older index: outside");
    }

    g_context = "per playlist: no pusher is nobody's push";
    {
        FocusEchoPushes pushes;
        pushes.pushed(kA, 4, kNoFocusPusher);
        CHECK_EQ((int)pushes.actionFor(kA, kNoFocusPusher, 4), (int)FocusEchoAction::Set, "not taken as the origin");
    }

    g_context = "per playlist: forget all";
    {
        FocusEchoPushes pushes;
        pushes.pushed(kA, 4, kPanelA);
        pushes.pushed(kB, 9, kPanelB);
        pushes.forgetAll();
        CHECK_EQ(pushes.size(), 0, "nothing left");
        CHECK_EQ((int)pushes.actionFor(kB, kPanelB, 9), (int)FocusEchoAction::SetAndScroll,
                 "B's echo reads as outside");
    }
}

}  // namespace

int main() {
    g_context = "decision table";
    for (const Row &row : kRows) {
        CHECK_EQ((int)focusEchoAction(row.pushed, row.isOrigin, row.to), (int)row.expected, row.what);
    }

    testPerPlaylist();

    TEST_MAIN_END();
}
