//
//  SimPlaylistStyleMenuTests.mm
//  foo_simplaylist_mac
//
//  The Display Style menu (SimPlaylistStyleMenu.h), window-less, with a fake host: the items in order, three sections each
//  a disabled title with its options indented under it and a separator between two; each option targets the menu object
//  with its index in kDisplayStyleChoices; one check mark, on the option the host's settings show, none for a header style
//  outside List's four and none with no host; the "Display Style" item carries the same items in its submenu, a new item
//  each call; and choosing an option, as the menu does when it's clicked, calls the host once with that index. Run by
//  Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistStyleMenu.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistStyleMenu.h"
#include "../src/Core/DisplayStyleOptions.h"
#import "TestHarness.h"

#include <string>
#include <vector>

using namespace simplaylist;

@interface FakeStyleMenuHost : NSObject <SimPlaylistStyleMenuHost>
@property (nonatomic) NSInteger settingsReads;
@end

@implementation FakeStyleMenuHost {
@public
    SimPlaylistSettings _settings;
    std::vector<NSInteger> _commits;
}

- (SimPlaylistSettings)styleMenuCurrentSettings {
    _settingsReads++;
    return _settings;
}

- (void)styleMenuCommitChoice:(NSInteger)choice {
    _commits.push_back(choice);
}

@end

namespace {

#define CHECK_STR(actual, expected, what)                                        \
    do {                                                                         \
        g_checks++;                                                              \
        const std::string chk_a = (actual), chk_e = (expected);                  \
        if (chk_a != chk_e) {                                                    \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, \
                    chk_a.c_str(), chk_e.c_str());                               \
        }                                                                        \
    } while (0)

// The items as titles joined by " | ", a separator as "-".
std::string titlesOf(NSMenu *menu) {
    std::string joined;
    for (NSMenuItem *item in menu.itemArray) {
        if (!joined.empty()) joined += " | ";
        joined += item.isSeparatorItem ? "-" : item.title.UTF8String;
    }
    return joined;
}

const char *const kExpectedTitles =
    "List | Above tracks | Album art aligned | Inline (no header row) | Under album art | - | "
    "Rows (Experimental) | With Group Headers | Without Group Headers | - | "
    "Grid (Prototype) | Small Tiles | Medium Tiles | Large Tiles";

// The option items, in order: those with a represented object.
std::vector<NSMenuItem *> optionsOf(NSMenu *menu) {
    std::vector<NSMenuItem *> options;
    for (NSMenuItem *item in menu.itemArray) {
        if (item.representedObject) options.push_back(item);
    }
    return options;
}

// The titles of the items that show a check mark, joined by " | ".
std::string checkedOf(NSMenu *menu) {
    std::string joined;
    for (NSMenuItem *item in menu.itemArray) {
        if (item.state != NSControlStateValueOn) continue;
        if (!joined.empty()) joined += " | ";
        joined += item.title.UTF8String;
    }
    return joined;
}

void testOrderAndSections() {
    g_context = "order and sections";
    FakeStyleMenuHost *host = [[FakeStyleMenuHost alloc] init];
    SimPlaylistStyleMenu *styleMenu = [[SimPlaylistStyleMenu alloc] initWithHost:host];
    NSMenu *menu = [styleMenu standaloneMenu];
    CHECK_STR(titlesOf(menu), kExpectedTitles, "three sections in order, a separator between two");
    CHECK(!menu.autoenablesItems, "the menu doesn't enable items by itself, so the titles stay disabled");
    CHECK_EQ(host.settingsReads, 1, "the host's settings read once for the build");

    NSInteger titles = 0;
    NSInteger expectedIndex = 0;
    for (NSMenuItem *item in menu.itemArray) {
        if (item.isSeparatorItem) continue;
        g_context = std::string("item ") + item.title.UTF8String;
        if (!item.representedObject) {
            titles++;
            CHECK(!item.enabled, "a section title is disabled");
            CHECK(item.action == nullptr, "a section title has no action");
            CHECK_EQ(item.indentationLevel, 0, "a section title isn't indented");
            continue;
        }
        CHECK(item.enabled, "an option is enabled");
        CHECK(item.target == styleMenu, "an option targets the menu object");
        CHECK(item.action == @selector(choiceItemClicked:), "an option's action");
        CHECK_EQ(item.indentationLevel, 1, "an option is indented under its title");
        CHECK([item.representedObject isKindOfClass:[NSNumber class]], "the represented object is a number");
        CHECK_EQ([item.representedObject integerValue], expectedIndex, "its index in kDisplayStyleChoices");
        CHECK_STR(item.title.UTF8String, kDisplayStyleChoices[expectedIndex].title, "the choice's title");
        CHECK(item.submenu == nil, "no deeper submenu");
        expectedIndex++;
    }
    g_context = "order and sections";
    CHECK_EQ(titles, 3, "three section titles");
    CHECK_EQ(expectedIndex, kDisplayStyleChoiceCount, "every choice once");
}

void testDisplayStyleItem() {
    g_context = "Display Style item";
    FakeStyleMenuHost *host = [[FakeStyleMenuHost alloc] init];
    SimPlaylistStyleMenu *styleMenu = [[SimPlaylistStyleMenu alloc] initWithHost:host];
    NSMenuItem *item = [styleMenu displayStyleItem];
    CHECK_STR(item.title.UTF8String, "Display Style", "its title");
    CHECK(item.submenu != nil, "a submenu");
    CHECK(item.representedObject == nil, "the item itself is no option (AppKit gives it the submenu's action and target)");
    CHECK_STR(titlesOf(item.submenu), kExpectedTitles, "the same items as the menu of its own");
    CHECK(!item.submenu.autoenablesItems, "the submenu doesn't enable items by itself");
    NSMenuItem *again = [styleMenu displayStyleItem];
    CHECK(again != item && again.submenu != item.submenu, "a new item and submenu each call");
    // Both in menus at once, as the track menu and the column menu could be: no item is in two.
    NSMenu *one = [[NSMenu alloc] initWithTitle:@"one"];
    NSMenu *two = [[NSMenu alloc] initWithTitle:@"two"];
    [one addItem:item];
    [two addItem:again];
    CHECK(item.menu == one && again.menu == two, "each in its own menu");
}

void testCheckMark() {
    FakeStyleMenuHost *host = [[FakeStyleMenuHost alloc] init];
    SimPlaylistStyleMenu *styleMenu = [[SimPlaylistStyleMenu alloc] initWithHost:host];

    g_context = "check mark: defaults";
    CHECK_STR(checkedOf([styleMenu standaloneMenu]), "Above tracks", "List's default header style");

    for (std::size_t i = 0; i < kDisplayStyleChoiceCount; i++) {
        g_context = std::string("check mark: ") + kDisplayStyleChoices[i].title;
        host->_settings = applyChoice(SimPlaylistSettings{}, kDisplayStyleChoices[i]);
        CHECK_STR(checkedOf([styleMenu standaloneMenu]), kDisplayStyleChoices[i].title, "that option alone");
        CHECK_STR(checkedOf([styleMenu displayStyleItem].submenu), kDisplayStyleChoices[i].title, "in the submenu too");
    }

    g_context = "check mark: List with a stored header style of 4";
    host->_settings = SimPlaylistSettings{};
    host->_settings.headerStyle = 4;
    CHECK_STR(checkedOf([styleMenu standaloneMenu]), "", "none");

    g_context = "check mark: Rows keeps List's header style apart";
    host->_settings.displayStyle = kDisplayStyleRows;
    host->_settings.headerStyle = 1;
    host->_settings.rowsGroupHeaders = 1;
    CHECK_STR(checkedOf([styleMenu standaloneMenu]), "With Group Headers", "Rows' option only");

    g_context = "check mark: no host";
    SimPlaylistStyleMenu *orphan = nil;
    @autoreleasepool {
        FakeStyleMenuHost *gone = [[FakeStyleMenuHost alloc] init];
        orphan = [[SimPlaylistStyleMenu alloc] initWithHost:gone];
    }
    NSMenu *menu = [orphan standaloneMenu];
    CHECK_STR(titlesOf(menu), kExpectedTitles, "the same items");
    CHECK_STR(checkedOf(menu), "", "no check mark");
}

void testCommit() {
    FakeStyleMenuHost *host = [[FakeStyleMenuHost alloc] init];
    SimPlaylistStyleMenu *styleMenu = [[SimPlaylistStyleMenu alloc] initWithHost:host];
    for (std::size_t i = 0; i < kDisplayStyleChoiceCount; i++) {
        g_context = std::string("commit: ") + kDisplayStyleChoices[i].title;
        host->_commits.clear();
        NSMenu *menu = [styleMenu standaloneMenu];
        NSMenuItem *option = optionsOf(menu)[i];
        // As a click on it: the menu sends the item's action to its target.
        [menu performActionForItemAtIndex:[menu indexOfItem:option]];
        CHECK_EQ(host->_commits.size(), 1, "the host told once");
        if (!host->_commits.empty()) CHECK_EQ(host->_commits[0], i, "with the option's index");
    }

    g_context = "commit: from the submenu";
    host->_commits.clear();
    NSMenu *submenu = [styleMenu displayStyleItem].submenu;
    NSMenuItem *large = optionsOf(submenu).back();
    [submenu performActionForItemAtIndex:[submenu indexOfItem:large]];
    CHECK_EQ(host->_commits.size(), 1, "the host told once");
    if (!host->_commits.empty()) CHECK_EQ(host->_commits[0], kDisplayStyleChoiceCount - 1, "Large Tiles");

    g_context = "commit: a represented object out of range";
    host->_commits.clear();
    NSMenu *menu = [styleMenu standaloneMenu];
    NSMenuItem *option = optionsOf(menu)[0];
    option.representedObject = @(kDisplayStyleChoiceCount);
    [menu performActionForItemAtIndex:[menu indexOfItem:option]];
    option.representedObject = @(-1);
    [menu performActionForItemAtIndex:[menu indexOfItem:option]];
    option.representedObject = @"0";
    [menu performActionForItemAtIndex:[menu indexOfItem:option]];
    CHECK_EQ(host->_commits.size(), 0, "nothing told");
}

}  // namespace

int main() {
    @autoreleasepool {
        // The menu sends a chosen item's action through NSApp.
        [NSApplication sharedApplication];
        testOrderAndSections();
        testDisplayStyleItem();
        testCheckMark();
        testCommit();
    }
    TEST_MAIN_END();
}
