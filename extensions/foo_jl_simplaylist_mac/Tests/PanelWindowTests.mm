//
//  PanelWindowTests.mm
//  foo_simplaylist_mac
//
//  The Mac's window under core's panel controller (src/UI/SimPlaylistPanelWindow.h), with the component's real parts, over
//  Tests/FakeSdkHost. Beside it the panel it will replace, on the same playlists: they have to look alike, pixel by pixel,
//  and to leave the host the same.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/UI/SimPlaylistController.mm src/UI/SimPlaylistController+Binding.mm src/UI/SimPlaylistController+Find.mm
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
// TEST_DEPS: src/Integration/PlaylistKindsService.mm src/Integration/PanelPartsService.mm src/Integration/SdkPlaylistHost.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/BrowsingVerbs.cpp ../../core/simplaylist/fb2k/ColumnProviders.cpp ../../core/simplaylist/fb2k/ColumnTexts.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/ConfigAnchorStore.cpp ../../core/simplaylist/fb2k/ConfigStore.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/FindIndex.cpp ../../core/simplaylist/fb2k/LayoutDetection.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelCallbacks.cpp ../../core/simplaylist/fb2k/PanelSelection.cpp ../../core/simplaylist/fb2k/PanelTrackMenu.cpp ../../core/simplaylist/fb2k/RowDecorators.cpp ../../core/simplaylist/fb2k/TrackLinks.cpp ../../core/simplaylist/fb2k/ProfileLayouts.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/RowSources.cpp ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/SdkKindsHost.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/SdkPlaylists.cpp ../../core/simplaylist/fb2k/TagRead.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/TagWriter.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/LocalCorpus.cpp ../../core/simplaylist/fb2k/TrackImport.cpp
// TEST_DEPS: ../../shared/mac/MacCalendar.mm ../../shared/mac/MacPrompts.mm
// TEST_DEPS: src/UI/SimPlaylistPanelList.mm src/UI/SimPlaylistPanelMenu.mm src/UI/SimPlaylistPanelWindow.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelController.cpp ../../core/simplaylist/fb2k/PanelControllerBand.cpp ../../core/simplaylist/fb2k/PanelControllerFind.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelControllerLinks.cpp ../../core/simplaylist/fb2k/PanelControllerList.cpp ../../core/simplaylist/fb2k/PanelControllerMenus.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelControllerStatus.cpp ../../core/simplaylist/fb2k/PanelControllerStyles.cpp ../../core/simplaylist/fb2k/PanelControllerTagEdit.cpp
// TEST_FRAMEWORKS: AppKit QuartzCore
//

#import "PanelFixture.h"
#include "../../../shared/mac/Bridge.h"
#include "../src/Integration/PanelPartsService.h"
#import "../src/UI/AlbumArtPlaceholder.h"
#import "../src/UI/SimPlaylistController+Find.h"
#import "../src/UI/SimPlaylistFindBar.h"
#import "../src/UI/SimPlaylistPanelMenu.h"
#import "../src/UI/SimPlaylistPanelWindow.h"
#import "../src/UI/SimPlaylistRoleBand.h"
#import "../src/UI/SimPlaylistTagField.h"
#include "simplaylist/RowPaintPlan.h"
#include "simplaylist/fb2k/PanelController.h"
#include "simplaylist/fb2k/PanelParts.h"

using namespace panel_fixture;
using jl::simplaylist::PanelInput;
using jl::simplaylist::PanelPart;
using jl::simplaylist::RowPaintPlan;
using simplaylist::PanelWindow;

#define CHECK_NEAR(got, want, tolerance, what) CHECK(std::abs((got) - (want)) <= (tolerance), what)

namespace {

struct NewPanel {
    PanelWindow panel;
    NSWindow *window = nil;
    std::shared_ptr<PanelInput> input;
    int landed = 0;
    NSMenu *menu = nil;                    // the last one that would have opened
    std::function<void(NSMenu *)> whileMenu;

    explicit NewPanel(const jl::HostParameters &words = {}, NSSize size = NSMakeSize(600, 400))
        : panel(simplaylist::PanelAround{.landed = [this] { landed++; }}) {
        panel.around.showMenu = [this](SimPlaylistPanelMenu *made, NSPoint at) {
            menu = made.menu;
            g_onMenu = whileMenu;
            [made showAtScreenPoint:at];
            g_onMenu = nullptr;
        };
        input = jl::simplaylist::makePanelController(panel, simplaylist::panelParts(), words);
        window = [[QuietWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                                                styleMask:NSWindowStyleMaskBorderless
                                                  backing:NSBackingStoreBuffered
                                                    defer:YES];
        window.releasedWhenClosed = NO;
        NSView *root = panel.open(input);
        root.frame = NSMakeRect(0, 0, size.width, size.height);
        [window.contentView addSubview:root];
        settled();
    }
    ~NewPanel() {
        panel.close();
        [panel.root() removeFromSuperview];
    }
    void settled() const {
        CHECK(waitFor([&] { return simplaylist::openPanels().forBuilder().idle; }), "the panel comes to rest");
        settle(0.02);
    }
    NSClipView *clip() const { return panel.scroll().contentView; }
    double top() const { return NSMinY(clip().bounds); }
    void scrollTo(double y) const {
        [clip() scrollToPoint:NSMakePoint(0, y)];
        [panel.scroll() reflectScrolledClipView:clip()];
    }
    RowPaintPlan plan() const {
        const jl::Rect seen = jl::rect(clip().bounds);
        return input->listPlan(seen, seen);
    }
    // Where a track's row is, in the window's points.
    std::optional<NSPoint> track(int64_t index, double x = 300) const {
        for (const jl::simplaylist::PaintRow &row : plan().rows) {
            if (row.index != index || row.heading) continue;
            return [panel.list() convertPoint:NSMakePoint(x, row.content.y + row.content.h / 2) toView:nil];
        }
        return std::nullopt;
    }
    NSEvent *mouse(NSEventType type, NSPoint at, NSEventModifierFlags flags = 0, int clicks = 1) const {
        static NSInteger number = 0;
        return [NSEvent mouseEventWithType:type location:at modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime
                              windowNumber:window.windowNumber context:nil eventNumber:++number clickCount:clicks pressure:1];
    }
    void click(NSView *view, NSPoint at, NSEventModifierFlags flags = 0, int clicks = 1) const {
        [view mouseDown:mouse(NSEventTypeLeftMouseDown, at, flags, clicks)];
        [view mouseUp:mouse(NSEventTypeLeftMouseUp, at, flags, clicks)];
        settle(0.02);
    }
    NSEvent *key(NSString *text, NSEventModifierFlags flags = 0) const {
        return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0
                            windowNumber:window.windowNumber context:nil characters:text charactersIgnoringModifiers:text
                               isARepeat:NO keyCode:0];
    }
};

std::string chosen(size_t playlist) {
    std::string out;
    for (const bool on : state().playlists[playlist].selected) out += on ? '1' : '0';
    return out;
}

NSData *pixels(NSView *view, NSRect area) {
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:area];
    [view cacheDisplayInRect:area toBitmapImageRep:rep];
    return [NSData dataWithBytes:rep.bitmapData length:(NSUInteger)(rep.bytesPerRow * rep.pixelsHigh)];
}
size_t differing(NSData *a, NSData *b) {
    if (a.length != b.length) return SIZE_MAX;
    const auto *x = (const uint8_t *)a.bytes, *y = (const uint8_t *)b.bytes;
    size_t count = 0;
    for (NSUInteger i = 0; i < a.length; i++) count += x[i] != y[i];
    return count;
}
#define CHECK_SAME(a, b, what) CHECK_EQ(differing(a, b), 0, what)

void active(size_t playlist) {
    state().active = playlist;
    fake_host::tell<playlist_callback_single>(playlist_callback_single::flag_on_playlist_switch,
                                              [](playlist_callback_single &c) { c.on_playlist_switch(); });
}

void alike(const Panel &before, const NewPanel &after, const char *what) {
    printf("  %s\n", what);
    before.settled();
    after.settled();
    CHECK_STR(jl::str(NSStringFromRect(after.panel.scroll().frame)), jl::str(NSStringFromRect(before.scroll().frame)), "the list lies where it did");
    CHECK(NSEqualSizes(before.view().frame.size, after.panel.list().frame.size), "and is as large");
    CHECK_NEAR(NSMinY(before.scroll().contentView.bounds), after.top(), 0.01, "at the same place");
    CHECK(before.header().hidden == after.panel.part(PanelPart::Header).hidden, "the header shows or not");
    CHECK_SAME(pixels(before.view(), before.view().visibleRect), pixels(after.panel.list(), after.panel.list().visibleRect), "the list");
    if (!before.header().hidden) {
        CHECK(NSEqualRects(before.header().frame, after.panel.part(PanelPart::Header).frame), "the header lies where it did");
        CHECK_SAME(pixels(before.header(), before.header().bounds),
                   pixels(after.panel.part(PanelPart::Header), after.panel.part(PanelPart::Header).bounds), "the header");
    }
}

}  // namespace

// --- Opening and showing ---

static void testLooks() {
    addPlaylist("A", 90);
    state().playlists[0].selected[4] = true;
    state().playlists[0].focus = 5;
    for (const int style : {0, 1, 2}) {
        storeNumber("display_style", style);
        Panel before;
        NewPanel after;
        alike(before, after, style == 0 ? "List" : style == 1 ? "Rows" : "Grid");
        CHECK(after.landed > 0, "it says that its rows are in");
        for (NSWindow *window in @[before.window, after.window]) [window makeFirstResponder:nil];
        [before.window makeFirstResponder:before.view()];
        [after.window makeFirstResponder:after.panel.list()];
        alike(before, after, "with the focus");
    }
}

static void testSettings() {
    addPlaylist("A", 90);
    Panel before;
    NewPanel after;
    const auto change = [&](const char *key, int64_t value) {
        storeNumber(key, value);
        [NSNotificationCenter.defaultCenter postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
        alike(before, after, key);
    };
    change("column_header_size", 2);
    change("display_size", 2);
    change("header_display_style", 3);
    change("album_art_size", 128);
    change("glass_background", 1);
    change("display_style", 1);
    change("display_style", 0);
}

static void testSizes() {
    addPlaylist("A", 90);
    Panel before;
    NewPanel after;
    for (const NSSize size : {NSMakeSize(420, 300), NSMakeSize(900, 700), NSMakeSize(600, 400)}) {
        before.controller.view.frame = NSMakeRect(0, 0, size.width, size.height);
        after.panel.root().frame = NSMakeRect(0, 0, size.width, size.height);
        alike(before, after, "another size");
    }
}

static void testBare() {
    Panel before(@{@"jl_chrome": @"none"});
    NewPanel after({{"jl_chrome", "none"}});
    alike(before, after, "no playlist and no header");
    addPlaylist("Empty", 0);
    active(0);
    [before.controller handlePlaylistSwitched];
    alike(before, after, "an empty playlist");
}

static void testBand() {
    addPlaylist("A", 9);
    addPlaylist("B", 9);
    NSString *bind = @(("guid:{" + simplaylist::PlaylistRef::fromGuid(state().playlists[1].guid).toString() + "}").c_str());
    Panel before(@{@"jl_bind": bind});
    NewPanel after({{"jl_bind", jl::str(bind)}});
    alike(before, after, "a panel of one playlist");
    SimPlaylistRoleBand *band = before.part<SimPlaylistRoleBand>("_band");
    SimPlaylistPanelPart *now = after.panel.part(PanelPart::Band);
    CHECK(!now.hidden, "its band");
    CHECK_STR(jl::str(NSStringFromRect(now.frame)), jl::str(NSStringFromRect(band.frame)), "lies where it did");
    CHECK_SAME(pixels(band, band.bounds), pixels(now, now.bounds), "looks as before");
    after.whileMenu = [](NSMenu *) {};
    [now rightMouseDown:after.mouse(NSEventTypeRightMouseDown, [now convertPoint:NSMakePoint(20, 5) toView:nil])];
    CHECK(after.menu.numberOfItems == 1 && [after.menu.itemArray[0].title isEqualToString:@"SimPlaylist Preferences…"], "its menu");
}

// --- The data source ---

static void testPlaylists() {
    addPlaylist("A", 90);
    addPlaylist("B", 45);
    SimPlaylistCallbackManager::instance().initCallbacks();
    settle(0.05);
    Panel before;
    NewPanel after;
    before.scroll();
    NSClipView *clip = before.scroll().contentView;
    [clip scrollToPoint:NSMakePoint(0, 700)];
    [before.scroll() reflectScrolledClipView:clip];
    after.scrollTo(700);
    CHECK_NEAR(after.top(), 700, 0.01, "scrolled");
    active(1);
    alike(before, after, "another playlist");
    CHECK(after.plan().rows.size() > 0 && after.top() < 700, "from its own place");
    active(0);
    alike(before, after, "and back, where it was");
    CHECK_NEAR(after.top(), 700, 0.01, "to the point");

    auto &items = state().playlists[0].items;
    items.erase(items.begin(), items.begin() + 3);
    state().playlists[0].selected.resize(items.size());
    pfc::bit_array_bittable gone(90);
    for (size_t i = 0; i < 3; i++) gone.set(i, true);
    fake_host::tell<playlist_callback_single>(playlist_callback_single::flag_on_items_removed,
                                              [&](playlist_callback_single &c) { c.on_items_removed(gone, 90, 87); });
    alike(before, after, "tracks removed above");
}

static void testClosed() {
    addPlaylist("A", 90);
    SimPlaylistCallbackManager::instance().initCallbacks();
    settle(0.05);
    auto panel = std::make_unique<NewPanel>();
    const std::weak_ptr<PanelInput> input = panel->input;
    CHECK(simplaylist::openPanels().any(), "it is among the open ones");
    NSView *list = panel->panel.list();
    panel.reset();
    settle(0.05);
    CHECK(input.expired() && !simplaylist::openPanels().any(), "and goes when it closes");
    [list setNeedsDisplay:YES];
    pixels(list, NSMakeRect(0, 0, 50, 50));
    active(0);
    settle(0.05);
    CHECK(true, "a view that outlives it does no harm");
}

// --- Selection and focus ---

static void testSelection() {
    addPlaylist("A", 90);
    NewPanel p;
    SimPlaylistPanelList *list = p.panel.list();
    [p.window makeFirstResponder:list];
    p.click(list, *p.track(4));
    CHECK_STR(chosen(0).substr(0, 9), "000010000", "a click selects");
    CHECK_EQ(state().playlists[0].focus, 4, "and focuses");
    p.click(list, *p.track(7), NSEventModifierFlagShift);
    CHECK_STR(chosen(0).substr(0, 9), "000011110", "with Shift up to there");
    p.click(list, *p.track(5), NSEventModifierFlagCommand);
    CHECK_STR(chosen(0).substr(0, 9), "000010110", "with Command one more or less");
    [list keyDown:p.key([NSString stringWithFormat:@"%C", (unichar)NSDownArrowFunctionKey],
                        NSEventModifierFlagFunction | NSEventModifierFlagNumericPad)];
    settle(0.02);
    CHECK_STR(chosen(0).substr(0, 9), "000000100", "Down goes on from the focus");
    CHECK([list performKeyEquivalent:p.key(@"a", NSEventModifierFlagCommand)] || ([list keyDown:p.key(@"a", NSEventModifierFlagCommand)], true), "Command+A");
    settle(0.02);
    CHECK_EQ((size_t)std::ranges::count(chosen(0), '1'), 90, "is every track");
    [p.window makeFirstResponder:nil];
    CHECK(![list performKeyEquivalent:p.key(@"f", NSEventModifierFlagCommand)] && !p.panel.findBar(), "no key without the focus");

    state().playlists[0].selected.assign(90, false);
    state().log.clear();
    p.click(list, *p.track(3), 0, 1);
    p.click(list, *p.track(3), 0, 2);
    CHECK(std::ranges::count_if(state().log, [](const std::string &line) { return line.starts_with("play"); }) == 1, "a double click plays");
}

// --- The header and the columns ---

static void drag(const NewPanel &p, NSView *view, NSPoint from, NSPoint to) {
    const auto at = [&](NSPoint point) { return [view convertPoint:point toView:nil]; };
    [view mouseDown:p.mouse(NSEventTypeLeftMouseDown, at(from))];
    for (const double part : {0.3, 0.7, 1.0}) {
        [view mouseDragged:p.mouse(NSEventTypeLeftMouseDragged, at(NSMakePoint(from.x + (to.x - from.x) * part, from.y)))];
    }
    [view mouseUp:p.mouse(NSEventTypeLeftMouseUp, at(to))];
    settle(0.05);
}

static void testColumns() {
    addPlaylist("A", 90);
    NewPanel after;
    // The same hands on the panel of today and on this one have to leave the same columns behind.
    const auto hands = [](const NewPanel &shown, NSView *header) {
        const jl::Rect bar = jl::rect(shown.panel.part(PanelPart::Header).bounds);
        const auto now = shown.input->headerPlan({bar.w, bar.h}, bar).cells;
        const double edge = now[1].box.x + now[1].box.w, middle = NSMidY(header.bounds);
        drag(shown, header, NSMakePoint(edge, middle), NSMakePoint(edge - 60, middle));
        drag(shown, header, NSMakePoint(now[2].box.x + 30, middle), NSMakePoint(now[1].box.x + 10, middle));
    };
    const std::map<std::string, std::string> fresh = state().config;
    std::map<std::string, std::string> stored;
    {
        Panel before;
        hands(after, before.header());
        stored = state().config;
        CHECK(stored != fresh, "columns are stored");
        alike(before, after, "columns changed in the panel of today");
    }
    state().config = fresh;
    [NSNotificationCenter.defaultCenter postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    settle(0.1);
    NewPanel other;
    SimPlaylistPanelPart *header = other.panel.part(PanelPart::Header);
    hands(other, header);
    for (const auto &[key, value] : stored) {
        if (fresh.contains(key) && fresh.at(key) == value) continue;
        printf("  %s\n", key.c_str());
        CHECK_STR(state().config[key], value, "stored alike");
    }
    CHECK_EQ(state().config.size(), stored.size(), "and nothing else");
}

// --- Menus ---

static void listMenu(NSMenu *menu, const std::string &indent, std::string &out) {
    for (NSMenuItem *item in menu.itemArray) {
        out += indent + (item.isSeparatorItem ? "-" : jl::str(item.title)) + (item.state == NSControlStateValueOn ? " (on)" : "") +
               (item.enabled || item.isSeparatorItem ? "" : " (off)") + (item.keyEquivalent.length ? " <key>" : "") +
               (item.indentationLevel ? " <in>" : "") + "\n";
        if (item.submenu) {
            if (item.submenu.delegate && [item.submenu.delegate respondsToSelector:@selector(menuNeedsUpdate:)]) [item.submenu.delegate menuNeedsUpdate:item.submenu];
            listMenu(item.submenu, indent + "  ", out);
        }
    }
}
static std::string linesOf(NSMenu *menu) {
    std::string out;
    listMenu(menu, "", out);
    return out;
}

static void testMenus() {
    addPlaylist("A", 90);
    for (const size_t track : {4, 5}) state().playlists[0].selected[track] = true;
    state().playlists[0].focus = 4;
    Panel before;
    NewPanel after;
    before.draw();
    std::string shown;
    g_onMenu = [&](NSMenu *menu) { shown = linesOf(menu); };
    after.whileMenu = g_onMenu;
    const NSPoint row = *after.track(5);
    [before.view() rightMouseDown:after.mouse(NSEventTypeRightMouseDown, row)];
    const std::string tracks = std::exchange(shown, "");
    CHECK(!tracks.empty(), "today's track menu");
    [after.panel.list() rightMouseDown:after.mouse(NSEventTypeRightMouseDown, row)];
    CHECK_STR(shown, tracks, "the same track menu");
    CHECK_STR(chosen(0).substr(0, 9), "000011000", "for the same tracks");

    SimPlaylistPanelPart *bar = after.panel.part(PanelPart::Header);
    const NSPoint onBar = [bar convertPoint:NSMakePoint(300, 10) toView:nil];
    g_onMenu = after.whileMenu;
    shown.clear();
    [before.header() rightMouseDown:after.mouse(NSEventTypeRightMouseDown, onBar)];
    const std::string columns = std::exchange(shown, "");
    CHECK(!columns.empty(), "today's column menu");
    [bar rightMouseDown:after.mouse(NSEventTypeRightMouseDown, onBar)];
    CHECK_STR(shown, columns, "the same column menu");
}

// --- The find bar and the tag field ---

static void testFind() {
    addPlaylist("A", 90);
    for (const auto &item : state().playlists[0].items) fake_host::tags[item->get_path()] = {{"title", {item->track.texts.at("%title%")}}};
    Panel before;
    NewPanel p;
    [p.window makeFirstResponder:p.panel.list()];
    CHECK([p.panel.list() performKeyEquivalent:p.key(@"f", NSEventModifierFlagCommand)], "Command+F");
    settle(0.02);
    SimPlaylistFindBar *bar = p.panel.findBar();
    CHECK(bar && bar.hasFocus, "opens the bar");
    if (!bar) return;
    [before.controller findOpen];
    CHECK_STR(jl::str(NSStringFromRect(bar.frame)), jl::str(NSStringFromRect(before.part<SimPlaylistFindBar>("_findBar").frame)), "where it was");
    alike(before, p, "with the list beside it");
    bar.onTextChanged(@"track 77");
    CHECK(waitFor([&] { return p.track(77).has_value(); }), "what is typed is found and shown");
    p.settled();
    CHECK(bar.canStep && bar.status.length > 0, "and counted");
    bar.onEscape();
    settle(0.02);
    CHECK(!p.panel.findBar() && p.window.firstResponder == p.panel.list(), "Escape closes it");
    [before.controller findCloseSelectingCurrent:NO];
    CHECK(NSEqualRects(before.scroll().frame, p.panel.scroll().frame), "and the list has its room back");
}

static void testTagField() {
    addPlaylist("A", 90);
    NewPanel p;
    const auto open = [&]() -> SimPlaylistTagField * {
        CHECK(p.panel.openTagField({.frame = {200, 40, 120, 22}, .text = "Old"}), "opens");
        return p.panel.tagField();
    };
    SimPlaylistTagField *field = open();
    CHECK(field.hasFocus && [field.stringValue isEqualToString:@"Old"], "with the focus and the text");
    field.currentEditor.string = @"New";
    CHECK_STR(p.panel.tagFieldText(), "New", "what is typed");
    p.panel.moveTagField({200, 80, 120, 22});
    CHECK(NSMinY(field.frame) == 80 && field.hasFocus, "moves with its row");
    p.panel.closeTagField(true);
    CHECK(!field.superview && !p.panel.tagField() && p.window.firstResponder == p.panel.list(), "closes to the list at once");
    field = open();
    p.panel.closeTagField(false);
    CHECK(!field.superview, "or in the next turn");
    settle(0.02);
    CHECK(p.window.firstResponder == p.panel.list(), "to the list too");
}

// --- Scrolling ---

static void testScrolling() {
    addPlaylist("A", 3000);
    NewPanel p;
    const double whole = NSHeight(p.panel.list().frame), seen = NSHeight(p.clip().bounds);
    p.scrollTo(whole - seen);
    CHECK(p.track(2999), "the end is there");
    p.scrollTo(30000);
    const int64_t first = p.plan().rows.front().index;
    CHECK(first > 500, "the middle has its rows");
    p.panel.setDocument({600, whole}, {0, 1000});
    CHECK_NEAR(p.top(), 1000, 0.01, "the controller's own move");
    CHECK(p.plan().rows.front().index < first, "is drawn there");
    const jl::Size size = p.panel.listSize();
    CHECK_NEAR(size.w, NSWidth(p.clip().bounds), 0.01, "the size without the bars");
    CHECK(!p.panel.scrollHeld(), "nobody holds the bar");
    [NSNotificationCenter.defaultCenter postNotificationName:NSScrollViewWillStartLiveScrollNotification object:p.panel.scroll()];
    CHECK(!p.panel.scrollHeld(), "nor in a gesture, with no button down");
    [NSNotificationCenter.defaultCenter postNotificationName:NSScrollViewDidEndLiveScrollNotification object:p.panel.scroll()];
    [p.window makeFirstResponder:p.panel.list()];
    [p.panel.list() keyDown:p.key([NSString stringWithFormat:@"%C", (unichar)NSEndFunctionKey], NSEventModifierFlagFunction)];
    p.settled();
    CHECK(p.track(2999), "End");
}

int main(int argc, char **argv) {
    begin();
    g_art.placeholder = AlbumArtPlaceholder.placeholderImage;
    return runCases(argc, argv,
                    {{"looks", testLooks}, {"settings", testSettings}, {"sizes", testSizes}, {"bare", testBare}, {"band", testBand},
                     {"playlists", testPlaylists}, {"closed", testClosed}, {"selection", testSelection},
                     {"columns", testColumns}, {"menus", testMenus}, {"find", testFind}, {"tag field", testTagField}, {"scrolling", testScrolling}});
}
