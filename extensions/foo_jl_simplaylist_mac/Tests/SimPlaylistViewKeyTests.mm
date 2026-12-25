//
//  SimPlaylistViewKeyTests.mm
//  foo_simplaylist_mac
//
//  Where the view sends Space, Cmd+Z, Cmd+Shift+Z, Cmd+F, Cmd+G, Cmd+Shift+G and Cmd+Option+Z, with no window, against the fake
//  delegate's request counts (Tests/ViewFixtures.h). Space with a delegate is one play/pause request a press and
//  nothing for a key repeat; with no delegate it goes up the responder chain, repeats too, which a recording next
//  responder sees (and so no NSBeep). A view with no window is never its window's first responder, so every key
//  equivalent stops at the first-responder gate: it goes to super, whose walk of the subviews a recording subview
//  sees, the answer is NO and the delegate hears nothing. The modifier rules behind the gate need a first responder,
//  and so a window: not reached here. The cases B6b couldn't add while the view reached the SDK. Rows (p6-design Y6)
//  takes List's key code at its own metrics: Down moves one track and PageDown the visible height over 48 points, light
//  headers or none, where List's 22-point rows page by 13. And the first-responder delegate (D209): sent once each time
//  -becomeFirstResponder accepts, never by a resign, and with no delegate the view still accepts. And Option+Return
//  (W16, K14): with the delegate answering NO, as with Browsing off, it activates exactly as Return does; answering YES,
//  as Show in Browser with it on, the delegate has it and nothing is activated; no other modifier is asked about. And the
//  Delete keys (S43, K1): Backspace and forward delete, with any modifiers and repeats too, asked about once each; with
//  the delegate answering NO, as outside the Browser, the removal follows, and with YES nothing does; with Command, in a
//  window never shown whose first responder is the view, taken as a key equivalent only on YES. And
//  find's marks and jumps (H4): -setFindMatches:current: keeps a copy and redraws only on a change; -revealPlaylistIndex:
//  scrolls a track out of view to the middle and leaves one in view, and nothing for an index outside the list;
//  -selectAndFocusPlaylistIndex: selects that track alone, focuses it, reveals it and tells the delegate once. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
// TEST_DEPS: src/Core/GroupLists.mm src/Core/LayoutModel.cpp src/Core/GroupLayout.mm ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "TestHarness.h"
#include "simplaylist/DisplayStyle.h"
#include "../src/Core/CoreNames.h"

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

// The next responder: counts the key-downs passed up to it and passes none further.
@interface KeyDownRecorder : NSResponder
@property (nonatomic) NSInteger keyDowns;
@end

@implementation KeyDownRecorder
- (void)keyDown:(NSEvent *)event {
    _keyDowns++;
}
@end

// A subview: counts the key equivalents NSView's walk offers it, and takes none.
@interface KeyEquivalentRecorder : NSView
@property (nonatomic) NSInteger offered;
@end

@implementation KeyEquivalentRecorder
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    _offered++;
    return NO;
}
@end

// A delegate with a search field above the list (S49).
@interface FieldDelegate : FakeViewDelegate
@property (nonatomic) NSInteger asks;
@property (nonatomic) BOOL takes;
@end

@implementation FieldDelegate
- (BOOL)playlistViewMovesUpToField:(SimPlaylistView *)view {
    _asks++;
    return _takes;
}
@end

namespace {

const unsigned short kKeyCodeSpace = 49;
const unsigned short kKeyCodeZ = 6;
const unsigned short kKeyCodeF = 3;
const unsigned short kKeyCodeG = 5;
const unsigned short kKeyCodePageDown = 121;
const unsigned short kKeyCodeDown = 125;
const unsigned short kKeyCodeUp = 126;
const unsigned short kKeyCodePageUp = 116;
const unsigned short kKeyCodeReturn = 36;
const unsigned short kKeyCodeKeypadEnter = 76;
const unsigned short kKeyCodeBackspace = 51;
const unsigned short kKeyCodeForwardDelete = 117;

NSEvent *keyDown(NSString *characters, NSString *ignoringModifiers, NSEventModifierFlags modifiers, BOOL repeat,
                 unsigned short keyCode) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:modifiers
                           timestamp:0
                        windowNumber:0
                             context:nil
                          characters:characters
         charactersIgnoringModifiers:ignoringModifiers
                           isARepeat:repeat
                             keyCode:keyCode];
}

NSEvent *space(BOOL repeat) {
    return keyDown(@" ", @" ", 0, repeat, kKeyCodeSpace);
}

struct KeyView {
    HostedView host;
    KeyDownRecorder *next = nil;
};

KeyView keyView() {
    KeyView keys;
    keys.host = hostedView(NSMakeSize(400, 300));
    [keys.host.view applyDisplayLayout:groupedLayout(40, 8)];
    keys.next = [[KeyDownRecorder alloc] init];
    keys.host.view.nextResponder = keys.next;
    return keys;
}

void testSpaceWithDelegate() {
    g_context = "Space with a delegate";
    KeyView keys = keyView();
    [keys.host.view keyDown:space(NO)];
    CHECK_EQ(keys.host.delegate.playPauseRequests, 1, "a press is exactly one play/pause request");
    CHECK_EQ(keys.next.keyDowns, 0, "and the key goes no further");

    g_context = "Space repeat with a delegate";
    [keys.host.view keyDown:space(YES)];
    [keys.host.view keyDown:space(YES)];
    CHECK_EQ(keys.host.delegate.playPauseRequests, 1, "a key repeat makes no request");
    CHECK_EQ(keys.next.keyDowns, 0, "and doesn't go up the chain either");
}

void testSpaceWithNoDelegate() {
    g_context = "Space with no delegate";
    KeyView keys = keyView();
    keys.host.view.delegate = nil;
    [keys.host.view keyDown:space(NO)];
    CHECK_EQ(keys.next.keyDowns, 1, "the press goes to super, and up the responder chain");
    [keys.host.view keyDown:space(YES)];
    CHECK_EQ(keys.next.keyDowns, 2, "so does a key repeat");
    CHECK_EQ(keys.host.delegate.playPauseRequests, 0, "and the fake, no longer the delegate, hears nothing");
}

void testKeyEquivalentsWithNoWindow() {
    KeyView keys = keyView();
    KeyEquivalentRecorder *subview = [[KeyEquivalentRecorder alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    [keys.host.view addSubview:subview];
    CHECK(keys.host.view.window == nil, "the view has no window, so it isn't any window's first responder");

    struct Case {
        const char *what;
        NSEvent *event;
    };
    const Case cases[] = {
        {"Cmd+Z", keyDown(@"z", @"z", NSEventModifierFlagCommand, NO, kKeyCodeZ)},
        {"Cmd+Shift+Z", keyDown(@"Z", @"Z", NSEventModifierFlagCommand | NSEventModifierFlagShift, NO, kKeyCodeZ)},
        {"Cmd+F", keyDown(@"f", @"f", NSEventModifierFlagCommand, NO, kKeyCodeF)},
        {"Cmd+G", keyDown(@"g", @"g", NSEventModifierFlagCommand, NO, kKeyCodeG)},
        {"Cmd+Shift+G", keyDown(@"G", @"G", NSEventModifierFlagCommand | NSEventModifierFlagShift, NO, kKeyCodeG)},
        {"Cmd+Option+Z", keyDown(@"Ω", @"z", NSEventModifierFlagCommand | NSEventModifierFlagOption, NO, kKeyCodeZ)},
    };
    NSInteger offered = 0;
    for (const Case &c : cases) {
        g_context = std::string(c.what) + " with no window";
        CHECK(![keys.host.view performKeyEquivalent:c.event], "refused: NO");
        offered++;
        CHECK_EQ(subview.offered, offered, "it went to super, which offered it to the subviews");
        CHECK_EQ(keys.host.delegate.undoRequests, 0, "no undo request");
        CHECK_EQ(keys.host.delegate.redoRequests, 0, "no redo request");
        CHECK_EQ(keys.host.delegate.findRequests, 0, "no find request");
        CHECK_EQ(keys.host.delegate.findStepRequests, 0, "no find step request");
    }
}

// An arrow or Page key, as AppKit hands it over: its function-key character, the function-key flag.
NSEvent *functionKey(unichar key, unsigned short keyCode) {
    NSString *characters = [NSString stringWithCharacters:&key length:1];
    return keyDown(characters, characters, NSEventModifierFlagFunction, NO, keyCode);
}

// Rows (p6-design Y6) runs List's -keyDown: and -moveFocusBy: at Rows' 48-point rows, the group column at 0 as the
// columns controller shows it: Down moves one track, PageDown and PageUp move the 300-point view over 48, 6 rows, with
// light headers (one group of 40 here, so no header row in the way) and with none. List, as a control, pages by 300 / 22.
void testRowsArrowAndPageKeys() {
    for (long headers : {1L, 0L}) {
        g_context = headers ? "Rows keys, light headers" : "Rows keys, no headers";
        simplaylist::SimPlaylistSettings s = settings();
        s.displayStyle = simplaylist::kDisplayStyleRows;
        s.rowsGroupHeaders = headers;
        s.displaySize = 1;
        HostedView host = hostedView(NSMakeSize(400, 300), simplaylist::styledViewSettings(s));
        host.view.groupColumnWidth = 0;
        [host.view applyDisplayLayout:groupedLayout(100, 40)];
        CHECK_DOUBLE_EQ(host.view.rowHeight, 48, "Rows' 48-point rows");
        CHECK_EQ([host.view rowCount], headers ? 100 + 3 : 100, "a row per track, and per group with light headers");
        host.view.focusIndex = 0;

        [host.view keyDown:functionKey(NSDownArrowFunctionKey, kKeyCodeDown)];
        CHECK_EQ(host.view.focusIndex, 1, "Down moves one track");
        CHECK([host.view.selectedIndices isEqualToIndexSet:[NSIndexSet indexSetWithIndex:1]], "and selects it");
        [host.view keyDown:functionKey(NSPageDownFunctionKey, kKeyCodePageDown)];
        CHECK_EQ(host.view.focusIndex, 1 + 300 / 48, "PageDown moves the visible height over 48: 6 tracks");
        [host.view keyDown:functionKey(NSUpArrowFunctionKey, kKeyCodeUp)];
        CHECK_EQ(host.view.focusIndex, 300 / 48, "Up moves one track back");
        [host.view keyDown:functionKey(NSPageUpFunctionKey, kKeyCodePageUp)];
        CHECK_EQ(host.view.focusIndex, 0, "PageUp moves 6 back");
        CHECK_EQ(host.delegate.selectionChanges, 4, "each move tells the delegate once");
    }

    g_context = "List keys, the control";
    KeyView keys = keyView();
    keys.host.view.focusIndex = 0;
    [keys.host.view keyDown:functionKey(NSPageDownFunctionKey, kKeyCodePageDown)];
    // Track 0 is row 1, under group 0's header; 13 rows on is row 14, track 12, as group 1's header is row 9.
    CHECK_EQ([keys.host.view rowForPlaylistIndex:keys.host.view.focusIndex], 1 + 300 / 22,
             "List's PageDown moves 300 / 22 rows: 13");
    CHECK_EQ(keys.host.view.focusIndex, 12, "to track 12");
}

// S49: a fresh plain Up on the first track asks the delegate, in List and Rows; taken, the focus and selection stay.
void testUpToField() {
    const auto upWith = [](NSEventModifierFlags modifiers, BOOL repeat) {
        const unichar up = NSUpArrowFunctionKey;
        NSString *characters = [NSString stringWithCharacters:&up length:1];
        return keyDown(characters, characters, NSEventModifierFlagFunction | modifiers, repeat, kKeyCodeUp);
    };
    for (long style : {(long)simplaylist::kDisplayStyleList, (long)simplaylist::kDisplayStyleRows,
                       (long)simplaylist::kDisplayStyleGrid}) {
        g_context = "Up on the first track, style " + std::to_string(style);
        simplaylist::SimPlaylistSettings s = settings();
        s.displayStyle = style;
        HostedView host = hostedView(NSMakeSize(400, 300), simplaylist::styledViewSettings(s));
        [host.view applyDisplayLayout:groupedLayout(40, 8)];
        FieldDelegate *delegate = [[FieldDelegate alloc] init];
        host.view.delegate = delegate;
        delegate.takes = YES;
        host.view.focusIndex = 0;
        [host.view keyDown:upWith(0, NO)];
        if (style == simplaylist::kDisplayStyleGrid) {
            CHECK_EQ(delegate.asks, 0, "Grid never asks");
            continue;
        }
        CHECK_EQ(delegate.asks, 1, "asked once");
        CHECK_EQ(delegate.selectionChanges, 0, "taken: nothing selected");
        [host.view keyDown:upWith(0, YES)];
        for (NSEventModifierFlags modifier : {NSEventModifierFlagShift, NSEventModifierFlagCommand, NSEventModifierFlagOption,
                                              NSEventModifierFlagControl}) {
            [host.view keyDown:upWith(modifier, NO)];
        }
        CHECK_EQ(delegate.asks, 1, "a held or modified Up doesn't ask");
        host.view.focusIndex = 1;
        [host.view keyDown:upWith(0, NO)];
        CHECK_EQ(delegate.asks, 1, "nor one on the second track");
        CHECK_EQ(host.view.focusIndex, 0, "which moves to the first");
        delegate.takes = NO;
        [host.view keyDown:upWith(0, NO)];
        CHECK_EQ(delegate.asks, 2, "asked there");
        CHECK_EQ(host.view.focusIndex, 0, "not taken: the focus stays on the first track");
    }
}

// -becomeFirstResponder, called as a window calls it in -makeFirstResponder: (with no window, by hand): it accepts and
// tells the delegate once, a resign tells it nothing, and with no delegate it accepts all the same.
void testBecomeFirstResponder() {
    g_context = "becoming first responder";
    KeyView keys = keyView();
    CHECK([keys.host.view becomeFirstResponder], "accepted: YES");
    CHECK_EQ(keys.host.delegate.firstResponderChanges, 1, "the delegate is told once");
    CHECK_EQ(keys.host.delegate.selectionChanges, 0, "and of nothing else: no selection change");
    CHECK_EQ(keys.host.delegate.playPauseRequests + keys.host.delegate.undoRequests + keys.host.delegate.redoRequests +
                 keys.host.delegate.findRequests + keys.host.delegate.findStepRequests,
             0, "no request");
    CHECK([keys.host.view resignFirstResponder], "a resign is accepted too");
    CHECK_EQ(keys.host.delegate.firstResponderChanges, 1, "and tells it nothing");
    [keys.host.view becomeFirstResponder];
    CHECK_EQ(keys.host.delegate.firstResponderChanges, 2, "becoming it again tells it again, once");

    g_context = "becoming first responder with no delegate";
    keys.host.view.delegate = nil;
    CHECK([keys.host.view becomeFirstResponder], "accepted: YES");
    CHECK_EQ(keys.host.delegate.firstResponderChanges, 2, "the fake, no longer the delegate, hears nothing");
}

NSEvent *returnKey(NSEventModifierFlags modifiers, BOOL repeat) {
    return keyDown(@"\r", @"\r", modifiers, repeat, kKeyCodeReturn);
}

NSString *activationsText(FakeViewDelegate *delegate) {
    return delegate.activations ? [delegate.activations componentsJoinedByString:@" "] : @"";
}

// Option+Return (p7-design 3.8, W16, K14). Today's log first: plain Return activates the focus and asks nothing. With a
// delegate that answers NO, as the controller does with Browsing off (mode 0), Option+Return and Option+keypad Enter
// are asked about once each and then activate exactly as Return does, which is all they did before W16. With one that
// answers YES (Browsing on: Show in Browser), the delegate is asked with the modifiers and the focus and nothing is
// activated. Shift+Return, Cmd+Option+Return and Ctrl+Option+Return aren't asked about (K14), nor is a repeat; with no
// focus a NO activates nothing, as Return with no focus; with no delegate the keys do what Return does there: nothing.
void testOptionReturn() {
    g_context = "Return, today's log";
    KeyView keys = keyView();
    keys.host.view.focusIndex = 5;
    [keys.host.view keyDown:returnKey(0, NO)];
    CHECK_STR(activationsText(keys.host.delegate).UTF8String, "5", "Return activates the focus");
    CHECK_EQ(keys.host.delegate.returnRequests, 0, "and asks nothing");
    NSString *const today = activationsText(keys.host.delegate);

    g_context = "Option+Return, the delegate answering NO (mode 0)";
    KeyView mode0 = keyView();
    mode0.host.view.focusIndex = 5;
    [mode0.host.view keyDown:returnKey(NSEventModifierFlagOption, NO)];
    CHECK_STR(activationsText(mode0.host.delegate).UTF8String, today.UTF8String, "the same activation as Return");
    CHECK_EQ(mode0.host.delegate.returnRequests, 1, "asked once first");
    CHECK_EQ((long)(mode0.host.delegate.lastReturnModifiers & NSEventModifierFlagDeviceIndependentFlagsMask),
             (long)NSEventModifierFlagOption, "with Option");
    CHECK_EQ(mode0.host.delegate.lastReturnFocus, 5, "and the focus");
    [mode0.host.view keyDown:keyDown([NSString stringWithFormat:@"%C", (unichar)NSEnterCharacter],
                                     [NSString stringWithFormat:@"%C", (unichar)NSEnterCharacter],
                                     NSEventModifierFlagOption | NSEventModifierFlagNumericPad, NO, kKeyCodeKeypadEnter)];
    CHECK_STR(activationsText(mode0.host.delegate).UTF8String, "5 5", "Option+keypad Enter: the same again");
    CHECK_EQ(mode0.host.delegate.returnRequests, 2, "asked about too");
    CHECK_EQ(mode0.host.delegate.selectionChanges, 0, "no selection change");
    CHECK_EQ(mode0.next.keyDowns, 0, "and nothing passed up");

    g_context = "Option+Return, the delegate answering YES (mode 1)";
    KeyView mode1 = keyView();
    mode1.host.delegate.handlesReturn = YES;
    mode1.host.view.focusIndex = 7;
    [mode1.host.view keyDown:returnKey(NSEventModifierFlagOption, NO)];
    CHECK_EQ(mode1.host.delegate.returnRequests, 1, "the delegate is asked");
    CHECK_EQ(mode1.host.delegate.lastReturnFocus, 7, "with the focus");
    CHECK_STR(activationsText(mode1.host.delegate).UTF8String, "", "it took the key: nothing activated");
    CHECK_EQ(mode1.next.keyDowns, 0, "nothing passed up");
    [mode1.host.view keyDown:returnKey(NSEventModifierFlagOption, YES)];
    CHECK_EQ(mode1.host.delegate.returnRequests, 1, "a key repeat isn't asked about");
    CHECK_STR(activationsText(mode1.host.delegate).UTF8String, "", "nor activates");

    g_context = "Return with other modifiers, the delegate answering YES";
    const NSEventModifierFlags others[] = {
        NSEventModifierFlagShift,
        NSEventModifierFlagCommand | NSEventModifierFlagOption,
        NSEventModifierFlagControl | NSEventModifierFlagOption,
        NSEventModifierFlagShift | NSEventModifierFlagOption,
    };
    for (NSEventModifierFlags modifiers : others) {
        [mode1.host.view keyDown:returnKey(modifiers, NO)];
    }
    CHECK_EQ(mode1.host.delegate.returnRequests, 1, "none of them asked about (K14)");
    CHECK_STR(activationsText(mode1.host.delegate).UTF8String, "7 7 7 7", "each activates, as Return");

    g_context = "Option+Return with no focus";
    KeyView none = keyView();
    none.host.view.focusIndex = -1;
    [none.host.view keyDown:returnKey(NSEventModifierFlagOption, NO)];
    CHECK_EQ(none.host.delegate.returnRequests, 1, "asked, with no focus");
    CHECK_EQ(none.host.delegate.lastReturnFocus, -1, "focus -1");
    CHECK_STR(activationsText(none.host.delegate).UTF8String, "", "NO: nothing activated, as Return with no focus");

    g_context = "Option+Return with no delegate";
    KeyView alone = keyView();
    alone.host.view.focusIndex = 5;
    alone.host.view.delegate = nil;
    [alone.host.view keyDown:returnKey(NSEventModifierFlagOption, NO)];
    CHECK_EQ(alone.host.delegate.returnRequests, 0, "the fake, no longer the delegate, hears nothing");
    CHECK_STR(activationsText(alone.host.delegate).UTF8String, "", "nothing activated");
    CHECK_EQ(alone.next.keyDowns, 0, "and the key goes no further, as Return");
}

NSEvent *deleteKey(unichar character, NSEventModifierFlags modifiers, BOOL repeat) {
    NSString *characters = [NSString stringWithCharacters:&character length:1];
    return keyDown(characters, characters, modifiers, repeat,
                   character == NSDeleteFunctionKey ? kKeyCodeForwardDelete : kKeyCodeBackspace);
}

void testDeleteKeys() {
    const unichar keys[] = {NSDeleteCharacter, NSBackspaceCharacter, NSDeleteFunctionKey};
    const NSEventModifierFlags modifiers[] = {
        0, NSEventModifierFlagShift, NSEventModifierFlagOption, NSEventModifierFlagCommand, NSEventModifierFlagControl};
    for (bool taken : {false, true}) {
        g_context = taken ? "Delete keys, the delegate taking them (the Browser)" : "Delete keys, as anywhere else";
        KeyView view = keyView();
        view.host.delegate.handlesDelete = taken;
        [view.host.view selectRowAtIndex:3];
        NSInteger sent = 0;
        for (unichar key : keys) {
            for (NSEventModifierFlags flags : modifiers) {
                for (BOOL repeat : {NO, YES}) {
                    [view.host.view keyDown:deleteKey(key, flags, repeat)];
                    sent++;
                }
            }
        }
        CHECK_EQ(view.host.delegate.deleteRequests, sent, "each asked about once, any modifiers, repeats too");
        CHECK_EQ(view.host.delegate.removals, taken ? 0 : sent, "a removal for each NO, none for a YES");
        CHECK_EQ(view.next.keyDowns, 0, "and the key goes no further");
    }

    g_context = "Command with a Delete key, as a key equivalent";
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:YES];
    window.releasedWhenClosed = NO;
    KeyView view = keyView();
    window.contentView = view.host.scrollView;
    NSEvent *const backspace = deleteKey(NSDeleteCharacter, NSEventModifierFlagCommand, NO);
    NSEvent *const forward = deleteKey(NSDeleteFunctionKey, NSEventModifierFlagCommand, NO);
    view.host.delegate.handlesDelete = YES;
    CHECK(![view.host.view performKeyEquivalent:backspace], "not the first responder: not the view's");
    CHECK_EQ(view.host.delegate.deleteRequests, 0, "and nothing asked");
    CHECK([window makeFirstResponder:view.host.view], "the first responder of a window never shown");
    CHECK([view.host.view performKeyEquivalent:backspace], "taken, before a menu item can have it");
    CHECK([view.host.view performKeyEquivalent:forward], "forward delete too");
    CHECK_EQ(view.host.delegate.deleteRequests, 2, "asked once each");
    CHECK(![view.host.view performKeyEquivalent:deleteKey(NSDeleteCharacter, 0, NO)], "with no Command: -keyDown:'s");
    CHECK_EQ(view.host.delegate.deleteRequests, 2, "not asked here");
    view.host.delegate.handlesDelete = NO;
    CHECK(![view.host.view performKeyEquivalent:backspace], "a NO: the menu bar's turn, then -keyDown:'s");
    CHECK_EQ(view.host.delegate.removals, 0, "nothing removed as a key equivalent");
    window.contentView = [[NSView alloc] init];
}

}  // namespace

// Find's marks and jumps on the view (H4): 40 tracks in groups of 8, List's 22-point rows under 22-point headers, in a
// 400x300 clip.
void testFindMarksAndJumps() {
    g_context = "find marks";
    KeyView keys = keyView();
    SimPlaylistView *view = keys.host.view;
    CHECK(view.findMatches == nil, "none at first");
    CHECK_EQ(view.findCurrentIndex, -1, "and no current");
    NSMutableIndexSet *matches = [NSMutableIndexSet indexSetWithIndex:3];
    [matches addIndex:30];
    [view setFindMatches:matches current:30];
    [matches addIndex:5];
    CHECK_EQ((NSInteger)view.findMatches.count, 2, "a copy: a later change of the caller's set doesn't reach it");
    CHECK_EQ(view.findCurrentIndex, 30, "the current");
    [view setFindMatches:nil current:-1];
    CHECK(view.findMatches == nil, "cleared");

    g_context = "find reveal";
    scrollTo(keys.host, 0);
    [view revealPlaylistIndex:2];
    CHECK_DOUBLE_EQ(clipOriginY(keys.host), 0, "a track in view: no scroll");
    const NSRect far = [view rectForRow:[view rowForPlaylistIndex:35]];
    [view revealPlaylistIndex:35];
    const CGFloat maxY = NSHeight(view.frame) - 300;
    CHECK_DOUBLE_EQ(clipOriginY(keys.host), MIN(maxY, NSMidY(far) - 150), "a track out of view: to the middle");
    const CGFloat at = clipOriginY(keys.host);
    [view revealPlaylistIndex:40];
    [view revealPlaylistIndex:-1];
    CHECK_DOUBLE_EQ(clipOriginY(keys.host), at, "an index outside the list: nothing");

    g_context = "find select";
    scrollTo(keys.host, 0);
    const NSInteger before = keys.host.delegate.selectionChanges;
    [view selectAndFocusPlaylistIndex:20];
    CHECK([view.selectedIndices isEqualToIndexSet:[NSIndexSet indexSetWithIndex:20]], "that track alone selected");
    CHECK_EQ(view.focusIndex, 20, "focused");
    CHECK(clipOriginY(keys.host) > 0, "revealed");
    CHECK_EQ(keys.host.delegate.selectionChanges, before + 1, "the delegate told once");
    [view selectAndFocusPlaylistIndex:99];
    CHECK_EQ(view.focusIndex, 20, "an index outside the list: nothing");
    CHECK_EQ(keys.host.delegate.selectionChanges, before + 1, "and nothing told");
}

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testSpaceWithDelegate();
        testSpaceWithNoDelegate();
        testKeyEquivalentsWithNoWindow();
        testRowsArrowAndPageKeys();
        testUpToField();
        testBecomeFirstResponder();
        testOptionReturn();
        testDeleteKeys();
        testFindMarksAndJumps();
    }
    TEST_MAIN_END();
}
