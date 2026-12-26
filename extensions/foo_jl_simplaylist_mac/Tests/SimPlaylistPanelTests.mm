//
//  SimPlaylistPanelTests.mm
//  foo_simplaylist_mac
//
//  A whole panel over the test's own foobar2000 (PanelFixture.h): in what order a settings change and an adopted style reach
//  its parts, what follows the selection, what a role panel says and makes, its menus, the tag field, Find, the links, and
//  its end.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/UI/SimPlaylistController.mm src/UI/SimPlaylistController+Binding.mm src/UI/SimPlaylistPanels.mm src/UI/SimPlaylistController+Find.mm
// TEST_DEPS: src/UI/SimPlaylistController+HeaderSort.mm src/UI/SimPlaylistController+Links.mm src/UI/SimPlaylistController+Status.mm
// TEST_DEPS: src/UI/SimPlaylistController+Styles.mm src/UI/SimPlaylistController+TagEdit.mm
// TEST_DEPS: src/UI/SimPlaylistColumnsController.mm src/UI/SimPlaylistContextMenu.mm src/UI/SimPlaylistHostCommands.mm src/UI/SimPlaylistFindBar.mm
// TEST_DEPS: src/UI/SimPlaylistHeaderBar.mm src/UI/SimPlaylistPanelSide.mm
// TEST_DEPS: src/UI/SimPlaylistRoleBand.mm src/UI/SimPlaylistRowProvider.mm src/UI/SimPlaylistStatusPill.mm
// TEST_DEPS: src/UI/SimPlaylistStatusPopover.mm src/UI/SimPlaylistStyleMenu.mm src/UI/SimPlaylistTrackMenu.mm
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm src/UI/SimPlaylistTagField.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm src/UI/AlbumArtPlaceholder.mm
// TEST_DEPS: src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm src/Core/DecorationStore.mm
// TEST_DEPS: src/Core/GroupLists.mm src/Core/SimPlaylistNotifications.mm src/Core/ColumnMigration.mm
// TEST_DEPS: src/Core/ColumnDefinition.mm src/Core/ColumnDefinitionStore.mm src/Core/GroupPreset.mm src/Core/GroupPresetStore.mm
// TEST_DEPS: src/Core/PlaylistCommands.mm src/Integration/HostServices.mm src/Integration/SimPlaylistSettingsLoader.mm
// TEST_DEPS: src/Integration/DragSourceBuilder.mm src/Integration/GroupDetectionService.mm src/Integration/LayoutCache.mm
// TEST_DEPS: src/Integration/PlayRouterService.mm src/Integration/PlaylistCallbacks.mm ../../core/simplaylist/fb2k/OpenPanels.cpp src/Integration/PlaylistFindIndex.mm
// TEST_DEPS: src/Integration/PlaylistKindsService.mm src/Integration/SdkPlaylistHost.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/BrowsingVerbs.cpp ../../core/simplaylist/fb2k/ColumnProviders.cpp ../../core/simplaylist/fb2k/ColumnTexts.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/ConfigAnchorStore.cpp ../../core/simplaylist/fb2k/ConfigStore.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/FindIndex.cpp ../../core/simplaylist/fb2k/LayoutDetection.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelCallbacks.cpp ../../core/simplaylist/fb2k/PanelSelection.cpp ../../core/simplaylist/fb2k/PanelTrackMenu.cpp ../../core/simplaylist/fb2k/RowDecorators.cpp ../../core/simplaylist/fb2k/TrackLinks.cpp ../../core/simplaylist/fb2k/ProfileLayouts.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/RowSources.cpp ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/SdkKindsHost.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/SdkPlaylists.cpp ../../core/simplaylist/fb2k/TagRead.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/TagWriter.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/LocalCorpus.cpp ../../core/simplaylist/fb2k/TrackImport.cpp
// TEST_FRAMEWORKS: AppKit QuartzCore
//

#import "PanelFixture.h"
#import "../src/Core/ColumnDefinition.h"
#include "../src/Integration/HostServices.h"
#include "../src/Integration/PlaylistKindsService.h"
#include "simplaylist/PlaylistChangeFlush.h"
#include "simplaylist/fb2k/RowDecorators.h"
#include "simplaylist/fb2k/TrackLinks.h"
#import "../src/UI/SimPlaylistContextMenu.h"
#import "../src/UI/SimPlaylistController+Binding.h"
#import "../src/UI/SimPlaylistController+Find.h"
#import "../src/UI/SimPlaylistController+Links.h"
#import "../src/UI/SimPlaylistController+Styles.h"
#import "../src/UI/SimPlaylistFindBar.h"
#import "../src/UI/SimPlaylistMenuSearch.h"
#import "../src/UI/SimPlaylistRoleBand.h"
#import "../src/UI/SimPlaylistRowProvider.h"
#import "../src/UI/SimPlaylistStyleMenu.h"
#import "../src/UI/SimPlaylistView+Edit.h"

@interface SimPlaylistView (PanelTest)
- (void)edit_open:(SimPlaylistTagEdit *)edit at:(jl::simplaylist::TextPlace)place;
@end

using namespace panel_fixture;
using simplaylist::PlaylistRef;
using jl::simplaylist::PanelRole;

// --- What reaches a panel's parts, in order ---

static bool g_tracing = false;
static void trace(const std::string &line) { if (g_tracing) note(line); }
template <class Block>
static IMP replace(Class cls, SEL name, Block (^with)(IMP before)) {
    Method method = class_getInstanceMethod(cls, name);
    IMP before = method_getImplementation(method);
    return method_setImplementation(method, imp_implementationWithBlock(with(before)));
}
static void traceParts() {
    Class columns = [SimPlaylistColumnsController class], view = [SimPlaylistView class], header = [SimPlaylistHeaderBar class];
    typedef void (^OnBool)(id, BOOL);
    replace<OnBool>(columns, @selector(setGroupColumnHidden:), ^OnBool(IMP before) {
        return ^(id self, BOOL on) {
            trace(on ? "group column hidden" : "group column shown");
            ((void (*)(id, SEL, BOOL))before)(self, @selector(setGroupColumnHidden:), on);
        };
    });
    replace<OnBool>(columns, @selector(setGroupColumnHiddenDeferringPost:), ^OnBool(IMP before) {
        return ^(id self, BOOL on) {
            trace(on ? "group column hidden, told later" : "group column shown, told later");
            ((void (*)(id, SEL, BOOL))before)(self, @selector(setGroupColumnHiddenDeferringPost:), on);
        };
    });
    replace<OnBool>(columns, @selector(loadRowsColumnsReadOnly:), ^OnBool(IMP before) {
        return ^(id self, BOOL on) {
            trace(on ? "Rows columns read" : "Rows columns loaded");
            ((void (*)(id, SEL, BOOL))before)(self, @selector(loadRowsColumnsReadOnly:), on);
        };
    });
    replace<OnBool>(header, @selector(setHidden:), ^OnBool(IMP before) {
        return ^(id self, BOOL on) {
            trace(on ? "header hidden" : "header shown");
            ((void (*)(id, SEL, BOOL))before)(self, @selector(setHidden:), on);
        };
    });
    typedef BOOL (^OnAnchor)(id, NSInteger *, double *);
    replace<OnAnchor>(view, @selector(anchorIndex:offset:), ^OnAnchor(IMP before) {
        return ^BOOL(id self, NSInteger *index, double *offset) {
            trace("anchor read");
            return ((BOOL (*)(id, SEL, NSInteger *, double *))before)(self, @selector(anchorIndex:offset:), index, offset);
        };
    });
    typedef void (^OnScroll)(id, NSInteger, CGFloat);
    replace<OnScroll>(view, @selector(scrollToPlaylistIndex:pixelOffset:), ^OnScroll(IMP before) {
        return ^(id self, NSInteger index, CGFloat offset) {
            trace("scroll to " + std::to_string(index) + " at " + std::to_string((int)offset));
            ((void (*)(id, SEL, NSInteger, CGFloat))before)(self, @selector(scrollToPlaylistIndex:pixelOffset:), index, offset);
        };
    });
    typedef void (^OnReload)(id);
    replace<OnReload>(view, @selector(reloadData), ^OnReload(IMP before) {
        return ^(id self) {
            trace("reload");
            ((void (*)(id, SEL))before)(self, @selector(reloadData));
        };
    });
}
static void settingsChanged() {
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
}
static void showStyle(int64_t style) {
    storeNumber("display_style", style);
    settingsChanged();
}
static double topOf(const Panel &p) { return NSMinY(p.scroll().contentView.bounds); }
static void scrollTo(const Panel &p, double y) {
    NSClipView *clip = p.scroll().contentView;
    [clip scrollToPoint:NSMakePoint(0, y)];
    [p.scroll() reflectScrolledClipView:clip];
}

static void testSettings() {
    addPlaylist("A", 300);
    traceParts();
    g_tracing = true;
    Panel p;
    std::erase_if(g_log, [](const std::string &line) { return line.starts_with("art "); });
    EXPECT("a panel made",
           {"header shown", "group column shown", "header hidden", "reload", "header shown", "reload", "reload",
            "header hidden", "reload", "anchor read", "reload", "scroll to 0 at -34", "anchor read", "reload"});
    settingsChanged();
    EXPECT("a change of nothing", {});
    storeNumber("column_header_size", 2);
    settingsChanged();
    EXPECT("a taller header", {"anchor read", "header shown", "reload", "scroll to 0 at -34"});
    showStyle(1);
    EXPECT("Rows",
           {"anchor read", "Rows columns loaded", "group column hidden", "reload", "header hidden", "reload",
            "scroll to 0 at -68", "Rows columns loaded"});
    showStyle(2);
    EXPECT("Grid", {"anchor read", "group column hidden", "header hidden", "reload", "scroll to 0 at -68"});
    showStyle(0);
    EXPECT("List again", {"anchor read", "group column shown", "reload", "header shown", "reload", "scroll to 0 at -34"});
}

static void testAdopt() {
    addPlaylist("A", 60);
    addPlaylist("B", 60);
    const std::string linked = PlaylistRef::fromGuid(state().playlists[1].guid).toString();
    state().config["jl.playlist.kinds"] = linked + " linked:traktor\n";
    simplaylist::startPlaylistKinds();
    settle(0.05);
    storeNumber("linked_display_style", 1);
    Panel p;
    Panel own(@{@"jl_style": @"grid"});
    CHECK_EQ(p.controller.appliedSettings.displayStyle, 0, "List, as playlists are");
    CHECK_EQ(own.controller.appliedSettings.displayStyle, 2, "the layout's own style");
    traceParts();
    g_tracing = true;
    g_log.clear();
    state().active = 1;
    [p.controller handlePlaylistSwitched];
    EXPECT("a linked playlist's style is there before its rows",
           {"anchor read", "anchor read", "art 1:", "Rows columns loaded", "group column hidden, told later", "reload",
            "header hidden", "reload", "reload"});
    CHECK_EQ(p.controller.appliedSettings.displayStyle, 1, "Rows");
    CHECK(p.header().hidden, "with no header");
    p.settled();
    state().active = 0;
    g_log.clear();
    [p.controller handlePlaylistSwitched];
    EXPECT("and goes with it",
           {"anchor read", "anchor read", "art 1:", "group column shown, told later", "reload", "header shown", "reload",
            "scroll to 0 at -34", "reload"});
    p.settled();
    g_tracing = false;
    state().active = 1;
    [own.controller handlePlaylistSwitched];
    CHECK_EQ(own.controller.appliedSettings.displayStyle, 2, "a panel whose layout has a style keeps it");
}

static void testPin() {
    addPlaylist("A", 300);
    Panel p;
    scrollTo(p, 2010);
    showStyle(1);
    const double rows = topOf(p);
    showStyle(2);
    showStyle(0);
    CHECK_DOUBLE_EQ(topOf(p), 2010, "round the styles and back at the same place");
    showStyle(1);
    CHECK_DOUBLE_EQ(topOf(p), rows, "and in Rows too");
    scrollTo(p, rows + 500);
    showStyle(0);
    CHECK(fabs(topOf(p) - 2010) > 100, "a scroll in between counts");

    scrollTo(p, 2010);
    showStyle(1);
    storeNumber("show_first_subgroup_header", simplaylist::loadSettings().showFirstSubgroup ? 0 : 1);
    settingsChanged();
    p.settled();
    showStyle(0);
    CHECK_DOUBLE_EQ(topOf(p), 1998, "and so does another grouping");
}

static void holderLines(const char *what, Lines want, int line) {
    Lines got;
    for (std::string &one : std::exchange(state().log, {})) if (one.starts_with("holder")) got.push_back(std::move(one));
    g_log = got;
    expectLines(want, what, __FILE__, line);
}
#define EXPECT_HOLDERS(what, ...) holderLines(what, Lines __VA_ARGS__, __LINE__)
static NSString *guidOf(size_t playlist) {
    return @(("guid:{" + PlaylistRef::fromGuid(state().playlists[playlist].guid).toString() + "}").c_str());
}

static void testHolder() {
    addPlaylist("A", 6);
    addPlaylist("B", 6);
    Panel a;
    EXPECT_HOLDERS("a panel on the active playlist tracks", {"holder 1 tracks"});
    [a.controller handlePlaybackNewTrack];
    EXPECT_HOLDERS("a new track", {"holder 1 tracks again"});
    [a.window makeFirstResponder:a.view()];
    EXPECT_HOLDERS("its focus", {});
    Panel b(@{@"jl_bind": guidOf(1)});
    EXPECT_HOLDERS("a panel of its own playlist takes none", {});
    [b.window makeFirstResponder:b.view()];
    EXPECT_HOLDERS("until it has the focus: its own tracks, and the other lets go",
                   {"holder 2 sets nothing", "holder 1 goes"});
    state().playlists[1].selected[2] = true;
    [b.controller handleSelectionChangedInPlaylist:PlaylistRef::fromGuid(state().playlists[1].guid) bound:YES];
    EXPECT_HOLDERS("its selection", {"holder 2 sets /music/B/2"});
    [b.controller handlePlaybackNewTrack];
    EXPECT_HOLDERS("a new track", {"holder 2 sets /music/B/2"});
    [a.window makeFirstResponder:nil];
    [a.window makeFirstResponder:a.view()];
    EXPECT_HOLDERS("the other's focus takes it back anew", {"holder 4 tracks", "holder 3 goes"});
}

// --- Role panels ---

static SimPlaylistRoleBand *bandOf(const Panel &p) { return p.part<SimPlaylistRoleBand>("_band"); }
static std::string said(const Panel &p) {
    SimPlaylistRoleBand *band = bandOf(p);
    return std::string(band.text.UTF8String ?: "") + (band.button.hidden ? "" : std::string(" [") + band.button.title.UTF8String + "]");
}
static void browsingOn() {
    state().numbers["jl.browsing.enabled"] = 1;
    simplaylist::startPlayRouter();
    settle(0.05);
    CHECK(simplaylist::browsingOn(), "Browsing is on");
}
static size_t indexNamed(const std::string &name) {
    for (size_t i = 0; i < state().playlists.size(); i++) if (state().playlists[i].name == name) return i;
    return SIZE_MAX;
}

static void testRole() {
    addPlaylist("A", 6);
    Panel early(@{@"jl_bind": @"role:browser"});
    CHECK_STR(said(early), "", "before Browsing is applied");
    simplaylist::startPlayRouter();
    settle(0.05);
    CHECK_STR(said(early), "Browsing is off [Turn On…]", "Browsing off");
    CHECK_EQ(indexNamed("Browser"), SIZE_MAX, "none made");
    CHECK(simplaylist::storeBrowsingMode(1), "turned on");
    settle(0.05);
    const size_t browser = indexNamed("Browser");
    CHECK(browser != SIZE_MAX, "the Browser is made");
    CHECK_STR(said(early), "Browser", "the Browser");
    CHECK([early.view().delegate playlistViewTakesMovesAsCopies:early.view()], "a drop there copies");
    CHECK(simplaylist::showTracksAt(0, {1, 2}), "a Show");
    settle(0.05);
    [early.controller handlePlaylistSetChanged];
    [early.controller refreshBand];
    CHECK_STR(said(early), "Browser · A [Save as Playlist]", "with its list");
    [bandOf(early).button performClick:nil];
    CHECK_STR(said(early), "Saved as A", "saved");
    CHECK(indexNamed("A") == 0 && state().playlists.size() == 3, "a playlist of its own");
    CHECK(waitFor([&] { return said(early).find("Saved") == std::string::npos; }), "for a moment");

    state().playlists.erase(state().playlists.begin() + (long)browser);
    [early.controller handlePlaylistSetChanged];
    [early.controller refreshBand];
    CHECK_STR(said(early), "Browser was removed [Create]", "removed");
    Panel late(@{@"jl_bind": @"role:browser"});
    settle(0.05);
    CHECK_EQ(indexNamed("Browser"), SIZE_MAX, "another panel doesn't make it again");
    [bandOf(early).button performClick:nil];
    CHECK(indexNamed("Browser") != SIZE_MAX, "Create does");
    CHECK_STR(said(early), "Browser", "there again");

    Panel ensuring(@{@"jl_bind": @"role:nowplaying"});
    CHECK(indexNamed("Now Playing") == SIZE_MAX, "Now Playing isn't made while a panel loads");
    CHECK_STR(said(ensuring), "", "it says so");
    settle(0.05);
    CHECK_STR(said(ensuring), "Now Playing", "a turn later it is there or not");
    CHECK(![ensuring.view().delegate playlistViewTakesMovesAsCopies:ensuring.view()], "a drop there moves");

    Panel plain;
    CHECK(![plain.view().delegate playlistViewTakesMovesAsCopies:plain.view()], "and in a panel on the active playlist");
    Panel lost(@{@"jl_bind": @"guid:{11111111-2222-3333-4444-555555555555}"});
    CHECK_STR(said(lost), "Playlist not found", "a playlist that is gone");
    Panel own(@{@"jl_bind": guidOf(0)});
    CHECK_STR(said(own), "A", "a playlist by its name");
}

// --- Menus ---

static void listMenu(NSMenu *menu, const std::string &indent, Lines &out) {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.isSeparatorItem) {
            out.push_back(indent + "-");
            continue;
        }
        std::string line = indent + (item.title.UTF8String ?: "");
        if (item.state == NSControlStateValueOn) line += " (on)";
        if (!item.enabled) line += " (off)";
        if (item.keyEquivalent.length) line += " <key>";
        out.push_back(line);
        if (item.submenu && item.submenu.itemArray.count < 12) listMenu(item.submenu, indent + "  ", out);
    }
}
static Lines linesOf(NSMenu *menu) {
    Lines out;
    listMenu(menu, "", out);
    return out;
}
static NSMenuItem *itemNamed(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title isEqualToString:title]) return item;
        if (NSMenuItem *found = item.submenu ? itemNamed(item.submenu, title) : nil) return found;
    }
    return nil;
}
static void choose(NSMenuItem *item) { [NSApp sendAction:item.action to:item.target from:item]; }

static void testMenus() {
    addPlaylist("A", 6);
    Panel p;
    state().log.clear();
    g_onMenu = [](NSMenu *) { note("open"); };
    [p.view().delegate playlistView:p.view() contextMenuForIndices:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 2)] clickedIndex:1 atPoint:NSMakePoint(5, 60)];
    EXPECT("the covers planned at the panel's first layout, then the menu",
           {"art 1: o:/music/A/0#0#128 o:/music/A/3#0#128", "open"});
    g_log = linesOf(g_menu);
    EXPECT("the track menu",
           {"Reload Info", "Remove", "-", "Sort Selection", "  Sort by disc and track number", "  Sort by...",
            "  Randomize", "  Reverse", "  Sort by album", "  Sort by artist", "  Sort by file path", "  Sort by title",
            "  Sort by track number", "Display Style", "-", "-", "Focus Playing Now (off)"});
    EXPECT_HOST("made for the selection", {"track menu for /music/A/1 /music/A/2"});
    choose(itemNamed(g_menu, @"Focus Playing Now"));
    EXPECT_HOST("nothing plays", {});
    state().playingPlaylist = 0;
    state().playingItem = 4;
    g_menu = nil;
    g_onCall = [](const std::string &call) {
        if (call == "get_playing_item_location") state().log.push_back(call);
    };
    [p.view().delegate playlistView:p.view() contextMenuForIndices:[NSIndexSet indexSetWithIndex:1] clickedIndex:1 atPoint:NSMakePoint(5, 60)];
    g_onCall = nullptr;
    EXPECT_HOST("where the playing track is comes after the host's own commands",
                {"track menu for /music/A/1", "get_playing_item_location"});
    CHECK(itemNamed(g_menu, @"Focus Playing Now").enabled, "one plays");
    state().log.clear();
    choose(itemNamed(g_menu, @"Focus Playing Now"));
    EXPECT_HOST("focus, then selection", {"focus 4", "select 000010"});
    [p.view() selectAndFocusPlaylistIndex:1];
    state().log.clear();
    choose(itemNamed(g_menu, @"Remove"));
    EXPECT_HOST("Remove", {"select 010000", "undo point", "remove 1", "focus 1", "select 01000"});

    g_log = linesOf([p.part<SimPlaylistStyleMenu>("_styleMenu") standaloneMenu]);
    EXPECT("the style menu",
           {"List (Classic SimPlaylist) (off)", "Above tracks (on)", "Album art aligned", "Inline (no header row)",
            "Under album art", "-", "Rows (Experimental) (off)", "With Group Headers", "Without Group Headers", "-",
            "Grid (Prototype) (off)", "Small Tiles", "Medium Tiles", "Large Tiles", "-", "Album Colors (Experimental)"});
    g_menu = nil;
    [p.view().delegate playlistView:p.view() contextMenuForIndices:[NSIndexSet indexSet] clickedIndex:-1 atPoint:NSMakePoint(5, 390)];
    CHECK(g_menu == nil, "no menu for no tracks in List");
    showStyle(2);
    [p.view().delegate playlistView:p.view() contextMenuForIndices:[NSIndexSet indexSet] clickedIndex:-1 atPoint:NSMakePoint(5, 390)];
    CHECK(g_menu != nil, "the style menu where there is no header");
}

@interface FakeSearch : NSView <SimPlaylistSearchFieldOwner>
@property (nonatomic) std::string label;
@property (nonatomic) BOOL back;
@end
@implementation FakeSearch
- (NSView *)searchFieldOwnerView { return self; }
- (void)focusField {}
- (BOOL)canGoBackFromBrowser { return self.back; }
- (void)navigateTo:(const BrowserLinks::Navigation &)go {
    note(self.label + " goes to " + go.target.label + " key " + go.target.key + " from " + go.location + (go.fromBrowserPanel ? " in the Browser" : "") +
         (go.provider.empty() ? "" : " of " + go.provider));
}
@end

// The menu for these tracks, clicked on the first.
static NSMenu *trackMenu(const Panel &p, NSRange tracks) {
    g_menu = nil;
    [p.view().delegate playlistView:p.view() contextMenuForIndices:[NSIndexSet indexSetWithIndexesInRange:tracks] clickedIndex:(NSInteger)tracks.location atPoint:NSMakePoint(5, 60)];
    state().log.clear();
    return g_menu;
}
// What "Sort by..." is answered with, and what it showed.
static NSString *g_typed;
static std::string g_prompt;
static void (^g_onPrompt)(void);  // while it is open
static NSModalResponse answerPrompt(NSAlert *alert, SEL) {
    NSTextField *field = (NSTextField *)alert.accessoryView;
    g_prompt = std::string(alert.messageText.UTF8String) + " | " + alert.informativeText.UTF8String + " |";
    for (NSButton *button in alert.buttons) g_prompt += std::string(" ") + button.title.UTF8String;
    g_prompt += std::string(" | ") + field.stringValue.UTF8String;
    if (g_onPrompt) g_onPrompt();
    if (!g_typed) return NSAlertSecondButtonReturn;
    field.stringValue = g_typed;
    return NSAlertFirstButtonReturn;
}

static void testMenuSort() {
    method_setImplementation(class_getInstanceMethod([NSAlert class], @selector(runModal)), (IMP)answerPrompt);
    addPlaylist("A", 4);
    Panel p;
    const auto sort = [&](NSUInteger tracks, NSString *title) {
        NSMenu *menu = trackMenu(p, NSMakeRange(1, tracks));
        choose(itemNamed(itemNamed(menu, tracks > 1 ? @"Sort Selection" : @"Sort").submenu, title));
    };
    sort(1, @"Sort by album");
    EXPECT_HOST("a pattern",
           {"undo point", "sort %album%"});
    sort(2, @"Sort by disc and track number");
    EXPECT_HOST("of the selection",
           {"undo point", "sort $num(%discnumber%,3)$num(%tracknumber%,4) selection"});
    sort(1, @"Randomize");
    EXPECT_HOST("shuffled",
           {"undo point", "sort (random)"});
    sort(1, @"Reverse");
    EXPECT_HOST("reversed",
           {"undo point", "reorder 3 2 1 0"});
    g_typed = nil;
    sort(1, @"Sort by...");
    EXPECT_HOST("the prompt cancelled", {});
    g_log = {g_prompt};
    EXPECT("what it asks",
           {"Sort by | Title formatting pattern, for example %album artist% - %date% - %album% | Sort Cancel | %artist%"});
    g_typed = @" \n\u00a0";
    sort(1, @"Sort by...");
    EXPECT_HOST("answered with nothing", {});
    g_typed = @" %codec%\u00a0\n";
    sort(2, @"Sort by...");
    EXPECT_HOST("answered",
           {"undo point", "sort %codec% selection"});
    g_typed = nil;
    sort(1, @"Sort by...");
    CHECK(g_prompt.ends_with(" | %codec%"), "it is there the next time");
}

static void testMenuPromptOutlived() {
    method_setImplementation(class_getInstanceMethod([NSAlert class], @selector(runModal)), (IMP)answerPrompt);
    addPlaylist("A", 4);
    Panel p;
    g_typed = @"%date%";
    SimPlaylistContextMenu *menu = p.part<SimPlaylistContextMenu>("_contextMenu");
    g_onPrompt = ^{ [menu detach]; };
    choose(itemNamed(itemNamed(trackMenu(p, NSMakeRange(1, 1)), @"Sort").submenu, @"Sort by..."));
    g_onPrompt = nil;
    EXPECT_HOST("nothing is sorted once the panel went", {});
    CHECK_STR(state().config[kPrefix + "last_sort_pattern"], "%date%", "what was typed is kept for the next time");
}

// A provider of the test's own, asked for its commands alone.
struct MenuDecorator final : jl_row_decorator_provider {
    std::vector<jl_context_action> offers;
    void offer(const char *title, uint32_t id, bool enabled) {
        jl_context_action action;
        action.title = title;
        action.action_id = id;
        action.enabled = enabled;
        offers.push_back(action);
    }
    void decorate(metadb_handle_list_cref, pfc::list_t<jl_row_decoration> &) override {}
    bool decorate_group(const jl_group_key &, metadb_handle_list_cref, jl_group_decoration &) override { return false; }
    void context_actions(metadb_handle_list_cref tracks, pfc::list_t<jl_context_action> &out) override {
        note("commands for" + fake_host::pathsOf(tracks));
        for (const jl_context_action &one : offers) out.add_item(one);
    }
    void execute_context_action(uint32_t id, metadb_handle_list_cref tracks) override {
        note("command " + std::to_string(id) + " on" + fake_host::pathsOf(tracks));
    }
    void register_invalidate_callback(jl_decoration_invalidate_callback *) override {}
    void unregister_invalidate_callback(jl_decoration_invalidate_callback *) override {}
};
struct NoAnswers final : simplaylist::DecorationAnswers {
    size_t entryCount() const override { return 0; }
    bool hasEntry(uintptr_t) const override { return false; }
    std::optional<uintptr_t> handle(int64_t) const override { return std::nullopt; }
    void bind(int64_t, uintptr_t) override {}
    void set(uintptr_t, const jl::simplaylist::RowDecorationData &) override {}
    bool isGroupResolved(int64_t) const override { return false; }
    void setGroup(int64_t, const std::optional<jl::simplaylist::GroupDecorationData> &) override {}
    void clearBindings() override {}
    void clearGroups() override {}
    void invalidate(const uintptr_t *, size_t) override {}
    void invalidateAll() override {}
};

static void testMenuDecorators() {
    const auto provider = std::make_shared<MenuDecorator>();
    fake_host::services<jl_row_decorator_provider> = {provider};
    NoAnswers answers;
    const auto decorators = simplaylist::RowDecorators::make({simplaylist::hostExecutor(), simplaylist::hostQuitGate(), answers, [] {}});
    g_decorators = true;
    g_rowDecorators = decorators.get();
    fake_host::trackMenu = {{"Properties", 7, 0, {}}};
    addPlaylist("A", 4);
    Panel p;
    const auto lastOf = [](NSMenu *menu, size_t count) {
        Lines lines = linesOf(menu);
        lines.erase(lines.begin(), lines.end() - std::min<ptrdiff_t>((ptrdiff_t)lines.size(), (ptrdiff_t)count));
        return lines;
    };
    g_log.clear();
    NSMenu *menu = trackMenu(p, NSMakeRange(1, 2));
    EXPECT("asked with the menu's tracks", {"commands for /music/A/1 /music/A/2"});
    g_log = lastOf(menu, 5);
    EXPECT("none offers any: no separator of theirs", {"Display Style", "-", "Properties", "-", "Focus Playing Now (off)"});
    provider->offer("Correct", 4000000000u, true);
    provider->offer("Skip", 6, false);
    menu = trackMenu(p, NSMakeRange(1, 2));
    g_log = lastOf(menu, 8);
    EXPECT("after the host's commands and a separator",
           {"Display Style", "-", "Properties", "-", "Correct", "Skip (off)", "-", "Focus Playing Now (off)"});
    choose(itemNamed(menu, @"Correct"));
    EXPECT("run by its provider on the menu's tracks", {"command 4000000000 on /music/A/1 /music/A/2"});
    choose(itemNamed(menu, @"Properties"));
    EXPECT_HOST("the host's stay the host's", {"track menu command 7"});
    g_rowDecorators = nullptr;
}

static void testMenuActions() {
    addPlaylist("A", 4);
    Panel p;
    NSMenu *menu = trackMenu(p, NSMakeRange(1, 2));
    choose(itemNamed(menu, @"Reload Info"));
    EXPECT_HOST("the menu's tracks are read again",
           {"reload info of /music/A/1 /music/A/2"});
    menu = trackMenu(p, NSMakeRange(0, 1));
    CHECK(itemNamed(menu, @"Reloading: 0 / 2") && !itemNamed(menu, @"Reloading: 0 / 2").enabled, "said while it goes on");
    fake_host::reloads.at(0)->on_completion(0);
    CHECK(itemNamed(trackMenu(p, NSMakeRange(0, 1)), @"Reloading: 0 / 2") != nil, "to the end of this turn");
    settle(0.05);
    CHECK(!itemNamed(trackMenu(p, NSMakeRange(0, 1)), @"Reloading: 0 / 2"), "then not");

    browsingOn();
    CHECK(simplaylist::ensureRole(PanelRole::Browser, simplaylist::RoleEnsure::UserAsked).has_value(), "a Browser");
    Panel browser(@{@"jl_bind": @"role:browser"});
    settle(0.05);
    FakeSearch *search = [[FakeSearch alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
    [p.window.contentView addSubview:search];
    simplaylist::registerSearchFieldOwner(search);
    fake_host::tags["/music/A/1"] = {{"date", {"2001-05-06"}}, {"bpm", {"128.0"}}, {"genre", {"House", "Dub", "house"}}};
    jl::simplaylist::search::TrackSource source;
    source.provider = "{P}";
    source.name = "Tide";
    source.has = {SourceRelations::Relation::Album, SourceRelations::Relation::Radio};
    g_sourceOfTrack = [&] { return source; };
    menu = trackMenu(p, NSMakeRange(1, 1));
    g_log = linesOf(menu);
    g_log.resize(std::min<size_t>(g_log.size(), 14));
    EXPECT("where it goes",
           {"Go to Album \"A 0\"", "Go to Album \"A 0\" on Tide", "Go to Artist \"A\"", "Go to", "  Year 2001",
            "  128 BPM", "  -", "  Genre \"House\"", "  Genre \"Dub\"", "Tide Track Radio", "-",
            "Show in Browser <key>", "-", "Reload Info"});
    for (NSString *title in @[@"Go to Album \"A 0\"", @"Go to Album \"A 0\" on Tide", @"Go to Artist \"A\"", @"Tide Track Radio"]) choose(itemNamed(menu, title));
    NSMenu *tags = itemNamed(menu, @"Go to").submenu;
    for (NSMenuItem *item in tags.itemArray) if (!item.separatorItem) choose(item);
    EXPECT("each goes there",
           {" goes to A 0 key A|A 0 from /music/A/1", " goes to A 0 key  from /music/A/1 of {P}",
            " goes to A key A from /music/A/1", " goes to Radio: A track 1 key  from /music/A/1 of {P}",
            " goes to 2001 key 2001 from /music/A/1", " goes to 128 BPM key 128 from /music/A/1",
            " goes to House key house from /music/A/1", " goes to Dub key dub from /music/A/1"});
    source.state = SearchSession::SourceState::SignedOut;
    menu = trackMenu(p, NSMakeRange(1, 2));
    g_log = linesOf(menu);
    g_log.resize(std::min<size_t>(g_log.size(), 14));
    EXPECT("a source signed out, for two",
           {"Go to Album \"A 0\"", "Go to Artist \"A\"", "Go to", "  Year 2001", "  128 BPM", "  -",
            "  Genre \"House\"", "  Genre \"Dub\"", "-", "Show in Browser <key>", "-", "Reload Info", "Remove", "-"});
    CHECK(!itemNamed(trackMenu(p, NSMakeRange(1, 1)), @"Tide Track Radio").enabled, "its radio is off for one");
    [p.view() selectAndFocusPlaylistIndex:1];
    settle(0.05);
    state().log.clear();
    choose(itemNamed(menu, @"Show in Browser"));
    EXPECT_HOST("the selection shown in the Browser",
           {"undo point", "clear 1", "insert 1 at 0"});
    fake_host::trackMenu = {{"Properties", 7, 0, {}}, {"", 0, 0, {}}, {"More", 0, 0, {{"Deeper", 8, 0, {}}}}};
    menu = trackMenu(p, NSMakeRange(3, 1));
    g_log = linesOf(menu);
    g_log.erase(g_log.begin(), g_log.end() - std::min<ptrdiff_t>((ptrdiff_t)g_log.size(), 8));
    EXPECT("the host's own commands",
           {"Display Style", "-", "Properties", "-", "More", "  Deeper", "-", "Focus Playing Now (off)"});
    choose(itemNamed(menu, @"Properties"));
    EXPECT_HOST("which are the host's to run",
           {"track menu command 7"});
}

// --- The tag field ---

static SimPlaylistTagField *fieldOf(const Panel &p) {
    for (NSView *one in p.view().subviews) if ([one isKindOfClass:[SimPlaylistTagField class]]) return (SimPlaylistTagField *)one;
    return nil;
}
// The track number of track 1, whose file is there to write to.
static SimPlaylistTagField *openField(const Panel &p) {
    [p.window makeFirstResponder:p.view()];
    __block SimPlaylistTagEdit *edit = nil;
    static bool answered;
    answered = false;
    [p.view().delegate playlistView:p.view() prepareTagEditOfColumnId:@"builtin.tracknumber" pattern:@"%tracknumber%" atPlaylistIndex:1 completion:^(SimPlaylistTagEdit *given) {
        edit = given;
        answered = true;
    }];
    CHECK(waitFor([] { return answered; }) && edit, "the tag comes");
    if (!edit) return nil;
    simplaylist::TextPlace place;
    place.index = 1;
    for (NSUInteger i = 0; i < p.columns().columns.count; i++) {
        if ([p.columns().columns[i].identifier isEqualToString:@"builtin.tracknumber"]) place.place = (int)i;
    }
    [p.view() edit_open:edit at:place];
    return fieldOf(p);
}
static void typeIn(SimPlaylistTagField *field, NSString *typed) { field.currentEditor.string = typed; }
static BOOL command(const Panel &p, SimPlaylistTagField *field, SEL what) {
    return [(id<NSTextFieldDelegate>)p.view() control:field textView:(NSTextView *)field.currentEditor doCommandBySelector:what];
}
static Lines writes() {
    Lines out;
    for (std::string &one : std::exchange(state().log, {})) if (one.starts_with("write tags")) out.push_back(one.substr(0, 13));
    return out;
}
#define EXPECT_WRITES(what, ...) (g_log = writes(), EXPECT(what, __VA_ARGS__))

static void testTagField() {
    addPlaylist("A", 6);
    const std::string path = state().profile + "/one";
    fclose(fopen(path.c_str() + strlen("file://"), "w"));
    fake_host::Track track = state().playlists[0].items[1]->track;
    track.path = path;
    track.texts["%tracknumber%"] = "3";
    fake_host::tags[path] = {{"tracknumber", {"3"}}};
    state().playlists[0].items[1] = std::make_shared<metadb_handle>(track);
    Panel p;
    p.draw();

    SimPlaylistTagField *field = openField(p);
    CHECK(field && field.hasFocus && [field.stringValue isEqualToString:@"3"], "the field holds the tag and has the focus");
    if (!field) return;
    typeIn(field, @"4");
    CHECK(command(p, field, @selector(cancelOperation:)), "Escape");
    CHECK(fieldOf(p) == nil && p.window.firstResponder == p.view(), "closes to the list");
    settle(0.05);
    EXPECT_WRITES("and saves nothing", {});

    field = openField(p);
    typeIn(field, @"4");
    CHECK(command(p, field, @selector(insertNewline:)), "Return");
    CHECK(fieldOf(p) == nil && p.window.firstResponder == p.view(), "closes to the list");
    settle(0.05);
    EXPECT_WRITES("and saves", {"write tags of"});

    field = openField(p);
    CHECK(command(p, field, @selector(insertNewline:)), "Return with nothing changed");
    settle(0.05);
    EXPECT_WRITES("writes nothing", {});

    field = openField(p);
    typeIn(field, @"4/12");
    g_beeps = 0;
    CHECK(command(p, field, @selector(insertNewline:)), "Return on what can't be saved");
    CHECK(g_beeps == 1 && fieldOf(p) == field && field.hasFocus, "beeps, and the field stays");
    EXPECT_WRITES("unsaved", {});
    CHECK(command(p, field, @selector(insertTab:)) && fieldOf(p) == field, "Tab does nothing");
    typeIn(field, @"5");
    [p.window makeFirstResponder:p.view()];
    EXPECT_WRITES("the focus gone: not in that turn", {});
    settle(0.05);
    CHECK(fieldOf(p) == nil, "the field closes");
    EXPECT_WRITES("and saves", {"write tags of"});

    field = openField(p);
    typeIn(field, @"6");
    [p.view() closeTagEdit];
    settle(0.05);
    CHECK(fieldOf(p) == nil, "closed from outside, as at quit");
    EXPECT_WRITES("saves nothing", {});
}

// --- Find ---

static void testFind() {
    addPlaylist("A", 60);
    for (const auto &item : state().playlists[0].items) fake_host::tags[item->get_path()] = {{"title", {item->track.texts.at("%title%")}}};
    Panel p;
    [p.controller findOpen];
    SimPlaylistFindBar *bar = p.part<SimPlaylistFindBar>("_findBar");
    CHECK(bar && bar.hasFocus, "the bar, with the focus");
    bar.text = @"track 4";
    bar.onTextChanged(@"track 4");
    CHECK(waitFor([&] { return (bool)bar.canStep; }), "found");
    CHECK_STR(std::string(bar.status.UTF8String), "1 of 15", "its place");
    bar.onStep(NO);
    CHECK_STR(std::string(bar.status.UTF8String), "2 of 15", "the next");
    bar.onStep(YES);
    bar.onStep(YES);
    CHECK_STR(std::string(bar.status.UTF8String), "15 of 15", "back round the start");
    const size_t selected = p.view().selectedIndices.count;
    bar.onDone();
    CHECK(p.part<SimPlaylistFindBar>("_findBar") == nil && p.window.firstResponder == p.view(), "Done closes");
    CHECK_EQ(p.view().selectedIndices.count, selected, "and selects nothing");
    [p.controller findOpen];
    bar = p.part<SimPlaylistFindBar>("_findBar");
    CHECK_STR(std::string(bar.text.UTF8String), "track 4", "the words stay");
    CHECK(waitFor([&] { return (bool)bar.canStep; }), "found again");
    state().log.clear();
    bar.onEscape();
    CHECK(p.part<SimPlaylistFindBar>("_findBar") == nil && p.window.firstResponder == p.view(), "Escape closes");
    settle(0.05);
    EXPECT_HOST("and selects the one it is on",
                {"focus 4", "select 000010000000000000000000000000000000000000000000000000000000"});
    g_beeps = 0;
    CHECK(![p.controller findStepBackward:NO] && g_beeps == 0, "no step with no bar");
    [p.controller findOpen];
    bar = p.part<SimPlaylistFindBar>("_findBar");
    bar.onTextChanged(@"nothing like it");
    bar.onStep(NO);
    CHECK_EQ(g_beeps, 1, "a step with none beeps");
}

// --- Links ---

static void testLinks() {
    addPlaylist("A", 6);
    Panel p;
    g_beeps = 0;
    [p.controller navigate:simplaylist::wayTo(BrowserLinks::LinkKind::Artist, "", state().playlists[0].items[1])];
    CHECK_EQ(g_beeps, 1, "no search: a beep");
    browsingOn();
    CHECK(simplaylist::ensureRole(PanelRole::Browser, simplaylist::RoleEnsure::UserAsked).has_value(), "a Browser");
    Panel browser(@{@"jl_bind": @"role:browser"});
    settle(0.05);
    CHECK(![p.view().delegate playlistViewLinksLive:p.view()], "no links with no search");
    FakeSearch *here = [[FakeSearch alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)], *there = [[FakeSearch alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
    here.label = "here";
    there.label = "there";
    [browser.window.contentView addSubview:there];
    simplaylist::registerSearchFieldOwner(there);
    CHECK([p.view().delegate playlistViewLinksLive:p.view()], "links with one");
    g_log.clear();
    [p.controller navigate:simplaylist::wayTo(BrowserLinks::LinkKind::Artist, "", state().playlists[0].items[1])];
    EXPECT("any search in a window", {"there goes to A key A from /music/A/1"});
    [p.window.contentView addSubview:here];
    simplaylist::registerSearchFieldOwner(here);
    [p.controller navigate:simplaylist::wayTo(BrowserLinks::LinkKind::Artist, "", state().playlists[0].items[1])];
    EXPECT("the one in its window first", {"here goes to A key A from /music/A/1"});
    there.back = YES;
    [p.controller navigate:simplaylist::wayTo(BrowserLinks::LinkKind::Artist, "", state().playlists[0].items[1])];
    EXPECT("which another's Show doesn't change", {"here goes to A key A from /music/A/1"});
    g_beeps = 0;
    [p.controller navigate:simplaylist::wayTo(BrowserLinks::LinkKind::Artist, "", metadb_handle_ptr())];
    CHECK_EQ(g_beeps, 1, "no track: a beep");
    EXPECT("and nothing goes", {});
    jl::simplaylist::search::TrackSource source;
    source.provider = "{P}";
    source.name = "Tide";
    source.has = {SourceRelations::Relation::Album, SourceRelations::Relation::Artist, SourceRelations::Relation::Radio};
    g_sourceOfTrack = [&] { return source; };
    [p.controller goToLink:BrowserLinks::LinkKind::Artist value:@"" atIndex:1];
    EXPECT("a source that has it is asked, with the library's key", {"here goes to A key A from /music/A/1 of {P}"});
    source.state = SearchSession::SourceState::SignedOut;
    [p.controller goToLink:BrowserLinks::LinkKind::Artist value:@"" atIndex:1];
    EXPECT("not one that isn't ready", {"here goes to A key A from /music/A/1"});
}

// --- An open, an edit and the knob ---

// Writes down each call of these, with its number if it has one.
static void traceCalls(Class cls, std::initializer_list<const char *> names, bool numbers) {
    for (const char *name : names) {
        const SEL call = sel_registerName(name);
        Method method = class_getInstanceMethod(cls, call);
        void (*before)(id, SEL, intptr_t, intptr_t, intptr_t) = (void (*)(id, SEL, intptr_t, intptr_t, intptr_t))method_getImplementation(method);
        const std::string said = name;
        method_setImplementation(method, imp_implementationWithBlock(^(id self, intptr_t a, intptr_t b, intptr_t c) {
            trace(numbers ? said + std::to_string(a) : said);
            before(self, call, a, b, c);
        }));
    }
}
static void traceSide() {
    traceParts();
    traceCalls([SimPlaylistView class],
               {"applyDisplayLayout:", "setGroupDurations:", "applySelection:", "tracksMayHaveChanged", "closeTagEdit", "setPlaylistToken:"}, false);
    traceCalls([SimPlaylistView class], {"setFocusIndex:", "setPlayingIndex:", "setEchoIndex:"}, true);
    traceCalls([SimPlaylistController class],
               {"adoptStyleForOpen:", "headerSortNoteShowing:", "linksNoteShowing:", "findNoteShowing", "refreshBand"}, false);
    traceCalls([SimPlaylistRowProvider class],
               {"groupsChanged", "rowsReplaced", "rowsMayHaveMoved", "editFinished", "leftPlaylist", "restoreDidEnd"}, false);
}
// The last two tracks go. again: too much for an edit, so the list is opened anew.
static void removeLastTwo(const Panel &p, size_t playlist, bool again) {
    fake_host::Playlist &list = state().playlists[playlist];
    const size_t count = list.items.size();
    list.items.resize(count - 2);
    list.selected.resize(count - 2);
    simplaylist::PlaylistChanges changes;
    jl::simplaylist::PlaylistDelta delta;
    delta.ref = PlaylistRef::fromGuid(list.guid);
    delta.replaceAll = again;
    if (!again) delta.edits.push_back(jl::simplaylist::PlaylistEdit{.kind = jl::simplaylist::PlaylistEdit::Remove, .oldCount = count, .newCount = count - 2, .ranges = {{count - 2, count}}});
    delta.newCount = count - 2;
    delta.movesTracks = true;
    changes.deltas.push_back(delta);
    changes.removals = 1;
    [p.controller applyPlaylistChanges:std::make_shared<const simplaylist::PlaylistChanges>(changes) changedTracks:nullptr];
}

static void testOrder() {
    traceSide();
    addPlaylist("A", 60);
    addPlaylist("B", 9);
    Panel p;
    [p.window makeFirstResponder:p.view()];
    state().playlists[1].selected[4] = true;
    state().playlists[1].focus = 4;
    state().playingPlaylist = 1;
    state().playingItem = 5;
    g_log.clear();
    g_tracing = true;
    state().active = 1;
    [p.controller handlePlaylistSwitched];
    p.settled();
    EXPECT("a switch",
           {"tracksMayHaveChanged", "anchor read", "anchor read", "leftPlaylist", "art 1:", "rowsMayHaveMoved",
            "adoptStyleForOpen:", "headerSortNoteShowing:", "linksNoteShowing:", "closeTagEdit", "findNoteShowing",
            "setPlaylistToken:", "groupsChanged", "applyDisplayLayout:", "reload", "rowsReplaced", "restoreDidEnd",
            "art 1: o:/music/B/0#0#128 o:/music/B/3#0#128 o:/music/B/6#0#128", "setGroupDurations:",
            "applySelection:", "setFocusIndex:4", "setPlayingIndex:-1", "setPlayingIndex:5", "setEchoIndex:-1",
            "reload", "setGroupDurations:", "anchor read"});
    CHECK(p.view().focusIndex == 4 && p.view().playingIndex == 5 && p.view().echoIndex == -1, "what the host has");
    removeLastTwo(p, 1, false);
    p.settled();
    EXPECT("an edit",
           {"anchor read", "groupsChanged", "applyDisplayLayout:", "reload", "rowsReplaced", "scroll to 0 at -25",
            "setGroupDurations:", "anchor read", "tracksMayHaveChanged", "editFinished", "applySelection:",
            "setFocusIndex:4", "setPlayingIndex:-1", "setPlayingIndex:5", "setEchoIndex:-1", "reload"});
    removeLastTwo(p, 1, true);
    p.settled();
    EXPECT("one that opens the list again",
           {"anchor read", "tracksMayHaveChanged", "rowsMayHaveMoved", "headerSortNoteShowing:", "linksNoteShowing:",
            "findNoteShowing", "setPlaylistToken:", "groupsChanged", "applyDisplayLayout:", "reload", "header hidden",
            "rowsReplaced", "scroll to 0 at -25", "restoreDidEnd", "art 1: o:/music/B/0#0#128 o:/music/B/3#0#128",
            "setGroupDurations:", "applySelection:", "setFocusIndex:4", "setPlayingIndex:-1", "setPlayingIndex:5",
            "setEchoIndex:-1", "reload", "setGroupDurations:", "anchor read"});
    [p.controller handlePlaybackNewTrack];
    EXPECT("a new track",
           {"setPlayingIndex:-1", "setPlayingIndex:5", "setEchoIndex:-1"});
    [p.controller handleSelectionChangedInPlaylist:std::nullopt bound:NO];
    EXPECT("a selection",
           {"applySelection:"});
    state().active = SIZE_MAX;
    [p.controller handlePlaylistSwitched];
    p.settled();
    EXPECT("none",
           {"tracksMayHaveChanged", "anchor read", "rowsMayHaveMoved", "groupsChanged", "applyDisplayLayout:",
            "reload", "rowsReplaced", "headerSortNoteShowing:", "linksNoteShowing:", "closeTagEdit",
            "findNoteShowing", "setPlaylistToken:"});

    g_tracing = false;
    Panel b(@{@"jl_bind": guidOf(0)});
    b.settled();
    g_log.clear();
    g_tracing = true;
    removeLastTwo(b, 0, false);
    b.settled();
    EXPECT("an edit in a panel of its own playlist",
           {"anchor read", "groupsChanged", "applyDisplayLayout:", "reload", "rowsReplaced", "scroll to 0 at -34",
            "setGroupDurations:", "anchor read", "tracksMayHaveChanged", "editFinished", "applySelection:",
            "setFocusIndex:-1", "setPlayingIndex:-1", "setEchoIndex:-1", "reload"});
    g_tracing = false;
}

static NSUInteger g_buttons = 0;
static void liveScroll(const Panel &p, NSNotificationName name) {
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:p.scroll()];
}
static void testKnob() {
    method_setImplementation(class_getClassMethod([NSEvent class], @selector(pressedMouseButtons)),
                             imp_implementationWithBlock(^NSUInteger(id) { return g_buttons; }));
    for (int i = 0; i < 6; i++) addPlaylist("P" + std::to_string(i), 3000);
    Panel p;
    const auto detected = [&] { return p.view().detectedGroupRange.length; };
    const auto open = [&](size_t playlist) {
        state().active = playlist;
        [p.controller handlePlaylistSwitched];
    };
    CHECK_EQ(detected(), 1000, "all groups");
    liveScroll(p, NSScrollViewWillStartLiveScrollNotification);
    open(1);
    CHECK(waitFor([&] { return detected() == 1000; }), "a gesture holds nothing back");
    g_buttons = 1;
    open(2);
    CHECK(detected() < 1000, "a window first");
    settle(0.4);
    CHECK(detected() < 1000 && !p.controller.isIdleForBackgroundBuild, "the rest waits while the knob is held");
    liveScroll(p, NSScrollViewDidEndLiveScrollNotification);
    CHECK_EQ(detected(), 1000, "and is taken as it's let go");
    open(3);
    CHECK(waitFor([&] { return detected() == 1000; }), "a button alone holds nothing back");
    liveScroll(p, NSScrollViewWillStartLiveScrollNotification);
    open(4);
    settle(0.3);
    CHECK(detected() < 1000, "held again");
    g_buttons = 0;
    CHECK(detected() < 1000, "not at once");
    CHECK(waitFor([&] { return detected() == 1000; }), "an end that isn't told is found");
    g_buttons = 1;
    open(5);
    CHECK(waitFor([&] { return detected() == 1000; }), "and that scroll is over");
}

// --- The end ---

static void testEnd() {
    addPlaylist("A", 60);
    SimPlaylistCallbackManager::instance().initCallbacks();
    settle(0.05);
    Panel p;
    Panel gone;
    scrollTo(p, 400);
    g_log.clear();
    state().log.clear();
    @autoreleasepool {
        [gone.controller.view removeFromSuperview];
        gone.controller = nil;
    }
    settle(0.05);
    CHECK_EQ(SimPlaylistCallbackManager_controllers().count, 1, "a closed panel is told nothing more");
    SimPlaylistCallbackManager::instance().shutdownCallbacks();
    EXPECT("the quit", {"search: stop", "welcome: stop", "status: stop", "art: stop", "background builder: stop"});
    CHECK(simplaylist::hostIsShuttingDown(), "the gate is closed");
    const std::map<std::string, std::string> kept = state().config;
    SimPlaylistCallbackManager::instance().shutdownCallbacks();
    EXPECT("a second one", {"search: stop", "welcome: stop", "status: stop", "art: stop", "background builder: stop"});
    CHECK(kept == state().config, "writes nothing new");
    settingsChanged();
    p.draw();
    settle(0.05);
    CHECK(true, "and a panel that outlives it does no harm");
}

int main(int argc, char **argv) {
    begin();
    return runCases(argc, argv,
                    {{"settings", testSettings},
                     {"adopt", testAdopt},
                     {"pin", testPin},
                     {"holder", testHolder},
                     {"role", testRole},
                     {"menus", testMenus},
                     {"menu sort", testMenuSort},
                     {"menu actions", testMenuActions},
                     {"menu prompt outlived", testMenuPromptOutlived},
                     {"menu decorators", testMenuDecorators},
                     {"tag field", testTagField},
                     {"find", testFind},
                     {"links", testLinks},
                     {"order", testOrder},
                     {"knob", testKnob},
                     {"end", testEnd}});
}
