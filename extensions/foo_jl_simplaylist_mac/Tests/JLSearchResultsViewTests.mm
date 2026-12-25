//
//  JLSearchResultsViewTests.mm
//  foo_simplaylist_mac
//
//  The jl_search element's result sections (UI/JLSearchResultsView.h, U3-1 P3), in a borderless window: an item's frame
//  is its index's line; selection lands on usable items only, the first usable one on request, and survives new items
//  while the item there stays usable; Up and Down skip stale rows, placeholders, titles and blanks, Up from the first and
//  Esc go to the field; Return, Enter and Shift+Return are Return, Option+Return Show, Q Queue, none without a selection;
//  a click selects a usable item and takes focus, a double-click is Return, a click on a header marks its source, a
//  click on a stale row does nothing; the rows are a list whose children are the usable items, labelled "title,
//  subtitle, section"; drags of the refused types get none; the durations' text; the background's fill and glass, the fill
//  kept inside the bounds; a selection past the bottom scrolls into view. Drags (U3-1 P5): a usable row's dragging item
//  is the element's writer at its line, none for an inert item (the writer not asked) or a nil writer, Copy in both
//  contexts; a press drags its item once it moves 4 points, nothing after new items; a result track's one item (SimPlaylistDragItem.h's trackDragItem): a mac-volume track's promise keeps its
//  promised URL, the text URL only behind textIsTheTrack, a local file's a plain file URL, each with the entity list read
//  back as a drop reads it; a remote track's a plain item with its location, a missing file's the entities alone. A
//  promise written to a pasteboard (K4): public.file-url and the entities among its types before any read, then read with
//  FileURLsOnly, as Playlist Organizer's drop reads it: the path the host answers, through a symlink too; with no answer
//  the text path where the host's stats are the file's; with no answer and no stats no file, the entities still there.
//  Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/JLSearchResultsView.mm src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/JLSearchResultsView.h"
#import "../src/UI/SimPlaylistDragItem.h"
#import "TestHarness.h"
#include "../../../shared/jl_pasteboard.h"

#include <sys/stat.h>

#include <cmath>
#include <optional>
#include <utility>
#include <vector>

// Behind a window under test: a key nobody takes ends here, where AppKit would play the alert sound.
@interface UntakenKeys : NSResponder
@end

@implementation UntakenKeys
- (void)keyDown:(NSEvent *)event {
}
@end

static void endKeysQuietly(NSWindow *window) {
    static UntakenKeys *const end = [[UntakenKeys alloc] init];   // a window doesn't hold its next responder
    if (!window.nextResponder) window.nextResponder = end;
}

@interface JLTestFlippedView : NSView
@end

@implementation JLTestFlippedView
- (BOOL)isFlipped {
    return YES;
}
@end

// Draws its bounds red: what the field shows in testFillInBounds.
@interface JLTestRedView : NSView
@end

@implementation JLTestRedView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    [[NSColor redColor] setFill];
    NSRectFill(self.bounds);
}
@end

// Counts the keys that come to it.
@interface JLTestNextResponder : NSResponder
@property (nonatomic) int keys;
@end

@implementation JLTestNextResponder
- (void)keyDown:(NSEvent *)event {
    self.keys++;
}
@end

namespace {

JLSearchResultItem *makeItem(JLSearchResultItemType type, JLSearchResultRowState state, NSInteger source, NSString *title,
                             NSString *section = @"") {
    JLSearchResultItem *item = [[JLSearchResultItem alloc] init];
    item.type = type;
    item.state = state;
    item.source = source;
    item.title = title;
    item.section = section;
    item.usable = (type == JLSearchResultItemRow || type == JLSearchResultItemShowAll) && state == JLSearchResultRowFilled;
    return item;
}

// 0 header, 1 title, 2 a row, 3 stale, 4 a placeholder, 5 a row with a badge, 6 title, 7 blank, 8 header, 9 Show all.
NSArray<JLSearchResultItem *> *sample() {
    JLSearchResultItem *one = makeItem(JLSearchResultItemRow, JLSearchResultRowFilled, 0, @"One", @"Tracks");
    one.subtitle = @"Artist";
    one.detail = @"Album";
    one.duration = 187;
    JLSearchResultItem *two = makeItem(JLSearchResultItemRow, JLSearchResultRowFilled, 0, @"Two", @"Tracks");
    two.badge = @"MAX";
    two.badgeNote = @"Max quality";
    return @[makeItem(JLSearchResultItemSourceHeader, JLSearchResultRowFilled, 0, @"Local"),
             makeItem(JLSearchResultItemSectionTitle, JLSearchResultRowFilled, 0, @"Tracks", @"Tracks"),
             one,
             makeItem(JLSearchResultItemRow, JLSearchResultRowStale, 0, @"Old", @"Tracks"),
             makeItem(JLSearchResultItemRow, JLSearchResultRowPlaceholder, 0, @"", @"Tracks"),
             two,
             makeItem(JLSearchResultItemSectionTitle, JLSearchResultRowFilled, 0, @"Albums", @"Albums"),
             makeItem(JLSearchResultItemRow, JLSearchResultRowBlank, 0, @"", @"Albums"),
             makeItem(JLSearchResultItemSourceHeader, JLSearchResultRowFilled, 1, @"Elsewhere"),
             makeItem(JLSearchResultItemShowAll, JLSearchResultRowFilled, 1, @"Show all (12)")];
}

struct Recorder {
    std::vector<NSInteger> selects;
    std::vector<std::pair<JLSearchResultVerb, NSInteger>> verbs;
    std::vector<NSInteger> marks;
    int toField = 0;
};

struct Host {
    NSWindow *window = nil;
    JLSearchResultsView *view = nil;
};

Host makeHost(Recorder *recorder, NSRect frame = NSMakeRect(0, 0, 320, 400)) {
    Host host;
    host.window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:NSWindowStyleMaskBorderless
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    host.window.releasedWhenClosed = NO;
    endKeysQuietly(host.window);
    host.view = [[JLSearchResultsView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    host.window.contentView = host.view;
    host.view.onSelect = ^(NSInteger index) {
        recorder->selects.push_back(index);
    };
    host.view.onVerb = ^(JLSearchResultVerb verb, NSInteger index) {
        recorder->verbs.emplace_back(verb, index);
    };
    host.view.onMarkSource = ^(NSInteger source) {
        recorder->marks.push_back(source);
    };
    host.view.onMoveToField = ^{
        recorder->toField++;
    };
    host.view.items = sample();
    return host;
}

NSEvent *key(NSString *characters, NSEventModifierFlags flags = 0, NSString *plain = nil) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:flags
                           timestamp:0
                        windowNumber:0
                             context:nil
                          characters:characters
         charactersIgnoringModifiers:plain ?: characters
                           isARepeat:NO
                             keyCode:0];
}

NSString *character(unichar c) {
    return [NSString stringWithCharacters:&c length:1];
}

// A click at the middle of item index's line, in the window's coordinates.
NSEvent *clickOn(const Host &host, NSInteger index, NSInteger clicks = 1) {
    NSView *rows = host.view.rowsView;
    const NSRect line = [host.view frameOfItemAtIndex:index];
    const NSPoint point = [rows convertPoint:NSMakePoint(NSMidX(line), NSMidY(line)) toView:nil];
    return [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                              location:point
                         modifierFlags:0
                             timestamp:0
                          windowNumber:host.window.windowNumber
                               context:nil
                           eventNumber:0
                            clickCount:clicks
                              pressure:1];
}

void testFrames() {
    g_context = "frames";
    Recorder recorder;
    Host host = makeHost(&recorder);
    const CGFloat h = [JLSearchResultsView lineHeight], top = [JLSearchResultsView topPadding];
    bool ok = true;
    for (NSInteger i = 0; i < 10; i++) {
        const NSRect frame = [host.view frameOfItemAtIndex:i];
        ok = ok && std::abs(NSMinY(frame) - (top + i * h)) < 0.01 && std::abs(NSHeight(frame) - h) < 0.01;
        ok = ok && [host.view itemIndexAtPoint:NSMakePoint(10, NSMidY(frame))] == i;
    }
    CHECK(ok, "each item at its index's line, and the point there finds it");
    CHECK([host.view itemIndexAtPoint:NSMakePoint(10, top + 10 * h + 1)] == -1, "below the last: none");
    CHECK([host.view itemIndexAtPoint:NSMakePoint(10, 1)] == -1, "in the top padding: none");
    CHECK(NSIsEmptyRect([host.view frameOfItemAtIndex:10]), "no frame past the items");
    CHECK(host.view.rowsView.frame.size.height >= 400, "the rows cover the view");
}

void testSelection() {
    g_context = "selection";
    Recorder recorder;
    Host host = makeHost(&recorder);
    CHECK(host.view.selectedIndex == -1, "none at first");
    CHECK([host.view selectFirstUsable] && host.view.selectedIndex == 2, "the first usable item");
    CHECK(recorder.selects == std::vector<NSInteger>({2}), "told once");
    host.view.selectedIndex = 3;
    CHECK(host.view.selectedIndex == -1, "a stale row can't be selected");
    host.view.selectedIndex = 1;
    CHECK(host.view.selectedIndex == -1, "nor a title");
    host.view.selectedIndex = 5;
    CHECK(host.view.selectedIndex == 5 && recorder.selects.size() == 1, "set by the element: selected, not told");
    host.view.items = sample();
    CHECK(host.view.selectedIndex == 5, "new items, the one there still usable: kept");
    NSMutableArray<JLSearchResultItem *> *changed = [sample() mutableCopy];
    changed[5] = makeItem(JLSearchResultItemRow, JLSearchResultRowStale, 0, @"Two", @"Tracks");
    host.view.items = changed;
    CHECK(host.view.selectedIndex == -1, "the one there stale now: cleared");
    host.view.items = @[makeItem(JLSearchResultItemRow, JLSearchResultRowPlaceholder, 0, @"")];
    CHECK(![host.view selectFirstUsable] && host.view.selectedIndex == -1, "nothing usable: none");
}

void testKeys() {
    g_context = "keys";
    Recorder recorder;
    Host host = makeHost(&recorder);
    NSView *rows = host.view.rowsView;
    CHECK([host.window makeFirstResponder:rows] && host.view.hasFocus, "the rows take focus");
    [rows keyDown:key(character(NSDownArrowFunctionKey))];
    CHECK(host.view.selectedIndex == 2, "Down with none: the first usable item");
    [rows keyDown:key(character(NSDownArrowFunctionKey))];
    CHECK(host.view.selectedIndex == 5, "Down skips the stale row and the placeholder");
    [rows keyDown:key(character(NSDownArrowFunctionKey))];
    CHECK(host.view.selectedIndex == 9, "and the title, the blank and the header");
    [rows keyDown:key(character(NSDownArrowFunctionKey))];
    CHECK(host.view.selectedIndex == 9, "past the last: stays");
    [rows keyDown:key(character(NSUpArrowFunctionKey))];
    [rows keyDown:key(character(NSUpArrowFunctionKey))];
    CHECK(host.view.selectedIndex == 2 && recorder.toField == 0, "Up back to the first");
    CHECK(recorder.selects == std::vector<NSInteger>({2, 5, 9, 5, 2}), "each move told");
    [rows keyDown:key(character(NSUpArrowFunctionKey))];
    CHECK(recorder.toField == 1, "Up on the first: the field");
    [rows keyDown:key(character(0x1b))];
    CHECK(recorder.toField == 2, "Esc: the field");
}

// S46: Left and Right go between the sources.
void testSourceKeys() {
    g_context = "source keys";
    Recorder recorder;
    Host host = makeHost(&recorder);
    NSView *rows = host.view.rowsView;
    [host.window makeFirstResponder:rows];
    [rows keyDown:key(character(NSRightArrowFunctionKey))];
    CHECK(host.view.selectedIndex == -1, "nothing selected: nothing");
    host.view.selectedIndex = 5;
    [rows keyDown:key(character(NSRightArrowFunctionKey))];
    CHECK(host.view.selectedIndex == 9, "Right: the next source's first usable item");
    [rows keyDown:key(character(NSRightArrowFunctionKey))];
    CHECK(host.view.selectedIndex == 9, "at the last source: stays");
    [rows keyDown:key(character(NSLeftArrowFunctionKey))];
    CHECK(host.view.selectedIndex == 2, "Left: the source before, its first usable item");
    [rows keyDown:key(character(NSLeftArrowFunctionKey))];
    CHECK(host.view.selectedIndex == 2 && recorder.toField == 0, "at the first source: stays");
    CHECK(recorder.selects == std::vector<NSInteger>({9, 2}), "each move told");
    CHECK([host.view selectFirstUsableOfSource:1] && host.view.selectedIndex == 9, "a source's first");
    CHECK([host.view selectFirstUsableOfSource:7] && host.view.selectedIndex == 2, "of one with none: the first of all");
}

void testVerbs() {
    g_context = "verbs";
    Recorder recorder;
    Host host = makeHost(&recorder);
    NSView *rows = host.view.rowsView;
    [host.window makeFirstResponder:rows];
    [rows keyDown:key(@"\r")];
    CHECK(recorder.verbs.empty(), "Return with nothing selected: nothing");
    host.view.selectedIndex = 5;
    [rows keyDown:key(@"\r")];
    [rows keyDown:key(@"\r", NSEventModifierFlagShift)];
    [rows keyDown:key(character(NSEnterCharacter))];
    [rows keyDown:key(@"\r", NSEventModifierFlagOption)];
    [rows keyDown:key(@"q")];
    [rows keyDown:key(@"Q", NSEventModifierFlagShift)];
    [rows keyDown:key(@"q", NSEventModifierFlagCommand)];
    const std::vector<std::pair<JLSearchResultVerb, NSInteger>> expected = {
        {JLSearchResultVerbReturn, 5}, {JLSearchResultVerbReturn, 5}, {JLSearchResultVerbReturn, 5},
        {JLSearchResultVerbShow, 5},   {JLSearchResultVerbQueue, 5},  {JLSearchResultVerbQueue, 5}};
    CHECK(recorder.verbs == expected, "Return, Shift+Return, Enter; Option+Return; Q, Shift+Q; Cmd+Q not ours");
    recorder.verbs.clear();
    [rows keyDown:key(@"\u00B4q", 0, @"q")];
    [rows keyDown:key(@"", 0, @"q")];
    [rows keyDown:key(@"\u00B4Q", NSEventModifierFlagShift, @"Q")];
    CHECK(recorder.verbs == std::vector(3, std::pair(JLSearchResultVerbQueue, (NSInteger)5)), "Q after a dead key is Q");
}

void testMouse() {
    g_context = "the mouse";
    Recorder recorder;
    Host host = makeHost(&recorder);
    NSView *rows = host.view.rowsView;
    [rows mouseDown:clickOn(host, 8)];
    CHECK(recorder.marks == std::vector<NSInteger>({1}) && host.view.selectedIndex == -1, "a header: its source marked");
    [rows mouseDown:clickOn(host, 3)];
    CHECK(host.view.selectedIndex == -1 && recorder.selects.empty() && !host.view.hasFocus, "a stale row: nothing");
    [rows mouseDown:clickOn(host, 4)];
    [rows mouseDown:clickOn(host, 1)];
    CHECK(host.view.selectedIndex == -1 && recorder.selects.empty(), "a placeholder, a title: nothing");
    [rows mouseDown:clickOn(host, 2)];
    CHECK(host.view.selectedIndex == 2 && host.view.hasFocus, "a row: selected, and focus");
    CHECK(recorder.verbs.empty(), "one click: no verb");
    [rows mouseDown:clickOn(host, 9, 2)];
    CHECK(host.view.selectedIndex == 9 && recorder.verbs.size() == 1 && recorder.verbs[0].first == JLSearchResultVerbReturn &&
              recorder.verbs[0].second == 9,
          "a double-click on Show all: Return");
}

void testAccessibility() {
    g_context = "accessibility";
    Recorder recorder;
    Host host = makeHost(&recorder);
    NSView *rows = host.view.rowsView;
    CHECK(rows.isAccessibilityElement && [rows.accessibilityRole isEqualToString:NSAccessibilityListRole], "a list");
    NSArray *children = rows.accessibilityChildren;
    CHECK(children.count == 3, "the usable items only: no stale row, placeholder, title or header");
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    for (id child in children) [labels addObject:[child accessibilityLabel] ?: @""];
    NSArray<NSString *> *expected = @[@"One, Artist, Tracks", @"Two, Tracks", @"Show all (12)"];
    CHECK([labels isEqualToArray:expected], "title, subtitle, section");
    CHECK(rows.accessibilitySelectedChildren.count == 0, "nothing selected");
    host.view.selectedIndex = 5;
    CHECK(rows.accessibilitySelectedChildren.count == 1 &&
              [[rows.accessibilitySelectedChildren.firstObject accessibilityLabel] isEqualToString:@"Two, Tracks"],
          "the selected row");
    CHECK([[JLSearchResultsView accessibilityLabelOf:sample()[3]] isEqualToString:@""], "a stale row has no label");
}

void testDrops() {
    g_context = "drops";
    Recorder recorder;
    Host host = makeHost(&recorder);
    [host.view refuseDragTypes:@[NSPasteboardTypeFileURL, @"com.example.entities"]];
    CHECK([host.view.rowsView.registeredDraggedTypes containsObject:NSPasteboardTypeFileURL] &&
              [host.view.registeredDraggedTypes containsObject:@"com.example.entities"],
          "the types registered");
    id<NSDraggingDestination> view = (id<NSDraggingDestination>)host.view;
    id<NSDraggingDestination> rows = (id<NSDraggingDestination>)host.view.rowsView;
    // No drag runs here: the refusal doesn't read its info.
    id<NSDraggingInfo> info = (id<NSDraggingInfo>)[NSNull null];
    CHECK([view draggingEntered:info] == NSDragOperationNone && [rows draggingEntered:info] == NSDragOperationNone &&
              [rows draggingUpdated:info] == NSDragOperationNone && ![rows performDragOperation:info],
          "and refused");
}

// U3-1 P5: a usable row's dragging item is the writer at the row's line; an inert item asks no writer; a nil writer starts
// no drag; Copy in both contexts.
void testDragStart() {
    g_context = "drag start";
    Recorder recorder;
    Host host = makeHost(&recorder);
    CHECK([host.view draggingItemAtIndex:2] == nil, "no writer block, no drag");
    __block std::vector<NSInteger> asked;
    NSURL *file = [NSURL fileURLWithPath:@"/tmp/one.flac" isDirectory:NO];
    host.view.dragWriter = ^id<NSPasteboardWriting>(NSInteger index) {
        asked.push_back(index);
        return index == 2 ? file : nil;
    };
    NSDraggingItem *item = [host.view draggingItemAtIndex:2];
    CHECK(item && item.item == (id)file, "a row's item is its writer");
    CHECK(item && NSEqualRects(item.draggingFrame, [host.view frameOfItemAtIndex:2]), "at its line");
    for (NSInteger inert : {0, 1, 3, 4, 7, 8, -1, 99}) {
        CHECK([host.view draggingItemAtIndex:inert] == nil, "an inert item drags nothing");
    }
    CHECK(asked == std::vector<NSInteger>({2}), "and asks no writer");
    CHECK([host.view draggingItemAtIndex:5] == nil, "a nil writer (a container row) drags nothing");
    CHECK(asked.size() == 2 && asked[1] == 5, "having asked");
    CHECK([host.view dragOperationMaskForContext:NSDraggingContextOutsideApplication] == NSDragOperationCopy &&
              [host.view dragOperationMaskForContext:NSDraggingContextWithinApplication] == NSDragOperationCopy,
          "Copy in both contexts");
}

// A drag event at item index's line, dy points below where clickOn presses.
NSEvent *dragOn(const Host &host, NSInteger index, CGFloat dy) {
    NSView *rows = host.view.rowsView;
    const NSRect line = [host.view frameOfItemAtIndex:index];
    const NSPoint point = [rows convertPoint:NSMakePoint(NSMidX(line), NSMidY(line) + dy) toView:nil];
    return [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged
                              location:point
                         modifierFlags:0
                             timestamp:0
                          windowNumber:host.window.windowNumber
                               context:nil
                           eventNumber:0
                            clickCount:1
                              pressure:1];
}

// A press and a drag through the rows view's own mouse methods. The writer gives nil, so no drag session starts: what
// counts is whether it was asked, and for which item. A move under 4 points asks nothing; past it the pressed item is
// asked once. New items between the press and the move (Local's next delivery) leave nothing to drag: the item now at
// that index isn't the one pressed.
void testDragPress() {
    g_context = "drag press";
    Recorder recorder;
    Host host = makeHost(&recorder);
    __block std::vector<NSInteger> asked;
    host.view.dragWriter = ^id<NSPasteboardWriting>(NSInteger index) {
        asked.push_back(index);
        return nil;
    };
    NSView *rows = host.view.rowsView;
    [rows mouseDown:clickOn(host, 2)];
    [rows mouseDragged:dragOn(host, 2, 2)];
    CHECK(asked.empty(), "a move under 4 points drags nothing");
    [rows mouseDragged:dragOn(host, 2, 6)];
    CHECK(asked == std::vector<NSInteger>({2}), "past it, the pressed item's writer");
    [rows mouseDragged:dragOn(host, 2, 12)];
    CHECK(asked.size() == 1, "asked once a press");
    asked.clear();
    [rows mouseDown:clickOn(host, 2)];
    host.view.items = sample();
    [rows mouseDragged:dragOn(host, 2, 8)];
    CHECK(asked.empty(), "new items after the press: no writer asked");
    [rows mouseDown:clickOn(host, 3)];
    [rows mouseDragged:dragOn(host, 3, 8)];
    CHECK(asked.empty(), "a press on a stale row drags nothing");
}

// The entity list on a pasteboard of its own, read back as another component's drop reads it.
std::optional<jl_pb::OrderedDrop> readBack(id value) {
    NSPasteboardItem *fresh = [[NSPasteboardItem alloc] init];
    if (!value || ![fresh setPropertyList:value forType:jl_pb::kEntities]) return std::nullopt;
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board clearContents];
    std::optional<jl_pb::OrderedDrop> drop;
    if ([board writeObjects:@[fresh]]) drop = jl_pb::readEntities(board);
    [board releaseGlobally];
    return drop;
}

NSArray *oneTrack(NSString *location, uint32_t subsong, NSString *kind = @"track") {
    jl_pb::Entity entity;
    entity.source = @"{0732080C-0000-0000-0000-000000000000}";
    entity.kind = kind;
    entity.identifier = location;
    entity.location = location;
    entity.subsong = subsong;
    return jl_pb::entitiesPlist(jl_pb::newDragId(), {entity});
}

// U3-1 P5 (D26): a result track's one item for each offer a panel's drag makes.
void testTrackItems() {
    g_context = "track items";
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    // A mac-volume track: dragPromise's promise, the text URL its file only where textIsTheTrack says so.
    NSString *volume = @"mac-volume://disk/Music/one.flac";
    NSURL *text = [NSURL fileURLWithPath:@"/Volumes/disk/Music/one.flac" isDirectory:NO];
    SimPlaylistDragItem *promise = [[SimPlaylistDragItem alloc] init];
    promise.fileURL = text;
    promise.promisesFileURL = YES;
    __block int asked = 0;
    promise.textIsTheTrack = ^BOOL(NSURL *) {
        asked++;
        return NO;
    };
    id<NSPasteboardWriting> item = simplaylist::trackDragItem(volume, promise, oneTrack(volume, 2));
    CHECK(item == promise && promise.promisesFileURL, "a mac-volume track's item is its promise");
    NSArray<NSPasteboardType> *types = [item writableTypesForPasteboard:board];
    CHECK([types containsObject:NSPasteboardTypeFileURL] && [types containsObject:jl_pb::kEntities] &&
              ![types containsObject:SimPlaylistPasteboardType],
          "its file URL and the entities, no playlist payload");
    CHECK([item writingOptionsForType:NSPasteboardTypeFileURL pasteboard:board] == NSPasteboardWritingPromised &&
              [item writingOptionsForType:jl_pb::kEntities pasteboard:board] == 0,
          "the URL promised, the entities not");
    std::optional<jl_pb::OrderedDrop> drop = readBack([item pasteboardPropertyListForType:jl_pb::kEntities]);
    CHECK(drop && drop->locations.count == 1 && [drop->locations[0] isEqualToString:volume] &&
              drop->subsongs[0].unsignedIntValue == 2 && drop->allLocal,
          "the entities read back: its location and subsong");
    CHECK(asked == 0, "reading the entities reads no URL");
    CHECK([item pasteboardPropertyListForType:NSPasteboardTypeFileURL] == nil && asked == 1,
          "the text URL not the track's: no URL");

    // A file on a local volume that is there: a plain file URL.
    NSString *local = @"file:///tmp/two.flac";
    NSURL *file = [NSURL fileURLWithPath:@"/tmp/two.flac" isDirectory:NO];
    item = simplaylist::trackDragItem(local, file, oneTrack(local, 0));
    SimPlaylistDragItem *plain = [(NSObject *)item isKindOfClass:[SimPlaylistDragItem class]] ? (SimPlaylistDragItem *)item : nil;
    CHECK(plain && !plain.promisesFileURL && [plain.fileURL isEqual:file], "a local file's item is its URL");
    CHECK(plain && [item writingOptionsForType:NSPasteboardTypeFileURL pasteboard:board] == 0 &&
              [[item pasteboardPropertyListForType:NSPasteboardTypeFileURL] isEqual:[file pasteboardPropertyListForType:
                                                                                              NSPasteboardTypeFileURL]],
          "written as it is");
    drop = readBack([item pasteboardPropertyListForType:jl_pb::kEntities]);
    CHECK(drop && drop->locations.count == 1 && [drop->locations[0] isEqualToString:local], "with its entities");

    // A remote track: its location as public.url and plain text beside the entities.
    NSString *remote = @"tidal://track/123";
    item = simplaylist::trackDragItem(remote, nil, oneTrack(remote, 0));
    NSPasteboardItem *bare = [(NSObject *)item isKindOfClass:[NSPasteboardItem class]] ? (NSPasteboardItem *)item : nil;
    CHECK(bare && [[bare stringForType:NSPasteboardTypeURL] isEqualToString:remote] &&
              [[bare stringForType:NSPasteboardTypeString] isEqualToString:remote] &&
              [bare.types containsObject:jl_pb::kEntities],
          "a remote track's item: its location and the entities");
    drop = readBack([bare propertyListForType:jl_pb::kEntities]);
    CHECK(drop && drop->locations.count == 1 && !drop->allLocal, "read back");

    // A mix with a location (S47): as a remote track, its kind on the entity.
    NSString *mix = @"mixcloud://someone/some-mix/";
    item = simplaylist::trackDragItem(mix, nil, oneTrack(mix, 0, @"mix"));
    bare = [(NSObject *)item isKindOfClass:[NSPasteboardItem class]] ? (NSPasteboardItem *)item : nil;
    CHECK(bare && [[bare stringForType:NSPasteboardTypeURL] isEqualToString:mix] &&
              [[bare stringForType:NSPasteboardTypeString] isEqualToString:mix],
          "a mix's item: its location");
    NSArray *written = [bare propertyListForType:jl_pb::kEntities];
    CHECK(written.count == 1 && [written[0][@"kind"] isEqual:@"mix"], "its entity a mix");
    drop = readBack(written);
    CHECK(drop && drop->locations.count == 1 && [drop->locations[0] isEqualToString:mix] && !drop->allLocal,
          "read back as one location");

    // A missing file (leaveOut): the entities alone, no URL of any kind.
    item = simplaylist::trackDragItem(local, nil, oneTrack(local, 0));
    bare = [(NSObject *)item isKindOfClass:[NSPasteboardItem class]] ? (NSPasteboardItem *)item : nil;
    CHECK(bare && [bare.types isEqualToArray:@[jl_pb::kEntities]], "a missing file's item: the entities alone");
    CHECK(simplaylist::trackDragItem(local, nil, nil) == nil, "nothing at all: no item");
    [board releaseGlobally];
}

// A result track's promise (DragNativePath.h's dragPromise, with the host's answer given here) as trackDragItem wraps it,
// written to board: whether it was.
bool writePromise(NSPasteboard *board, NSString *location, NSString *textPath, NSString *_Nullable answer,
                  const simplaylist::HostFileStats &stats, int *asked) {
    SimPlaylistDragItem *promise = [[SimPlaylistDragItem alloc] init];
    promise.fileURL = [NSURL fileURLWithPath:textPath isDirectory:NO];
    promise.promisesFileURL = YES;
    promise.pathAtRead = ^NSString * {
        (*asked)++;
        return answer;
    };
    promise.textIsTheTrack = simplaylist::textIsTheTrackByStats(stats);
    [board clearContents];
    return [board writeObjects:@[simplaylist::trackDragItem(location, promise, oneTrack(location, 0))]];
}

// What a reader that takes file URLs alone gets, the entries that name a file.
NSArray<NSURL *> *filesRead(NSPasteboard *board) {
    NSArray *read = [board readObjectsForClasses:@[[NSURL class]]
                                         options:@{NSPasteboardURLReadingFileURLsOnlyKey : @YES}];
    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    for (NSURL *url in read) {
        if (url.isFileURL && url.path.length > 0) [files addObject:url];
    }
    return files;
}

// K4: a track row's promise on a pasteboard, for a reader that looks for public.file-url while the drag hovers and reads
// with FileURLsOnly at the drop.
void testTrackItemFileRead() {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSString *share = [dir stringByAppendingPathComponent:@"share"];
    NSString *link = [dir stringByAppendingPathComponent:@"link"];
    NSString *name = @"one.flac";
    g_context = "track item file read";
    const bool made = [manager createDirectoryAtPath:share withIntermediateDirectories:YES attributes:nil error:nil] &&
                      [manager createSymbolicLinkAtPath:link withDestinationPath:share error:nil] &&
                      [[@"abc" dataUsingEncoding:NSUTF8StringEncoding]
                          writeToFile:[share stringByAppendingPathComponent:name]
                           atomically:NO];
    CHECK(made, "a file in a folder, and a link to the folder");
    NSString *path = [share stringByAppendingPathComponent:name];
    NSString *linked = [link stringByAppendingPathComponent:name];
    struct stat info = {};
    CHECK(stat(path.fileSystemRepresentation, &info) == 0, "the file's own stats");
    const simplaylist::HostFileStats known{
        (uint64_t)info.st_size, (uint64_t)info.st_mtimespec.tv_sec * simplaylist::kHostTimeSecond +
                                    (uint64_t)info.st_mtimespec.tv_nsec / 100 + simplaylist::kHostTimeAtUnixEpoch};
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    NSString *location = @"mac-volume://share/one.flac";

    g_context = "track item file read: the host's answer, through a link";
    int asked = 0;
    CHECK(writePromise(board, location, path, linked, simplaylist::HostFileStats{}, &asked), "written");
    CHECK([board.types containsObject:NSPasteboardTypeFileURL] && [board.types containsObject:jl_pb::kEntities],
          "public.file-url and the entities among its types");
    CHECK_EQ(asked, 0, "the types ask nothing");
    NSArray<NSURL *> *files = filesRead(board);
    CHECK(files.count == 1 && [files.firstObject.path isEqualToString:linked], "one file, the host's path, the link kept");
    CHECK_EQ(asked, 1, "asked once");

    g_context = "track item file read: no answer, the file's stats the host's";
    asked = 0;
    CHECK(writePromise(board, location, path, nil, known, &asked), "written");
    CHECK([board.types containsObject:NSPasteboardTypeFileURL], "public.file-url among its types");
    files = filesRead(board);
    CHECK(files.count == 1 && [files.firstObject.path isEqualToString:path], "one file, the text path");
    CHECK_EQ(asked, 1, "asked once");

    g_context = "track item file read: no answer, no stats";
    asked = 0;
    CHECK(writePromise(board, location, path, nil, simplaylist::HostFileStats{}, &asked), "written");
    CHECK([board.types containsObject:NSPasteboardTypeFileURL], "public.file-url among its types, though no read gets one");
    CHECK_EQ((int)filesRead(board).count, 0, "no file");
    const std::optional<jl_pb::OrderedDrop> drop = jl_pb::readEntities(board);
    CHECK(drop && drop->locations.count == 1 && [drop->locations[0] isEqualToString:location], "the entities still read");

    [board releaseGlobally];
    [manager removeItemAtPath:dir error:nil];
}

void testDurations() {
    g_context = "durations";
    CHECK([[JLSearchResultsView durationText:0] isEqualToString:@""], "unknown: none");
    CHECK([[JLSearchResultsView durationText:-3] isEqualToString:@""], "below 0: none");
    CHECK([[JLSearchResultsView durationText:187] isEqualToString:@"3:07"], "minutes and seconds");
    CHECK([[JLSearchResultsView durationText:59.6] isEqualToString:@"1:00"], "rounded");
    CHECK([[JLSearchResultsView durationText:3723] isEqualToString:@"1:02:03"], "hours");
}

void testBackground() {
    g_context = "background";
    Recorder recorder;
    Host host = makeHost(&recorder);
    CHECK(host.view.fill && !host.view.ownBlur, "filled by default");
    host.view.ownBlur = YES;
    NSView *first = host.view.subviews.firstObject;
    CHECK([first isKindOfClass:[NSVisualEffectView class]] && NSEqualRects(first.frame, host.view.bounds),
          "the glass behind the rows");
    host.view.ownBlur = NO;
    bool glass = false;
    for (NSView *view in host.view.subviews) glass = glass || [view isKindOfClass:[NSVisualEffectView class]];
    CHECK(!glass, "and gone again");
}

// run18: with Glass off the fill painted over the element's field and strip. From macOS 14 a view doesn't clip unless told,
// and an unclipped view's dirty rect reaches past its bounds: after a move and a redraw of its root it was the whole root
// (origin y -74 here as there), and the results, above the field and strip, filled it all. As the element lays them out:
// a flipped root, a red view in the top 70 points for the field, the results below; drawn again after the results move.
void testFillInBounds() {
    g_context = "fill in bounds";
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 200)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    JLTestFlippedView *root = [[JLTestFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    window.contentView = root;
    JLTestRedView *field = [[JLTestRedView alloc] initWithFrame:NSMakeRect(0, 0, 200, 70)];
    JLSearchResultsView *results = [[JLSearchResultsView alloc] initWithFrame:NSMakeRect(0, 70, 200, 130)];
    [root addSubview:field];
    [root addSubview:results];
    CHECK(results.fill && results.clipsToBounds, "filled, and clips to its bounds");
    [window displayIfNeeded];
    results.frame = NSMakeRect(0, 74, 200, 126);
    [root setNeedsDisplay:YES];
    [window displayIfNeeded];
    NSBitmapImageRep *rep = [root bitmapImageRepForCachingDisplayInRect:root.bounds];
    [root cacheDisplayInRect:root.bounds toBitmapImageRep:rep];
    // A pixel 20 points down, in the field's area: red, not the results' background.
    const CGFloat scale = (CGFloat)rep.pixelsWide / 200;
    NSColor *pixel = [[rep colorAtX:(NSInteger)(100 * scale) y:(NSInteger)(20 * scale)]
        colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
    CHECK(pixel && pixel.redComponent > 0.5 && pixel.greenComponent < 0.5 && pixel.blueComponent < 0.5,
          "the field above the results still drawn");
    [window close];
}

void testScroll() {
    g_context = "scrolling";
    Recorder recorder;
    Host host = makeHost(&recorder, NSMakeRect(0, 0, 320, 100));
    const CGFloat content = [JLSearchResultsView topPadding] * 2 + 10 * [JLSearchResultsView lineHeight];
    CHECK(host.view.rowsView.frame.size.height >= content, "the rows as tall as their items");
    host.view.selectedIndex = 9;
    NSClipView *clip = (NSClipView *)host.view.rowsView.superview;
    CHECK([clip isKindOfClass:[NSClipView class]] && NSContainsRect(clip.documentVisibleRect,
                                                                    [host.view frameOfItemAtIndex:9]),
          "the selection scrolled into view");
}

// Keys that aren't the rows' go on to the next responder; what of a row can be heard; odd lengths.
void testOtherKeys() {
    g_context = "other keys";
    Recorder recorder;
    Host host = makeHost(&recorder);
    NSView *rows = host.view.rowsView;
    JLTestNextResponder *next = [[JLTestNextResponder alloc] init];
    rows.nextResponder = next;
    host.view.selectedIndex = 5;
    [rows keyDown:key(character(NSRightArrowFunctionKey), NSEventModifierFlagShift)];
    [rows keyDown:key(character(NSLeftArrowFunctionKey), NSEventModifierFlagOption)];
    [rows keyDown:key(@"q", NSEventModifierFlagOption)];
    [rows keyDown:key(@"\r", NSEventModifierFlagCommand)];
    [rows keyDown:key(character(NSDownArrowFunctionKey), NSEventModifierFlagControl)];
    [rows keyDown:key(@"x")];
    [rows keyDown:key(@" ")];
    [rows keyDown:key(@"\n")];
    [rows keyDown:key(@"\n", NSEventModifierFlagOption)];
    [rows keyDown:key(character(NSF5FunctionKey))];
    [rows keyDown:key(@"")];
    CHECK(next.keys == 11 && host.view.selectedIndex == 5 && recorder.verbs.empty() && recorder.selects.empty(),
          "Shift or Option with Left, Right; Option+Q; anything with Command or Control; other letters; a line feed, F5, a key with no text");
    [rows keyDown:key(character(NSDownArrowFunctionKey), NSEventModifierFlagShift)];
    CHECK(next.keys == 11 && host.view.selectedIndex == 9, "Shift+Down is Down");
    host.view.selectedIndex = -1;
    [rows keyDown:key(character(NSUpArrowFunctionKey))];
    CHECK(recorder.toField == 1, "Up with nothing selected: the field");

    g_context = "labels";
    JLSearchResultItem *bare = makeItem(JLSearchResultItemRow, JLSearchResultRowFilled, 0, @"", @"");
    bare.subtitle = @"Artist";
    CHECK([[JLSearchResultsView accessibilityLabelOf:bare] isEqualToString:@"Artist"], "empty parts left out");

    g_context = "odd lengths";
    CHECK([[JLSearchResultsView durationText:NAN] isEqualToString:@""], "not a number: none");
    CHECK([[JLSearchResultsView durationText:0.2] isEqualToString:@"0:00"], "above 0: shown");
    CHECK([[JLSearchResultsView durationText:59.5] isEqualToString:@"1:00"], "a half rounds up");
    CHECK([[JLSearchResultsView durationText:360000] isEqualToString:@"100:00:00"], "a hundred hours");
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testOtherKeys();
        testFrames();
        testSelection();
        testKeys();
        testSourceKeys();
        testVerbs();
        testMouse();
        testAccessibility();
        testDrops();
        testDragStart();
        testDragPress();
        testTrackItems();
        testTrackItemFileRead();
        testDurations();
        testBackground();
        testFillInBounds();
        testScroll();
    }
    TEST_MAIN_END();
}
