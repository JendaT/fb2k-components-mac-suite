//
//  SimPlaylistWelcomeSheetTests.mm
//  foo_simplaylist_mac
//
//  The welcome sheet (UI/SimPlaylistWelcomeSheet.h, p8-design Z5; p9-design P9-2: the look only), built offscreen, most of
//  it never attached: no parent window, so nothing is shown and only NSApplication is needed. No radio button exists: the
//  only buttons are Skip and Done, and no text names Browsing or double-click. Preselection in the controls for several
//  snapshots, values a
//  control can't hold shown as the policy reads them; Return gives Done with the chosen values, through the window's
//  -sendEvent: and through the probe's -probePressReturn, once only; when the event doesn't end it (a first responder that
//  swallows keys), the probe clicks Done itself as a key only while Done's key equivalent is Return, it is the default
//  button and enabled, and its welcome_return note says what it saw (D292); attached to a parent window as the coordinator
//  attaches it (the parent never shown, the sheet off every screen), in this process in the background as the sandbox's
//  host is, AppKit parks Done's Return while the window isn't key, the probe's Return takes the window becoming key's step
//  and the key event ends the sheet, the step gives nothing back with no default button, Escape is Skip, and once the
//  window becomes key Return and keypad Enter end it as Done (D303); Escape, Command-period and cancelOperation: give Skip;
//  a click on either button says so (via button), a key says via key; Closed hands back what the controls held, and nothing
//  answers after an end; choosing Grid swaps the size pop-up's label, titles and value, and a size chosen there moves the
//  tile size only; the change handler (D310) is called after each pop-up's action with what the controls hold, never for
//  the preselection or after the end, and let go at the end; nothing is empty: every text, title and item has words, every control lies inside the content, no
//  wrapped label is cut short, no two controls overlap, Return and Escape are the buttons' keys, Done is the default button, the sheet doesn't stop
//  the app quitting (preventsApplicationTerminationWhenModal), and the sheet renders
//  to a PNG. The Preferences entry (Z7, p8-design 4.6 and L8): the sheet preselected from the values as they are now, as
//  the coordinator reads them, shows them, and its answer, written against those values with the sheet answered already,
//  writes only what was moved (nothing for Skip, Closed or Return unchanged, a stored value no control holds left as it
//  is), welcome_seen too while it isn't answered, and a second opening preselects what the first one wrote. Compiled with
//  the probe's methods (TEST_CFLAGS), which add methods and change nothing else. Not here: the sheet on a shown window in
//  an active app (the key window as AppKit makes it), the Preferences button and the page's reload, VoiceOver (hands-on).
//  Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistWelcomeSheet.mm
// TEST_CFLAGS: -DSIMPLAYLIST_PROBE=1
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistWelcomeSheet.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "../src/Core/CoreNames.h"
#import "TestHarness.h"

#include <string>
#include <vector>

using namespace simplaylist;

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

// A first responder that takes every key and does nothing with it: the probe's Return then finds the sheet not ended by
// the event, as the sandbox's window in an app in the background does.
@interface SwallowKeysView : NSView
@end

@implementation SwallowKeysView
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (void)keyDown:(NSEvent *)event {
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    return YES;
}
@end

namespace {

// What a completion handed back, each call.
struct Ending {
    WelcomeOutcome outcome;
    WelcomeValues values;
    SimPlaylistWelcomeVia via;
};

// A sheet begun with no parent, recording its completion's calls into endings.
SimPlaylistWelcomeSheet *begunSheet(const WelcomeValues &values, std::vector<Ending> *endings) {
    SimPlaylistWelcomeSheet *sheet = [[SimPlaylistWelcomeSheet alloc] initWithValues:values];
    endKeysQuietly(sheet.window);
    [sheet beginOnWindow:nil
              completion:^(WelcomeOutcome outcome, WelcomeValues ended, SimPlaylistWelcomeVia via) {
                  endings->push_back({outcome, ended, via});
              }];
    return sheet;
}

NSEvent *keyDown(NSWindow *window, NSString *characters, NSEventModifierFlags modifiers, unsigned short keyCode) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:modifiers
                           timestamp:0
                        windowNumber:window.windowNumber
                             context:nil
                          characters:characters
         charactersIgnoringModifiers:characters
                           isARepeat:NO
                             keyCode:keyCode];
}

NSEvent *returnKey(NSWindow *window) {
    return keyDown(window, @"\r", 0, 36);
}

NSEvent *escapeKey(NSWindow *window) {
    return keyDown(window, @"\e", 0, 53);
}

NSEvent *commandPeriod(NSWindow *window) {
    return keyDown(window, @".", NSEventModifierFlagCommand, 47);
}

// The sheet's window with a SwallowKeysView first responder.
void swallowKeys(SimPlaylistWelcomeSheet *sheet) {
    SwallowKeysView *view = [[SwallowKeysView alloc] initWithFrame:NSMakeRect(0, 0, 1, 1)];
    [sheet.window.contentView addSubview:view positioned:NSWindowBelow relativeTo:nil];
    [sheet.window makeFirstResponder:view];
}

// The text, printed beside the failure when it isn't the one expected.
#define CHECK_TEXT(actual, expected, what)                                      \
    do {                                                                        \
        const std::string chk_t = (actual);                                     \
        const std::string chk_w = (expected);                                   \
        CHECK(chk_t == chk_w, what);                                            \
        if (chk_t != chk_w) printf("  got:  %s\n  want: %s\n", chk_t.c_str(), chk_w.c_str()); \
    } while (0)

std::vector<std::string> itemTitles(NSPopUpButton *popup) {
    std::vector<std::string> titles;
    for (NSMenuItem *item in popup.itemArray) titles.push_back(item.title.UTF8String ?: "");
    return titles;
}

std::vector<std::string> sizeTitles(long style) {
    const WelcomeSizeControl control = welcomeSizeControl(style);
    return {control.titles[0], control.titles[1], control.titles[2]};
}

std::string text(NSString *string) {
    return string.UTF8String ?: "";
}

// The Style pop-up's item for a style.
NSInteger styleItemOf(long style) {
    for (std::size_t item = 0; item < kDisplayStylePrefsStyleCount; item++) {
        if (kDisplayStylePrefsStyles[item] == style) return (NSInteger)item;
    }
    return -1;
}

// The controls show these values: the style item, the size pop-up's label, titles and item.
#define CHECK_SHOWS(sheet, expected)                                                                             \
    do {                                                                                                         \
        const WelcomeValues chk_v = (expected);                                                                  \
        CHECK_EQ((long)kDisplayStylePrefsStyles[(sheet).stylePopup.indexOfSelectedItem], chk_v.style,           \
                 "the style item");                                                                              \
        CHECK(text((sheet).sizeLabel.stringValue) == welcomeSizeControl(chk_v.style).label, "the size label");   \
        CHECK(itemTitles((sheet).sizePopup) == sizeTitles(chk_v.style), "the size titles");                       \
        CHECK_EQ((long)(sheet).sizePopup.indexOfSelectedItem, welcomeSizeValue(chk_v), "the size item");        \
        CHECK((sheet).values == chk_v, "the values it holds");                                                  \
    } while (0)

void testPreselection() {
    const struct {
        WelcomeValues given;
        WelcomeValues shown;
        const char *what;
    } kRows[] = {
        {{kDisplayStyleList, 1, 1}, {kDisplayStyleList, 1, 1}, "List, Normal: an updated install"},
        {{kDisplayStyleRows, 2, 0}, {kDisplayStyleRows, 2, 0}, "Rows, Large"},
        {{kDisplayStyleList, 0, 2}, {kDisplayStyleList, 0, 2}, "Compact rows"},
        {{kDisplayStyleGrid, 0, 0}, {kDisplayStyleGrid, 0, 0}, "Grid with small tiles: the tile size shows"},
        {{kDisplayStyleGrid, 2, 2}, {kDisplayStyleGrid, 2, 2}, "Grid with large tiles"},
        {{7, 9, -3}, {kDisplayStyleList, 1, 0}, "values no control holds: List, Normal, the tile size clamped"},
        {{kDisplayStyleGrid, 1, 5}, {kDisplayStyleGrid, 1, 2}, "a tile size past Large: Large"},
    };
    for (const auto &row : kRows) {
        g_context = std::string("preselection: ") + row.what;
        SimPlaylistWelcomeSheet *sheet = [[SimPlaylistWelcomeSheet alloc] initWithValues:row.given];
        endKeysQuietly(sheet.window);
        CHECK_SHOWS(sheet, row.shown);
        CHECK(!sheet.ended, "not ended");
    }
}

void testReturnGivesDone() {
    g_context = "Return: Done with the chosen values";
    std::vector<Ending> endings;
    SimPlaylistWelcomeSheet *sheet = begunSheet({kDisplayStyleList, 1, 1}, &endings);
    CHECK([sheet probeChooseStyle:kDisplayStyleRows size:2], "a choice the controls offer");
    CHECK_SHOWS(sheet, (WelcomeValues{kDisplayStyleRows, 2, 1}));
    CHECK(endings.empty(), "a choice ends nothing");
    [sheet.window sendEvent:returnKey(sheet.window)];
    CHECK_EQ(endings.size(), 1, "one end");
    if (endings.size() == 1) {
        CHECK(endings[0].outcome == WelcomeOutcome::Done, "Done");
        CHECK(endings[0].values == (WelcomeValues{kDisplayStyleRows, 2, 1}), "with what the controls hold");
        CHECK_EQ((long)endings[0].via, (long)SimPlaylistWelcomeViaKey, "by a key");
    }
    CHECK(sheet.ended, "ended");
    [sheet.window sendEvent:returnKey(sheet.window)];
    [sheet.window sendEvent:escapeKey(sheet.window)];
    [sheet endClosedVia:SimPlaylistWelcomeViaQuit];
    CHECK_EQ(endings.size(), 1, "nothing more after the end");

    g_context = "Return through the probe's key";
    endings.clear();
    sheet = begunSheet({kDisplayStyleList, 1, 1}, &endings);
    CHECK([sheet probeChooseStyle:kDisplayStyleGrid size:0], "Grid with small tiles");
    CHECK_TEXT(text([sheet probePressReturn]),
               "key_window=0 unparked=0 event=1 default_before=done default_after=done key_before=return key_after=return "
               "enabled=1 pressed=0 ended=1",
               "the note: the event ended it, so the probe pressed nothing");
    CHECK_EQ(endings.size(), 1, "one end");
    if (endings.size() == 1) {
        CHECK(endings[0].outcome == WelcomeOutcome::Done, "Done");
        CHECK(endings[0].values == (WelcomeValues{kDisplayStyleGrid, 1, 0}), "the tile size moved, the row size not");
        CHECK_EQ((long)endings[0].via, (long)SimPlaylistWelcomeViaKey, "by a key");
    }

    g_context = "Return with nothing changed";
    endings.clear();
    sheet = begunSheet({kDisplayStyleRows, 0, 2}, &endings);
    [sheet probePressReturn];
    CHECK(endings.size() == 1 && endings[0].outcome == WelcomeOutcome::Done &&
              endings[0].values == (WelcomeValues{kDisplayStyleRows, 0, 2}),
          "Done with the preselection");

    g_context = "the probe's choice refuses what the controls don't offer";
    endings.clear();
    sheet = begunSheet({kDisplayStyleList, 1, 1}, &endings);
    CHECK(![sheet probeChooseStyle:7 size:1], "a style no item offers");
    CHECK(![sheet probeChooseStyle:kDisplayStyleRows size:3], "a size past Large");
    CHECK(![sheet probeChooseStyle:kDisplayStyleRows size:-1], "a negative size");
    CHECK_SHOWS(sheet, (WelcomeValues{kDisplayStyleList, 1, 1}));
    CHECK(endings.empty(), "and nothing ended");
}

void testEscapeGivesSkip() {
    const struct {
        const char *what;
        void (^press)(SimPlaylistWelcomeSheet *);
        WelcomeOutcome outcome;
        SimPlaylistWelcomeVia via;
    } kRows[] = {
        {"Escape through the window", ^(SimPlaylistWelcomeSheet *s) { [s.window sendEvent:escapeKey(s.window)]; },
         WelcomeOutcome::Skip, SimPlaylistWelcomeViaKey},
        {"Escape through the probe's key", ^(SimPlaylistWelcomeSheet *s) { [s probePressEscape]; }, WelcomeOutcome::Skip,
         SimPlaylistWelcomeViaKey},
        {"Command-period as a key equivalent",
         ^(SimPlaylistWelcomeSheet *s) { [s.window performKeyEquivalent:commandPeriod(s.window)]; }, WelcomeOutcome::Skip,
         SimPlaylistWelcomeViaKey},
        {"cancelOperation:", ^(SimPlaylistWelcomeSheet *s) { [s.window cancelOperation:nil]; }, WelcomeOutcome::Skip,
         SimPlaylistWelcomeViaKey},
        {"a click on Skip", ^(SimPlaylistWelcomeSheet *s) { [s.skipButton performClick:nil]; }, WelcomeOutcome::Skip,
         SimPlaylistWelcomeViaButton},
        {"a click on Done", ^(SimPlaylistWelcomeSheet *s) { [s.doneButton performClick:nil]; }, WelcomeOutcome::Done,
         SimPlaylistWelcomeViaButton},
        {"Return as a key equivalent", ^(SimPlaylistWelcomeSheet *s) { [s.window performKeyEquivalent:returnKey(s.window)]; },
         WelcomeOutcome::Done, SimPlaylistWelcomeViaKey},
    };
    for (const auto &row : kRows) {
        g_context = std::string("Skip and the way it came: ") + row.what;
        std::vector<Ending> endings;
        SimPlaylistWelcomeSheet *sheet = begunSheet({kDisplayStyleList, 1, 1}, &endings);
        [sheet probeChooseStyle:kDisplayStyleGrid size:2];
        row.press(sheet);
        CHECK_EQ(endings.size(), 1, "one end");
        if (endings.size() != 1) continue;
        CHECK(endings[0].outcome == row.outcome, "the outcome");
        CHECK_EQ((long)endings[0].via, (long)row.via, "the way");
        CHECK(endings[0].values == (WelcomeValues{kDisplayStyleGrid, 1, 2}), "what the controls held");
    }

    g_context = "a Command key that isn't Command-period";
    std::vector<Ending> endings;
    SimPlaylistWelcomeSheet *sheet = begunSheet({kDisplayStyleList, 1, 1}, &endings);
    [sheet.window performKeyEquivalent:keyDown(sheet.window, @"w", NSEventModifierFlagCommand, 13)];
    [sheet.window performKeyEquivalent:keyDown(sheet.window, @".", NSEventModifierFlagCommand | NSEventModifierFlagShift,
                                               47)];
    CHECK(endings.empty(), "answers nothing");
}

void testClosed() {
    for (SimPlaylistWelcomeVia via : {SimPlaylistWelcomeViaQuit, SimPlaylistWelcomeViaWindow}) {
        g_context = via == SimPlaylistWelcomeViaQuit ? "Closed for the quit" : "Closed for the window";
        std::vector<Ending> endings;
        SimPlaylistWelcomeSheet *sheet = begunSheet({kDisplayStyleList, 1, 1}, &endings);
        [sheet probeChooseStyle:kDisplayStyleRows size:0];
        [sheet endClosedVia:via];
        CHECK_EQ(endings.size(), 1, "one end, before endClosedVia: returns");
        if (endings.size() == 1) {
            CHECK(endings[0].outcome == WelcomeOutcome::Closed, "Closed");
            CHECK_EQ((long)endings[0].via, (long)via, "the way");
        }
        [sheet probePressReturn];
        [sheet.skipButton performClick:nil];
        CHECK_EQ(endings.size(), 1, "no answer after it");
    }

    g_context = "begun once";
    std::vector<Ending> first, second;
    std::vector<Ending> *secondPtr = &second;
    SimPlaylistWelcomeSheet *sheet = begunSheet({kDisplayStyleList, 1, 1}, &first);
    [sheet beginOnWindow:nil
              completion:^(WelcomeOutcome outcome, WelcomeValues values, SimPlaylistWelcomeVia via) {
                  secondPtr->push_back({outcome, values, via});
              }];
    [sheet probePressEscape];
    CHECK_EQ(first.size(), 1, "the first completion runs");
    CHECK_EQ(second.size(), 0, "a second begin is ignored");

    g_context = "an answer before any begin";
    SimPlaylistWelcomeSheet *unbegun = [[SimPlaylistWelcomeSheet alloc] initWithValues:{kDisplayStyleList, 1, 1}];
    endKeysQuietly(unbegun.window);
    [unbegun probePressReturn];
    CHECK(unbegun.ended, "ends, with no completion to call");
    std::vector<Ending> late;
    std::vector<Ending> *latePtr = &late;
    [unbegun beginOnWindow:nil
                completion:^(WelcomeOutcome outcome, WelcomeValues values, SimPlaylistWelcomeVia via) {
                    latePtr->push_back({outcome, values, via});
                }];
    CHECK(late.empty(), "a begin after the end does nothing");
}

// The probe's Return when the event doesn't end the sheet (D292): it clicks Done itself, as a key, only while Done was
// what Return presses before the event (its key equivalent Return, the window's default button) and enabled, and its note
// says what it saw. A first responder that swallows every key stands for a window that doesn't take Return. AppKit ties the
// two: a default button cell's key equivalent other than Return leaves the window with none, and no default button clears
// the key equivalent of the one that was.
void testProbeReturnNote() {
    struct Row {
        const char *what;
        void (^prepare)(SimPlaylistWelcomeSheet *);
        const char *note;
        size_t ends;
        WelcomeOutcome outcome;
    };
    const Row kRows[] = {
        {"the event swallowed: the probe clicks Done", ^(SimPlaylistWelcomeSheet *s) { swallowKeys(s); },
         "key_window=0 unparked=0 event=0 default_before=done default_after=done key_before=return "
         "key_after=return enabled=1 pressed=1 ended=1",
         1,
         WelcomeOutcome::Done},
        {"Done's key equivalent cleared, which AppKit takes as no default button: nothing pressed",
         ^(SimPlaylistWelcomeSheet *s) {
             swallowKeys(s);
             s.doneButton.keyEquivalent = @"";
         },
         "key_window=0 unparked=0 event=0 default_before=none default_after=none key_before=none "
         "key_after=none enabled=1 pressed=0 ended=0",
         0,
         WelcomeOutcome::Done},
        {"another key equivalent on Done, no default button either: nothing pressed",
         ^(SimPlaylistWelcomeSheet *s) {
             swallowKeys(s);
             s.doneButton.keyEquivalent = @"d";
         },
         "key_window=0 unparked=0 event=0 default_before=none default_after=none key_before=other "
         "key_after=other enabled=1 pressed=0 ended=0",
         0,
         WelcomeOutcome::Done},
        {"no default button, which AppKit takes as Done's Return cleared: nothing pressed",
         ^(SimPlaylistWelcomeSheet *s) {
             swallowKeys(s);
             s.window.defaultButtonCell = nil;
         },
         "key_window=0 unparked=0 event=0 default_before=none default_after=none key_before=none "
         "key_after=none enabled=1 pressed=0 ended=0",
         0,
         WelcomeOutcome::Done},
        {"Done disabled: nothing pressed",
         ^(SimPlaylistWelcomeSheet *s) {
             swallowKeys(s);
             s.doneButton.enabled = NO;
         },
         "key_window=0 unparked=0 event=0 default_before=done default_after=done key_before=return "
         "key_after=return enabled=0 pressed=0 ended=0",
         0,
         WelcomeOutcome::Done},
        {"already ended: nothing more",
         ^(SimPlaylistWelcomeSheet *s) { [s endClosedVia:SimPlaylistWelcomeViaQuit]; },
         "key_window=0 unparked=0 event=0 default_before=done default_after=done key_before=return "
         "key_after=return enabled=1 pressed=0 ended=1",
         1,
         WelcomeOutcome::Closed},
    };
    for (const Row &row : kRows) {
        g_context = std::string("the probe's Return: ") + row.what;
        std::vector<Ending> endings;
        SimPlaylistWelcomeSheet *sheet = begunSheet({kDisplayStyleList, 1, 1}, &endings);
        [sheet probeChooseStyle:kDisplayStyleRows size:2];
        row.prepare(sheet);
        CHECK_TEXT(text([sheet probePressReturn]), row.note, "the note");
        CHECK_EQ(endings.size(), row.ends, "the ends");
        if (row.ends == 1 && endings.size() == 1) {
            CHECK(endings[0].outcome == row.outcome, "the outcome");
            if (row.outcome == WelcomeOutcome::Done) {
                CHECK_EQ((long)endings[0].via, (long)SimPlaylistWelcomeViaKey, "Done by a key");
            }
            CHECK(endings[0].values == (WelcomeValues{kDisplayStyleRows, 2, 1}), "with what the controls hold");
        }
    }
}

// The sheet attached as the product attaches it (D303): Integration/WelcomeCoordinator.mm's attach begins it on a
// parent window with -beginOnWindow:completion:, -beginSheet:completionHandler: inside. This process is in the
// background, as the sandbox's host is, so the sheet's window never becomes key. The parent is never shown and the
// sheet's window starts far off every screen, so nothing appears; attaching still orders the sheet in, and ordering a
// window in is where AppKit parks its default button's Return: the default button cell's key equivalent cleared until
// the window becomes key, the cell still the default button. That is what the sandbox's welcome_return read
// (key_before=none default_before=done, pressed=0 ended=0). The probe's Return takes the window becoming key's step for
// it, and the key event itself then ends the sheet as Done, by key, with what the controls hold, and takes it off its
// window. That step gives back the default button's Return only: Done's key equivalent cleared before the sheet is
// attached (AppKit then drops the default button) or the default button taken away leaves nothing to give back, a
// user's key window has no Return for Done either, and the probe presses nothing. Escape is Skip, parked or not. Once
// the window becomes key (-becomeKeyWindow, which AppKit sends the sheet of an active app), Done has Return again with
// no probe step, and Return or keypad Enter as the window receives them ends it as Done: a user's key.
void testAttachedReturn() {
    constexpr CGFloat kOffScreen = -30000;
    struct Row {
        const char *what;
        void (^before)(SimPlaylistWelcomeSheet *);  // before the sheet is attached, or nil
        void (^press)(SimPlaylistWelcomeSheet *);
        size_t ends;
        WelcomeOutcome outcome;
    };
    const Row kRows[] = {
        {"the probe's Return: the key step, then the key event ends it", nil,
         ^(SimPlaylistWelcomeSheet *s) {
             CHECK_TEXT(text([s probePressReturn]),
                        "key_window=0 unparked=1 event=1 default_before=done default_after=done key_before=return "
                        "key_after=return enabled=1 pressed=0 ended=1",
                        "the note: Return given back, and the event ended it");
         },
         1, WelcomeOutcome::Done},
        {"the probe's Return, Done's key equivalent cleared before: nothing given back, nothing pressed",
         ^(SimPlaylistWelcomeSheet *s) { s.doneButton.keyEquivalent = @""; },
         ^(SimPlaylistWelcomeSheet *s) {
             CHECK_TEXT(text([s probePressReturn]),
                        "key_window=0 unparked=0 event=0 default_before=none default_after=none key_before=none "
                        "key_after=none enabled=1 pressed=0 ended=0",
                        "the note");
         },
         0, WelcomeOutcome::Done},
        {"the probe's Return, the default button taken away: nothing given back, nothing pressed", nil,
         ^(SimPlaylistWelcomeSheet *s) {
             s.window.defaultButtonCell = nil;
             CHECK_TEXT(text([s probePressReturn]),
                        "key_window=0 unparked=0 event=0 default_before=none default_after=none key_before=none "
                        "key_after=none enabled=1 pressed=0 ended=0",
                        "the note");
         },
         0, WelcomeOutcome::Done},
        {"Escape: Skip, with Done's Return parked", nil, ^(SimPlaylistWelcomeSheet *s) { [s probePressEscape]; }, 1,
         WelcomeOutcome::Skip},
        {"the window key: Return", nil,
         ^(SimPlaylistWelcomeSheet *s) {
             [s.window becomeKeyWindow];
             CHECK(text(s.doneButton.keyEquivalent) == "\r", "key: Done has Return back");
             CHECK(s.window.defaultButtonCell == s.doneButton.cell, "key: Done the default button");
             [s.window sendEvent:returnKey(s.window)];
         },
         1, WelcomeOutcome::Done},
        {"the window key: keypad Enter", nil,
         ^(SimPlaylistWelcomeSheet *s) {
             [s.window becomeKeyWindow];
             [s.window sendEvent:keyDown(s.window, @"\x03", NSEventModifierFlagNumericPad, 76)];
         },
         1, WelcomeOutcome::Done},
    };
    for (const Row &row : kRows) {
        g_context = std::string("attached: ") + row.what;
        NSWindow *parent = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 400)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:YES];
        parent.releasedWhenClosed = NO;
        std::vector<Ending> endings;
        std::vector<Ending> *endingsPtr = &endings;
        SimPlaylistWelcomeSheet *sheet = [[SimPlaylistWelcomeSheet alloc] initWithValues:{kDisplayStyleList, 1, 1}];
        endKeysQuietly(sheet.window);
        [sheet.window setFrameOrigin:NSMakePoint(kOffScreen, kOffScreen)];
        if (row.before) row.before(sheet);
        [sheet beginOnWindow:parent
                  completion:^(WelcomeOutcome outcome, WelcomeValues ended, SimPlaylistWelcomeVia via) {
                      endingsPtr->push_back({outcome, ended, via});
                  }];
        CHECK(sheet.window.sheetParent == parent, "attached to its window");
        CHECK(sheet.window.visible, "ordered in");
        CHECK(NSMaxX(sheet.window.frame) < 0 && NSMaxY(sheet.window.frame) < 0, "off every screen");
        CHECK(!sheet.window.keyWindow, "not key: this process is in the background");
        CHECK(text(sheet.doneButton.keyEquivalent).empty(), "Done's Return parked, or cleared before");
        CHECK((sheet.window.defaultButtonCell == sheet.doneButton.cell) == !row.before,
              "Done still the default button, or none once cleared before");
        CHECK([sheet probeChooseStyle:kDisplayStyleRows size:2], "a choice the controls offer");
        row.press(sheet);
        CHECK_EQ(endings.size(), row.ends, "the ends");
        if (row.ends == 1 && endings.size() == 1) {
            CHECK(endings[0].outcome == row.outcome, "the outcome");
            CHECK_EQ((long)endings[0].via, (long)SimPlaylistWelcomeViaKey, "by a key");
            CHECK(endings[0].values == (WelcomeValues{kDisplayStyleRows, 2, 1}), "with what the controls hold");
        }
        CHECK(sheet.ended == (row.ends == 1), "ended as the row says");
        CHECK((sheet.window.sheetParent == nil) == (row.ends == 1), "off its window once it ended, on it until then");
        if (!sheet.ended) [sheet endClosedVia:SimPlaylistWelcomeViaQuit];
        CHECK(sheet.window.sheetParent == nil, "off its window at the end");
    }
}

void testGridSwapsSize() {
    g_context = "Grid swaps the size pop-up";
    std::vector<Ending> endings;
    SimPlaylistWelcomeSheet *sheet = begunSheet({kDisplayStyleList, 2, 0}, &endings);
    CHECK(text(sheet.sizeLabel.stringValue) == "Row size:", "Row size in List");
    CHECK(itemTitles(sheet.sizePopup) == (std::vector<std::string>{"Compact", "Normal", "Large"}), "Preferences' row titles");
    CHECK_EQ((long)sheet.sizePopup.indexOfSelectedItem, 2, "Large");

    [sheet.stylePopup selectItemAtIndex:styleItemOf(kDisplayStyleGrid)];
    [sheet.stylePopup sendAction:sheet.stylePopup.action to:sheet.stylePopup.target];
    CHECK(text(sheet.sizeLabel.stringValue) == "Tile size:", "Tile size in Grid");
    CHECK(itemTitles(sheet.sizePopup) ==
              (std::vector<std::string>{prefsItemTitle(DisplayStylePrefsControl::GridTileSize, 0),
                                        prefsItemTitle(DisplayStylePrefsControl::GridTileSize, 1),
                                        prefsItemTitle(DisplayStylePrefsControl::GridTileSize, 2)}),
          "Preferences' Grid titles");
    CHECK_EQ((long)sheet.sizePopup.indexOfSelectedItem, 0, "the tile size stored, Small");

    [sheet.sizePopup selectItemAtIndex:1];
    [sheet.sizePopup sendAction:sheet.sizePopup.action to:sheet.sizePopup.target];
    CHECK(sheet.values == (WelcomeValues{kDisplayStyleGrid, 2, 1}), "a tile size moves the tile size only");

    [sheet.stylePopup selectItemAtIndex:styleItemOf(kDisplayStyleRows)];
    [sheet.stylePopup sendAction:sheet.stylePopup.action to:sheet.stylePopup.target];
    CHECK(text(sheet.sizeLabel.stringValue) == "Row size:", "Row size again in Rows");
    CHECK_EQ((long)sheet.sizePopup.indexOfSelectedItem, 2, "the row size as it was");
    [sheet.sizePopup selectItemAtIndex:0];
    [sheet.sizePopup sendAction:sheet.sizePopup.action to:sheet.sizePopup.target];
    CHECK(sheet.values == (WelcomeValues{kDisplayStyleRows, 0, 1}), "a row size moves the row size only");
    CHECK(endings.empty(), "no choice ends it");
}

// The change handler (D310): after each action of a pop-up, with what the controls hold then, in order; none for the
// preselection, none once it has ended (and the block let go), the probe's choice two, the style's then the size's.
void testChangeHandler() {
    g_context = "the change handler";
    std::vector<Ending> endings;
    std::vector<WelcomeValues> changes;
    SimPlaylistWelcomeSheet *sheet = [[SimPlaylistWelcomeSheet alloc] initWithValues:{kDisplayStyleList, 1, 1}];
    endKeysQuietly(sheet.window);
    __weak SimPlaylistWelcomeSheet *weakSheet = sheet;
    std::vector<WelcomeValues> *calls = &changes;
    sheet.changeHandler = ^(WelcomeValues values) {
        calls->push_back(values);
        CHECK(weakSheet.values == values, "the values the controls hold, at the call");
    };
    std::vector<Ending> *ends = &endings;
    [sheet beginOnWindow:nil
              completion:^(WelcomeOutcome outcome, WelcomeValues ended, SimPlaylistWelcomeVia via) {
                  ends->push_back({outcome, ended, via});
              }];
    CHECK(changes.empty(), "nothing for the preselection or the begin");

    [sheet.stylePopup selectItemAtIndex:styleItemOf(kDisplayStyleRows)];
    [sheet.stylePopup sendAction:sheet.stylePopup.action to:sheet.stylePopup.target];
    CHECK_EQ((long)changes.size(), 1, "the style: one call");
    CHECK(!changes.empty() && changes.back() == (WelcomeValues{kDisplayStyleRows, 1, 1}), "Rows");
    [sheet.sizePopup selectItemAtIndex:2];
    [sheet.sizePopup sendAction:sheet.sizePopup.action to:sheet.sizePopup.target];
    CHECK_EQ((long)changes.size(), 2, "the size: one more");
    CHECK(changes.size() == 2 && changes.back() == (WelcomeValues{kDisplayStyleRows, 2, 1}), "Large rows");
    [sheet.stylePopup selectItemAtIndex:styleItemOf(kDisplayStyleGrid)];
    [sheet.stylePopup sendAction:sheet.stylePopup.action to:sheet.stylePopup.target];
    CHECK(changes.size() == 3 && changes.back() == (WelcomeValues{kDisplayStyleGrid, 2, 1}),
          "Grid, the row size kept under it");
    [sheet.sizePopup selectItemAtIndex:0];
    [sheet.sizePopup sendAction:sheet.sizePopup.action to:sheet.sizePopup.target];
    CHECK(changes.size() == 4 && changes.back() == (WelcomeValues{kDisplayStyleGrid, 2, 0}), "a tile size");
    CHECK(sheet.changeHandler != nil, "kept until the end");

    CHECK([sheet probeChooseStyle:kDisplayStyleList size:1], "the probe's choice");
    CHECK_EQ((long)changes.size(), 6, "two calls: the style's, then the size's");
    CHECK(changes.size() == 6 && changes[4] == (WelcomeValues{kDisplayStyleList, 2, 0}) &&
              changes[5] == (WelcomeValues{kDisplayStyleList, 1, 0}),
          "List with the row size as it was, then Normal");
    CHECK(![sheet probeChooseStyle:7 size:1], "a style it doesn't offer");
    CHECK_EQ((long)changes.size(), 6, "nothing changed, nothing called");

    [sheet skip:nil];
    CHECK_EQ((long)endings.size(), 1, "Skip ends it");
    CHECK(sheet.changeHandler == nil, "the block let go at the end");
    [sheet.stylePopup selectItemAtIndex:styleItemOf(kDisplayStyleRows)];
    [sheet.stylePopup sendAction:sheet.stylePopup.action to:sheet.stylePopup.target];
    CHECK_EQ((long)changes.size(), 6, "nothing after the end");

    g_context = "the change handler: none set";
    std::vector<Ending> none;
    SimPlaylistWelcomeSheet *plain = begunSheet({kDisplayStyleList, 1, 1}, &none);
    [plain.stylePopup selectItemAtIndex:styleItemOf(kDisplayStyleRows)];
    [plain.stylePopup sendAction:plain.stylePopup.action to:plain.stylePopup.target];
    CHECK(plain.values == (WelcomeValues{kDisplayStyleRows, 1, 1}), "the controls work without one");
}

// What a plan writes, in order, as "key=value" items joined by commas, under the config keys' names.
std::string writesText(const WelcomeWritePlan &plan) {
    std::string out;
    for (const WelcomeWrite &write : plan.writes) {
        const char *name = "-";
        switch (write.key) {
            case WelcomeKey::DisplayStyle:
                name = "display_style";
                break;
            case WelcomeKey::DisplaySize:
                name = "display_size";
                break;
            case WelcomeKey::GridTileSize:
                name = "grid_tile_size";
                break;
            case WelcomeKey::WelcomeSeen:
                name = "welcome_seen";
                break;
        }
        out += (out.empty() ? "" : ",") + std::string(name) + "=" + std::to_string(write.value);
    }
    return out;
}

// The stored values once a plan's writes are made: what the next opening reads.
WelcomeStored afterWrites(WelcomeStored stored, const WelcomeWritePlan &plan) {
    for (const WelcomeWrite &write : plan.writes) {
        switch (write.key) {
            case WelcomeKey::DisplayStyle:
                stored.displayStyle = write.value;
                break;
            case WelcomeKey::DisplaySize:
                stored.displaySize = write.value;
                break;
            case WelcomeKey::GridTileSize:
                stored.gridTileSize = write.value;
                break;
            case WelcomeKey::WelcomeSeen:
                break;
        }
    }
    return stored;
}

// The sheet as Preferences opens it (WelcomeCoordinator.mm's showWelcomeFromPreferences): preselected from the values read
// then, its answer recorded into endings.
SimPlaylistWelcomeSheet *preferencesSheet(const WelcomeStored &current, std::vector<Ending> *endings) {
    return begunSheet(welcomePreselection(current), endings);
}

void testPreferencesEntry() {
    const struct {
        WelcomeStored current;  // the values as they are when the button is pressed
        int64_t welcomeSeen;
        WelcomeValues shown;
        void (^answer)(SimPlaylistWelcomeSheet *);
        WelcomeOutcome outcome;
        const char *writes;
        const char *what;
    } kRows[] = {
        {{kDisplayStyleRows, 2, 0}, 1, {kDisplayStyleRows, 2, 0},
         ^(SimPlaylistWelcomeSheet *s) { [s probePressReturn]; }, WelcomeOutcome::Done, "",
         "Rows, Large rows: shown as they are, and Return writes nothing"},
        {{kDisplayStyleGrid, 0, 2}, 1, {kDisplayStyleGrid, 0, 2},
         ^(SimPlaylistWelcomeSheet *s) { [s probePressEscape]; }, WelcomeOutcome::Skip, "",
         "Grid with large tiles: the tile size shows, and Escape writes nothing"},
        {{9, 5, -1}, 1, {kDisplayStyleList, 1, 0},
         ^(SimPlaylistWelcomeSheet *s) { [s probePressReturn]; }, WelcomeOutcome::Done, "",
         "values no control holds: shown as the panels read them, and left stored as they are"},
        {{kDisplayStyleList, 1, 1}, 1, {kDisplayStyleList, 1, 1},
         ^(SimPlaylistWelcomeSheet *s) { [s.doneButton performClick:nil]; }, WelcomeOutcome::Done, "",
         "a click on Done with nothing moved: nothing"},
        {{kDisplayStyleGrid, 1, 1}, 1, {kDisplayStyleGrid, 1, 1},
         ^(SimPlaylistWelcomeSheet *s) {
             [s probeChooseStyle:kDisplayStyleGrid size:2];
             [s probePressReturn];
         },
         WelcomeOutcome::Done, "grid_tile_size=2", "Grid, Large tiles chosen: only the tile size"},
        {{kDisplayStyleRows, 0, 1}, 1, {kDisplayStyleRows, 0, 1},
         ^(SimPlaylistWelcomeSheet *s) {
             [s probeChooseStyle:kDisplayStyleList size:0];
             [s probePressReturn];
         },
         WelcomeOutcome::Done, "display_style=0", "Rows to List with the row size kept: only the style"},
        {{kDisplayStyleList, 1, 1}, 1, {kDisplayStyleList, 1, 1},
         ^(SimPlaylistWelcomeSheet *s) {
             [s probeChooseStyle:kDisplayStyleRows size:2];
             [s endClosedVia:SimPlaylistWelcomeViaWindow];
         },
         WelcomeOutcome::Closed, "", "Preferences closed with the sheet up: nothing, whatever was chosen"},
        {{kDisplayStyleList, 1, 1}, 0, {kDisplayStyleList, 1, 1},
         ^(SimPlaylistWelcomeSheet *s) { [s.skipButton performClick:nil]; }, WelcomeOutcome::Skip, "welcome_seen=1",
         "before the automatic sheet was answered, Skip: welcome_seen only"},
        {{kDisplayStyleList, 1, 1}, 0, {kDisplayStyleList, 1, 1},
         ^(SimPlaylistWelcomeSheet *s) {
             [s probeChooseStyle:kDisplayStyleRows size:2];
             [s probePressReturn];
         },
         WelcomeOutcome::Done, "display_style=1,display_size=2,welcome_seen=1",
         "before the automatic sheet was answered, every choice: in order, welcome_seen last"},
    };
    for (const auto &row : kRows) {
        g_context = std::string("the Preferences entry: ") + row.what;
        std::vector<Ending> endings;
        SimPlaylistWelcomeSheet *sheet = preferencesSheet(row.current, &endings);
        CHECK_SHOWS(sheet, row.shown);
        row.answer(sheet);
        CHECK_EQ(endings.size(), 1, "one end");
        if (endings.size() != 1) continue;
        CHECK(endings[0].outcome == row.outcome, "the outcome");
        const WelcomeWritePlan plan = welcomeWrites(endings[0].outcome, endings[0].values, row.current, row.welcomeSeen);
        CHECK(writesText(plan) == row.writes, "what it writes against the values as they were");
    }

    g_context = "the Preferences entry: a second opening preselects what the first one wrote";
    WelcomeStored current{kDisplayStyleList, 1, 1};
    std::vector<Ending> endings;
    SimPlaylistWelcomeSheet *first = preferencesSheet(current, &endings);
    [first probeChooseStyle:kDisplayStyleRows size:0];
    [first probePressReturn];
    CHECK_EQ(endings.size(), 1, "the first one ends");
    if (endings.size() == 1) {
        const WelcomeWritePlan plan = welcomeWrites(endings[0].outcome, endings[0].values, current, 1);
        CHECK(writesText(plan) == "display_style=1,display_size=0", "the first one's writes");
        current = afterWrites(current, plan);
    }
    endings.clear();
    SimPlaylistWelcomeSheet *second = preferencesSheet(current, &endings);
    CHECK_SHOWS(second, (WelcomeValues{kDisplayStyleRows, 0, 1}));
    [second probePressReturn];
    CHECK(endings.size() == 1 && writesText(welcomeWrites(endings[0].outcome, endings[0].values, current, 1)).empty(),
          "and Return there writes nothing");

    g_context = "the Preferences entry: a value changed elsewhere since shows at the next opening";
    current.displayStyle = kDisplayStyleGrid;  // a panel's Display Style menu, between the two
    current.gridTileSize = 0;
    endings.clear();
    SimPlaylistWelcomeSheet *third = preferencesSheet(current, &endings);
    CHECK_SHOWS(third, (WelcomeValues{kDisplayStyleGrid, 0, 0}));
    CHECK(text(third.sizeLabel.stringValue) == "Tile size:", "with the tile size's pop-up");
}

// Every view under view, depth first.
void allViews(NSView *view, NSMutableArray<NSView *> *into) {
    for (NSView *sub in view.subviews) {
        [into addObject:sub];
        allViews(sub, into);
    }
}

void testLookOnly() {
    for (long style : {(long)kDisplayStyleList, (long)kDisplayStyleGrid}) {
        g_context = style == kDisplayStyleGrid ? "the look only (P9-2), in Grid" : "the look only (P9-2), in List";
        std::vector<Ending> endings;
        SimPlaylistWelcomeSheet *sheet = begunSheet({style, 1, 1}, &endings);
        NSMutableArray<NSView *> *views = [NSMutableArray array];
        allViews(sheet.window.contentView, views);
        long buttons = 0, popups = 0;
        for (NSView *view in views) {
            if ([view isKindOfClass:[NSPopUpButton class]]) {
                popups++;
                continue;
            }
            if ([view isKindOfClass:[NSButton class]]) {
                buttons++;
                CHECK(view == sheet.skipButton || view == sheet.doneButton, "no radio, no other button: Skip and Done only");
            }
            if ([view isKindOfClass:[NSTextField class]]) {
                NSString *words = ((NSTextField *)view).stringValue.lowercaseString;
                CHECK(![words containsString:@"browsing"] && ![words containsString:@"double-click"] &&
                          ![words containsString:@"classic"],
                      "no text names Browsing, Classic or double-click (D250)");
            }
        }
        CHECK_EQ(buttons, 2, "two buttons");
        CHECK_EQ(popups, 2, "two pop-ups: the style and the size");
        CHECK(sheet.window.initialFirstResponder == sheet.stylePopup, "the first responder starts on the Style pop-up");
        CHECK(endings.empty(), "nothing ended");
    }
}

void testNothingEmpty() {
    for (long style : {(long)kDisplayStyleList, (long)kDisplayStyleGrid}) {
        g_context = style == kDisplayStyleGrid ? "nothing empty, in Grid" : "nothing empty, in List";
        SimPlaylistWelcomeSheet *sheet = [[SimPlaylistWelcomeSheet alloc] initWithValues:{style, 1, 1}];
        endKeysQuietly(sheet.window);
        NSView *content = sheet.window.contentView;
        CHECK(content != nil, "a content view");
        CHECK_EQ((long)content.bounds.size.width, 480, "480 pt wide");
        CHECK_EQ((long)sheet.window.contentLayoutRect.size.height, (long)content.bounds.size.height,
                 "the window as tall as its content");

        NSArray<NSTextField *> *labels = @[
            sheet.titleLabel, sheet.introLabel, sheet.lookHeading, sheet.styleLabel, sheet.sizeLabel, sheet.footerLabel
        ];
        for (NSTextField *label in labels) {
            CHECK(label.stringValue.length > 0, "a label with words");
            const CGFloat needed = [label.cell cellSizeForBounds:NSMakeRect(0, 0, label.frame.size.width, CGFLOAT_MAX)]
                                       .height;
            CHECK(needed <= label.frame.size.height + 0.5, "a label as tall as its text: nothing cut short");
        }
        CHECK(text(sheet.titleLabel.stringValue) == kWelcomeTitle, "the title");
        CHECK(text(sheet.introLabel.stringValue) == kWelcomeIntro, "the intro");
        CHECK(text(sheet.lookHeading.stringValue) == kWelcomeLookHeading, "the heading");
        CHECK(text(sheet.styleLabel.stringValue) == kWelcomeStyleLabel, "Style:");
        CHECK(text(sheet.footerLabel.stringValue) == kWelcomeFooter, "the footer");
        CHECK(text(sheet.skipButton.title) == kWelcomeSkipTitle, "Skip");
        CHECK(text(sheet.doneButton.title) == kWelcomeDoneTitle, "Done");
        CHECK(text(sheet.doneButton.keyEquivalent) == "\r", "Return is Done's key");
        CHECK(text(sheet.skipButton.keyEquivalent) == "\e", "Escape is Skip's key");
        CHECK(sheet.window.defaultButtonCell == sheet.doneButton.cell, "Done is the default button");
        CHECK(!sheet.window.preventsApplicationTerminationWhenModal,
              "the sheet lets the app quit: AppKit refuses terminate: while a window that prevents it is modal");
        CHECK(sheet.window.defaultButtonCell == sheet.doneButton.cell, "Done is the default button");

        std::vector<std::string> styleTitles;
        for (std::size_t item = 0; item < kDisplayStylePrefsStyleCount; item++) {
            styleTitles.push_back(prefsItemTitle(DisplayStylePrefsControl::Style, (long)item));
        }
        CHECK(itemTitles(sheet.stylePopup) == styleTitles, "the style items, Preferences' titles");
        for (NSPopUpButton *popup in @[ sheet.stylePopup, sheet.sizePopup ]) {
            CHECK_EQ(popup.numberOfItems, 3, "three items");
            for (NSMenuItem *item in popup.itemArray) CHECK(item.title.length > 0, "an item with words");
        }

        NSArray<NSView *> *controls = [(NSArray<NSView *> *)labels arrayByAddingObjectsFromArray:@[
            sheet.stylePopup, sheet.sizePopup, sheet.skipButton, sheet.doneButton
        ]];
        for (NSView *control in controls) {
            CHECK(control.superview == content, "on the content view");
            CHECK(!NSIsEmptyRect(control.frame), "a control with a size");
            CHECK(NSContainsRect(content.bounds, control.frame), "inside the content");
        }
        for (NSUInteger i = 0; i < controls.count; i++) {
            for (NSUInteger j = i + 1; j < controls.count; j++) {
                CHECK(!NSIntersectsRect(controls[i].frame, controls[j].frame), "no two controls overlap");
            }
        }
        CHECK(NSMaxY(sheet.doneButton.frame) < NSMaxY(content.bounds), "the buttons at the bottom, inside");
        CHECK(NSMaxX(sheet.skipButton.frame) < NSMinX(sheet.doneButton.frame), "Skip left of Done");

        NSString *path = [NSTemporaryDirectory()
            stringByAppendingPathComponent:[NSString stringWithFormat:@"spl-welcome-%d-%ld.png", getpid(), style]];
        CHECK([sheet probeRenderPNG:path], "renders to a PNG");
        NSData *png = [NSData dataWithContentsOfFile:path];
        NSBitmapImageRep *rep = png ? [NSBitmapImageRep imageRepWithData:png] : nil;
        CHECK(rep != nil && rep.pixelsWide >= 480 && rep.pixelsHigh >= (NSInteger)content.bounds.size.height,
              "a PNG as large as the content");
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    }
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testPreselection();
        testReturnGivesDone();
        testEscapeGivesSkip();
        testClosed();
        testProbeReturnNote();
        testAttachedReturn();
        testGridSwapsSize();
        testChangeHandler();
        testLookOnly();
        testPreferencesEntry();
        testNothingEmpty();
    }
    TEST_MAIN_END();
}
