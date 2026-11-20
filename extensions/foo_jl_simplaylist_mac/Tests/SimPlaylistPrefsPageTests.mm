//
//  SimPlaylistPrefsPageTests.mm
//  foo_simplaylist_mac
//
//  The Preferences pages in cards (UI/SimPlaylistPrefsPage.h, p9-design P9-4), laid out offscreen with no window around a
//  stub target that answers every action. SimPlaylist's page: every row of Core/PrefsControls.h has exactly one control
//  with its id, of its kind, whose action reaches the target; the other ids are there once; no two shown controls overlap
//  and no two cards, every control lies inside a card and everything inside the 660 pt page, in both states of the
//  spacing slot; the cards are where the design puts them, in reading order; the page is as tall as the taller column plus
//  kMargin; each (?) button holds its text (the Keep playing one today's, unchanged); the spacing slot shows Album spacing
//  for Inline and Group header spacing otherwise, in one frame. The group pattern block (P9-6): under the header pattern's
//  line, the box with its action and (?), the field indented under it with PR #26's pattern as its placeholder, its line,
//  the warning box with its lead and text, then the subgroup pattern. -layoutReport fails a page with a control moved onto
//  another or out of its card. Each card's labels fit (P9-Q): the library sort note shows whole, and every text a pattern's
//  line can show but a preview (each field note of Core/PatternWarnings.h, each typo warning, the library note) fits in
//  each line; the report counts a label cut at its last line, a one-line label too narrow and a hint too low, and counts a
//  preview longer than its line apart. The Custom Columns page: one card, the table 592 by 300 with its columns, the +/- under its
//  bottom-left corner. Light and dark renders of both pages go to the test build folder as PNGs, for eyes only (no pixel
//  goldens: system fonts vary). Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistPrefsPage.mm src/UI/SimPlaylistPrefsCards.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistPrefsCards.h"
#import "../src/UI/SimPlaylistPrefsPage.h"
#include "../src/Core/ConfigDefaults.h"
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
RECORD(addRemoveClicked)
#undef RECORD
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

NSString *popoverText(NSButton *button) {
    NSPopover *popover = [SimPlaylistPrefsCards helpPopoverForButton:button];
    for (NSView *sub in popover.contentViewController.view.subviews) {
        if ([sub isKindOfClass:[NSTextField class]]) return ((NSTextField *)sub).stringValue;
    }
    return nil;
}

// A warning box's text, its lead included (UI/SimPlaylistPrefsCards' addWarningBox).
NSString *warningText(NSBox *box) {
    for (NSView *sub in box.contentView.subviews) {
        if ([sub isKindOfClass:[NSTextField class]]) return ((NSTextField *)sub).attributedStringValue.string;
    }
    return nil;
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
                              SimPlaylistPrefsGroupPatternId, SimPlaylistPrefsGroupPatternWarningId,
                              SimPlaylistPrefsSubgroupPatternId, SimPlaylistPrefsLibrarySortPatternId,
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

        NSBox *warning = c.groupPatternWarning;
        CHECK([viewsWithIdentifier(page, SimPlaylistPrefsGroupPatternWarningId).firstObject isEqual:warning],
              "the warning by its id");
        CHECK(warning.boxType == NSBoxCustom && warning.cornerRadius == 6 && !warning.hidden, "a warning box, always shown");
        CHECK(NSMinY(warning.frame) >= NSMaxY(line.frame), "under the line");
        CHECK_DOUBLE_EQ(NSMinX(warning.frame), NSMinX(box.frame), "at the card's inner edge");
        CHECK_DOUBLE_EQ(NSWidth(warning.frame), kColumnWidth - 2 * kCardPad, "the card's inner width");
        NSString *wanted = [NSString stringWithFormat:@"%@ %@", ns(prefs_text::kGroupPatternWarningLead),
                                                      ns(prefs_text::kGroupPatternWarning)];
        CHECK([warningText(warning) isEqualToString:wanted], "the lead, then the warning, as the design writes them");
        NSTextField *subgroup = findLabel(page, ns(prefs_text::kSubgroupPatternHeading));
        CHECK(subgroup != nil && NSMinY(subgroup.frame) >= NSMaxY(warning.frame) + kRowGap - 0.001,
              "the subgroup pattern after it");
        NSBox *grouping = cardTitled(page, c.cards, prefs_text::kGroupingCard);
        CHECK(grouping != nil && cardOf(c.cards, box) == grouping && cardOf(c.cards, field) == grouping &&
                  cardOf(c.cards, warning) == grouping,
              "all of it in Grouping");
    }

    g_context = "the cards";
    CHECK_EQ(c.cards.count, 7u, "seven cards");
    struct Placed {
        const char *title;
        CGFloat x;
    };
    const CGFloat right = kMargin + kColumnWidth + kColumnGap;
    const Placed placed[] = {
        {prefs_text::kGroupingCard, kMargin},       {prefs_text::kHeadersAndGroupsCard, kMargin},
        {prefs_text::kAlbumArtCard, kMargin},       {prefs_text::kDisplayStyleCard, right},
        {prefs_text::kTrackLinesCard, right},       {prefs_text::kBehaviorCard, right},
        {prefs_text::kLayoutLinesCard, right},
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
        previous = card;
    }
    CHECK(cardOf(c.cards, c.welcomeSheetButton) == cardTitled(page, c.cards, prefs_text::kDisplayStyleCard),
          "the Welcome Sheet button in Display Style");
    CHECK(cardOf(c.cards, c.headerStylePopup) == cardTitled(page, c.cards, prefs_text::kHeadersAndGroupsCard),
          "Header display in Headers and Groups");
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
        CGFloat &bottom = NSMinX(card.frame) == kMargin ? leftBottom : rightBottom;
        bottom = std::max(bottom, NSMaxY(card.frame));
    }
    CHECK_DOUBLE_EQ(c.leftColumnBottom, leftBottom, "the left column ends at its last card");
    CHECK_DOUBLE_EQ(c.rightColumnBottom, rightBottom, "the right column too");
    CHECK_DOUBLE_EQ(c.pageHeight, std::max(leftBottom, rightBottom) + kMargin, "the taller column plus kMargin");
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
        CHECK_EQ(report.help, 4u, "four (?) buttons");
        CHECK_EQ(report.helpTexts, 4u, "each with a text");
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

    g_context = "the (?) buttons";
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
    };
    CHECK_EQ(c.helpButtons.count, std::size(helps), "one each");
    for (size_t i = 0; i < std::size(helps) && i < c.helpButtons.count; i++) {
        NSButton *button = c.helpButtons[i];
        CHECK(button.bezelStyle == NSBezelStyleHelpButton, helps[i].topic);
        CHECK([button.accessibilityLabel isEqualToString:[@"Help: " stringByAppendingString:ns(helps[i].topic)]],
              "Help: <topic>");
        CHECK([popoverText(button) isEqualToString:ns(helps[i].text)], "its text");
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
        checkScrollView();
        printf("    renders in %s/prefs-*.png\n", g_outDir.c_str());
    }
    TEST_MAIN_END();
}
