//
//  SimPlaylistColourRolesTests.mm
//  foo_simplaylist_mac
//
//  Each shared/UIStyles.h colour role SimPlaylist draws with is today's catalog colour, by isEqual:. Catalog colours
//  compare equal by catalog and name, whatever the appearance or the accent, so this pins which colour a role is and
//  not how it resolves (SimPlaylistHeaderBarTests and SimPlaylistViewDrawTests probe that in pixels). A swap to a
//  colour that resolves to the same bytes, which no pixel probe can see, fails here too. Written before F2a and F2b
//  move the view's literal colours onto these roles: a role whose body changes fails here first. F2b's roles: the drop
//  band (systemBlueColor) and the queue accent (controlAccentColor) by isEqual:, and the playing row's fill, system
//  yellow at alpha 0.15, by what it resolves to in light and dark. Also pinned by isEqual:: the scroll view background
//  configureScrollViewForGlass sets, glass off and on. Not pinned: the top highlight, which reads NSApp's appearance
//  through isDarkMode(). Includes only shared/UIStyles.h. Run by Scripts/build.sh.
//
// TEST_FRAMEWORKS: AppKit

#import "../../../shared/UIStyles.h"
#import "TestHarness.h"

#include <cmath>
#include <initializer_list>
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
    // F2b's roles for the drop band and the queue column's accent style.
    CHECK_ROLE(fb2k_ui::dropIndicatorColor(), [NSColor systemBlueColor]);
    CHECK_ROLE(fb2k_ui::accentColor(), [NSColor controlAccentColor]);
}

// One sRGB component within 1/255 of what it has to be. Prints both in 255ths.
#define CHECK_COMPONENT(actual, expected, what)                                                            \
    do {                                                                                                    \
        g_checks++;                                                                                         \
        const double chk_a = (actual) * 255.0, chk_e = (expected) * 255.0;                                  \
        if (std::fabs(chk_a - chk_e) > 1.0 + 1e-9) {                                                        \
            FAIL_AT(__FILE__, __LINE__, "%s: got %.2f/255, expected %.2f/255", what, chk_a, chk_e);         \
        }                                                                                                   \
    } while (0)

// The playing row's fill is system yellow at alpha 0.15, which is a colour derived from a catalog colour, so it is
// pinned by what it resolves to in light and dark. The role is called inside the appearance block, as the view calls
// it inside -drawRect:: a catalog colour with its alpha replaced takes the appearance current when it is made (made
// outside, it resolves with NSApp's appearance whatever the block says). System yellow differs between the two (green
// 204 light, 214 dark), so a role that kept one resolved colour fails one of them.
void testNowPlayingBackground() {
    for (NSAppearanceName name : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        const bool dark = [name isEqualToString:NSAppearanceNameDarkAqua];
        g_context = dark ? "nowPlayingBackgroundColor(), dark" : "nowPlayingBackgroundColor(), light";
        __block NSColor *role = nil;
        __block NSColor *yellow = nil;
        [[NSAppearance appearanceNamed:name] performAsCurrentDrawingAppearance:^{
            role = [fb2k_ui::nowPlayingBackgroundColor() colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            yellow = [[NSColor systemYellowColor] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        }];
        CHECK(role != nil && yellow != nil, "resolves to sRGB");
        if (role == nil || yellow == nil) continue;
        CHECK_COMPONENT(role.redComponent, yellow.redComponent, "red is system yellow's");
        CHECK_COMPONENT(role.greenComponent, yellow.greenComponent, "green is system yellow's");
        CHECK_COMPONENT(role.blueComponent, yellow.blueComponent, "blue is system yellow's");
        CHECK_COMPONENT(role.alphaComponent, 0.15, "alpha is 0.15");
    }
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

// configureScrollViewForGlass sets the background shown past the document's ends (elastic overscroll), which no shot
// captures. A new NSScrollView already draws controlBackgroundColor, so each case starts from a state that differs in
// both properties: a branch that sets nothing fails too.
#define CHECK_SCROLL_VIEW(scrollView, draws, catalog)                                          \
    do {                                                                                        \
        CHECK((scrollView).drawsBackground == (draws), "drawsBackground is " #draws);           \
        NSColor *chk_bg = (scrollView).backgroundColor;                                         \
        CHECK(chk_bg != nil && [chk_bg isEqual:(catalog)], "backgroundColor is " #catalog);     \
    } while (0)

void testScrollViewBackground() {
    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];

    g_context = "configureScrollViewForGlass(NO) from a stray state";
    scrollView.drawsBackground = NO;
    scrollView.backgroundColor = [NSColor systemRedColor];
    fb2k_ui::configureScrollViewForGlass(scrollView, NO);
    CHECK_SCROLL_VIEW(scrollView, YES, [NSColor controlBackgroundColor]);

    g_context = "configureScrollViewForGlass(YES)";
    fb2k_ui::configureScrollViewForGlass(scrollView, YES);
    CHECK_SCROLL_VIEW(scrollView, NO, [NSColor clearColor]);

    // Glass turned off in Preferences: -applyAppearanceChangedFrom: calls it again on the same scroll view.
    g_context = "configureScrollViewForGlass(NO) after glass";
    fb2k_ui::configureScrollViewForGlass(scrollView, NO);
    CHECK_SCROLL_VIEW(scrollView, YES, [NSColor controlBackgroundColor]);
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testRolesAreTodaysCatalogColours();
        testNowPlayingBackground();
        testGlassHeaderBackground();
        testScrollViewBackground();
    }
    TEST_MAIN_END();
}
