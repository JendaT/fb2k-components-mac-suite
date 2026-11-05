//
//  FocusEchoTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for FocusEcho (own focus push versus outside focus change). Pure
//  C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/FocusEcho.h"
#include "TestHarness.h"

#include <cstdio>

using simplaylist::focusEchoAction;
using simplaylist::FocusEchoAction;
using simplaylist::kNoPushedFocus;

namespace {

struct Row {
    long pushed;
    bool isOrigin;
    long to;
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

}  // namespace

int main() {
    g_context = "decision table";
    for (const Row &row : kRows) {
        CHECK_EQ((int)focusEchoAction(row.pushed, row.isOrigin, row.to), (int)row.expected, row.what);
    }

    TEST_MAIN_END();
}
