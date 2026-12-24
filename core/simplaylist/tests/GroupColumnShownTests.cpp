//
//  GroupColumnShownTests.cpp
//  foo_simplaylist_mac
//
//  The group column a panel shows and when its width is stored (GroupColumnShown.h), as SimPlaylistColumnsController
//  goes by it: List's gestures as before, and a hidden column (Rows and Grid, D173) at 0, never stored, taking no
//  gesture, and back at the stored width when shown again. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/GroupColumnShown.h"
#include "TestHarness.h"

#include <optional>
#include <string>

using namespace jl::simplaylist;

using jl::simplaylist::GroupColumnShown;

namespace {

void checkShownAt(std::optional<double> got, std::optional<double> want, const char *what, const char *file, int line) {
    g_checks++;
    if (got.has_value() != want.has_value() || (got && *got != *want)) {
        FAIL_AT(file, line, "%s: got %s, expected %s", what, got ? std::to_string(*got).c_str() : "none",
                want ? std::to_string(*want).c_str() : "none");
    }
}
#define CHECK_SHOWN(got, want, what) checkShownAt(got, want, what, __FILE__, __LINE__)

const std::optional<double> kNothing = std::nullopt;

}  // namespace

int main() {
    {
        g_context = "List: the stored width";
        GroupColumnShown column;
        CHECK(!column.hidden(), "shown at first");
        CHECK_DOUBLE_EQ(column.widthFor(120), 120, "the attach shows what's stored");
        CHECK_SHOWN(column.storedMoved(130), 130.0, "a new stored width is shown");
    }

    {
        g_context = "List: a gesture ahead of what's stored";
        GroupColumnShown column;
        CHECK_SHOWN(column.tick(150), 150.0, "a tick shows its width");
        CHECK(column.gestureActive(), "and is under way");
        CHECK_SHOWN(column.storedMoved(120), kNothing, "what's stored doesn't undo it meanwhile");
        CHECK(column.end(), "its end stores what's shown");
        CHECK(!column.gestureActive(), "and it's over");
        CHECK_SHOWN(column.storedMoved(150), 150.0, "what's stored is shown again");
        CHECK(!column.endForQuit(), "nothing left for on_quit");

        g_context = "List: a header drag's end with no tick";
        CHECK(column.end(), "stores, as it always has");

        g_context = "List: on_quit during a gesture";
        CHECK_SHOWN(column.tick(160), 160.0, "a tick");
        CHECK(column.endForQuit(), "on_quit stores it");
        CHECK(!column.endForQuit(), "once");
    }

    {
        g_context = "hidden";
        GroupColumnShown column;
        CHECK_SHOWN(column.setHidden(true, 120), 0.0, "hiding shows 0");
        CHECK(column.hidden(), "hidden");
        CHECK_DOUBLE_EQ(column.widthFor(120), 0, "an attach while hidden shows 0");
        CHECK_SHOWN(column.storedMoved(130), 0.0, "a new stored width leaves 0 shown");
        CHECK_SHOWN(column.tick(150), kNothing, "a tick is ignored");
        CHECK(!column.gestureActive(), "and starts no gesture");
        CHECK(!column.end(), "an end stores nothing");
        CHECK(!column.endForQuit(), "nor does on_quit");
        CHECK_SHOWN(column.setHidden(true, 130), kNothing, "hiding again changes nothing");

        g_context = "shown again";
        CHECK_SHOWN(column.setHidden(false, 130), 130.0, "the stored width, as it is now");
        CHECK(!column.hidden(), "shown");
        CHECK_SHOWN(column.setHidden(false, 140), kNothing, "showing again changes nothing");
        CHECK_SHOWN(column.tick(150), 150.0, "and takes gestures again");
        CHECK(column.end(), "which store");
    }

    {
        g_context = "hidden during a gesture";
        GroupColumnShown column;
        CHECK_SHOWN(column.tick(150), 150.0, "a tick");
        // The controller ends it first, while 150 is still shown, as its delayed end would: stored and posted.
        CHECK(column.gestureActive(), "under way when the style hides the column");
        CHECK(column.end(), "ended first, stored");
        CHECK_SHOWN(column.setHidden(true, 150), 0.0, "then hidden");
        CHECK(!column.end(), "the gesture's delayed end, if it still comes, stores nothing");

        g_context = "hidden with a gesture still marked";
        // A gesture whose end came after on_quit, which the controller doesn't store: hiding drops it.
        GroupColumnShown late;
        CHECK_SHOWN(late.tick(150), 150.0, "a tick");
        CHECK_SHOWN(late.setHidden(true, 120), 0.0, "hidden");
        CHECK(!late.gestureActive(), "the gesture is dropped");
        CHECK_SHOWN(late.setHidden(false, 120), 120.0, "shown again at the stored width");
        CHECK_SHOWN(late.storedMoved(125), 125.0, "with no gesture ahead of what's stored");
    }

    TEST_MAIN_END();
}
