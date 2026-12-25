//
//  JLSearchBarTests.mm
//  foo_simplaylist_mac
//
//  The search field's bar with an input method composing in it (UI/JLSearchBar.h, S43, K2), in a window that never shows,
//  its field editor driven as an input method drives it. Marked text: composing, told by onComposingChanged a hop later, no
//  text reported; a commit through onTextChanged alone, a composition abandoned through onComposingChanged alone; typing
//  and a moved caret call no onComposingChanged. The character count: composed characters, the spaces around the text left
//  out. S46, S49: Right and Left, and Down, Up and Tab, go to the element. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/JLSearchBar.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/JLSearchBar.h"
#import "TestHarness.h"

#include <cmath>

namespace {

struct Bar {
    NSWindow *window = nil;
    JLSearchBar *bar = nil;
    NSTextView *editor = nil;
};

Bar makeBar() {
    Bar made;
    made.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 40)
                                              styleMask:NSWindowStyleMaskBorderless
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    made.window.releasedWhenClosed = NO;
    made.bar = [[JLSearchBar alloc] initWithFrame:NSMakeRect(0, 0, 300, 32)];
    [made.window.contentView addSubview:made.bar];
    [made.bar focusSelectingAll];
    NSText *editor = made.bar.field.currentEditor;
    if ([editor isKindOfClass:[NSTextView class]]) made.editor = (NSTextView *)editor;
    return made;
}

constexpr NSRange kAtCaret = {NSNotFound, 0};

void mark(const Bar &made, NSString *text) {
    [made.editor setMarkedText:text selectedRange:NSMakeRange(text.length, 0) replacementRange:kAtCaret];
}

// The main queue's work so far: the hop the bar reads its editor again in.
void runHop() {
    __block BOOL done = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        done = YES;
    });
    while (!done) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:1]];
}

void testComposing() {
    g_context = "composing";
    const Bar made = makeBar();
    CHECK(made.editor != nil, "the field's editor");
    if (!made.editor) return;
    __block int texts = 0;
    __block int compositions = 0;
    __block BOOL composingInText = NO;
    JLSearchBar *bar = made.bar;
    __weak JLSearchBar *weakBar = bar;
    bar.onTextChanged = ^(NSString *) {
        texts++;
        composingInText = weakBar.composing;
    };
    bar.onComposingChanged = ^{
        compositions++;
    };
    CHECK(!bar.composing, "not at first");
    [made.editor insertText:@"a" replacementRange:kAtCaret];
    runHop();
    CHECK(texts == 1 && compositions == 0 && !bar.composing, "a typed letter: a text alone");

    mark(made, @"k");
    CHECK(bar.composing && [bar.text isEqualToString:@"ak"], "marked text: composing, and in the text");
    CHECK(texts == 1 && compositions == 0, "nothing told in the same pass");
    runHop();
    CHECK(texts == 1 && compositions == 1, "its start told a hop later, no text");
    mark(made, @"ka");
    runHop();
    CHECK(texts == 1 && compositions == 1, "each further step tells nothing");
    [made.editor insertText:@"ka" replacementRange:kAtCaret];
    CHECK(!bar.composing && [bar.text isEqualToString:@"aka"], "committed as it stood");
    CHECK(texts == 2 && !composingInText, "a text, the composition over by then");
    runHop();
    CHECK(texts == 2 && compositions == 1, "its end told by the text alone");

    mark(made, @"x");
    runHop();
    CHECK(texts == 2 && compositions == 2 && bar.composing, "another starts");
    mark(made, @"");
    CHECK(!bar.composing && [bar.text isEqualToString:@"aka"], "abandoned: the text as it was");
    runHop();
    CHECK(texts == 2 && compositions == 3, "its end told, with no text");

    mark(made, @"k");
    [made.editor insertText:@"\u304B" replacementRange:kAtCaret];
    CHECK(texts == 3 && [bar.text isEqualToString:@"aka\u304B"], "begun and committed within one pass: a text");
    runHop();
    CHECK(texts == 3 && compositions == 3, "and nothing after it");

    made.editor.selectedRange = NSMakeRange(0, 0);
    runHop();
    CHECK(texts == 3 && compositions == 3, "a moved caret tells nothing");

    made.editor.selectedRange = NSMakeRange(made.editor.string.length, 0);
    mark(made, @"n");
    runHop();
    CHECK(texts == 3 && compositions == 4 && bar.composing, "one more starts");
    [made.editor unmarkText];
    made.editor.selectedRange = NSMakeRange(0, 0);
    runHop();
    CHECK(!bar.composing && [bar.text isEqualToString:@"aka\u304Bn"], "ended by unmarkText: its marked text kept");
    CHECK(texts == 4, "and told as a text, once");
}

// S46: Right and Left at the text's end go to the element; elsewhere, or not taken, they move the caret.
void testSourceKeys() {
    g_context = "source keys";
    const Bar made = makeBar();
    if (!made.editor) return;
    __block int asked = 0;
    __block NSInteger last = 0;
    __block BOOL takes = YES;
    made.bar.onSourceKey = ^BOOL(NSInteger delta) {
        asked++;
        last = delta;
        return takes;
    };
    [made.editor insertText:@"abc" replacementRange:kAtCaret];
    [made.editor doCommandBySelector:@selector(moveRight:)];
    CHECK(asked == 1 && last == 1, "Right at the end");
    [made.editor doCommandBySelector:@selector(moveLeft:)];
    CHECK(asked == 2 && last == -1 && made.editor.selectedRange.location == 3, "Left at the end, taken: the caret stays");
    takes = NO;
    [made.editor doCommandBySelector:@selector(moveLeft:)];
    CHECK(asked == 3 && made.editor.selectedRange.location == 2, "not taken: the caret moves");
    [made.editor doCommandBySelector:@selector(moveLeft:)];
    CHECK(asked == 3 && made.editor.selectedRange.location == 1, "inside the text: not asked");
    [made.editor selectAll:nil];
    [made.editor doCommandBySelector:@selector(moveRight:)];
    CHECK(asked == 3, "with a selection: not asked");
}

// Makes the key NSApp's current event, as it is while the field editor handles it.
void press(unichar character, NSEventModifierFlags modifiers, BOOL repeat) {
    NSString *characters = [NSString stringWithCharacters:&character length:1];
    [NSApp postEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                      location:NSZeroPoint
                                 modifierFlags:modifiers
                                     timestamp:0
                                  windowNumber:0
                                       context:nil
                                    characters:characters
                   charactersIgnoringModifiers:characters
                                     isARepeat:repeat
                                       keyCode:125]
             atStart:YES];
    [NSApp nextEventMatchingMask:NSEventMaskKeyDown untilDate:nil inMode:NSDefaultRunLoopMode dequeue:YES];
}

// S49: Down, Up and Tab, with how they were pressed; not taken, they are AppKit's.
void testStepKeys() {
    g_context = "Down, Up and Tab";
    const Bar made = makeBar();
    if (!made.editor) return;
    __block int steps = 0;
    __block int tabs = 0;
    __block NSInteger last = 0;
    __block SourceKey how;
    __block BOOL takes = YES;
    made.bar.onStep = ^BOOL(NSInteger delta, SourceKey key) {
        steps++;
        last = delta;
        how = key;
        return takes;
    };
    made.bar.onTab = ^BOOL {
        tabs++;
        return takes;
    };
    id<NSControlTextEditingDelegate> delegate = (id<NSControlTextEditingDelegate>)made.bar;
    const auto taken = [&](SEL command) {
        return (bool)[delegate control:made.bar.field textView:made.editor doCommandBySelector:command];
    };
    [made.editor insertText:@"abc" replacementRange:kAtCaret];
    made.editor.selectedRange = NSMakeRange(1, 0);
    press(NSDownArrowFunctionKey, NSEventModifierFlagFunction | NSEventModifierFlagNumericPad, NO);
    CHECK(NSApp.currentEvent.type == NSEventTypeKeyDown, "the key is the current event");
    CHECK(taken(@selector(moveDown:)) && steps == 1 && last == 1, "Down, wherever the caret is");
    CHECK(!how.held && !how.modified && !how.composing, "fresh, an arrow's own flags no modifier");
    CHECK(taken(@selector(moveUp:)) && steps == 2 && last == -1, "Up");
    CHECK(taken(@selector(insertTab:)) && tabs == 1, "Tab");
    CHECK(!taken(@selector(insertBacktab:)) && tabs == 1 && steps == 2, "Shift+Tab is AppKit's");
    takes = NO;
    CHECK(!taken(@selector(moveDown:)) && !taken(@selector(moveUp:)) && !taken(@selector(insertTab:)), "not taken: AppKit's");
    takes = YES;

    press(NSDownArrowFunctionKey, 0, YES);
    taken(@selector(moveDown:));
    CHECK(how.held && !how.modified, "a repeat is told");
    CHECK(!taken(@selector(insertTab:)) && tabs == 2, "a held Tab isn't asked about");
    press('n', NSEventModifierFlagControl, NO);
    taken(@selector(moveDown:));
    CHECK(!how.held && how.modified, "so is a modifier");
    press(NSDownArrowFunctionKey, 0, NO);
    mark(made, @"k");
    taken(@selector(moveDown:));
    CHECK(how.composing, "and an input method composing");
    CHECK(!taken(@selector(insertTab:)) && tabs == 2, "whose Tab isn't asked about");
}

void testCharacters() {
    g_context = "hasComposedCharacters";
    JLSearchBar *bar = [[JLSearchBar alloc] initWithFrame:NSMakeRect(0, 0, 300, 32)];
    const auto has = [&](NSString *text, NSUInteger count) {
        bar.text = text;
        return (bool)[bar hasComposedCharacters:count];
    };
    CHECK(!has(@"", 1) && has(@"", 0), "empty");
    CHECK(has(@"a", 1) && !has(@"a", 2), "one letter");
    CHECK(has(@"ab", 2) && !has(@"ab", 3), "two");
    CHECK(!has(@"  a ", 2), "the spaces around don't count");
    CHECK(has(@"a b", 3), "one inside does");
    CHECK(!has(@"\u6728", 2) && has(@"\u6728\u6751", 2), "a CJK character is one");
    CHECK(!has(@"e\u0301", 2), "a letter with its combining accent is one");
    CHECK(!has(@"\U0001D11E", 2), "a character of two UTF-16 units is one");
}

// The text told once however it changes, Return and Esc, and the field's place in the bar.
void testReports() {
    g_context = "what the field tells";
    const Bar made = makeBar();
    if (!made.editor) return;
    JLSearchBar *bar = made.bar;
    __block NSMutableArray<NSString *> *told = [NSMutableArray array];
    bar.onTextChanged = ^(NSString *text) {
        [told addObject:text];
    };
    bar.onReturn = ^{
        [told addObject:@"<return>"];
    };
    bar.onEscapeWhenEmpty = ^{
        [told addObject:@"<escape>"];
    };
    [made.editor insertText:@"ab" replacementRange:kAtCaret];
    [bar.field sendAction:bar.field.action to:bar.field.target];
    CHECK([told isEqualToArray:@[@"ab"]], "typed: told once, not again by the field's action");
    [made.editor doCommandBySelector:@selector(insertNewline:)];
    CHECK([told isEqualToArray:(@[@"ab", @"<return>"])], "Return");
    [made.editor doCommandBySelector:@selector(cancelOperation:)];
    CHECK([told isEqualToArray:(@[@"ab", @"<return>", @""])] && bar.text.length == 0, "Esc with text clears it");
    [made.editor doCommandBySelector:@selector(cancelOperation:)];
    CHECK([told.lastObject isEqualToString:@"<escape>"] && told.count == 4, "Esc with none");
    bar.text = @"set";
    [bar.field sendAction:bar.field.action to:bar.field.target];
    CHECK(told.count == 4, "a text that was set tells nothing");
    bar.field.stringValue = @"set, then changed";
    [made.editor doCommandBySelector:@selector(insertNewline:)];
    CHECK(told.count == 6 && [told[4] isEqualToString:@"set, then changed"] && [told[5] isEqualToString:@"<return>"],
          "Return tells a change that wasn't told yet first");
    bar.field.stringValue = @"\uFEFFabc";
    [bar.field sendAction:bar.field.action to:bar.field.target];
    CHECK(told.count == 7 && told[6].length == 4 && [told[6] isEqualToString:bar.text], "a byte order mark in front is told, too");

    g_context = "the field's place";
    CHECK([JLSearchBar preferredHeight] == 32, "the bar's height");
    const CGFloat height = bar.field.fittingSize.height;
    CHECK(NSEqualRects(bar.field.frame, NSMakeRect(8, std::floor((32 - height) / 2), 284, height)), "centred, 8 points in");
    [bar setFrameSize:NSMakeSize(10, 12)];
    CHECK(NSEqualRects(bar.field.frame, NSMakeRect(8, 0, 0, 12)), "no higher than the bar, no width below 0");
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testReports();
        testComposing();
        testSourceKeys();
        testStepKeys();
        testCharacters();
    }
    TEST_MAIN_END();
}
