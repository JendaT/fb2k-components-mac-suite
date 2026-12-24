//
//  PrefsRulesTests.cpp
//  foo_simplaylist_mac
//
//  Which Preferences controls take input (core/simplaylist/PrefsRules.h): only a separate
//  heading has adjustable height, the group pattern's checkbox needs a header pattern
//  and its field the box ticked too, and the option is on only with a pattern (P9-6, N5); the library sort field follows
//  its checkbox. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/PrefsRules.h"
#include "TestHarness.h"

#include <cstdint>

using namespace jl::simplaylist;

int main() {
    g_context = "adjustable header spacing";
    CHECK(groupHeaderSpacingEnabled(0), "Above tracks");
    CHECK(groupHeaderSpacingEnabled(1), "Album art aligned");
    CHECK(!groupHeaderSpacingEnabled(2), "Inline");
    CHECK(!groupHeaderSpacingEnabled(3), "Under album art");
    for (int64_t style : {int64_t(-1), int64_t(4), INT64_MAX, INT64_MIN}) {
        CHECK(!groupHeaderSpacingEnabled(style), "a value out of range");
    }
    CHECK_EQ(kHeaderDisplayInline, 2, "Inline is 2 (ConfigHelper.h)");

    g_context = "the group pattern";
    CHECK(!groupPatternCheckboxEnabled(false), "no header pattern: the box can't be ticked");
    CHECK(groupPatternCheckboxEnabled(true), "a header pattern: it can");
    CHECK(!groupPatternFieldEnabled(true, false), "unticked: the field takes no input");
    CHECK(groupPatternFieldEnabled(true, true), "ticked: it does");
    CHECK(!groupPatternFieldEnabled(false, true), "ticked but no header pattern: it doesn't");
    CHECK(!groupPatternFieldEnabled(false, false), "neither: it doesn't");
    CHECK(groupPatternOn(true, true), "ticked with a pattern: on");
    CHECK(!groupPatternOn(true, false), "ticked with the field cleared: off (N5), as a reload reads it");
    CHECK(!groupPatternOn(false, true), "unticked with a pattern: off, the pattern kept");
    CHECK(!groupPatternOn(false, false), "unticked with none: off");

    g_context = "the library sort field";
    CHECK(librarySortFieldEnabled(true), "ticked: the field takes input");
    CHECK(!librarySortFieldEnabled(false), "unticked: it doesn't");

    TEST_MAIN_END();
}
