//
//  SimPlaylistViewInputTests.mm
//  foo_simplaylist_mac
//
//  What List's and Rows' presses, keys, commands and wheel come to, as the delegate hears it, call by call: what
//  SimPlaylistViewListGoldenTests' checksums don't have. The keys with every modifier, held ones and those the view leaves
//  to its next responder; the commands of a window's first responder; the track a right-click is on; how far a drag begins;
//  and Control with the wheel. The window is never shown. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm src/UI/SimPlaylistTagField.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "TestHarness.h"

#include "simplaylist/DisplayStyle.h"
#include "../src/Core/CoreNames.h"

#include <string>

using namespace fixtures;

#define CHECK_STR(actual, expected, what)                                        \
    do {                                                                         \
        g_checks++;                                                              \
        const std::string chk_a = (actual), chk_e = (expected);                  \
        if (chk_a != chk_e) {                                                    \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, \
                    chk_a.c_str(), chk_e.c_str());                               \
        }                                                                        \
    } while (0)

// Each call that a press, a key or the wheel brings, a word each. A press gets its index as its track.
@interface InputDelegate : FakeViewDelegate {
@public
    std::string log;
}
@property (nonatomic) BOOL takesSource;
@end

@implementation InputDelegate
- (void)add:(NSString *)word {
    if (!log.empty()) log += ' ';
    log += word.UTF8String;
}
- (void)playlistView:(SimPlaylistView *)view selectionDidChange:(NSIndexSet *)selected {
    NSMutableString *word = [NSMutableString stringWithFormat:@"select@%ld:", (long)view.focusIndex];
    [selected enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
        [word appendFormat:@"%lu-%lu,", (unsigned long)range.location, (unsigned long)NSMaxRange(range)];
    }];
    [self add:word];
}
- (void)playlistView:(SimPlaylistView *)view activateIndex:(NSInteger)index {
    [self add:[NSString stringWithFormat:@"activate:%ld", (long)index]];
}
- (id)playlistView:(SimPlaylistView *)view pressedTrackAtIndex:(NSInteger)index {
    return @(index);
}
- (void)playlistView:(SimPlaylistView *)view
    contextMenuForIndices:(NSIndexSet *)indices
             clickedIndex:(NSInteger)clicked
                  atPoint:(NSPoint)point {
    [self add:[NSString stringWithFormat:@"menu:%ld", (long)clicked]];
}
- (void)playlistView:(SimPlaylistView *)view removeIndices:(NSIndexSet *)indices {
    [self add:@"remove"];
}
- (BOOL)playlistView:(SimPlaylistView *)view handlesDeleteKey:(NSEvent *)event {
    [self add:@"takesDelete?"];
    return self.handlesDelete;
}
- (void)playlistView:(SimPlaylistView *)view queueIndices:(NSIndexSet *)indices {
    [self add:[NSString stringWithFormat:@"queue:%lu", (unsigned long)indices.count]];
}
- (SimPlaylistDragSource *)playlistView:(SimPlaylistView *)view dragSourceForIndices:(NSIndexSet *)indices {
    [self add:[NSString stringWithFormat:@"drag:%lu", (unsigned long)indices.count]];
    return nil;
}
- (void)playlistView:(SimPlaylistView *)view didChangeGroupColumnWidth:(CGFloat)width {
    [self add:[NSString stringWithFormat:@"width:%g", width]];
}
- (void)playlistViewRequestsPlayPause:(SimPlaylistView *)view {
    [self add:@"playPause"];
}
- (BOOL)playlistView:(SimPlaylistView *)view handleReturnWithModifiers:(NSEventModifierFlags)modifiers focusIndex:(NSInteger)focus {
    [self add:[NSString stringWithFormat:@"return?%ld", (long)focus]];
    return self.handlesReturn;
}
- (BOOL)playlistView:(SimPlaylistView *)view showsSourceBy:(NSInteger)step {
    [self add:[NSString stringWithFormat:@"source%+ld", (long)step]];
    return _takesSource;
}
- (void)playlistViewRequestsUndo:(SimPlaylistView *)view {
    [self add:@"undo"];
}
- (void)playlistViewRequestsRedo:(SimPlaylistView *)view {
    [self add:@"redo"];
}
- (void)playlistViewRequestsFind:(SimPlaylistView *)view {
    [self add:@"find"];
}
- (BOOL)playlistView:(SimPlaylistView *)view requestsFindNextBackward:(BOOL)backward {
    [self add:backward ? @"previous" : @"next"];
    return self.handlesFindStep;
}
@end

// Takes the keys the view passes on, so that none ends unhandled.
@interface PassedOn : NSResponder
@property (nonatomic) NSInteger keys;
@property (nonatomic) NSInteger wheels;
@end

@implementation PassedOn
- (void)keyDown:(NSEvent *)event {
    _keys++;
}
- (void)scrollWheel:(NSEvent *)event {
    _wheels++;
}
@end

namespace {

const NSEventModifierFlags kCmd = NSEventModifierFlagCommand, kShift = NSEventModifierFlagShift,
                           kOption = NSEventModifierFlagOption, kControl = NSEventModifierFlagControl,
                           kCaps = NSEventModifierFlagCapsLock;

struct InputView {
    HostedView host;
    InputDelegate *delegate = nil;
    PassedOn *next = nil;

    CountingPlaylistView *view() const { return host.view; }
    std::string take() const {
        std::string out;
        out.swap(delegate->log);
        if (next.keys > 0) out += (out.empty() ? "" : " ") + std::string("passed on");
        next.keys = 0;
        return out;
    }
    NSEvent *mouse(NSEventType type, NSPoint point, NSEventModifierFlags modifiers = 0, NSInteger clicks = 1) const {
        const NSPoint root = NSMakePoint(point.x, view().viewportHeight - (point.y - clipOriginY(host)));
        return [NSEvent mouseEventWithType:type location:root modifierFlags:modifiers timestamp:0 windowNumber:0 context:nil
                               eventNumber:0 clickCount:clicks pressure:1];
    }
    NSPoint inRow(NSInteger row, CGFloat x = 200) const { return NSMakePoint(x, NSMidY([view() rectForRow:row])); }
};

InputView inputView(const simplaylist::SimPlaylistSettings &s, const simplaylist::DisplayLayout &layout) {
    InputView made;
    made.host = hostedView(NSMakeSize(400, 300), s);
    made.delegate = [[InputDelegate alloc] init];
    made.view().delegate = made.delegate;
    [made.view() applyDisplayLayout:layout];
    made.next = [[PassedOn alloc] init];
    made.view().nextResponder = made.next;
    return made;
}

InputView inputView() { return inputView(settings(), groupedLayout(40, 8)); }

NSEvent *key(NSString *plain, NSEventModifierFlags modifiers = 0, BOOL repeat = NO, NSString *typed = nil) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:modifiers timestamp:0 windowNumber:0
                             context:nil characters:typed ?: plain charactersIgnoringModifiers:plain isARepeat:repeat keyCode:0];
}

NSString *functionKey(unichar character) { return [NSString stringWithCharacters:&character length:1]; }

void testKeys() {
    struct Case {
        const char *name;
        NSEvent *event;
        const char *heard;
    };
    NSString *const enter = functionKey(NSEnterCharacter), *const left = functionKey(NSLeftArrowFunctionKey),
                    *const right = functionKey(NSRightArrowFunctionKey), *const down = functionKey(NSDownArrowFunctionKey);
    const Case cases[] = {
        {"Down", key(down), "select@4:4-5,"},
        {"Shift+Down", key(down, kShift), "select@4:3-5,"},
        {"Down with the other three", key(down, kCmd | kOption | kControl), "select@4:4-5,"},
        {"Home", key(functionKey(NSHomeFunctionKey)), "select@0:0-1,"},
        {"Shift+End", key(functionKey(NSEndFunctionKey), kShift), "select@39:3-40,"},
        {"Left", key(left), "source-1 passed on"},
        {"Right", key(right), "source+1 passed on"},
        {"Shift+Left", key(left, kShift), "passed on"},
        {"Right with Caps Lock", key(right, kCaps), "source+1 passed on"},
        {"Space", key(@" "), "playPause"},
        {"Space with modifiers", key(@" ", kShift | kCmd | kOption | kControl), "playPause"},
        {"Space, held", key(@" ", 0, YES), ""},
        {"Return", key(@"\r"), "activate:3"},
        {"Return, held", key(@"\r", 0, YES), ""},
        {"Cmd+Return", key(@"\r", kCmd), "activate:3"},
        {"Option+Return", key(@"\r", kOption), "return?3 activate:3"},
        {"Option+Shift+Return", key(@"\r", kOption | kShift), "activate:3"},
        {"Option+Return, held", key(@"\r", kOption, YES), ""},
        {"Enter", key(enter), "activate:3"},
        {"Option+Enter with Caps Lock", key(enter, kOption | kCaps), "return?3 activate:3"},
        {"a line feed", key(@"\n"), "passed on"},
        {"Tab", key(@"\t"), "passed on"},
        {"Escape", key(@"\x1b"), "passed on"},
        {"F2", key(functionKey(NSF2FunctionKey)), "passed on"},
        {"no character", key(@""), "passed on"},
        {"Backspace, held", key(functionKey(NSDeleteCharacter), 0, YES), "takesDelete? remove"},
        {"a", key(@"a"), "passed on"},
        {"Cmd+A", key(@"a", kCmd), "select@3:0-40,"},
        {"Cmd+Shift+A", key(@"A", kCmd | kShift), "select@3:0-40,"},
        {"Cmd+A, held", key(@"a", kCmd, YES), "select@3:0-40,"},
        {"q", key(@"q"), "queue:1"},
        {"Q", key(@"Q", kShift), "queue:1"},
        {"Option+Q", key(@"q", kOption, NO, @"\u0153"), "queue:1"},
        {"Control+Q", key(@"q", kControl, NO, @"\x11"), "queue:1"},
        {"q, held", key(@"q", 0, YES), ""},
        {"Cmd+Q", key(@"q", kCmd), "passed on"},
        {"Cmd+Q, held", key(@"q", kCmd, YES), "passed on"},
        {"another letter", key(@"x"), "passed on"},
        // A key goes by what it types without modifiers. Another script's layout types a Latin letter with Command.
        {"Cyrillic ef with Command", key(@"\u0444", kCmd, NO, @"a"), "passed on"},
        {"a ring with Option", key(@"\u00e5", kOption, NO, @"q"), "passed on"},
        {"Cyrillic short i", key(@"\u0439"), "passed on"},
    };
    for (const long style : {(long)simplaylist::kDisplayStyleList, (long)simplaylist::kDisplayStyleRows}) {
        for (const Case &c : cases) {
            g_context = std::string(style ? "Rows, " : "List, ") + c.name;
            simplaylist::SimPlaylistSettings s = settings();
            s.displayStyle = style;
            const InputView in = inputView(simplaylist::styledViewSettings(s), fixtures::flatLayout(40));
            [in.view() selectRowAtIndex:3];
            in.take();
            [in.view() keyDown:c.event];
            CHECK_STR(in.take(), c.heard, "heard");
        }
    }

    g_context = "keys the delegate takes";
    const InputView in = inputView();
    [in.view() selectRowAtIndex:4];
    in.delegate.takesSource = in.delegate.handlesReturn = in.delegate.handlesDelete = YES;
    in.take();
    [in.view() keyDown:key(left)];
    [in.view() keyDown:key(@"\r", kOption)];
    [in.view() keyDown:key(functionKey(NSDeleteFunctionKey))];
    CHECK_STR(in.take(), "source-1 return?3 takesDelete?", "go no further");

    g_context = "keys with nothing to act on";
    const InputView none = inputView(settings(), fixtures::flatLayout(0));
    for (NSEvent *event in @[key(down), key(functionKey(NSHomeFunctionKey)), key(@"\r"), key(@"q"), key(@"a", kCmd)]) {
        [none.view() keyDown:event];
        CHECK_STR(none.take(), "", "nothing, and nothing passed on");
    }
    [none.view() keyDown:key(functionKey(NSDeleteCharacter))];
    CHECK_STR(none.take(), "takesDelete? remove", "but a Delete key, which the delegate looks into");
}

// Of the window's first responder. With Caps Lock on, Command with a letter isn't the view's.
void testCommands() {
    const InputView in = inputView();
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:YES];
    window.releasedWhenClosed = NO;
    window.contentView = in.host.scrollView;
    [window makeFirstResponder:in.view()];
    in.delegate.handlesFindStep = in.delegate.handlesDelete = YES;
    in.take();
    struct Case {
        const char *name;
        NSEvent *event;
        const char *heard;
        BOOL taken;
    };
    NSString *const backspace = functionKey(NSDeleteCharacter);
    const Case cases[] = {
        {"Cmd+Z", key(@"z", kCmd), "undo", YES},
        {"Cmd+Shift+Z", key(@"Z", kCmd | kShift), "redo", YES},
        {"Cmd+Z, held", key(@"z", kCmd, YES), "undo", YES},
        {"Cmd+Option+Z", key(@"z", kCmd | kOption), "", NO},
        {"Cmd+Control+Z", key(@"z", kCmd | kControl), "", NO},
        {"Cmd+Z with Caps Lock", key(@"Z", kCmd | kCaps), "", NO},
        {"Cmd+Shift+Z with Caps Lock", key(@"Z", kCmd | kShift | kCaps), "", NO},
        {"z", key(@"z"), "", NO},
        {"Cmd+F", key(@"f", kCmd), "find", YES},
        {"Cmd+Shift+F", key(@"F", kCmd | kShift), "", NO},
        {"Cmd+F with Caps Lock", key(@"F", kCmd | kCaps), "", NO},
        {"Cmd+G", key(@"g", kCmd), "next", YES},
        {"Cmd+Shift+G", key(@"G", kCmd | kShift), "previous", YES},
        {"Cmd+Option+G", key(@"g", kCmd | kOption), "", NO},
        {"Cmd+G with Caps Lock", key(@"G", kCmd | kCaps), "", NO},
        {"Cmd+Backspace", key(backspace, kCmd), "takesDelete?", YES},
        {"Cmd+Option+Backspace with Caps Lock", key(backspace, kCmd | kOption | kCaps), "takesDelete?", YES},
        {"Backspace", key(backspace), "", NO},
        {"Cmd+A", key(@"a", kCmd), "", NO},
        {"no character", key(@"", kCmd), "", NO},
        {"Cmd+Cyrillic ya", key(@"\u044f", kCmd, NO, @"z"), "", NO},
        {"Cmd+Shift+Cyrillic ya", key(@"\u042f", kCmd | kShift, NO, @"Z"), "", NO},
        {"Cmd+Cyrillic a", key(@"\u0430", kCmd, NO, @"f"), "", NO},
        {"Cmd+Cyrillic pe", key(@"\u043f", kCmd, NO, @"g"), "", NO},
    };
    for (const Case &c : cases) {
        g_context = c.name;
        CHECK_EQ([in.view() performKeyEquivalent:c.event], c.taken, "taken or not");
        CHECK_STR(in.take(), c.heard, "heard");
    }
    g_context = "Cmd+G with no find bar";
    in.delegate.handlesFindStep = NO;
    CHECK(![in.view() performKeyEquivalent:key(@"g", kCmd)], "the menu bar's turn");
    CHECK_STR(in.take(), "next", "asked");
    window.contentView = [[NSView alloc] init];
}

void testRightPress() {
    // Two albums of 8 with two padding rows each; the first has two subgroups.
    simplaylist::DisplayLayout layout = groupedLayout(16, 8);
    layout.groupPaddingRows = std::vector<int64_t>{2, 2};
    layout.subgroupStarts = std::vector<int64_t>{0, 4};
    layout.subgroupHeaders = std::vector<std::string>{"Disc 1", "Disc 2"};
    layout.subgroupCountPerGroup = std::vector<int64_t>{2, 0};
    const InputView in = inputView(settings(), layout);
    in.view().groupColumnWidth = 80;
    const NSInteger header = 0, subgroup = 1, fifth = [in.view() rowForPlaylistIndex:4], last = [in.view() rowForPlaylistIndex:7];
    struct Case {
        const char *name;
        NSInteger row;
        CGFloat x;
        const char *heard;
    };
    const Case cases[] = {
        {"a track", fifth, 200, "select@4:4-5, menu:4"},   {"the same again", fifth, 200, "menu:4"},
        {"a heading", header, 200, "menu:0"},              {"a disc's heading", subgroup, 200, "menu:0"},
        {"beside the track before", fifth - 2, 20, "select@3:3-4, menu:0"},
        {"an empty row", last + 1, 200, "menu:-1"},        {"beside it", last + 1, 20, "menu:0"},
    };
    for (const Case &c : cases) {
        g_context = std::string("a right press on ") + c.name;
        [in.view() rightMouseDown:in.mouse(NSEventTypeRightMouseDown, in.inRow(c.row, c.x))];
        CHECK_STR(in.take(), c.heard, "heard");
    }
    g_context = "a press with Control";
    [in.view() mouseDown:in.mouse(NSEventTypeLeftMouseDown, in.inRow(fifth), kControl | kCmd)];
    CHECK_STR(in.take(), "select@4:4-5, menu:4", "is a right press");
    [in.view() applyDisplayLayout:fixtures::flatLayout(3)];
    g_context = "a right press under the last row";
    [in.view() rightMouseDown:in.mouse(NSEventTypeRightMouseDown, NSMakePoint(200, 280))];
    CHECK_STR(in.take(), "menu:-1", "heard");
}

void testPressAndDrag() {
    const InputView in = inputView(settings(), fixtures::flatLayout(12));
    const NSPoint at = in.inRow(5);
    const auto dragTo = [&](CGFloat dx, CGFloat dy) {
        [in.view() mouseDragged:in.mouse(NSEventTypeLeftMouseDragged, NSMakePoint(at.x + dx, at.y + dy))];
    };
    g_context = "how far a drag begins";
    [in.view() mouseDown:in.mouse(NSEventTypeLeftMouseDown, at)];
    in.take();
    dragTo(3, 3.9);
    CHECK_STR(in.take(), "", "less than 5 points: none");
    dragTo(3, 4);
    CHECK_STR(in.take(), "drag:1", "5 points");
    CHECK(!in.view().isDragging, "with nothing to carry it is none");
    dragTo(9, 0);
    CHECK_STR(in.take(), "drag:1", "and the next move asks again");
    [in.view() mouseUp:in.mouse(NSEventTypeLeftMouseUp, at)];

    g_context = "a press on a selected track";
    [in.view() selectAll];
    in.take();
    [in.view() mouseDown:in.mouse(NSEventTypeLeftMouseDown, at)];
    CHECK_STR(in.take(), "", "waits");
    dragTo(6, 0);
    CHECK_STR(in.take(), "drag:12", "a drag takes them all");
    [in.view() mouseUp:in.mouse(NSEventTypeLeftMouseUp, at)];
    CHECK_STR(in.take(), "", "and leaves them selected");
    [in.view() mouseDown:in.mouse(NSEventTypeLeftMouseDown, at)];
    [in.view() mouseUp:in.mouse(NSEventTypeLeftMouseUp, at)];
    CHECK_STR(in.take(), "select@5:5-6,", "a click selects that one as it ends");

    g_context = "a drag with nothing selected";
    [in.view() mouseDown:in.mouse(NSEventTypeLeftMouseDown, NSMakePoint(200, 290))];
    CHECK_STR(in.take(), "select@5:", "a press under the last row deselects");
    dragTo(50, 0);
    CHECK_STR(in.take(), "", "none");
    CHECK(!in.view().isDragging, "nor later");

    g_context = "clicks counted";
    for (const NSInteger clicks : {2, 3}) {
        [in.view() mouseDown:in.mouse(NSEventTypeLeftMouseDown, at, 0, clicks)];
        [in.view() mouseUp:in.mouse(NSEventTypeLeftMouseUp, at, 0, clicks)];
        CHECK_STR(in.take(), clicks == 2 ? "select@5:5-6, activate:5" : "select@5:5-6,", "the second plays");
    }
    g_context = "Cmd on a track";
    [in.view() mouseDown:in.mouse(NSEventTypeLeftMouseDown, in.inRow(7), kCmd)];
    CHECK_STR(in.take(), "select@5:5-6,7-8,", "told before the focus follows");
    CHECK_EQ(in.view().focusIndex, 7, "which it does");
}

NSEvent *wheel(int points, bool precise, CGEventFlags flags) {
    CGEventRef cg = CGEventCreateScrollWheelEvent(nullptr, precise ? kCGScrollEventUnitPixel : kCGScrollEventUnitLine, 1, points);
    CGEventSetFlags(cg, flags);
    NSEvent *event = [NSEvent eventWithCGEvent:cg];
    CFRelease(cg);
    return event;
}

void testWheel() {
    const InputView in = inputView();
    in.view().groupColumnWidth = 80;
    struct Case {
        const char *name;
        NSEvent *event;
        const char *heard;
    };
    const Case cases[] = {
        {"Control, 20 points up", wheel(20, true, kCGEventFlagMaskControl), "width:90"},
        {"down", wheel(-20, true, kCGEventFlagMaskControl), "width:70"},
        {"two lines", wheel(2, false, kCGEventFlagMaskControl), "width:100"},
        {"as wide as it gets", wheel(1000, true, kCGEventFlagMaskControl), "width:300"},
        {"as narrow", wheel(-1000, true, kCGEventFlagMaskControl), "width:40"},
        {"nowhere", wheel(0, true, kCGEventFlagMaskControl), ""},
        {"Control with Command", wheel(20, true, kCGEventFlagMaskControl | kCGEventFlagMaskCommand), "width:90"},
    };
    for (const Case &c : cases) {
        g_context = std::string("the wheel, ") + c.name;
        [in.view() scrollWheel:c.event];
        CHECK_STR(in.take(), c.heard, "asked for");
        CHECK_EQ(in.next.wheels, 0, "and nothing scrolls");
    }
    g_context = "the wheel alone";
    [in.view() scrollWheel:wheel(20, true, 0)];
    CHECK_EQ(in.next.wheels, 1, "scrolls");
    in.view().groupColumnWidth = 0;
    [in.view() scrollWheel:wheel(20, true, kCGEventFlagMaskControl)];
    CHECK_EQ(in.next.wheels, 2, "and so does Control with no group column");
    CHECK_STR(in.take(), "", "with no width asked for");
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testKeys();
        testCommands();
        testRightPress();
        testPressAndDrag();
        testWheel();
    }
    TEST_MAIN_END();
}
