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
//  and so a window: not reached here. The cases B6b couldn't add while the view reached the SDK. Run by
//  Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_FRAMEWORKS: AppKit QuartzCore

#import "ViewFixtures.h"
#import "TestHarness.h"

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

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testSpaceWithDelegate();
        testSpaceWithNoDelegate();
        testKeyEquivalentsWithNoWindow();
    }
    TEST_MAIN_END();
}
