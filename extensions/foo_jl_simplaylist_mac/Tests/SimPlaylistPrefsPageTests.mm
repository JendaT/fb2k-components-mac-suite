//
//  SimPlaylistPrefsPageTests.mm
//  foo_simplaylist_mac
//
//  The Preferences pages in cards (UI/SimPlaylistPrefsPage.h, p9-design P9-4), laid out offscreen with no window around a
//  stub target that answers every action (the gate's refresh alone in a borderless window, never ordered in). SimPlaylist's page: every row of Core/PrefsControls.h has exactly one control
//  with its id, of its kind, whose action reaches the target; the other ids are there once; no two shown controls overlap
//  and no two cards, every control lies inside a card and everything inside the 660 pt page, in both states of the
//  spacing slot; the cards are where the design puts them, in reading order, Display Style holding List's group headers,
//  the column header and the panel's settings after the style's own (P10-1, D339); each style enables the settings it
//  reads and disables the others, moving and hiding nothing; the page is as tall as the taller column plus kMargin; each
//  (?) button holds its text, shown whole in its popover (the Keep playing one today's, unchanged; the
//  group pattern's with its warning sign, D339); the spacing slot shows Album spacing for Inline and Group header spacing
//  otherwise, in one frame. The group pattern block (P9-6): under the header pattern's
//  line, the box with its action and (?), the field indented under it with PR #26's pattern as its placeholder, its line,
//  the warning box with its lead and text, then the subgroup pattern. -layoutReport fails a page with a control moved onto
//  another or out of its card. Each card's labels fit (P9-Q): the library sort note shows whole, and every text a pattern's
//  line can show but a preview (each field note of Core/PatternWarnings.h, each typo warning, the library note) fits in
//  each line; the report counts a label cut at its last line, a one-line label too narrow and a hint too low, and counts a
//  preview longer than its line apart. The Custom Columns page: one card, the table 592 by 300 with its columns, the +/- under its
//  bottom-left corner. Try JL Shell (P9-10): full width under both columns, the page's last card, its (?) the design's
//  text with the way back by hand; for every mode of the trial, with jl_shell resolving or not, after each of this page's
//  own actions, with no gate, a gate of its own height or one that sizes itself, and with a long profile path, its
//  controls fit inside it (no overlap, nothing outside, no text cut), its lines and buttons are the row's in order, each
//  button's action reaches the target, and laying it out again moves no other card; once the page is in a window it asks
//  the gate to refresh, and so on a gate laid onto a page in one (P9-L). Light and dark renders of both pages,
//  and of the card in some modes, go to the test build folder as PNGs, for eyes only (no pixel goldens: system fonts
//  vary). Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistPrefsPage.mm src/UI/SimPlaylistPrefsCards.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistPrefsCards.h"
#import "../src/UI/SimPlaylistPrefsPage.h"
#include "../src/Core/ConfigDefaults.h"
#include "../src/Core/DisplayStyle.h"
#include "../src/Core/PatternWarnings.h"
#include "../src/Core/PrefsControls.h"
#include "../src/Core/PrefsText.h"
#import "TestHarness.h"

#include <algorithm>
#include <cmath>
#include <string>

using namespace simplaylist::prefs_cards;
namespace prefs_text = simplaylist::prefs_text;

// The controllers' stand-in: answers every action of both pages and records each by its selector.
@interface PrefsPageTestTarget : NSObject <NSTextFieldDelegate, SimPlaylistPrefsPageActions, SimPlaylistCustomColumnsPageActions>
@property (nonatomic, readonly) NSMutableArray<NSString *> *calls;
@end

@implementation PrefsPageTestTarget
- (instancetype)init {
    self = [super init];
    if (self) _calls = [NSMutableArray array];
    return self;
}
#define RECORD(name) \
    -(void)name : (id)sender { [_calls addObject:NSStringFromSelector(_cmd)]; }
RECORD(showComponentInfo)
RECORD(presetChanged)
RECORD(groupPatternEnabledChanged)
RECORD(showFirstSubgroupChanged)
RECORD(hideSingleSubgroupChanged)
RECORD(headerStyleChanged)
RECORD(groupHeaderSpacingChanged)
RECORD(inlineAlbumSpacingChanged)
RECORD(showGroupDurationChanged)
RECORD(headerSizeChanged)
RECORD(headerAccentChanged)
RECORD(albumArtSizeChanged)
RECORD(clearArtCache)
RECORD(displayStyleChanged)
RECORD(rowsGroupHeadersChanged)
RECORD(gridTileSizeChanged)
RECORD(glassBackgroundChanged)
RECORD(showWelcomeSheet)
RECORD(displaySizeChanged)
RECORD(nowPlayingShadingChanged)
RECORD(dimParenthesesChanged)
RECORD(queueDisplayStyleChanged)
RECORD(preserveQueueChanged)
RECORD(keepPlayingPlaylistChanged)
RECORD(sortLibrarySelectionChanged)
RECORD(finderOpenBehaviorChanged)
RECORD(dragToFinderMoveChanged)
RECORD(debugRenderingChanged)
RECORD(copyLayoutLine)
RECORD(switchToShell)
RECORD(backToMyLayout)
RECORD(showSavedLayout)
RECORD(showShellFolder)
RECORD(restartForShell)
RECORD(addRemoveClicked)
#undef RECORD
@end

// A gate that sizes itself as jl_dependency's JLDependencyGate does: its preferredHeight at the width it was given.
// It counts its moves between superviews: the real gate's timer stops whenever it leaves its window. And it records each
// refresh the page asks once it is in a window, as the controller's gate answers with its manager's refresh (P9-L), and
// whether it had its window then.
@interface ShellGateStandIn : NSView <SimPlaylistPrefsSizedView>
@property (nonatomic) CGFloat height;
@property (nonatomic) CGFloat widthAsked;
@property (nonatomic) int moves;
@property (nonatomic) int refreshes;
@property (nonatomic) int refreshesWithoutWindow;
@end

@implementation ShellGateStandIn
- (CGFloat)preferredHeight {
    _widthAsked = NSWidth(self.frame);
    return _height;
}
- (void)viewDidMoveToSuperview {
    [super viewDidMoveToSuperview];
    _moves++;
}
- (void)refreshInWindow {
    _refreshes++;
    if (!self.window) _refreshesWithoutWindow++;
}
@end

namespace {

std::string g_outDir = ".";

NSString *ns(const char *text) {
    return [NSString stringWithUTF8String:text];
}

void collect(NSView *view, NSString *identifier, NSMutableArray<NSView *> *found) {
    for (NSView *sub in view.subviews) {
        if ([sub.identifier isEqualToString:identifier]) [found addObject:sub];
        collect(sub, identifier, found);
    }
}

NSArray<NSView *> *viewsWithIdentifier(NSView *page, NSString *identifier) {
    NSMutableArray<NSView *> *found = [NSMutableArray array];
    collect(page, identifier, found);
    return found;
}

NSTextField *findLabel(NSView *view, NSString *text) {
    for (NSView *sub in view.subviews) {
        if ([sub isKindOfClass:[NSTextField class]] && [((NSTextField *)sub).stringValue isEqualToString:text]) {
            return (NSTextField *)sub;
        }
        if (NSTextField *found = findLabel(sub, text)) return found;
    }
    return nil;
}

NSTextField *popoverLabel(NSButton *button) {
    NSPopover *popover = [SimPlaylistPrefsCards helpPopoverForButton:button];
    for (NSView *sub in popover.contentViewController.view.subviews) {
        if ([sub isKindOfClass:[NSTextField class]]) return (NSTextField *)sub;
    }
    return nil;
}

NSString *popoverText(NSButton *button) {
    return popoverLabel(button).stringValue;
}

// Whether a (?) popover shows its whole text: its label as tall as the text wrapped at the label's width, and inside the
// popover's view (D339: the group pattern's text carries a warning sign, drawn from the emoji font).
bool popoverFits(NSButton *button) {
    NSTextField *label = popoverLabel(button);
    if (!label) return false;
    const NSRect frame = label.frame;
    const CGFloat whole = [label.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(frame), 10000)].height;
    const NSRect content = label.superview.bounds;
    return whole <= NSHeight(frame) + 0.5 && NSMinY(frame) >= 0 && NSMaxY(frame) <= NSHeight(content) + 0.001 &&
           NSMaxX(frame) <= NSWidth(content) + 0.001;
}

bool inside(NSRect outer, NSRect inner) {
    return NSMinX(inner) >= NSMinX(outer) - 0.001 && NSMinY(inner) >= NSMinY(outer) - 0.001 &&
           NSMaxX(inner) <= NSMaxX(outer) + 0.001 && NSMaxY(inner) <= NSMaxY(outer) + 0.001;
}

// The card holding a label with that text (a card title shows in capitals).
NSBox *cardOf(NSArray<NSBox *> *cards, NSView *view) {
    for (NSBox *card in cards) {
        if (view && inside(card.frame, view.frame)) return card;
    }
    return nil;
}

NSBox *cardTitled(NSView *page, NSArray<NSBox *> *cards, const char *title) {
    return cardOf(cards, findLabel(page, ns(title).uppercaseString));
}

// The page drawn as a window would show it, background included, under an appearance.
NSBitmapImageRep *render(NSView *page, NSAppearanceName name) {
    page.appearance = [NSAppearance appearanceNamed:name];
    const NSRect bounds = page.bounds;
    NSBitmapImageRep *rep = [page bitmapImageRepForCachingDisplayInRect:bounds];
    NSGraphicsContext *context = rep ? [NSGraphicsContext graphicsContextWithBitmapImageRep:rep] : nil;
    if (!context) return nil;
    [page.appearance performAsCurrentDrawingAppearance:^{
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = context;
        [[NSColor windowBackgroundColor] setFill];
        NSRectFill(bounds);
        [NSGraphicsContext restoreGraphicsState];
        [page displayRectIgnoringOpacity:bounds inContext:context];
    }];
    return rep;
}

bool writePNG(NSBitmapImageRep *rep, const char *name) {
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    const std::string path = g_outDir + "/" + name;
    return png.length > 0 && [png writeToFile:@(path.c_str()) atomically:YES];
}

// How many sampled pixels differ between two renders of the same size.
int differingSamples(NSBitmapImageRep *a, NSBitmapImageRep *b) {
    if (a.pixelsWide != b.pixelsWide || a.pixelsHigh != b.pixelsHigh) return -1;
    int differ = 0;
    for (NSInteger y = 0; y < a.pixelsHigh; y += 7) {
        for (NSInteger x = 0; x < a.pixelsWide; x += 7) {
            NSUInteger pa[4] = {0}, pb[4] = {0};
            [a getPixel:pa atX:x y:y];
            [b getPixel:pb atX:x y:y];
            if (pa[0] != pb[0] || pa[1] != pb[1] || pa[2] != pb[2]) differ++;
        }
    }
    return differ;
}

void checkMainPage() {
    PrefsPageTestTarget *target = [[PrefsPageTestTarget alloc] init];
    NSView *page = [SimPlaylistPrefsPage newPage];
    CHECK(page.isFlipped, "a flipped page");
    SimPlaylistPrefsControls *c = [SimPlaylistPrefsPage buildInto:page target:target];
    [page layoutSubtreeIfNeeded];

    g_context = "the controls by id";
    for (const simplaylist::PrefsControl &row : simplaylist::kPrefsControls) {
        NSArray<NSView *> *found = viewsWithIdentifier(page, ns(row.id));
        CHECK_EQ(found.count, 1u, row.id);
        if (found.count != 1) continue;
        NSControl *control = (NSControl *)found[0];
        switch (row.kind) {
            case simplaylist::PrefsControl::Kind::Popup:
                CHECK([control isKindOfClass:[NSPopUpButton class]], "a pop-up");
                CHECK(((NSPopUpButton *)control).numberOfItems >= 2, "with items");
                break;
            case simplaylist::PrefsControl::Kind::Checkbox: {
                NSButton *checkbox = [control isKindOfClass:[NSButton class]] ? (NSButton *)control : nil;
                CHECK(checkbox != nil && checkbox.allowsMixedState == NO && checkbox.title.length > 0, "a checkbox");
                break;
            }
            case simplaylist::PrefsControl::Kind::Slider:
                CHECK([control isKindOfClass:[NSSlider class]], "a slider");
                CHECK(((NSSlider *)control).minValue == 40 && ((NSSlider *)control).maxValue == 300, "40-300");
                break;
        }
        CHECK(control.target == target && control.action != nil, "the target's action");
        const NSUInteger calls = target.calls.count;
        CHECK([NSApp sendAction:control.action to:control.target from:control], "the action reaches the target");
        CHECK_EQ(target.calls.count, calls + 1, "one call");
    }
    for (NSString *other in @[SimPlaylistPrefsPresetId, SimPlaylistPrefsHeaderPatternId, SimPlaylistPrefsGroupPatternCheckboxId,
                              SimPlaylistPrefsGroupPatternId, SimPlaylistPrefsSubgroupPatternId, SimPlaylistPrefsLibrarySortPatternId,
                              SimPlaylistPrefsClearArtCacheId, SimPlaylistPrefsWelcomeSheetId,
                              SimPlaylistPrefsLayoutLinePlaylistId, SimPlaylistPrefsCopyLineId]) {
        CHECK_EQ(viewsWithIdentifier(page, other).count, 1u, other.UTF8String);
    }
    CHECK([c viewWithIdentifier:@"display_size"] == c.displaySizePopup, "viewWithIdentifier: finds it");
    CHECK([c viewWithIdentifier:@"no_such_id"] == nil, "and nil for none");
    CHECK(c.headerPatternField.delegate == target && c.librarySortPatternField.delegate == target,
          "the fields' delegate is the target");
    CHECK([c.headerPatternField.placeholderString isEqualToString:ns(prefs_text::kHeaderPatternPlaceholder)],
          "the header placeholder");
    CHECK([c.subgroupPatternField.placeholderString isEqualToString:ns(prefs_text::kSubgroupPatternPlaceholder)],
          "the subgroup placeholder");
    CHECK([c.librarySortPatternField.placeholderString
              isEqualToString:ns(simplaylist_config::kDefaultLibrarySelectionSortPattern)],
          "the library field's placeholder is the default pattern");
    CHECK_EQ(c.headerStylePopup.numberOfItems, 4, "four header displays");
    CHECK([[c.headerStylePopup itemTitleAtIndex:2] isEqualToString:@"Inline (no header row)"], "Inline at 2");
    CHECK([c.inlineAlbumSpacingPopup.toolTip isEqualToString:ns(prefs_text::kAlbumSpacingTooltip)],
          "album spacing keeps its tooltip");
    CHECK([c.clearArtCacheButton.toolTip isEqualToString:ns(prefs_text::kCoverCacheHint)], "[Clear] keeps its tooltip");
    CHECK(findLabel(page, ns(prefs_text::kCoverCacheHint)) != nil, "and shows it as a hint");
    CHECK(findLabel(page, ns(prefs_text::kLayoutLinesNote)) != nil, "the fixed Layout Lines note");
    CHECK(findLabel(page, @"80 px") == nil, "no initial 80 px");
    CHECK(c.layoutLinePlaylistPopup.numberOfItems == 0, "the playlists are the controller's");

    g_context = "the group pattern block (P9-6)";
    {
        NSButton *box = c.groupPatternCheckbox;
        CHECK([viewsWithIdentifier(page, SimPlaylistPrefsGroupPatternCheckboxId).firstObject isEqual:box], "the box by its id");
        CHECK([box.title isEqualToString:ns(prefs_text::kGroupPatternCheckbox)], "its title");
        CHECK(box.allowsMixedState == NO && box.state == NSControlStateValueOff, "a checkbox, off until the controller loads it");
        CHECK(box.target == target && box.action == @selector(groupPatternEnabledChanged:), "its action");
        const NSUInteger calls = target.calls.count;
        CHECK([NSApp sendAction:box.action to:box.target from:box], "the action reaches the target");
        CHECK(target.calls.count == calls + 1 && [target.calls.lastObject isEqualToString:@"groupPatternEnabledChanged:"],
              "groupPatternEnabledChanged:, once");
        CHECK(std::ceil([box.cell cellSize].width) <= NSWidth(box.frame) + 0.5, "its title on one line");

        NSTextField *field = c.groupPatternField;
        CHECK([viewsWithIdentifier(page, SimPlaylistPrefsGroupPatternId).firstObject isEqual:field], "the field by its id");
        CHECK(field.editable && field.delegate == target, "an editable field, its delegate the target");
        CHECK([field.placeholderString isEqualToString:ns(prefs_text::kGroupPatternPlaceholder)],
              "PR #26's pattern as its placeholder");
        CHECK_DOUBLE_EQ(NSMinX(field.frame), NSMinX(box.frame) + kHintIndent, "indented under the box");
        CHECK_DOUBLE_EQ(NSMaxX(field.frame), NSMaxX(c.headerPatternField.frame), "to the card's inner edge");
        CHECK(NSMinY(box.frame) >= NSMaxY(c.headerPatternLine.frame) + kRowGap - 0.001, "under the header pattern's line");
        CHECK(NSMinY(field.frame) >= NSMaxY(box.frame), "the field under the box");

        NSTextField *line = c.groupPatternLine;
        CHECK(NSMinX(line.frame) == NSMinX(field.frame) && NSWidth(line.frame) == NSWidth(field.frame), "its line, as wide");
        CHECK(NSMinY(line.frame) >= NSMaxY(field.frame), "under the field");
        CHECK(line.maximumNumberOfLines >= 2 && line.stringValue.length == 0, "two lines or more, empty until the controller sets it");

        NSTextField *subgroup = findLabel(page, ns(prefs_text::kSubgroupPatternHeading));
        CHECK(subgroup != nil && NSMinY(subgroup.frame) >= NSMaxY(line.frame) + kRowGap - 0.001 &&
                  NSMinY(subgroup.frame) < NSMaxY(line.frame) + kRowGap + 10,
              "the subgroup pattern right after the line: no warning box between, its advice is in the (?) text");
        NSBox *grouping = cardTitled(page, c.cards, prefs_text::kGroupingCard);
        CHECK(grouping != nil && cardOf(c.cards, box) == grouping && cardOf(c.cards, field) == grouping &&
                  cardOf(c.cards, line) == grouping,
              "all of it in Grouping");
    }

    g_context = "the cards";
    CHECK_EQ(c.cards.count, 7u, "seven cards: six in the columns, Try JL Shell under them");
    struct Placed {
        const char *title;
        CGFloat x;
    };
    const CGFloat right = kMargin + kColumnWidth + kColumnGap;
    const Placed placed[] = {
        {prefs_text::kGroupingCard, kMargin},   {prefs_text::kDisplayStyleCard, kMargin},
        {prefs_text::kTrackLinesCard, right},   {prefs_text::kBehaviorCard, right},
        {prefs_text::kAlbumArtCard, right},     {prefs_text::kLayoutLinesCard, right},
    };
    NSBox *previous = nil;
    for (const Placed &p : placed) {
        NSBox *card = cardTitled(page, c.cards, p.title);
        CHECK(card != nil, p.title);
        if (!card) continue;
        CHECK_DOUBLE_EQ(NSMinX(card.frame), p.x, "in its column");
        CHECK_DOUBLE_EQ(NSWidth(card.frame), kColumnWidth, "302 wide");
        CHECK(card.boxType == NSBoxCustom && card.cornerRadius == 8, "a card");
        if (previous && NSMinX(previous.frame) == NSMinX(card.frame)) {
            CHECK_DOUBLE_EQ(NSMinY(card.frame), NSMaxY(previous.frame) + kCardGap, "under the one before, kCardGap down");
        } else {
            CHECK_DOUBLE_EQ(NSMinY(card.frame), 42.0, "a column's first card under the title row");
        }
        printf("    %s: %.0f pt at x %.0f\n", p.title, NSHeight(card.frame), NSMinX(card.frame));
        previous = card;
    }
    CHECK(findLabel(page, @"HEADERS AND GROUPS") == nil, "no Headers and Groups card (P10-1)");
    {
        // Display Style, top to bottom: the style and Rows' and Grid's options, List's group headers, the column header,
        // then the panel's glass background and the welcome sheet at the card's end.
        NSBox *style = cardTitled(page, c.cards, prefs_text::kDisplayStyleCard);
        NSTextField *groupHeaders = findLabel(page, ns(prefs_text::kGroupHeadersSubsection));
        NSTextField *columnHeader = findLabel(page, ns(prefs_text::kColumnHeaderSubsection));
        NSTextField *panel = findLabel(page, ns(prefs_text::kPanelSubsection));
        NSView *order[] = {
            c.displayStylePopup, c.rowsGroupHeadersPopup, c.gridTileSizePopup,           // the style
            groupHeaders, c.headerDisplayHeading, c.headerStylePopup, c.groupHeaderSpacingPopup,
            c.showGroupDurationCheckbox,                                                 // List's group headers
            columnHeader, c.headerSizePopup, c.headerAccentPopup,                        // the column header
            panel, c.glassBackgroundCheckbox, c.welcomeSheetButton,                      // the panel
        };
        bool all = style != nil, ordered = true;
        for (size_t i = 0; i < std::size(order); i++) {
            all = all && order[i] != nil && cardOf(c.cards, order[i]) == style;
            if (i == 0 || !order[i] || !order[i - 1]) continue;
            ordered = ordered && NSMinY(order[i].frame) >= NSMaxY(order[i - 1].frame) - 0.001;
        }
        CHECK(all, "each in Display Style");
        CHECK(ordered, "in that order, top to bottom");
        CHECK(cardOf(c.cards, c.inlineAlbumSpacingPopup) == style && cardOf(c.cards, c.albumSpacingHeading) == style,
              "the spacing slot's other pair too");
        CHECK([c.headerDisplayHeading.stringValue isEqualToString:ns(prefs_text::kHeaderDisplayHeading)],
              "Header display's heading");
        CHECK(findLabel(page, ns(prefs_text::kDisplayStyleHint)) != nil &&
                  findLabel(page, ns(prefs_text::kHeaderDisplayHint)) != nil,
              "both hints shown");
        CHECK(NSMaxY(c.welcomeSheetButton.frame) + kCardPad <= NSMaxY(style.frame) + 0.001 &&
                  NSMaxY(c.welcomeSheetButton.frame) + kCardPad + 1 >= NSMaxY(style.frame),
              "the Welcome Sheet button at the card's end");
    }
    CHECK(cardOf(c.cards, c.displaySizePopup) == cardTitled(page, c.cards, prefs_text::kTrackLinesCard),
          "Row size in Track Lines");
    CHECK(cardOf(c.cards, c.albumArtSizeSlider) == cardTitled(page, c.cards, prefs_text::kAlbumArtCard),
          "the art size in Album Art");
    CHECK(cardOf(c.cards, c.layoutLineCopyButton) == cardTitled(page, c.cards, prefs_text::kLayoutLinesCard),
          "Copy Line in Layout Lines");
    CHECK(NSMinY(c.albumArtSizeLabel.frame) == NSMinY(findLabel(page, ns(prefs_text::kAlbumArtSizeHeading)).frame) ||
              findLabel(page, ns(prefs_text::kAlbumArtSizeHeading)) != nil,
          "the value label on the heading's row");
    CHECK(NSMaxX(c.layoutLineCopyButton.frame) <= right + kColumnWidth - kCardPad + 0.001, "Copy Line right-aligned");
    {
        // The longest checkbox title wraps onto a second line rather than being cut (13 pt, 274 wide).
        NSButton *drag = c.dragToFinderMoveCheckbox;
        const bool oneLine = std::ceil([drag.cell cellSizeForBounds:NSMakeRect(0, 0, 10000, 100)].width) <= NSWidth(drag.frame);
        CHECK(oneLine || (drag.cell.wraps && NSHeight(drag.frame) > 18), "Drag to Finder's title on one line or wrapped");
        NSTextField *warning = findLabel(page, ns(prefs_text::kDragToFinderMoveWarning));
        CHECK(warning != nil && NSMinY(warning.frame) >= NSMaxY(drag.frame), "its warning under it");
        CHECK([warning.textColor isEqual:[NSColor systemOrangeColor]], "in orange");
    }

    g_context = "the page";
    CGFloat leftBottom = 0, rightBottom = 0;
    for (NSBox *card in c.cards) {
        if (card == c.shellCard) continue;
        CGFloat &bottom = NSMinX(card.frame) == kMargin ? leftBottom : rightBottom;
        bottom = std::max(bottom, NSMaxY(card.frame));
    }
    CHECK_DOUBLE_EQ(c.leftColumnBottom, leftBottom, "the left column ends at its last card");
    CHECK_DOUBLE_EQ(c.rightColumnBottom, rightBottom, "the right column too");
    CHECK(c.shellCard != nil && [c.cards indexOfObjectIdenticalTo:c.shellCard] == c.cards.count - 1, "Try JL Shell last");
    CHECK(c.shellCard != nil && NSEqualRects(c.shellCard.frame, NSMakeRect(kMargin, std::max(leftBottom, rightBottom) + kCardGap,
                                                                          pageWidth(2) - 2 * kMargin,
                                                                          NSHeight(c.shellCard.frame))),
          "Try JL Shell full width, kCardGap under the taller column");
    CHECK(cardTitled(page, c.cards, prefs_text::kTryShellCard) == c.shellCard, "its title in it");
    CHECK_DOUBLE_EQ(c.pageHeight, NSMaxY(c.shellCard.frame) + kMargin, "the page ends kMargin under it");
    CHECK(c.shellGate == nil && c.shellGateHint == nil && c.shellRowLines.count == 0 && c.shellButtons.count == 0,
          "no gate and no row until the controller lays it out");
    CHECK(NSEqualRects(page.frame, NSMakeRect(0, 0, pageWidth(2), c.pageHeight)), "the page's frame, 660 wide");
    printf("    page %.0f x %.0f, columns end at %.0f and %.0f\n", NSWidth(page.frame), c.pageHeight, leftBottom,
           rightBottom);

    g_context = "the layout report";
    for (int64_t style : {0, 1, 2, 3}) {
        [c showSpacingForHeaderStyle:style];
        const SimPlaylistPrefsLayoutReport report = [c layoutReport];
        CHECK_EQ(report.overlaps, 0u, "no overlap");
        CHECK_EQ(report.outside, 0u, "nothing outside its card or the page");
        CHECK_EQ(report.cut, 0u, "no text cut");
        CHECK_EQ(report.cards, 7u, "seven cards");
        CHECK_EQ(report.help, 5u, "five (?) buttons");
        CHECK_EQ(report.helpTexts, 5u, "each with a text");
        CHECK_DOUBLE_EQ(report.width, pageWidth(2), "660 wide");
        CHECK_DOUBLE_EQ(report.height, c.pageHeight, "the page's height");
    }
    CHECK(inside(page.bounds, c.infoButton.frame), "the info button on the page");
    printf("    info button at %s\n", NSStringFromRect(c.infoButton.frame).UTF8String);

    g_context = "the spacing slot (Inline)";
    [c showSpacingForHeaderStyle:2];
    CHECK(!c.albumSpacingHeading.hidden && !c.inlineAlbumSpacingPopup.hidden, "Album spacing shows for Inline");
    CHECK(c.groupHeaderSpacingHeading.hidden && c.groupHeaderSpacingPopup.hidden, "Group header spacing hides");
    CHECK([c.albumSpacingHeading.stringValue isEqualToString:ns(prefs_text::kAlbumSpacingHeading)], "its heading");
    for (int64_t style : {0, 1, 3}) {
        [c showSpacingForHeaderStyle:style];
        CHECK(c.albumSpacingHeading.hidden && c.inlineAlbumSpacingPopup.hidden, "Album spacing hides otherwise");
        CHECK(!c.groupHeaderSpacingHeading.hidden && !c.groupHeaderSpacingPopup.hidden, "Group header spacing shows");
    }
    CHECK(NSEqualRects(c.groupHeaderSpacingPopup.frame, c.inlineAlbumSpacingPopup.frame), "one frame for both pop-ups");
    CHECK(NSEqualRects(c.groupHeaderSpacingHeading.frame, c.albumSpacingHeading.frame), "and both headings");

    g_context = "the settings each style reads (P10-1)";
    {
        NSMutableArray<NSValue *> *frames = [NSMutableArray array];
        NSMutableArray<NSNumber *> *hidden = [NSMutableArray array];
        for (NSView *view in page.subviews) {
            [frames addObject:[NSValue valueWithRect:view.frame]];
            [hidden addObject:@(view.hidden)];
        }
        struct Pair {
            NSControl *control;
            NSTextField *heading;
            const char *what;
        };
        NSControl *always[] = {c.displayStylePopup,  c.showGroupDurationCheckbox, c.headerSizePopup,
                               c.headerAccentPopup,  c.glassBackgroundCheckbox,   c.welcomeSheetButton};
        for (long style : {(long)simplaylist::kDisplayStyleList, (long)simplaylist::kDisplayStyleRows,
                           (long)simplaylist::kDisplayStyleGrid, (long)simplaylist::kDisplayStyleList}) {
            g_context = "the settings style " + std::to_string(style) + " reads (P10-1)";
            [c enableSettingsForDisplayStyle:style];
            const bool list = style == simplaylist::kDisplayStyleList;
            const Pair pairs[] = {
                {c.rowsGroupHeadersPopup, c.rowsGroupHeadersHeading, "Rows' option"},
                {c.gridTileSizePopup, c.gridTileSizeHeading, "Grid's option"},
                {c.headerStylePopup, c.headerDisplayHeading, "Header display"},
                {c.groupHeaderSpacingPopup, c.groupHeaderSpacingHeading, "Group header spacing"},
                {c.inlineAlbumSpacingPopup, c.albumSpacingHeading, "Album spacing"},
            };
            const bool want[] = {style == simplaylist::kDisplayStyleRows, style == simplaylist::kDisplayStyleGrid, list,
                                 list, list};
            for (size_t i = 0; i < std::size(pairs); i++) {
                CHECK_EQ((bool)pairs[i].control.enabled, want[i], pairs[i].what);
                CHECK([pairs[i].heading.textColor isEqual:want[i] ? [NSColor labelColor] : [NSColor disabledControlTextColor]],
                      "its heading dimmed with it");
            }
            bool on = true;
            for (NSControl *control : always) on = on && control.enabled;
            CHECK(on, "Style, Show album duration, the column header's Size and Accent, Glass background, Welcome Sheet: always");
            bool still = frames.count == page.subviews.count;
            for (NSUInteger i = 0; still && i < frames.count; i++) {
                still = NSEqualRects(page.subviews[i].frame, frames[i].rectValue) &&
                        (bool)page.subviews[i].hidden == hidden[i].boolValue;
            }
            CHECK(still, "nothing moved, shown or hidden (P9-D6)");
            const SimPlaylistPrefsLayoutReport report = [c layoutReport];
            CHECK_EQ(report.overlaps + report.outside + report.cut, 0u, "the report clean");
        }
    }

    g_context = "the (?) buttons";
    // Try JL Shell's (?) until the controller lays the card out: the files named inside the profile folder.
    const std::string shellHelp = simplaylist::shellTrialHelpText("", true);
    struct Help {
        const char *topic;
        const char *text;
        NSView *anchor;
    };
    const Help helps[] = {
        {prefs_text::kPatternSyntaxTopic, prefs_text::kPatternSyntaxHelp, findLabel(page, ns(prefs_text::kHeaderPatternHeading))},
        {prefs_text::kGroupPatternTopic, prefs_text::kGroupPatternHelp, c.groupPatternCheckbox},
        {prefs_text::kKeepPlayingTopic, prefs_text::kKeepPlayingHelp, c.keepPlayingPlaylistCheckbox},
        {prefs_text::kTryALineTopic, prefs_text::kTryALineHelp, findLabel(page, ns(prefs_text::kLayoutLinesCard).uppercaseString)},
        {prefs_text::kTryShellTopic, shellHelp.c_str(), findLabel(page, ns(prefs_text::kTryShellBadge).uppercaseString)},
    };
    CHECK_EQ(c.helpButtons.count, std::size(helps), "one each");
    CHECK(c.helpButtons.lastObject == c.shellHelpButton, "Try JL Shell's last");
    for (size_t i = 0; i < std::size(helps) && i < c.helpButtons.count; i++) {
        NSButton *button = c.helpButtons[i];
        CHECK(button.bezelStyle == NSBezelStyleHelpButton, helps[i].topic);
        CHECK([button.accessibilityLabel isEqualToString:[@"Help: " stringByAppendingString:ns(helps[i].topic)]],
              "Help: <topic>");
        CHECK([popoverText(button) isEqualToString:ns(helps[i].text)], "its text");
        CHECK(popoverFits(button), "its popover shows the whole text");
        CHECK(helps[i].anchor != nil && NSMinX(button.frame) >= NSMaxX(helps[i].anchor.frame), "right of its anchor");
    }

    g_context = "the report can fail";
    {
        const NSRect saved = c.dimParenthesesCheckbox.frame;
        c.dimParenthesesCheckbox.frame = c.nowPlayingShadingCheckbox.frame;
        CHECK([c layoutReport].overlaps > 0, "a control moved onto another overlaps");
        c.dimParenthesesCheckbox.frame = NSOffsetRect(saved, 0, c.pageHeight);
        CHECK([c layoutReport].outside > 0, "a control moved off the page is outside");
        c.dimParenthesesCheckbox.frame = NSMakeRect(kMargin + kColumnWidth + 2, NSMinY(saved), 10, 10);
        CHECK([c layoutReport].outside > 0, "a control between the columns is in no card");
        c.dimParenthesesCheckbox.frame = NSMakeRect(NSMinX(saved), NSMinY(saved), 40, NSHeight(saved));
        CHECK([c layoutReport].cut > 0, "a checkbox too narrow for its title cuts it");
        c.dimParenthesesCheckbox.frame = saved;
        CHECK_EQ([c layoutReport].overlaps + [c layoutReport].outside + [c layoutReport].cut, 0u, "and back");
    }

    g_context = "each card's labels fit (P9-Q)";
    {
        // The library sort note, which its line holds from the start (D306: it was cut at its second line).
        NSTextField *library = c.librarySortNote;
        CHECK([library.stringValue isEqualToString:ns(prefs_text::kLibrarySortNote)], "the library line holds its note");
        NSTextField *measure = [NSTextField wrappingLabelWithString:library.stringValue];
        measure.font = library.font;
        const CGFloat whole = [measure.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(library.frame), 10000)].height;
        CHECK(NSHeight(library.frame) + 0.5 >= whole, "its line as tall as the whole note");
        CHECK(library.maximumNumberOfLines * 14.0 + 0.5 >= whole, "and allowed as many lines");
        CHECK(library.maximumNumberOfLines >= 2 && library.cell.truncatesLastVisibleLine, "at least two, cut at the last");
        printf("    library note: %ld lines, %.0f pt\n", (long)library.maximumNumberOfLines, NSHeight(library.frame));
        CHECK_EQ([c layoutReport].cut, 0u, "no text cut with it");

        // Every text a pattern's line can show but a preview, in every pattern line.
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        for (const simplaylist::PatternNote &entry : simplaylist::kPatternNotes) [texts addObject:ns(entry.note)];
        for (const simplaylist::PatternTypo &entry : simplaylist::kPatternTypos) {
            [texts addObject:ns(simplaylist::patternTypoWarning(entry.typo).c_str())];
        }
        [texts addObject:ns(simplaylist::patternFieldNote("[%albumartist% - ] [%album%]").c_str())];  // D306's pattern
        [texts addObject:ns(prefs_text::kLibrarySortNote)];
        NSArray<NSTextField *> *lines = @[c.headerPatternLine, c.groupPatternLine, c.subgroupPatternLine, library];
        for (NSTextField *line in lines) {
            NSString *saved = line.stringValue;
            for (NSString *text in texts) {
                if (line != library && [text isEqualToString:ns(prefs_text::kLibrarySortNote)]) continue;
                line.stringValue = text;
                const SimPlaylistPrefsLayoutReport report = [c layoutReport];
                CHECK(text.length > 0 && report.cut == 0 && report.previewsCut == 0, text.UTF8String);
            }
            line.stringValue = saved;
        }
        CHECK_EQ([c layoutReport].cut, 0u, "and back");
    }

    g_context = "the report sees a label cut at its last line (P9-Q)";
    {
        NSTextField *library = c.librarySortNote;
        NSString *saved = library.stringValue;
        NSString *longer = [NSString stringWithFormat:@"%@ %@", ns(prefs_text::kLibrarySortNote), ns(prefs_text::kCoverCacheHint)];
        library.stringValue = longer;
        CHECK_EQ([c layoutReport].cut, 1u, "a note longer than its line's lines");
        library.stringValue = saved;
        const NSRect frame = library.frame;
        const NSInteger lines = library.maximumNumberOfLines;
        library.frame = NSMakeRect(NSMinX(frame), NSMinY(frame), NSWidth(frame), 28);
        library.maximumNumberOfLines = 2;
        NSTextField *measure = [NSTextField wrappingLabelWithString:saved];
        measure.font = library.font;
        const bool needsThree = [measure.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(frame), 10000)].height > 28.5;
        CHECK(!needsThree || [c layoutReport].cut == 1, "the library note in the two lines it had before P9-Q, when it needs more");
        library.maximumNumberOfLines = 1;
        library.frame = frame;
        CHECK_EQ([c layoutReport].cut, 1u, "a tall label limited to one line");
        library.maximumNumberOfLines = lines;
        CHECK_EQ([c layoutReport].cut, 0u, "and back");

        NSTextField *header = c.headerPatternLine;
        header.stringValue = [ns(prefs_text::kPreviewPrefix) stringByAppendingString:longer];
        SimPlaylistPrefsLayoutReport report = [c layoutReport];
        CHECK(report.cut == 0 && report.previewsCut == 1, "a preview longer than its line is cut on purpose, counted apart");
        header.stringValue = @"Preview: Short";
        report = [c layoutReport];
        CHECK(report.cut == 0 && report.previewsCut == 0, "a preview that fits isn't");
        header.stringValue = @"";

        NSTextField *heading = findLabel(page, ns(prefs_text::kRowSizeHeading));
        CHECK(heading != nil && !heading.cell.wraps, "a one-line heading");
        if (heading) {
            const NSRect headingFrame = heading.frame;
            heading.frame = NSMakeRect(NSMinX(headingFrame), NSMinY(headingFrame), 20, NSHeight(headingFrame));
            CHECK_EQ([c layoutReport].cut, 1u, "a one-line label too narrow for its text");
            heading.frame = headingFrame;
        }
        NSTextField *hint = findLabel(page, ns(prefs_text::kGlassBackgroundHint));
        CHECK(hint != nil, "the glass background's hint");
        if (hint) {
            hint.stringValue = ns(prefs_text::kCoverCacheHint);
            CHECK_EQ([c layoutReport].cut, 1u, "a hint too low for its text");
            hint.stringValue = ns(prefs_text::kGlassBackgroundHint);
        }
        report = [c layoutReport];
        CHECK_EQ(report.cut + report.previewsCut + report.overlaps + report.outside, 0u, "and back");
    }

    g_context = "renders";
    NSBitmapImageRep *light = render(page, NSAppearanceNameAqua);
    NSBitmapImageRep *dark = render(page, NSAppearanceNameDarkAqua);
    CHECK(light != nil && dark != nil, "light and dark render");
    CHECK(light.pixelsWide >= (NSInteger)pageWidth(2) && light.pixelsHigh >= (NSInteger)c.pageHeight, "the whole page");
    CHECK(differingSamples(light, dark) > 100, "and they differ");
    CHECK(writePNG(light, "prefs-page-light.png") && writePNG(dark, "prefs-page-dark.png"), "written for eyes");
}

void checkCustomColumnsPage() {
    PrefsPageTestTarget *target = [[PrefsPageTestTarget alloc] init];
    NSView *page = [SimPlaylistPrefsPage newPage];
    SimPlaylistCustomColumnsControls *c = [SimPlaylistPrefsPage buildCustomColumnsInto:page target:target];
    [page layoutSubtreeIfNeeded];

    g_context = "Custom Columns";
    CHECK_EQ(c.cards.count, 1u, "one card");
    NSBox *card = c.cards.firstObject;
    CHECK(NSEqualRects(card.frame, NSMakeRect(kMargin, 42, pageWidth(2) - 2 * kMargin, NSHeight(card.frame))),
          "full width under the title row");
    CHECK(findLabel(page, ns(prefs_text::kCustomColumnsCard).uppercaseString) != nil, "its title");
    CHECK(findLabel(page, ns(prefs_text::kCustomColumnsHint)) != nil, "its hint");
    CHECK([c.titleLabel.stringValue isEqualToString:ns(prefs_text::kCustomColumnsPageTitle)], "the page's title");
    CHECK_DOUBLE_EQ(NSWidth(c.tableScrollView.frame), 592.0, "the table 592 wide");
    CHECK_DOUBLE_EQ(NSHeight(c.tableScrollView.frame), 300.0, "and 300 high");
    CHECK(c.tableScrollView.borderType == NSLineBorder && c.tableScrollView.hasVerticalScroller &&
              !c.tableScrollView.hasHorizontalScroller,
          "its scroll view as before");
    CHECK_EQ(c.tableView.tableColumns.count, 3u, "three columns");
    if (c.tableView.tableColumns.count == 3) {
        CHECK([c.tableView.tableColumns[0].identifier isEqualToString:@"name"], "Name");
        CHECK([c.tableView.tableColumns[1].identifier isEqualToString:@"align"] && c.tableView.tableColumns[1].maxWidth == 65,
              "Align, 65 fixed");
        CHECK([c.tableView.tableColumns[2].identifier isEqualToString:@"pattern"], "Pattern");
    }
    CHECK(c.tableView.rowHeight == 20 && !c.tableView.allowsMultipleSelection, "row height 20, one selection");
    CHECK([c.tableView.identifier isEqualToString:SimPlaylistPrefsCustomColumnsTableId], "the table's id");
    CHECK(c.tableView.dataSource == nil, "its data source is the controller's to set");
    CHECK_DOUBLE_EQ(NSMinX(c.addRemoveControl.frame), NSMinX(c.tableScrollView.frame), "+/- at the table's left");
    CHECK(NSMinY(c.addRemoveControl.frame) > NSMaxY(c.tableScrollView.frame), "under it");
    CHECK(c.addRemoveControl.target == target && c.addRemoveControl.action == @selector(addRemoveClicked:), "its action");
    CHECK([c.addRemoveControl isEnabledForSegment:0] && ![c.addRemoveControl isEnabledForSegment:1], "- off at first");
    CHECK(NSEqualRects(page.frame, NSMakeRect(0, 0, pageWidth(2), c.pageHeight)), "660 wide");
    CHECK_DOUBLE_EQ(c.pageHeight, NSMaxY(card.frame) + kMargin, "its card plus kMargin");
    const SimPlaylistPrefsLayoutReport report = [c layoutReport];
    CHECK_EQ(report.overlaps, 0u, "no overlap");
    CHECK_EQ(report.outside, 0u, "nothing outside");
    CHECK_EQ(report.cards, 1u, "one card");

    NSBitmapImageRep *light = render(page, NSAppearanceNameAqua);
    NSBitmapImageRep *dark = render(page, NSAppearanceNameDarkAqua);
    CHECK(light != nil && dark != nil, "light and dark render");
    CHECK(writePNG(light, "prefs-columns-light.png") && writePNG(dark, "prefs-columns-dark.png"), "written for eyes");
}

// Try JL Shell (P9-10): laid out for each mode and note, with each kind of gate, it fits its card and moves nothing else.
const char *shellSelector(simplaylist::ShellCardButton button) {
    using simplaylist::ShellCardButton;
    switch (button) {
        case ShellCardButton::Switch: return "switchToShell:";
        case ShellCardButton::Back: return "backToMyLayout:";
        case ShellCardButton::ShowSaved: return "showSavedLayout:";
        case ShellCardButton::ShowFolder: return "showShellFolder:";
        case ShellCardButton::Restart: return "restartForShell:";
    }
    return "";
}

const char *shellTitle(simplaylist::ShellCardButton button) {
    using simplaylist::ShellCardButton;
    switch (button) {
        case ShellCardButton::Switch: return prefs_text::kSwitchToShellButton;
        case ShellCardButton::Back: return prefs_text::kBackToLayoutButton;
        case ShellCardButton::ShowSaved: return prefs_text::kShowSavedLayoutButton;
        case ShellCardButton::ShowFolder: return prefs_text::kShowInFinderButton;
        case ShellCardButton::Restart: return prefs_text::kRestartButton;
    }
    return "";
}

struct ShellLayoutCheck {
    SimPlaylistPrefsControls *c;
    PrefsPageTestTarget *target;
    NSArray<NSValue *> *otherCards;  // the six column cards' frames
    CGFloat top;
};

// Lays the card out and checks it: what -layoutReport says, where everything is, and what the row put in it.
void layoutAndCheckShellCard(ShellLayoutCheck &k, const simplaylist::ShellCardInputs &in, NSView *gate, const char *what) {
    using namespace simplaylist;
    SimPlaylistPrefsControls *c = k.c;
    const ShellCardRow row = shellCardRow(in);
    const std::string help = shellTrialHelpText(in.profile, shellWayBackCopies(in));
    [c layoutShellCard:row help:ns(help.c_str()) gate:gate];
    g_context = std::string("Try JL Shell: ") + what;

    const SimPlaylistPrefsLayoutReport report = [c layoutReport];
    CHECK_EQ(report.overlaps, 0u, "no overlap");
    CHECK_EQ(report.outside, 0u, "nothing outside its card or the page");
    CHECK_EQ(report.cut, 0u, "no text cut");
    CHECK(report.cards == 7 && report.help == 5 && report.helpTexts == 5, "seven cards, five (?) with their texts");
    CHECK_DOUBLE_EQ(report.height, c.pageHeight, "the report's height is the page's");

    NSBox *card = c.shellCard;
    CHECK(card != nil && c.cards.lastObject == card, "the card, last");
    CHECK_DOUBLE_EQ(NSMinY(card.frame), k.top, "at the same place");
    CHECK_DOUBLE_EQ(NSWidth(card.frame), pageWidth(2) - 2 * kMargin, "full width");
    bool othersStill = c.cards.count == k.otherCards.count + 1;
    for (NSUInteger i = 0; othersStill && i < k.otherCards.count; i++) {
        othersStill = NSEqualRects(c.cards[i].frame, k.otherCards[i].rectValue);
    }
    CHECK(othersStill, "the other cards where they were");
    CHECK_DOUBLE_EQ(c.pageHeight, NSMaxY(card.frame) + kMargin, "the page ends kMargin under the card");
    CHECK_DOUBLE_EQ(NSHeight(c.page.frame), c.pageHeight, "and the page's frame with it");
    CHECK([popoverText(c.shellHelpButton) isEqualToString:ns(help.c_str())], "the (?) text, the profile's paths in it");
    CHECK(inside(card.frame, c.shellHelpButton.frame), "the (?) in the card");

    CHECK(c.shellGate == gate, "the gate given, or none");
    if (gate) {
        CHECK(gate.superview == c.page && inside(card.frame, gate.frame), "the gate in the card");
        CHECK_DOUBLE_EQ(NSWidth(gate.frame), [SimPlaylistPrefsPage shellCardInnerWidth], "at the card's inner width");
        if ([gate isKindOfClass:[ShellGateStandIn class]]) {
            ShellGateStandIn *standIn = (ShellGateStandIn *)gate;
            CHECK_DOUBLE_EQ(NSHeight(gate.frame), standIn.height, "as tall as it says");
            CHECK_DOUBLE_EQ(standIn.widthAsked, [SimPlaylistPrefsPage shellCardInnerWidth], "asked at that width");
        }
        CHECK([gate.identifier isEqualToString:SimPlaylistPrefsShellGateId], "the gate's id");
        CHECK(c.shellGateHint != nil && [c.shellGateHint.stringValue isEqualToString:ns(prefs_text::kTryShellGateHint)] &&
                  NSMinY(c.shellGateHint.frame) >= NSMaxY(gate.frame),
              "the gate's hint under it");
    } else {
        CHECK(c.shellGateHint == nil, "no gate, no hint");
    }

    CHECK_EQ(c.shellRowLines.count, row.lines.size(), "a label per line");
    CGFloat below = gate ? NSMaxY(c.shellGateHint.frame) : NSMinY(card.frame);
    for (NSUInteger i = 0; i < c.shellRowLines.count && i < row.lines.size(); i++) {
        NSTextField *label = c.shellRowLines[i];
        CHECK([label.stringValue isEqualToString:ns(row.lines[i].text.c_str())], "the line's text");
        CHECK(inside(card.frame, label.frame) && NSMinY(label.frame) >= below, "in the card, under what comes before");
        CHECK(label.selectable == (row.lines[i].kind == ShellCardLineKind::Path), "only the way back by hand to select");
        below = NSMaxY(label.frame);
    }
    CHECK_EQ(c.shellButtons.count, row.buttons.size(), "a button per button");
    for (NSUInteger i = 0; i < c.shellButtons.count && i < row.buttons.size(); i++) {
        NSButton *button = c.shellButtons[i];
        CHECK([c shellButton:row.buttons[i]] == button, "found by its kind");
        CHECK([button.title isEqualToString:ns(shellTitle(row.buttons[i]))], "its title");
        CHECK(inside(card.frame, button.frame) && NSMinY(button.frame) >= below, "in the card, under the lines");
        CHECK(button.target == k.target && [NSStringFromSelector(button.action) isEqualToString:@(shellSelector(row.buttons[i]))],
              "its action");
        const NSUInteger calls = k.target.calls.count;
        CHECK([NSApp sendAction:button.action to:button.target from:button] && k.target.calls.count == calls + 1,
              "reaching the target");
    }
    for (ShellCardButton kind : {ShellCardButton::Switch, ShellCardButton::Back, ShellCardButton::ShowSaved,
                                 ShellCardButton::ShowFolder, ShellCardButton::Restart}) {
        bool listed = false;
        for (ShellCardButton b : row.buttons) listed = listed || b == kind;
        CHECK(listed == ([c shellButton:kind] != nil), "no button the row doesn't have");
    }
}

void checkShellCard() {
    using namespace simplaylist;
    PrefsPageTestTarget *target = [[PrefsPageTestTarget alloc] init];
    NSView *page = [SimPlaylistPrefsPage newPage];
    SimPlaylistPrefsControls *c = [SimPlaylistPrefsPage buildInto:page target:target];
    [page layoutSubtreeIfNeeded];

    g_context = "Try JL Shell";
    CHECK_DOUBLE_EQ([SimPlaylistPrefsPage shellCardInnerWidth], pageWidth(2) - 2 * kMargin - 2 * kCardPad,
                    "its inner width, 592");
    NSTextField *title = findLabel(page, ns(prefs_text::kTryShellCard).uppercaseString);
    NSTextField *badge = findLabel(page, ns(prefs_text::kTryShellBadge).uppercaseString);
    CHECK(title != nil && badge != nil, "its title, then the badge");
    if (title && badge) {
        CHECK(NSMinX(badge.frame) > NSMaxX(title.frame) && NSMinY(badge.frame) == NSMinY(title.frame), "on the title's row");
        NSDictionary *attributes = badge.attributedStringValue.length > 0
                                       ? [badge.attributedStringValue attributesAtIndex:0 effectiveRange:nullptr]
                                       : @{};
        CHECK([attributes[NSFontAttributeName] pointSize] == 11 &&
                  [attributes[NSForegroundColorAttributeName] isEqual:[NSColor secondaryLabelColor]],
              "the badge an 11 pt secondary label");
        CHECK(NSMinX(c.shellHelpButton.frame) >= NSMaxX(badge.frame), "the (?) after it");
    }
    CHECK(findLabel(page, ns(prefs_text::kTryShellIntro)) != nil, "the intro");
    CHECK([c.shellHelpButton.accessibilityLabel isEqualToString:@"Help: Try JL Shell"], "Help: Try JL Shell");

    ShellLayoutCheck k;
    k.c = c;
    k.target = target;
    NSMutableArray<NSValue *> *others = [NSMutableArray array];
    for (NSBox *card in c.cards) {
        if (card != c.shellCard) [others addObject:[NSValue valueWithRect:card.frame]];
    }
    k.otherCards = others;
    k.top = NSMinY(c.shellCard.frame);
    const NSUInteger subviewsAtStart = page.subviews.count;

    const ShellTrialMode modes[] = {ShellTrialMode::Ready,         ShellTrialMode::AlreadyShell,
                                    ShellTrialMode::InShell,       ShellTrialMode::InShellEdited,
                                    ShellTrialMode::LayoutChanged, ShellTrialMode::OwnLayout,
                                    ShellTrialMode::BackupDamaged, ShellTrialMode::Error};
    // A profile path longer than any real one, with spaces, to wrap.
    const std::string longProfile =
        "/Volumes/A Long Example Volume Name/Users/example-with-a-long-name/Library/Application Support/foobar2000-v2";
    auto inputs = [&](ShellTrialMode mode, bool resolves, ShellCardNotice notice, const std::string &profile) {
        ShellCardInputs in;
        in.mode = mode;
        in.shellResolves = resolves;
        in.shellVersion = "0.2.0";
        in.switchedAt = "20 Nov 2026 at 10:15";
        in.layoutReason = "UI-Layout.txt is larger than 64 KiB";
        in.profile = profile;
        in.notice = notice;
        in.noticeReason = "state.txt: remove failed: Operation not permitted";
        return in;
    };

    for (ShellTrialMode mode : modes) {
        for (bool resolves : {true, false}) {
            for (int gateKind = 0; gateKind < 3; gateKind++) {
                NSView *gate = nil;
                if (gateKind == 1) gate = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 62)];
                if (gateKind == 2) {
                    ShellGateStandIn *standIn = [[ShellGateStandIn alloc] initWithFrame:NSMakeRect(0, 0, 100, 10)];
                    standIn.height = 37;
                    gate = standIn;
                }
                const std::string what = std::string(shellTrialModeName(mode)) + (resolves ? ", jl_shell" : ", no jl_shell") +
                                         (gateKind == 0 ? ", no gate" : gateKind == 1 ? ", a gate" : ", a sized gate");
                layoutAndCheckShellCard(k, inputs(mode, resolves, ShellCardNotice::None, longProfile), gate, what.c_str());
                layoutAndCheckShellCard(k, inputs(mode, resolves, ShellCardNotice::None, ""), gate,
                                        (what + ", no local profile").c_str());
            }
        }
    }
    // P9-L: the way back by hand that deletes UI-Layout.txt (no layout file before the switch), and InShellEdited with
    // UI-Layout.txt missing (N7), each with the long profile, with and without jl_shell.
    for (bool resolves : {true, false}) {
        ShellGateStandIn *gate = [[ShellGateStandIn alloc] initWithFrame:NSMakeRect(0, 0, 100, 10)];
        gate.height = 62;
        for (ShellTrialMode mode : {ShellTrialMode::InShell, ShellTrialMode::InShellEdited, ShellTrialMode::Ready}) {
            ShellCardInputs noFile = inputs(mode, resolves, ShellCardNotice::None, longProfile);
            noFile.savedExisted = false;
            noFile.layoutPresent = mode != ShellTrialMode::Ready;
            const std::string what = std::string(shellTrialModeName(mode)) + ", no layout file before the switch";
            layoutAndCheckShellCard(k, noFile, resolves ? nil : gate, what.c_str());
        }
        ShellCardInputs missing = inputs(ShellTrialMode::InShellEdited, resolves, ShellCardNotice::None, longProfile);
        missing.layoutPresent = false;
        layoutAndCheckShellCard(k, missing, resolves ? nil : gate, "InShellEdited, UI-Layout.txt missing");
    }
    for (ShellCardNotice notice : {ShellCardNotice::SwitchedRestartFailed, ShellCardNotice::RestoredRestartFailed,
                                   ShellCardNotice::RecordNotRemoved}) {
        for (ShellTrialMode mode : {ShellTrialMode::InShell, ShellTrialMode::OwnLayout, ShellTrialMode::LayoutChanged}) {
            ShellGateStandIn *gate = [[ShellGateStandIn alloc] initWithFrame:NSMakeRect(0, 0, 100, 10)];
            gate.height = 62;
            const std::string what = std::string("after this page's action, ") + shellTrialModeName(mode);
            layoutAndCheckShellCard(k, inputs(mode, true, notice, longProfile), gate, what.c_str());
            layoutAndCheckShellCard(k, inputs(mode, true, notice, longProfile), nil, (what + ", no gate").c_str());
        }
    }

    g_context = "Try JL Shell laid out again";
    layoutAndCheckShellCard(k, inputs(ShellTrialMode::Ready, false, ShellCardNotice::None, ""), nil, "as it started");
    CHECK_EQ(page.subviews.count, subviewsAtStart, "its old views gone each time");
    {
        ShellGateStandIn *kept = [[ShellGateStandIn alloc] initWithFrame:NSMakeRect(0, 0, 100, 10)];
        kept.height = 62;
        layoutAndCheckShellCard(k, inputs(ShellTrialMode::Ready, false, ShellCardNotice::None, ""), kept, "a gate");
        g_context = "Try JL Shell keeps its gate";
        CHECK_EQ(kept.moves, 1, "put on the page once");
        layoutAndCheckShellCard(k, inputs(ShellTrialMode::InShell, true, ShellCardNotice::None, ""), kept, "the same gate");
        g_context = "Try JL Shell keeps its gate";
        CHECK_EQ(kept.moves, 1, "a gate that stays is moved, never taken off the page");
        kept.height = 30;
        layoutAndCheckShellCard(k, inputs(ShellTrialMode::InShell, true, ShellCardNotice::None, ""), kept, "a shorter gate");
        g_context = "Try JL Shell keeps its gate";
        CHECK(kept.moves == 1 && NSHeight(kept.frame) == 30, "resized in place");
        layoutAndCheckShellCard(k, inputs(ShellTrialMode::InShell, true, ShellCardNotice::None, ""), nil, "no gate");
        g_context = "Try JL Shell keeps its gate";
        CHECK(kept.moves == 2 && kept.superview == nil, "taken off when it goes");
        CHECK_EQ(page.subviews.count, subviewsAtStart + 4, "InShell's two lines and two buttons, nothing left over");
    }
    {
        // The report sees the card's own controls: a button moved out of it is outside.
        layoutAndCheckShellCard(k, inputs(ShellTrialMode::InShell, true, ShellCardNotice::None, longProfile), nil, "InShell");
        g_context = "Try JL Shell's report can fail";
        NSButton *back = [c shellButton:ShellCardButton::Back];
        const NSRect saved = back.frame;
        back.frame = NSOffsetRect(saved, 0, NSHeight(c.shellCard.frame));
        CHECK([c layoutReport].outside > 0, "a button moved under the card is outside");
        back.frame = c.shellHelpButton.frame;
        CHECK([c layoutReport].overlaps > 0, "a button moved onto the (?) overlaps");
        back.frame = saved;
        CHECK_EQ([c layoutReport].overlaps + [c layoutReport].outside, 0u, "and back");
    }

    g_context = "Try JL Shell renders";
    ShellGateStandIn *gate = [[ShellGateStandIn alloc] initWithFrame:NSMakeRect(0, 0, 100, 10)];
    gate.height = 62;
    layoutAndCheckShellCard(k, inputs(ShellTrialMode::InShellEdited, false, ShellCardNotice::None,
                                      "/Users/example/Library/foobar2000-v2"),
                            gate, "InShellEdited for the render");
    NSBitmapImageRep *light = render(page, NSAppearanceNameAqua);
    NSBitmapImageRep *dark = render(page, NSAppearanceNameDarkAqua);
    CHECK(light != nil && dark != nil && writePNG(light, "prefs-shell-light.png") && writePNG(dark, "prefs-shell-dark.png"),
          "light and dark written for eyes");
}

// P9-L: a gate that is busy elsewhere when the page opens polls only once it is in a window, so the page asks it to refresh
// then: when the page moves into the Preferences window (here a borderless one, never ordered in), and when a gate is laid
// onto a page already in one. Not while the page has no window, not for a gate that stays, not when it leaves.
void checkShellGateRefresh() {
    using namespace simplaylist;
    g_context = "Try JL Shell's gate refreshed in a window";
    PrefsPageTestTarget *target = [[PrefsPageTestTarget alloc] init];
    NSView *page = [SimPlaylistPrefsPage newPage];
    SimPlaylistPrefsControls *c = [SimPlaylistPrefsPage buildInto:page target:target];
    NSScrollView *scroll = [SimPlaylistPrefsPage scrollViewForPage:page];
    ShellCardInputs in;
    in.mode = ShellTrialMode::Ready;
    const ShellCardRow row = shellCardRow(in);
    NSString *help = ns(shellTrialHelpText("", true).c_str());

    ShellGateStandIn *gate = [[ShellGateStandIn alloc] initWithFrame:NSMakeRect(0, 0, 100, 10)];
    gate.height = 62;
    [c layoutShellCard:row help:help gate:gate];
    CHECK_EQ(gate.refreshes, 0, "laid out with no window: not asked, as the page opens");

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 600)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:YES];
    window.releasedWhenClosed = NO;
    [window.contentView addSubview:scroll];
    CHECK_EQ(gate.refreshes, 1, "the page into the window: asked once");
    CHECK_EQ(gate.refreshesWithoutWindow, 0, "with the gate in the window by then");

    [c layoutShellCard:row help:help gate:gate];
    CHECK_EQ(gate.refreshes, 1, "laid out again with the same gate: it stays, nothing asked");
    [c layoutShellCard:row help:help gate:nil];
    CHECK_EQ(gate.refreshes, 1, "the gate taken off: nothing asked");
    [c layoutShellCard:row help:help gate:gate];
    CHECK_EQ(gate.refreshes, 2, "a gate laid onto the page in its window: asked");
    CHECK_EQ(gate.refreshesWithoutWindow, 0, "in the window");

    NSView *plain = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 62)];
    [c layoutShellCard:row help:help gate:plain];
    CHECK(c.shellGate == plain, "a gate that doesn't answer refreshInWindow is laid out all the same");

    [c layoutShellCard:row help:help gate:gate];
    CHECK_EQ(gate.refreshes, 3, "back on the page: asked");
    [scroll removeFromSuperview];
    CHECK_EQ(gate.refreshes, 3, "the page out of the window: nothing asked");
    [window.contentView addSubview:scroll];
    CHECK_EQ(gate.refreshes, 4, "and in again: asked");
    CHECK_EQ(gate.refreshesWithoutWindow, 0, "never without a window");
    [scroll removeFromSuperview];

    // The Custom Columns page has no card: its move into a window asks nothing and fails nothing.
    NSView *columnsPage = [SimPlaylistPrefsPage newPage];
    [SimPlaylistPrefsPage buildCustomColumnsInto:columnsPage target:target];
    NSScrollView *columnsScroll = [SimPlaylistPrefsPage scrollViewForPage:columnsPage];
    [window.contentView addSubview:columnsScroll];
    CHECK(columnsPage.window == window, "the Custom Columns page in a window");
    [columnsScroll removeFromSuperview];
}

void checkScrollView() {
    g_context = "the scroll view (N14)";
    NSView *page = [SimPlaylistPrefsPage newPage];
    NSScrollView *scroll = [SimPlaylistPrefsPage scrollViewForPage:page];
    CHECK(scroll.documentView == page, "around the page");
    CHECK(scroll.hasVerticalScroller && scroll.hasHorizontalScroller && scroll.autohidesScrollers,
          "vertical, and horizontal only when needed");
    CHECK(scroll.borderType == NSNoBorder && !scroll.drawsBackground, "no border, no background");
    CHECK(page.autoresizingMask == 0, "the page keeps its width");
    CHECK(scroll.autoresizingMask == (NSViewWidthSizable | NSViewHeightSizable), "it fills the host's area");
}

}  // namespace

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        if (argc > 0) {
            const std::string self = argv[0];
            const size_t slash = self.rfind('/');
            if (slash != std::string::npos) g_outDir = self.substr(0, slash);
        }
        checkMainPage();
        checkCustomColumnsPage();
        checkShellCard();
        checkShellGateRefresh();
        checkScrollView();
        printf("    renders in %s/prefs-*.png\n", g_outDir.c_str());
    }
    TEST_MAIN_END();
}
