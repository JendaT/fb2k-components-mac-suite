#include "TestHarness.h"
#include "../src/Core/RendererSelectCore.h"

using milk::RendererCandidate;
using milk::pickActiveRenderer;

int main() {
    g_context = "empty";
    CHECK_EQ(pickActiveRenderer({}, -1), -1, "no views");
    CHECK_EQ(pickActiveRenderer({}, 0), -1, "stale current with no views");

    g_context = "single";
    CHECK_EQ(pickActiveRenderer({{true, 1}}, -1), 0, "one visible view wins");
    CHECK_EQ(pickActiveRenderer({{false, 1}}, -1), -1, "one hidden view, nothing active");

    g_context = "most recent";
    CHECK_EQ(pickActiveRenderer({{true, 1}, {true, 2}}, 0), 1, "newer shown view takes over");
    CHECK_EQ(pickActiveRenderer({{true, 5}, {true, 2}}, 1), 0, "claim bumps seq and wins");
    CHECK_EQ(pickActiveRenderer({{true, 3}, {true, 3}}, -1), 0, "tie -> earliest index");

    g_context = "handover";
    CHECK_EQ(pickActiveRenderer({{true, 1}, {false, 4}, {true, 3}}, 1), 2,
             "active went away -> most recent remaining visible");
    CHECK_EQ(pickActiveRenderer({{true, 1}, {false, 4}, {false, 3}}, 1), 0,
             "only older visible view remains");

    g_context = "none visible";
    CHECK_EQ(pickActiveRenderer({{false, 1}, {false, 2}}, 0), 0, "keeps current when nothing visible");
    CHECK_EQ(pickActiveRenderer({{false, 1}, {false, 2}}, 5), -1, "out-of-range current -> none");
    CHECK_EQ(pickActiveRenderer({{false, 1}, {false, 2}}, -1), -1, "no current -> none");

    g_context = "window open";
    CHECK_EQ(pickActiveRenderer({{true, 9}, {true, 1}}, 0, 1), 1, "window wins over a newer visible panel");
    CHECK_EQ(pickActiveRenderer({{true, 9}, {false, 1}}, 0, 1), 1,
             "miniaturised/occluded window still holds it (no panel takeover)");
    CHECK_EQ(pickActiveRenderer({{true, 1}}, -1, 0), 0, "window alone");
    CHECK_EQ(pickActiveRenderer({{true, 1}, {true, 2}}, 1, 5), 1, "out-of-range window index ignored");
    CHECK_EQ(pickActiveRenderer({{true, 1}, {true, 2}}, 0, -1), 1, "window closed -> most recent visible");

    TEST_MAIN_END();
}
