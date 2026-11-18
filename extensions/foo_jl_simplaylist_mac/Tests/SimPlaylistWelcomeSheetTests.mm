//
//  SimPlaylistWelcomeSheetTests.mm
//  foo_simplaylist_mac
//
//  The welcome sheet (UI/SimPlaylistWelcomeSheet.h, p8-design Z5), built offscreen and never attached: no parent window, so
//  nothing is shown and only NSApplication is needed. Preselection in the controls for several snapshots, values a
//  control can't hold shown as the policy reads them; Return gives Done with the chosen values, through the window's
//  -sendEvent: and through the probe's -probePressReturn, once only; Escape, Command-period and cancelOperation: give Skip;
//  a click on either button says so (via button), a key says via key; Closed hands back what the controls held, and nothing
//  answers after an end; choosing Grid swaps the size pop-up's label, titles and value, and a size chosen there moves the
//  tile size only; nothing is empty: every text, title and item has words, every control lies inside the content, no
//  wrapped label is cut short, no two controls overlap, Return and Escape are the buttons' keys, Done is the default button, the sheet doesn't stop
//  the app quitting (preventsApplicationTerminationWhenModal), and the sheet renders
//  to a PNG. The Preferences entry (Z7, p8-design 4.6 and L8): the sheet preselected from the values as they are now, as
//  the coordinator reads them, shows them, and its answer, written against those values with the sheet answered already,
//  writes only what was moved (nothing for Skip, Closed or Return unchanged, a stored value no control holds left as it
//  is), welcome_seen too while it isn't answered, and a second opening preselects what the first one wrote. Compiled with
//  the probe's methods (TEST_CFLAGS), which add methods and change nothing else. Not here: the sheet on a real window, the
//  Preferences button and the page's reload, the arrow keys between the radio buttons, VoiceOver (hands-on). Run by
//  Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistWelcomeSheet.mm
// TEST_CFLAGS: -DSIMPLAYLIST_PROBE=1
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistWelcomeSheet.h"
#include "../src/Core/DisplayStyleOptions.h"
#import "TestHarness.h"

#include <string>
#include <vector>

using namespace simplaylist;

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

// The controls show these values: the radio pair, the style item, the size pop-up's label, titles and item.
#define CHECK_SHOWS(sheet, expected)                                                                             \
    do {                                                                                                         \
        const WelcomeValues chk_v = (expected);                                                                  \
        CHECK_EQ((long)(sheet).browsingRadio.state, chk_v.browsing ? NSControlStateValueOn : NSControlStateValueOff, \
                 "Browsing's radio");                                                                            \
        CHECK_EQ((long)(sheet).classicRadio.state, chk_v.browsing ? NSControlStateValueOff : NSControlStateValueOn, \
                 "Classic's radio, the other one");                                                              \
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
        {{false, kDisplayStyleList, 1, 1}, {false, kDisplayStyleList, 1, 1}, "Classic, List, Normal: an updated install"},
        {{true, kDisplayStyleRows, 2, 0}, {true, kDisplayStyleRows, 2, 0}, "Browsing, Rows, Large"},
        {{false, kDisplayStyleList, 0, 2}, {false, kDisplayStyleList, 0, 2}, "Compact rows"},
        {{false, kDisplayStyleGrid, 0, 0}, {false, kDisplayStyleGrid, 0, 0}, "Grid with small tiles: the tile size shows"},
        {{true, kDisplayStyleGrid, 2, 2}, {true, kDisplayStyleGrid, 2, 2}, "Grid with large tiles"},
        {{false, 7, 9, -3}, {false, kDisplayStyleList, 1, 0}, "values no control holds: List, Normal, the tile size clamped"},
        {{false, kDisplayStyleGrid, 1, 5}, {false, kDisplayStyleGrid, 1, 2}, "a tile size past Large: Large"},
    };
    for (const auto &row : kRows) {
        g_context = std::string("preselection: ") + row.what;
        SimPlaylistWelcomeSheet *sheet = [[SimPlaylistWelcomeSheet alloc] initWithValues:row.given];
        CHECK_SHOWS(sheet, row.shown);
        CHECK(!sheet.ended, "not ended");
    }
}

void testReturnGivesDone() {
    g_context = "Return: Done with the chosen values";
    std::vector<Ending> endings;
    SimPlaylistWelcomeSheet *sheet = begunSheet({false, kDisplayStyleList, 1, 1}, &endings);
    CHECK([sheet probeChooseBrowsing:YES style:kDisplayStyleRows size:2], "a choice the controls offer");
    CHECK_SHOWS(sheet, (WelcomeValues{true, kDisplayStyleRows, 2, 1}));
    CHECK(endings.empty(), "a choice ends nothing");
    [sheet.window sendEvent:returnKey(sheet.window)];
    CHECK_EQ(endings.size(), 1, "one end");
    if (endings.size() == 1) {
        CHECK(endings[0].outcome == WelcomeOutcome::Done, "Done");
        CHECK(endings[0].values == (WelcomeValues{true, kDisplayStyleRows, 2, 1}), "with what the controls hold");
        CHECK_EQ((long)endings[0].via, (long)SimPlaylistWelcomeViaKey, "by a key");
    }
    CHECK(sheet.ended, "ended");
    [sheet.window sendEvent:returnKey(sheet.window)];
    [sheet.window sendEvent:escapeKey(sheet.window)];
    [sheet endClosedVia:SimPlaylistWelcomeViaQuit];
    CHECK_EQ(endings.size(), 1, "nothing more after the end");

    g_context = "Return through the probe's key";
    endings.clear();
    sheet = begunSheet({false, kDisplayStyleList, 1, 1}, &endings);
    CHECK([sheet probeChooseBrowsing:NO style:kDisplayStyleGrid size:0], "Grid with small tiles");
    [sheet probePressReturn];
    CHECK_EQ(endings.size(), 1, "one end");
    if (endings.size() == 1) {
        CHECK(endings[0].outcome == WelcomeOutcome::Done, "Done");
        CHECK(endings[0].values == (WelcomeValues{false, kDisplayStyleGrid, 1, 0}), "the tile size moved, the row size not");
        CHECK_EQ((long)endings[0].via, (long)SimPlaylistWelcomeViaKey, "by a key");
    }

    g_context = "Return with nothing changed";
    endings.clear();
    sheet = begunSheet({true, kDisplayStyleRows, 0, 2}, &endings);
    [sheet probePressReturn];
    CHECK(endings.size() == 1 && endings[0].outcome == WelcomeOutcome::Done &&
              endings[0].values == (WelcomeValues{true, kDisplayStyleRows, 0, 2}),
          "Done with the preselection");

    g_context = "the probe's choice refuses what the controls don't offer";
    endings.clear();
    sheet = begunSheet({false, kDisplayStyleList, 1, 1}, &endings);
    CHECK(![sheet probeChooseBrowsing:YES style:7 size:1], "a style no item offers");
    CHECK(![sheet probeChooseBrowsing:YES style:kDisplayStyleRows size:3], "a size past Large");
    CHECK(![sheet probeChooseBrowsing:YES style:kDisplayStyleRows size:-1], "a negative size");
    CHECK_SHOWS(sheet, (WelcomeValues{false, kDisplayStyleList, 1, 1}));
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
        SimPlaylistWelcomeSheet *sheet = begunSheet({false, kDisplayStyleList, 1, 1}, &endings);
        [sheet probeChooseBrowsing:YES style:kDisplayStyleGrid size:2];
        row.press(sheet);
        CHECK_EQ(endings.size(), 1, "one end");
        if (endings.size() != 1) continue;
        CHECK(endings[0].outcome == row.outcome, "the outcome");
        CHECK_EQ((long)endings[0].via, (long)row.via, "the way");
        CHECK(endings[0].values == (WelcomeValues{true, kDisplayStyleGrid, 1, 2}), "what the controls held");
    }

    g_context = "a Command key that isn't Command-period";
    std::vector<Ending> endings;
    SimPlaylistWelcomeSheet *sheet = begunSheet({false, kDisplayStyleList, 1, 1}, &endings);
    [sheet.window performKeyEquivalent:keyDown(sheet.window, @"w", NSEventModifierFlagCommand, 13)];
    [sheet.window performKeyEquivalent:keyDown(sheet.window, @".", NSEventModifierFlagCommand | NSEventModifierFlagShift,
                                               47)];
    CHECK(endings.empty(), "answers nothing");
}

void testClosed() {
    for (SimPlaylistWelcomeVia via : {SimPlaylistWelcomeViaQuit, SimPlaylistWelcomeViaWindow}) {
        g_context = via == SimPlaylistWelcomeViaQuit ? "Closed for the quit" : "Closed for the window";
        std::vector<Ending> endings;
        SimPlaylistWelcomeSheet *sheet = begunSheet({false, kDisplayStyleList, 1, 1}, &endings);
        [sheet probeChooseBrowsing:YES style:kDisplayStyleRows size:0];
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
    SimPlaylistWelcomeSheet *sheet = begunSheet({false, kDisplayStyleList, 1, 1}, &first);
    [sheet beginOnWindow:nil
              completion:^(WelcomeOutcome outcome, WelcomeValues values, SimPlaylistWelcomeVia via) {
                  secondPtr->push_back({outcome, values, via});
              }];
    [sheet probePressEscape];
    CHECK_EQ(first.size(), 1, "the first completion runs");
    CHECK_EQ(second.size(), 0, "a second begin is ignored");

    g_context = "an answer before any begin";
    SimPlaylistWelcomeSheet *unbegun = [[SimPlaylistWelcomeSheet alloc] initWithValues:{false, kDisplayStyleList, 1, 1}];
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

void testGridSwapsSize() {
    g_context = "Grid swaps the size pop-up";
    std::vector<Ending> endings;
    SimPlaylistWelcomeSheet *sheet = begunSheet({false, kDisplayStyleList, 2, 0}, &endings);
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
    CHECK(sheet.values == (WelcomeValues{false, kDisplayStyleGrid, 2, 1}), "a tile size moves the tile size only");

    [sheet.stylePopup selectItemAtIndex:styleItemOf(kDisplayStyleRows)];
    [sheet.stylePopup sendAction:sheet.stylePopup.action to:sheet.stylePopup.target];
    CHECK(text(sheet.sizeLabel.stringValue) == "Row size:", "Row size again in Rows");
    CHECK_EQ((long)sheet.sizePopup.indexOfSelectedItem, 2, "the row size as it was");
    [sheet.sizePopup selectItemAtIndex:0];
    [sheet.sizePopup sendAction:sheet.sizePopup.action to:sheet.sizePopup.target];
    CHECK(sheet.values == (WelcomeValues{false, kDisplayStyleRows, 0, 1}), "a row size moves the row size only");

    [sheet.classicRadio performClick:nil];
    CHECK(!sheet.values.browsing, "Classic clicked: Classic");
    [sheet.browsingRadio performClick:nil];
    CHECK(sheet.values.browsing && sheet.classicRadio.state == NSControlStateValueOff, "Browsing clicked: the pair follows");
    CHECK(endings.empty(), "no choice ends it");
}

// What a plan writes, in order, as "key=value" items joined by commas, under the config keys' names.
std::string writesText(const WelcomeWritePlan &plan) {
    std::string out;
    for (const WelcomeWrite &write : plan.writes) {
        const char *name = "-";
        switch (write.key) {
            case WelcomeKey::BrowsingMode:
                name = "jl.browsing.enabled";
                break;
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
            case WelcomeKey::BrowsingMode:
                stored.browsingMode = write.value;
                break;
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
        {{1, kDisplayStyleRows, 2, 0}, 1, {true, kDisplayStyleRows, 2, 0},
         ^(SimPlaylistWelcomeSheet *s) { [s probePressReturn]; }, WelcomeOutcome::Done, "",
         "Browsing on, Rows, Large rows: shown as they are, and Return writes nothing"},
        {{0, kDisplayStyleGrid, 0, 2}, 1, {false, kDisplayStyleGrid, 0, 2},
         ^(SimPlaylistWelcomeSheet *s) { [s probePressEscape]; }, WelcomeOutcome::Skip, "",
         "Grid with large tiles: the tile size shows, and Escape writes nothing"},
        {{7, 9, 5, -1}, 1, {false, kDisplayStyleList, 1, 0},
         ^(SimPlaylistWelcomeSheet *s) { [s probePressReturn]; }, WelcomeOutcome::Done, "",
         "values no control holds: shown as the panels read them, and left stored as they are"},
        {{1, kDisplayStyleList, 1, 1}, 1, {true, kDisplayStyleList, 1, 1},
         ^(SimPlaylistWelcomeSheet *s) {
             [s.classicRadio performClick:nil];
             [s.doneButton performClick:nil];
         },
         WelcomeOutcome::Done, "jl.browsing.enabled=0", "Browsing on, Classic clicked: only the mode, 0"},
        {{0, kDisplayStyleGrid, 1, 1}, 1, {false, kDisplayStyleGrid, 1, 1},
         ^(SimPlaylistWelcomeSheet *s) {
             [s probeChooseBrowsing:NO style:kDisplayStyleGrid size:2];
             [s probePressReturn];
         },
         WelcomeOutcome::Done, "grid_tile_size=2", "Grid, Large tiles chosen: only the tile size"},
        {{0, kDisplayStyleRows, 0, 1}, 1, {false, kDisplayStyleRows, 0, 1},
         ^(SimPlaylistWelcomeSheet *s) {
             [s probeChooseBrowsing:NO style:kDisplayStyleList size:0];
             [s probePressReturn];
         },
         WelcomeOutcome::Done, "display_style=0", "Rows to List with the row size kept: only the style"},
        {{0, kDisplayStyleList, 1, 1}, 1, {false, kDisplayStyleList, 1, 1},
         ^(SimPlaylistWelcomeSheet *s) {
             [s probeChooseBrowsing:YES style:kDisplayStyleRows size:2];
             [s endClosedVia:SimPlaylistWelcomeViaWindow];
         },
         WelcomeOutcome::Closed, "", "Preferences closed with the sheet up: nothing, whatever was chosen"},
        {{0, kDisplayStyleList, 1, 1}, 0, {false, kDisplayStyleList, 1, 1},
         ^(SimPlaylistWelcomeSheet *s) { [s.skipButton performClick:nil]; }, WelcomeOutcome::Skip, "welcome_seen=1",
         "before the automatic sheet was answered, Skip: welcome_seen only"},
        {{0, kDisplayStyleList, 1, 1}, 0, {false, kDisplayStyleList, 1, 1},
         ^(SimPlaylistWelcomeSheet *s) {
             [s probeChooseBrowsing:YES style:kDisplayStyleRows size:2];
             [s probePressReturn];
         },
         WelcomeOutcome::Done, "jl.browsing.enabled=1,display_style=1,display_size=2,welcome_seen=1",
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
    WelcomeStored current{0, kDisplayStyleList, 1, 1};
    std::vector<Ending> endings;
    SimPlaylistWelcomeSheet *first = preferencesSheet(current, &endings);
    [first probeChooseBrowsing:YES style:kDisplayStyleRows size:0];
    [first probePressReturn];
    CHECK_EQ(endings.size(), 1, "the first one ends");
    if (endings.size() == 1) {
        const WelcomeWritePlan plan = welcomeWrites(endings[0].outcome, endings[0].values, current, 1);
        CHECK(writesText(plan) == "jl.browsing.enabled=1,display_style=1,display_size=0", "the first one's writes");
        current = afterWrites(current, plan);
    }
    endings.clear();
    SimPlaylistWelcomeSheet *second = preferencesSheet(current, &endings);
    CHECK_SHOWS(second, (WelcomeValues{true, kDisplayStyleRows, 0, 1}));
    [second probePressReturn];
    CHECK(endings.size() == 1 && writesText(welcomeWrites(endings[0].outcome, endings[0].values, current, 1)).empty(),
          "and Return there writes nothing");

    g_context = "the Preferences entry: a value changed elsewhere since shows at the next opening";
    current.displayStyle = kDisplayStyleGrid;  // a panel's Display Style menu, between the two
    current.gridTileSize = 0;
    endings.clear();
    SimPlaylistWelcomeSheet *third = preferencesSheet(current, &endings);
    CHECK_SHOWS(third, (WelcomeValues{true, kDisplayStyleGrid, 0, 0}));
    CHECK(text(third.sizeLabel.stringValue) == "Tile size:", "with the tile size's pop-up");
}

void testNothingEmpty() {
    for (long style : {(long)kDisplayStyleList, (long)kDisplayStyleGrid}) {
        g_context = style == kDisplayStyleGrid ? "nothing empty, in Grid" : "nothing empty, in List";
        SimPlaylistWelcomeSheet *sheet = [[SimPlaylistWelcomeSheet alloc] initWithValues:{false, style, 1, 1}];
        NSView *content = sheet.window.contentView;
        CHECK(content != nil, "a content view");
        CHECK_EQ((long)content.bounds.size.width, 480, "480 pt wide");
        CHECK_EQ((long)sheet.window.contentLayoutRect.size.height, (long)content.bounds.size.height,
                 "the window as tall as its content");

        NSArray<NSTextField *> *labels = @[
            sheet.titleLabel, sheet.introLabel, sheet.playingHeading, sheet.classicNote, sheet.browsingNote,
            sheet.lookHeading, sheet.styleLabel, sheet.sizeLabel, sheet.footerLabel
        ];
        for (NSTextField *label in labels) {
            CHECK(label.stringValue.length > 0, "a label with words");
            const CGFloat needed = [label.cell cellSizeForBounds:NSMakeRect(0, 0, label.frame.size.width, CGFLOAT_MAX)]
                                       .height;
            CHECK(needed <= label.frame.size.height + 0.5, "a label as tall as its text: nothing cut short");
        }
        CHECK(text(sheet.titleLabel.stringValue) == kWelcomeTitle, "the title");
        CHECK(text(sheet.introLabel.stringValue) == kWelcomeIntro, "the intro");
        CHECK(text(sheet.classicRadio.title) == kWelcomeClassicTitle, "Classic");
        CHECK(text(sheet.browsingRadio.title) == kWelcomeBrowsingTitle, "Browsing");
        CHECK(text(sheet.classicNote.stringValue) == kWelcomeClassicNote, "Classic's note");
        CHECK(text(sheet.browsingNote.stringValue) == kWelcomeBrowsingNote, "Browsing's note");
        CHECK(text(sheet.classicRadio.accessibilityHelp) == kWelcomeClassicNote, "Classic's note as its help");
        CHECK(text(sheet.browsingRadio.accessibilityHelp) == kWelcomeBrowsingNote, "Browsing's note as its help");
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
            sheet.classicRadio, sheet.browsingRadio, sheet.stylePopup, sheet.sizePopup, sheet.skipButton, sheet.doneButton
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
        testGridSwapsSize();
        testPreferencesEntry();
        testNothingEmpty();
    }
    TEST_MAIN_END();
}
