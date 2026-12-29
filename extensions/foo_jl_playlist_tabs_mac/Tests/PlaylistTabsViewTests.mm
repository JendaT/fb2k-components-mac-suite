//
//  PlaylistTabsViewTests.mm
//  foo_jl_playlist_tabs
//
//  The view with a real TabsModel and fake playlists: clicks, drags, drops and
//  menus, scrolling to the active tab, light and dark mode, size in a splitter
//

#import "../src/UI/PlaylistTabsView.h"
#import "../src/UI/TabDropReader.h"
#include "Bridge.h"
#include "common/tests/Fakes.h"
#include "playlist_tabs/tests/FakePlaylists.h"

static int failures = 0;
#define CHECK(x) do { if (!(x)) { failures++; fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #x); } } while (0)

static void collect(NSView *view, NSMutableArray<NSView *> *found) {
    if ([view isKindOfClass:NSClassFromString(@"PlaylistTabButton")]) [found addObject:view];
    for (NSView *child in view.subviews) collect(child, found);
}
static NSArray<NSView *> *tabs(NSView *bar) {
    NSMutableArray *found = [NSMutableArray array];
    collect(bar, found);
    return found;
}
static NSEvent *click(NSWindow *window, NSInteger count) {
    return [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSZeroPoint modifierFlags:0 timestamp:0
                          windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:count pressure:1];
}
static NSView *marker(NSView *view) {
    if ([view isKindOfClass:NSClassFromString(@"PlaylistTabsMarker")]) return view;
    for (NSView *child in view.subviews) if (NSView *found = marker(child)) return found;
    return nil;
}
static NSEvent *mouse(NSWindow *window, NSEventType type, NSPoint at) {
    return [NSEvent mouseEventWithType:type location:at modifierFlags:0 timestamp:0 windowNumber:window.windowNumber
                               context:nil eventNumber:0 clickCount:1 pressure:1];
}
static NSData *drawn(NSView *view, NSAppearanceName name) {
    view.window.appearance = [NSAppearance appearanceNamed:name];
    NSBitmapImageRep *image = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:image];
    return image.TIFFRepresentation;
}

// The part of a drag that the view reads
@interface FakeDrag : NSObject
@property NSPasteboard *draggingPasteboard;
@end
@implementation FakeDrag
@end

namespace {
struct ViewDisplay final : TabsDisplay {
    __weak PlaylistTabsView *view = nil;
    std::string asked;
    void show(const TabList &list) override { [view showList:list]; }
    void askName(const std::string &current, std::function<void(std::string)>) override { asked = current; }
    void askAutoplaylist(const AutoplaylistSpec &, std::function<void(AutoplaylistSpec)>) override {}
};
struct Panel {
    std::shared_ptr<FakePlaylists> playlists = std::make_shared<FakePlaylists>();
    ViewDisplay display;
    std::unique_ptr<TabsModel> model =
        std::make_unique<TabsModel>(playlists, std::make_shared<jl::ManualExecutor>(), std::make_shared<FakePrompts>(), display);
    PlaylistTabsView *view = [[PlaylistTabsView alloc] initWithModel:*model];
    Panel() { display.view = view; }
    ~Panel() { [view clearModel]; }
    void show(TabList list) {
        playlists->now = std::move(list);
        model->refresh();
    }
    // The calls since the last time
    std::vector<std::string> done() { return std::exchange(playlists->done, {}); }
};
using Done = std::vector<std::string>;
}  // namespace

static void testDropReader() {
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    NSPasteboardType rowsType = @"com.foobar2000.simplaylist.rows", locationsType = @"com.foobar2000.locations";
    const auto archive = [](id value) { return [NSKeyedArchiver archivedDataWithRootObject:value requiringSecureCoding:YES error:nil]; };

    [board declareTypes:@[ rowsType, NSPasteboardTypeFileURL ] owner:nil];
    [board setData:archive(@{@"sourcePlaylist" : @2, @"indices" : @[ @5, @1 ], @"paths" : @[ @"/x.mp3" ]}) forType:rowsType];
    [board setString:@"file:///tmp/a%20b.mp3" forType:NSPasteboardTypeFileURL];
    Drop drop = PlaylistTabsReadDrop(board);
    CHECK(drop.rows.playlist == 2 && drop.rows.rows == (std::vector<std::uint64_t>{5, 1}) && drop.places.empty());

    // Rows in a wrong format are ignored, and the file is used
    for (id wrong in @[ @[ @1 ], @{@"indices" : @"text"}, @{@"sourcePlaylist" : @1, @"indices" : @[]} ]) {
        [board declareTypes:@[ rowsType, NSPasteboardTypeFileURL ] owner:nil];
        [board setData:archive(wrong) forType:rowsType];
        [board setString:@"file:///tmp/a%20b.mp3" forType:NSPasteboardTypeFileURL];
        drop = PlaylistTabsReadDrop(board);
        CHECK(drop.rows.rows.empty() && drop.places == std::vector<std::string>{"/tmp/a b.mp3"});
    }

    [board declareTypes:@[ locationsType ] owner:nil];
    [board setPropertyList:@[ @[ @"file:///a.flac", @3 ], @[ @"short" ], @"text", @[ @7, @7 ] ] forType:locationsType];
    drop = PlaylistTabsReadDrop(board);
    CHECK(drop.tracks.size() == 1 && drop.tracks[0].location == "file:///a.flac" && drop.tracks[0].subsong == 3);

    [board declareTypes:@[ NSPasteboardTypeString ] owner:nil];
    [board setString:@"text" forType:NSPasteboardTypeString];
    drop = PlaylistTabsReadDrop(board);
    CHECK(drop.rows.rows.empty() && drop.tracks.empty() && drop.places.empty());
    [board releaseGlobally];
}

static void testClicksAndMenus(Panel &panel, NSWindow *window) {
    PlaylistTabsView *bar = panel.view;
    panel.show({{{"a", "Rock"}, {"b", "Jazz"}}, "b"});
    CHECK(tabs(bar).count == 2);
    CHECK(![[tabs(bar)[0] accessibilityValue] boolValue] && [[tabs(bar)[1] accessibilityValue] boolValue]);
    [tabs(bar)[0] mouseDown:click(window, 1)];
    CHECK(panel.done() == Done{"activate a"});
    [tabs(bar)[0] mouseDown:click(window, 2)];
    CHECK(panel.display.asked == "Rock");
    CHECK([tabs(bar)[1] accessibilityPerformPress] && panel.done() == Done{"activate b"});

    NSMenu *menu = [tabs(bar)[1] menuForEvent:click(window, 1)];
    const NSInteger duplicate = [menu indexOfItemWithTitle:@"Duplicate"];
    CHECK(duplicate >= 0);
    if (duplicate >= 0) [menu performActionForItemAtIndex:duplicate];
    CHECK(panel.done() == Done{"duplicate b Jazz copy"});
    menu = [bar menuForEvent:click(window, 1)];
    CHECK([menu indexOfItemWithTitle:@"New Playlist"] >= 0 && [menu indexOfItemWithTitle:@"Duplicate"] < 0);
}

static void testMovingTabs(Panel &panel, NSWindow *window) {
    PlaylistTabsView *bar = panel.view;
    panel.show({{{"a", "Rock"}, {"b", "Jazz"}}, "b"});
    NSView *first = tabs(bar)[0];
    const NSPoint start = [first convertPoint:NSMakePoint(5, 5) toView:nil];
    const NSPoint near = NSMakePoint(start.x + 2, start.y), end = NSMakePoint(400, start.y);

    // Too short a movement to be a drag
    [first mouseDown:mouse(window, NSEventTypeLeftMouseDown, start)];
    [first mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, near)];
    [first mouseUp:mouse(window, NSEventTypeLeftMouseUp, near)];
    CHECK(panel.done() == Done{"activate a"});

    // A drag without a mouseDown, which AppKit can send after a drop from another app
    [first mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, end)];
    CHECK(marker(bar).hidden);
    [first mouseUp:mouse(window, NSEventTypeLeftMouseUp, end)];
    CHECK(panel.done().empty());

    [first mouseDown:mouse(window, NSEventTypeLeftMouseDown, start)];
    [first mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, end)];
    CHECK(!marker(bar).hidden);
    [first mouseUp:mouse(window, NSEventTypeLeftMouseUp, end)];
    CHECK((panel.done() == Done{"activate a", "order 1 0"}) && marker(bar).hidden);

    // The playlists change during the drag: the tab that was pressed is moved, not the one now in its place
    [first mouseDown:mouse(window, NSEventTypeLeftMouseDown, start)];
    [first mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, end)];
    panel.show({{{"b", "Jazz"}, {"a", "Rock"}, {"c", "Folk"}}, "a"});
    [first mouseUp:mouse(window, NSEventTypeLeftMouseUp, end)];
    CHECK((panel.done() == Done{"activate a", "order 0 2 1"}));
}

static void testDropOnTab(Panel &panel) {
    panel.show({{{"a", "Rock"}, {.id = "b", .name = "Auto", .canAdd = false}}, "a"});
    FakeDrag *drag = [[FakeDrag alloc] init];
    drag.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    [drag.draggingPasteboard declareTypes:@[ NSPasteboardTypeFileURL ] owner:nil];
    [drag.draggingPasteboard setString:@"file:///tmp/a.mp3" forType:NSPasteboardTypeFileURL];
    id<NSDraggingInfo> info = (id<NSDraggingInfo>)drag;
    NSView *takes = tabs(panel.view)[0], *locked = tabs(panel.view)[1];
    CHECK([takes draggingEntered:info] == NSDragOperationCopy && [takes performDragOperation:info]);
    CHECK([locked draggingEntered:info] == NSDragOperationNone && ![locked performDragOperation:info]);
    CHECK(panel.done() == Done{"places a /tmp/a.mp3"});
    [drag.draggingPasteboard releaseGlobally];
}

static void testDrawingAndScrolling(Panel &panel) {
    PlaylistTabsView *bar = panel.view;
    panel.show({{{"a", "Rock"}, {"b", "Jazz"}}, "b"});
    CHECK(![drawn(bar, NSAppearanceNameAqua) isEqualToData:drawn(bar, NSAppearanceNameDarkAqua)]);
    const CGFloat before = NSWidth(tabs(bar)[0].frame);
    panel.show({{{"a", "A longer name"}, {"b", "Jazz"}}, "b"});
    const CGFloat longer = NSWidth(tabs(bar)[0].frame);
    panel.show({{{"a", "A longer name"}, {"b", "Jazz"}}, "b", "a"});
    CHECK(longer > before && NSWidth(tabs(bar)[0].frame) > longer);  // the playing sign needs room too
    CHECK([[tabs(bar)[0] accessibilityLabel] isEqualToString:@"A longer name"]);

    TabList many;
    for (int i = 0; i < 200; i++) many.tabs.push_back({std::to_string(i), "Playlist " + std::to_string(i)});
    many.active = "199";
    panel.show(many);
    NSView *last = tabs(bar)[199];
    CHECK(NSContainsRect(last.enclosingScrollView.documentVisibleRect, last.frame));
    panel.show({});
    CHECK(tabs(bar).count == 0);
}

// foobar2000 may keep the view after the panel is gone
static void testViewOutlivesModel(NSWindow *window) {
    PlaylistTabsView *view;
    NSMenu *menu;
    std::shared_ptr<FakePlaylists> playlists;
    {
        Panel panel;
        panel.model->refresh();
        view = panel.view;
        playlists = panel.playlists;
        menu = [tabs(view)[0] menuForEvent:click(window, 1)];
    }
    [tabs(view)[0] mouseDown:click(window, 1)];
    [menu performActionForItemAtIndex:0];
    CHECK([view menuForEvent:click(window, 1)] == nil && playlists->done.empty());
}

static void testSizeInSplitter(Panel &panel, NSWindow *window) {
    NSSplitViewController *split = [[NSSplitViewController alloc] init];
    split.splitView.vertical = NO;
    for (NSView *view in @[ panel.view, [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)] ]) {
        NSViewController *pane = [[NSViewController alloc] init];
        pane.view = view;
        [split addSplitViewItem:[NSSplitViewItem splitViewItemWithViewController:pane]];
    }
    window.contentViewController = split;
    [window setContentSize:NSMakeSize(600, 600)];
    [window layoutIfNeeded];
    CHECK(NSHeight(panel.view.frame) == 26);
    [window setContentSize:NSMakeSize(20, 10)];
    [window layoutIfNeeded];
    CHECK(NSHeight(split.view.frame) == 10 && NSWidth(split.view.frame) == 20);
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 500, 26) styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        testDropReader();
        {
            Panel panel;
            window.contentView = panel.view;
            testClicksAndMenus(panel, window);
            testMovingTabs(panel, window);
            testDropOnTab(panel);
            testDrawingAndScrolling(panel);
        }
        testViewOutlivesModel(window);
        Panel inSplitter;
        testSizeInSplitter(inSplitter, window);
    }
    if (!failures) puts("PlaylistTabsView: all checks passed");
    return failures != 0;
}
