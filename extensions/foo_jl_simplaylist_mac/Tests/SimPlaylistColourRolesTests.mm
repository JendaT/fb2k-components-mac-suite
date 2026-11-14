//
//  SimPlaylistColourRolesTests.mm
//  foo_simplaylist_mac
//
//  Each shared/UIStyles.h colour role SimPlaylist draws with is today's catalog colour, by isEqual:. Catalog colours
//  compare equal by catalog and name, whatever the appearance or the accent, so this pins which colour a role is and
//  not how it resolves (SimPlaylistHeaderBarTests and SimPlaylistViewDrawTests probe that in pixels). A swap to a
//  colour that resolves to the same bytes, which no pixel probe can see, fails here too. Written before F2a and F2b
//  move the view's literal colours onto these roles: a role whose body changes fails here first. Not pinned: the top
//  highlight, which reads NSApp's appearance through isDarkMode(). Includes only shared/UIStyles.h. Run by
//  Scripts/build.sh.
//
// TEST_FRAMEWORKS: AppKit

#import "../../../shared/UIStyles.h"
#import "TestHarness.h"

#include <string>

namespace {

// A role and the catalog colour it has to be, by name for the failure line.
#define CHECK_ROLE(role, catalog)                                                       \
    do {                                                                                \
        g_context = #role;                                                              \
        NSColor *chk_role = (role);                                                     \
        CHECK(chk_role != nil && [chk_role isEqual:(catalog)], #role " is " #catalog);  \
    } while (0)

void testRolesAreTodaysCatalogColours() {
    CHECK_ROLE(fb2k_ui::backgroundColor(), [NSColor controlBackgroundColor]);
    CHECK_ROLE(fb2k_ui::textColor(), [NSColor labelColor]);
    CHECK_ROLE(fb2k_ui::secondaryTextColor(), [NSColor secondaryLabelColor]);
    CHECK_ROLE(fb2k_ui::headerTextColor(), [NSColor secondaryLabelColor]);
    CHECK_ROLE(fb2k_ui::selectedTextColor(), [NSColor selectedMenuItemTextColor]);
    CHECK_ROLE(fb2k_ui::selectedBackgroundColor(), [NSColor selectedContentBackgroundColor]);
    CHECK_ROLE(fb2k_ui::focusRingColor(), [NSColor selectedContentBackgroundColor]);
    CHECK_ROLE(fb2k_ui::separatorColor(), [NSColor separatorColor]);
    CHECK_ROLE(fb2k_ui::headerDividerColor(), [NSColor separatorColor]);
    CHECK_ROLE(fb2k_ui::headerBottomBorderColor(), [NSColor separatorColor]);
    CHECK_ROLE(fb2k_ui::headerBackgroundColor(fb2k_ui::AccentMode::None), [NSColor controlBackgroundColor]);
}

// With glass and no accent the header draws no background of its own, unless the system asks for less transparency.
void testGlassHeaderBackground() {
    g_context = "headerBackgroundColorForGlass(None)";
    NSColor *glass = fb2k_ui::headerBackgroundColorForGlass(fb2k_ui::AccentMode::None);
    if (fb2k_ui::shouldReduceTransparency()) {
        CHECK(glass != nil, "with Reduce transparency on, a colour");
    } else {
        CHECK(glass == nil, "nil: the header draws no background of its own");
    }
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testRolesAreTodaysCatalogColours();
        testGlassHeaderBackground();
    }
    TEST_MAIN_END();
}
