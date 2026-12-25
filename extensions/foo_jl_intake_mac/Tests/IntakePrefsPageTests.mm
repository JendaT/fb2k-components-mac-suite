//
//  IntakePrefsPageTests.mm
//  foo_jl_intake_mac
//
//  The preferences page's document view and scroll view (UI/IntakePrefsPage.h)
//  with eight cards shaped like the real page's (the same helpers, headings
//  with Browse…, fields, path boxes, value rows, colour rows, checkboxes,
//  a pop-up, the income table), laid out offscreen. At the coordinator's pane
//  widths (622.5, 983.5, 1524.5) the page shows 1, 2 and 3 columns, as wide
//  as pageWidth, each card where Core/IntakePrefsLayout.h puts it, card 8
//  302 or 620 wide under the tallest column, the info button fully visible
//  at the page's top-right, the intro wrapping at one column with the cards
//  under it, and no label cut off and no view past its card; through both
//  frame setters, with the 16 pt hysteresis, below 342 pt, and two columns
//  before the host sets the scroll view's frame. A column
//  switch moves the same boxes and views (origins only), resizes card 8 and
//  its table and hints, keeps what is being edited in a window (a field's
//  text and field editor, a path box's text and selection in a card that
//  moves) and the Tab chain. One reflow trigger: a label's
//  text change marks the page needsLayout, and its layout pass grows the
//  card, moves only the cards under it (and card 8), grows the page, and
//  asks for no further pass. The page has no constraints to the clip view
//  or the scroll view. The Test CLI result line, hidden while empty, leaves
//  no gap under the buttons, and showing or hiding it re-measures the card.
//  Card 1's disclosure ("Use another CLI") closed and open at 1, 2 and 3
//  columns: every card where the layout puts it, the cards under card 1
//  moving by what it grows; closing it under a field being edited ends that
//  edit with its text, and Tab skips what is hidden.
//  The key view loop in a window that recalculates its loop by itself (as
//  foobar2000's Preferences window, autorecalculatesKeyViewLoop): after a
//  geometric recalculation (recalculateKeyViewLoop, the first show's) and
//  joinWindowKeyViewLoop, at 1, 2 and 3 columns, Tab and Shift-Tab follow the
//  page's order, leave it after the last view and before the first for the
//  host's views and come back; views added and removed and table reloads
//  (which mark the loop for recalculation) and a column switch leave it
//  alone; leaving the window puts the window's setting back. With no host
//  loop, no window, or a host loop that never comes back, the loop stays
//  closed inside the page; no walk runs forever.
//  The hold (the window's recalculation off while the page is shown) is
//  given back exactly once, whichever paths run: the page hidden through a
//  container around it or itself (a page shown meanwhile is taken into the
//  window's loop), removed from the window, hidden and then removed, taken
//  out of a hidden container (AppKit's unhide on the way out joins nothing);
//  shown again, the order is joined again between the host's views. No path
//  turns on a window whose own setting is off; a join while hidden takes no
//  hold and recalculates nothing, a second join while held recalculates
//  nothing and keeps the links; an unhide outside a window does nothing. One
//  debug line per event in a window (captured with a test log backend),
//  none at the Info level.
//  Setup (UI/IntakePrefsSetup.h): card 2's section in rows 2, 4, 5, 8, 9,
//  11 and 14 of rulesCardState (text, hint, button title and accessibility
//  label, the text's wrap width beside the button, nothing clipped at 302)
//  and hidden in rows 1 and 16 (card 2 as tall as without it); card 1's
//  Requirements in each state (not run, not listed, running, all found,
//  missing, failed); both buttons in the Tab order in a window when shown,
//  skipped when hidden; the settings watch re-reads for the flow's
//  notification object only, at once while shown, once when shown again.
//
// TEST_DEPS: src/UI/IntakePrefsPage.mm src/UI/IntakePrefsCards.mm src/UI/IntakePrefsSetup.mm src/Core/IntakePrefsLayout.mm src/Core/IntakeLog.mm src/Core/IntakeSetupState.mm src/Core/IntakeDoctor.mm src/Core/IntakeCapabilities.mm src/Core/IntakeCommandArgs.mm src/Core/IntakeSemver.mm src/Core/IntakeSettingsParse.mm src/Core/IntakeErrorMap.mm src/Core/IntakeEnvelope.mm src/Core/IntakeSetupSpec.mm src/Core/IntakePath.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>

#import "../src/UI/IntakePrefsPage.h"
#import "../src/UI/IntakePrefsSetup.h"
#include "../src/Core/IntakeLog.h"
#include "TestHarness.h"

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

// The "?" brings the suite popover's button along (PreferencesCommon.h); the popover needs the
// foobar2000 SDK, so this page is laid out without it.
extern "C" __attribute__((visibility("hidden"))) void JLSuiteAddButton(NSView *, NSButton *) {}
extern "C" __attribute__((visibility("hidden"))) NSButton *JLSuiteGuideButton(NSButton *) { return [[NSButton alloc] init]; }

using namespace intake::prefs_layout;

// Three rows for the income table: a reload adds row views to the window.
@interface PageTestRows : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation PageTestRows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return 3;
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [NSTextField labelWithString:@"/synthetic/income"];
}
@end

// Counts ended edits, as the page's controller saves at each.
@interface PageTestDelegate : NSObject <NSTextFieldDelegate>
@property (nonatomic) int ended;
@end

@implementation PageTestDelegate
- (void)controlTextDidEndEditing:(NSNotification *)notification {
    _ended++;
}
@end

// A host window that counts what the hold does to it: the flag turned on and
// off, and the loop recalculated (AppKit's own recalculation at a Tab counts
// too, so a count is read around one call).
@interface KeyLoopWindow : NSWindow
@property (nonatomic) int setsOn;
@property (nonatomic) int setsOff;
@property (nonatomic) int recalculations;
- (void)resetCounts;
@end

@implementation KeyLoopWindow
- (void)setAutorecalculatesKeyViewLoop:(BOOL)flag {
    if (flag) {
        _setsOn++;
    } else {
        _setsOff++;
    }
    [super setAutorecalculatesKeyViewLoop:flag];
}
- (void)recalculateKeyViewLoop {
    _recalculations++;
    [super recalculateKeyViewLoop];
}
- (void)resetCounts {
    _setsOn = 0;
    _setsOff = 0;
    _recalculations = 0;
}
@end

namespace {

const CGFloat kTol = 0.5;
const CGFloat kPanes[] = {622.5, 983.5, 1524.5};
const int kPaneColumns[] = {1, 2, 3};

NSString *const kShareHint = @"Symlinks to the music share, one per line. Spell each link as foobar2000's items do, "
                             @"letter case included. Their rows match the share's releases while the link points at "
                             @"a mounted share.";
NSString *const kLongError = @"intake version failed: the CLI at /synthetic/tools/intake/cli.ts exited with status 2 "
                             @"and printed nothing that parses as JSON; check the bun path and the rules folder, then "
                             @"run Test CLI again. Further detail: E_NO_CLI, stdout was empty, stderr said nothing.";

// The page's controls that the checks use.
struct Page {
    IntakePrefsPageView *page = nil;
    IntakePrefsScrollView *scroll = nil;
    NSButton *bundledCheckbox = nil;
    IntakePrefsDisclosure *ownCli = nil;
    NSTextField *cliField = nil;
    NSTextField *bunField = nil;
    NSTextView *linksText = nil;
    IntakePrefsCardLabel *errorValue = nil;
    IntakePrefsCardLabel *shareHint = nil;
    IntakePrefsCardLabel *incomeNote = nil;
    IntakePrefsCardLabel *actionResult = nil;
    NSButton *testButton = nil;
    IntakePrefsCardLabel *scanHint = nil;
    NSScrollView *incomeScroll = nil;
    NSTableView *incomeTable = nil;
    IntakePrefsRequirementsSection *requirements = nil;
    IntakePrefsRulesSection *rulesSetup = nil;
    NSTextField *rulesField = nil;
    NSArray<NSView *> *keyOrder = nil;
};

NSTextField *field(NSString *placeholder) {
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSZeroRect];
    f.placeholderString = placeholder;
    f.lineBreakMode = NSLineBreakByTruncatingMiddle;
    f.usesSingleLineMode = YES;
    return f;
}

NSButton *button(NSString *title) {
    return [NSButton buttonWithTitle:title target:nil action:nil];
}

NSScrollView *pathBox() {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 274, 78)];
    scroll.borderType = NSBezelBorder;
    scroll.hasVerticalScroller = YES;
    NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, scroll.contentSize.width, 78)];
    text.autoresizingMask = NSViewWidthSizable;
    scroll.documentView = text;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll.heightAnchor constraintEqualToConstant:78].active = YES;
    return scroll;
}

IntakePrefsCard *pathCard(NSString *title, NSString *heading, NSTextField **outField, NSMutableArray *keys) {
    IntakePrefsCard *card = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [card addTitle:title];
    NSTextField *f = field(@"/synthetic/path");
    NSButton *browse = button(@"Browse…");
    [card addHeading:heading trailingView:browse];
    [card addView:f indent:0 fullWidth:YES gap:4];
    [card addHint:@"Not set: nothing runs and no row is tinted."];
    [keys addObjectsFromArray:@[ f, browse ]];
    if (outField) *outField = f;
    return card;
}

// ownCliOpen: card 1's disclosure, open as for a user with a CLI path.
Page buildPage(bool ownCliOpen = true) {
    Page p;
    NSMutableArray<NSView *> *keys = [NSMutableArray array];
    NSMutableArray<IntakePrefsCard *> *cards = [NSMutableArray array];

    // 1. Command-line tool: the bundled CLI, and two path settings behind a
    // disclosure.
    NSTextField *cli = field(@"/synthetic/path");
    NSButton *cliBrowse = button(@"Browse…");
    IntakePrefsCard *tool = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [tool addTitle:@"Command-line tool"];
    p.bundledCheckbox = [tool addCheckbox:@"Use the bundled CLI"
                                     hint:@"Bundled CLI 0.5.0. Not turned on: nothing runs and no row is tinted."
                                   target:nil
                                   action:nil];
    p.requirements = [[IntakePrefsRequirementsSection alloc] initInCard:tool target:nil action:nil];
    p.ownCli = [tool addDisclosure:@"Use another CLI (advanced)" open:ownCliOpen];
    [tool addHeading:@"CLI path" trailingView:cliBrowse];
    [tool addView:cli indent:0 fullWidth:YES gap:4];
    [tool addHint:@"Leave empty to use the CLI that comes with Intake."];
    [tool addRowGap];
    NSTextField *bun = field(@"Automatic");
    NSButton *bunBrowse = button(@"Browse…");
    [tool addHeading:@"bun" trailingView:bunBrowse];
    [tool addView:bun indent:0 fullWidth:YES gap:4];
    [tool addHint:@"Empty: looks in ~/.bun/bin, /opt/homebrew/bin and /usr/local/bin."];
    [tool endDisclosure];
    [keys addObjectsFromArray:@[ p.bundledCheckbox, p.requirements.button, p.ownCli.button, cli, cliBrowse, bun,
                                 bunBrowse ]];
    [cards addObject:tool];
    p.cliField = cli;
    p.bunField = bun;

    // 2. Rules, with the setup section.
    NSTextField *rulesField = nil;
    IntakePrefsCard *rules = pathCard(@"Rules", @"Rules folder", &rulesField, keys);
    p.rulesSetup = [[IntakePrefsRulesSection alloc] initInCard:rules target:nil action:nil];
    p.rulesField = rulesField;
    [keys addObject:p.rulesSetup.button];
    [cards addObject:rules];

    // 3. Status.
    IntakePrefsCard *status = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [status addTitle:@"Status"];
    const CGFloat labelWidth = std::ceil([IntakePrefsCard smallLabel:@"CLI version:"].intrinsicContentSize.width);
    [status addValueRow:@"State:" labelWidth:labelWidth].stringValue = @"Running";
    [status addValueRow:@"CLI version:" labelWidth:labelWidth].stringValue = @"0.3.0";
    [status addValueRow:@"Releases:" labelWidth:labelWidth].stringValue = @"12 releases in 2 roots";
    p.errorValue = [status addValueRow:@"Last error:" labelWidth:labelWidth];
    p.errorValue.stringValue = @"None";
    [status addGap:4];
    NSButton *test = button(@"Test CLI");
    NSButton *reload = button(@"Reload now");
    NSProgressIndicator *spinner = [[NSProgressIndicator alloc] init];
    spinner.style = NSProgressIndicatorStyleSpinning;
    spinner.controlSize = NSControlSizeSmall;
    [status addRowWithLeading:@[ test, reload, spinner ] trailing:@[] alignment:NSLayoutAttributeCenterY];
    p.actionResult = [status addHint:@""];  // the Test CLI result: empty until a run
    p.actionResult.hidesWhenEmpty = YES;
    p.testButton = test;
    [keys addObjectsFromArray:@[ test, reload ]];
    [cards addObject:status];

    // 4. Watched folders.
    IntakePrefsCard *watched = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [watched addTitle:@"Watched folders"];
    NSScrollView *folders = pathBox();
    [watched addView:folders indent:0 fullWidth:YES gap:4];
    [watched addHint:@"One absolute path per line, added to the income folders and the folders of known releases, "
                     @"which are always watched."];
    [keys addObject:folders.documentView];
    [cards addObject:watched];

    // 5. Share links.
    IntakePrefsCard *share = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [share addTitle:@"Share links"];
    NSScrollView *links = pathBox();
    [share addView:links indent:0 fullWidth:YES gap:4];
    p.shareHint = [share addHint:kShareHint];
    p.linksText = links.documentView;
    [keys addObject:links.documentView];
    [cards addObject:share];

    // 6. Row colours.
    IntakePrefsCard *colours = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [colours addTitle:@"Row colours"];
    for (NSString *name in @[ @"New:", @"Needs review:", @"Proposed:", @"Approved / placing:", @"Placed:", @"Rejected:" ]) {
        NSTextField *label = [NSTextField labelWithString:name];
        label.font = [NSFont systemFontOfSize:13];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [label.widthAnchor constraintEqualToConstant:118].active = YES;
        NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSMakeRect(0, 0, 44, 22)];
        well.translatesAutoresizingMaskIntoConstraints = NO;
        [well.widthAnchor constraintEqualToConstant:44].active = YES;
        [well.heightAnchor constraintEqualToConstant:22].active = YES;
        NSButton *off = [NSButton checkboxWithTitle:@"No tint" target:nil action:nil];
        off.font = [NSFont systemFontOfSize:13];
        [colours addRowWithLeading:@[ label, well, off ] trailing:@[] alignment:NSLayoutAttributeCenterY];
        [keys addObjectsFromArray:@[ well, off ]];
    }
    [colours addGap:4];
    NSButton *reset = button(@"Reset colours");
    [colours addRowWithLeading:@[] trailing:@[ reset ] alignment:NSLayoutAttributeCenterY];
    [colours addHint:@"Row backgrounds, with opacity. Icons that take a colour use it at full opacity; on a tint of 60% "
                     @"opacity or more they use the text colour. No tint: normal background, normal icon colour."];
    [keys addObject:reset];
    [cards addObject:colours];

    // 7. Behaviour.
    IntakePrefsCard *behaviour = [[IntakePrefsCard alloc] initWithWidth:kColumnWidth];
    [behaviour addTitle:@"Behaviour"];
    [behaviour addSubsection:@"Confirmations"];
    NSButton *gc = [behaviour addCheckbox:@"Ask before Delete local copy"
                                     hint:@"Lists the local files and offers Swap, then delete. Off: the local copy "
                                          @"is deleted at once."
                                   target:nil
                                   action:nil];
    NSButton *reject = [behaviour addCheckbox:@"Ask before Reject"
                                         hint:@"Lists the albums and asks for an optional reason. Off: Reject runs at "
                                              @"once, without a reason."
                                       target:nil
                                       action:nil];
    [behaviour addHint:@"Execute placement always asks: it lists what it will place."];
    [behaviour addRowGap];
    [behaviour addSubsection:@"Logging"];
    [behaviour addHeading:@"Log level"];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [popup addItemsWithTitles:@[ @"Error", @"Info", @"Debug" ]];
    [behaviour addView:popup indent:0 fullWidth:YES gap:4];
    [behaviour addHint:@"Messages appear in View > Console with an [intake] prefix."];
    [keys addObjectsFromArray:@[ gc, reject, popup ]];
    [cards addObject:behaviour];

    // 8. Income folders, the wide card.
    IntakePrefsCard *income = [[IntakePrefsCard alloc] initWithWidth:wideCardWidth(2)];
    [income addTitle:@"Income folders"];
    NSButton *scan = [income addCheckbox:@"Scan income folders automatically"
                                    hint:@"Runs intake scan on an income folder 60 s after new files stop arriving "
                                         @"there. Folders on this Mac are also scanned once at startup."
                                  target:nil
                                  action:nil];
    p.scanHint = (IntakePrefsCardLabel *)[income.stack.arrangedSubviews objectAtIndex:2];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    for (NSArray *spec in @[ @[ @"name", @90 ], @[ @"state", @92 ], @[ @"path", @260 ] ]) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:spec[0]];
        column.width = [spec[1] doubleValue];
        column.minWidth = 50;
        [table addTableColumn:column];
    }
    NSScrollView *tableScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 274, 112)];
    tableScroll.documentView = table;
    tableScroll.hasVerticalScroller = YES;
    tableScroll.hasHorizontalScroller = YES;
    tableScroll.autohidesScrollers = YES;
    tableScroll.borderType = NSBezelBorder;
    tableScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [tableScroll.heightAnchor constraintEqualToConstant:112].active = YES;
    [income addView:tableScroll indent:0 fullWidth:YES gap:4];
    p.incomeNote = [income addHint:@"From intake income."];
    [keys addObjectsFromArray:@[ scan, table ]];
    [cards addObject:income];
    p.incomeScroll = tableScroll;
    p.incomeTable = table;

    p.page = [[IntakePrefsPageView alloc] initWithTitle:@"Intake"
                                                  intro:@"Tints SimPlaylist rows by music intake status. Changes "
                                                        @"apply at once."
                                                  cards:cards
                                             infoTarget:nil
                                             infoAction:nil];
    [keys insertObject:p.page.infoButton atIndex:0];
    p.keyOrder = keys;
    [p.page chainKeyViews:keys];
    p.scroll = [[IntakePrefsScrollView alloc] initWithPage:p.page];
    return p;
}

void forEachDescendant(NSView *view, void (^block)(NSView *)) {
    for (NSView *sub in view.subviews) {
        block(sub);
        forEachDescendant(sub, block);
    }
}

CGFloat neededHeight(NSTextField *label) {
    return [label.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(label.frame), 100000)].height;
}

// Every card label on the page draws all its lines (a hidden one draws none).
int clippedLabels(NSView *page) {
    __block int bad = 0;
    forEachDescendant(page, ^(NSView *view) {
        if (![view isKindOfClass:[IntakePrefsCardLabel class]] || view.isHidden) return;
        NSTextField *label = (NSTextField *)view;
        if (NSHeight(label.frame) + kTol < neededHeight(label)) bad++;
    });
    return bad;
}

// Every view inside a card lies inside its box. A scroll view counts as
// itself: what it scrolls (the income table wider than 274 pt) is clipped by
// it on purpose.
int viewsPastBox(NSBox *box, NSView *view) {
    int bad = 0;
    for (NSView *sub in view.subviews) {
        if (sub.isHidden) continue;
        const NSRect r = [box convertRect:sub.frame fromView:view];
        if (NSMinX(r) < -kTol || NSMaxX(r) > NSWidth(box.frame) + kTol) bad++;
        if (NSMinY(r) < -kTol || NSMaxY(r) > NSHeight(box.frame) + kTol) bad++;
        if (![sub isKindOfClass:[NSScrollView class]]) bad += viewsPastBox(box, sub);
    }
    return bad;
}

int viewsPastTheirCard(IntakePrefsPageView *page) {
    int bad = 0;
    for (IntakePrefsCard *card in page.cards) bad += viewsPastBox(card.box, card.box.contentView);
    return bad;
}

void layOut(Page &p) {
    [p.page layoutSubtreeIfNeeded];
}

void setPane(Page &p, CGFloat width, bool viaSetFrame = false) {
    if (viaSetFrame) {
        [p.scroll setFrame:NSMakeRect(0, 0, width, 700)];
    } else {
        [p.scroll setFrameSize:NSMakeSize(width, 700)];
    }
    layOut(p);
}

// The page at its column count: every card where the layout model puts it.
void checkPlacement(Page &p, int columns, const std::string &what) {
    IntakePrefsPageView *page = p.page;
    CHECK_EQ(page.columns, columns, (what + ": columns").c_str());
    CHECK_FLOAT_EQ(NSWidth(page.frame), pageWidth(columns), (what + ": page width").c_str());
    CHECK(NSEqualPoints(page.frame.origin, NSZeroPoint), (what + ": page at the top left").c_str());

    CardHeights heights{};
    for (int i = 0; i < kCardCount; i++) heights[i] = NSHeight(page.cards[i].box.frame);
    const PageLayout layout = cardFrames(heights, columns, page.cardsTop);
    for (int i = 0; i < kCardCount; i++) {
        const NSRect f = page.cards[i].box.frame;
        const std::string card = what + ": card " + std::to_string(i + 1);
        CHECK_FLOAT_EQ(NSMinX(f), layout.cards[i].x, (card + " x").c_str());
        CHECK_FLOAT_EQ(NSMinY(f), layout.cards[i].y, (card + " y").c_str());
        CHECK_FLOAT_EQ(NSWidth(f), layout.cards[i].width, (card + " width").c_str());
        CHECK(NSMaxX(f) <= NSWidth(page.frame) - kMargin + kTol, (card + " inside the page").c_str());
        if (i < kIncomeCard) CHECK_EQ(cardColumn(i, columns), kCardColumn[columns - 1][i], (card + " column").c_str());
    }
    const NSRect wide = page.cards[kIncomeCard].box.frame;
    CHECK_FLOAT_EQ(NSWidth(wide), columns == 1 ? 302 : 620, (what + ": card 8 width").c_str());
    CHECK_FLOAT_EQ(NSMinX(wide), kMargin, (what + ": card 8 at x 20").c_str());
    CGFloat tallest = 0;
    for (int i = 0; i < kIncomeCard; i++) tallest = std::max(tallest, NSMaxY(page.cards[i].box.frame));
    CHECK_FLOAT_EQ(NSMinY(wide), tallest + kCardGap, (what + ": card 8 under the tallest column").c_str());
    CHECK_FLOAT_EQ(NSHeight(page.frame), NSMaxY(wide) + kMargin, (what + ": page ends 20 under card 8").c_str());

    // No two cards overlap.
    int overlaps = 0;
    for (int i = 0; i < kCardCount; i++) {
        for (int j = i + 1; j < kCardCount; j++) {
            if (NSIntersectsRect(page.cards[i].box.frame, page.cards[j].box.frame)) overlaps++;
        }
    }
    CHECK_EQ(overlaps, 0, (what + ": no overlap").c_str());

    // The title row: the title at (20, 20), the info button at the page's
    // top-right, fully inside the page, the intro between the title and the
    // cards.
    const NSRect title = [page.titleLabel alignmentRectForFrame:page.titleLabel.frame];
    CHECK_FLOAT_EQ(NSMinX(title), kMargin, (what + ": title x").c_str());
    CHECK_FLOAT_EQ(NSMinY(title), kMargin, (what + ": title y").c_str());
    const NSRect info = [page.infoButton alignmentRectForFrame:page.infoButton.frame];
    CHECK_FLOAT_EQ(NSMaxX(info), NSWidth(page.frame) - kMargin, (what + ": info button at the right margin").c_str());
    CHECK(NSMinX(page.infoButton.frame) >= NSMaxX(page.titleLabel.frame), (what + ": info button right of the title").c_str());
    CHECK(NSContainsRect(page.bounds, page.infoButton.frame), (what + ": info button inside the page").c_str());
    CHECK(NSWidth(info) > 10 && NSHeight(info) > 10, (what + ": info button has a size").c_str());
    const NSRect intro = page.intro.frame;
    CHECK(NSMinY(intro) >= NSMaxY(page.titleLabel.frame) - kTol, (what + ": intro under the title").c_str());
    CHECK(NSMaxY(intro) <= page.cardsTop - kCardGap + 1 + kTol, (what + ": cards under the intro").c_str());
    CHECK_FLOAT_EQ(page.intro.wrapWidth, pageWidth(columns) - 2 * kMargin, (what + ": intro wraps at the page").c_str());
    for (int i = 0; i < kIncomeCard; i++) {
        CHECK(NSMinY(page.cards[i].box.frame) >= page.cardsTop - kTol, (what + ": column cards under cardsTop").c_str());
    }

    __block int ambiguous = 0;
    forEachDescendant(page, ^(NSView *view) {
        if ([view isKindOfClass:[NSClipView class]] || [view.superview isKindOfClass:[NSClipView class]]) return;
        if (!view.translatesAutoresizingMaskIntoConstraints && view.hasAmbiguousLayout) ambiguous++;
    });
    CHECK_EQ(ambiguous, 0, (what + ": no ambiguous layout").c_str());
    CHECK_EQ(clippedLabels(page), 0, (what + ": every label draws all its lines").c_str());
    CHECK_EQ(viewsPastTheirCard(page), 0, (what + ": nothing past its card").c_str());
    CHECK(!page.needsLayout, (what + ": no layout pending").c_str());
}

void testColumnsAtCoordinatorPanes() {
    Page p = buildPage();
    g_context = "before the host sets the frame";
    layOut(p);
    checkPlacement(p, 2, g_context);
    for (bool viaSetFrame : {false, true}) {
        for (size_t k = 0; k < 3; k++) {
            g_context = std::string(viaSetFrame ? "setFrame: " : "setFrameSize: ") + "pane " + std::to_string(kPanes[k]);
            setPane(p, kPanes[k], viaSetFrame);
            checkPlacement(p, kPaneColumns[k], g_context);
            // Fully visible: the page fits the pane less a scroller.
            CHECK(NSWidth(p.page.frame) <= kPanes[k] - IntakePrefsLegacyScrollerWidth(), "the page fits the pane");
        }
        // And back down, from 3.
        for (int k = 2; k >= 0; k--) {
            g_context = std::string(viaSetFrame ? "setFrame: " : "setFrameSize: ") + "back to pane " +
                        std::to_string(kPanes[k]);
            setPane(p, kPanes[k], viaSetFrame);
            checkPlacement(p, kPaneColumns[k], g_context);
        }
    }

    g_context = "intro";
    setPane(p, kPanes[1]);
    const CGFloat twoColumns = NSHeight(p.page.intro.frame);
    setPane(p, kPanes[0]);
    const CGFloat oneColumn = NSHeight(p.page.intro.frame);
    CHECK(oneColumn > twoColumns * 1.5, "the intro takes two lines at one column");
    CHECK(p.page.cardsTop > NSMaxY(p.page.intro.frame), "the cards start under it");

    g_context = "below one column";
    setPane(p, 300);
    checkPlacement(p, 1, g_context);
    CHECK_FLOAT_EQ(NSWidth(p.page.frame), 342, "the page stays 342 wide and scrolls sideways");
}

void testHysteresis() {
    g_context = "hysteresis";
    Page p = buildPage();
    const CGFloat scroller = IntakePrefsLegacyScrollerWidth();
    setPane(p, 983.5);
    CHECK_EQ(p.page.columns, 2, "two");
    setPane(p, pageWidth(2) + scroller);
    CHECK_EQ(p.page.columns, 2, "two while the page fits exactly");
    setPane(p, pageWidth(2) + scroller - 1);
    CHECK_EQ(p.page.columns, 1, "one once it does not");
    setPane(p, pageWidth(2) + kColumnHysteresis + scroller - 1);
    CHECK_EQ(p.page.columns, 1, "still one 1 pt short of the hysteresis");
    setPane(p, pageWidth(2) + kColumnHysteresis + scroller);
    CHECK_EQ(p.page.columns, 2, "two at the hysteresis");
    setPane(p, pageWidth(3) + kColumnHysteresis + scroller - 1);
    CHECK_EQ(p.page.columns, 2, "994 - 1: still two");
    setPane(p, pageWidth(3) + kColumnHysteresis + scroller);
    CHECK_EQ(p.page.columns, 3, "three at 994");
    setPane(p, pageWidth(3) + scroller);
    CHECK_EQ(p.page.columns, 3, "three while it fits");
    setPane(p, pageWidth(3) + scroller - 1);
    CHECK_EQ(p.page.columns, 2, "two once it does not");
}

// Boxes and views stay the same objects; cards 1-7 keep their sizes; card 8
// changes width with its table and hints.
void testSwitchMovesWholeCards() {
    g_context = "column switch";
    Page p = buildPage();
    setPane(p, kPanes[1]);
    NSArray<NSView *> *subviews = [p.page.subviews copy];
    NSMutableArray<NSArray<NSView *> *> *arranged = [NSMutableArray array];
    NSSize sizes[kCardCount];
    for (int i = 0; i < kCardCount; i++) {
        [arranged addObject:[p.page.cards[i].stack.arrangedSubviews copy]];
        sizes[i] = p.page.cards[i].box.frame.size;
    }
    CHECK_FLOAT_EQ(NSWidth(p.incomeScroll.frame), 592, "the table 592 at two columns");
    CHECK_FLOAT_EQ(p.incomeNote.wrapWidth, 592, "the note wraps at 592");
    CHECK_FLOAT_EQ(p.scanHint.wrapWidth, 572, "the scan hint at 572");

    for (CGFloat pane : {kPanes[2], kPanes[0], kPanes[1], kPanes[0], kPanes[2]}) {
        setPane(p, pane);
        const int columns = p.page.columns;
        const std::string what = "at " + std::to_string(columns) + " columns";
        CHECK([p.page.subviews isEqualToArray:subviews], (what + ": the same views on the page").c_str());
        for (int i = 0; i < kCardCount; i++) {
            CHECK([p.page.cards[i].stack.arrangedSubviews isEqualToArray:arranged[i]],
                  (what + ": the same views in card " + std::to_string(i + 1)).c_str());
            if (i < kIncomeCard) {
                CHECK(NSEqualSizes(p.page.cards[i].box.frame.size, sizes[i]),
                      (what + ": card " + std::to_string(i + 1) + " keeps its size").c_str());
            }
        }
        const CGFloat inner = columns == 1 ? 274 : 592;
        CHECK_FLOAT_EQ(NSWidth(p.incomeScroll.frame), inner, (what + ": the table follows card 8").c_str());
        CHECK_FLOAT_EQ(p.incomeNote.wrapWidth, inner, (what + ": the note follows").c_str());
        CHECK_FLOAT_EQ(p.scanHint.wrapWidth, inner - kHintIndent, (what + ": the scan hint follows").c_str());
        // The table's columns fit the 592 pt table; at 274 its last column
        // keeps at least its minimum.
        [p.incomeScroll layoutSubtreeIfNeeded];
        NSTableColumn *folder = p.incomeTable.tableColumns.lastObject;
        CHECK(folder.width >= folder.minWidth - kTol, (what + ": Folder keeps its minimum").c_str());
        if (columns > 1) {
            CHECK(NSWidth(p.incomeTable.frame) <= NSWidth(p.incomeScroll.contentView.bounds) + kTol,
                  (what + ": no sideways scroll in the table at 592").c_str());
        }
    }
}

void testFieldEditorSurvivesSwitch() {
    g_context = "field editor";
    Page p = buildPage();
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1600, 800)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:YES];
    window.releasedWhenClosed = NO;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 1600, 800)];
    window.contentView = content;
    [content addSubview:p.scroll];
    [p.scroll setFrame:NSMakeRect(0, 0, kPanes[1], 800)];
    [window layoutIfNeeded];
    CHECK_EQ(p.page.columns, 2, "two columns in the window");

    // A field and its field editor (card 1: its card stays, the page around
    // it is laid out again).
    NSTextField *f = p.cliField;
    CHECK([window makeFirstResponder:f], "the field takes focus");
    NSText *editor = f.currentEditor;
    CHECK(editor != nil, "a field editor");
    [editor insertText:@"/synthetic/tools/intake"];
    for (CGFloat pane : {kPanes[2], kPanes[0], kPanes[1]}) {
        [p.scroll setFrame:NSMakeRect(0, 0, pane, 800)];
        [window layoutIfNeeded];
        const std::string what = "at " + std::to_string(p.page.columns) + " columns";
        CHECK(f.currentEditor == editor, (what + ": the same field editor").c_str());
        CHECK(window.firstResponder == editor, (what + ": still first responder").c_str());
        CHECK([editor.string isEqualToString:@"/synthetic/tools/intake"], (what + ": the text kept").c_str());
        CHECK([editor isDescendantOf:f], (what + ": the editor inside the field").c_str());
    }

    // A path box being edited in a card that moves (card 5: column 2, or
    // column 1 under the others).
    g_context = "path box editor";
    NSTextView *links = p.linksText;
    CHECK([window makeFirstResponder:links], "the path box takes focus");
    CHECK([f.stringValue isEqualToString:@"/synthetic/tools/intake"], "the field has the text when editing ends");
    [links insertText:@"/synthetic/link" replacementRange:NSMakeRange(NSNotFound, 0)];
    links.selectedRange = NSMakeRange(4, 3);
    const NSRect before = p.page.cards[kShareLinksCard].box.frame;
    bool moved = false;
    for (CGFloat pane : {kPanes[2], kPanes[0], kPanes[1]}) {
        [p.scroll setFrame:NSMakeRect(0, 0, pane, 800)];
        [window layoutIfNeeded];
        const std::string what = "at " + std::to_string(p.page.columns) + " columns";
        moved = moved || !NSEqualPoints(p.page.cards[kShareLinksCard].box.frame.origin, before.origin);
        CHECK(window.firstResponder == links, (what + ": still first responder").c_str());
        CHECK([links.string isEqualToString:@"/synthetic/link"], (what + ": the text kept").c_str());
        CHECK(NSEqualRanges(links.selectedRange, NSMakeRange(4, 3)), (what + ": the selection kept").c_str());
        CHECK([links isDescendantOf:p.page.cards[kShareLinksCard].box], (what + ": still in its card").c_str());
    }
    CHECK(moved, "the card moved between the columns");
    CHECK(NSEqualRects(p.page.cards[kShareLinksCard].box.frame, before), "and came back");
    [window makeFirstResponder:nil];
    CHECK([links.string isEqualToString:@"/synthetic/link"], "the box keeps its text when editing ends");
    [p.scroll removeFromSuperview];
    [window close];
}

void testReflowOneTrigger() {
    g_context = "reflow";
    Page p = buildPage();
    setPane(p, kPanes[1]);  // 2 columns: 1, 2, 3, 6 | 4, 5, 7
    CHECK(!p.page.needsLayout, "nothing pending");
    NSRect frames[kCardCount];
    for (int i = 0; i < kCardCount; i++) frames[i] = p.page.cards[i].box.frame;
    const CGFloat pageHeight = NSHeight(p.page.frame);

    p.errorValue.stringValue = kLongError;  // card 3, column 1
    CHECK(p.page.needsLayout, "a label's text change marks the page");
    layOut(p);
    CHECK(!p.page.needsLayout, "the layout pass asks for no other");
    const CGFloat grew = NSHeight(p.page.cards[kStatusCard].box.frame) - NSHeight(frames[kStatusCard]);
    CHECK(grew > 20, "card 3 grew");
    CHECK(NSEqualRects(p.page.cards[kToolCard].box.frame, frames[kToolCard]), "card 1 above it stays");
    CHECK(NSEqualRects(p.page.cards[kRulesCard].box.frame, frames[kRulesCard]), "card 2 above it stays");
    CHECK_FLOAT_EQ(NSMinY(p.page.cards[kColoursCard].box.frame), NSMinY(frames[kColoursCard]) + grew,
                   "card 6 under it moves down by as much");
    for (int i : {kWatchedCard, kShareLinksCard, kBehaviourCard}) {
        CHECK(NSEqualRects(p.page.cards[i].box.frame, frames[i]), "the other column stays");
    }
    CHECK(NSMinY(p.page.cards[kIncomeCard].box.frame) >= NSMinY(frames[kIncomeCard]), "card 8 does not move up");
    CHECK(NSHeight(p.page.frame) >= pageHeight, "the page does not shrink");
    checkPlacement(p, 2, "after the reflow");

    // Stable: another pass changes nothing.
    NSRect after[kCardCount];
    for (int i = 0; i < kCardCount; i++) after[i] = p.page.cards[i].box.frame;
    p.page.needsLayout = YES;
    layOut(p);
    int moved = 0;
    for (int i = 0; i < kCardCount; i++) moved += NSEqualRects(after[i], p.page.cards[i].box.frame) ? 0 : 1;
    CHECK_EQ(moved, 0, "a second pass moves nothing");

    // Back: the card and the page shrink again.
    p.errorValue.stringValue = @"None";
    layOut(p);
    CHECK(NSEqualRects(p.page.cards[kStatusCard].box.frame, frames[kStatusCard]), "card 3 back");
    CHECK_FLOAT_EQ(NSHeight(p.page.frame), pageHeight, "the page back");

    // Card 8's note: a long CLI error wraps inside it at every count.
    p.incomeNote.stringValue = kLongError;
    for (size_t k = 0; k < 3; k++) {
        setPane(p, kPanes[k]);
        checkPlacement(p, kPaneColumns[k], "long income note at pane " + std::to_string(kPanes[k]));
    }

    // An attributed text (the share link flags' style).
    setPane(p, kPanes[1]);
    const CGFloat shareHeight = NSHeight(p.page.cards[kShareLinksCard].box.frame);
    NSMutableAttributedString *lines = [[NSMutableAttributedString alloc] initWithString:kShareHint];
    for (int i = 1; i <= 6; i++) {
        [lines appendAttributedString:[[NSAttributedString alloc]
                                          initWithString:[NSString stringWithFormat:@"\nLine %d (/synthetic/link%d): "
                                                                                    @"not a symlink", i, i]]];
    }
    p.shareHint.attributedStringValue = lines;
    CHECK(p.page.needsLayout, "an attributed text change marks the page");
    layOut(p);
    CHECK(NSHeight(p.page.cards[kShareLinksCard].box.frame) > shareHeight + 50, "card 5 grew by six lines");
    checkPlacement(p, 2, "after six flag lines");
}

void testShareHintAtEveryCount() {
    Page p = buildPage();
    for (size_t k = 0; k < 3; k++) {
        g_context = "share hint at pane " + std::to_string(kPanes[k]);
        setPane(p, kPanes[k]);
        CHECK_FLOAT_EQ(p.shareHint.wrapWidth, 274, "wraps at 274");
        CHECK_FLOAT_EQ(NSWidth([p.shareHint alignmentRectForFrame:p.shareHint.frame]), 274, "drawn at 274");
        CHECK(NSHeight(p.shareHint.frame) + kTol >= neededHeight(p.shareHint), "all its lines drawn");
        CHECK(NSHeight(p.shareHint.frame) > 20, "on more than one line");
    }
}

void testKeyViewChain() {
    g_context = "key view chain";
    Page p = buildPage();
    NSArray<NSView *> *order = p.keyOrder;
    auto chainIntact = [&]() {
        for (NSUInteger i = 0; i < order.count; i++) {
            if (order[i].nextKeyView != order[(i + 1) % order.count]) return false;
        }
        return true;
    };
    CHECK(chainIntact(), "each view's next is the next in the order, the last's the first");
    CHECK(order.firstObject == p.page.infoButton, "the info button first");
    CHECK(order.lastObject == p.incomeTable, "the income table last");
    // By card: each view's card is the same or a later one.
    NSInteger last = -1;
    int backwards = 0, outside = 0;
    for (NSUInteger i = 1; i < order.count; i++) {
        const NSInteger card = [p.page cardIndexOfView:order[i]];
        if (card < 0) outside++;
        if (card < last) backwards++;
        last = std::max(last, card);
    }
    CHECK_EQ(outside, 0, "every control after the info button is in a card");
    CHECK_EQ(backwards, 0, "by card, 1 to 8");
    CHECK_EQ([p.page cardIndexOfView:p.page.infoButton], -1, "the info button in none");
    CHECK_EQ([p.page cardIndexOfView:p.incomeTable], kIncomeCard, "the table in card 8");

    // A link from the last view to a host view (the end of joinWindowKeyViewLoop's
    // join): column switches and reflows leave it and the chain alone.
    NSView *hostNext = [[NSView alloc] initWithFrame:NSZeroRect];
    p.incomeTable.nextKeyView = hostNext;
    for (CGFloat pane : {kPanes[0], kPanes[2], kPanes[1]}) {
        setPane(p, pane);
        p.errorValue.stringValue = pane == kPanes[2] ? kLongError : @"None";
        layOut(p);
        CHECK(p.incomeTable.nextKeyView == hostNext, "the join to the host survives");
        bool intact = true;
        for (NSUInteger i = 0; i + 1 < order.count; i++) intact = intact && order[i].nextKeyView == order[i + 1];
        CHECK(intact, "the chain is not rebuilt");
    }
}

void testNoConstraintsToTheScrollView() {
    g_context = "no constraints to the scroll view";
    Page p = buildPage();
    setPane(p, kPanes[1]);
    IntakePrefsPageView *page = p.page;
    CHECK(page.translatesAutoresizingMaskIntoConstraints, "the page is placed with its frame");
    CHECK_EQ(page.autoresizingMask, 0, "no autoresizing");
    CHECK(p.scroll.documentView == page, "the page is the document view");
    int ties = 0;
    for (NSView *holder : {(NSView *)p.scroll, (NSView *)p.scroll.contentView}) {
        for (NSLayoutConstraint *c in holder.constraints) {
            if ([c isKindOfClass:NSClassFromString(@"NSAutoresizingMaskLayoutConstraint")]) continue;
            if (c.firstItem == page || c.secondItem == page) ties++;
        }
    }
    for (NSLayoutConstraint *c in page.constraints) {
        if (c.firstItem == p.scroll.contentView || c.secondItem == p.scroll.contentView || c.firstItem == p.scroll ||
            c.secondItem == p.scroll) {
            ties++;
        }
    }
    CHECK_EQ(ties, 0, "none");
    CHECK(p.scroll.hasVerticalScroller && p.scroll.hasHorizontalScroller, "both scrollers, shown when needed");
    CHECK(p.scroll.autohidesScrollers, "hidden when not");
    CHECK_EQ(p.scroll.autoresizingMask, NSViewWidthSizable | NSViewHeightSizable, "fills the host's area");
}


// The Test CLI result line (card 3's last view): hidden while empty, so the
// card ends 14 pt under the buttons; a text shows it and the card grows; an
// empty text hides it again and the card is back to its height. Hiding or
// showing marks the page like a text change.
void testEmptyResultLine() {
    g_context = "empty result line";
    Page p = buildPage();
    setPane(p, kPanes[1]);  // 2 columns: card 6 under card 3
    NSBox *box = p.page.cards[kStatusCard].box;
    NSStackView *stack = p.page.cards[kStatusCard].stack;
    NSView *row = p.testButton;
    while (row != nil && ![stack.arrangedSubviews containsObject:row]) row = row.superview;
    CHECK(row != nil, "the buttons' row is in the card");
    CHECK(p.actionResult.isHidden, "hidden while empty");
    const CGFloat hiddenHeight = NSHeight(box.frame);
    const CGFloat colours = NSMinY(p.page.cards[kColoursCard].box.frame);
    CHECK_FLOAT_EQ(NSMinY([box convertRect:row.frame fromView:row.superview]), kCardPad,
                   "the card ends 14 under the buttons");

    p.actionResult.stringValue = @"Running intake version…";
    CHECK(!p.actionResult.isHidden, "a text shows it");
    CHECK(p.page.needsLayout, "showing it marks the page");
    layOut(p);
    const CGFloat shownHeight = NSHeight(box.frame);
    CHECK(shownHeight > hiddenHeight + 10, "the card grows by its line");
    CHECK_FLOAT_EQ(NSMinY(p.page.cards[kColoursCard].box.frame), colours + shownHeight - hiddenHeight,
                   "card 6 under it moves down as much");
    checkPlacement(p, 2, "with the result line");

    p.actionResult.stringValue = kLongError;
    layOut(p);
    CHECK(NSHeight(box.frame) > shownHeight + 20, "a long result grows it more");
    checkPlacement(p, 2, "with a long result");

    p.actionResult.stringValue = @"";
    CHECK(p.actionResult.isHidden, "empty again: hidden");
    layOut(p);
    CHECK_FLOAT_EQ(NSHeight(box.frame), hiddenHeight, "the card back to its height");
    CHECK_FLOAT_EQ(NSMinY(p.page.cards[kColoursCard].box.frame), colours, "card 6 back");
    checkPlacement(p, 2, "hidden again");

    // Hiding alone (no text change) is a reflow trigger too.
    p.actionResult.stringValue = @"Reload finished.";
    layOut(p);
    CHECK(!p.page.needsLayout, "nothing pending");
    p.actionResult.hidden = YES;
    CHECK(p.page.needsLayout, "hiding a label marks the page");
    layOut(p);
    CHECK_FLOAT_EQ(NSHeight(box.frame), hiddenHeight, "and the card shrinks");
    p.actionResult.hidden = NO;
    CHECK(p.page.needsLayout, "showing it marks the page");
    layOut(p);
    CHECK_FLOAT_EQ(NSHeight(box.frame), shownHeight, "and the card grows");
}

// Card 1's disclosure, closed and open, at 1, 2 and 3 columns.
void testDisclosureReflow() {
    for (size_t k = 0; k < 3; k++) {
        g_context = "disclosure: " + std::to_string(kPaneColumns[k]) + " columns";
        Page p = buildPage(false);
        setPane(p, kPanes[k]);
        checkPlacement(p, kPaneColumns[k], g_context + ", closed");
        const CGFloat closedHeight = NSHeight(p.page.cards[0].box.frame);
        const CGFloat rulesTop = NSMinY(p.page.cards[1].box.frame);
        const bool below = cardColumn(1, kPaneColumns[k]) == cardColumn(0, kPaneColumns[k]);

        p.ownCli.open = YES;
        CHECK(p.page.needsLayout, "opening marks the page");
        layOut(p);
        checkPlacement(p, kPaneColumns[k], g_context + ", open");
        const CGFloat openHeight = NSHeight(p.page.cards[0].box.frame);
        CHECK(openHeight > closedHeight + 80, "the card grows");
        CHECK_FLOAT_EQ(NSMinY(p.page.cards[1].box.frame), rulesTop + (below ? openHeight - closedHeight : 0),
                       "card 2 moves down when it is under it");

        p.ownCli.open = NO;
        CHECK(p.page.needsLayout, "closing marks the page");
        layOut(p);
        checkPlacement(p, kPaneColumns[k], g_context + ", closed again");
        CHECK_FLOAT_EQ(NSHeight(p.page.cards[0].box.frame), closedHeight, "the card back to its height");
        CHECK_FLOAT_EQ(NSMinY(p.page.cards[1].box.frame), rulesTop, "card 2 back");
    }

    // Closed under the column switch, then opened.
    g_context = "disclosure: switched while closed";
    Page p = buildPage(false);
    setPane(p, kPanes[0]);
    setPane(p, kPanes[2]);
    p.ownCli.open = YES;
    layOut(p);
    checkPlacement(p, 3, g_context);
}

#pragma mark - Key view loop in a window

// A window like foobar2000's Preferences window: it recalculates its key
// view loop by itself. With host fields, one left of the page at the top and
// one at the bottom (text fields: key views whatever Full Keyboard Access
// says).
struct Host {
    KeyLoopWindow *window = nil;
    NSTextField *top = nil;
    NSTextField *bottom = nil;
    NSView *container = nil;  // the host's view holding the page, when asked for
};

NSTextField *hostField(NSString *label, CGFloat y) {
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(10, y, 160, 22)];
    f.accessibilityLabel = label;
    return f;
}

// inContainer: the page in a host view of its own (one the host may hide), at
// the same place. The window's counts start at 0 when it is returned.
Host hostWindow(Page &p, CGFloat pane, bool hostFields, bool loopComputedBefore = false, bool inContainer = false) {
    Host h;
    h.window = [[KeyLoopWindow alloc] initWithContentRect:NSMakeRect(0, 0, pane + 200, 800)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                  backing:NSBackingStoreBuffered
                                                    defer:YES];
    h.window.releasedWhenClosed = NO;
    h.window.autorecalculatesKeyViewLoop = YES;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, pane + 200, 800)];
    h.window.contentView = content;
    if (hostFields) {
        h.top = hostField(@"host top", 760);
        h.bottom = hostField(@"host bottom", 20);
        [content addSubview:h.top];
        [content addSubview:h.bottom];
    }
    // The page shown in a window whose loop was computed before it came
    // (the host switching pages): the page's addition only marks the loop.
    if (loopComputedBefore) [h.window recalculateKeyViewLoop];
    if (inContainer) {
        h.container = [[NSView alloc] initWithFrame:NSMakeRect(200, 0, pane, 800)];
        [content addSubview:h.container];
        [h.container addSubview:p.scroll];
        [p.scroll setFrame:NSMakeRect(0, 0, pane, 800)];
    } else {
        [content addSubview:p.scroll];
        [p.scroll setFrame:NSMakeRect(200, 0, pane, 800)];
    }
    [h.window layoutIfNeeded];
    [h.window resetCounts];
    return h;
}

// The view with the focus: a field's, not its field editor's.
NSView *focusedView(NSWindow *window) {
    NSResponder *responder = window.firstResponder;
    if ([responder isKindOfClass:[NSText class]] && ((NSText *)responder).isFieldEditor) {
        id delegate = ((NSText *)responder).delegate;
        if ([delegate isKindOfClass:[NSView class]]) return (NSView *)delegate;
    }
    return [responder isKindOfClass:[NSView class]] ? (NSView *)responder : nil;
}

// One Tab or Shift-Tab as AppKit makes it: from the focused view (a field's
// Tab ends its editing and selects the view after the field), through the
// window, which first recalculates a loop marked for it.
NSView *tab(NSWindow *window, bool forward) {
    NSView *from = focusedView(window);
    if (forward) {
        [window selectKeyViewFollowingView:from];
    } else {
        [window selectKeyViewPrecedingView:from];
    }
    return focusedView(window);
}

NSString *nameOf(NSView *view) {
    if (view == nil) return @"nothing";
    NSString *label = view.accessibilityLabel;
    if (label.length == 0 && [view isKindOfClass:[NSButton class]]) label = ((NSButton *)view).title;
    if (label.length == 0 && [view isKindOfClass:[NSTextField class]]) label = ((NSTextField *)view).placeholderString;
    return [NSString stringWithFormat:@"%@ \"%@\"", NSStringFromClass(view.class), label ?: @""];
}

bool chainIntact(NSArray<NSView *> *order) {
    for (NSUInteger i = 0; i + 1 < order.count; i++) {
        if (order[i].nextKeyView != order[i + 1]) return false;
    }
    return true;
}

// The page's order as Tab visits it: the views that can take the focus now
// (Full Keyboard Access off skips buttons, checkboxes, pop-ups and wells).
NSArray<NSView *> *validOrder(Page &p) {
    NSMutableArray<NSView *> *out = [NSMutableArray array];
    for (NSView *view in p.keyOrder) {
        if (view.canBecomeKeyView) [out addObject:view];
    }
    return out;
}

// Tab and Shift-Tab follow the page's order; from its last view Tab leaves
// for the host's fields (when there are any) and comes back at its first
// view, Shift-Tab the other way round. Every walk is bounded.
void checkLoop(Page &p, Host &h, const std::string &what) {
    NSWindow *window = h.window;
    NSArray<NSView *> *order = p.keyOrder;
    NSArray<NSView *> *valid = validOrder(p);
    CHECK(chainIntact(order), (what + ": the page's order links each view to the next").c_str());
    CHECK(!window.autorecalculatesKeyViewLoop, (what + ": the window's recalculation held off").c_str());
    CHECK(valid.count >= 10, (what + ": the fields, text boxes and table at least").c_str());
    if (valid.count < 2) return;

    // Forward through the page.
    CHECK([window makeFirstResponder:valid.firstObject], (what + ": the first view takes the focus").c_str());
    int wrong = 0;
    std::string first;
    for (NSUInteger i = 1; i < valid.count; i++) {
        NSView *got = tab(window, true);
        if (got != valid[i]) {
            if (wrong++ == 0) {
                first = std::string(" (") + std::to_string(i) + ": " + nameOf(got).UTF8String + " instead of " +
                        nameOf(valid[i]).UTF8String + ")";
            }
            [window makeFirstResponder:valid[i]];
        }
    }
    CHECK_EQ(wrong, 0, (what + ": Tab follows the page's order" + first).c_str());

    // Out after the last view, through the host, back in at the first.
    auto roundTrip = [&](bool forward, NSView *start, NSView *expectedBack, const char *name) {
        [window makeFirstResponder:start];
        int outside = 0;
        bool sawTop = false, sawBottom = false;
        NSView *got = nil;
        for (int steps = 0; steps < 10; steps++) {
            got = tab(window, forward);
            if (got != nil && [got isDescendantOf:p.scroll]) break;
            outside++;
            sawTop = sawTop || got == h.top;
            sawBottom = sawBottom || got == h.bottom;
        }
        const std::string label = what + ": " + name;
        CHECK(got == expectedBack,
              (label + ": comes back at " + nameOf(expectedBack).UTF8String + " (got " + nameOf(got).UTF8String + ")")
                  .c_str());
        if (h.top != nil) {
            CHECK_EQ(outside, 2, (label + ": through the host's two fields").c_str());
            CHECK(sawTop && sawBottom, (label + ": both of them").c_str());
        } else {
            CHECK_EQ(outside, 0, (label + ": no host field: straight round").c_str());
        }
    };
    roundTrip(true, valid.lastObject, valid.firstObject, "Tab after the last view");

    // Backward through the page.
    [window makeFirstResponder:valid.lastObject];
    wrong = 0;
    first.clear();
    for (NSUInteger i = valid.count - 1; i-- > 0;) {
        NSView *got = tab(window, false);
        if (got != valid[i]) {
            if (wrong++ == 0) {
                first = std::string(" (") + std::to_string(i) + ": " + nameOf(got).UTF8String + " instead of " +
                        nameOf(valid[i]).UTF8String + ")";
            }
            [window makeFirstResponder:valid[i]];
        }
    }
    CHECK_EQ(wrong, 0, (what + ": Shift-Tab follows it backwards" + first).c_str());
    roundTrip(false, valid.firstObject, valid.lastObject, "Shift-Tab before the first view");

    // The host's fields lead into the page at its ends.
    if (h.top != nil) {
        [window makeFirstResponder:valid.lastObject];
        NSView *out = tab(window, true);
        CHECK(out == h.top || out == h.bottom, (what + ": Tab after the last view goes to a host field").c_str());
        [window makeFirstResponder:valid.firstObject];
        NSView *back = tab(window, false);
        CHECK(back == h.top || back == h.bottom, (what + ": Shift-Tab before the first goes to a host field").c_str());
    }
    [window makeFirstResponder:nil];
}

// After a geometric recalculation (the window's first show) the page's
// order holds at 1, 2 and 3 columns; then views added and removed and a
// table reload (each marks the loop for recalculation at the next Tab), and
// a column switch; leaving the window puts its setting back.
void testKeyLoopInTheWindow() {
    for (bool computedBefore : {false, true}) {
        for (size_t k = 0; k < 3; k++) {
            const std::string what = std::string(computedBefore ? "page switch" : "first show") + ", " +
                                     std::to_string(kPaneColumns[k]) + " column(s)";
            g_context = "key view loop: " + what;
            Page p = buildPage();
            Host h = hostWindow(p, kPanes[k], true, computedBefore);
            CHECK_EQ(p.page.columns, kPaneColumns[k], "columns");
            NSArray<NSView *> *order = p.keyOrder;

            [p.scroll joinWindowKeyViewLoop];  // viewWillAppear
            if (!computedBefore) {
                // The first show's recalculation, between viewWillAppear and
                // viewDidAppear: geometric, so the info button's next is no
                // longer the CLI field (Browse sits on the row above it).
                [h.window recalculateKeyViewLoop];
                CHECK(order[0].nextKeyView != order[1], "the geometric loop replaced the page's order");
                CHECK(!chainIntact(order), "anywhere in it");
            }
            [p.scroll joinWindowKeyViewLoop];  // viewDidAppear
            checkLoop(p, h, "joined");

            // Each of these marks a recalculating window's loop.
            NSView *extra = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 4, 4)];
            [p.page.cards[kStatusCard].box.contentView addSubview:extra];
            checkLoop(p, h, "a view added in a card");
            [extra removeFromSuperview];
            checkLoop(p, h, "a view removed");
            PageTestRows *rows = [[PageTestRows alloc] init];
            p.incomeTable.dataSource = rows;
            p.incomeTable.delegate = rows;
            [p.incomeTable reloadData];
            [h.window layoutIfNeeded];
            CHECK(p.incomeTable.numberOfRows == 3, "the table has rows");
            checkLoop(p, h, "the table reloaded");
            [h.window.contentView addSubview:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 4, 4)]];
            checkLoop(p, h, "a host view added");

            // A column switch moves the cards and leaves the loop alone.
            [p.scroll setFrame:NSMakeRect(200, 0, kPanes[(k + 1) % 3], 800)];
            [h.window layoutIfNeeded];
            CHECK_EQ(p.page.columns, kPaneColumns[(k + 1) % 3], "switched");
            checkLoop(p, h, "after a column switch");
            [p.scroll joinWindowKeyViewLoop];  // another viewDidAppear: the same
            checkLoop(p, h, "joined twice");

            // Leaving the window: the window recalculates by itself again.
            [p.scroll removeFromSuperview];
            CHECK(h.window.autorecalculatesKeyViewLoop, "leaving the window puts its setting back");
            p.incomeTable.dataSource = nil;
            p.incomeTable.delegate = nil;
            [h.window close];
        }
    }

    // A window that does not recalculate by itself keeps that setting.
    g_context = "key view loop: a window that keeps its own loop";
    Page p = buildPage();
    Host h = hostWindow(p, kPanes[1], true);
    h.window.autorecalculatesKeyViewLoop = NO;
    [h.window recalculateKeyViewLoop];  // the host's own loop, computed once
    [p.scroll joinWindowKeyViewLoop];
    CHECK(!h.window.autorecalculatesKeyViewLoop, "still off");
    checkLoop(p, h, "own loop");
    [p.scroll removeFromSuperview];
    CHECK(!h.window.autorecalculatesKeyViewLoop, "not turned on when the page leaves");
    [h.window close];
}

// No host loop: closed inside the page. In a window with no other key
// view, Tab after the last view comes straight back to the first (and
// Shift-Tab the other way); with no window, and with a host loop that never
// comes back to the page, the last view's next is the first.
void testKeyLoopFallbacks() {
    g_context = "key view loop: only the page in the window";
    {
        Page p = buildPage();
        Host h = hostWindow(p, kPanes[2], false);
        [p.scroll joinWindowKeyViewLoop];
        [h.window recalculateKeyViewLoop];
        [p.scroll joinWindowKeyViewLoop];
        checkLoop(p, h, "no host field");
        [p.scroll removeFromSuperview];
        [h.window close];
    }

    g_context = "key view loop: no window";
    {
        Page p = buildPage();
        NSArray<NSView *> *order = p.keyOrder;
        [p.scroll joinWindowKeyViewLoop];
        CHECK(chainIntact(order), "the order");
        CHECK(order.lastObject.nextKeyView == order.firstObject, "closed inside the page");
        CHECK(p.scroll.nextValidKeyView == order.firstObject || !order.firstObject.canBecomeKeyView,
              "the scroll view enters it at the first view");
    }

    g_context = "key view loop: a host loop that never comes back";
    {
        Page p = buildPage();
        NSArray<NSView *> *order = p.keyOrder;
        NSView *one = [[NSView alloc] initWithFrame:NSZeroRect];
        NSView *two = [[NSView alloc] initWithFrame:NSZeroRect];
        one.nextKeyView = two;
        two.nextKeyView = one;
        order.lastObject.nextKeyView = one;  // a stale join into a cycle of its own
        [p.scroll joinWindowKeyViewLoop];
        CHECK(chainIntact(order), "the order");
        CHECK(order.lastObject.nextKeyView == order.firstObject, "closed inside the page");
        CHECK(one.nextKeyView == two && two.nextKeyView == one, "the host's cycle untouched");
    }
}

#pragma mark - The hold given back: hidden, removed

// The debug lines, as the log backend receives them.
const std::string kLeftGaveBack =
    "[intake] prefs: page left the window; key view loop recalculation given back to the window";
const std::string kLeftNoHold = "[intake] prefs: page left the window; no key view loop hold to give back";
const std::string kHiddenGaveBack =
    "[intake] prefs: page hidden; key view loop recalculation given back to the window";
const std::string kHiddenNoHold = "[intake] prefs: page hidden; no key view loop hold to give back";
const std::string kShownAgain = "[intake] prefs: page shown again; key view loop joined";

std::vector<std::string> g_logLines;

void captureLog(intake::LogLevel, const char *message) {
    g_logLines.push_back(message != nullptr ? message : "");
}

// Captures the log at the Debug level for its scope; then the level it found
// and the default (no-op) backend back, the one this binary runs with
// (IntakeLog has no getter for the backend).
struct LogCapture {
    intake::LogLevel savedLevel;
    LogCapture() : savedLevel(intake::logLevel()) {
        g_logLines.clear();
        intake::setLogBackend(captureLog);
        intake::setLogLevel(intake::LogLevel::Debug);
    }
    ~LogCapture() {
        intake::setLogBackend(nullptr);
        intake::setLogLevel(savedLevel);
        g_logLines.clear();
    }
    LogCapture(const LogCapture &) = delete;
    LogCapture &operator=(const LogCapture &) = delete;
};

void checkLog(const std::vector<std::string> &want, const std::string &what) {
    std::string got;
    for (const std::string &line : g_logLines) got += "\n    " + line;
    const bool same = g_logLines == want;
    CHECK(same, (what + ": the log lines" + (same ? "" : " (got:" + got + "\n  )")).c_str());
}

// The host showing the page: viewWillAppear's join, the first show's
// recalculation, viewDidAppear's join.
void showPage(Page &p, Host &h) {
    [p.scroll joinWindowKeyViewLoop];
    [h.window recalculateKeyViewLoop];
    [p.scroll joinWindowKeyViewLoop];
}

// Every nextKeyView of the page's order, the scroll view and the host's fields.
NSArray *keyLinks(Page &p, Host &h) {
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithArray:p.keyOrder];
    [views addObject:p.scroll];
    if (h.top != nil) [views addObject:h.top];
    if (h.bottom != nil) [views addObject:h.bottom];
    NSMutableArray *links = [NSMutableArray array];
    for (NSView *view in views) [links addObject:view.nextKeyView ?: (id)[NSNull null]];
    return links;
}

// Hidden through a view around it (a host hiding the page it no longer shows
// instead of removing it): the hold given back once, so a page shown
// meanwhile is taken into the window's loop; shown again, the page's order
// joined again between the host's views. A second join while held changes
// nothing.
void testKeyLoopHiddenContainer() {
    g_context = "hold: hidden through its container";
    LogCapture log;
    Page p = buildPage();
    Host h = hostWindow(p, kPanes[1], true, false, true);
    checkLog({}, "added to a window");
    showPage(p, h);
    checkLoop(p, h, "joined");
    checkLog({}, "joined");

    NSArray *links = keyLinks(p, h);
    [h.window resetCounts];
    [p.scroll joinWindowKeyViewLoop];
    CHECK_EQ(h.window.recalculations, 0, "a second join while held does not recalculate");
    CHECK_EQ(h.window.setsOn + h.window.setsOff, 0, "nor touch the window's setting");
    checkArray(keyLinks(p, h), links, "the same links");

    h.container.hidden = YES;
    CHECK(h.window.autorecalculatesKeyViewLoop, "hidden: the window recalculates by itself again");
    CHECK_EQ(h.window.setsOn, 1, "given back once");
    checkLog({kHiddenGaveBack}, "hidden");

    // Another page shown in its place (added after the hide): the window
    // takes its field into the loop at the next Tab.
    NSView *other = [[NSView alloc] initWithFrame:h.container.frame];
    NSTextField *otherField = hostField(@"other page", 400);
    [other addSubview:otherField];
    [h.window.contentView addSubview:other];
    [h.window makeFirstResponder:h.top];
    bool reached = false, intoPage = false;
    for (int i = 0; i < 6; i++) {
        NSView *got = tab(h.window, true);
        reached = reached || got == otherField;
        intoPage = intoPage || (got != nil && [got isDescendantOf:p.scroll]);
    }
    CHECK(reached, "Tab reaches the other page's field");
    CHECK(!intoPage, "and never the hidden page");
    [h.window makeFirstResponder:nil];
    [other removeFromSuperview];
    CHECK_EQ(h.window.setsOn, 1, "still given back once");

    h.container.hidden = NO;
    CHECK(!h.window.autorecalculatesKeyViewLoop, "shown again: held again");
    CHECK_EQ(h.window.setsOn, 1, "given back once in all");
    checkLog({kHiddenGaveBack, kShownAgain}, "shown again");
    checkLoop(p, h, "shown again");

    // Leaving afterwards gives that hold back.
    [h.container removeFromSuperview];
    CHECK(h.window.autorecalculatesKeyViewLoop, "left: given back");
    CHECK_EQ(h.window.setsOn, 2, "the second hold given back once");
    checkLog({kHiddenGaveBack, kShownAgain, kLeftGaveBack}, "left");
    [h.window close];
}

// The scroll view itself hidden: the same. At the Info level the lines are
// dropped and the hold still goes and comes back.
void testKeyLoopHiddenScrollView() {
    g_context = "hold: the scroll view hidden";
    LogCapture log;
    Page p = buildPage();
    Host h = hostWindow(p, kPanes[0], true);
    showPage(p, h);
    checkLoop(p, h, "joined");

    p.scroll.hidden = YES;
    CHECK(h.window.autorecalculatesKeyViewLoop, "hidden: given back");
    CHECK_EQ(h.window.setsOn, 1, "once");
    checkLog({kHiddenGaveBack}, "hidden");
    p.scroll.hidden = NO;
    CHECK(!h.window.autorecalculatesKeyViewLoop, "shown again: held again");
    checkLog({kHiddenGaveBack, kShownAgain}, "shown again");
    checkLoop(p, h, "shown again");

    intake::setLogLevel(intake::LogLevel::Info);
    p.scroll.hidden = YES;
    CHECK(h.window.autorecalculatesKeyViewLoop, "at Info: given back");
    p.scroll.hidden = NO;
    CHECK(!h.window.autorecalculatesKeyViewLoop, "at Info: held again");
    checkLog({kHiddenGaveBack, kShownAgain}, "at Info: no debug line");
    intake::setLogLevel(intake::LogLevel::Debug);
    CHECK_EQ(h.window.setsOn, 2, "each hold given back once");

    [p.scroll removeFromSuperview];
    CHECK_EQ(h.window.setsOn, 3, "left: the last hold given back");
    checkLog({kHiddenGaveBack, kShownAgain, kLeftGaveBack}, "left");
    [h.window close];
}

// Removed from the window (7554be94's path): given back once, one line.
// Added to a window: no line. Moved to another window: the first gets its
// setting back, the second is held only once joined there.
void testKeyLoopLeavingWindow() {
    g_context = "hold: leaving the window";
    LogCapture log;
    Page p = buildPage();
    Host h = hostWindow(p, kPanes[2], true);
    checkLog({}, "added to a window: no line");
    showPage(p, h);
    checkLoop(p, h, "joined");
    [p.scroll removeFromSuperview];
    CHECK(h.window.autorecalculatesKeyViewLoop, "given back");
    CHECK_EQ(h.window.setsOn, 1, "once");
    checkLog({kLeftGaveBack}, "left");

    [h.window.contentView addSubview:p.scroll];
    checkLog({kLeftGaveBack}, "added again: no line");
    showPage(p, h);
    checkLoop(p, h, "joined again");

    Page q = buildPage();
    Host second = hostWindow(q, kPanes[2], true);
    [q.scroll removeFromSuperview];
    [h.window resetCounts];
    [second.window resetCounts];
    g_logLines.clear();
    [second.window.contentView addSubview:p.scroll];
    CHECK(h.window.autorecalculatesKeyViewLoop, "moved to another window: the first's setting back");
    CHECK_EQ(h.window.setsOn, 1, "once");
    CHECK_EQ(second.window.setsOn + second.window.setsOff, 0, "the second untouched until a join");
    checkLog({kLeftGaveBack}, "moved: one line");
    [p.scroll removeFromSuperview];
    checkLog({kLeftGaveBack, kLeftNoHold}, "out of the second, never joined there");
    [second.window close];
    [h.window close];
}

// Hidden, then removed while hidden (both paths): given back once in all,
// and the leaving line says there was nothing to give back. Added back while
// hidden, viewWillAppear's join takes no hold; shown again, joined. Taken
// out of a hidden container: AppKit's unhide on the way out (sent while the
// view is still in the window) joins nothing.
void testKeyLoopHiddenThenLeaving() {
    g_context = "hold: hidden, then removed";
    LogCapture log;
    Page p = buildPage();
    Host h = hostWindow(p, kPanes[1], true, false, true);
    showPage(p, h);
    checkLoop(p, h, "joined");
    h.container.hidden = YES;
    [h.container removeFromSuperview];
    CHECK(h.window.autorecalculatesKeyViewLoop, "given back");
    CHECK_EQ(h.window.setsOn, 1, "once in all");
    checkLog({kHiddenGaveBack, kLeftNoHold}, "hidden, then left");

    [h.window.contentView addSubview:h.container];
    [h.window resetCounts];
    [p.scroll joinWindowKeyViewLoop];
    CHECK_EQ(h.window.recalculations, 0, "added back hidden: a join recalculates nothing");
    CHECK_EQ(h.window.setsOff, 0, "and takes no hold");
    checkLog({kHiddenGaveBack, kLeftNoHold}, "added back hidden: no line");
    h.container.hidden = NO;
    CHECK(!h.window.autorecalculatesKeyViewLoop, "shown again: joined");
    checkLog({kHiddenGaveBack, kLeftNoHold, kShownAgain}, "shown again");
    checkLoop(p, h, "shown again");

    g_context = "hold: taken out of a hidden container";
    g_logLines.clear();
    h.container.hidden = YES;
    CHECK(h.window.autorecalculatesKeyViewLoop, "hidden: given back");
    [h.window resetCounts];
    [p.scroll removeFromSuperview];
    CHECK(h.window.autorecalculatesKeyViewLoop, "still given back");
    CHECK_EQ(h.window.recalculations, 0, "no join on the way out");
    CHECK_EQ(h.window.setsOff, 0, "no hold on the way out");
    CHECK_EQ(h.window.setsOn, 0, "nothing more to give back");
    checkLog({kHiddenGaveBack, kLeftNoHold}, "no 'shown again'");
    [h.window close];
}

// Moved out of a hidden view into a shown one (a host keeping the pages it
// does not show in a hidden holder): AppKit's unhide comes while the view is
// still inside the hidden one, so the join is made at the end of the move.
// Into another hidden view: nothing until that one is shown. Into a shown
// view of another window: joined there, the first window's setting as given
// back at the hide.
void testKeyLoopMovedOutOfHiddenView() {
    g_context = "hold: moved out of a hidden view";
    LogCapture log;
    Page p = buildPage();
    Host h = hostWindow(p, kPanes[1], true, false, true);
    showPage(p, h);
    checkLoop(p, h, "joined");
    const NSRect inContent = NSMakeRect(200, 0, kPanes[1], 800);  // where the container shows it

    h.container.hidden = YES;
    CHECK(h.window.autorecalculatesKeyViewLoop, "hidden: given back");
    [p.scroll setFrame:inContent];  // placed first, so the join sees it where it is shown
    [h.window resetCounts];
    [h.window.contentView addSubview:p.scroll];
    CHECK(!h.window.autorecalculatesKeyViewLoop, "moved into the content view: joined");
    CHECK_EQ(h.window.recalculations, 1, "recalculated once, with the page in place");
    CHECK_EQ(h.window.setsOff, 1, "held once");
    CHECK_EQ(h.window.setsOn, 0, "nothing given back on the way");
    checkLog({kHiddenGaveBack, kShownAgain}, "shown again");
    checkLoop(p, h, "moved into the content view");

    // Into another hidden view, then that view shown.
    g_context = "hold: moved between hidden views";
    g_logLines.clear();
    h.container.hidden = NO;  // empty: nothing for the page
    [p.scroll setFrame:NSMakeRect(0, 0, kPanes[1], 800)];
    [h.container addSubview:p.scroll];  // back into the container, shown
    CHECK(!h.window.autorecalculatesKeyViewLoop, "back into the shown container: still held");
    checkLog({}, "back into the shown container: no line");
    h.container.hidden = YES;
    NSView *holder = [[NSView alloc] initWithFrame:h.container.frame];
    holder.hidden = YES;
    [h.window.contentView addSubview:holder];
    [h.window resetCounts];
    g_logLines.clear();
    [holder addSubview:p.scroll];
    CHECK(h.window.autorecalculatesKeyViewLoop, "into a hidden view: not joined");
    CHECK_EQ(h.window.recalculations + h.window.setsOff + h.window.setsOn, 0, "the window untouched");
    checkLog({}, "into a hidden view: no line");
    holder.hidden = NO;
    CHECK(!h.window.autorecalculatesKeyViewLoop, "that view shown: joined");
    checkLog({kShownAgain}, "that view shown");
    checkLoop(p, h, "that view shown");

    // Into a shown view of another window.
    g_context = "hold: moved out of a hidden view into another window";
    holder.hidden = YES;
    Page q = buildPage();
    Host second = hostWindow(q, kPanes[1], true);
    [q.scroll removeFromSuperview];
    [p.scroll setFrame:inContent];
    [h.window resetCounts];
    [second.window resetCounts];
    g_logLines.clear();
    [second.window.contentView addSubview:p.scroll];
    CHECK(h.window.autorecalculatesKeyViewLoop, "the first window: as given back at the hide");
    CHECK_EQ(h.window.setsOn + h.window.setsOff, 0, "the first window untouched");
    CHECK(!second.window.autorecalculatesKeyViewLoop, "joined in the second window");
    CHECK_EQ(second.window.setsOff, 1, "held once there");
    checkLog({kLeftNoHold, kShownAgain}, "left the first, shown in the second");
    checkLoop(p, second, "shown in the second window");
    [p.scroll removeFromSuperview];
    CHECK(second.window.autorecalculatesKeyViewLoop, "removed: the second's setting back");
    [second.window close];
    [h.window close];
}

// Unhidden outside a window: no join, the window untouched, no line.
void testKeyLoopUnhiddenOutsideWindow() {
    g_context = "hold: unhidden outside a window";
    LogCapture log;
    Page p = buildPage();
    Host h = hostWindow(p, kPanes[1], true);
    showPage(p, h);
    [p.scroll removeFromSuperview];
    g_logLines.clear();
    [h.window resetCounts];
    NSArray<NSView *> *order = p.keyOrder;
    NSView *stale = [[NSView alloc] initWithFrame:NSZeroRect];
    order.lastObject.nextKeyView = stale;  // a join would close the order again
    p.scroll.hidden = YES;
    p.scroll.hidden = NO;
    CHECK(order.lastObject.nextKeyView == stale, "no join");
    CHECK_EQ(h.window.setsOn + h.window.setsOff + h.window.recalculations, 0, "the window untouched");
    CHECK(h.window.autorecalculatesKeyViewLoop, "its setting as given back");
    checkLog({}, "no line");
    [h.window close];
}

// A window whose own setting is off: no path turns it on, and the page's
// order is joined at every showing.
void testKeyLoopHiddenInOwnLoopWindow() {
    g_context = "hold: a window that keeps its own loop";
    LogCapture log;
    Page p = buildPage();
    Host h = hostWindow(p, kPanes[1], true, false, true);
    h.window.autorecalculatesKeyViewLoop = NO;
    [h.window recalculateKeyViewLoop];  // the host's own loop, computed once
    [h.window resetCounts];
    [p.scroll joinWindowKeyViewLoop];
    [p.scroll joinWindowKeyViewLoop];
    checkLoop(p, h, "joined");
    h.container.hidden = YES;
    checkLog({kHiddenNoHold}, "hidden: nothing held");
    h.container.hidden = NO;
    checkLog({kHiddenNoHold, kShownAgain}, "shown again");
    checkLoop(p, h, "container shown again");
    p.scroll.hidden = YES;
    p.scroll.hidden = NO;
    checkLoop(p, h, "scroll view shown again");
    [h.container removeFromSuperview];
    checkLog({kHiddenNoHold, kShownAgain, kHiddenNoHold, kShownAgain, kLeftNoHold}, "left");
    CHECK_EQ(h.window.setsOn, 0, "never turned on");
    CHECK_EQ(h.window.recalculations, 0, "never recalculated by the page");
    CHECK(!h.window.autorecalculatesKeyViewLoop, "still off");
    [h.window close];
}

// A join while hidden: no hold, no recalculation, no link changed; shown,
// joined (one recalculation, one hold).
// Another page added while the hold is on, then the Intake page hidden (a
// host that adds the next page before it hides this one): views added during
// the hold do not mark the window's loop, so giving the hold back
// recalculates it, and Tab reaches that page.
void testKeyLoopAddedBeforeHide() {
    g_context = "hold: another page added, then the page hidden";
    LogCapture log;
    Page p = buildPage();
    Host h = hostWindow(p, kPanes[1], true, false, true);
    showPage(p, h);
    checkLoop(p, h, "joined");
    NSView *other = [[NSView alloc] initWithFrame:h.container.frame];
    NSTextField *otherField = hostField(@"other page", 400);
    [other addSubview:otherField];
    [h.window.contentView addSubview:other];
    [h.window resetCounts];
    h.container.hidden = YES;
    CHECK(h.window.autorecalculatesKeyViewLoop, "hidden: given back");
    CHECK_EQ(h.window.setsOn, 1, "given back once");
    CHECK_EQ(h.window.recalculations, 1, "the loop recalculated when the hold is given back");
    checkLog({kHiddenGaveBack}, "hidden");
    [h.window makeFirstResponder:h.top];
    bool reached = false, intoPage = false;
    for (int i = 0; i < 6; i++) {
        NSView *got = tab(h.window, true);
        reached = reached || got == otherField;
        intoPage = intoPage || (got != nil && [got isDescendantOf:p.scroll]);
    }
    CHECK(reached, "Tab reaches the page added while the hold was on");
    CHECK(!intoPage, "and never the hidden page");
    [h.window makeFirstResponder:nil];
    [other removeFromSuperview];
    h.container.hidden = NO;
    CHECK(!h.window.autorecalculatesKeyViewLoop, "shown again: held again");
    checkLog({kHiddenGaveBack, kShownAgain}, "shown again");
    checkLoop(p, h, "shown again");
    [h.container removeFromSuperview];
    [h.window close];
}

void testKeyLoopJoinWhileHidden() {
    g_context = "hold: join while hidden";
    LogCapture log;
    Page p = buildPage();
    Host h = hostWindow(p, kPanes[1], true, false, true);
    h.container.hidden = YES;
    checkLog({kHiddenNoHold}, "hidden before any join");
    [h.window resetCounts];
    NSArray *links = keyLinks(p, h);
    [p.scroll joinWindowKeyViewLoop];
    [p.scroll joinWindowKeyViewLoop];
    CHECK_EQ(h.window.recalculations, 0, "no recalculation");
    CHECK_EQ(h.window.setsOff, 0, "no hold");
    CHECK(h.window.autorecalculatesKeyViewLoop, "the window recalculates by itself");
    checkArray(keyLinks(p, h), links, "no link changed");
    h.container.hidden = NO;
    CHECK_EQ(h.window.recalculations, 1, "shown: recalculated once");
    CHECK_EQ(h.window.setsOff, 1, "and held");
    checkLog({kHiddenNoHold, kShownAgain}, "shown");
    checkLoop(p, h, "shown");
    [h.container removeFromSuperview];
    [h.window close];
}

}  // namespace

// Closing card 1's disclosure under the field being edited, and the Tab
// order with it closed.
void testDisclosureInTheWindow() {
    g_context = "disclosure in a window";
    Page p = buildPage(true);
    Host h = hostWindow(p, kPanes[1], true);
    PageTestDelegate *delegate = [[PageTestDelegate alloc] init];
    p.cliField.delegate = delegate;
    CHECK([h.window makeFirstResponder:p.cliField], "the field takes the focus");
    [p.cliField.currentEditor insertText:@"/synthetic/tools/intake"];
    p.ownCli.open = NO;
    [h.window layoutIfNeeded];
    CHECK_EQ(delegate.ended, 1, "closing ends the edit once");
    CHECK([p.cliField.stringValue isEqualToString:@"/synthetic/tools/intake"], "with its text");
    CHECK(p.cliField.currentEditor == nil, "no editor left in it");
    NSView *focused = focusedView(h.window);
    CHECK(focused == nil || !focused.isHiddenOrHasHiddenAncestor, "the focus is on nothing hidden");

    [h.window recalculateKeyViewLoop];
    [p.scroll joinWindowKeyViewLoop];
    CHECK(![validOrder(p) containsObject:p.cliField] && ![validOrder(p) containsObject:p.bunField],
          "hidden fields are no stops");
    checkLoop(p, h, "disclosure closed");
    p.ownCli.open = YES;
    [h.window layoutIfNeeded];
    CHECK([validOrder(p) containsObject:p.cliField] && [validOrder(p) containsObject:p.bunField],
          "open: they are again");
    checkLoop(p, h, "disclosure open");
    p.cliField.delegate = nil;
    [p.scroll removeFromSuperview];
    [h.window close];
}

#pragma mark - Setup sections

namespace setup_test {

using namespace intake;

const std::string kHome = "/Users/x";
const std::string kRules = "/Volumes/music/fixture-library/rules";
const std::string kLongRules = "/Volumes/music/fixture-library/a-share-with-a-long-name/and-a-deeper-folder/rules";

CliVersionInfo setupCli() {
    CliVersionInfo info;
    info.cli = "0.6.0";
    info.hasCommands = true;
    info.commands = {"scan", "status", "income", "version", "init", "bootstrap", "doctor"};
    info.hasFeatures = true;
    info.features = {"bootstrap-safe"};
    return info;
}

RulesCardInput base() {
    RulesCardInput in;
    in.loaderState = LoaderState::Ready;
    in.cliInfo = setupCli();
    in.useBundledCli = true;
    in.savedRulesDir = kRules;
    in.maps = {true, true, true};
    in.home = kHome;
    return in;
}

RulesCardInput noRules(bool hasPath, const std::string &path, bool exists, std::vector<std::string> found) {
    RulesCardInput in = base();
    in.loaderState = LoaderState::Inert;
    CliError e;
    e.code = "E_NO_RULES";
    e.msg = "no income folders configured";
    e.hasPath = hasPath;
    e.path = path;
    e.noRules = NoRulesMembers{exists, std::move(found)};
    in.rulesError = e;
    return in;
}

struct Row {
    int number;
    RulesCardInput input;
    NSString *button;  // nil: none
    const char *label;
};

std::vector<Row> rows() {
    std::vector<Row> out;
    RulesCardInput busy = base();
    busy.setupBusy = true;
    busy.setupBusyText = "Writing the rules to " + kLongRules + "…";
    out.push_back({2, busy, nil, ""});
    RulesCardInput found = base();
    found.useBundledCli = false;
    found.rulesFound = FileProbe::Present;
    out.push_back({4, found, nil, ""});
    RulesCardInput notSetUp = base();
    notSetUp.useBundledCli = false;
    notSetUp.rulesFound = FileProbe::Missing;
    out.push_back({5, notSetUp, @"Set Up…", kSetUpButtonLabel});
    out.push_back({8, noRules(false, "", false, {}), @"Set Up…", kSetUpButtonLabel});
    out.push_back({9, noRules(true, kLongRules, false, {}), @"Set Up…", kSetUpButtonLabel});
    out.push_back({11, noRules(true, kLongRules, true, {"income.yaml"}), @"Show in Finder", kShowRulesButtonLabel});
    RulesCardInput noMaps = base();
    noMaps.maps = {true, false, false};
    out.push_back({14, noMaps, @"Build Maps…", kBuildMapsButtonLabel});
    return out;
}

CGFloat cardHeight(Page &p, int card) {
    return NSHeight(p.page.cards[card].box.frame);
}

} // namespace setup_test

// Card 2's section in the rows the design lists, at one column (302) and
// at two: the texts, the button and its label, the text's wrap width beside
// the button, nothing clipped or past the card, the cards where the layout
// puts them. Rows 1 and 16: hidden, card 2 as tall as before it showed.
void testRulesSection() {
    using namespace setup_test;
    Page p = buildPage();
    setPane(p, kPanes[0]);
    const CGFloat bare = cardHeight(p, kRulesCard);
    CHECK(p.rulesSetup.row.hidden, "hidden at first");
    CHECK([p.rulesSetup.text.accessibilityLabel isEqualToString:@"Rules setup"], "the text's label");
    CHECK([p.requirements.summary.accessibilityLabel isEqualToString:@"Requirements"], "the line's label");
    CHECK(p.rulesSetup.hint.hidden, "its hint too");

    for (const Row &row : rows()) {
        const RulesCardState state = rulesCardState(row.input);
        for (size_t k = 0; k < 2; k++) {
            const std::string what = "row " + std::to_string(row.number) + ", " + std::to_string(kPaneColumns[k]) +
                                     " column(s)";
            g_context = "rules section: " + what;
            setPane(p, kPanes[k]);
            [p.rulesSetup show:state];
            layOut(p);
            CHECK(!p.rulesSetup.row.hidden, "shown");
            CHECK([p.rulesSetup.text.stringValue isEqualToString:@(state.text.c_str())], "the state's text");
            CHECK([p.rulesSetup.hint.stringValue isEqualToString:@(state.hint.c_str())], "the state's hint");
            CHECK(p.rulesSetup.hint.hidden == state.hint.empty(), "the hint hidden only when empty");
            NSButton *button = p.rulesSetup.button;
            if (row.button == nil) {
                CHECK(button.hidden, "no button");
                CHECK_FLOAT_EQ(p.rulesSetup.text.wrapWidth, kInnerWidth, "the text as wide as the card");
            } else {
                CHECK(!button.hidden, "the button shown");
                CHECK([button.title isEqualToString:row.button], ("button " + std::string(row.button.UTF8String)).c_str());
                CHECK([button.accessibilityLabel isEqualToString:@(row.label)], "its accessibility label");
                const CGFloat beside = kInnerWidth - std::ceil(button.intrinsicContentSize.width) - 8;
                CHECK_FLOAT_EQ(p.rulesSetup.text.wrapWidth, beside, "the text wraps beside the button");
                const NSRect text = [p.page convertRect:p.rulesSetup.text.frame fromView:p.rulesSetup.text.superview];
                const NSRect b = [p.page convertRect:[button alignmentRectForFrame:button.frame]
                                            fromView:button.superview];
                CHECK(NSMaxX(text) <= NSMinX(b) + kTol, "the text left of the button");
                const NSRect card = p.page.cards[kRulesCard].box.frame;
                CHECK_FLOAT_EQ(NSMaxX(b), NSMaxX(card) - 14, "the button at the card's right edge");
            }
            if (row.number == 9 || row.number == 11) {
                CHECK(NSHeight(p.rulesSetup.text.frame) > 20, "a long path wraps");
            }
            CHECK(cardHeight(p, kRulesCard) > bare, "card 2 grew");
            checkPlacement(p, kPaneColumns[k], what);
        }
    }

    g_context = "rules section: rows 1 and 16";
    setPane(p, kPanes[0]);
    RulesCardInput stopped = base();
    stopped.loaderState = LoaderState::Stopped;
    for (const RulesCardInput &in : {stopped, base()}) {
        const RulesCardState state = rulesCardState(in);
        CHECK(state.kind == RulesCardKind::Hidden, "hidden state");
        [p.rulesSetup show:state];
        layOut(p);
        CHECK(p.rulesSetup.row.hidden, "the row hidden");
        CHECK(p.rulesSetup.hint.hidden, "the hint hidden");
        CHECK_FLOAT_EQ(cardHeight(p, kRulesCard), bare, "card 2 as tall as without the section");
        checkPlacement(p, 1, "hidden");
    }
}

// Card 1's Requirements in each state.
void testRequirementsSection() {
    using namespace setup_test;
    Page p = buildPage();
    setPane(p, kPanes[0]);
    IntakePrefsRequirementsSection *r = p.requirements;
    g_context = "requirements: at first";
    CHECK([r.heading.stringValue isEqualToString:@"Requirements"], "the heading");
    CHECK([r.button.title isEqualToString:@"Check Again"], "Check Again");
    CHECK([r.button.accessibilityLabel isEqualToString:@(kCheckRequirementsButtonLabel)], "its label");
    CHECK([r.summary.stringValue isEqualToString:@(kDoctorNoCliText)], "not checked without a CLI");
    CHECK(r.button.hidden, "no button without a CLI");
    CHECK(r.details.hidden, "no details");

    std::vector<DoctorFinding> allFound = {
        {"bun", DoctorState::Found, "bun", "1.2.0 at /opt/homebrew/bin/bun"},
        {"ffprobe", DoctorState::Found, "ffprobe", "7.1 at /opt/homebrew/bin/ffprobe"},
    };
    std::vector<DoctorFinding> missing = {
        {"bun", DoctorState::Found, "bun", "1.2.0 at /opt/homebrew/bin/bun"},
        {"ffprobe", DoctorState::Missing, "ffprobe", "Not found. Install it with: brew install ffmpeg"},
        {"metaflac", DoctorState::Problem, "metaflac", "Found at /usr/local/bin/metaflac but it did not answer "
                                                       "--version; reinstall it with: brew reinstall flac"},
    };
    const std::string error = "doctor timed out after 30 s while checking the programs Intake runs";

    struct State {
        const char *name;
        void (^apply)(void);
        NSString *summary;
        bool button;
        bool buttonEnabled;
        bool details;
        NSColor *color;
    };
    const State states[] = {
        {"not listed", ^{ [r showNotRun:@(kDoctorNotListedText)]; }, @(kDoctorNotListedText), false, true, false,
         [NSColor secondaryLabelColor]},
        {"running", ^{ [r showRunning]; }, @(kDoctorRunningText), true, false, false, [NSColor secondaryLabelColor]},
        {"all found", ^{ [r showFindings:allFound]; }, @(doctorSummaryLine(allFound).c_str()), true, true, false,
         [NSColor secondaryLabelColor]},
        {"missing", ^{ [r showFindings:missing]; }, @(doctorSummaryLine(missing).c_str()), true, true, true,
         [NSColor systemOrangeColor]},
        {"failed", ^{ [r showError:error]; }, @(doctorFailedCardText(error).c_str()), true, true, false,
         [NSColor systemRedColor]},
        {"no CLI", ^{ [r showNotRun:@(kDoctorNoCliText)]; }, @(kDoctorNoCliText), false, true, false,
         [NSColor secondaryLabelColor]},
    };
    for (const State &st : states) {
        for (size_t k = 0; k < 2; k++) {
            const std::string what = std::string(st.name) + ", " + std::to_string(kPaneColumns[k]) + " column(s)";
            g_context = "requirements: " + what;
            setPane(p, kPanes[k]);
            st.apply();
            layOut(p);
            CHECK([r.summary.stringValue isEqualToString:st.summary], "the line");
            CHECK(r.summary.textColor == st.color, "its colour");
            CHECK(r.button.hidden == !st.button, "Check Again shown or not");
            CHECK(r.button.enabled == st.buttonEnabled, "Check Again enabled or not");
            CHECK(r.details.hidden == !st.details, "the details shown or not");
            if (st.details) {
                NSArray<NSString *> *lines = [r.details.stringValue componentsSeparatedByString:@"\n"];
                CHECK_EQ((int)lines.count, 2, "one line per missing program");
                CHECK([lines[0] hasPrefix:@"Not found"], "the first's detail");
                CHECK(NSHeight(r.details.frame) > 40, "the details wrap");
            }
            checkPlacement(p, kPaneColumns[k], what);
        }
    }
    g_context = "requirements: summary text";
    CHECK([@(doctorSummaryLine(allFound).c_str()) isEqualToString:@"All found."], "All found.");
}

// Both setup buttons in the Tab order when they show, after their card's
// controls; skipped while hidden.
void testSetupButtonsInTheLoop() {
    using namespace setup_test;
    for (bool shown : {true, false}) {
        const std::string what = shown ? "buttons shown" : "buttons hidden";
        g_context = "setup buttons: " + what;
        Page p = buildPage(false);
        Host h = hostWindow(p, kPanes[1], true);
        if (shown) {
            [p.requirements showFindings:{{"bun", DoctorState::Found, "bun", "1.2.0"}}];
            RulesCardInput in = base();
            in.maps = {true, false, false};
            [p.rulesSetup show:rulesCardState(in)];
        }
        [h.window layoutIfNeeded];
        [p.scroll joinWindowKeyViewLoop];
        checkLoop(p, h, what);
        NSArray<NSView *> *valid = validOrder(p);
        const NSUInteger check = [valid indexOfObject:p.requirements.button];
        const NSUInteger build = [valid indexOfObject:p.rulesSetup.button];
        if (shown) {
            CHECK(check != NSNotFound && valid[check - 1] == p.bundledCheckbox, "Check Again after the checkbox");
            CHECK(check != NSNotFound && valid[check + 1] == p.ownCli.button, "then the disclosure");
            CHECK(build != NSNotFound && valid[build - 2] == p.rulesField &&
                      [valid[build - 1] isKindOfClass:[NSButton class]] &&
                      [((NSButton *)valid[build - 1]).title isEqualToString:@"Browse…"],
                  "Build Maps after the rules folder's Browse");
            CHECK(build != NSNotFound && [((NSButton *)valid[build]).title isEqualToString:@"Build Maps…"],
                  "Build Maps shown");
        } else {
            CHECK(check == NSNotFound, "Check Again skipped");
            CHECK(build == NSNotFound, "the section's button skipped");
        }
        [p.scroll removeFromSuperview];
        [h.window close];
    }
}

// The page re-reads for the flow's notification object only: at once while
// shown, once when shown again after a change while hidden.
void testSettingsWatch() {
    g_context = "settings watch";
    NSString *const name = @"IntakePrefsTestSettingsDidChange";
    NSObject *flow = [[NSObject alloc] init];
    __block int rereads = 0;
    IntakePrefsSettingsWatch *watch = [[IntakePrefsSettingsWatch alloc] initWithName:name
                                                                              object:flow
                                                                              reread:^{
                                                                                  rereads++;
                                                                              }];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    CHECK(!watch.pageShown, "starts hidden");
    watch.pageShown = YES;
    [center postNotificationName:name object:nil];
    CHECK_EQ(rereads, 0, "the page's own post (no object): nothing");
    [center postNotificationName:name object:[[NSObject alloc] init]];
    CHECK_EQ(rereads, 0, "another object: nothing");
    [center postNotificationName:name object:flow];
    CHECK_EQ(rereads, 1, "the flow's: at once while shown");
    CHECK(!watch.pending, "nothing pending");

    watch.pageShown = NO;
    [center postNotificationName:name object:flow];
    [center postNotificationName:name object:flow];
    CHECK_EQ(rereads, 1, "hidden: not yet");
    CHECK(watch.pending, "remembered");
    watch.pageShown = YES;
    CHECK_EQ(rereads, 2, "shown again: once");
    CHECK(!watch.pending, "no longer pending");
    watch.pageShown = NO;
    watch.pageShown = YES;
    CHECK_EQ(rereads, 2, "shown again without a change: nothing");
    watch = nil;
    [center postNotificationName:name object:flow];
    CHECK_EQ(rereads, 2, "gone: no observer left");
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testColumnsAtCoordinatorPanes();
        testHysteresis();
        testSwitchMovesWholeCards();
        testFieldEditorSurvivesSwitch();
        testReflowOneTrigger();
        testShareHintAtEveryCount();
        testKeyViewChain();
        testNoConstraintsToTheScrollView();
        testEmptyResultLine();
        testDisclosureReflow();
        testKeyLoopInTheWindow();
        testDisclosureInTheWindow();
        testKeyLoopFallbacks();
        testKeyLoopHiddenContainer();
        testKeyLoopHiddenScrollView();
        testKeyLoopLeavingWindow();
        testKeyLoopHiddenThenLeaving();
        testKeyLoopMovedOutOfHiddenView();
        testKeyLoopUnhiddenOutsideWindow();
        testKeyLoopHiddenInOwnLoopWindow();
        testKeyLoopJoinWhileHidden();
        testKeyLoopAddedBeforeHide();
        testRulesSection();
        testRequirementsSection();
        testSetupButtonsInTheLoop();
        testSettingsWatch();
    }
    TEST_MAIN_END();
}
