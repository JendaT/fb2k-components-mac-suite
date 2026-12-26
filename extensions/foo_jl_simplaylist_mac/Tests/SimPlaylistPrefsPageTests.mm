//
//  SimPlaylistPrefsPageTests.mm
//  foo_simplaylist_mac
//
//  The Preferences pages in cards (UI/SimPlaylistPrefsPage.h, p9-design P9-4), laid out offscreen with no window around
//  a stub target that answers every action (the gate's refresh and the column count's changes in a borderless window,
//  never ordered in). SimPlaylist's page and the Behavior page: every row of core/simplaylist/PrefsControls.h has exactly one
//  control with its id on its own page and none on the other, of its kind, whose action reaches the target; the other
//  ids are there once. The Behavior page (S47): two cards side by side, 660 wide in any pane, no Try JL Shell, the
//  Browsing and Search card's controls in order, the library sort field and its note row, which grows its card and moves
//  nothing beside it, the same report, (?) checks and renders. SimPlaylist's page: no two shown controls overlap and
//  no two cards,
//  every control lies inside a card and everything inside the 660 pt page, for every List header; the
//  cards are where the design puts them, in reading order, Display Style holding List's group headers, the column
//  header and the panel's settings after the style's own (P10-1, D339), the kinds' style pop-ups under the style
//  (display-profiles design A.5) with their items and hint; each style enables the settings it reads and
//  disables the others, moving and hiding nothing, and with the kinds' pop-ups each option is enabled while any of the
//  three selects its style (M1); the page is as tall as the taller column plus kMargin; each (?)
//  button holds its text, formatted (P11-1: the markup's markers gone), shown whole in a selectable text view 340 wide
//  in its 368 wide popover (the Keep playing one today's, unchanged; the group pattern's with its warning sign, D339),
//  each popover rendered light and dark for eyes, and Try JL Shell's shows a profile path holding the markup's
//  characters as it is; Album spacing is available for all List headers and Group header spacing
//  only for separate headings. The group pattern block (P9-6): under the header pattern's line, the box with its action and (?), the field
//  indented under it with PR #26's pattern as its placeholder, its line, the warning box with its lead and text, then
//  the subgroup pattern. -layoutReport fails a page with a control moved onto another or out of its card. Each card's
//  labels fit (P9-Q): the library sort note shows whole, and every text a pattern's line can show but a preview (each
//  typo warning of core/simplaylist/PatternWarnings.h, the library note) fits in each line; the report counts a label cut at its
//  last line, a one-line label too narrow and a hint too low, and counts a preview longer than its line apart. The note
//  rows (P11-2, D356), under the three pattern lines at 2, 3 and 4 columns, and the library's on Behavior:
//  empty, hidden and of no height as built,
//  each inside its own card; each field note of core/simplaylist/PatternWarnings.h shows whole in each, after the info symbol,
//  under its line, and each replace button with its title whole and its action reaching the target; the row's card
//  grows by the row's height and the views under it, the cards under it in its column and Try JL Shell move by as much,
//  the other cards stay, the report clean; emptied, every view is back where it was; all three shown at once stay with
//  their cards across column counts; in a window, a field being edited under a row that grows keeps its editor and text
//  with no end of editing; renders with notes and a button, light and dark. The Custom Columns page: one card, the
//  table 592 by 300 with its columns, the +/- under its bottom-left corner. Try JL Shell (P9-10): full width under both
//  columns, the page's last card, its (?) the design's text with the way back by hand; for every mode of the trial,
//  with jl_shell resolving or not, after each of this page's own actions, with no gate, a gate of its own height or one
//  that sizes itself, and with a long profile path, its controls fit inside it (no overlap, nothing outside, no text
//  cut), its lines and buttons are the row's in order, each button's action reaches the target, and laying it out again
//  moves no other card; its drawing of JL Shell's layout (P16) is new each time, 176 x 110 at the card's top right level
//  with the title, the intro alone narrowed 16 pt left of it and everything else under it, dashing what the elements
//  given don't resolve, with its tooltip, and its click shows nothing with no window; once the page is in a window it
//  asks the gate to refresh, and so on a gate laid onto a page in one (P9-L). Two, three and four columns (P10-2): at each count every card where a copy of the reading order's table
//  puts it, the column bottoms, Try JL Shell 620 wide under the lowest, the page as wide as its columns, the report
//  clean for every header style (each view inside its own card, hidden ones too), the controls in their
//  cards, the info button at the right edge, the (?) buttons in order; every Try JL Shell layout at each count; the
//  same views across counts, back where they were at two; the report fails a control moved into another card, a hidden
//  one out of its own, a view added after the build. In a borderless window, as the host holds the scroll view: its
//  frame set or the window resized changes the count at the thresholds and only there, built into a wide one it starts
//  at three, Custom Columns stays 660, a field being edited keeps its editor and text with no end of editing while the
//  cards move, the gate stays on the page, a short page shows from its top and a page scrolled to its bottom stays inside
//  it, a narrow pane keeps two. Light and dark renders of the pages, light at three and four columns, and of the card
//  in some modes, go to the test build folder as PNGs, for eyes only (no pixel goldens: system fonts vary). Run by
//  Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistPrefsPage.mm src/UI/SimPlaylistPrefsCards.mm src/UI/SimPlaylistShellPreview.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistPrefsCards.h"
#import "../src/UI/SimPlaylistPrefsPage.h"
#import "../src/UI/SimPlaylistShellPreview.h"
#include "simplaylist/BrowsingPrefs.h"
#include "simplaylist/ConfigDefaults.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/HelpMarkup.h"
#include "simplaylist/LocalScope.h"
#include "simplaylist/PatternWarnings.h"
#include "simplaylist/PrefsControls.h"
#include "simplaylist/PrefsText.h"
#include "simplaylist/ShellPreviewLayout.h"
#include "../src/Core/CoreNames.h"
#import "TestHarness.h"

#include <algorithm>
#include <cmath>
#include <iterator>
#include <string>
#include <vector>

// The "?" brings the suite popover's button along (PreferencesCommon.h); the popover needs the
// foobar2000 SDK, so a button of its size stands in.
extern "C" __attribute__((visibility("hidden"))) void JLSuiteAddButton(NSView *container, NSButton *infoButton) {
    NSButton *button = [NSButton buttonWithTitle:@"" target:nil action:nil];
    button.bordered = NO;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:button];
    [NSLayoutConstraint activateConstraints:@[
        [button.widthAnchor constraintEqualToConstant:19], [button.heightAnchor constraintEqualToConstant:19],
        [button.trailingAnchor constraintEqualToAnchor:infoButton.leadingAnchor constant:-6],
        [button.centerYAnchor constraintEqualToAnchor:infoButton.centerYAnchor],
    ]];
}
extern "C" __attribute__((visibility("hidden"))) NSButton *JLSuiteGuideButton(NSButton *) { return [[NSButton alloc] init]; }

using namespace simplaylist::prefs_cards;
namespace prefs_text = simplaylist::prefs_text;

// The controllers' stand-in: answers every action of the pages and records each by its selector.
@interface PrefsPageTestTarget : NSObject <NSTextFieldDelegate, SimPlaylistPrefsPageActions,
                                         SimPlaylistBehaviorPageActions, SimPlaylistCustomColumnsPageActions>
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
RECORD(linkedDisplayStyleChanged)
RECORD(searchDisplayStyleChanged)
RECORD(radioDisplayStyleChanged)
RECORD(rowsGroupHeadersChanged)
RECORD(gridTileSizeChanged)
RECORD(glassBackgroundChanged)
RECORD(albumColorsChanged)
RECORD(showWelcomeSheet)
RECORD(displaySizeChanged)
RECORD(nowPlayingShadingChanged)
RECORD(dimParenthesesChanged)
RECORD(queueDisplayStyleChanged)
RECORD(preserveQueueChanged)
RECORD(keepPlayingPlaylistChanged)
RECORD(sortLibrarySelectionChanged)
RECORD(linkClickChanged)
RECORD(finderOpenBehaviorChanged)
RECORD(dragToFinderMoveChanged)
RECORD(debugRenderingChanged)
RECORD(copyLayoutLine)
RECORD(browsingChanged)
RECORD(searchEngineChanged)
RECORD(searchModeChanged)
RECORD(searchSplitLocalChanged)
RECORD(copySearchPanelLine)
RECORD(copyBrowserPanelLine)
RECORD(copyNowPlayingPanelLine)
RECORD(copyFileInfoPanelLine)
RECORD(switchToShell)
RECORD(backToMyLayout)
RECORD(showSavedLayout)
RECORD(showShellFolder)
RECORD(restartForShell)
RECORD(replacePatternTypo)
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

// A (?) popover's text view (P11-1: a text view, formatted, where it was a label).
NSTextView *popoverTextView(NSButton *button) {
    NSPopover *popover = [SimPlaylistPrefsCards helpPopoverForButton:button];
    for (NSView *sub in popover.contentViewController.view.subviews) {
        if ([sub isKindOfClass:[NSTextView class]]) return (NSTextView *)sub;
    }
    return nil;
}

NSString *popoverText(NSButton *button) {
    return popoverTextView(button).string;
}

// What a (?) text in core/simplaylist/HelpMarkup.h's markup shows: its markers gone.
NSString *shownText(const char *markup) {
    return ns(simplaylist::help_markup::plainText(markup).c_str());
}

// Whether a (?) popover shows its whole text: its text view as tall as the text laid out afresh at the view's width
// (TextKit 1, no padding), and inside the popover's view (D339: the group pattern's text carries a warning sign, drawn
// from the emoji font).
bool popoverFits(NSButton *button) {
    NSTextView *view = popoverTextView(button);
    if (!view) return false;
    const NSRect frame = view.frame;
    NSTextStorage *storage = [[NSTextStorage alloc] initWithAttributedString:view.textStorage];
    NSLayoutManager *layout = [[NSLayoutManager alloc] init];
    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(NSWidth(frame), 10000)];
    container.lineFragmentPadding = 0;
    [layout addTextContainer:container];
    [storage addLayoutManager:layout];
    [layout ensureLayoutForTextContainer:container];
    const CGFloat whole = NSHeight([layout usedRectForTextContainer:container]);
    const NSRange glyphs = [layout glyphRangeForTextContainer:container];
    const NSRect content = view.superview.bounds;
    return storage.length > 0 && glyphs.length == layout.numberOfGlyphs && whole <= NSHeight(frame) + 0.5 &&
           NSMinY(frame) >= 0 && NSMaxY(frame) <= NSHeight(content) + 0.001 && NSMaxX(frame) <= NSWidth(content) + 0.001;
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

// The reading order's table (P10-2, P10-D2), copied on purpose from SimPlaylistPrefsPage.mm's kCardColumn: the column
// cards in build order, and each one's column at 2, 3 and 4 columns.
const char *const kColumnCardTitles[] = {prefs_text::kGroupingCard, prefs_text::kDisplayStyleCard,
                                         prefs_text::kTrackLinesCard, prefs_text::kAlbumArtCard,
                                         prefs_text::kLayoutLinesCard};
constexpr int kColumnCards = 5;
constexpr int kTableColumn[3][kColumnCards] = {
    {0, 1, 0, 0, 0},  // Grouping, Track Lines, Album Art, Layout Lines | Display Style
    {0, 1, 2, 0, 0},  // Grouping, Album Art, Layout Lines | Display Style | Track Lines
    {0, 1, 2, 0, 3},  // Grouping, Album Art | Display Style | Track Lines | Layout Lines
};
// The Behavior page's two cards, one a column.
constexpr int kBehaviorCards = 2;
constexpr int kBehaviorColumn[kBehaviorCards] = {0, 1};

CGFloat lowestBottom(SimPlaylistPrefsControls *c) {
    CGFloat bottom = 0;
    for (NSNumber *value in c.columnBottoms) bottom = std::max(bottom, (CGFloat)value.doubleValue);
    return bottom;
}

// Every subview's frame, in the page's order.
NSArray<NSValue *> *framesOf(NSView *page) {
    NSMutableArray<NSValue *> *frames = [NSMutableArray array];
    for (NSView *view in page.subviews) [frames addObject:[NSValue valueWithRect:view.frame]];
    return frames;
}

bool sameFrames(NSView *page, NSArray<NSValue *> *frames, CGFloat slack) {
    if (page.subviews.count != frames.count) return false;
    for (NSUInteger i = 0; i < frames.count; i++) {
        const NSRect a = page.subviews[i].frame, b = frames[i].rectValue;
        if (std::fabs(NSMinX(a) - NSMinX(b)) > slack || std::fabs(NSMinY(a) - NSMinY(b)) > slack ||
            std::fabs(NSWidth(a) - NSWidth(b)) > slack || std::fabs(NSHeight(a) - NSHeight(b)) > slack) {
            return false;
        }
    }
    return true;
}

// The page in n columns against the copied table: each card in its column, 302 wide, stacked from 52 (the title row at 20, as foobar2000's own pages) in build order
// kCardGap apart; the column bottoms; Try JL Shell under the lowest, 620 wide at the left; the page as wide as its columns
// and as tall as that card plus kMargin.
void checkPlacement(SimPlaylistPrefsControls *c, int n) {
    NSView *page = c.page;
    CHECK_EQ(c.columns, n, "the columns asked for");
    CGFloat bottom[4] = {0, 0, 0, 0};
    for (int i = 0; i < kColumnCards; i++) {
        NSBox *card = cardTitled(page, c.cards, kColumnCardTitles[i]);
        CHECK(card != nil && i < (int)c.cards.count && c.cards[i] == card, kColumnCardTitles[i]);
        if (!card) continue;
        const int column = kTableColumn[n - 2][i];
        CHECK_FLOAT_EQ(NSMinX(card.frame), kMargin + column * (kColumnWidth + kColumnGap), "in its column");
        CHECK_DOUBLE_EQ(NSWidth(card.frame), kColumnWidth, "302 wide");
        const CGFloat top = bottom[column] == 0 ? 52.0 : bottom[column] + kCardGap;
        CHECK(std::fabs(NSMinY(card.frame) - top) < 0.001,
              "first in its column under the title row, or kCardGap under the one before");
        bottom[column] = NSMaxY(card.frame);
    }
    CHECK_EQ(c.columnBottoms.count, (NSUInteger)n, "a bottom per column");
    std::string bottoms;
    CGFloat lowest = 0;
    for (int column = 0; column < n && column < (int)c.columnBottoms.count; column++) {
        CHECK(std::fabs(c.columnBottoms[column].doubleValue - bottom[column]) < 0.001, "each column's bottom");
        bottoms += (column ? " / " : "") + std::to_string((int)std::lround(bottom[column]));
        lowest = std::max(lowest, bottom[column]);
    }
    NSBox *shell = c.shellCard;
    CHECK(shell != nil && c.cards.lastObject == shell, "Try JL Shell the last card");
    CHECK(shell != nil && std::fabs(NSMinX(shell.frame) - kMargin) < 0.001 &&
              std::fabs(NSMinY(shell.frame) - (lowest + kCardGap)) < 0.001 && NSWidth(shell.frame) == 620,
          "Try JL Shell 620 wide at the left, kCardGap under the lowest column");
    CHECK(std::fabs(c.pageHeight - (NSMaxY(shell.frame) + kMargin)) < 0.001, "the page ends kMargin under it");
    CHECK(NSEqualRects(page.frame, NSMakeRect(0, 0, pageWidth(n), c.pageHeight)), "the page as wide as its columns");
    printf("    %d columns: page %.0f x %.0f, columns end at %s\n", n, NSWidth(page.frame), c.pageHeight, bottoms.c_str());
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

// Every row of core/simplaylist/PrefsControls.h of that page has exactly one control there with its id, of its kind, whose action
// reaches the target once, and no row of the other page has one.
void checkRowControls(NSView *page, PrefsPageTestTarget *target, simplaylist::PrefsControl::Page where) {
    for (const simplaylist::PrefsControl &row : simplaylist::kPrefsControls) {
        NSArray<NSView *> *found = viewsWithIdentifier(page, ns(row.id));
        const NSUInteger want = row.page == where ? 1 : 0;
        CHECK_EQ(found.count, want, row.id);
        if (want == 0 || found.count != 1) continue;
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
}

// A page's (?) buttons in order: each topic, text and anchor.
struct Help {
    const char *topic;
    const char *text;
    NSView *anchor;
};

void checkHelps(SimPlaylistPrefsControls *c, const std::vector<Help> &helps, const char *png) {
    CHECK_EQ(c.helpButtons.count, helps.size(), "one each");
    for (size_t i = 0; i < helps.size() && i < c.helpButtons.count; i++) {
        NSButton *button = c.helpButtons[i];
        CHECK(button.bezelStyle == NSBezelStyleHelpButton, helps[i].topic);
        CHECK([button.accessibilityLabel isEqualToString:[@"Help: " stringByAppendingString:ns(helps[i].topic)]],
              "Help: <topic>");
        CHECK([popoverText(button) isEqualToString:shownText(helps[i].text)], "its text, formatted");
        CHECK(popoverFits(button), "its popover shows the whole text");
        NSTextView *view = popoverTextView(button);
        CHECK(view.selectable && !view.editable, "selectable, not editable");
        CHECK(NSWidth(view.superview.frame) == 368 && NSWidth(view.frame) == 340, "the popover 368 wide, its text 340");
        // For eyes: each popover as it shows, light and dark (no pixel goldens).
        for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
            NSView *content = view.superview;
            NSBitmapImageRep *rep = render(content, appearance);
            const std::string name = std::string(png) + std::to_string(i + 1) +
                                     (appearance == NSAppearanceNameAqua ? "-light.png" : "-dark.png");
            CHECK(rep != nil && writePNG(rep, name.c_str()), "rendered for eyes");
            content.appearance = nil;
        }
        CHECK(helps[i].anchor != nil && NSMinX(button.frame) >= NSMaxX(helps[i].anchor.frame), "right of its anchor");
    }
}

// Every typo warning whole in a pattern's line.
void checkTypoWarningsFit(SimPlaylistPrefsControls *c, NSTextField *line) {
    NSString *saved = line.stringValue;
    for (const simplaylist::PatternTypo &entry : simplaylist::kPatternTypos) {
        NSString *text = ns(simplaylist::patternTypoWarning(entry.typo).c_str());
        line.stringValue = text;
        const SimPlaylistPrefsLayoutReport report = [c layoutReport];
        CHECK(text.length > 0 && report.cut == 0 && report.previewsCut == 0, text.UTF8String);
    }
    line.stringValue = saved;
    CHECK_EQ([c layoutReport].cut, 0u, "and back");
}

void checkMainPage() {
    PrefsPageTestTarget *target = [[PrefsPageTestTarget alloc] init];
    NSView *page = [SimPlaylistPrefsPage newPage];
    CHECK(page.isFlipped, "a flipped page");
    SimPlaylistPrefsControls *c = [SimPlaylistPrefsPage buildInto:page target:target];
    [page layoutSubtreeIfNeeded];

    g_context = "the controls by id";
    checkRowControls(page, target, simplaylist::PrefsControl::Page::Main);
    for (NSString *other in @[SimPlaylistPrefsPresetId, SimPlaylistPrefsHeaderPatternId, SimPlaylistPrefsGroupPatternCheckboxId,
                              SimPlaylistPrefsGroupPatternId, SimPlaylistPrefsSubgroupPatternId,
                              SimPlaylistPrefsClearArtCacheId, SimPlaylistPrefsWelcomeSheetId, SimPlaylistPrefsLayoutLinePlaylistId, SimPlaylistPrefsCopyLineId]) {
        CHECK_EQ(viewsWithIdentifier(page, other).count, 1u, other.UTF8String);
    }
    for (NSString *other in @[SimPlaylistPrefsLibrarySortPatternId, SimPlaylistPrefsBrowsingId, SimPlaylistPrefsCopySearchLineId,
                              SimPlaylistPrefsCopyBrowserLineId, SimPlaylistPrefsCopyNowPlayingLineId,
                              SimPlaylistPrefsCopyFileInfoLineId]) {
        CHECK_EQ(viewsWithIdentifier(page, other).count, 0u, other.UTF8String);  // the Behavior page's
    }
    CHECK(c.librarySortPatternField == nil && c.librarySortNoteRow == nil && c.browsingCheckbox == nil,
          "the Behavior page's controls are nil here");
    CHECK([c viewWithIdentifier:@"display_size"] == c.displaySizePopup, "viewWithIdentifier: finds it");
    CHECK([c viewWithIdentifier:@"no_such_id"] == nil, "and nil for none");
    CHECK(c.headerPatternField.delegate == target, "the fields' delegate is the target");
    CHECK([c.headerPatternField.placeholderString isEqualToString:ns(prefs_text::kHeaderPatternPlaceholder)],
          "the header placeholder");
    CHECK([c.subgroupPatternField.placeholderString isEqualToString:ns(prefs_text::kSubgroupPatternPlaceholder)],
          "the subgroup placeholder");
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
    CHECK_EQ(c.cards.count, 6u, "six cards: five in the columns, Try JL Shell under them");
    struct Placed {
        const char *title;
        CGFloat x;
    };
    const CGFloat right = kMargin + kColumnWidth + kColumnGap;
    const Placed placed[] = {
        {prefs_text::kGroupingCard, kMargin}, {prefs_text::kTrackLinesCard, kMargin},  {prefs_text::kAlbumArtCard, kMargin},
        {prefs_text::kLayoutLinesCard, kMargin}, {prefs_text::kDisplayStyleCard, right},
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
            CHECK_DOUBLE_EQ(NSMinY(card.frame), 52.0, "a column's first card under the title row");
        }
        printf("    %s: %.0f pt at x %.0f\n", p.title, NSHeight(card.frame), NSMinX(card.frame));
        previous = card;
    }
    CHECK(findLabel(page, @"HEADERS AND GROUPS") == nil, "no Headers and Groups card (P10-1)");
    {
        // Display Style, top to bottom: the style and Rows' and Grid's options, List's group headers, the column header,
        // then the panel's glass background, album colors (P13 S1) and the welcome sheet at the card's end.
        NSBox *style = cardTitled(page, c.cards, prefs_text::kDisplayStyleCard);
        NSTextField *groupHeaders = findLabel(page, ns(prefs_text::kGroupHeadersSubsection));
        NSTextField *columnHeader = findLabel(page, ns(prefs_text::kColumnHeaderSubsection));
        NSTextField *panel = findLabel(page, ns(prefs_text::kPanelSubsection));
        NSView *order[] = {
            c.displayStylePopup, c.linkedStylePopup, c.searchStylePopup, c.radioStylePopup,  // the styles (A2b, S50)
            c.rowsGroupHeadersPopup, c.gridTileSizePopup,                                // the options
            groupHeaders, c.headerDisplayHeading, c.headerStylePopup, c.groupHeaderSpacingPopup,
            c.showGroupDurationCheckbox,                                                 // List's group headers
            columnHeader, c.headerSizePopup, c.headerAccentPopup,                        // the column header
            panel, c.glassBackgroundCheckbox, c.albumColorsCheckbox, c.welcomeSheetButton,  // the panel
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
              "Album spacing is in Display Style");
        CHECK([c.headerDisplayHeading.stringValue isEqualToString:ns(prefs_text::kHeaderDisplayHeading)],
              "Header display's heading");
        CHECK(findLabel(page, ns(prefs_text::kDisplayStyleHint)) != nil &&
                  findLabel(page, ns(prefs_text::kHeaderDisplayHint)) != nil &&
                  findLabel(page, ns(prefs_text::kKindStyleHint)) != nil,
              "the three hints shown");
        // The kinds' pop-ups (display-profiles design A.5): headed by the kind's name, Same as Playlists then the styles.
        CHECK(findLabel(page, ns(prefs_text::kLinkedStyleHeading)) != nil &&
                  findLabel(page, ns(prefs_text::kSearchStyleHeading)) != nil &&
                  findLabel(page, ns(prefs_text::kRadioStyleHeading)) != nil,
              "the kinds' headings");
        for (NSPopUpButton *kind : {c.linkedStylePopup, c.searchStylePopup, c.radioStylePopup}) {
            NSMutableArray<NSString *> *want = [NSMutableArray arrayWithObject:@"Same as Playlists"];
            [want addObjectsFromArray:c.displayStylePopup.itemTitles];
            CHECK(kind.numberOfItems == 4 && [kind.itemTitles isEqualToArray:want],
                  "Same as Playlists, then the Style pop-up's three");
        }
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
    CHECK(NSMaxX(c.layoutLineCopyButton.frame) <= kMargin + kColumnWidth - kCardPad + 0.001, "Copy Line right-aligned");
    g_context = "the page";
    CHECK(c.shellCard != nil && [c.cards indexOfObjectIdenticalTo:c.shellCard] == c.cards.count - 1, "Try JL Shell last");
    CHECK(cardTitled(page, c.cards, prefs_text::kTryShellCard) == c.shellCard, "its title in it");
    CHECK(c.shellGate == nil && c.shellGateHint == nil && c.shellRowLines.count == 0 && c.shellButtons.count == 0,
          "no gate and no row until the controller lays it out");
    CHECK_EQ(c.cardViews.count, 5u, "the five column cards' views recorded");
    {
        // Every page view is the title row's, one card's, or Try JL Shell's, once; each card's views hold its box.
        NSMutableArray<NSView *> *seen = [NSMutableArray arrayWithObjects:c.titleLabel, c.infoButton, c.suiteButton, nil];
        bool boxes = c.cardViews.count == 5;
        for (NSUInteger i = 0; i < c.cardViews.count && i < c.cards.count; i++) {
            boxes = boxes && [c.cardViews[i] indexOfObjectIdenticalTo:c.cards[i]] != NSNotFound;
            [seen addObjectsFromArray:c.cardViews[i]];
        }
        CHECK(boxes, "each card's views hold its box");
        NSUInteger shellViews = 0;
        for (NSView *view in page.subviews) {
            if ([seen indexOfObjectIdenticalTo:view] == NSNotFound && inside(c.shellCard.frame, view.frame)) shellViews++;
        }
        CHECK_EQ(seen.count + shellViews, page.subviews.count, "every view of the page in one of them");
    }
    g_context = "two columns as built";
    checkPlacement(c, 2);

    NSArray<NSView *> *subviewsAtStart = [page.subviews copy];
    NSArray<NSValue *> *framesAtStart = framesOf(page);
    for (int n : {2, 3, 4}) {
        g_context = std::to_string(n) + " columns";
        [c showColumns:n];
        checkPlacement(c, n);

        g_context = "the layout report, " + std::to_string(n) + " columns";
        for (int64_t style : {0, 1, 2, 3}) {
            [c showSpacingForHeaderStyle:style];
            const SimPlaylistPrefsLayoutReport report = [c layoutReport];
            CHECK_EQ(report.overlaps, 0u, "no overlap");
            CHECK_EQ(report.outside, 0u, "nothing outside its card or the page");
            CHECK_EQ(report.cut, 0u, "no text cut");
            CHECK_EQ(report.cards, 6u, "six cards");
            CHECK_EQ(report.help, 4u, "four (?) buttons");
            CHECK_EQ(report.helpTexts, 4u, "each with a text");
            CHECK_EQ(report.columns, (NSUInteger)n, "its columns");
            CHECK_DOUBLE_EQ(report.width, pageWidth(n), "as wide as its columns");
            CHECK_DOUBLE_EQ(report.height, c.pageHeight, "the page's height");
        }
        [c showSpacingForHeaderStyle:simplaylist_config::kDefaultHeaderDisplayStyle];

        g_context = "each control in its card, " + std::to_string(n) + " columns";
        NSBox *style = cardTitled(page, c.cards, prefs_text::kDisplayStyleCard);
        CHECK(style != nil && cardOf(c.cards, c.welcomeSheetButton) == style && cardOf(c.cards, c.headerStylePopup) == style &&
                  cardOf(c.cards, c.showGroupDurationCheckbox) == style && cardOf(c.cards, c.headerSizePopup) == style &&
                  cardOf(c.cards, c.headerAccentPopup) == style,
              "Welcome Sheet, Header display, Show album duration, Size and Accent in Display Style");
        CHECK(!NSIntersectsRect(c.groupHeaderSpacingPopup.frame, c.inlineAlbumSpacingPopup.frame) &&
                  !NSIntersectsRect(c.groupHeaderSpacingHeading.frame, c.albumSpacingHeading.frame) &&
                  cardOf(c.cards, c.inlineAlbumSpacingPopup) == style && cardOf(c.cards, c.groupHeaderSpacingPopup) == style,
              "the spacing controls have separate rows in Display Style");
        CHECK(cardOf(c.cards, c.displaySizePopup) == cardTitled(page, c.cards, prefs_text::kTrackLinesCard),
              "Row size in Track Lines");
        CHECK(cardOf(c.cards, c.albumArtSizeSlider) == cardTitled(page, c.cards, prefs_text::kAlbumArtCard),
              "the art size in Album Art");
        NSBox *lines = cardTitled(page, c.cards, prefs_text::kLayoutLinesCard);
        CHECK(lines != nil && cardOf(c.cards, c.layoutLineCopyButton) == lines &&
                  std::fabs(NSMaxX(c.layoutLineCopyButton.frame) - (NSMaxX(lines.frame) - kCardPad)) < 0.001,
              "Copy Line in Layout Lines, at its inner right edge");

        g_context = "the info button, " + std::to_string(n) + " columns";
        [page layoutSubtreeIfNeeded];
        CHECK_FLOAT_EQ(NSMaxX(c.infoButton.frame), pageWidth(n) - 20, "at the page's right edge less 20");
        CHECK(inside(page.bounds, c.infoButton.frame), "on the page");

        g_context = "the (?) buttons, " + std::to_string(n) + " columns";
        CHECK_EQ(c.helpButtons.count, 4u, "four");
        const char *const helpTopics[] = {prefs_text::kPatternSyntaxTopic, prefs_text::kGroupPatternTopic,
                                          prefs_text::kTryALineTopic, prefs_text::kTryShellTopic};
        bool helpsInOrder = c.helpButtons.count == std::size(helpTopics);
        for (NSUInteger i = 0; helpsInOrder && i < std::size(helpTopics); i++) {
            NSString *label = [@"Help: " stringByAppendingString:ns(helpTopics[i])];
            helpsInOrder = [c.helpButtons[i].accessibilityLabel isEqualToString:label] &&
                           popoverText(c.helpButtons[i]).length > 0;
        }
        CHECK(helpsInOrder, "in their order, each with its text");
        CHECK([popoverText(c.helpButtons[1]) isEqualToString:shownText(prefs_text::kGroupPatternHelp)],
              "the group pattern's text");

        if (n > 2) {
            g_context = "renders, " + std::to_string(n) + " columns";
            NSBitmapImageRep *light = render(page, NSAppearanceNameAqua);
            CHECK(light != nil && light.pixelsWide >= (NSInteger)pageWidth(n) && light.pixelsHigh >= (NSInteger)c.pageHeight,
                  "the whole page");
            const std::string name = "prefs-page-" + std::to_string(n) + "col-light.png";
            CHECK(writePNG(light, name.c_str()), "written for eyes");
            page.appearance = nil;
        }
    }

    g_context = "moved, never rebuilt (P10-D3)";
    {
        bool same = true;
        for (int n : {2, 3, 4, 3, 2, 4, 2}) {
            [c showColumns:n];
            same = same && c.columns == n && page.subviews.count == subviewsAtStart.count;
            for (NSUInteger i = 0; same && i < subviewsAtStart.count; i++) same = page.subviews[i] == subviewsAtStart[i];
        }
        CHECK(same, "across 2, 3, 4, 3, 2, 4, 2: the same views, in the same order");
        [page layoutSubtreeIfNeeded];
        CHECK(sameFrames(page, framesAtStart, 0.001), "and back at two, every one where it started");
        [c showColumns:2];
        CHECK(sameFrames(page, framesAtStart, 0), "two again moves nothing");
        [c showColumns:1];
        CHECK_EQ(c.columns, 2, "one is taken as two");
        [c showColumns:7];
        CHECK_EQ(c.columns, 4, "seven as four");
        [c showColumns:2];
        CHECK([c fitToUsableWidth:1100] && c.columns == 3, "fitToUsableWidth: 1100 shows three");
        CHECK(![c fitToUsableWidth:1100] && c.columns == 3, "and again does nothing");
        CHECK([c fitToUsableWidth:600] && c.columns == 2, "600 shows two");
        [page layoutSubtreeIfNeeded];
        CHECK(sameFrames(page, framesAtStart, 0.001), "where it started");
    }

    g_context = "List spacing controls";
    [c enableSettingsForDisplayStyle:simplaylist::kDisplayStyleList];
    for (NSInteger style : {2, 3, 1, 0}) {
        [c.headerStylePopup selectItemAtIndex:style];
        [c showSpacingForHeaderStyle:style];
        CHECK(!c.albumSpacingHeading.hidden && !c.inlineAlbumSpacingPopup.hidden && c.inlineAlbumSpacingPopup.enabled,
              "Album spacing is available for every List header");
        CHECK(!c.groupHeaderSpacingHeading.hidden && !c.groupHeaderSpacingPopup.hidden, "Header spacing stays in place");
        CHECK_EQ((bool)c.groupHeaderSpacingPopup.enabled, style < 2, "Only separate headings have adjustable spacing");
    }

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
        NSControl *always[] = {c.displayStylePopup,       c.linkedStylePopup,          c.searchStylePopup,
                               c.radioStylePopup,
                               c.showGroupDurationCheckbox, c.headerSizePopup,       c.headerAccentPopup,
                               c.glassBackgroundCheckbox, c.albumColorsCheckbox,       c.welcomeSheetButton};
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
            CHECK(on, "Style, the kinds' styles, Show album duration, the column header's Size and Accent, Glass "
                      "background, Album colors, Welcome Sheet: always");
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

    g_context = "the styles in use (display-profiles design M1)";
    {
        // An option is enabled while any panel can show its style: Main's, the linked playlists', the search view's or the
        // radios', a kind at Same as Playlists showing Main's. The pop-ups select the styles; -enableSettingsForSelectedStyles reads
        // them.
        struct Case {
            NSInteger main, linked, search, radio;  // the four pop-ups' items: Style's 0-2, the kinds' 0 (Same as) to 3
            bool list, rows, grid;
            const char *what;
        };
        const Case cases[] = {
            {0, 2, 0, 0, true, true, false, "List, linked Rows, the others Same as: List's and Rows' enabled"},
            {0, 0, 0, 0, true, false, false, "List and all Same as: List's alone"},
            {1, 0, 3, 0, false, true, true, "Rows, linked Same as, search Grid: Rows' and Grid's"},
            {2, 1, 0, 0, true, false, true, "Grid, linked List, search Same as: List's and Grid's"},
            {0, 0, 0, 2, true, true, false, "List, radios Rows: List's and Rows'"},
            {1, 2, 2, 2, false, true, false, "Rows everywhere: Rows' alone"},
        };
        const NSInteger was[] = {c.displayStylePopup.indexOfSelectedItem, c.linkedStylePopup.indexOfSelectedItem,
                                 c.searchStylePopup.indexOfSelectedItem, c.radioStylePopup.indexOfSelectedItem};
        for (const Case &k : cases) {
            [c.displayStylePopup selectItemAtIndex:k.main];
            [c.linkedStylePopup selectItemAtIndex:k.linked];
            [c.searchStylePopup selectItemAtIndex:k.search];
            [c.radioStylePopup selectItemAtIndex:k.radio];
            [c enableSettingsForSelectedStyles];
            const bool got = (bool)c.headerStylePopup.enabled == k.list && (bool)c.rowsGroupHeadersPopup.enabled == k.rows &&
                             (bool)c.gridTileSizePopup.enabled == k.grid &&
                             (bool)c.inlineAlbumSpacingPopup.enabled == k.list;
            CHECK(got, k.what);
            CHECK([c.rowsGroupHeadersHeading.textColor isEqual:k.rows ? [NSColor labelColor] : [NSColor disabledControlTextColor]],
                  "Rows' heading with its pop-up");
        }
        [c.displayStylePopup selectItemAtIndex:was[0]];
        [c.linkedStylePopup selectItemAtIndex:was[1]];
        [c.searchStylePopup selectItemAtIndex:was[2]];
        [c.radioStylePopup selectItemAtIndex:was[3]];
        [c enableSettingsForDisplayStyle:simplaylist::kDisplayStyleList];
    }

    g_context = "the (?) buttons";
    // Try JL Shell's (?) until the controller lays the card out: the files named inside the profile folder.
    const std::string shellHelp = simplaylist::shellTrialHelpText("", true);
    checkHelps(c, {
        {prefs_text::kPatternSyntaxTopic, prefs_text::kPatternSyntaxHelp, findLabel(page, ns(prefs_text::kHeaderPatternHeading))},
        {prefs_text::kGroupPatternTopic, prefs_text::kGroupPatternHelp, c.groupPatternCheckbox},
        {prefs_text::kTryALineTopic, prefs_text::kTryALineHelp, findLabel(page, ns(prefs_text::kLayoutLinesCard).uppercaseString)},
        {prefs_text::kTryShellTopic, shellHelp.c_str(), findLabel(page, ns(prefs_text::kTryShellBadge).uppercaseString)},
    }, "prefs-help-");
    CHECK(c.helpButtons.lastObject == c.shellHelpButton, "Try JL Shell's last");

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
    // P10-D6: a view must lie in its own card, and a view of no card is outside, at every count.
    for (int n : {2, 3, 4}) {
        g_context = "the report can fail, " + std::to_string(n) + " columns";
        [c showColumns:n];
        NSBox *art = cardTitled(page, c.cards, prefs_text::kAlbumArtCard);
        NSBox *grouping = cardTitled(page, c.cards, prefs_text::kGroupingCard);
        const NSRect saved = c.dimParenthesesCheckbox.frame;
        c.dimParenthesesCheckbox.frame = NSMakeRect(NSMinX(art.frame) + kCardPad, NSMaxY(art.frame) - kCardPad - 20, 60,
                                                    NSHeight(saved));
        CHECK(inside(art.frame, c.dimParenthesesCheckbox.frame) && [c layoutReport].outside > 0,
              "a Track Lines control moved into Album Art's card is outside its own");
        c.dimParenthesesCheckbox.frame = saved;
        const NSRect help = c.helpButtons[0].frame;
        c.helpButtons[0].hidden = YES;
        c.helpButtons[0].frame = NSOffsetRect(help, kColumnWidth, 0);
        CHECK([c layoutReport].outside > 0, "a hidden view out of its card too");
        c.helpButtons[0].frame = help;
        c.helpButtons[0].hidden = NO;
        NSView *stray = [[NSView alloc] initWithFrame:NSInsetRect(grouping.frame, 40, 40)];
        [page addSubview:stray];
        CHECK([c layoutReport].outside > 0, "a view added inside Grouping after the build is in no card");
        [stray removeFromSuperview];
        const SimPlaylistPrefsLayoutReport report = [c layoutReport];
        CHECK_EQ(report.overlaps + report.outside + report.cut, 0u, "and back");
    }
    [c showColumns:2];

    g_context = "each card's labels fit (P9-Q)";
    {
        // Every text a pattern's line can show but a preview: a typo warning. A field's note shows in the row under the
        // line (P11-2, checkNoteRows).
        for (NSTextField *line in @[c.headerPatternLine, c.groupPatternLine, c.subgroupPatternLine]) {
            checkTypoWarningsFit(c, line);
        }
    }

    g_context = "the report sees a label cut at its last line (P9-Q)";
    {
        NSTextField *header = c.headerPatternLine;
        header.stringValue = [ns(prefs_text::kPreviewPrefix)
            stringByAppendingFormat:@"%@ %@", ns(prefs_text::kLibrarySortNote), ns(prefs_text::kCoverCacheHint)];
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

// The Behavior page (S47): two cards side by side at every pane width.
void checkBehaviorPlacement(SimPlaylistPrefsControls *c) {
    NSView *page = c.page;
    CHECK(c.columns == 2 && c.cards.count == 2 && c.cardViews.count == 2 && c.columnBottoms.count == 2,
          "two cards, two columns");
    if (c.cards.count != 2) return;
    const char *const titles[] = {prefs_text::kBehaviorCard, simplaylist::kBrowsingSearchCardTitle};
    CGFloat lowest = 0;
    for (int i = 0; i < kBehaviorCards; i++) {
        NSBox *card = c.cards[i];
        // The page's title may read as the first card's does, but not in capitals.
        CHECK(cardTitled(page, c.cards, titles[i]) == card, titles[i]);
        CHECK(NSMinX(card.frame) == kMargin + i * (kColumnWidth + kColumnGap) && NSMinY(card.frame) == 52 &&
                  NSWidth(card.frame) == kColumnWidth,
              "the only card of its column, under the title row, 302 wide");
        CHECK(std::fabs(c.columnBottoms[i].doubleValue - NSMaxY(card.frame)) < 0.001, "its column's bottom");
        lowest = std::max(lowest, NSMaxY(card.frame));
    }
    CHECK(c.shellCard == nil && std::fabs(c.pageHeight - (lowest + kMargin)) < 0.001,
          "no Try JL Shell: the page ends kMargin under the taller card");
    CHECK(NSEqualRects(page.frame, NSMakeRect(0, 0, pageWidth(2), c.pageHeight)), "660 wide");
}

void checkBehaviorPage() {
    PrefsPageTestTarget *target = [[PrefsPageTestTarget alloc] init];
    NSView *page = [SimPlaylistPrefsPage newPage];
    SimPlaylistPrefsControls *c = [SimPlaylistPrefsPage buildBehaviorInto:page target:target];
    [page layoutSubtreeIfNeeded];

    g_context = "Behavior: the controls by id";
    CHECK([c.titleLabel.stringValue isEqualToString:ns(prefs_text::kBehaviorPageTitle)], "the page's title");
    checkRowControls(page, target, simplaylist::PrefsControl::Page::Behavior);
    for (NSString *other in @[SimPlaylistPrefsLibrarySortPatternId, SimPlaylistPrefsBrowsingId, SimPlaylistPrefsCopySearchLineId,
                              SimPlaylistPrefsCopyBrowserLineId, SimPlaylistPrefsCopyNowPlayingLineId,
                              SimPlaylistPrefsCopyFileInfoLineId]) {
        CHECK_EQ(viewsWithIdentifier(page, other).count, 1u, other.UTF8String);
    }
    CHECK(c.presetPopup == nil && c.headerPatternNoteRow == nil && c.displaySizePopup == nil,
          "SimPlaylist's page's controls are nil here");
    CHECK(c.librarySortPatternField.delegate == target, "the field's delegate is the target");
    CHECK([c.librarySortPatternField.placeholderString
              isEqualToString:ns(simplaylist_config::kDefaultLibrarySelectionSortPattern)],
          "the library field's placeholder is the default pattern");

    g_context = "Behavior: the cards";
    checkBehaviorPlacement(c);
    for (NSBox *card in c.cards) {
        printf("    Behavior page, card at x %.0f: %.0f pt\n", NSMinX(card.frame), NSHeight(card.frame));
    }
    {
        // The first card, top to bottom: playback, clicks on links (S47), the library selection, Finder, troubleshooting.
        NSView *order[] = {
            findLabel(page, ns(prefs_text::kPlaybackSubsection)), c.preserveQueueCheckbox, c.keepPlayingPlaylistCheckbox,
            findLabel(page, ns(prefs_text::kClicksSubsection)), findLabel(page, ns(prefs_text::kLinkClickHeading)),
            c.linkClickPopup, findLabel(page, ns(prefs_text::kLinkClickHint)),
            findLabel(page, ns(prefs_text::kLibrarySubsection)), c.sortLibrarySelectionCheckbox, c.librarySortPatternField,
            c.librarySortNote,
            findLabel(page, ns(prefs_text::kFinderSubsection)), c.finderOpenBehaviorPopup, c.dragToFinderMoveCheckbox,
            findLabel(page, ns(prefs_text::kTroubleshootingSubsection)), c.debugRenderingCheckbox,
        };
        bool all = true, ordered = true;
        for (size_t i = 0; i < std::size(order); i++) {
            all = all && order[i] != nil && cardOf(c.cards, order[i]) == c.cards[0];
            if (i > 0 && order[i] && order[i - 1]) {
                ordered = ordered && NSMinY(order[i].frame) >= NSMaxY(order[i - 1].frame) - 0.001;
            }
        }
        CHECK(all, "each in the first card");
        CHECK(ordered, "in that order, top to bottom");
    }
    {
        // Browsing and Search (S20, U2-2): the switch, the engine, the search mode and the split under it (S43), shown as
        // the engine is, and the four panel lines (File Info's, display-profiles B.5) in one card, each control with its id
        // and its action, the buttons at the inner right edge, one width, and in this order top to bottom.
        g_context = "Browsing and Search";
        NSBox *card = cardTitled(page, c.cards, simplaylist::kBrowsingSearchCardTitle);
        CHECK(card != nil && c.cards.count == 2 && c.cards[1] == card, "the page's second card");
        NSButton *box = c.browsingCheckbox;
        CHECK(box != nil && cardOf(c.cards, box) == card && [box.title isEqualToString:ns(simplaylist::kBrowsingCheckboxTitle)],
              "the Browsing checkbox, with D210's wording");
        CHECK([box.identifier isEqualToString:SimPlaylistPrefsBrowsingId] && box.action == @selector(browsingChanged:),
              "its id and action");
        CHECK(findLabel(page, ns(simplaylist::kBrowsingNote)) != nil, "D210's note under it");
        NSPopUpButton *engine = c.searchEnginePopup;
        CHECK(engine != nil && cardOf(c.cards, engine) == card && engine.numberOfItems == 2 &&
                  [engine.itemTitles[0] isEqualToString:@"foobar2000"] &&
                  [engine.itemTitles[1] isEqualToString:@"SimPlaylist (fast)"] &&
                  engine.action == @selector(searchEngineChanged:),
              "the engine pop-up: foobar2000, SimPlaylist (fast)");
        NSTextField *engineHint = findLabel(page, ns(simplaylist::kSearchEngineHint));
        CHECK(engineHint != nil, "the engine's hint");
        NSPopUpButton *mode = c.searchModePopup;
        CHECK(mode != nil && cardOf(c.cards, mode) == card && mode.numberOfItems == 2 &&
                  [mode.itemTitles[0] isEqualToString:ns(simplaylist::kSearchModeItems[0])] &&
                  [mode.itemTitles[1] isEqualToString:ns(simplaylist::kSearchModeItems[1])] &&
                  [mode.identifier isEqualToString:@"search_mode"] && mode.action == @selector(searchModeChanged:),
              "the search mode's pop-up, its id and action");
        NSTextField *modeHeading = findLabel(page, ns(simplaylist::kSearchModeHeading));
        NSTextField *modeHint = findLabel(page, ns(simplaylist::kSearchModeHint));
        NSButton *split = c.searchSplitLocalCheckbox;
        CHECK(split != nil && cardOf(c.cards, split) == card &&
                  [split.title isEqualToString:ns(simplaylist::kSplitLocalTitle)] &&
                  [split.toolTip isEqualToString:ns(simplaylist::kSplitLocalToolTip)] &&
                  [split.identifier isEqualToString:@"search_split_local"] &&
                  split.action == @selector(searchSplitLocalChanged:),
              "the split's checkbox, its tooltip, id and action");
        NSTextField *splitHint = findLabel(page, ns(simplaylist::kSplitLocalHint));
        NSTextField *linesHeading = findLabel(page, ns(simplaylist::kPanelLinesHeading));
        const NSArray<NSView *> *order = @[engine, engineHint ?: page, modeHeading ?: page, mode, modeHint ?: page, split,
                                           splitHint ?: page, linesHeading ?: page];
        for (NSUInteger i = 1; i < order.count; i++) {
            CHECK(order[i] != page && NSMinY(order[i].frame) >= NSMaxY(order[i - 1].frame) - 0.001,
                  "under the engine, top to bottom: the mode, its hint, the split, its hint, then the panel lines");
        }
        for (NSView *view in order) CHECK(view.hidden == engine.hidden, "shown exactly when the engine's pop-up is");
        CHECK_EQ([NSApp sendAction:mode.action to:mode.target from:mode] ? 1 : 0, 1, "the mode's action reaches the target");
        CHECK_EQ([NSApp sendAction:split.action to:split.target from:split] ? 1 : 0, 1, "and the split's");
        struct Expected {
            NSButton *button;
            const char *title;
            NSString *identifier;
            SEL action;
        };
        const Expected lines[] = {
            {c.searchLineCopyButton, simplaylist::kCopySearchLineTitle, SimPlaylistPrefsCopySearchLineId,
             @selector(copySearchPanelLine:)},
            {c.browserLineCopyButton, simplaylist::kCopyBrowserLineTitle, SimPlaylistPrefsCopyBrowserLineId,
             @selector(copyBrowserPanelLine:)},
            {c.nowPlayingLineCopyButton, simplaylist::kCopyNowPlayingLineTitle, SimPlaylistPrefsCopyNowPlayingLineId,
             @selector(copyNowPlayingPanelLine:)},
            {c.fileInfoLineCopyButton, simplaylist::kCopyFileInfoLineTitle, SimPlaylistPrefsCopyFileInfoLineId,
             @selector(copyFileInfoPanelLine:)},
        };
        CHECK_EQ(std::size(lines), 4u, "four panel lines");
        CGFloat above = NSMaxY(splitHint ? splitHint.frame : split.frame);
        for (const Expected &line : lines) {
            NSButton *button = line.button;
            CHECK(button != nil && cardOf(c.cards, button) == card && [button.title isEqualToString:ns(line.title)] &&
                      [button.identifier isEqualToString:line.identifier] && button.action == line.action,
                  line.title);
            CHECK(card != nil && std::fabs(NSMaxX(button.frame) - (NSMaxX(card.frame) - kCardPad)) < 0.001,
                  "at the card's inner right edge");
            CHECK(NSMinY(button.frame) >= above - 0.001, "under the one before");
            CHECK(button != nil && lines[0].button != nil &&
                      std::fabs(NSWidth(button.frame) - NSWidth(lines[0].button.frame)) < 0.001,
                  "one width, the widest's");
            CHECK_EQ([NSApp sendAction:line.action to:button.target from:button] ? 1 : 0, 1, "its action reaches the target");
            above = NSMaxY(button.frame);
        }
    }
    {
        // The longest checkbox title wraps onto a second line rather than being cut (13 pt, 274 wide).
        NSButton *drag = c.dragToFinderMoveCheckbox;
        const bool oneLine = std::ceil([drag.cell cellSizeForBounds:NSMakeRect(0, 0, 10000, 100)].width) <= NSWidth(drag.frame);
        CHECK(oneLine || (drag.cell.wraps && NSHeight(drag.frame) > 18), "Drag to Finder's title on one line or wrapped");
        NSTextField *warning = findLabel(page, ns(prefs_text::kDragToFinderMoveWarning));
        CHECK(warning != nil && NSMinY(warning.frame) >= NSMaxY(drag.frame), "its warning under it");
        CHECK([warning.textColor isEqual:[NSColor systemOrangeColor]], "in orange");
    }


    g_context = "Behavior: every view in a card";
    {
        NSMutableArray<NSView *> *seen = [NSMutableArray arrayWithObjects:c.titleLabel, c.infoButton, c.suiteButton, nil];
        for (NSArray<NSView *> *views in c.cardViews) [seen addObjectsFromArray:views];
        CHECK_EQ(seen.count, page.subviews.count, "the title row's or one card's, once");
        const SimPlaylistPrefsLayoutReport report = [c layoutReport];
        CHECK_EQ(report.overlaps + report.outside + report.cut, 0u, "no overlap, nothing outside, no text cut");
        CHECK(report.cards == 2 && report.columns == 2 && report.help == 2 && report.helpTexts == 2,
              "two cards, two (?) with their texts");
        CHECK(report.width == pageWidth(2) && report.height == c.pageHeight, "the page's size");
        CHECK_FLOAT_EQ(NSMaxX(c.infoButton.frame), pageWidth(2) - 20, "the info button at the right edge less 20");
    }

    g_context = "Behavior: two columns at every width";
    {
        NSArray<NSValue *> *frames = framesOf(page);
        for (NSInteger n : {3, 4, 2}) {
            [c showColumns:n];
            CHECK(c.columns == 2 && sameFrames(page, frames, 0), "asked for another count: nothing moves");
        }
        CHECK(![c fitToUsableWidth:1400] && sameFrames(page, frames, 0), "nor by a pane's width");
        NSView *other = [SimPlaylistPrefsPage newPage];
        NSScrollView *scroll = [SimPlaylistPrefsPage scrollViewForPage:other];
        scroll.frame = NSMakeRect(0, 0, 1400, 800);
        SimPlaylistPrefsControls *wide = [SimPlaylistPrefsPage buildBehaviorInto:other target:target];
        CHECK_DOUBLE_EQ(NSWidth(other.frame), pageWidth(2), "built into a 1400 pt pane: 660");
        scroll.frame = NSMakeRect(0, 0, 1500, 800);
        CHECK(NSWidth(other.frame) == pageWidth(2) && wide.columns == 2, "and as it widens");
    }

    g_context = "Behavior: the (?) buttons";
    checkHelps(c, {
        {prefs_text::kKeepPlayingTopic, prefs_text::kKeepPlayingHelp, c.keepPlayingPlaylistCheckbox},
        {simplaylist::kPanelLinesTopic, simplaylist::kPanelLinesHelp, findLabel(page, ns(simplaylist::kPanelLinesHeading))},
    }, "prefs-behavior-help-");

    g_context = "Behavior: each card's labels fit (P9-Q)";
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
        checkTypoWarningsFit(c, library);
    }

    g_context = "Behavior: the report sees a label cut at its last line (P9-Q)";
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
    }

    g_context = "Behavior: renders";
    NSBitmapImageRep *light = render(page, NSAppearanceNameAqua);
    NSBitmapImageRep *dark = render(page, NSAppearanceNameDarkAqua);
    CHECK(light && dark && differingSamples(light, dark) > 100, "light and dark, and they differ");
    CHECK(writePNG(light, "prefs-behavior-light.png") && writePNG(dark, "prefs-behavior-dark.png"), "written for eyes");
}

void checkCustomColumnsPage() {
    PrefsPageTestTarget *target = [[PrefsPageTestTarget alloc] init];
    NSView *page = [SimPlaylistPrefsPage newPage];
    SimPlaylistCustomColumnsControls *c = [SimPlaylistPrefsPage buildCustomColumnsInto:page target:target];
    [page layoutSubtreeIfNeeded];

    g_context = "Custom Columns";
    CHECK_EQ(c.cards.count, 1u, "one card");
    NSBox *card = c.cards.firstObject;
    CHECK(NSEqualRects(card.frame, NSMakeRect(kMargin, 52, pageWidth(2) - 2 * kMargin, NSHeight(card.frame))),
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
    CHECK_DOUBLE_EQ(NSMinY(c.addRemoveControl.frame), NSMaxY(c.tableScrollView.frame) + 6, "6 under it");
    CHECK(NSEqualSizes(c.addRemoveControl.frame.size, NSMakeSize(48, 24)), "48 x 24");
    CHECK([c.addRemoveControl widthForSegment:0] == 24 && [c.addRemoveControl widthForSegment:1] == 24, "half each");
    CHECK_DOUBLE_EQ(NSMaxY(card.frame), NSMaxY(c.addRemoveControl.frame) + kCardPad, "the card ends under it");
    CHECK_DOUBLE_EQ(NSHeight(c.hintLabel.frame), 14, "a line for the hint");
    CHECK_DOUBLE_EQ(NSMinY(c.tableScrollView.frame), NSMaxY(c.hintLabel.frame) + 8, "and the table 8 under it");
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
    simplaylist::ShellElements elements;  // what the drawing is given
};

// Lays the card out and checks it: what -layoutReport says, where everything is, and what the row put in it.
void layoutAndCheckShellCard(ShellLayoutCheck &k, const simplaylist::ShellCardInputs &in, NSView *gate, const char *what) {
    using namespace simplaylist;
    SimPlaylistPrefsControls *c = k.c;
    const ShellCardRow row = shellCardRow(in);
    const std::string help = shellTrialHelpText(in.profile, shellWayBackCopies(in));
    SimPlaylistShellPreviewButton *oldPreview = c.shellPreview;
    [c layoutShellCard:row help:ns(help.c_str()) gate:gate elements:k.elements];
    g_context = "Try JL Shell, " + std::to_string(c.columns) + " columns: " + what;

    const SimPlaylistPrefsLayoutReport report = [c layoutReport];
    CHECK_EQ(report.overlaps, 0u, "no overlap");
    CHECK_EQ(report.outside, 0u, "nothing outside its card or the page");
    CHECK_EQ(report.cut, 0u, "no text cut");
    CHECK(report.cards == 6 && report.help == 4 && report.helpTexts == 4, "six cards, four (?) with their texts");
    CHECK_DOUBLE_EQ(report.height, c.pageHeight, "the report's height is the page's");
    CHECK(report.columns == (NSUInteger)c.columns && report.width == pageWidth((int)c.columns), "the page's columns and width");

    NSBox *card = c.shellCard;
    CHECK(card != nil && c.cards.lastObject == card, "the card, last");
    CHECK_FLOAT_EQ(NSMinY(card.frame), k.top, "at the same place");
    CHECK_FLOAT_EQ(NSMinY(card.frame), lowestBottom(c) + kCardGap, "kCardGap under the lowest column");
    CHECK_DOUBLE_EQ(NSMinX(card.frame), kMargin, "at the left");
    CHECK_DOUBLE_EQ(NSWidth(card.frame), pageWidth(2) - 2 * kMargin, "two columns wide, 620, at every count");
    CHECK_DOUBLE_EQ(NSWidth(c.page.frame), pageWidth((int)c.columns), "the page as wide as its columns");
    bool othersStill = c.cards.count == k.otherCards.count + 1;
    for (NSUInteger i = 0; othersStill && i < k.otherCards.count; i++) {
        othersStill = NSEqualRects(c.cards[i].frame, k.otherCards[i].rectValue);
    }
    CHECK(othersStill, "the other cards where they were");
    CHECK_DOUBLE_EQ(c.pageHeight, NSMaxY(card.frame) + kMargin, "the page ends kMargin under the card");
    CHECK_DOUBLE_EQ(NSHeight(c.page.frame), c.pageHeight, "and the page's frame with it");
    CHECK([popoverText(c.shellHelpButton) isEqualToString:shownText(help.c_str())],
          "the (?) text, the profile's paths in it");
    CHECK([popoverText(c.shellHelpButton) hasSuffix:ns(simplaylist::shellManualRestoreText(in.profile,
                                                                                          shellWayBackCopies(in)).c_str())],
          "the paths as they are");
    CHECK(inside(card.frame, c.shellHelpButton.frame), "the (?) in the card");

    // The drawing (P16): at the card's top right, level with the title, the intro narrowed beside it (R4).
    SimPlaylistShellPreviewButton *preview = c.shellPreview;
    NSTextField *intro = c.shellIntro;
    const CGFloat inner = [SimPlaylistPrefsPage shellCardInnerWidth];
    CHECK(preview != nil && preview != oldPreview && preview.superview == c.page && oldPreview.superview == nil,
          "a new drawing on the page, the old one gone");
    CHECK([preview.identifier isEqualToString:SimPlaylistPrefsShellPreviewId] &&
              [c viewWithIdentifier:SimPlaylistPrefsShellPreviewId] == preview,
          "found by its id");
    CHECK(NSWidth(preview.frame) == 176 && NSHeight(preview.frame) == 110, "176 x 110");
    CHECK_DOUBLE_EQ(NSMaxX(preview.frame), NSMaxX(card.frame) - kCardPad, "its right edge at the card's inner edge");
    CHECK_DOUBLE_EQ(NSMinY(preview.frame), NSMinY(card.frame) + kCardPad, "its top level with the title's");
    CHECK(inside(card.frame, preview.frame), "in the card");
    CHECK(preview.installed == simplaylist::shell_preview::installedFrom(k.elements), "dashing what doesn't resolve");
    CHECK([preview.toolTip isEqualToString:ns(prefs_text::kShellPreviewTooltip)] &&
              [preview.accessibilityLabel isEqualToString:ns(prefs_text::kShellPreviewTooltip)],
          "its tooltip and accessibility label");
    CHECK(preview.target == preview && preview.action == @selector(togglePopover:) &&
              [NSApp sendAction:preview.action to:preview.target from:preview] && !preview.popover.shown,
          "a click toggles its popover, which shows nothing with no window");
    CHECK(intro != nil && [intro.stringValue isEqualToString:ns(prefs_text::kTryShellIntro)], "the intro");
    CHECK(NSMinX(intro.frame) == NSMinX(card.frame) + kCardPad && NSWidth(intro.frame) == inner - 176 - 16 &&
              NSMaxX(intro.frame) + 16 == NSMinX(preview.frame),
          "the intro 16 left of it, only the intro narrowed");
    const CGFloat underTop = std::max(NSMaxY(intro.frame), NSMaxY(preview.frame));
    CHECK_DOUBLE_EQ(underTop, NSMaxY(preview.frame), "the drawing ends lower than the intro");

    CHECK(c.shellGate == gate, "the gate given, or none");
    if (gate) {
        CHECK(gate.superview == c.page && inside(card.frame, gate.frame), "the gate in the card");
        CHECK(NSMinY(gate.frame) >= underTop, "under the drawing and the intro");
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
    CGFloat below = gate ? NSMaxY(c.shellGateHint.frame) : underTop;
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
    // The page in n columns, and where the card must stay: under the lowest column, the other cards still.
    auto showColumns = [&](int n) {
        [c showColumns:n];
        NSMutableArray<NSValue *> *others = [NSMutableArray array];
        for (NSBox *card in c.cards) {
            if (card != c.shellCard) [others addObject:[NSValue valueWithRect:card.frame]];
        }
        k.otherCards = others;
        k.top = lowestBottom(c) + kCardGap;
    };
    showColumns(2);
    CHECK_DOUBLE_EQ(k.top, NSMinY(c.shellCard.frame), "as built, under the lowest of two columns");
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

    // Every mode, gate and note at 2, 3 and 4 columns (P10-2), the drawing given nothing resolving at two and four, every
    // panel at three, and the sidebar alone with Album Art (which changes nothing) along the way.
    ShellElements everything;
    everything.albumArt = everything.spectrum = everything.plorg = everything.biography = everything.playbackControls =
        everything.waveformSeekbar = true;
    for (int columns : {2, 3, 4}) {
        showColumns(columns);
        k.elements = columns == 3 ? everything : ShellElements{};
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
                // P11-1: a profile path holding the (?) markup's characters shows in the popover as it is.
                layoutAndCheckShellCard(k, inputs(mode, resolves, ShellCardNotice::None, "/Volumes/[Music](https://e.org)/`x`"),
                                        nil, (std::string(shellTrialModeName(mode)) + ", markup in the path").c_str());
            }
        }
        k.elements.plorg = k.elements.albumArt = true;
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
    }
    showColumns(2);
    k.elements = ShellElements{};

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
    const ShellElements none;
    [c layoutShellCard:row help:help gate:gate elements:none];
    CHECK_EQ(gate.refreshes, 0, "laid out with no window: not asked, as the page opens");

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 600)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:YES];
    window.releasedWhenClosed = NO;
    [window.contentView addSubview:scroll];
    CHECK_EQ(gate.refreshes, 1, "the page into the window: asked once");
    CHECK_EQ(gate.refreshesWithoutWindow, 0, "with the gate in the window by then");

    [c layoutShellCard:row help:help gate:gate elements:none];
    CHECK_EQ(gate.refreshes, 1, "laid out again with the same gate: it stays, nothing asked");
    [c layoutShellCard:row help:help gate:nil elements:none];
    CHECK_EQ(gate.refreshes, 1, "the gate taken off: nothing asked");
    [c layoutShellCard:row help:help gate:gate elements:none];
    CHECK_EQ(gate.refreshes, 2, "a gate laid onto the page in its window: asked");
    CHECK_EQ(gate.refreshesWithoutWindow, 0, "in the window");

    NSView *plain = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 62)];
    [c layoutShellCard:row help:help gate:plain elements:none];
    CHECK(c.shellGate == plain, "a gate that doesn't answer refreshInWindow is laid out all the same");

    [c layoutShellCard:row help:help gate:gate elements:none];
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

// P10-2: the page in the scroll view the controller makes, in a borderless window never ordered in, its content view a
// plain view holding the scroll view as the host's pane holds it (width and height sizable).
struct ColumnsWindow {
    NSWindow *window;
    NSScrollView *scroll;
    NSView *page;
    SimPlaylistPrefsControls *c;
};

ColumnsWindow columnsWindow(PrefsPageTestTarget *target, CGFloat width, CGFloat height) {
    ColumnsWindow w;
    w.page = [SimPlaylistPrefsPage newPage];
    w.scroll = [SimPlaylistPrefsPage scrollViewForPage:w.page];  // first, as the controller's loadView
    w.c = [SimPlaylistPrefsPage buildInto:w.page target:target];
    w.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                           styleMask:NSWindowStyleMaskBorderless
                                             backing:NSBackingStoreBuffered
                                               defer:YES];
    w.window.releasedWhenClosed = NO;
    NSView *pane = w.window.contentView;
    w.scroll.frame = pane.bounds;  // the host: its frame from the pane, then into it
    [pane addSubview:w.scroll];
    return w;
}

void resize(ColumnsWindow &w, CGFloat width, CGFloat height) {
    [w.window setContentSize:NSMakeSize(width, height)];
    [w.window layoutIfNeeded];
}

void checkColumnsInScrollView() {
    PrefsPageTestTarget *target = [[PrefsPageTestTarget alloc] init];
    auto pane = [](CGFloat pageWidthAsked) { return [SimPlaylistPrefsPage paneWidthForPageWidth:pageWidthAsked]; };

    g_context = "columns: the host's path (P10-D5)";
    {
        const CGFloat scroller = pane(0);
        CHECK(scroller > 0 && scroller < 40, "a legacy scroller's width taken off");
        printf("    legacy scroller %.0f pt: 3 columns from a %.0f pt pane, 4 from %.0f, back to 3 under %.0f, 2 under %.0f\n",
               scroller, pane(pageWidth(3) + kColumnHysteresis), pane(pageWidth(4) + kColumnHysteresis), pane(pageWidth(4)),
               pane(pageWidth(3)));
        NSView *page = [SimPlaylistPrefsPage newPage];
        NSScrollView *scroll = [SimPlaylistPrefsPage scrollViewForPage:page];
        SimPlaylistPrefsControls *c = [SimPlaylistPrefsPage buildInto:page target:target];
        CHECK_EQ(c.columns, 2, "built into the scroll view as made: two");
        scroll.frame = NSMakeRect(0, 0, pane(pageWidth(3) + kColumnHysteresis) - 0.5, 800);
        CHECK_EQ(c.columns, 2, "a frame half a point short: still two");
        scroll.frame = NSMakeRect(0, 0, pane(pageWidth(3) + kColumnHysteresis), 800);
        CHECK_EQ(c.columns, 3, "setFrame: at 978 + 16 past the scroller: three");
        CHECK_DOUBLE_EQ(NSWidth(page.frame), pageWidth(3), "978 wide");
        [scroll setFrameSize:NSMakeSize(pane(pageWidth(3)) - 1, 800)];
        CHECK_EQ(c.columns, 2, "setFrameSize: under 978: two");

        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, pane(pageWidth(2)), 800)
                                                       styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered
                                                           defer:YES];
        window.releasedWhenClosed = NO;
        scroll.frame = window.contentView.bounds;
        [window.contentView addSubview:scroll];
        [window setContentSize:NSMakeSize(pane(pageWidth(4) + kColumnHysteresis), 800)];
        CHECK_EQ(c.columns, 4, "the window widened to 1296 + 16 past the scroller: four, through autoresizing");
        CHECK_DOUBLE_EQ(NSWidth(page.frame), pageWidth(4), "1296 wide");
        // A window keeps whole points: a point under, not half.
        [window setContentSize:NSMakeSize(pane(pageWidth(4)) - 1, 800)];
        CHECK_EQ(c.columns, 3, "a point under 1296: three");
        [window setContentSize:NSMakeSize(pane(pageWidth(4) + kColumnHysteresis) - 1, 800)];
        CHECK_EQ(c.columns, 3, "inside the band: still three, no flapping");
        [window setContentSize:NSMakeSize(500, 800)];
        CHECK_EQ(c.columns, 2, "a 500 pt pane: two");
        CHECK_DOUBLE_EQ(NSWidth(page.frame), pageWidth(2), "660 wide, scrolling sideways");
        CHECK(NSWidth(scroll.contentView.bounds) < NSWidth(page.frame), "narrower than the page");
        [scroll removeFromSuperview];
        [window close];
    }

    g_context = "columns: built into a wide scroll view";
    {
        NSView *page = [SimPlaylistPrefsPage newPage];
        NSScrollView *scroll = [SimPlaylistPrefsPage scrollViewForPage:page];
        scroll.frame = NSMakeRect(0, 0, 1100, 800);
        SimPlaylistPrefsControls *c = [SimPlaylistPrefsPage buildInto:page target:target];
        CHECK_EQ(c.columns, 3, "three as buildInto: returns");
        CHECK_EQ([c layoutReport].overlaps + [c layoutReport].outside + [c layoutReport].cut, 0u, "clean");
        NSView *columnsPage = [SimPlaylistPrefsPage newPage];
        NSScrollView *columnsScroll = [SimPlaylistPrefsPage scrollViewForPage:columnsPage];
        SimPlaylistCustomColumnsControls *columns = [SimPlaylistPrefsPage buildCustomColumnsInto:columnsPage target:target];
        columnsScroll.frame = NSMakeRect(0, 0, 1400, 800);
        CHECK_DOUBLE_EQ(NSWidth(columnsPage.frame), pageWidth(2), "Custom Columns in a 1400 pt pane stays 660");
        CHECK_DOUBLE_EQ([columns layoutReport].width, pageWidth(2), "its report too");
    }

    g_context = "columns: the sweep";
    {
        ColumnsWindow w = columnsWindow(target, pane(pageWidth(2)), 800);
        SimPlaylistPrefsControls *c = w.c;
        [c fitToUsableWidth:600];
        std::string up, down;
        bool stillOtherwise = true;
        for (int pass = 0; pass < 2; pass++) {
            for (int step = 0; step <= 800; step++) {
                const CGFloat usable = pass == 0 ? 600 + step : 1400 - step;
                NSArray<NSValue *> *frames = framesOf(w.page);
                const NSRect pageFrame = w.page.frame;
                if ([c fitToUsableWidth:usable]) {
                    std::string &changes = pass == 0 ? up : down;
                    if (!changes.empty()) changes += " ";
                    changes += std::to_string((int)usable) + ":" + std::to_string((int)c.columns);
                } else {
                    stillOtherwise = stillOtherwise && sameFrames(w.page, frames, 0) && NSEqualRects(w.page.frame, pageFrame);
                }
            }
        }
        CHECK(up == "994:3 1312:4", ("widening changes the count at 994 and 1312 only, got " + up).c_str());
        CHECK(down == "1295:3 977:2", ("narrowing at 1295 and 977 only, got " + down).c_str());
        CHECK(stillOtherwise, "and nothing moves on the other steps");
    }

    g_context = "columns: the field being edited keeps its editor (P9-D6)";
    {
        ColumnsWindow w = columnsWindow(target, pane(pageWidth(2)), 800);
        SimPlaylistPrefsControls *c = w.c;
        NSTextField *field = c.headerPatternField;
        __block int ended = 0;
        id observer = [[NSNotificationCenter defaultCenter] addObserverForName:NSControlTextDidEndEditingNotification
                                                                        object:field
                                                                         queue:nil
                                                                    usingBlock:^(NSNotification *) {
                                                                        ended++;
                                                                    }];
        CHECK([w.window makeFirstResponder:field], "the header pattern field takes first responder");
        NSResponder *editor = w.window.firstResponder;
        CHECK([editor isKindOfClass:[NSText class]] && ((NSText *)editor).delegate == (id)field, "its field editor");
        if ([editor isKindOfClass:[NSText class]]) ((NSText *)editor).string = @"abc";
        const NSPoint at2 = field.frame.origin;
        struct Step {
            CGFloat page;
            int columns;
        };
        for (const Step &step : {Step{pageWidth(3) + kColumnHysteresis, 3}, Step{pageWidth(4) + kColumnHysteresis, 4},
                                 Step{pageWidth(2), 2}}) {
            resize(w, pane(step.page), 800);
            g_context = "columns: the field being edited at " + std::to_string(step.columns) + " columns (P9-D6)";
            CHECK_EQ(c.columns, step.columns, "the columns");
            CHECK(w.window.firstResponder == editor, "the same responder");
            CHECK([editor isKindOfClass:[NSText class]] && ((NSText *)editor).delegate == (id)field &&
                      [(NSView *)editor isDescendantOf:field],
                  "a field editor inside the field");
            CHECK([editor isKindOfClass:[NSText class]] && [((NSText *)editor).string isEqualToString:@"abc"],
                  "its text as typed");
            CHECK_EQ(ended, 0, "no end of editing");
            CHECK(NSEqualPoints(field.frame.origin, at2), "the field where it was: Grouping stays top left");
        }
        [w.window makeFirstResponder:nil];
        CHECK_EQ(ended, 1, "let go: one end of editing");
        [[NSNotificationCenter defaultCenter] removeObserver:observer];
        [w.scroll removeFromSuperview];
        [w.window close];
    }

    g_context = "columns: the gate stays on the page";
    {
        ColumnsWindow w = columnsWindow(target, pane(pageWidth(2)), 800);
        SimPlaylistPrefsControls *c = w.c;
        simplaylist::ShellCardInputs in;
        in.mode = simplaylist::ShellTrialMode::Ready;
        ShellGateStandIn *gate = [[ShellGateStandIn alloc] initWithFrame:NSMakeRect(0, 0, 100, 10)];
        gate.height = 62;
        [c layoutShellCard:simplaylist::shellCardRow(in)
                      help:ns(simplaylist::shellTrialHelpText("", true).c_str())
                      gate:gate
                  elements:simplaylist::ShellElements{}];
        const int moves = gate.moves, refreshes = gate.refreshes;
        CHECK(gate.window == w.window && refreshes == 1, "in the window, asked once");
        bool stays = true;
        for (int n : {3, 4, 3, 2, 4, 2}) {
            resize(w, pane(n == 2 ? pageWidth(2) : pageWidth(n) + kColumnHysteresis), 800);
            stays = stays && c.columns == n && gate.superview == w.page && gate.moves == moves &&
                    gate.refreshes == refreshes && NSWidth(gate.frame) == [SimPlaylistPrefsPage shellCardInnerWidth] &&
                    inside(c.shellCard.frame, gate.frame);
        }
        CHECK(stays, "across every count: on the page, never moved off it, not asked again, 592 wide, in its card");
        CHECK_EQ([c layoutReport].overlaps + [c layoutReport].outside + [c layoutReport].cut, 0u, "clean");
        [w.scroll removeFromSuperview];
        [w.window close];
    }

    g_context = "columns: a page shorter than the pane";
    {
        ColumnsWindow w = columnsWindow(target, pane(pageWidth(2)), 800);
        SimPlaylistPrefsControls *c = w.c;
        const CGFloat tall = c.pageHeight + 200;
        resize(w, pane(pageWidth(4) + kColumnHysteresis), tall);
        CHECK_EQ(c.columns, 4, "four");
        CHECK(c.pageHeight < NSHeight(w.scroll.contentView.bounds), "a page shorter than the pane");
        CHECK_DOUBLE_EQ(NSMinY(w.scroll.documentVisibleRect), 0.0, "shown from its top");

        resize(w, pane(pageWidth(2)), 400);
        CHECK_EQ(c.columns, 2, "two in a short pane");
        const CGFloat twoTall = c.pageHeight;
        [w.scroll.contentView scrollToPoint:NSMakePoint(0, c.pageHeight - NSHeight(w.scroll.contentView.bounds))];
        [w.scroll reflectScrolledClipView:w.scroll.contentView];
        CHECK(NSMaxY(w.scroll.documentVisibleRect) > c.pageHeight - 1, "scrolled to its bottom");
        resize(w, pane(pageWidth(4) + kColumnHysteresis), 400);
        CHECK_EQ(c.columns, 4, "then four");
        const NSRect visible = w.scroll.documentVisibleRect;
        CHECK(NSMinY(visible) >= -0.001 && NSMaxY(visible) <= c.pageHeight + 0.001, "the visible part still inside the page");
        printf("    scrolled to the bottom at two (%.0f tall), then four (%.0f tall): visible %s\n",
               twoTall, c.pageHeight, NSStringFromRect(visible).UTF8String);
        [w.scroll removeFromSuperview];
        [w.window close];
    }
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
    CHECK(NSEqualRects(page.frame, NSMakeRect(0, 0, pageWidth(2), 600)), "an empty page left as it is");
}

// The note rows (P11-2, D356).
struct NoteRowCase {
    const char *name;
    SimPlaylistPatternNoteRow *row;
    NSTextField *field;
    const char *card;
};

// Every field note, and every replace button's title once.
NSArray<NSString *> *noteTexts() {
    NSMutableArray<NSString *> *notes = [NSMutableArray array];
    for (const simplaylist::PatternNote &entry : simplaylist::kPatternNotes) [notes addObject:ns(entry.note)];
    return notes;
}

NSArray<NSString *> *replaceTitles() {
    NSMutableOrderedSet<NSString *> *titles = [NSMutableOrderedSet orderedSet];
    for (const simplaylist::PatternTypo &entry : simplaylist::kPatternTypos) {
        [titles addObject:ns(simplaylist::patternTypoFixTitle(entry).c_str())];
    }
    return titles.array;
}

bool rowEmpty(SimPlaylistPatternNoteRow *row) {
    return row.height == 0 && !row.showsNote && !row.showsReplaceButton && row.icon.hidden && row.label.hidden &&
           row.replaceButton.hidden;
}

// What showing something in a row did, against the page as it was (frames, in the page's order) and the cards' frames.
void checkRowShown(SimPlaylistPrefsControls *c, const NoteRowCase &k, NSArray<NSValue *> *frames,
                   NSArray<NSValue *> *cardFrames, NSUInteger cardIndex, const int *column, int columnCards) {
    NSView *page = c.page;
    SimPlaylistPatternNoteRow *row = k.row;
    const CGFloat lineBottom = NSMaxY(row.line.frame);
    const CGFloat h = row.height;
    const SimPlaylistPrefsLayoutReport report = [c layoutReport];
    CHECK(report.overlaps == 0 && report.outside == 0 && report.cut == 0, "the report clean");
    // The row's card grows by its height; the cards under it in its column move down by as much, the others stay.
    for (NSUInteger i = 0; i < (NSUInteger)columnCards && i < c.cards.count; i++) {
        const NSRect was = cardFrames[i].rectValue, now = c.cards[i].frame;
        NSRect want = was;
        if (i == cardIndex) want.size.height += h;
        if (i > cardIndex && column[i] == column[cardIndex]) want.origin.y += h;
        CHECK(std::fabs(NSMinY(now) - NSMinY(want)) < 0.001 && std::fabs(NSHeight(now) - NSHeight(want)) < 0.001 &&
                  NSMinX(now) == NSMinX(want),
              i == cardIndex ? "its card grows by the row's height"
                             : "a card under it moves by as much, the others stay");
    }
    // Every view under the row moves down by its height, the views above it stay; the row's own are under the line.
    NSArray<NSView *> *own = @[row.icon, row.label, row.replaceButton];
    NSBox *card = c.cards[cardIndex];
    bool aboveStay = true, belowMove = true;
    for (NSUInteger i = 0; i < page.subviews.count && i < frames.count; i++) {
        NSView *view = page.subviews[i];
        if ([own indexOfObjectIdenticalTo:view] != NSNotFound || view == card) continue;
        if (cardOf(c.cards, view) != card && view != c.shellCard) continue;
        const NSRect was = frames[i].rectValue;
        if (view != c.shellCard && NSMinY(was) < lineBottom) {
            aboveStay = aboveStay && NSEqualRects(was, view.frame);
        } else if (view != c.shellCard) {
            belowMove = belowMove && std::fabs(NSMinY(view.frame) - NSMinY(was) - h) < 0.001 &&
                        NSMinX(view.frame) == NSMinX(was) && NSHeight(view.frame) == NSHeight(was);
        }
    }
    CHECK(aboveStay, "the views of its card above it stay");
    CHECK(belowMove, "the views of its card under it move down by its height");
    CHECK(inside(card.frame, row.icon.frame) && inside(card.frame, row.label.frame) &&
              inside(card.frame, row.replaceButton.frame),
          "the row in its card");
}

// Each case's row showing every note and every replace button in turn, on the page as it is placed now, by column (each
// card's) of columnCards column cards.
void checkEachNoteRow(SimPlaylistPrefsControls *c, PrefsPageTestTarget *target, const std::vector<NoteRowCase> &cases,
                      const int *column, int columnCards) {
    NSView *page = c.page;
    NSArray<NSString *> *notes = noteTexts();
    NSArray<NSString *> *titles = replaceTitles();
    for (const NoteRowCase &k : cases) {
        g_context = std::string(k.name) + ", " + std::to_string(c.columns) + " columns";
        SimPlaylistPatternNoteRow *row = k.row;
        NSBox *card = cardTitled(page, c.cards, k.card);
        const NSUInteger cardIndex = card ? [c.cards indexOfObjectIdenticalTo:card] : NSNotFound;
        CHECK(row != nil && card != nil && cardIndex < (NSUInteger)columnCards, "the row and its card");
        if (!row || cardIndex >= (NSUInteger)columnCards) continue;
        CHECK(rowEmpty(row), "empty as built: hidden, no height");
        CHECK(cardOf(c.cards, row.icon) == card && cardOf(c.cards, row.label) == card &&
                  cardOf(c.cards, row.replaceButton) == card,
              "in its card");
        CHECK(NSMinX(row.icon.frame) == NSMinX(row.line.frame) &&
                  NSMinX(row.replaceButton.frame) == NSMinX(row.line.frame),
              "at its line's x");
        CHECK(row.replaceButton.target == target && row.replaceButton.action == @selector(replacePatternTypo:),
              "its button's action");
        NSArray<NSValue *> *frames = framesOf(page);
        NSMutableArray<NSValue *> *cardFrames = [NSMutableArray array];
        for (NSBox *box in c.cards) [cardFrames addObject:[NSValue valueWithRect:box.frame]];
        const CGFloat pageHeight = c.pageHeight;

        for (NSString *note in notes) {
            [c showNote:note replaceTitle:nil inRow:row];
            CHECK(row.showsNote && !row.showsReplaceButton && !row.icon.hidden && !row.label.hidden &&
                      row.replaceButton.hidden && [row.label.stringValue isEqualToString:note],
                  "a note: the symbol and the text");
            const NSRect icon = row.icon.frame, label = row.label.frame, line = row.line.frame;
            CHECK(std::fabs(NSMinY(label) - (NSMaxY(line) + 4)) < 0.001 && NSMinY(icon) == NSMinY(label),
                  "4 pt under its line, the symbol on the first line");
            CHECK(NSMaxX(icon) < NSMinX(label) && NSMaxX(label) == NSMaxX(line), "the text right of the symbol");
            CHECK(std::fabs(row.height - (4 + NSHeight(label))) < 0.001 && NSHeight(label) >= 14,
                  "as tall as the text");
            NSImage *image = row.icon.image;
            CHECK(image != nil && image.isTemplate && row.icon.contentTintColor == [NSColor secondaryLabelColor],
                  "the info symbol, tinted in the hint colour");
            checkRowShown(c, k, frames, cardFrames, cardIndex, column, columnCards);
            [c showNote:nil replaceTitle:nil inRow:row];
            CHECK(rowEmpty(row) && sameFrames(page, frames, 0.001) && c.pageHeight == pageHeight,
                  "emptied: every view back where it was");
        }
        for (NSString *title in titles) {
            [c showNote:nil replaceTitle:title inRow:row];
            NSButton *button = row.replaceButton;
            CHECK(row.showsReplaceButton && !button.hidden && row.icon.hidden && row.label.hidden &&
                      [button.title isEqualToString:title],
                  "the button alone");
            CHECK(std::ceil(button.cell.cellSize.width) <= NSWidth(button.frame) + 0.5 &&
                      NSWidth(button.frame) <= NSWidth(row.line.frame),
                  "its title whole, within the line's width");
            CHECK(button.controlSize == NSControlSizeSmall &&
                      std::fabs(row.height - (4 + NSHeight(button.frame))) < 0.001,
                  "small, the row as tall as it");
            const NSUInteger calls = target.calls.count;
            CHECK([NSApp sendAction:button.action to:button.target from:button] &&
                      target.calls.count == calls + 1 &&
                      [target.calls.lastObject isEqualToString:@"replacePatternTypo:"],
                  "its action reaches the target, once");
            checkRowShown(c, k, frames, cardFrames, cardIndex, column, columnCards);
        }
        // From the button to a note and back to nothing: each height in turn, nothing left over.
        [c showNote:notes[0] replaceTitle:nil inRow:row];
        checkRowShown(c, k, frames, cardFrames, cardIndex, column, columnCards);
        [c showNote:notes[0] replaceTitle:titles[0] inRow:row];
        CHECK(row.showsReplaceButton && row.label.hidden, "the button wins over a note");
        checkRowShown(c, k, frames, cardFrames, cardIndex, column, columnCards);
        [c showNote:nil replaceTitle:nil inRow:row];
        CHECK(rowEmpty(row) && sameFrames(page, frames, 0.001) && c.pageHeight == pageHeight, "and back");
    }
}

void checkNoteRows() {
    PrefsPageTestTarget *target = [[PrefsPageTestTarget alloc] init];
    NSView *page = [SimPlaylistPrefsPage newPage];
    SimPlaylistPrefsControls *c = [SimPlaylistPrefsPage buildInto:page target:target];
    const std::vector<NoteRowCase> cases = {
        {"the header pattern's row", c.headerPatternNoteRow, c.headerPatternField, prefs_text::kGroupingCard},
        {"the group pattern's row", c.groupPatternNoteRow, c.groupPatternField, prefs_text::kGroupingCard},
        {"the subgroup pattern's row", c.subgroupPatternNoteRow, c.subgroupPatternField, prefs_text::kGroupingCard},
    };
    NSArray<NSString *> *notes = noteTexts();
    NSArray<NSString *> *titles = replaceTitles();
    CHECK(notes.count == 3 && titles.count == 5, "three notes, five corrections");

    for (int n = kMinColumns; n <= kMaxColumns; n++) {
        [c showColumns:n];
        [page layoutSubtreeIfNeeded];  // the info button follows the page's width at a layout pass
        checkEachNoteRow(c, target, cases, kTableColumn[n - 2], kColumnCards);
    }

    g_context = "the note rows: all three at once";
    {
        [c showColumns:2];
        [page layoutSubtreeIfNeeded];
        NSArray<NSValue *> *frames = framesOf(page);
        NSString *longest = notes[0];
        for (NSString *note in notes) longest = note.length > longest.length ? note : longest;
        for (const NoteRowCase &k : cases) [c showNote:longest replaceTitle:nil inRow:k.row];
        for (int n : {2, 3, 4, 3, 2}) {
            [c showColumns:n];
            g_context = "the note rows: all three at once, " + std::to_string(n) + " columns";
            checkPlacement(c, n);
            const SimPlaylistPrefsLayoutReport report = [c layoutReport];
            CHECK(report.overlaps == 0 && report.outside == 0 && report.cut == 0, "the report clean");
            for (const NoteRowCase &k : cases) {
                CHECK(std::fabs(NSMinY(k.row.label.frame) - (NSMaxY(k.row.line.frame) + 4)) < 0.001,
                      "each row under its line, moved with its card");
            }
        }
        // For eyes: the rows as the controller shows them, a note, a button, the year note.
        [c showNote:nil replaceTitle:ns(simplaylist::patternTypoFixTitle(simplaylist::kPatternTypos[1]).c_str())
              inRow:c.groupPatternNoteRow];
        [c showNote:ns(simplaylist::patternFieldNote("%year%").c_str())
               replaceTitle:nil
                      inRow:c.subgroupPatternNoteRow];
        c.headerPatternLine.stringValue = @"Preview: Artist - Album";
        c.groupPatternLine.stringValue = ns(simplaylist::patternTypoWarning("%trackno%").c_str());
        c.groupPatternLine.textColor = [NSColor systemOrangeColor];
        c.subgroupPatternLine.stringValue = @"Preview: 2001";
        g_context = "the note rows: renders";
        NSBitmapImageRep *light = render(page, NSAppearanceNameAqua);
        NSBitmapImageRep *dark = render(page, NSAppearanceNameDarkAqua);
        CHECK(light && dark && writePNG(light, "prefs-notes-light.png") && writePNG(dark, "prefs-notes-dark.png"),
              "written for eyes");
        c.headerPatternLine.stringValue = @"";
        c.groupPatternLine.stringValue = @"";
        c.subgroupPatternLine.stringValue = @"";
        for (const NoteRowCase &k : cases) [c showNote:nil replaceTitle:nil inRow:k.row];
        [page layoutSubtreeIfNeeded];
        CHECK(sameFrames(page, frames, 0.001), "all emptied: every view back where it was at two columns");
    }

    {
        // The Behavior page's one row: its card grows, and Browsing and Search beside it stays.
        NSView *behaviorPage = [SimPlaylistPrefsPage newPage];
        SimPlaylistPrefsControls *b = [SimPlaylistPrefsPage buildBehaviorInto:behaviorPage target:target];
        [behaviorPage layoutSubtreeIfNeeded];
        checkEachNoteRow(b, target,
                         {{"the library sort pattern's row", b.librarySortNoteRow, b.librarySortPatternField,
                           prefs_text::kBehaviorCard}},
                         kBehaviorColumn, kBehaviorCards);
        g_context = "the note rows: the Behavior page with the year note";
        NSArray<NSView *> *search = b.cardViews[1];
        NSMutableArray<NSValue *> *still = [NSMutableArray array];
        for (NSView *view in search) [still addObject:[NSValue valueWithRect:view.frame]];
        const CGFloat height = NSHeight(b.cards[0].frame);
        [b showNote:ns(simplaylist::patternFieldNote("%year%", simplaylist::PatternUse::Sorting).c_str())
               replaceTitle:nil
                      inRow:b.librarySortNoteRow];
        checkBehaviorPlacement(b);
        CHECK(NSHeight(b.cards[0].frame) > height, "its card grows");
        bool same = true;
        for (NSUInteger i = 0; i < search.count; i++) same = same && NSEqualRects(search[i].frame, still[i].rectValue);
        CHECK(same, "and nothing in the other column moves");
        NSBitmapImageRep *light = render(behaviorPage, NSAppearanceNameAqua);
        CHECK(light && writePNG(light, "prefs-behavior-note-light.png"), "written for eyes");
    }

    g_context = "the note rows: a field being edited under a row that grows";
    {
        ColumnsWindow w = columnsWindow(target, [SimPlaylistPrefsPage paneWidthForPageWidth:pageWidth(2)], 800);
        SimPlaylistPrefsControls *wc = w.c;
        NSTextField *field = wc.subgroupPatternField;
        __block int ended = 0;
        id observer = [[NSNotificationCenter defaultCenter] addObserverForName:NSControlTextDidEndEditingNotification
                                                                        object:field
                                                                         queue:nil
                                                                    usingBlock:^(NSNotification *) {
                                                                        ended++;
                                                                    }];
        CHECK([w.window makeFirstResponder:field], "the subgroup field takes first responder");
        NSResponder *editor = w.window.firstResponder;
        if ([editor isKindOfClass:[NSText class]]) ((NSText *)editor).string = @"abc";
        const NSPoint at = field.frame.origin;
        [wc showNote:notes[0] replaceTitle:nil inRow:wc.headerPatternNoteRow];
        CHECK(std::fabs(NSMinY(field.frame) - at.y - wc.headerPatternNoteRow.height) < 0.001, "the field moved down");
        CHECK(w.window.firstResponder == editor && [editor isKindOfClass:[NSText class]] &&
                  [(NSView *)editor isDescendantOf:field] && [((NSText *)editor).string isEqualToString:@"abc"],
              "its editor inside it, its text as typed");
        [wc showNote:nil replaceTitle:nil inRow:wc.headerPatternNoteRow];
        CHECK(NSEqualPoints(field.frame.origin, at), "back where it was");
        CHECK(w.window.firstResponder == editor, "the same responder");
        CHECK_EQ(ended, 0, "no end of editing");
        [wc showNote:notes[2] replaceTitle:nil inRow:wc.subgroupPatternNoteRow];
        CHECK(NSEqualPoints(field.frame.origin, at) && w.window.firstResponder == editor, "its own row grows under it");
        [wc showNote:nil replaceTitle:nil inRow:wc.subgroupPatternNoteRow];
        [w.window makeFirstResponder:nil];
        CHECK_EQ(ended, 1, "let go: one end of editing");
        [[NSNotificationCenter defaultCenter] removeObserver:observer];
        [w.scroll removeFromSuperview];
        [w.window close];
    }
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
        checkBehaviorPage();
        checkCustomColumnsPage();
        checkShellCard();
        checkShellGateRefresh();
        checkColumnsInScrollView();
        checkScrollView();
        checkNoteRows();
        printf("    renders in %s/prefs-*.png\n", g_outDir.c_str());
    }
    TEST_MAIN_END();
}
