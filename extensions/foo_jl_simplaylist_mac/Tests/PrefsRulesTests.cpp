//
//  PrefsRulesTests.cpp
//  foo_simplaylist_mac
//
//  Which Preferences controls show or take input (Core/PrefsRules.h, p9-design P9-3): the spacing slot shows Album
//  spacing for Inline only, as the page did before P9 (style == 2); the group pattern's checkbox needs a header pattern
//  and its field the box ticked too, and the option is on only with a pattern (P9-6, N5); the library sort field follows
//  its checkbox. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/PrefsRules.h"
#include "TestHarness.h"

#include <cstdint>

using namespace simplaylist;

int main() {
    g_context = "the spacing slot";
    CHECK(!spacingSlotShowsAlbumSpacing(0), "Above tracks: Group header spacing");
    CHECK(!spacingSlotShowsAlbumSpacing(1), "Album art aligned: Group header spacing");
    CHECK(spacingSlotShowsAlbumSpacing(2), "Inline: Album spacing");
    CHECK(!spacingSlotShowsAlbumSpacing(3), "Under album art: Group header spacing");
    for (int64_t style : {int64_t(-1), int64_t(4), INT64_MAX, INT64_MIN}) {
        CHECK(!spacingSlotShowsAlbumSpacing(style), "a value out of range: Group header spacing");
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
