//
//  SimPlaylistStyleMenuTests.mm
//  foo_simplaylist_mac
//
//  The Display Style menu (SimPlaylistStyleMenu.h), window-less, with a fake host: the items in order, three sections each
//  a disabled title with its options indented under it and a separator between two; each option targets the menu object
//  with its index in kDisplayStyleChoices; one check mark, on the option the host's settings show, none for a header style
//  outside List's four and none with no host; the "Display Style" item carries the same items in its submenu, a new item
//  each call; and choosing an option, as the menu does when it's clicked, calls the host once with that index.
//
//  The live preview's wiring (Y14), through the menu's delegate methods as AppKit calls them: every menu built has the
//  menu object as its delegate; an opening begins the host's preview; highlights within the 80 ms delay collapse into
//  one preview of the last, which a synchronous flush asks for at once and the run loop asks for once the delay has
//  passed; a title or nothing previews the stored settings (-1); a close asks the host to revert a run-loop turn later,
//  which an opening within that turn cancels, and so does an option's action, which also drops a highlight still
//  waiting; the host's return from its menu asks for the session's end a turn later, after the revert, which an opening
//  before then cancels, so a quick reopen keeps its preview. The run loop turns in NSEventTrackingRunLoopMode, as a menu's
//  tracking turns it, so a delay, revert or end scheduled in the default mode only fails.
//
//  A panel whose layout line fixes its style (jl_style, W8, D221): the same items under a disabled "Set by the layout"
//  title and a separator, that style's options enabled with the check mark on the one the host's settings show, the other
//  two styles' options disabled; an enabled option still commits through the host; and no live preview: open, highlight,
//  close and return ask nothing of the host's preview, and nothing waits to be flushed. A host whose value isn't a style
//  gets the menu as without one.
//
//  The album colors toggle (P13 S1), the one item after the sections that isn't a style option: after a separator, enabled
//  with a host (jl_style or not), checked exactly while the host's settings have album colors on, no represented object
//  and so no choice to the preview (a highlight previews the stored settings); choosing it tells the host the other state
//  of what it showed, once, and commits nothing; after a close, the revert still comes.
//
//  A panel showing a linked playlist or the search view (display-profiles design A.5, answer 4): the host's kind title,
//  disabled, then "Same as Playlists" indented, with its own index (kStyleChoiceSameAsPlaylists), then a separator and the
//  same sections; the check mark on the option the settings show, or on "Same as Playlists" alone while the kind follows;
//  choosing it commits its index and highlighting it previews it; jl_style's menu wins over a kind title, and Main's is as
//  before. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistStyleMenu.mm
// TEST_FRAMEWORKS: AppKit
// By itself, after the other suites (run_tests.sh): the preview's 80 ms delay has to fire within run loop turns of
// 0.15 s and 0.2 s.
// TEST_RUN: alone

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistStyleMenu.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "../src/Core/CoreNames.h"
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
    // What styleMenuLayoutStyle answers: -1 for no jl_style.
    NSInteger _layoutStyle;
    // What styleMenuKindTitle and styleMenuKindFollowsPlaylists answer: nil and NO for a Main panel.
    NSString *_kindTitle;
    BOOL _follows;
    std::vector<NSInteger> _commits;
    // Each album colors toggle the host was told, in order.
    std::vector<bool> _albumColors;
    // What the menu asked of the live preview, in order: "begin", "preview <choice>", "revert", "end".
    std::vector<std::string> _preview;
}

- (instancetype)init {
    self = [super init];
    if (self) _layoutStyle = -1;
    return self;
}

- (SimPlaylistSettings)styleMenuCurrentSettings {
    _settingsReads++;
    return _settings;
}

- (NSInteger)styleMenuLayoutStyle {
    return _layoutStyle;
}

- (NSString *)styleMenuKindTitle {
    return _kindTitle;
}

- (BOOL)styleMenuKindFollowsPlaylists {
    return _follows;
}

- (void)styleMenuCommitChoice:(NSInteger)choice {
    _commits.push_back(choice);
}

- (void)styleMenuSetAlbumColors:(BOOL)on {
    _albumColors.push_back(on);
}

- (void)styleMenuBeginPreview {
    _preview.push_back("begin");
}

- (void)styleMenuPreviewChoice:(NSInteger)choice {
    _preview.push_back("preview " + std::to_string((long)choice));
}

- (void)styleMenuRevertPreview {
    _preview.push_back("revert");
}

- (void)styleMenuEndPreview {
    _preview.push_back("end");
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
    "List (Classic SimPlaylist) | Above tracks | Album art aligned | Inline (no header row) | Under album art | - | "
    "Rows (Experimental) | With Group Headers | Without Group Headers | - | "
    "Grid (Prototype) | Small Tiles | Medium Tiles | Large Tiles | - | "
    "Album Colors (Experimental)";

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
        if ([item.title isEqualToString:SimPlaylistStyleMenuAlbumColorsTitle]) {
            CHECK(item.enabled, "the album colors toggle is enabled");
            CHECK(item.target == styleMenu && item.action == @selector(albumColorsItemClicked:), "its own action");
            CHECK(item.representedObject == nil, "no index in kDisplayStyleChoices");
            CHECK_EQ(item.indentationLevel, 0, "not indented: it's under no section");
            CHECK(item.state == NSControlStateValueOff, "unchecked: album colors are off by default");
            CHECK(item == menu.itemArray.lastObject, "the last item");
            continue;
        }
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

    g_context = "check mark: album colors on";
    host->_settings = SimPlaylistSettings{};
    host->_settings.albumColors = true;
    CHECK_STR(checkedOf([styleMenu standaloneMenu]), "Above tracks | Album Colors (Experimental)",
              "the style's option and the toggle");
    CHECK_STR(checkedOf([styleMenu displayStyleItem].submenu), "Above tracks | Album Colors (Experimental)", "in the submenu too");
    host->_settings = SimPlaylistSettings{};

    g_context = "check mark: no host";
    SimPlaylistStyleMenu *orphan = nil;
    @autoreleasepool {
        FakeStyleMenuHost *gone = [[FakeStyleMenuHost alloc] init];
        orphan = [[SimPlaylistStyleMenu alloc] initWithHost:gone];
    }
    NSMenu *menu = [orphan standaloneMenu];
    CHECK_STR(titlesOf(menu), kExpectedTitles, "the same items");
    CHECK_STR(checkedOf(menu), "", "no check mark");
    CHECK(!menu.itemArray.lastObject.enabled, "the album colors toggle disabled: nothing would take it");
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
    option.representedObject = @(kStyleChoiceSameAsPlaylists + 1);
    [menu performActionForItemAtIndex:[menu indexOfItem:option]];
    option.representedObject = @(-1);
    [menu performActionForItemAtIndex:[menu indexOfItem:option]];
    option.representedObject = @"0";
    [menu performActionForItemAtIndex:[menu indexOfItem:option]];
    CHECK_EQ(host->_commits.size(), 0, "nothing told");
}

// The run loop turned for this long, as the menu's tracking turns it: in NSEventTrackingRunLoopMode, one of the common
// modes the delay, the revert and the end are scheduled in. One scheduled in the default mode only never runs here.
void spin(double seconds) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while ([until timeIntervalSinceNow] > 0) {
        [[NSRunLoop currentRunLoop] runMode:NSEventTrackingRunLoopMode beforeDate:until];
    }
}

std::string joined(const std::vector<std::string> &calls) {
    std::string out;
    for (const std::string &call : calls) out += (out.empty() ? "" : ", ") + call;
    return out;
}

void testDelegate() {
    g_context = "preview: the delegate";
    FakeStyleMenuHost *host = [[FakeStyleMenuHost alloc] init];
    SimPlaylistStyleMenu *styleMenu = [[SimPlaylistStyleMenu alloc] initWithHost:host];
    CHECK(SimPlaylistStyleMenu.previewDelay == 0.08, "80 ms (D179)");
    NSMenu *menu = [styleMenu standaloneMenu];
    CHECK(menu.delegate == (id)styleMenu, "a menu of its own has the menu object as its delegate");
    CHECK([styleMenu displayStyleItem].submenu.delegate == (id)styleMenu, "the submenu too");
    CHECK(styleMenu.lastMenu != nil && styleMenu.lastMenu != menu, "the last menu built is the submenu");
    CHECK(host->_preview.empty(), "building asks nothing of the preview");
}

void testDebounce() {
    FakeStyleMenuHost *host = [[FakeStyleMenuHost alloc] init];
    SimPlaylistStyleMenu *styleMenu = [[SimPlaylistStyleMenu alloc] initWithHost:host];
    NSMenu *menu = [styleMenu standaloneMenu];
    const std::vector<NSMenuItem *> options = optionsOf(menu);

    g_context = "preview: highlights collapse, a synchronous flush";
    [styleMenu menuWillOpen:menu];
    for (std::size_t i : {4u, 6u, 7u}) [styleMenu menu:menu willHighlightItem:options[i]];
    CHECK_STR(joined(host->_preview), "begin", "nothing previewed within the delay");
    CHECK([styleMenu flushPendingPreview], "one waiting");
    CHECK_STR(joined(host->_preview), "begin, preview 7", "the last highlight, once");
    CHECK(![styleMenu flushPendingPreview], "nothing waiting after it");
    spin(0.15);
    CHECK_STR(joined(host->_preview), "begin, preview 7", "and the delay doesn't ask again");

    g_context = "preview: the delay passes";
    host->_preview.clear();
    [styleMenu menu:menu willHighlightItem:options[2]];
    [styleMenu menu:menu willHighlightItem:options[5]];
    spin(0.03);
    CHECK_STR(joined(host->_preview), "", "not before the delay");
    spin(0.2);
    CHECK_STR(joined(host->_preview), "preview 5", "once after it, the last highlight");

    g_context = "preview: a title, nothing";
    host->_preview.clear();
    [styleMenu menu:menu willHighlightItem:menu.itemArray[0]];
    [styleMenu flushPendingPreview];
    [styleMenu menu:menu willHighlightItem:nil];
    [styleMenu flushPendingPreview];
    [styleMenu menu:menu willHighlightItem:[NSMenuItem separatorItem]];
    [styleMenu flushPendingPreview];
    CHECK_STR(joined(host->_preview), "preview -1, preview -1, preview -1", "the stored settings");
}

void testCloseAndRevert() {
    FakeStyleMenuHost *host = [[FakeStyleMenuHost alloc] init];
    SimPlaylistStyleMenu *styleMenu = [[SimPlaylistStyleMenu alloc] initWithHost:host];
    NSMenu *menu = [styleMenu displayStyleItem].submenu;
    const std::vector<NSMenuItem *> options = optionsOf(menu);

    g_context = "preview: a close reverts a turn later";
    [styleMenu menuWillOpen:menu];
    [styleMenu menu:menu willHighlightItem:options[8]];
    [styleMenu menuDidClose:menu];
    CHECK_STR(joined(host->_preview), "begin", "not at once, and the highlight waiting is dropped");
    spin(0.2);
    CHECK_STR(joined(host->_preview), "begin, revert", "a turn later, and no preview of the dropped highlight");

    g_context = "preview: closed and opened again at once";
    host->_preview.clear();
    [styleMenu menuWillOpen:menu];
    [styleMenu menuDidClose:menu];
    [styleMenu menuWillOpen:menu];
    spin(0.05);
    CHECK_STR(joined(host->_preview), "begin, begin", "the revert cancelled: the host carries on");
    [styleMenu menuDidClose:menu];
    spin(0.05);
    CHECK_STR(joined(host->_preview), "begin, begin, revert", "its next close reverts");

    g_context = "preview: an option's action after the close";
    host->_preview.clear();
    host->_commits.clear();
    [styleMenu menuWillOpen:menu];
    [styleMenu menu:menu willHighlightItem:options[3]];
    [styleMenu menuDidClose:menu];
    [menu performActionForItemAtIndex:[menu indexOfItem:options[6]]];
    spin(0.2);
    CHECK_STR(joined(host->_preview), "begin", "no revert and no preview after an action");
    CHECK_EQ(host->_commits.size(), 1, "the choice committed");
    if (!host->_commits.empty()) CHECK_EQ(host->_commits[0], 6, "Small Tiles");
}

void testEndAfterReturn() {
    FakeStyleMenuHost *host = [[FakeStyleMenuHost alloc] init];
    SimPlaylistStyleMenu *styleMenu = [[SimPlaylistStyleMenu alloc] initWithHost:host];
    NSMenu *menu = [styleMenu standaloneMenu];
    const std::vector<NSMenuItem *> options = optionsOf(menu);

    g_context = "preview: the host's return ends the session a turn later";
    [styleMenu menuWillOpen:menu];
    [styleMenu menuDidClose:menu];
    [styleMenu menuTrackingDidReturn];
    CHECK_STR(joined(host->_preview), "begin", "not at once");
    spin(0.05);
    CHECK_STR(joined(host->_preview), "begin, revert, end", "the revert, then the end");

    g_context = "preview: a reopen before the end";
    host->_preview.clear();
    [styleMenu menuWillOpen:menu];
    [styleMenu menuDidClose:menu];
    [styleMenu menuTrackingDidReturn];
    // The next right-click's menu, opened before the run loop turned.
    [styleMenu menuWillOpen:menu];
    spin(0.05);
    CHECK_STR(joined(host->_preview), "begin, begin", "neither the revert nor the end under the new menu");
    [styleMenu menu:menu willHighlightItem:options[7]];
    spin(0.2);
    CHECK_STR(joined(host->_preview), "begin, begin, preview 7", "and it keeps its live preview");
    [styleMenu menuDidClose:menu];
    [styleMenu menuTrackingDidReturn];
    spin(0.05);
    CHECK_STR(joined(host->_preview), "begin, begin, preview 7, revert, end", "its own close and return end it");

    g_context = "preview: two returns, one end";
    host->_preview.clear();
    [styleMenu menuTrackingDidReturn];
    [styleMenu menuTrackingDidReturn];
    spin(0.05);
    CHECK_STR(joined(host->_preview), "end", "once");
}

// The titles of the enabled options, joined by " | ".
std::string enabledOptionsOf(NSMenu *menu) {
    std::string joined;
    for (NSMenuItem *item : optionsOf(menu)) {
        if (!item.enabled) continue;
        if (!joined.empty()) joined += " | ";
        joined += item.title.UTF8String;
    }
    return joined;
}

void testLayoutStyle() {
    FakeStyleMenuHost *host = [[FakeStyleMenuHost alloc] init];
    SimPlaylistStyleMenu *styleMenu = [[SimPlaylistStyleMenu alloc] initWithHost:host];
    const struct {
        DisplayStyle style;
        const char *enabled;
    } layouts[] = {
        {kDisplayStyleList, "Above tracks | Album art aligned | Inline (no header row) | Under album art"},
        {kDisplayStyleRows, "With Group Headers | Without Group Headers"},
        {kDisplayStyleGrid, "Small Tiles | Medium Tiles | Large Tiles"},
    };
    for (const auto &layout : layouts) {
        g_context = std::string("layout style: ") + displayStyleSectionTitle(layout.style);
        host->_layoutStyle = layout.style;
        // The host folds its layout style into the settings (withLayoutStyle): the stored style is another.
        host->_settings = SimPlaylistSettings{};
        host->_settings.displayStyle = layout.style;
        host->_settings.headerStyle = 2;
        host->_settings.rowsGroupHeaders = 0;
        host->_settings.gridTileSize = 2;
        for (NSMenu *menu : {[styleMenu standaloneMenu], [styleMenu displayStyleItem].submenu}) {
            CHECK_STR(titlesOf(menu), std::string("Set by the layout | - | ") + kExpectedTitles,
                      "the title and a separator above the same sections");
            NSMenuItem *title = menu.itemArray.firstObject;
            CHECK(!title.enabled && title.action == nullptr && title.representedObject == nil && title.indentationLevel == 0,
                  "the title is disabled, with no action, flush left");
            CHECK_STR(enabledOptionsOf(menu), layout.enabled, "that style's options alone enabled");
            const char *checked = layout.style == kDisplayStyleList   ? "Inline (no header row)"
                                  : layout.style == kDisplayStyleRows ? "Without Group Headers"
                                                                      : "Large Tiles";
            CHECK_STR(checkedOf(menu), checked, "the check mark on the option the settings show, in the layout's style");
            std::size_t options = 0;
            for (NSMenuItem *item : optionsOf(menu)) {
                const DisplayStyleChoice &choice = kDisplayStyleChoices[[item.representedObject integerValue]];
                CHECK(item.enabled == (choice.style == layout.style), "an option is enabled exactly in the layout's style");
                CHECK(item.target == styleMenu && item.action == @selector(choiceItemClicked:), "every option keeps its action");
                options++;
            }
            CHECK_EQ(options, kDisplayStyleChoiceCount, "every choice still there");
        }
    }

    g_context = "layout style: an enabled option commits";
    host->_layoutStyle = kDisplayStyleGrid;
    host->_commits.clear();
    NSMenu *menu = [styleMenu standaloneMenu];
    NSMenuItem *small = optionsOf(menu)[6];
    [menu performActionForItemAtIndex:[menu indexOfItem:small]];
    CHECK_EQ(host->_commits.size(), 1, "the host told once");
    if (!host->_commits.empty()) CHECK_EQ(host->_commits[0], 6, "Small Tiles");

    g_context = "layout style: no live preview";
    host->_preview.clear();
    const std::vector<NSMenuItem *> options = optionsOf(menu);
    [styleMenu menuWillOpen:menu];
    [styleMenu menu:menu willHighlightItem:options[7]];
    CHECK(![styleMenu flushPendingPreview], "nothing waiting to be flushed");
    [styleMenu menu:menu willHighlightItem:options[0]];
    spin(0.2);
    [styleMenu menuDidClose:menu];
    [styleMenu menuTrackingDidReturn];
    spin(0.2);
    CHECK_STR(joined(host->_preview), "", "no begin, preview, revert or end");

    g_context = "layout style: a value that isn't a style";
    for (NSInteger value : {-1L, 3L, 99L, -7L}) {
        host->_layoutStyle = value;
        host->_settings = SimPlaylistSettings{};
        host->_preview.clear();
        NSMenu *plain = [styleMenu standaloneMenu];
        CHECK_STR(titlesOf(plain), kExpectedTitles, "the menu as without one");
        CHECK_EQ(optionsOf(plain).size(), kDisplayStyleChoiceCount, "every option");
        CHECK_STR(enabledOptionsOf(plain).substr(0, 12), "Above tracks", "every option enabled, from the first");
        bool allEnabled = true;
        for (NSMenuItem *item : optionsOf(plain)) allEnabled = allEnabled && item.enabled;
        CHECK(allEnabled, "every option enabled");
        [styleMenu menuWillOpen:plain];
        CHECK_STR(joined(host->_preview), "begin", "and its live preview");
        [styleMenu menuDidClose:plain];
        spin(0.05);
    }
}

// The item with that title, or nil.
NSMenuItem *itemTitled(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title isEqualToString:title]) return item;
    }
    return nil;
}

// A panel showing a linked playlist or the search view (display-profiles design A.5, answer 4): the kind's title, then
// "Same as Playlists" as an option with its own index, then the sections; one check mark; its choice and highlight go to
// the host like any option's.
void testKindPanel() {
    FakeStyleMenuHost *host = [[FakeStyleMenuHost alloc] init];
    SimPlaylistStyleMenu *styleMenu = [[SimPlaylistStyleMenu alloc] initWithHost:host];
    host->_kindTitle = @"Linked playlists";
    host->_settings = SimPlaylistSettings{};
    host->_settings.displayStyle = kDisplayStyleRows;
    host->_settings.rowsGroupHeaders = 1;

    g_context = "kind panel: the items";
    for (NSMenu *menu : {[styleMenu standaloneMenu], [styleMenu displayStyleItem].submenu}) {
        CHECK_STR(titlesOf(menu), std::string("Linked playlists | Same as Playlists | - | ") + kExpectedTitles,
                  "the kind's title and Same as Playlists above the same sections");
        NSMenuItem *title = menu.itemArray[0];
        CHECK(!title.enabled && title.action == nullptr && title.representedObject == nil && title.indentationLevel == 0,
              "the title is disabled, with no action, flush left");
        NSMenuItem *sameAs = menu.itemArray[1];
        CHECK(sameAs.enabled && sameAs.target == styleMenu && sameAs.action == @selector(choiceItemClicked:),
              "Same as Playlists is an option");
        CHECK([sameAs.representedObject isKindOfClass:[NSNumber class]] &&
                  [sameAs.representedObject integerValue] == kStyleChoiceSameAsPlaylists,
              "with its own index, one past the table");
        CHECK_EQ(sameAs.indentationLevel, 1, "indented under the title");
        CHECK_STR(checkedOf(menu), "With Group Headers", "the kind's own style: the option it shows");
        bool allEnabled = true;
        for (NSMenuItem *item : optionsOf(menu)) allEnabled = allEnabled && item.enabled;
        CHECK(allEnabled, "every option enabled");
    }
    host->_kindTitle = @"Search view";
    CHECK_STR(titlesOf([styleMenu standaloneMenu]), std::string("Search view | Same as Playlists | - | ") + kExpectedTitles,
              "the search view's title");

    g_context = "kind panel: following";
    host->_follows = YES;
    host->_settings = SimPlaylistSettings{};  // Main's List, Above tracks
    CHECK_STR(checkedOf([styleMenu standaloneMenu]), "Same as Playlists", "the check mark on Same as Playlists alone");
    host->_settings.albumColors = true;
    CHECK_STR(checkedOf([styleMenu standaloneMenu]), "Same as Playlists | Album Colors (Experimental)", "and the toggle");
    host->_settings.albumColors = false;

    g_context = "kind panel: Same as Playlists commits and previews";
    host->_commits.clear();
    NSMenu *menu = [styleMenu standaloneMenu];
    NSMenuItem *sameAs = itemTitled(menu, SimPlaylistStyleMenuSameAsTitle);
    [menu performActionForItemAtIndex:[menu indexOfItem:sameAs]];
    CHECK_EQ(host->_commits.size(), 1, "the host told once");
    if (!host->_commits.empty()) CHECK_EQ(host->_commits[0], kStyleChoiceSameAsPlaylists, "with its index");
    host->_preview.clear();
    menu = [styleMenu standaloneMenu];
    [styleMenu menuWillOpen:menu];
    [styleMenu menu:menu willHighlightItem:itemTitled(menu, SimPlaylistStyleMenuSameAsTitle)];
    [styleMenu flushPendingPreview];
    [styleMenu menu:menu willHighlightItem:itemTitled(menu, @"Medium Tiles")];
    [styleMenu flushPendingPreview];
    [styleMenu menu:menu willHighlightItem:menu.itemArray[0]];
    [styleMenu flushPendingPreview];
    CHECK_STR(joined(host->_preview),
              "begin, preview " + std::to_string((long)kStyleChoiceSameAsPlaylists) + ", preview 7, preview -1",
              "Same as Playlists previewed by its index, an option by its own, the title as the stored settings");
    [styleMenu menuDidClose:menu];
    [styleMenu menuTrackingDidReturn];
    spin(0.05);

    g_context = "kind panel: jl_style wins";
    host->_layoutStyle = kDisplayStyleGrid;
    CHECK_STR(titlesOf([styleMenu standaloneMenu]), std::string("Set by the layout | - | ") + kExpectedTitles,
              "the layout's menu, no kind title or Same as Playlists");
    host->_layoutStyle = -1;
    host->_kindTitle = nil;
    host->_follows = NO;
    CHECK_STR(titlesOf([styleMenu standaloneMenu]), kExpectedTitles, "Main: as before");
    host->_kindTitle = @"";
    CHECK_STR(titlesOf([styleMenu standaloneMenu]), kExpectedTitles, "an empty title: as Main");
}

void testAlbumColorsToggle() {
    FakeStyleMenuHost *host = [[FakeStyleMenuHost alloc] init];
    SimPlaylistStyleMenu *styleMenu = [[SimPlaylistStyleMenu alloc] initWithHost:host];

    g_context = "album colors: off, chosen";
    NSMenu *menu = [styleMenu standaloneMenu];
    NSMenuItem *toggle = itemTitled(menu, SimPlaylistStyleMenuAlbumColorsTitle);
    CHECK(toggle != nil, "in the menu");
    NSMenuItem *before = [menu itemAtIndex:[menu indexOfItem:toggle] - 1];
    CHECK(before.isSeparatorItem, "after a separator");
    [menu performActionForItemAtIndex:[menu indexOfItem:toggle]];
    CHECK_EQ(host->_albumColors.size(), 1, "the host told once");
    if (!host->_albumColors.empty()) CHECK(host->_albumColors[0], "to turn them on");
    CHECK_EQ(host->_commits.size(), 0, "no style choice committed");

    g_context = "album colors: on, chosen";
    host->_settings.albumColors = true;
    host->_albumColors.clear();
    NSMenu *submenu = [styleMenu displayStyleItem].submenu;
    NSMenuItem *checked = itemTitled(submenu, SimPlaylistStyleMenuAlbumColorsTitle);
    CHECK(checked.state == NSControlStateValueOn, "checked in the submenu");
    [submenu performActionForItemAtIndex:[submenu indexOfItem:checked]];
    CHECK_EQ(host->_albumColors.size(), 1, "the host told once");
    if (!host->_albumColors.empty()) CHECK(!host->_albumColors[0], "to turn them off");

    g_context = "album colors: no choice to the preview";
    host->_preview.clear();
    menu = [styleMenu standaloneMenu];
    toggle = itemTitled(menu, SimPlaylistStyleMenuAlbumColorsTitle);
    [styleMenu menuWillOpen:menu];
    [styleMenu menu:menu willHighlightItem:toggle];
    [styleMenu flushPendingPreview];
    CHECK_STR(joined(host->_preview), "begin, preview -1", "resting on it previews the stored settings");

    g_context = "album colors: chosen after the close";
    host->_preview.clear();
    host->_albumColors.clear();
    const std::vector<NSMenuItem *> options = optionsOf(menu);
    [styleMenu menu:menu willHighlightItem:options[5]];
    [styleMenu menuDidClose:menu];
    [menu performActionForItemAtIndex:[menu indexOfItem:toggle]];
    spin(0.2);
    CHECK_STR(joined(host->_preview), "revert", "the highlight dropped, and the revert still comes");
    CHECK_EQ(host->_albumColors.size(), 1, "the toggle told");

    g_context = "album colors: with a layout style";
    host->_layoutStyle = kDisplayStyleRows;
    host->_settings = SimPlaylistSettings{};
    host->_settings.displayStyle = kDisplayStyleRows;
    host->_settings.albumColors = true;
    menu = [styleMenu standaloneMenu];
    toggle = itemTitled(menu, SimPlaylistStyleMenuAlbumColorsTitle);
    CHECK(toggle.enabled && toggle.state == NSControlStateValueOn, "enabled and checked: album colors aren't a style");
    host->_albumColors.clear();
    [menu performActionForItemAtIndex:[menu indexOfItem:toggle]];
    CHECK(host->_albumColors.size() == 1 && !host->_albumColors[0], "and it tells the host");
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
        testDelegate();
        testDebounce();
        testCloseAndRevert();
        testEndAfterReturn();
        testLayoutStyle();
        testAlbumColorsToggle();
        testKindPanel();
    }
    TEST_MAIN_END();
}
