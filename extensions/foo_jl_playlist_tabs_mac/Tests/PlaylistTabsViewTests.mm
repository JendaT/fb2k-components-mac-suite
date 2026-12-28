//
//  PlaylistTabsViewTests.mm
//  foo_jl_playlist_tabs
//
//  The view alone: which tab an event reaches, scrolling to the active tab,
//  drawing in both appearances, and no limit on the splitters around it
//

#import "../src/UI/PlaylistTabsView.h"
#import "../src/UI/TabDropReader.h"
#include "Bridge.h"

using namespace jl::playlist_tabs;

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

static void testDrops() {
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    NSPasteboardType rowsType = @"com.foobar2000.simplaylist.rows", locationsType = @"com.foobar2000.locations";
    const auto archive = [](id value) { return [NSKeyedArchiver archivedDataWithRootObject:value requiringSecureCoding:YES error:nil]; };

    [board declareTypes:@[ rowsType, NSPasteboardTypeFileURL ] owner:nil];
    [board setData:archive(@{@"sourcePlaylist" : @2, @"indices" : @[ @5, @1 ], @"paths" : @[ @"/x.mp3" ]}) forType:rowsType];
    [board setString:@"file:///tmp/a%20b.mp3" forType:NSPasteboardTypeFileURL];
    Drop drop = PlaylistTabsReadDrop(board);
    CHECK(drop.rows.playlist == 2 && drop.rows.rows == (std::vector<std::uint64_t>{5, 1}) && drop.places.empty());

    // Not what SimPlaylist writes: the file counts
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

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testDrops();
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 500, 26) styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        PlaylistTabsView *bar = [[PlaylistTabsView alloc] initWithFrame:NSMakeRect(0, 0, 500, 26)];
        window.contentView = bar;
        __block std::string clicked, menuOf = "none";
        bar.onClick = ^(const std::string &playlist, int clicks) { clicked = playlist + std::to_string(clicks); };
        bar.menuFor = ^NSMenu *(const std::string &playlist) { menuOf = playlist; return [[NSMenu alloc] init]; };

        [bar showList:{{{"a", "Rock"}, {"b", "Jazz"}}, "b"}];
        CHECK(tabs(bar).count == 2);
        CHECK(![[tabs(bar)[0] accessibilityValue] boolValue] && [[tabs(bar)[1] accessibilityValue] boolValue]);
        [tabs(bar)[0] mouseDown:click(window, 2)];
        CHECK(clicked == "a2");
        CHECK([tabs(bar)[1] accessibilityPerformPress] && clicked == "b1");
        [tabs(bar)[1] menuForEvent:click(window, 1)];
        CHECK(menuOf == "b");
        [bar menuForEvent:click(window, 1)];
        CHECK(menuOf.empty());
        CHECK(![drawn(bar, NSAppearanceNameAqua) isEqualToData:drawn(bar, NSAppearanceNameDarkAqua)]);

        __block std::string moved;
        bar.onMove = ^(const std::string &playlist, size_t before) { moved = playlist + std::to_string(before); };
        NSView *first = tabs(bar)[0];
        const NSPoint start = [first convertPoint:NSMakePoint(5, 5) toView:nil];
        [first mouseDown:mouse(window, NSEventTypeLeftMouseDown, start)];
        [first mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, NSMakePoint(start.x + 2, start.y))];
        [first mouseUp:mouse(window, NSEventTypeLeftMouseUp, NSMakePoint(start.x + 2, start.y))];
        CHECK(moved.empty());                                      // a click with a trembling hand
        // AppKit can send the view of the last press a drag it had no press for, as after a drop from another app
        [first mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, NSMakePoint(400, start.y))];
        CHECK(marker(bar).hidden);
        [first mouseUp:mouse(window, NSEventTypeLeftMouseUp, NSMakePoint(400, start.y))];
        CHECK(moved.empty());
        [first mouseDown:mouse(window, NSEventTypeLeftMouseDown, start)];
        [first mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, NSMakePoint(400, start.y))];
        [bar showList:{{{"b", "Jazz"}, {"a", "Rock"}}, "a"}];      // changed during the drag: still the tab that was pressed
        [first mouseUp:mouse(window, NSEventTypeLeftMouseUp, NSMakePoint(400, start.y))];
        CHECK(moved == "a2" && marker(bar).hidden);
        [bar showList:{{{"a", "Rock"}, {"b", "Jazz"}}, "b"}];

        const CGFloat before = NSWidth(tabs(bar)[0].frame);
        TabList named{{{"a", "A longer name"}, {"b", "Jazz"}}, "b"};
        [bar showList:named];
        const CGFloat silent = NSWidth(tabs(bar)[0].frame);
        named.playing = "a";
        [bar showList:named];
        CHECK(silent > before && NSWidth(tabs(bar)[0].frame) > silent);   // room for the sign
        CHECK([[tabs(bar)[0] accessibilityLabel] isEqualToString:@"A longer name"]);

        TabList many;
        for (int i = 0; i < 200; i++) many.tabs.push_back({std::to_string(i), "Playlist " + std::to_string(i)});
        many.active = "199";
        [bar showList:many];
        NSView *last = tabs(bar)[199];
        CHECK(NSContainsRect(last.enclosingScrollView.documentVisibleRect, last.frame));
        [bar showList:{}];
        CHECK(tabs(bar).count == 0);

        // In a splitter the bar stays one row high, and gives way when there is no room
        NSSplitViewController *split = [[NSSplitViewController alloc] init];
        split.splitView.vertical = NO;
        PlaylistTabsView *top = [[PlaylistTabsView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        for (NSView *view in @[ top, [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)] ]) {
            NSViewController *pane = [[NSViewController alloc] init];
            pane.view = view;
            [split addSplitViewItem:[NSSplitViewItem splitViewItemWithViewController:pane]];
        }
        window.contentViewController = split;
        [window setContentSize:NSMakeSize(600, 600)];
        [window layoutIfNeeded];
        CHECK(NSHeight(top.frame) == 26);
        [window setContentSize:NSMakeSize(20, 10)];
        [window layoutIfNeeded];
        CHECK(NSHeight(split.view.frame) == 10 && NSWidth(split.view.frame) == 20);
    }
    if (!failures) puts("PlaylistTabsView: all checks passed");
    return failures != 0;
}
