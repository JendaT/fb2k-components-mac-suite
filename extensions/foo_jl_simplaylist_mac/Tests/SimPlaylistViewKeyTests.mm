//
//  SimPlaylistViewKeyTests.mm
//  foo_simplaylist_mac
//
//  Where the view sends Space, Cmd+Z, Cmd+Shift+Z, Cmd+F and Cmd+Option+Z, with no window, against the fake
//  delegate's request counts (Tests/ViewFixtures.h). Space with a delegate is one play/pause request a press and
//  nothing for a key repeat; with no delegate it goes up the responder chain, repeats too, which a recording next
//  responder sees (and so no NSBeep). A view with no window is never its window's first responder, so every key
//  equivalent stops at the first-responder gate: it goes to super, whose walk of the subviews a recording subview
//  sees, the answer is NO and the delegate hears nothing. The modifier rules behind the gate need a first responder,
//  and so a window: not reached here. The cases B6b couldn't add while the view reached the SDK. Rows (p6-design Y6)
//  takes List's key code at its own metrics: Down moves one track and PageDown the visible height over 48 points, light
//  headers or none, where List's 22-point rows page by 13. And the first-responder delegate (D209): sent once each time
//  -becomeFirstResponder accepts, never by a resign, and with no delegate the view still accepts. Run by
//  Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_FRAMEWORKS: AppKit QuartzCore

#import "ViewFixtures.h"
#import "TestHarness.h"
#include "../src/Core/DisplayStyle.h"

using namespace fixtures;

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

namespace {

const unsigned short kKeyCodeSpace = 49;
const unsigned short kKeyCodeZ = 6;
const unsigned short kKeyCodeF = 3;
const unsigned short kKeyCodePageDown = 121;
const unsigned short kKeyCodeDown = 125;
const unsigned short kKeyCodeUp = 126;
const unsigned short kKeyCodePageUp = 116;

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
        CHECK_EQ(keys.host.delegate.searchRequests, 0, "no search request");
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

// -becomeFirstResponder, called as a window calls it in -makeFirstResponder: (with no window, by hand): it accepts and
// tells the delegate once, a resign tells it nothing, and with no delegate it accepts all the same.
void testBecomeFirstResponder() {
    g_context = "becoming first responder";
    KeyView keys = keyView();
    CHECK([keys.host.view becomeFirstResponder], "accepted: YES");
    CHECK_EQ(keys.host.delegate.firstResponderChanges, 1, "the delegate is told once");
    CHECK_EQ(keys.host.delegate.selectionChanges, 0, "and of nothing else: no selection change");
    CHECK_EQ(keys.host.delegate.playPauseRequests + keys.host.delegate.undoRequests + keys.host.delegate.redoRequests +
                 keys.host.delegate.searchRequests,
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

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testSpaceWithDelegate();
        testSpaceWithNoDelegate();
        testKeyEquivalentsWithNoWindow();
        testRowsArrowAndPageKeys();
        testBecomeFirstResponder();
    }
    TEST_MAIN_END();
}
