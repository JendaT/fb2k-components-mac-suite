//
//  PanelWindowTests.mm
//  foo_simplaylist_mac
//
//  The Mac's window under core's panel controller (src/UI/SimPlaylistPanelWindow.h), with the component's real parts, over
//  Tests/FakeSdkHost. panel-window.txt has where the parts lay, what the host was asked and what the menus had for the same
//  hands before core had the panel: it stays as it is.
//
// TEST_LIBS: panel
//

#import "PanelFixture.h"
#include "../../../shared/mac/Services.h"
#include "../src/Integration/PlayRouterService.h"
#import "../src/UI/AlbumArtPlaceholder.h"
#import "../src/UI/SimPlaylistPanelMenu.h"
#import "../src/UI/SimPlaylistPanelWindow.h"
#import "../src/UI/SimPlaylistStatusPopover.h"
#import "../src/UI/SimPlaylistTagField.h"
#include "simplaylist/GridLayout.h"
#include "simplaylist/RowPaintPlan.h"
#include "simplaylist/fb2k/OwnDrag.h"
#include "simplaylist/fb2k/PanelController.h"
#include "simplaylist/fb2k/PanelParts.h"

#include <fstream>

using namespace panel_fixture;

// A drag as its destination has it.
@interface HandDrag : NSObject <NSDraggingInfo>
@property (nonatomic) NSPoint draggingLocation;
@property (nonatomic, strong) NSPasteboard *draggingPasteboard;
@property (nonatomic, strong) id draggingSource;
@end

@implementation HandDrag
@synthesize draggingFormation, animatesToDestination, numberOfValidItemsForDrop;
- (NSWindow *)draggingDestinationWindow { return nil; }
- (NSDragOperation)draggingSourceOperationMask { return NSDragOperationCopy | NSDragOperationMove; }
- (NSPoint)draggedImageLocation { return self.draggingLocation; }
- (NSImage *)draggedImage { return nil; }
- (NSInteger)draggingSequenceNumber { return 1; }
- (void)slideDraggedImageTo:(NSPoint)point {}
- (NSSpringLoadingHighlight)springLoadingHighlight { return NSSpringLoadingHighlightNone; }
- (void)resetSpringLoading {}
- (void)enumerateDraggingItemsWithOptions:(NSDraggingItemEnumerationOptions)options forView:(NSView *)view classes:(NSArray<Class> *)classes
                            searchOptions:(NSDictionary *)search usingBlock:(void (^)(NSDraggingItem *, NSInteger, BOOL *))block {}
@end

using jl::simplaylist::PanelInput;
using jl::simplaylist::PanelPart;
using jl::simplaylist::RowPaintPlan;

#define CHECK_NEAR(got, want, tolerance, what) CHECK(std::abs((got) - (want)) <= (tolerance), what)

namespace {

// A section of panel-window.txt.
std::string recorded(const std::string &name) {
    static const auto *const all = [] {
        auto made = new std::map<std::string, std::string>();
        std::string path = __FILE__, section;
        std::ifstream file(path.substr(0, path.rfind('/') + 1) + "panel-window.txt");
        bool again = false;   // the same place was taken more than once
        for (std::string line; std::getline(file, line);) {
            if (line.starts_with("== ")) again = made->contains(section = line.substr(3));
            else if (!again) (*made)[section] += line + "\n";
        }
        return made;
    }();
    const auto found = all->find(name);
    CHECK(found != all->end(), ("recorded: " + name).c_str());
    return found == all->end() ? "" : found->second;
}
// A selection as it is recorded, without the unselected tracks at the end.
std::string shorter(std::string chosen) { return chosen.erase(chosen.find_last_not_of('0') + 1); }
std::string rectText(NSRect r) {
    char text[200];
    snprintf(text, sizeof text, "%g %g %g %g", r.origin.x, r.origin.y, r.size.width, r.size.height);
    return text;
}
void checkLines(const Lines &got, const std::string &name) {
    std::string was = recorded(name);
    size_t at = 0;
    for (const std::string &line : got) {
        const size_t end = was.find('\n', at);
        const std::string want = end == std::string::npos ? "" : was.substr(at, end - at);
        CHECK_STR(line, want, "as before");
        if (line != want) return;
        at = end + 1;
    }
    CHECK_EQ(at, was.size(), "and no less");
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

// Where everything lies, as it is recorded.
void lies(const Panel &p, const char *test, const char *what) {
    printf("  %s\n", what);
    p.settled();
    char text[600];
    const NSSize document = p.view().frame.size;
    snprintf(text, sizeof text, "list %s, document %g %g at %g, header %s\n", rectText(p.scroll().frame).c_str(), document.width, document.height,
             p.top(), p.header().hidden ? "hidden" : rectText(p.header().frame).c_str());
    CHECK_STR(std::string(text), recorded(std::string(test) + ": " + what), "the parts lie where they did");
}

}  // namespace

// --- Opening and showing ---

static void testLooks() {
    addPlaylist("A", 90);
    state().playlists[0].selected[4] = true;
    state().playlists[0].focus = 5;
    for (const int style : {0, 1, 2}) {
        storeNumber("display_style", style);
        // The last one's place. It stores it as the groups come, which may be before it has its size.
        for (auto &[key, value] : state().config) if (key.find("scroll_anchor") != std::string::npos) value = R"({"index":0,"offset":-3.0})";
        Panel after;
        lies(after, "looks", style == 0 ? "List" : style == 1 ? "Rows" : "Grid");
        CHECK(after.landed > 0, "it says that its rows are in");
        [after.window makeFirstResponder:nil];
        NSData *without = pixels(after.view(), after.view().visibleRect);
        [after.window makeFirstResponder:after.view()];
        CHECK(differing(without, pixels(after.view(), after.view().visibleRect)) > 0, "the focus shows");
    }
}

static void testSettings() {
    addPlaylist("A", 90);
    Panel after;
    const auto change = [&](const char *key, int64_t value) {
        storeNumber(key, value);
        [NSNotificationCenter.defaultCenter postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
        if (std::string(key) != "display_style") lies(after, "settings", key);
        else after.settled();
    };
    change("column_header_size", 2);
    change("display_size", 2);
    change("header_display_style", 3);
    change("album_art_size", 128);
    change("glass_background", 1);
    const NSRect list = after.scroll().frame, document = after.view().frame;
    change("display_style", 1);
    CHECK_STR(rectText(after.scroll().frame), "0 0 600 400", "Rows has no header");
    CHECK(after.header().hidden && NSHeight(after.view().frame) == 6000, "and rows of its own height");
    change("display_style", 0);
    CHECK(NSEqualRects(after.scroll().frame, list) && NSEqualRects(after.view().frame, document) && !after.header().hidden, "and List is as it was");
}

static void testSizes() {
    addPlaylist("A", 90);
    Panel after;
    for (const NSSize size : {NSMakeSize(420, 300), NSMakeSize(900, 700), NSMakeSize(600, 400)}) {
        after.resize(size);
        after.settled();
        CHECK(NSEqualRects(after.header().frame, NSMakeRect(0, size.height - 28, size.width, 28)), "the header along the top");
        CHECK(NSEqualRects(after.scroll().frame, NSMakeRect(0, 0, size.width, size.height - 28)), "the list below it");
        CHECK(NSEqualSizes(after.view().frame.size, NSMakeSize(size.width, 3840)), "as wide as the panel");
    }
}

static NSView *blurOf(NSView *root) {
    for (NSView *view in root.subviews) if ([view isKindOfClass:NSVisualEffectView.class]) return view;
    return nil;
}

// The blur a panel draws itself lies behind all of it, whatever its size.
static void testGlass() {
    addPlaylist("A", 30);
    storeNumber("glass_background", 1);
    Panel after;
    for (const NSSize size : {NSMakeSize(600, 400), NSMakeSize(900, 700), NSMakeSize(300, 200), NSMakeSize(0, 0), NSMakeSize(600, 400)}) {
        after.resize(size);
        NSView *is = blurOf(after.on().root());
        CHECK(is, "it has its blur");
        CHECK(NSEqualSizes(is.frame.size, size) && NSEqualPoints(is.frame.origin, NSZeroPoint), "as large as the panel");
    }
}

static void testBare() {
    SimPlaylistCallbackManager::instance().initCallbacks();
    settle(0.05);
    Panel after(@{@"jl_chrome": @"none"});
    lies(after, "bare", "no playlist and no header");
    addPlaylist("Empty", 0);
    activate(0);
    lies(after, "bare", "an empty playlist");
}

static void testBand() {
    addPlaylist("A", 9);
    addPlaylist("B", 9);
    NSString *bind = @(("guid:{" + simplaylist::PlaylistRef::fromGuid(state().playlists[1].guid).toString() + "}").c_str());
    Panel after(@{@"jl_bind": bind});
    lies(after, "band", "a panel of one playlist");
    SimPlaylistPanelPart *now = after.on().part(PanelPart::Band);
    CHECK(!now.hidden, "its band");
    CHECK_STR(rectText(now.frame) + "\n", recorded("band"), "lies where it did");
    [now rightMouseDown:after.mouse(NSEventTypeRightMouseDown, [now convertPoint:NSMakePoint(20, 5) toView:nil])];
    CHECK(g_menu.numberOfItems == 1 && [g_menu.itemArray[0].title isEqualToString:@"SimPlaylist Preferences…"], "its menu");
}

// --- The data source ---

static void testPlaylists() {
    addPlaylist("A", 90);
    addPlaylist("B", 45);
    SimPlaylistCallbackManager::instance().initCallbacks();
    settle(0.05);
    Panel after;
    after.scrollTo(700);
    CHECK_NEAR(after.top(), 700, 0.01, "scrolled");
    activate(1);
    lies(after, "playlists", "another playlist");
    CHECK(after.plan().rows.size() > 0 && after.top() < 700, "from its own place");
    activate(0);
    lies(after, "playlists", "and back, where it was");
    CHECK_NEAR(after.top(), 700, 0.01, "to the point");

    auto &items = state().playlists[0].items;
    items.erase(items.begin(), items.begin() + 3);
    state().playlists[0].selected.resize(items.size());
    pfc::bit_array_bittable gone(90);
    for (size_t i = 0; i < 3; i++) gone.set(i, true);
    fake_host::tell<playlist_callback_single>(playlist_callback_single::flag_on_items_removed,
                                              [&](playlist_callback_single &c) { c.on_items_removed(gone, 90, 87); });
    lies(after, "playlists", "tracks removed above");
}

static void testClosed() {
    addPlaylist("A", 90);
    SimPlaylistCallbackManager::instance().initCallbacks();
    settle(0.05);
    NSView *list = nil;
    std::weak_ptr<PanelInput> input;
    @autoreleasepool {
        Panel panel;
        input = panel.input;
        list = panel.on().list();
        CHECK(simplaylist::openPanels().any() && SimPlaylistPanelsNow().count == 1, "it is among the open ones");
    }
    settle(0.05);
    CHECK(input.expired() && !simplaylist::openPanels().any() && SimPlaylistPanelsNow().count == 0, "and goes when it closes");
    [list setNeedsDisplay:YES];
    pixels(list, NSMakeRect(0, 0, 50, 50));
    activate(0);
    settle(0.05);
    CHECK(true, "a view that outlives it does no harm");
}

static void testQuit() {
    addPlaylist("A", 3000);
    SimPlaylistCallbackManager::instance().initCallbacks();
    settle(0.05);
    Panel p;
    p.scrollTo(20000);
    settle(0.05);
    const std::map<std::string, std::string> kept = state().config;
    SimPlaylistCallbackManager::instance().onShutdown();
    std::string stored;
    for (const auto &[key, value] : state().config) {
        if (!kept.contains(key) || kept.at(key) != value) stored += key + "=" + value + "\n";
    }
    CHECK_STR(stored, recorded("quit"), "the quit stores its place, in the same words");
}

// --- Selection and focus ---

static void testSelection() {
    addPlaylist("A", 90);
    Panel p;
    SimPlaylistPanelList *list = p.on().list();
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
    CHECK(![list performKeyEquivalent:p.key(@"f", NSEventModifierFlagCommand)] && !p.on().findBar(), "no key without the focus");

    state().playlists[0].selected.assign(90, false);
    state().log.clear();
    p.click(list, *p.track(3), 0, 1);
    p.click(list, *p.track(3), 0, 2);
    CHECK(std::ranges::count_if(state().log, [](const std::string &line) { return line.starts_with("play"); }) == 1, "a double click plays");
}

// Where a track is in a panel of this size scrolled to the top, in its window; in Grid its tile.
static NSPoint placeOf(const Panel &panel, int track) {
    const jl::simplaylist::PanelAccess at = panel.at();
    if (const jl::simplaylist::GridLayout *grid = at.grid()) {
        const jl::Rect tile = jl::simplaylist::jlRect(grid->itemRectOfIndex(track));
        return [panel.view() convertPoint:NSMakePoint(tile.x + tile.w / 2, tile.y + 20) toView:nil];
    }
    const jl::Rect row = at.rowBox(at.rows().rowForPlaylistIndex(track));
    return [panel.view() convertPoint:NSMakePoint(300, row.y + row.h / 2) toView:nil];
}

// The same hands as in the record: what each step makes the host do, what is selected and where the list is.
static void testHands() {
    struct Step { const char *what; unichar key; NSEventModifierFlags flags; int track = -1, clicks = 1; };
    constexpr NSEventModifierFlags arrow = NSEventModifierFlagFunction | NSEventModifierFlagNumericPad, function = NSEventModifierFlagFunction;
    constexpr NSEventModifierFlags shift = NSEventModifierFlagShift, primary = NSEventModifierFlagCommand, option = NSEventModifierFlagOption;
    const std::vector<Step> steps = {
        {"click", 0, 0, 4}, {"shift click", 0, shift, 8}, {"command click", 0, primary, 6}, {"click in the selection", 0, 0, 7},
        {"down", NSDownArrowFunctionKey, arrow}, {"shift down", NSDownArrowFunctionKey, arrow | shift}, {"up", NSUpArrowFunctionKey, arrow},
        {"page down", NSPageDownFunctionKey, function}, {"shift page down", NSPageDownFunctionKey, function | shift}, {"page up", NSPageUpFunctionKey, function},
        {"end", NSEndFunctionKey, function}, {"home", NSHomeFunctionKey, function}, {"shift end", NSEndFunctionKey, function | shift},
        {"left", NSLeftArrowFunctionKey, arrow}, {"right", NSRightArrowFunctionKey, arrow}, {"home again", NSHomeFunctionKey, function},
        {"return", '\r', 0}, {"option return", '\r', option}, {"space", ' ', 0}, {"q", 'q', 0}, {"command a", 'a', primary}, {"escape", 0x1b, 0},
        {"click", 0, 0, 3}, {"double click", 0, 0, 3, 2}, {"delete", 0x7f, 0}, {"command z", 'z', primary}, {"forward delete", NSDeleteFunctionKey, function},
        {"command up", NSUpArrowFunctionKey, arrow | primary}, {"command down", NSDownArrowFunctionKey, arrow | primary}, {"empty space", 0, 0, -2}};
    for (const int style : {0, 1, 2}) {
            state().playlists.clear();
            storeNumber("display_style", style);
            addPlaylist("A", 90);
            state().active = 0;
            const Panel shown, still;   // the places are those of a panel that no one touches
            NSScrollView *scroll = shown.scroll();
            NSView *list = shown.view();
            NSWindow *window = shown.window;
            [window makeFirstResponder:list];
            Lines did;
            static NSInteger number = 0;
            for (const Step &step : steps) {
                state().log.clear();
                g_beeps = 0;
                if (step.key) {
                    NSString *text = [NSString stringWithFormat:@"%C", step.key];
                    const auto event = [&](NSEventType type) {
                        return [NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:step.flags timestamp:1 windowNumber:window.windowNumber
                                                 context:nil characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:0];
                    };
                    if (![list performKeyEquivalent:event(NSEventTypeKeyDown)]) [list keyDown:event(NSEventTypeKeyDown)];
                } else {
                    [scroll.contentView scrollToPoint:NSZeroPoint];
                    [scroll reflectScrolledClipView:scroll.contentView];
                    const NSPoint at = step.track >= 0 ? placeOf(still, step.track) : NSMakePoint(590, 5);
                    for (int click = 1; click <= step.clicks; click++) {
                        const auto event = [&](NSEventType type) {
                            return [NSEvent mouseEventWithType:type location:at modifierFlags:step.flags timestamp:1 windowNumber:window.windowNumber
                                                       context:nil eventNumber:++number clickCount:click pressure:1];
                        };
                        [list mouseDown:event(NSEventTypeLeftMouseDown)];
                        [list mouseUp:event(NSEventTypeLeftMouseUp)];
                    }
                }
                settle(0.01);
                did.push_back(std::string(step.what) + ": " + std::to_string((int)NSMinY(scroll.contentView.bounds)) + " focus " +
                              std::to_string((int)state().playlists[0].focus) + " beeps " + std::to_string(g_beeps) + " " + shorter(chosen(0)));
                for (const std::string &line : state().log) did.push_back("  " + (line.starts_with("select ") ? shorter(line) : line));
            }
            CHECK(std::ranges::count_if(did, [](const std::string &line) { return line.starts_with("  play 0:"); }) >= 3, "played");
            checkLines(did, "hands " + std::to_string(style));
    }
}

static NSPasteboard *g_dragBoard;
static NSEvent *g_event;

// Rows moved in their own panel, and what comes from outside: the same edits and the same tracks, in the same order.
static void testDrops() {
    g_dragBoard = [NSPasteboard pasteboardWithUniqueName];
    const Method begin = class_getInstanceMethod(NSView.class, @selector(beginDraggingSessionWithItems:event:source:));
    const Method current = class_getInstanceMethod(NSApplication.class, @selector(currentEvent));
    const IMP systemBegin = method_setImplementation(begin, imp_implementationWithBlock(^NSDraggingSession *(NSView *, NSArray<NSDraggingItem *> *items, NSEvent *, id) {
        [g_dragBoard clearContents];
        NSMutableArray *writers = [NSMutableArray array];
        for (NSDraggingItem *item in items) [writers addObject:item.item];
        [g_dragBoard writeObjects:writers];
        return nil;
    }));
    const IMP systemEvent = method_setImplementation(current, imp_implementationWithBlock(^NSEvent *(NSApplication *) { return g_event; }));
    struct Drop { int first, last, to; bool below; };
    for (const int style : {0, 1, 2}) {
            state().playlists.clear();
            storeNumber("display_style", style);
            addPlaylist("A", 90);
            state().active = 0;
            const Panel shown, still;
            NSView *list = shown.view();
            NSWindow *window = shown.window;
            Lines did;
            std::vector<metadb_handle_ptr> started = state().playlists[0].items;
            const auto order = [&] {
                std::string line;
                for (const metadb_handle_ptr &item : state().playlists[0].items) {
                    line += std::to_string(std::ranges::find(started, item) - started.begin()) + " ";
                }
                return line;
            };
            const auto note = [&](const std::string &what) {
                settle(0.05);
                did.push_back(what + ": " + order() + shorter(chosen(0)) + " focus " + std::to_string((int)state().playlists[0].focus));
                for (const std::string &line : state().log) if (!line.starts_with("holder")) did.push_back("  " + (line.starts_with("select ") ? shorter(line) : line));
                state().log.clear();
            };
            static NSInteger number = 0;
            const auto mouse = [&](NSEventType type, NSPoint at, NSEventModifierFlags flags = 0) {
                settle(0.005);   // a turn for each event, as in the application: the selection goes to the host a turn later
                return g_event = [NSEvent mouseEventWithType:type location:at modifierFlags:flags timestamp:1 windowNumber:window.windowNumber
                                                     context:nil eventNumber:++number clickCount:1 pressure:1];
            };
            const auto drop = [&](NSPoint at, id source) {
                settle(0.005);
                HandDrag *drag = [HandDrag new];
                drag.draggingPasteboard = g_dragBoard;
                drag.draggingLocation = at;
                drag.draggingSource = source;
                const NSDragOperation entered = [list draggingEntered:drag], over = [list draggingUpdated:drag];
                const BOOL ready = over != NSDragOperationNone && [list prepareForDragOperation:drag];
                const BOOL took = ready && [list performDragOperation:drag];
                if (ready) [list concludeDragOperation:drag];
                else [list draggingExited:drag];
                did.push_back("  over " + std::to_string(entered) + " " + std::to_string(over) + " took " + std::to_string(took));
            };
            for (const int width : style == 2 ? std::vector<int>{3, 1} : std::vector<int>{1})   // a tile is an album of three
            for (const Drop &each : {Drop{2, 2, 5, false}, Drop{1, 3, 6, true}, Drop{4, 5, 0, false}, Drop{0, 2, 1, true}}) {
                const auto at = [&](int track) { return placeOf(still, track * width); };
                [list mouseDown:mouse(NSEventTypeLeftMouseDown, at(each.first))];
                [list mouseUp:mouse(NSEventTypeLeftMouseUp, at(each.first))];
                [list mouseDown:mouse(NSEventTypeLeftMouseDown, at(each.last), NSEventModifierFlagShift)];
                [list mouseUp:mouse(NSEventTypeLeftMouseUp, at(each.last), NSEventModifierFlagShift)];
                [g_dragBoard clearContents];
                NSPoint from = at(each.first), to = at(each.to);
                if (style == 2) to.x += each.below ? 40 : -40;
                else to.y += each.below ? -6 : 6;
                [list mouseDown:mouse(NSEventTypeLeftMouseDown, from)];
                for (const double part : {3.0, 9.0, 15.0}) [list mouseDragged:mouse(NSEventTypeLeftMouseDragged, NSMakePoint(from.x + part, from.y - part))];
                did.push_back("  carries " + std::to_string(g_dragBoard.pasteboardItems.firstObject.types.count) + " types");
                drop(to, list);
                [(id<NSDraggingSource>)list draggingSession:(NSDraggingSession *)(id)NSNull.null endedAtPoint:NSZeroPoint operation:NSDragOperationMove];
                note("rows");
                (void)waitFor([&] { return simplaylist::openPanels().forBuilder().idle; });
            }
            const NSPoint middle = placeOf(still, 3);
            const auto outside = [&](const char *what, id<NSPasteboardWriting> writer) {
                state().imported.clear();
                [g_dragBoard clearContents];
                [g_dragBoard writeObjects:@[writer]];
                drop(middle, nil);
                settle(0.1);
                for (const std::string &path : state().imported) did.push_back("  asked for " + path);
                if (state().import) {
                    metadb_handle_list tracks;
                    tracks.add_item(started[80]);
                    tracks.add_item(started[81]);
                    const auto landing = std::static_pointer_cast<process_locations_notify>(std::move(state().import));
                    state().import = nullptr;
                    landing->on_completion(tracks);
                }
                note(what);
            };
            outside("a file", [NSURL fileURLWithPath:@"/Music/One.flac"]);
            outside("a stream", @"https://example.com/radio.mp3");
            outside("words", @"nothing to play");
        CHECK_EQ(std::ranges::count_if(did, [](const std::string &line) { return line.ends_with("took 1"); }), style == 2 ? 10 : 6, "each drop but the words is taken");
        checkLines(did, "drops " + std::to_string(style));
    }
    method_setImplementation(begin, systemBegin);
    method_setImplementation(current, systemEvent);
    g_event = nil;
    [g_dragBoard releaseGlobally];
}

// A drag goes on when its panel closes. Its end lets go of the tracks, which must not wait for exit().
static void testDragOfClosed() {
    addPlaylist("A", 90);
    const Method begin = class_getInstanceMethod(NSView.class, @selector(beginDraggingSessionWithItems:event:source:));
    const Method current = class_getInstanceMethod(NSApplication.class, @selector(currentEvent));
    const IMP systemBegin = method_setImplementation(begin, imp_implementationWithBlock(^NSDraggingSession *(NSView *, NSArray *, NSEvent *, id) { return nil; }));
    const IMP systemEvent = method_setImplementation(current, imp_implementationWithBlock(^NSEvent *(NSApplication *) { return g_event; }));
    SimPlaylistPanelList *list = nil;
    std::weak_ptr<PanelInput> input;
    @autoreleasepool {
        Panel panel;
        list = panel.on().list();
        input = panel.input;
        const NSPoint at = *panel.track(2);
        [list mouseDown:g_event = panel.mouse(NSEventTypeLeftMouseDown, at)];
        [list mouseDragged:g_event = panel.mouse(NSEventTypeLeftMouseDragged, NSMakePoint(at.x + 20, at.y - 20))];
        CHECK(list.dragging && jl::simplaylist::ownDrag().capture, "a drag is on");
    }
    settle(0.05);
    CHECK(jl::simplaylist::ownDrag().capture, "it outlives its panel, for another to take");
    @autoreleasepool {
        [(id<NSDraggingSource>)list draggingSession:(NSDraggingSession *)(id)NSNull.null endedAtPoint:NSZeroPoint operation:NSDragOperationNone];
    }
    settle(0.05);
    CHECK(!list.dragging && !jl::simplaylist::ownDrag().capture, "and lets go of its tracks as it ends");
    CHECK(input.expired(), "with the panel");
    method_setImplementation(begin, systemBegin);
    method_setImplementation(current, systemEvent);
    g_event = nil;
}

// --- The header and the columns ---

static void drag(const Panel &p, NSView *view, NSPoint from, NSPoint to) {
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
    Panel after;
    const std::map<std::string, std::string> fresh = state().config;
    SimPlaylistPanelPart *header = after.header();
    const jl::Rect bar = jl::rect(header.bounds);
    const auto now = after.input->headerPlan({bar.w, bar.h}, bar).cells;
    const double edge = now[1].box.x + now[1].box.w, middle = NSMidY(header.bounds);
    drag(after, header, NSMakePoint(edge, middle), NSMakePoint(edge - 60, middle));
    drag(after, header, NSMakePoint(now[2].box.x + 30, middle), NSMakePoint(now[1].box.x + 10, middle));
    std::string stored;
    for (const auto &[key, value] : state().config) {
        if (!fresh.contains(key) || fresh.at(key) != value) stored += key + "=" + value + "\n";
    }
    CHECK_STR(stored, recorded("columns"), "a column made narrower and one moved are stored as before, and nothing else");
    const Panel other;
    const auto there = other.input->headerPlan({bar.w, bar.h}, bar).cells, here = after.input->headerPlan({bar.w, bar.h}, bar).cells;
    CHECK(there.size() == here.size() && there[1].title == here[1].title && there[1].box.w == here[1].box.w, "and the next panel has them");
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
    Panel after;
    std::string shown;
    g_onMenu = [&](NSMenu *menu) { shown = linesOf(menu); };
    const NSPoint row = *after.track(5);
    [after.on().list() rightMouseDown:after.mouse(NSEventTypeRightMouseDown, row)];
    std::string before = recorded("track menu");
    const size_t styles = before.find("\nDisplay Style\n");
    CHECK(styles != std::string::npos, "with its styles");
    // Add Note came after what was recorded.
    before.insert(before.find("\n-\n", styles) + 1, "Add Note\n  Above This Track...\n  Over This Track...\n  Above This Album...\n  At End of Playlist...\n");
    CHECK_STR(shown, before, "the same track menu");
    CHECK_STR(chosen(0).substr(0, 9), "000011000", "for the same tracks");

    SimPlaylistPanelPart *bar = after.on().part(PanelPart::Header);
    const NSPoint onBar = [bar convertPoint:NSMakePoint(300, 10) toView:nil];
    shown.clear();
    [bar rightMouseDown:after.mouse(NSEventTypeRightMouseDown, onBar)];
    CHECK_STR(shown, recorded("column menu"), "the same column menu");
}

// --- The find bar and the tag field ---

static void testFind() {
    addPlaylist("A", 90);
    for (const auto &item : state().playlists[0].items) fake_host::tags[item->get_path()] = {{"title", {item->track.texts.at("%title%")}}};
    Panel p;
    const NSRect whole = p.scroll().frame;
    [p.window makeFirstResponder:p.on().list()];
    CHECK([p.on().list() performKeyEquivalent:p.key(@"f", NSEventModifierFlagCommand)], "Command+F");
    settle(0.02);
    SimPlaylistFindBar *bar = p.on().findBar();
    CHECK(bar && bar.hasFocus, "opens the bar");
    if (!bar) return;
    CHECK_STR(rectText(bar.frame) + "\n", recorded("find bar"), "where it was");
    lies(p, "find", "with the list beside it");
    bar.onTextChanged(@"track 77");
    CHECK(waitFor([&] { return p.track(77).has_value(); }), "what is typed is found and shown");
    p.settled();
    CHECK(bar.canStep && bar.status.length > 0, "and counted");
    bar.onEscape();
    settle(0.02);
    CHECK(!p.on().findBar() && p.window.firstResponder == p.on().list(), "Escape closes it");
    CHECK(NSEqualRects(p.scroll().frame, whole), "and the list has its room back");
}

static void testTagField() {
    addPlaylist("A", 90);
    Panel p;
    const auto open = [&]() -> SimPlaylistTagField * {
        CHECK(p.on().openTagField({.frame = {200, 40, 120, 22}, .text = "Old"}), "opens");
        return p.on().tagField();
    };
    SimPlaylistTagField *field = open();
    CHECK(field.hasFocus && [field.stringValue isEqualToString:@"Old"], "with the focus and the text");
    field.currentEditor.string = @"New";
    CHECK_STR(p.on().tagFieldText(), "New", "what is typed");
    p.on().moveTagField({200, 80, 120, 22});
    CHECK(NSMinY(field.frame) == 80 && field.hasFocus, "moves with its row");
    p.on().closeTagField(true);
    CHECK(!field.superview && !p.on().tagField() && p.window.firstResponder == p.on().list(), "closes to the list at once");
    field = open();
    p.on().closeTagField(false);
    CHECK(!field.superview, "or in the next turn");
    settle(0.02);
    CHECK(p.window.firstResponder == p.on().list(), "to the list too");
}

// --- Around the panel ---

static void tellWindow(NSWindow *window, NSNotificationName name) {
    [NSNotificationCenter.defaultCenter postNotificationName:name object:window];
    settle(0.05);
}

// What is selected has other colours in the key window.
static void testKeyWindow() {
    addPlaylist("A", 30);
    for (const bool selected : {false, true}) {
        state().playlists[0].selected[2] = selected;
        Panel after;
        NSData *was = pixels(after.view(), after.view().visibleRect);
        for (const bool key : {true, false}) {
            g_keyWindow = key;
            g_redraws.clear();
            tellWindow(after.window, key ? NSWindowDidBecomeKeyNotification : NSWindowDidResignKeyNotification);
            CHECK_EQ(g_redraws.size(), selected ? 1 : 0, "its selection is drawn anew, and nothing without one");
            lies(after, "keywindow", key ? "in the key window" : "in another window");
            NSData *is = pixels(after.view(), after.view().visibleRect);
            CHECK_EQ(differing(was, is) > 0, selected, "in other colours");
            was = is;
        }
    }
}

// A second click on the title of a track in a real file opens its tag. Minimising the window ends nothing.
static void testMinimised() {
    addPlaylist("A", 9);
    const std::string path = state().profile + "/one";
    fclose(fopen(path.c_str() + strlen("file://"), "w"));
    fake_host::Track track = state().playlists[0].items[1]->track;
    track.path = path;
    fake_host::tags[path] = {{"title", {track.texts.at("%title%")}}};
    state().playlists[0].items[1] = std::make_shared<metadb_handle>(track);
    g_keyWindow = true;
    const auto fieldOf = [](NSView *list) -> SimPlaylistTagField * {
        for (NSView *view in list.subviews) if ([view isKindOfClass:SimPlaylistTagField.class]) return (SimPlaylistTagField *)view;
        return nil;
    };
    const auto minimise = [](NSWindow *window, bool on) {
        g_minimised = on;
        g_keyWindow = !on;
        tellWindow(window, on ? NSWindowDidResignKeyNotification : NSWindowDidBecomeKeyNotification);
        tellWindow(window, on ? NSWindowDidMiniaturizeNotification : NSWindowDidDeminiaturizeNotification);
    };
    const auto openField = [&](const Panel &after) {
        NSView *list = after.view();
        NSPoint at = NSZeroPoint;
        for (const auto &row : after.plan().rows) {
            if (row.index != 1) continue;
            for (const auto &text : row.texts) {
                if (text.place == 2) at = [after.on().list() convertPoint:NSMakePoint(text.line.x + 3, text.line.y + text.line.h / 2) toView:nil];
            }
        }
        g_mouse = at;
        [list.window makeFirstResponder:list];
        for (int i = 0; i < 2; i++) {
            [list mouseDown:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:at modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                           windowNumber:list.window.windowNumber context:nil eventNumber:100 + i clickCount:1 pressure:1]];
            [list mouseUp:[NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:at modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                         windowNumber:list.window.windowNumber context:nil eventNumber:100 + i clickCount:1 pressure:1]];
            settle(NSEvent.doubleClickInterval + 0.1);
        }
        waitFor([&] { return fieldOf(list) != nil; });
    };
    {
        const Panel after;
        NSView *list = after.view();
        openField(after);
        CHECK(waitFor([&] { return fieldOf(list) != nil; }), "the field opens");
        SimPlaylistTagField *field = fieldOf(list);
        if (!field) return;
        field.currentEditor.string = @"Typed";
        state().log.clear();
        minimise(list.window, true);
        CHECK(fieldOf(list) == field, "it stays in a minimised window");
        minimise(list.window, false);
        CHECK(fieldOf(list) == field && [field.currentEditor.string isEqualToString:@"Typed"], "with what is typed");
        CHECK_EQ(std::ranges::count_if(state().log, [](const std::string &line) { return line.starts_with("write tags"); }), 0, "and nothing is written");
        NSView *root = after.on().root();
        root.hidden = YES;
        CHECK(!fieldOf(list), "hidden, the panel gives it up");
        root.hidden = NO;
    }
    {   // Straight into another window, with no way out between.
        const Panel after;
        NSView *list = after.view();
        openField(after);
        SimPlaylistTagField *field = fieldOf(list);
        CHECK(field != nil, "the field opens again");
        field.currentEditor.string = @"Typed";
        state().log.clear();
        NSWindow *other = [[QuietWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 400) styleMask:NSWindowStyleMaskBorderless
                                                           backing:NSBackingStoreBuffered defer:YES];
        other.releasedWhenClosed = NO;
        [other.contentView addSubview:after.on().root()];
        CHECK(list.window == other && !fieldOf(list), "the field goes as the panel moves");
        settle(0.05);
        CHECK(!fieldOf(list), "and stays away");
        CHECK_EQ(std::ranges::count_if(state().log, [](const std::string &line) { return line.starts_with("write tags"); }), 0, "with nothing written");
    }
    g_mouse = NSMakePoint(-1000, -1000);
    g_keyWindow = false;
}

static void testBrowser() {
    addPlaylist("A", 60);
    state().numbers["jl.browsing.enabled"] = 1;
    SimPlaylistCallbackManager::instance().initCallbacks();
    simplaylist::startPlayRouter();
    settle(0.05);
    Panel first(@{@"jl_bind": @"role:browser"});
    settle(0.05);
    CHECK_EQ(state().playlists.size(), 2, "a panel that opens has the Browser made");
    // The fake host tells of neither the playlist that was made nor its tracks: these find both.
    CHECK(simplaylist::showTracksAt(0, {1, 2, 3, 4}), "a Show");
    settle(0.05);
    Panel after(@{@"jl_bind": @"role:browser"}), plain;
    CHECK(after.track(0).has_value(), "its tracks");
    lies(after, "browser", "the Browser");
    SimPlaylistPanelPart *now = after.on().part(PanelPart::Band);
    CHECK(!now.button.hidden, "the band's button shows");
    CHECK_STR(jl::str(now.button.title) + "\n" + after.at().bandText() + "\n" + rectText(now.frame) + "\n" + rectText(now.button.frame) + "\n",
              recorded("browser band"), "it says and offers what it did, where it did");
    CHECK([after.controller isBrowserPanel] && [after.controller showsBrowserPlaylist], "it says that it shows the Browser");
    CHECK(![plain.controller isBrowserPanel] && ![plain.controller showsBrowserPlaylist], "another doesn't");
    CHECK(SimPlaylistViewIsInBrowserPanel(now.button) && !SimPlaylistViewIsInBrowserPanel(plain.on().list()), "nor do its views");
    CHECK(SimPlaylistVisibleBrowserPanelExists() && SimPlaylistBrowserOnScreen(), "it can be seen");
    NSMutableArray<NSString *> *went = [NSMutableArray array];
    after.controller.backToResults = ^{ [went addObject:@"back"]; };
    after.controller.switchSource = ^BOOL(NSInteger delta) { [went addObject:delta < 0 ? @"left" : @"right"]; return YES; };
    after.controller.toField = ^{ [went addObject:@"field"]; };
    SimPlaylistPanelList *list = after.on().list();
    [after.window makeFirstResponder:list];
    const auto press = [&](unichar key, NSEventModifierFlags flags) { [list keyDown:after.key([NSString stringWithFormat:@"%C", key], flags)]; };
    after.click(list, *after.track(0));
    press(NSLeftArrowFunctionKey, NSEventModifierFlagFunction | NSEventModifierFlagNumericPad);
    press(NSRightArrowFunctionKey, NSEventModifierFlagFunction | NSEventModifierFlagNumericPad);
    press(NSUpArrowFunctionKey, NSEventModifierFlagFunction | NSEventModifierFlagNumericPad);
    CHECK_STR(jl::str([went componentsJoinedByString:@" "]), "left right field", "its keys reach the search it is part of");
}

static void testWelcome() {
    addPlaylist("A", 300);
    Panel after;
    const auto look = [&](const jl::simplaylist::PreviewLook &shown, const char *what) {
        for (const auto &panel : simplaylist::openPanels().alive()) panel->previewLook(shown);
        lies(after, "welcome", what);
    };
    look({.displayStyle = 1}, "the welcome sheet shows Rows");
    look({.displayStyle = 2, .gridTileSize = 0}, "and Grid");
    look({.displayStyle = 0, .displaySize = 2, .rowHeight = 28}, "and a large List");
    for (const auto &panel : simplaylist::openPanels().alive()) panel->endLook(false);
    lies(after, "welcome", "Skip");
}

// The list of operations, never on the screen.
@interface QuietStatusList : SimPlaylistStatusPopover
@end
@implementation QuietStatusList {
    BOOL _up;
}
- (BOOL)showRelativeToView:(NSView *)view { return _up = YES; }
- (BOOL)shown { return _up; }
- (void)close {
    if (!std::exchange(_up, NO)) return;
    [self.delegate statusPopoverDidClose:self];
}
@end

struct Providers final : jl::simplaylist::StatusProviders {
    std::vector<jl::simplaylist::status::Item> all = {{.id = 1, .title = "One"}, {.id = 2, .title = "Two"}};
    std::function<void()> changed;
    size_t find(std::function<void()> tell) override { return changed = std::move(tell), 1; }
    bool line(size_t, jl::simplaylist::status::Line &out) override { return out = {.text = "Copying", .done = 2, .total = 8}, true; }
    std::vector<jl::simplaylist::status::Item> items(size_t) override { return all; }
    void takeBack() override {}
    void forget() override {}
    bool guarded(const char *, const std::function<void()> &body) override { return body(), true; }
};

static void testStatus() {
    addPlaylist("A", 60);
    static auto *const providers = new Providers();
    static const std::shared_ptr<jl::Clock> clock = jl::makeClock();
    g_status = new jl::simplaylist::StatusFlow(*providers, simplaylist::openPanels(), simplaylist::hostExecutor(), *clock, simplaylist::hostQuitGate());
    Panel p;
    SimPlaylistPanelPart *pill = p.on().part(PanelPart::StatusPill);
    CHECK(pill.hidden, "no pill before the first draw");
    pixels(p.on().list(), p.on().list().visibleRect);
    CHECK(waitFor([&] { return !pill.hidden; }), "the line shows after it");
    const NSRect list = p.on().scroll().frame;
    CHECK([pill.toolTip isEqualToString:@"Copying"], "the whole line is its tip");
    CHECK(NSContainsRect(list, pill.frame) && NSMidX(pill.frame) > NSMidX(list) && NSMidY(pill.frame) < NSMidY(list), "in the list's lower right corner");
    pixels(p.on().list(), p.on().list().visibleRect);
    p.controller.view.frame = NSMakeRect(0, 0, 800, 500);
    settle(0.02);
    CHECK(NSMaxX(pill.frame) > 600, "it follows the corner");

    constexpr int64_t kDay = 24 * 3600 * 1000;
    const int64_t today = (int64_t)(NSDate.date.timeIntervalSince1970 * 1000);
    providers->all = {{.id = 1, .title = "Today", .startedMs = today}, {.id = 2, .title = "Before", .startedMs = today - 3 * kDay},
                      {.id = 3, .title = "Last year", .startedMs = today - 365 * kDay}};
    QuietStatusList *shown = [[QuietStatusList alloc] init];
    p.on().setStatusList(shown);
    CHECK(p.input->pillPressed(), "the pill opens the list");
    CHECK_EQ(shown.rows.count, 3, "a row for each");
    NSDateFormatter *words = [[NSDateFormatter alloc] init];
    words.dateStyle = NSDateFormatterNoStyle;
    words.timeStyle = NSDateFormatterShortStyle;
    const auto at = [&](int64_t ms) { return [NSDate dateWithTimeIntervalSince1970:(double)ms / 1000]; };
    CHECK_STR(jl::str(shown.rows[0].time), "Started " + jl::str([words stringFromDate:at(today)]), "today's with its time");
    words.dateStyle = NSDateFormatterShortStyle;
    CHECK_STR(jl::str(shown.rows[1].time), "Started " + jl::str([words stringFromDate:at(today - 3 * kDay)]), "an older one with its date");
    CHECK_STR(jl::str(shown.rows[2].time), "Started " + jl::str([words stringFromDate:at(today - 365 * kDay)]), "and one of last year");
    CHECK(!p.input->pillPressed(), "and closes it");
    CHECK(p.input->pillPressed() && shown.shown, "open again");
    NSWindow *other = [[QuietWindow alloc] initWithContentRect:NSMakeRect(0, 0, 800, 500) styleMask:NSWindowStyleMaskBorderless
                                                       backing:NSBackingStoreBuffered defer:YES];
    other.releasedWhenClosed = NO;
    [other.contentView addSubview:p.on().root()];
    CHECK(!shown.shown && !pill.hidden, "moved to another window, the panel closes it and keeps its line");
    g_status->stopForQuit();
}

// --- Scrolling ---

static void testScrolling() {
    addPlaylist("A", 3000);
    Panel p;
    const double whole = NSHeight(p.on().list().frame), seen = NSHeight(p.clip().bounds);
    p.scrollTo(whole - seen);
    CHECK(p.track(2999), "the end is there");
    p.scrollTo(30000);
    const int64_t first = p.plan().rows.front().index;
    CHECK(first > 500, "the middle has its rows");
    p.on().setDocument({600, whole}, {0, 1000});
    CHECK_NEAR(p.top(), 1000, 0.01, "the controller's own move");
    CHECK(p.plan().rows.front().index < first, "is drawn there");
    const jl::Size size = p.on().listSize();
    CHECK_NEAR(size.w, NSWidth(p.clip().bounds), 0.01, "the size without the bars");
    CHECK(!p.on().scrollHeld(), "nobody holds the bar");
    [NSNotificationCenter.defaultCenter postNotificationName:NSScrollViewWillStartLiveScrollNotification object:p.on().scroll()];
    CHECK(!p.on().scrollHeld(), "nor in a gesture, with no button down");
    [NSNotificationCenter.defaultCenter postNotificationName:NSScrollViewDidEndLiveScrollNotification object:p.on().scroll()];
    [p.window makeFirstResponder:p.on().list()];
    [p.on().list() keyDown:p.key([NSString stringWithFormat:@"%C", (unichar)NSEndFunctionKey], NSEventModifierFlagFunction)];
    p.settled();
    CHECK(p.track(2999), "End");
}

int main(int argc, char **argv) {
    begin();
    g_art.placeholder = AlbumArtPlaceholder.placeholderImage;
    return runCases(argc, argv,
                    {{"looks", testLooks}, {"settings", testSettings}, {"sizes", testSizes}, {"glass", testGlass}, {"bare", testBare}, {"band", testBand},
                     {"playlists", testPlaylists}, {"closed", testClosed}, {"quit", testQuit}, {"selection", testSelection}, {"hands", testHands}, {"drops", testDrops}, {"drag of a closed panel", testDragOfClosed},
                     {"columns", testColumns}, {"menus", testMenus}, {"find", testFind}, {"tag field", testTagField}, {"key window", testKeyWindow}, {"minimised", testMinimised}, {"browser", testBrowser}, {"welcome", testWelcome}, {"status", testStatus},
                     {"scrolling", testScrolling}});
}
