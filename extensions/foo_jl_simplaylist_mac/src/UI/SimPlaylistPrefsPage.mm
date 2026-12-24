//
//  SimPlaylistPrefsPage.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistPrefsPage.h.
//

#import "SimPlaylistPrefsPage.h"

#import "SimPlaylistPrefsCards.h"
#import "SimPlaylistShellPreview.h"
#import "../../../../shared/PreferencesCommon.h"

#include "simplaylist/BrowsingPrefs.h"
#include "simplaylist/LocalScope.h"
#include "simplaylist/ConfigDefaults.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "simplaylist/KindStyle.h"
#include "simplaylist/PatternWarnings.h"
#include "simplaylist/PrefsRules.h"
#include "simplaylist/PrefsText.h"
#include "../Core/CoreNames.h"

#include <algorithm>
#include <cmath>
#include <cstddef>

using namespace simplaylist::prefs_cards;
namespace prefs_text = simplaylist::prefs_text;

NSString *const SimPlaylistPrefsPresetId = @"preset";
NSString *const SimPlaylistPrefsHeaderPatternId = @"header_pattern";
NSString *const SimPlaylistPrefsGroupPatternCheckboxId = @"grouping_pattern_enabled";
NSString *const SimPlaylistPrefsGroupPatternId = @"grouping_pattern";
NSString *const SimPlaylistPrefsSubgroupPatternId = @"subgroup_pattern";
NSString *const SimPlaylistPrefsLibrarySortPatternId = @"library_selection_sort_pattern";
NSString *const SimPlaylistPrefsClearArtCacheId = @"clear_art_cache";
NSString *const SimPlaylistPrefsWelcomeSheetId = @"welcome_sheet";
NSString *const SimPlaylistPrefsLayoutLinePlaylistId = @"layout_line_playlist";
NSString *const SimPlaylistPrefsCopyLineId = @"copy_layout_line";
NSString *const SimPlaylistPrefsBrowsingId = @"jl.browsing.enabled";
NSString *const SimPlaylistPrefsCopySearchLineId = @"copy_search_line";
NSString *const SimPlaylistPrefsCopyBrowserLineId = @"copy_browser_line";
NSString *const SimPlaylistPrefsCopyNowPlayingLineId = @"copy_nowplaying_line";
NSString *const SimPlaylistPrefsCopyFileInfoLineId = @"copy_fileinfo_line";
NSString *const SimPlaylistPrefsCustomColumnsTableId = @"custom_columns_table";
NSString *const SimPlaylistPrefsCustomColumnsAddRemoveId = @"custom_columns_add_remove";
NSString *const SimPlaylistPrefsListColumnsTableId = @"list_columns_table";
NSString *const SimPlaylistPrefsRowsColumnsTableId = @"rows_columns_table";
NSString *const SimPlaylistPrefsShellGateId = @"shell_gate";
NSString *const SimPlaylistPrefsShellSwitchId = @"shell_switch";
NSString *const SimPlaylistPrefsShellBackId = @"shell_back";
NSString *const SimPlaylistPrefsShellShowSavedId = @"shell_show_saved";
NSString *const SimPlaylistPrefsShellShowFolderId = @"shell_show_folder";
NSString *const SimPlaylistPrefsShellRestartId = @"shell_restart";
NSString *const SimPlaylistPrefsShellPreviewId = @"shell_preview";

namespace {

constexpr CGFloat kInnerWidth = kColumnWidth - 2 * kCardPad;  // 274: a card's controls
constexpr CGFloat kTitleY = 20;  // as far from the top as foobar2000's own pages (Installed Components)
constexpr CGFloat kCardsTop = kTitleY + 32;  // as Waveform's page
constexpr CGFloat kNilHintAdvance = 8;       // what addCheckbox adds after a checkbox with no hint
constexpr CGFloat kButtonGap = 8;            // between a pop-up or a label and the button right of it
constexpr CGFloat kSliderHeight = 21;
constexpr int kPatternLineLines = 2;         // a pattern's line at least: its preview or typo warning
constexpr CGFloat kHintLineHeight = 14;      // a line of an 11 pt hint, as addHint: reserves them
constexpr CGFloat kValueLabelReserve = 64;   // a heading's width left to the value label right of it
constexpr CGFloat kCustomColumnsTableHeight = 300;
constexpr CGFloat kColumnsPageCustomTableHeight = 140;  // the same table on the Columns page, above the two lists
constexpr CGFloat kColumnListTableHeight = 280;
constexpr CGFloat kAddRemoveGap = 6;  // between the table and the +/- under it
constexpr CGFloat kFieldUnderCheckbox = 4;  // a field that belongs to the checkbox above it sits this much closer
constexpr CGFloat kBadgeGap = 1;            // between Try JL Shell's title and its badge: with the labels' insets, a space
constexpr CGFloat kGateHintGap = 2;         // between the gate and its hint
constexpr CGFloat kShellPreviewWidth = 176;  // the drawing of JL Shell's default layout (P16), 1280 x 800 scaled
constexpr CGFloat kShellPreviewHeight = 110;
constexpr CGFloat kShellPreviewGap = 16;     // between the intro and the drawing
constexpr CGFloat kShellLineGap = 4;        // between the switch row's lines
constexpr CGFloat kShellButtonsGap = 8;     // between its lines and its buttons
constexpr CGFloat kShellButtonStep = 4;     // between two of its buttons' frames, as the gate places its own
constexpr CGFloat kNoteRowGap = 4;          // between a pattern's line and what its note row shows (P11-2)
constexpr CGFloat kNoteIconSide = 14;       // the info symbol's frame, a line of the note high
constexpr CGFloat kNoteTextInset = 17;      // the note's text right of the row's x: the symbol and 3 pt

// The wide card, two columns wide at every count (Try JL Shell, P10-D4; Custom Columns' card), and what it holds.
constexpr CGFloat kWideCardWidth = pageWidth(2) - 2 * kMargin;  // 620
constexpr CGFloat kWideInnerWidth = kWideCardWidth - 2 * kCardPad;  // 592

// The column cards of SimPlaylist's page in build order (the controls' cards, but the last) and each one's column at 2, 3
// and 4 columns (P10-D2). Within a column the cards stack in build order from kCardsTop, kCardGap apart. Grouping stays
// top left, so its three fields never move. Try JL Shell stays under every column. The Behavior page's two cards aren't in
// this table: card i is in column i.
enum : int {
    kGroupingAt,
    kDisplayStyleAt,
    kTrackLinesAt,
    kAlbumArtAt,
    kLayoutLinesAt,
    kColumnCardCount
};
constexpr int kCardColumn[kMaxColumns - kMinColumns + 1][kColumnCardCount] = {
    {0, 1, 0, 0, 0},  // 2: Grouping, Track Lines, Album Art, Layout Lines | Display Style
    {0, 1, 2, 0, 0},  // 3: Grouping, Album Art, Layout Lines | Display Style | Track Lines
    {0, 1, 2, 0, 3},  // 4: Grouping, Album Art | Display Style | Track Lines | Layout Lines
};

// Every row puts each card in one of its n columns and uses each of them, Grouping in the first.
constexpr bool cardColumnsValid() {
    for (int n = kMinColumns; n <= kMaxColumns; n++) {
        const int *row = kCardColumn[n - kMinColumns];
        if (row[kGroupingAt] != 0) return false;
        for (int i = 0; i < kColumnCardCount; i++) {
            if (row[i] < 0 || row[i] >= n) return false;
        }
        for (int column = 0; column < n; column++) {
            bool used = false;
            for (int i = 0; i < kColumnCardCount; i++) used = used || row[i] == column;
            if (!used) return false;
        }
    }
    return true;
}
static_assert(cardColumnsValid(), "each row of kCardColumn uses each of its columns, Grouping in the first");

// A legacy vertical scroller's width: what the column rule always takes off the scroll view's width (P10-D1).
CGFloat legacyScrollerWidth() {
    return [NSScroller scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleLegacy];
}

// Moves each view by (dx, dy): its origin only, so nothing in it is laid out again and a field editor in it goes along.
void moveViews(NSArray<NSView *> *views, CGFloat dx, CGFloat dy) {
    if (dx == 0 && dy == 0) return;
    for (NSView *view in views) {
        const NSPoint origin = view.frame.origin;
        [view setFrameOrigin:NSMakePoint(origin.x + dx, origin.y + dy)];
    }
}

NSString *ns(const char *text) {
    return [NSString stringWithUTF8String:text] ?: @"";
}

template <std::size_t N>
NSArray<NSString *> *itemsOf(const char *const (&list)[N]) {
    NSMutableArray<NSString *> *items = [NSMutableArray arrayWithCapacity:N];
    for (const char *item : list) [items addObject:ns(item)];
    return items;
}

// Header display's items: the Display Style menu's List options, the same titles at the same values (0-3).
NSArray<NSString *> *headerDisplayItems() {
    NSMutableArray<NSString *> *items = [NSMutableArray array];
    for (const simplaylist::DisplayStyleChoice &choice : simplaylist::kDisplayStyleChoices) {
        if (choice.style == simplaylist::kDisplayStyleList) [items addObject:ns(choice.title)];
    }
    return items;
}

// One of the Display Style card's pop-ups' items (core/simplaylist/DisplayStyleOptions.h's prefs* titles).
NSArray<NSString *> *displayStyleItems(simplaylist::DisplayStylePrefsControl control) {
    NSMutableArray<NSString *> *items = [NSMutableArray array];
    const long count = (long)simplaylist::prefsItemCount(control);
    for (long item = 0; item < count; item++) [items addObject:ns(simplaylist::prefsItemTitle(control, item))];
    return items;
}

// A kind pop-up's items (core/simplaylist/KindStyle.h): Same as Playlists, then the Style pop-up's three.
NSArray<NSString *> *kindStyleItems() {
    NSMutableArray<NSString *> *items = [NSMutableArray array];
    for (long item = 0; item < (long)simplaylist::kKindPopupItemCount; item++) {
        [items addObject:ns(simplaylist::kindPopupItemTitle(item))];
    }
    return items;
}

// The value a kind pop-up's selected item stores, -1 ("Same as Playlists") for none.
int64_t kindPopupValue(NSPopUpButton *popup) {
    return simplaylist::kindPopupItemValue((long)popup.indexOfSelectedItem).value_or(simplaylist::kKindStyleSameAsPlaylists);
}

bool rectInside(NSRect outer, NSRect inner) {
    const CGFloat slack = 0.001;
    return NSMinX(inner) >= NSMinX(outer) - slack && NSMinY(inner) >= NSMinY(outer) - slack &&
           NSMaxX(inner) <= NSMaxX(outer) + slack && NSMaxY(inner) <= NSMaxY(outer) + slack;
}

NSView *viewWithIdentifierIn(NSView *view, NSString *identifier) {
    for (NSView *sub in view.subviews) {
        if ([sub.identifier isEqualToString:identifier]) return sub;
        if (NSView *found = viewWithIdentifierIn(sub, identifier)) return found;
    }
    return nil;
}

// The first text field's or text view's text at any depth: a help popover's text (a text view since P11-1).
NSString *textIn(NSView *view) {
    for (NSView *sub in view.subviews) {
        if ([sub isKindOfClass:[NSTextField class]] && ((NSTextField *)sub).stringValue.length > 0) {
            return ((NSTextField *)sub).stringValue;
        }
        if ([sub isKindOfClass:[NSTextView class]] && ((NSTextView *)sub).string.length > 0) return ((NSTextView *)sub).string;
        if (NSString *found = textIn(sub)) return found;
    }
    return nil;
}

// The height a label's whole text takes wrapped at the label's width, however many lines the label may show: a fresh
// wrapping label holding the same text measures it, as a label limited to some lines (maximumNumberOfLines) measures
// only those.
CGFloat wholeTextHeight(NSTextField *field) {
    NSTextField *measure = [NSTextField wrappingLabelWithString:@""];
    measure.font = field.font;
    measure.attributedStringValue = field.attributedStringValue;
    return [measure.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(field.frame), 10000)].height;
}

// Whether a label, checkbox or push button shows less than its whole text: one line too narrow for it, wrapped lines
// too low, or more lines than the label may show (a pattern's line, limited to its lines, cut at the end of its last
// one). A field, a pop-up or a button with no title isn't asked.
bool textCut(NSView *view) {
    if ([view isKindOfClass:[NSTextField class]]) {
        NSTextField *field = (NSTextField *)view;
        if (field.editable || field.stringValue.length == 0) return false;
        const NSRect frame = field.frame;
        if (field.cell.wraps || field.maximumNumberOfLines > 0) {
            const CGFloat whole = wholeTextHeight(field);
            const CGFloat shown = [field.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(frame), 10000)].height;
            return whole > NSHeight(frame) + 0.5 || whole > shown + 0.5;
        }
        return field.cell.cellSize.width > NSWidth(frame) + 0.5;
    }
    if (![view isKindOfClass:[NSButton class]] || [view isKindOfClass:[NSPopUpButton class]]) return false;
    NSButton *button = (NSButton *)view;
    if (button.title.length == 0) return false;  // a (?) button: a bezel, no text
    const NSRect frame = button.frame;
    if (button.cell.wraps) {
        return [button.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(frame), 10000)].height > NSHeight(frame) + 0.5;
    }
    return button.cell.cellSize.width > NSWidth(frame) + 0.5;
}

// A control the selected display style reads or doesn't: enabled or not, its heading in label colour or dimmed with it.
void enableWithHeading(NSControl *control, NSTextField *heading, BOOL enabled) {
    control.enabled = enabled;
    heading.textColor = enabled ? [NSColor labelColor] : [NSColor disabledControlTextColor];
}

// A pattern's line showing its preview: the focused track's text, which may be longer than the line's lines on purpose.
bool showsPreview(NSView *view) {
    if (![view isKindOfClass:[NSTextField class]]) return false;
    NSTextField *field = (NSTextField *)view;
    return field.maximumNumberOfLines > 0 && [field.stringValue hasPrefix:ns(prefs_text::kPreviewPrefix)];
}

// -layoutReport of any page: the page's own subviews (each card's controls sit on the page, in front of its box), laid
// out first. groups, when given, holds each card's views, cards[k]'s in groups[k] (SimPlaylist's page, P10-D6, and the
// Behavior page): each view of a group, hidden or shown, must lie inside its own card, and a view in no group nor the
// header counts as outside. Without groups (Columns and Custom Columns), a shown control must lie inside some card.
SimPlaylistPrefsLayoutReport layoutReportOf(NSView *page, CGFloat height, NSArray<NSBox *> *cards, NSArray<NSView *> *header,
                                            NSArray<NSButton *> *help, NSArray<NSArray<NSView *> *> *groups,
                                            NSUInteger columns) {
    [page layoutSubtreeIfNeeded];
    SimPlaylistPrefsLayoutReport report = {};
    report.cards = cards.count;
    report.columns = columns;
    report.help = help.count;
    report.width = NSWidth(page.frame);
    report.height = height;
    for (NSButton *button in help) {
        NSPopover *popover = [SimPlaylistPrefsCards helpPopoverForButton:button];
        if (textIn(popover.contentViewController.view).length > 0) report.helpTexts++;
    }
    // Each grouped view's card, by identity.
    NSMapTable<NSView *, NSBox *> *cardOf = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality
                                                                  valueOptions:NSPointerFunctionsObjectPointerPersonality];
    if (groups) {
        if (groups.count != cards.count) report.outside += groups.count > cards.count ? groups.count - cards.count
                                                                                      : cards.count - groups.count;
        for (NSUInteger k = 0; k < groups.count && k < cards.count; k++) {
            for (NSView *view in groups[k]) [cardOf setObject:cards[k] forKey:view];
        }
    }
    const NSRect bounds = NSMakeRect(0, 0, NSWidth(page.frame), height);
    NSMutableArray<NSView *> *shown = [NSMutableArray array];
    for (NSView *view in page.subviews) {
        const bool isCard = [cards indexOfObjectIdenticalTo:(NSBox *)view] != NSNotFound;
        const bool inHeader = [header indexOfObjectIdenticalTo:view] != NSNotFound;
        if (groups && !inHeader) {
            NSBox *own = [cardOf objectForKey:view];
            if (!own) {
                report.outside++;  // a view of no card: moved with none, or added after the build
            } else if (view != own && !rectInside(own.frame, view.frame)) {
                report.outside++;
            }
        }
        if (view.hidden) continue;
        if (!rectInside(bounds, view.frame)) report.outside++;
        if (isCard) continue;
        [shown addObject:view];
        if (textCut(view)) {
            if (showsPreview(view)) {
                report.previewsCut++;
            } else {
                report.cut++;
            }
        }
        if (inHeader || groups) continue;
        bool inCard = false;
        for (NSBox *card in cards) inCard = inCard || rectInside(card.frame, view.frame);
        if (!inCard) report.outside++;
    }
    for (NSUInteger i = 0; i < shown.count; i++) {
        for (NSUInteger j = i + 1; j < shown.count; j++) {
            if (NSIntersectsRect(shown[i].frame, shown[j].frame)) report.overlaps++;
        }
    }
    for (NSUInteger i = 0; i < cards.count; i++) {
        for (NSUInteger j = i + 1; j < cards.count; j++) {
            if (NSIntersectsRect(cards[i].frame, cards[j].frame)) report.overlaps++;
        }
    }
    return report;
}

// Try JL Shell's buttons: each one's title, action and identifier.
struct ShellButtonSpec {
    const char *title;
    SEL action;
    NSString *identifier;
};

ShellButtonSpec shellButtonSpec(simplaylist::ShellCardButton button) {
    using simplaylist::ShellCardButton;
    switch (button) {
        case ShellCardButton::Switch:
            return {prefs_text::kSwitchToShellButton, @selector(switchToShell:), SimPlaylistPrefsShellSwitchId};
        case ShellCardButton::Back:
            return {prefs_text::kBackToLayoutButton, @selector(backToMyLayout:), SimPlaylistPrefsShellBackId};
        case ShellCardButton::ShowSaved:
            return {prefs_text::kShowSavedLayoutButton, @selector(showSavedLayout:), SimPlaylistPrefsShellShowSavedId};
        case ShellCardButton::ShowFolder:
            return {prefs_text::kShowInFinderButton, @selector(showShellFolder:), SimPlaylistPrefsShellShowFolderId};
        case ShellCardButton::Restart:
            return {prefs_text::kRestartButton, @selector(restartForShell:), SimPlaylistPrefsShellRestartId};
    }
    return {prefs_text::kRestartButton, @selector(restartForShell:), SimPlaylistPrefsShellRestartId};
}

// One line of the switch row, wrapped at width and as tall as its text: the row's sentence in 13 pt, a note and the way
// back by hand in 11 pt hint colour, a warning in 11 pt orange.
NSTextField *shellLineLabel(const simplaylist::ShellCardLine &line, CGFloat width) {
    using simplaylist::ShellCardLineKind;
    NSTextField *label = [NSTextField wrappingLabelWithString:ns(line.text.c_str())];
    switch (line.kind) {
        case ShellCardLineKind::Status:
            label.font = [NSFont systemFontOfSize:13];
            label.textColor = [NSColor labelColor];
            break;
        case ShellCardLineKind::Note:
        case ShellCardLineKind::Path:
            label.font = [NSFont systemFontOfSize:11];
            label.textColor = [NSColor secondaryLabelColor];
            break;
        case ShellCardLineKind::Warning:
            label.font = [NSFont systemFontOfSize:11];
            label.textColor = [NSColor systemOrangeColor];
            break;
    }
    label.selectable = line.kind == ShellCardLineKind::Path;  // the paths, to copy
    label.preferredMaxLayoutWidth = width;
    const CGFloat height = std::ceil([label.cell cellSizeForBounds:NSMakeRect(0, 0, width, 10000)].height);
    label.frame = NSMakeRect(0, 0, width, height);
    return label;
}

}  // namespace

// Every page's document view: flipped, so cards lay out from the top. Once it is in a window it has SimPlaylist's page's
// controls ask Try JL Shell's gate to refresh (P9-L).
@interface SimPlaylistPrefsPageView : NSView
@property (nonatomic, weak) SimPlaylistPrefsControls *controls;  // nil for Columns and Custom Columns
@end

@interface SimPlaylistPrefsControls ()
- (void)refreshShellGateInWindow;
@end

// The scroll view around any of the pages (P10-D5): whenever its frame is set, as the host sets it before adding it to
// the pane and as the window's resizes set it, SimPlaylist's page fits its columns to the new width. Both setters, so
// no call order of AppKit's is assumed: the second finds the count unchanged and does nothing.
@interface SimPlaylistPrefsScrollView : NSScrollView
- (void)fitPage;
@end

@implementation SimPlaylistPrefsScrollView
- (void)setFrame:(NSRect)frame {
    [super setFrame:frame];
    [self fitPage];
}

- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self fitPage];
}

- (void)fitPage {
    if (![self.documentView isKindOfClass:[SimPlaylistPrefsPageView class]]) return;
    [((SimPlaylistPrefsPageView *)self.documentView).controls fitToUsableWidth:NSWidth(self.frame) - legacyScrollerWidth()];
}
@end

@implementation SimPlaylistPrefsPageView
- (BOOL)isFlipped {
    return YES;
}

// Children hear of the window before their parent, so the gate is in it too by now.
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) [self.controls refreshShellGateInWindow];
}
@end

#pragma mark - A pattern's note row

@interface SimPlaylistPatternNoteRow ()
@property (nonatomic, readwrite) NSTextField *line;
@property (nonatomic, readwrite) NSImageView *icon;
@property (nonatomic, readwrite) NSTextField *label;
@property (nonatomic, readwrite) NSButton *replaceButton;
@property (nonatomic, readwrite) CGFloat height;
@property (nonatomic, readwrite) BOOL showsNote;
@property (nonatomic, readwrite) BOOL showsReplaceButton;
@property (nonatomic) NSInteger cardIndex;  // its card in the controls' cards, -1 until the builder knows
@end

@implementation SimPlaylistPatternNoteRow

// Its three views on the page, hidden and of no height, at the line's x and width right under it.
- (instancetype)initUnderLine:(NSTextField *)line page:(NSView *)page target:(id)target {
    self = [super init];
    if (!self) return nil;
    _line = line;
    _cardIndex = -1;
    NSImage *symbol = [NSImage imageWithSystemSymbolName:@"info.circle" accessibilityDescription:@"Note"];
    NSImageSymbolConfiguration *size = [NSImageSymbolConfiguration configurationWithPointSize:11
                                                                                       weight:NSFontWeightRegular];
    symbol = [symbol imageWithSymbolConfiguration:size];
    _icon = [NSImageView imageViewWithImage:symbol ?: [[NSImage alloc] init]];
    _icon.imageScaling = NSImageScaleProportionallyDown;
    _icon.contentTintColor = [NSColor secondaryLabelColor];
    _label = [NSTextField wrappingLabelWithString:@""];
    _label.font = [NSFont systemFontOfSize:11];
    _label.textColor = [NSColor secondaryLabelColor];
    _replaceButton = [NSButton buttonWithTitle:@"" target:target action:@selector(replacePatternTypo:)];
    _replaceButton.controlSize = NSControlSizeSmall;
    _replaceButton.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
    for (NSView *view in [self views]) {
        view.hidden = YES;
        [page addSubview:view];
    }
    [self layoutNote:nil replaceTitle:nil];
    return self;
}

- (NSArray<NSView *> *)views {
    return @[_icon, _label, _replaceButton];
}

// Shows the button titled title when it isn't empty, otherwise the note when it isn't, otherwise nothing, right under
// the line where it is now, and sets height to what that takes.
- (void)layoutNote:(NSString *)note replaceTitle:(NSString *)title {
    const NSRect line = _line.frame;
    const CGFloat x = NSMinX(line), width = NSWidth(line), top = NSMaxY(line) + kNoteRowGap;
    _showsReplaceButton = title.length > 0;
    _showsNote = !_showsReplaceButton && note.length > 0;
    _replaceButton.title = _showsReplaceButton ? title : @"";
    _label.stringValue = _showsNote ? note : @"";
    CGFloat content = 0;
    if (_showsReplaceButton) {
        [_replaceButton sizeToFit];
        const NSSize size = _replaceButton.frame.size;
        _replaceButton.frame = NSMakeRect(x, top, std::min(size.width, width), size.height);
        content = size.height;
    } else {
        _replaceButton.frame = NSMakeRect(x, top, width, 0);
    }
    const CGFloat textWidth = width - kNoteTextInset;
    if (_showsNote) {
        _label.preferredMaxLayoutWidth = textWidth;
        const CGFloat height = std::ceil([_label.cell cellSizeForBounds:NSMakeRect(0, 0, textWidth, 10000)].height);
        _label.frame = NSMakeRect(x + kNoteTextInset, top, textWidth, height);
        _icon.frame = NSMakeRect(x, top, kNoteIconSide, kNoteIconSide);
        content = std::max(height, kNoteIconSide);
    } else {
        _label.frame = NSMakeRect(x + kNoteTextInset, top, textWidth, 0);
        _icon.frame = NSMakeRect(x, top, kNoteIconSide, 0);
    }
    _replaceButton.hidden = !_showsReplaceButton;
    _label.hidden = !_showsNote;
    _icon.hidden = !_showsNote;
    _height = content > 0 ? kNoteRowGap + content : 0;
}

@end

#pragma mark - The controls

@interface SimPlaylistPrefsControls ()
@property (nonatomic, readwrite) NSView *page;
@property (nonatomic, readwrite) CGFloat pageHeight;
@property (nonatomic, readwrite) NSArray<NSBox *> *cards;
@property (nonatomic, readwrite) NSArray<NSArray<NSView *> *> *cardViews;
@property (nonatomic, readwrite) NSArray<NSButton *> *helpButtons;
@property (nonatomic, readwrite) NSTextField *titleLabel;
@property (nonatomic, readwrite) NSButton *infoButton;
@property (nonatomic, readwrite) NSPopUpButton *presetPopup;
@property (nonatomic, readwrite) NSTextField *headerPatternField;
@property (nonatomic, readwrite) NSTextField *headerPatternLine;
@property (nonatomic, readwrite) SimPlaylistPatternNoteRow *headerPatternNoteRow;
@property (nonatomic, readwrite) NSButton *groupPatternCheckbox;
@property (nonatomic, readwrite) NSTextField *groupPatternField;
@property (nonatomic, readwrite) NSTextField *groupPatternLine;
@property (nonatomic, readwrite) SimPlaylistPatternNoteRow *groupPatternNoteRow;
@property (nonatomic, readwrite) NSTextField *subgroupPatternField;
@property (nonatomic, readwrite) NSTextField *subgroupPatternLine;
@property (nonatomic, readwrite) SimPlaylistPatternNoteRow *subgroupPatternNoteRow;
@property (nonatomic, readwrite) NSButton *showFirstSubgroupCheckbox;
@property (nonatomic, readwrite) NSButton *hideSingleSubgroupCheckbox;
@property (nonatomic, readwrite) NSTextField *headerDisplayHeading;
@property (nonatomic, readwrite) NSPopUpButton *headerStylePopup;
@property (nonatomic, readwrite) NSTextField *groupHeaderSpacingHeading;
@property (nonatomic, readwrite) NSPopUpButton *groupHeaderSpacingPopup;
@property (nonatomic, readwrite) NSTextField *albumSpacingHeading;
@property (nonatomic, readwrite) NSPopUpButton *inlineAlbumSpacingPopup;
@property (nonatomic, readwrite) NSButton *showGroupDurationCheckbox;
@property (nonatomic, readwrite) NSPopUpButton *headerSizePopup;
@property (nonatomic, readwrite) NSPopUpButton *headerAccentPopup;
@property (nonatomic, readwrite) NSSlider *albumArtSizeSlider;
@property (nonatomic, readwrite) NSTextField *albumArtSizeLabel;
@property (nonatomic, readwrite) NSTextField *artCacheSizeLabel;
@property (nonatomic, readwrite) NSButton *clearArtCacheButton;
@property (nonatomic, readwrite) NSPopUpButton *displayStylePopup;
@property (nonatomic, readwrite) NSPopUpButton *linkedStylePopup;
@property (nonatomic, readwrite) NSPopUpButton *searchStylePopup;
@property (nonatomic, readwrite) NSPopUpButton *radioStylePopup;
@property (nonatomic, readwrite) NSTextField *rowsGroupHeadersHeading;
@property (nonatomic, readwrite) NSPopUpButton *rowsGroupHeadersPopup;
@property (nonatomic, readwrite) NSTextField *gridTileSizeHeading;
@property (nonatomic, readwrite) NSPopUpButton *gridTileSizePopup;
@property (nonatomic, readwrite) NSButton *glassBackgroundCheckbox;
@property (nonatomic, readwrite) NSButton *albumColorsCheckbox;
@property (nonatomic, readwrite) NSButton *welcomeSheetButton;
@property (nonatomic, readwrite) NSPopUpButton *displaySizePopup;
@property (nonatomic, readwrite) NSButton *nowPlayingShadingCheckbox;
@property (nonatomic, readwrite) NSButton *dimParenthesesCheckbox;
@property (nonatomic, readwrite) NSPopUpButton *queueDisplayStylePopup;
@property (nonatomic, readwrite) NSButton *preserveQueueCheckbox;
@property (nonatomic, readwrite) NSButton *keepPlayingPlaylistCheckbox;
@property (nonatomic, readwrite) NSPopUpButton *linkClickPopup;
@property (nonatomic, readwrite) NSButton *sortLibrarySelectionCheckbox;
@property (nonatomic, readwrite) NSTextField *librarySortPatternField;
@property (nonatomic, readwrite) NSTextField *librarySortNote;
@property (nonatomic, readwrite) SimPlaylistPatternNoteRow *librarySortNoteRow;
@property (nonatomic, readwrite) NSPopUpButton *finderOpenBehaviorPopup;
@property (nonatomic, readwrite) NSButton *dragToFinderMoveCheckbox;
@property (nonatomic, readwrite) NSButton *debugRenderingCheckbox;
@property (nonatomic, readwrite) NSPopUpButton *layoutLinePlaylistPopup;
@property (nonatomic, readwrite) NSButton *layoutLineCopyButton;
@property (nonatomic, readwrite) NSButton *browsingCheckbox;
@property (nonatomic, readwrite) NSPopUpButton *searchEnginePopup;
@property (nonatomic, readwrite) NSPopUpButton *searchModePopup;
@property (nonatomic, readwrite) NSButton *searchSplitLocalCheckbox;
@property (nonatomic, readwrite) NSButton *searchLineCopyButton;
@property (nonatomic, readwrite) NSButton *browserLineCopyButton;
@property (nonatomic, readwrite) NSButton *nowPlayingLineCopyButton;
@property (nonatomic, readwrite) NSButton *fileInfoLineCopyButton;
@property (nonatomic, readwrite) NSBox *shellCard;
@property (nonatomic, readwrite) NSButton *shellHelpButton;
@property (nonatomic, readwrite) SimPlaylistShellPreviewButton *shellPreview;
@property (nonatomic, readwrite) NSTextField *shellIntro;
@property (nonatomic, readwrite) NSView *shellGate;
@property (nonatomic, readwrite) NSTextField *shellGateHint;
@property (nonatomic, readwrite) NSArray<NSTextField *> *shellRowLines;
@property (nonatomic, readwrite) NSArray<NSButton *> *shellButtons;
// The builder's helper, kept for Try JL Shell's layouts after it (its target is the page's).
@property (nonatomic, strong) SimPlaylistPrefsCards *layoutHelper;
// 0 on SimPlaylist's page. On the Behavior page its column count, 2, at every pane width: card i is column i's only card.
@property (nonatomic) NSInteger singleColumnCount;
@end

@implementation SimPlaylistPrefsControls {
    NSMutableArray<NSView *> *_shellViews;  // Try JL Shell's views on the page, its box included
    NSInteger _columns;                     // 0 until -showColumns: first places the cards
    NSArray<NSNumber *> *_columnBottoms;
}

- (NSInteger)columns {
    return _columns;
}

- (NSArray<NSNumber *> *)columnBottoms {
    return _columnBottoms ?: @[];
}

// The lowest column's bottom; with no column placed yet, where a first card's gap would start.
- (CGFloat)lowestColumnBottom {
    CGFloat bottom = kCardsTop - kCardGap;
    for (NSNumber *value in _columnBottoms) bottom = std::max(bottom, (CGFloat)value.doubleValue);
    return bottom;
}

- (void)showColumns:(NSInteger)columns {
    const bool single = _singleColumnCount > 0;
    const int n = (int)std::clamp<NSInteger>(single ? _singleColumnCount : columns, kMinColumns, kMaxColumns);
    const int *row = kCardColumn[n - kMinColumns];
    CGFloat bottom[kMaxColumns];
    std::fill(bottom, bottom + kMaxColumns, kCardsTop - kCardGap);
    const NSUInteger count = std::min<NSUInteger>(
        {_cardViews.count, _cards.count, (NSUInteger)(single ? n : (int)kColumnCardCount)});
    for (NSUInteger i = 0; i < count; i++) {
        NSBox *box = _cards[i];
        const int column = single ? (int)i : row[i];
        const CGFloat x = kMargin + column * (kColumnWidth + kColumnGap);
        const CGFloat top = bottom[column] + kCardGap;
        moveViews(_cardViews[i], x - NSMinX(box.frame), top - NSMinY(box.frame));
        bottom[column] = top + NSHeight(box.frame);
    }
    NSMutableArray<NSNumber *> *bottoms = [NSMutableArray arrayWithCapacity:n];
    for (int column = 0; column < n; column++) [bottoms addObject:@(bottom[column])];
    _columns = n;
    _columnBottoms = [bottoms copy];
    // Try JL Shell under the lowest column, its gate with it: moved, never laid out again (P10-D4).
    if (_shellCard) moveViews(_shellViews, 0, [self lowestColumnBottom] + kCardGap - NSMinY(_shellCard.frame));
    [self updatePageFrame];
}

// The page as wide as its columns and as tall as Try JL Shell's bottom (or with no card yet, its columns') plus kMargin.
// The info button, pinned to the page's trailing edge, follows at the next layout pass.
- (void)updatePageFrame {
    const CGFloat bottom = _shellCard ? NSMaxY(_shellCard.frame) : [self lowestColumnBottom];
    _pageHeight = bottom + kMargin;
    const NSRect frame = NSMakeRect(0, 0, pageWidth((int)std::max<NSInteger>(_columns, kMinColumns)), _pageHeight);
    if (!NSEqualRects(_page.frame, frame)) {
        _page.frame = frame;
        _page.needsLayout = YES;
    }
}

- (BOOL)fitToUsableWidth:(CGFloat)usable {
    if (_cardViews.count == 0 || _singleColumnCount > 0) return NO;
    const int columns = simplaylist::prefs_cards::columnsForWidth(usable, (int)_columns);
    if (columns == _columns) return NO;
    [self showColumns:columns];
    return YES;
}

- (void)layoutShellCard:(const simplaylist::ShellCardRow &)row
                    help:(NSString *)helpText
                    gate:(NSView *)gate
                elements:(const simplaylist::ShellElements &)elements {
    NSView *page = _page;
    SimPlaylistPrefsCards *helper = _layoutHelper;

    // The card as it was goes, with its box and its (?), and the drawing's popover with the drawing (R5). A gate that
    // stays is moved, not taken out: out of its window, it stops the timer it watches another component's install with.
    [_shellPreview closePopover];
    for (NSView *view in _shellViews) {
        if (view != gate) [view removeFromSuperview];
    }
    NSMutableArray<NSBox *> *cards = [_cards mutableCopy] ?: [NSMutableArray array];
    NSMutableArray<NSButton *> *help = [_helpButtons mutableCopy] ?: [NSMutableArray array];
    if (_shellCard) [cards removeObjectIdenticalTo:_shellCard];
    if (_shellHelpButton) [help removeObjectIdenticalTo:_shellHelpButton];
    NSSet<NSView *> *before = [NSSet setWithArray:page.subviews];

    const CGFloat cardX = kMargin;
    const CGFloat x = cardX + kCardPad, w = kWideInnerWidth;
    const CGFloat top = [self lowestColumnBottom] + kCardGap;
    CGFloat y = top + kCardPad;

    // The title, its badge right after it in the same type, and the (?) after the badge.
    y = [helper addCardTitle:ns(prefs_text::kTryShellCard) x:x y:y];
    NSTextField *title = (NSTextField *)page.subviews.lastObject;
    NSTextField *badge = [NSTextField labelWithAttributedString:[[NSAttributedString alloc]
        initWithString:ns(prefs_text::kTryShellBadge).uppercaseString
            attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:11],
                          NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
                          NSKernAttributeName: @0.6 }]];
    [badge sizeToFit];
    badge.frameOrigin = NSMakePoint(NSMaxX(title.frame) + kBadgeGap, NSMinY(title.frame));
    [page addSubview:badge];
    NSButton *helpButton = [helper addHelpButtonAfter:badge text:helpText topic:ns(prefs_text::kTryShellTopic)];
    [help addObject:helpButton];

    // The drawing of JL Shell's default layout (P16) at the card's top right, level with the title, the panels whose
    // components aren't installed dashed (R2); the intro narrows beside it, and what follows starts under whichever of
    // the two ends lower (R4).
    SimPlaylistShellPreviewButton *preview = [[SimPlaylistShellPreviewButton alloc]
        initWithFrame:NSMakeRect(x + w - kShellPreviewWidth, NSMinY(title.frame), kShellPreviewWidth, kShellPreviewHeight)
            installed:simplaylist::shell_preview::installedFrom(elements)];
    preview.identifier = SimPlaylistPrefsShellPreviewId;
    [page addSubview:preview];
    NSTextField *intro = [helper addHint:ns(prefs_text::kTryShellIntro) x:x y:&y
                                   width:w - kShellPreviewWidth - kShellPreviewGap lines:1];
    y = std::max(y, NSMaxY(preview.frame));

    // The gate, at the card's width and its own height, with its hint.
    NSTextField *gateHint = nil;
    BOOL gateAdded = NO;
    if (gate) {
        y += kRowGap;
        [gate setFrameSize:NSMakeSize(w, NSHeight(gate.frame))];
        CGFloat height = NSHeight(gate.frame);
        if ([gate respondsToSelector:@selector(preferredHeight)]) {
            height = std::ceil([(id<SimPlaylistPrefsSizedView>)gate preferredHeight]);
        }
        gate.frame = NSMakeRect(x, y, w, height);
        gate.identifier = SimPlaylistPrefsShellGateId;
        if (gate.superview != page) {
            [page addSubview:gate];
            gateAdded = YES;
        }
        y += height + kGateHintGap;
        gateHint = [helper addHint:ns(prefs_text::kTryShellGateHint) x:x y:&y width:w lines:1];
    }

    // The switch row: its lines, then its buttons left to right from the card's inner edge, as the page's other buttons
    // line up with it, onto another row when the card's width is used up.
    NSMutableArray<NSTextField *> *lines = [NSMutableArray array];
    for (size_t i = 0; i < row.lines.size(); i++) {
        y += i == 0 ? kRowGap : kShellLineGap;
        NSTextField *label = shellLineLabel(row.lines[i], w);
        label.frameOrigin = NSMakePoint(x, y);
        [page addSubview:label];
        [lines addObject:label];
        y += NSHeight(label.frame);
    }
    NSMutableArray<NSButton *> *buttons = [NSMutableArray array];
    if (!row.buttons.empty()) {
        y += row.lines.empty() ? kRowGap : kShellButtonsGap;
        const CGFloat left = x, right = x + w;
        CGFloat bx = left, rowTop = y, rowHeight = 0;
        for (simplaylist::ShellCardButton kind : row.buttons) {
            const ShellButtonSpec spec = shellButtonSpec(kind);
            NSButton *button = [NSButton buttonWithTitle:ns(spec.title) target:helper.target action:spec.action];
            [button sizeToFit];
            const NSSize size = button.frame.size;
            if (bx > left && bx + size.width > right) {
                bx = left;
                rowTop += rowHeight + kShellButtonStep;
                rowHeight = 0;
            }
            button.frame = NSMakeRect(bx, rowTop, size.width, size.height);
            button.identifier = spec.identifier;
            [page addSubview:button];
            [buttons addObject:button];
            bx += size.width + kShellButtonStep;
            rowHeight = std::max(rowHeight, size.height);
        }
        y = rowTop + rowHeight;
    }

    [helper closeCardAtX:cardX top:top bottom:y width:kWideCardWidth];
    NSBox *box = (NSBox *)page.subviews.firstObject;
    [cards addObject:box];

    _shellViews = [NSMutableArray array];
    for (NSView *view in page.subviews) {
        if (![before containsObject:view] || view == gate) [_shellViews addObject:view];
    }
    _shellCard = box;
    _shellHelpButton = helpButton;
    _shellPreview = preview;
    _shellIntro = intro;
    _shellGate = gate;
    _shellGateHint = gateHint;
    _shellRowLines = [lines copy];
    _shellButtons = [buttons copy];
    _cards = [cards copy];
    _helpButtons = [help copy];
    [self updatePageFrame];
    // A gate laid onto a page already in a window: its own move into the window started nothing (P9-L).
    if (gateAdded) [self refreshShellGateInWindow];
}

// Try JL Shell's gate, once it is in a window, asked to refresh when it answers refreshInWindow: jl_dependency's gate then
// updates with a window and starts its 2 s poll while another component's install holds the lock (P9-L).
- (void)refreshShellGateInWindow {
    NSView *gate = _shellGate;
    if (!gate.window || ![gate respondsToSelector:@selector(refreshInWindow)]) return;
    [(id<SimPlaylistPrefsSizedView>)gate refreshInWindow];
}

- (NSButton *)shellButton:(simplaylist::ShellCardButton)button {
    NSString *identifier = shellButtonSpec(button).identifier;
    for (NSButton *candidate in _shellButtons) {
        if ([candidate.identifier isEqualToString:identifier]) return candidate;
    }
    return nil;
}

- (void)showSpacingForHeaderStyle:(int64_t)headerDisplayStyle {
    enableWithHeading(_groupHeaderSpacingPopup, _groupHeaderSpacingHeading,
                      _headerStylePopup.enabled && simplaylist::groupHeaderSpacingEnabled(headerDisplayStyle));
}

- (void)enableSettingsForDisplayStyle:(long)displayStyle {
    [self enableSettingsForStyles:simplaylist::StylesInUse::only(displayStyle)];
}

- (void)enableSettingsForSelectedStyles {
    const NSInteger item = _displayStylePopup.indexOfSelectedItem;
    const long main = item >= 0 && item < (NSInteger)simplaylist::kDisplayStylePrefsStyleCount
                          ? (long)simplaylist::kDisplayStylePrefsStyles[item]
                          : (long)simplaylist::kDisplayStyleList;
    [self enableSettingsForStyles:simplaylist::kindStylesInUse(main, kindPopupValue(_linkedStylePopup),
                                                               kindPopupValue(_searchStylePopup),
                                                               kindPopupValue(_radioStylePopup))];
}

- (void)enableSettingsForStyles:(simplaylist::StylesInUse)styles {
    using simplaylist::DisplayStylePrefsControl;
    const BOOL rows = simplaylist::prefsControlEnabled(DisplayStylePrefsControl::RowsGroupHeaders, styles);
    const BOOL grid = simplaylist::prefsControlEnabled(DisplayStylePrefsControl::GridTileSize, styles);
    const BOOL list = simplaylist::prefsListHeaderSettingsEnabled(styles);
    enableWithHeading(_rowsGroupHeadersPopup, _rowsGroupHeadersHeading, rows);
    enableWithHeading(_gridTileSizePopup, _gridTileSizeHeading, grid);
    enableWithHeading(_headerStylePopup, _headerDisplayHeading, list);
    [self showSpacingForHeaderStyle:_headerStylePopup.indexOfSelectedItem];
    enableWithHeading(_inlineAlbumSpacingPopup, _albumSpacingHeading, list);
}

- (void)showNote:(NSString *)note replaceTitle:(NSString *)title inRow:(SimPlaylistPatternNoteRow *)row {
    if (!row) return;
    const CGFloat before = row.height;
    const CGFloat top = NSMaxY(row.line.frame);
    [row layoutNote:note replaceTitle:title];
    const CGFloat delta = row.height - before;
    const NSInteger k = row.cardIndex;
    if (delta == 0 || k < 0 || k >= (NSInteger)_cardViews.count || k >= (NSInteger)_cards.count) return;
    // The views of its card under it: every one whose top is at or under the row's old bottom, but the row's own and
    // the box. Then the box grows or shrinks by as much from its top, and the columns are placed again.
    NSBox *box = _cards[k];
    NSArray<NSView *> *own = [row views];
    NSMutableArray<NSView *> *below = [NSMutableArray array];
    for (NSView *view in _cardViews[k]) {
        if (view == box || [own indexOfObjectIdenticalTo:view] != NSNotFound) continue;
        if (NSMinY(view.frame) >= top + before - 0.5) [below addObject:view];
    }
    moveViews(below, 0, delta);
    [box setFrameSize:NSMakeSize(NSWidth(box.frame), NSHeight(box.frame) + delta)];
    if (_columns > 0) [self showColumns:_columns];
}

- (NSView *)viewWithIdentifier:(NSString *)identifier {
    return viewWithIdentifierIn(_page, identifier);
}

- (SimPlaylistPrefsLayoutReport)layoutReport {
    NSMutableArray<NSView *> *header = [NSMutableArray arrayWithObject:_titleLabel];
    if (_infoButton) [header addObject:_infoButton];
    // Each card's views, in the cards' order: the column cards', then Try JL Shell's if the page has it.
    NSMutableArray<NSArray<NSView *> *> *groups = [_cardViews mutableCopy] ?: [NSMutableArray array];
    if (_shellCard) [groups addObject:[_shellViews copy] ?: @[]];
    return layoutReportOf(_page, _pageHeight, _cards, header, _helpButtons, groups, (NSUInteger)_columns);
}

@end

@interface SimPlaylistColumnListControls ()
@property (nonatomic, readwrite) NSTextField *hintLabel;
@property (nonatomic, readwrite) NSTableView *tableView;
@end

@implementation SimPlaylistColumnListControls
@end

@interface SimPlaylistCustomColumnsControls ()
@property (nonatomic, readwrite) NSView *page;
@property (nonatomic, readwrite) CGFloat pageHeight;
@property (nonatomic, readwrite) NSArray<NSBox *> *cards;
@property (nonatomic, readwrite) NSTextField *titleLabel;
@property (nonatomic, readwrite) NSButton *infoButton;
@property (nonatomic, readwrite) NSScrollView *tableScrollView;
@property (nonatomic, readwrite) NSTextField *hintLabel;
@property (nonatomic, readwrite) NSTableView *tableView;
@property (nonatomic, readwrite) NSSegmentedControl *addRemoveControl;
@property (nonatomic, readwrite, nullable) SimPlaylistColumnListControls *listColumns;
@property (nonatomic, readwrite, nullable) SimPlaylistColumnListControls *rowsColumns;
@end

@implementation SimPlaylistCustomColumnsControls

- (SimPlaylistPrefsLayoutReport)layoutReport {
    NSMutableArray<NSView *> *header = [NSMutableArray arrayWithObject:_titleLabel];
    if (_infoButton) [header addObject:_infoButton];
    return layoutReportOf(_page, _pageHeight, _cards, header, @[], nil, kMinColumns);
}

@end

#pragma mark - The builder

// Lays out one page: the helpers, plus the cards and (?) buttons as they come.
@interface SimPlaylistPrefsBuilder : NSObject
- (instancetype)initWithPage:(NSView *)page target:(id)target;
@end

@implementation SimPlaylistPrefsBuilder {
    NSView *_page;
    __weak id _target;
    SimPlaylistPrefsCards *_cards;
    NSMutableArray<NSBox *> *_cardBoxes;
    NSMutableArray<NSButton *> *_help;
    SimPlaylistPrefsControls *_c;
    NSTextField *_lastHint;  // the hint of the checkbox laid out last, nil for none
}

- (instancetype)initWithPage:(NSView *)page target:(id)target {
    self = [super init];
    if (self) {
        _page = page;
        _target = target;
        _cards = [[SimPlaylistPrefsCards alloc] initWithPage:page target:target];
        _cardBoxes = [NSMutableArray array];
        _help = [NSMutableArray array];
    }
    return self;
}

// The page's title at the top left, and the component info button at the right end of its row.
- (NSTextField *)addTitle:(const char *)text info:(NSButton *__strong *)info {
    NSTextField *title = JLCreatePreferencesTitle(ns(text));
    title.frame = NSMakeRect(kMargin, kTitleY, 400, 20);
    [_page addSubview:title];
    *info = JLAddPreferencesInfoButton(_page, title, _target, @selector(showComponentInfo:));
    return title;
}

// A card's box behind what was laid out from top to bottom; it's the page's backmost view once in.
- (CGFloat)closeCardAtX:(CGFloat)x top:(CGFloat)top bottom:(CGFloat)bottom width:(CGFloat)width {
    const CGFloat end = [_cards closeCardAtX:x top:top bottom:bottom width:width];
    NSBox *box = (NSBox *)_page.subviews.firstObject;
    if ([box isKindOfClass:[NSBox class]]) [_cardBoxes addObject:box];
    return end;
}

// A card's title, returning the label (for a (?) after it).
- (NSTextField *)addCardTitle:(const char *)text x:(CGFloat)x y:(CGFloat *)y {
    *y = [_cards addCardTitle:ns(text) x:x y:*y];
    return (NSTextField *)_page.subviews.lastObject;
}

- (NSTextField *)addHeading:(const char *)text x:(CGFloat)x y:(CGFloat *)y width:(CGFloat)width {
    *y = [_cards addHeading:ns(text) x:x y:*y width:width];
    return (NSTextField *)_page.subviews.lastObject;
}

- (void)addSubsection:(const char *)text x:(CGFloat)x y:(CGFloat *)y {
    *y = [_cards addSubsection:ns(text) x:x y:*y width:kInnerWidth];
}

// A checkbox the card's width, with its hint under it if any (the helper's layout), whose title wraps onto more lines when
// it is too long for one rather than being cut. _lastHint is its hint's label.
- (NSButton *)addCheckbox:(const char *)title
                     hint:(const char *)hint
                        x:(CGFloat)x
                        y:(CGFloat *)y
                   action:(SEL)action
               identifier:(NSString *)identifier {
    const CGFloat w = kInnerWidth;
    NSButton *box = [_cards addCheckbox:ns(title) hint:nil x:x y:y width:w action:action];
    box.identifier = identifier;
    if (std::ceil([box.cell cellSize].width) > w) {
        box.cell.wraps = YES;
        box.lineBreakMode = NSLineBreakByWordWrapping;
        const CGFloat height = std::ceil([box.cell cellSizeForBounds:NSMakeRect(0, 0, w, 1000)].height);
        const NSRect frame = box.frame;
        if (height > NSHeight(frame)) {
            box.frame = NSMakeRect(NSMinX(frame), NSMinY(frame), w, height);
            *y += height - NSHeight(frame);
        }
    }
    _lastHint = nil;
    if (hint) {
        *y -= kNilHintAdvance;
        _lastHint = [_cards addHint:ns(hint) x:x + kHintIndent y:y width:w - kHintIndent lines:1];
        *y += kRowGap;
    }
    return box;
}

- (void)addHelpAfter:(NSView *)anchor text:(const char *)text topic:(const char *)topic {
    [_help addObject:[_cards addHelpButtonAfter:anchor text:ns(text) topic:ns(topic)]];
}

// The line under a pattern field: a typo warning or "Preview: ..."; the controller sets it. fixed, when given, is a
// text of the line's own that shows when the pattern has no typo warning (the library sort note), and the line holds it
// until the controller sets it. The line reserves kPatternLineLines, or as many lines as a typo warning or the fixed
// text needs at its width, so each of those shows whole; a longer preview or list of typos is cut at the end of its
// last line.
- (NSTextField *)addPatternLineAtX:(CGFloat)x y:(CGFloat *)y width:(CGFloat)width fixed:(const char *)fixed {
    const CGFloat top = *y;
    NSTextField *line = [_cards addHint:@"" x:x y:y width:width lines:kPatternLineLines];
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (const simplaylist::PatternTypo &entry : simplaylist::kPatternTypos) {
        [texts addObject:ns(simplaylist::patternTypoWarning(entry.typo).c_str())];
    }
    if (fixed) [texts addObject:ns(fixed)];
    CGFloat height = NSHeight(line.frame);
    for (NSString *text in texts) {
        line.stringValue = text;
        height = std::max(height, std::ceil([line.cell cellSizeForBounds:NSMakeRect(0, 0, width, 10000)].height));
    }
    const int lines = std::max(kPatternLineLines, (int)std::ceil(height / kHintLineHeight - 0.01));
    height = std::max(height, lines * kHintLineHeight);
    line.stringValue = fixed ? ns(fixed) : @"";
    line.frame = NSMakeRect(x, top, width, height);
    *y = top + height;
    line.maximumNumberOfLines = lines;
    line.cell.truncatesLastVisibleLine = YES;
    return line;
}

// The note row under a pattern's line (P11-2): empty, so it takes no height until the controller shows something in it.
- (SimPlaylistPatternNoteRow *)addNoteRowUnderLine:(NSTextField *)line {
    return [[SimPlaylistPatternNoteRow alloc] initUnderLine:line page:_page target:_target];
}

// The column cards, one block each in the page's build order (kCardColumn's on SimPlaylist's page): each built at the first
// column's top, the views it added to the page recorded (its box, labels, hints, controls, (?) buttons and both spacing
// pairs), so -showColumns: can move them together (P10-D3). Until they are placed they overlap; nothing reads them in
// between.
- (void)buildCards:(NSArray<void (^)(void)> *)blocks {
    NSMutableArray<NSArray<NSView *> *> *cardViews = [NSMutableArray arrayWithCapacity:blocks.count];
    for (void (^build)(void) in blocks) {
        NSSet<NSView *> *before = [NSSet setWithArray:_page.subviews];
        build();
        NSMutableArray<NSView *> *added = [NSMutableArray array];
        for (NSView *view in _page.subviews) {
            if (![before containsObject:view]) [added addObject:view];
        }
        [cardViews addObject:[added copy]];
    }
    _c.cardViews = [cardViews copy];
    _c.cards = [_cardBoxes copy];
    _c.helpButtons = [_help copy];
    // Each note row's card: the one whose views hold its symbol. A page has only its own fields' rows.
    NSMutableArray<SimPlaylistPatternNoteRow *> *rows = [NSMutableArray array];
    if (_c.headerPatternNoteRow) [rows addObject:_c.headerPatternNoteRow];
    if (_c.groupPatternNoteRow) [rows addObject:_c.groupPatternNoteRow];
    if (_c.subgroupPatternNoteRow) [rows addObject:_c.subgroupPatternNoteRow];
    if (_c.librarySortNoteRow) [rows addObject:_c.librarySortNoteRow];
    for (SimPlaylistPatternNoteRow *row in rows) {
        for (NSUInteger k = 0; k < cardViews.count; k++) {
            if ([cardViews[k] indexOfObjectIdenticalTo:row.icon] != NSNotFound) row.cardIndex = (NSInteger)k;
        }
    }
}

- (SimPlaylistPrefsControls *)buildMain {
    _c = [[SimPlaylistPrefsControls alloc] init];
    _c.page = _page;
    NSButton *info = nil;
    _c.titleLabel = [self addTitle:prefs_text::kPageTitle info:&info];
    _c.infoButton = info;

    [self buildCards:@[
        ^{ [self buildGroupingAtX:kMargin y:kCardsTop]; },
        ^{ [self buildDisplayStyleAtX:kMargin y:kCardsTop]; },
        ^{ [self buildTrackLinesAtX:kMargin y:kCardsTop]; },
        ^{ [self buildAlbumArtAtX:kMargin y:kCardsTop]; },
        ^{ [self buildLayoutLinesAtX:kMargin y:kCardsTop]; },
    ]];
    [_c showColumns:kMinColumns];
    // 6. Try JL Shell under every column (P9-10, P10-D4): no gate and no row until the controller lays it out with its
    // mode; it sets the page's height and frame.
    _c.layoutHelper = _cards;
    [_c layoutShellCard:simplaylist::ShellCardRow{}
                   help:ns(simplaylist::shellTrialHelpText("", true).c_str())
                   gate:nil
               elements:simplaylist::ShellElements{}];
    [_c showSpacingForHeaderStyle:simplaylist_config::kDefaultHeaderDisplayStyle];
    return _c;
}

// The Behavior page (S47): its two cards side by side, two columns at every pane width.
- (SimPlaylistPrefsControls *)buildBehavior {
    _c = [[SimPlaylistPrefsControls alloc] init];
    _c.page = _page;
    _c.singleColumnCount = 2;
    NSButton *info = nil;
    _c.titleLabel = [self addTitle:prefs_text::kBehaviorPageTitle info:&info];
    _c.infoButton = info;
    [self buildCards:@[
        ^{ [self buildBehaviorAtX:kMargin y:kCardsTop]; },
        ^{ [self buildBrowsingSearchAtX:kMargin y:kCardsTop]; },
    ]];
    _c.layoutHelper = _cards;
    [_c showColumns:2];
    return _c;
}

// 1. Grouping: the preset and its patterns.
- (CGFloat)buildGroupingAtX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kInnerWidth;
    CGFloat y = top + kCardPad;
    [self addCardTitle:prefs_text::kGroupingCard x:x y:&y];

    [self addHeading:prefs_text::kPresetHeading x:x y:&y width:w];
    _c.presetPopup = [_cards addPopup:@[] action:@selector(presetChanged:) x:x y:&y width:w];
    _c.presetPopup.identifier = SimPlaylistPrefsPresetId;
    y += kRowGap;

    NSTextField *headerHeading = [self addHeading:prefs_text::kHeaderPatternHeading x:x y:&y width:w];
    [self addHelpAfter:headerHeading text:prefs_text::kPatternSyntaxHelp topic:prefs_text::kPatternSyntaxTopic];
    _c.headerPatternField = [_cards addTextField:@"" placeholder:ns(prefs_text::kHeaderPatternPlaceholder) x:x y:&y width:w];
    _c.headerPatternField.identifier = SimPlaylistPrefsHeaderPatternId;
    _c.headerPatternLine = [self addPatternLineAtX:x y:&y width:w fixed:nullptr];
    _c.headerPatternNoteRow = [self addNoteRowUnderLine:_c.headerPatternLine];
    y += kRowGap;

    // "Use different pattern for the group" (P9-6, after PR #26 by Scannou): the box and its (?), whose text ends with the
    // advice to fix the tags instead, then the field indented under it with its line. The controller enables them
    // (core/simplaylist/PrefsRules.h).
    _c.groupPatternCheckbox = [self addCheckbox:prefs_text::kGroupPatternCheckbox
                                           hint:nullptr
                                              x:x
                                              y:&y
                                         action:@selector(groupPatternEnabledChanged:)
                                     identifier:SimPlaylistPrefsGroupPatternCheckboxId];
    [self addHelpAfter:_c.groupPatternCheckbox text:prefs_text::kGroupPatternHelp topic:prefs_text::kGroupPatternTopic];
    y -= kFieldUnderCheckbox;
    _c.groupPatternField = [_cards addTextField:@""
                                    placeholder:ns(prefs_text::kGroupPatternPlaceholder)
                                              x:x + kHintIndent
                                              y:&y
                                          width:w - kHintIndent];
    _c.groupPatternField.identifier = SimPlaylistPrefsGroupPatternId;
    _c.groupPatternLine = [self addPatternLineAtX:x + kHintIndent y:&y width:w - kHintIndent fixed:nullptr];
    _c.groupPatternNoteRow = [self addNoteRowUnderLine:_c.groupPatternLine];
    y += kRowGap;

    [self addHeading:prefs_text::kSubgroupPatternHeading x:x y:&y width:w];
    _c.subgroupPatternField = [_cards addTextField:@""
                                       placeholder:ns(prefs_text::kSubgroupPatternPlaceholder)
                                                 x:x
                                                 y:&y
                                             width:w];
    _c.subgroupPatternField.identifier = SimPlaylistPrefsSubgroupPatternId;
    _c.subgroupPatternLine = [self addPatternLineAtX:x y:&y width:w fixed:nullptr];
    _c.subgroupPatternNoteRow = [self addNoteRowUnderLine:_c.subgroupPatternLine];
    y += kRowGap;
    _c.showFirstSubgroupCheckbox = [self addCheckbox:prefs_text::kShowFirstSubgroupCheckbox
                                                hint:nullptr
                                                   x:x
                                                   y:&y
                                              action:@selector(showFirstSubgroupChanged:)
                                          identifier:@"show_first_subgroup_header"];
    _c.hideSingleSubgroupCheckbox = [self addCheckbox:prefs_text::kHideSingleSubgroupCheckbox
                                                 hint:nullptr
                                                    x:x
                                                    y:&y
                                               action:@selector(hideSingleSubgroupChanged:)
                                           identifier:@"hide_single_subgroup"];
    return [self closeCardAtX:cardX top:top bottom:y - kNilHintAdvance width:kColumnWidth];
}

// 2. Display Style (P10-1, D339): the style, the linked playlists', the search view's (A2b) and the radios' (S50), and Rows' and Grid's
// options; List's group headers; the column header; then the glass background and the welcome sheet again. The
// controller enables each setting for the styles selected (-enableSettingsForSelectedStyles).
- (CGFloat)buildDisplayStyleAtX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kInnerWidth;
    CGFloat y = top + kCardPad;
    [self addCardTitle:prefs_text::kDisplayStyleCard x:x y:&y];

    [self addHeading:prefs_text::kStyleHeading x:x y:&y width:w];
    _c.displayStylePopup = [_cards addPopup:displayStyleItems(simplaylist::DisplayStylePrefsControl::Style)
                                     action:@selector(displayStyleChanged:)
                                          x:x
                                          y:&y
                                      width:w];
    _c.displayStylePopup.identifier = @"display_style";
    y += kRowGap;
    // The kinds' own styles (display-profiles design A.5): linked playlists, the search view, then radios, with the hint that
    // says which playlists are linked and what a radio is.
    [self addHeading:prefs_text::kLinkedStyleHeading x:x y:&y width:w];
    _c.linkedStylePopup = [_cards addPopup:kindStyleItems() action:@selector(linkedDisplayStyleChanged:) x:x y:&y width:w];
    _c.linkedStylePopup.identifier = @"linked_display_style";
    y += kRowGap;
    [self addHeading:prefs_text::kSearchStyleHeading x:x y:&y width:w];
    _c.searchStylePopup = [_cards addPopup:kindStyleItems() action:@selector(searchDisplayStyleChanged:) x:x y:&y width:w];
    _c.searchStylePopup.identifier = @"search_display_style";
    y += kRowGap;
    [self addHeading:prefs_text::kRadioStyleHeading x:x y:&y width:w];
    _c.radioStylePopup = [_cards addPopup:kindStyleItems() action:@selector(radioDisplayStyleChanged:) x:x y:&y width:w];
    _c.radioStylePopup.identifier = @"radio_display_style";
    [_cards addHint:ns(prefs_text::kKindStyleHint) x:x y:&y width:w lines:3];
    y += kRowGap;
    _c.rowsGroupHeadersHeading = [self addHeading:prefs_text::kRowsHeading x:x y:&y width:w];
    _c.rowsGroupHeadersPopup = [_cards addPopup:displayStyleItems(simplaylist::DisplayStylePrefsControl::RowsGroupHeaders)
                                         action:@selector(rowsGroupHeadersChanged:)
                                              x:x
                                              y:&y
                                          width:w];
    _c.rowsGroupHeadersPopup.identifier = @"rows_group_headers";
    y += kRowGap;
    _c.gridTileSizeHeading = [self addHeading:prefs_text::kGridHeading x:x y:&y width:w];
    _c.gridTileSizePopup = [_cards addPopup:displayStyleItems(simplaylist::DisplayStylePrefsControl::GridTileSize)
                                     action:@selector(gridTileSizeChanged:)
                                          x:x
                                          y:&y
                                      width:w];
    _c.gridTileSizePopup.identifier = @"grid_tile_size";
    [_cards addHint:ns(prefs_text::kDisplayStyleHint) x:x y:&y width:w lines:1];
    y += kRowGap;

    // List's group headers.
    [self addSubsection:prefs_text::kGroupHeadersSubsection x:x y:&y];
    _c.headerDisplayHeading = [self addHeading:prefs_text::kHeaderDisplayHeading x:x y:&y width:w];
    _c.headerStylePopup = [_cards addPopup:headerDisplayItems() action:@selector(headerStyleChanged:) x:x y:&y width:w];
    _c.headerStylePopup.identifier = @"header_display_style";
    [_cards addHint:ns(prefs_text::kHeaderDisplayHint) x:x y:&y width:w lines:1];
    y += kRowGap;

    _c.groupHeaderSpacingHeading = [self addHeading:prefs_text::kGroupHeaderSpacingHeading x:x y:&y width:w];
    _c.groupHeaderSpacingPopup = [_cards addPopup:itemsOf(prefs_text::kGroupHeaderSpacingItems)
                                           action:@selector(groupHeaderSpacingChanged:)
                                                x:x
                                                y:&y
                                            width:w];
    _c.groupHeaderSpacingPopup.identifier = @"group_header_spacing";
    y += kRowGap;
    _c.albumSpacingHeading = [self addHeading:prefs_text::kAlbumSpacingHeading x:x y:&y width:w];
    _c.inlineAlbumSpacingPopup = [_cards addPopup:itemsOf(prefs_text::kAlbumSpacingItems)
                                           action:@selector(inlineAlbumSpacingChanged:)
                                                x:x
                                                y:&y
                                            width:w];
    _c.inlineAlbumSpacingPopup.identifier = @"inline_album_spacing";
    _c.inlineAlbumSpacingPopup.toolTip = ns(prefs_text::kAlbumSpacingTooltip);
    y += kRowGap;
    _c.showGroupDurationCheckbox = [self addCheckbox:prefs_text::kShowGroupDurationCheckbox
                                                hint:nullptr
                                                   x:x
                                                   y:&y
                                              action:@selector(showGroupDurationChanged:)
                                          identifier:@"show_group_duration"];

    // The column header.
    [self addSubsection:prefs_text::kColumnHeaderSubsection x:x y:&y];
    [self addHeading:prefs_text::kColumnHeaderSizeHeading x:x y:&y width:w];
    _c.headerSizePopup = [_cards addPopup:itemsOf(prefs_text::kSizeItems) action:@selector(headerSizeChanged:) x:x y:&y width:w];
    _c.headerSizePopup.identifier = @"column_header_size";
    y += kRowGap;
    [self addHeading:prefs_text::kAccentHeading x:x y:&y width:w];
    _c.headerAccentPopup = [_cards addPopup:itemsOf(prefs_text::kAccentItems)
                                     action:@selector(headerAccentChanged:)
                                          x:x
                                          y:&y
                                      width:w];
    _c.headerAccentPopup.identifier = @"header_accent_color";
    y += kRowGap;
    // P9-7 adds the sort hint here.

    // The panel: its glass background, album colors (experimental, P13 S1), and the welcome sheet at the card's end.
    [self addSubsection:prefs_text::kPanelSubsection x:x y:&y];
    _c.glassBackgroundCheckbox = [self addCheckbox:prefs_text::kGlassBackgroundCheckbox
                                              hint:prefs_text::kGlassBackgroundHint
                                                 x:x
                                                 y:&y
                                            action:@selector(glassBackgroundChanged:)
                                        identifier:@"glass_background"];
    _c.albumColorsCheckbox = [self addCheckbox:prefs_text::kAlbumColorsCheckbox
                                          hint:prefs_text::kAlbumColorsHint
                                             x:x
                                             y:&y
                                        action:@selector(albumColorsChanged:)
                                    identifier:@"album_colors"];

    NSButton *welcome = [_cards addRightButton:ns(simplaylist::kWelcomeSheetButtonTitle)
                                        action:@selector(showWelcomeSheet:)
                                             x:x
                                             y:y
                                         width:w];
    welcome.identifier = SimPlaylistPrefsWelcomeSheetId;
    _c.welcomeSheetButton = welcome;
    y += welcome.frame.size.height;
    return [self closeCardAtX:cardX top:top bottom:y width:kColumnWidth];
}

// 3. Track Lines: the rows themselves.
- (CGFloat)buildTrackLinesAtX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kInnerWidth;
    CGFloat y = top + kCardPad;
    [self addCardTitle:prefs_text::kTrackLinesCard x:x y:&y];

    [self addHeading:prefs_text::kRowSizeHeading x:x y:&y width:w];
    _c.displaySizePopup = [_cards addPopup:itemsOf(prefs_text::kSizeItems) action:@selector(displaySizeChanged:) x:x y:&y width:w];
    _c.displaySizePopup.identifier = @"display_size";
    y += kRowGap;
    _c.nowPlayingShadingCheckbox = [self addCheckbox:prefs_text::kNowPlayingShadingCheckbox
                                                hint:nullptr
                                                   x:x
                                                   y:&y
                                              action:@selector(nowPlayingShadingChanged:)
                                          identifier:@"now_playing_shading"];
    _c.dimParenthesesCheckbox = [self addCheckbox:prefs_text::kDimParenthesesCheckbox
                                             hint:nullptr
                                                x:x
                                                y:&y
                                           action:@selector(dimParenthesesChanged:)
                                       identifier:@"dim_parentheses"];
    [self addHeading:prefs_text::kQueueColumnHeading x:x y:&y width:w];
    _c.queueDisplayStylePopup = [_cards addPopup:itemsOf(prefs_text::kQueueColumnItems)
                                          action:@selector(queueDisplayStyleChanged:)
                                               x:x
                                               y:&y
                                           width:w];
    _c.queueDisplayStylePopup.identifier = @"queue_display_style";
    y += kRowGap;
    return [self closeCardAtX:cardX top:top bottom:y - kRowGap width:kColumnWidth];
}

// The Behavior page's first card: playback, clicks on links, the library selection, Finder, troubleshooting.
- (CGFloat)buildBehaviorAtX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kInnerWidth;
    CGFloat y = top + kCardPad;
    [self addCardTitle:prefs_text::kBehaviorCard x:x y:&y];

    [self addSubsection:prefs_text::kPlaybackSubsection x:x y:&y];
    _c.preserveQueueCheckbox = [self addCheckbox:prefs_text::kPreserveQueueCheckbox
                                            hint:nullptr
                                               x:x
                                               y:&y
                                          action:@selector(preserveQueueChanged:)
                                      identifier:@"doubleclick_preserves_queue"];
    _c.keepPlayingPlaylistCheckbox = [self addCheckbox:prefs_text::kKeepPlayingCheckbox
                                                  hint:prefs_text::kKeepPlayingNote
                                                     x:x
                                                     y:&y
                                                action:@selector(keepPlayingPlaylistChanged:)
                                            identifier:@"keep_playing_playlist"];
    [self addHelpAfter:_c.keepPlayingPlaylistCheckbox text:prefs_text::kKeepPlayingHelp topic:prefs_text::kKeepPlayingTopic];

    [self addSubsection:prefs_text::kClicksSubsection x:x y:&y];
    [self addHeading:prefs_text::kLinkClickHeading x:x y:&y width:w];
    _c.linkClickPopup = [_cards addPopup:itemsOf(prefs_text::kLinkClickItems)
                                  action:@selector(linkClickChanged:)
                                       x:x
                                       y:&y
                                   width:w];
    _c.linkClickPopup.identifier = @"link_click";
    [_cards addHint:ns(prefs_text::kLinkClickHint) x:x y:&y width:w lines:3];
    y += kRowGap;

    [self addSubsection:prefs_text::kLibrarySubsection x:x y:&y];
    _c.sortLibrarySelectionCheckbox = [self addCheckbox:prefs_text::kSortLibraryCheckbox
                                                   hint:nullptr
                                                      x:x
                                                      y:&y
                                                 action:@selector(sortLibrarySelectionChanged:)
                                             identifier:@"sort_library_selection"];
    y -= kFieldUnderCheckbox;  // the field belongs to the checkbox
    _c.librarySortPatternField = [_cards addTextField:@""
                                          placeholder:ns(simplaylist_config::kDefaultLibrarySelectionSortPattern)
                                                    x:x + kHintIndent
                                                    y:&y
                                                width:w - kHintIndent];
    _c.librarySortPatternField.identifier = SimPlaylistPrefsLibrarySortPatternId;
    _c.librarySortNote = [self addPatternLineAtX:x + kHintIndent
                                                y:&y
                                            width:w - kHintIndent
                                            fixed:prefs_text::kLibrarySortNote];
    _c.librarySortNoteRow = [self addNoteRowUnderLine:_c.librarySortNote];
    y += kRowGap;

    [self addSubsection:prefs_text::kFinderSubsection x:x y:&y];
    [self addHeading:prefs_text::kOpenFromFinderHeading x:x y:&y width:w];
    _c.finderOpenBehaviorPopup = [_cards addPopup:itemsOf(prefs_text::kFinderOpenItems)
                                           action:@selector(finderOpenBehaviorChanged:)
                                                x:x
                                                y:&y
                                            width:w];
    _c.finderOpenBehaviorPopup.identifier = @"finder_open_behavior";
    y += kRowGap;
    _c.dragToFinderMoveCheckbox = [self addCheckbox:prefs_text::kDragToFinderMoveCheckbox
                                               hint:prefs_text::kDragToFinderMoveWarning
                                                  x:x
                                                  y:&y
                                             action:@selector(dragToFinderMoveChanged:)
                                         identifier:@"drag_to_finder_move"];
    _lastHint.textColor = [NSColor systemOrangeColor];  // its warning, in orange

    [self addSubsection:prefs_text::kTroubleshootingSubsection x:x y:&y];
    _c.debugRenderingCheckbox = [self addCheckbox:prefs_text::kDebugRenderingCheckbox
                                             hint:nullptr
                                                x:x
                                                y:&y
                                           action:@selector(debugRenderingChanged:)
                                       identifier:@"debug_rendering"];
    return [self closeCardAtX:cardX top:top bottom:y - kNilHintAdvance width:kColumnWidth];
}

// 4. Album Art: its size, and the cover cache.
- (CGFloat)buildAlbumArtAtX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kInnerWidth;
    CGFloat y = top + kCardPad;
    [self addCardTitle:prefs_text::kAlbumArtCard x:x y:&y];

    const CGFloat headingY = y;
    [self addHeading:prefs_text::kAlbumArtSizeHeading x:x y:&y width:w - kValueLabelReserve];
    _c.albumArtSizeLabel = [_cards addValueLabel:@"" x:x y:headingY width:w];
    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(x, y, w, kSliderHeight)];
    slider.minValue = 40;
    slider.maxValue = 300;
    slider.target = _target;
    slider.action = @selector(albumArtSizeChanged:);
    slider.identifier = @"album_art_size";
    [_page addSubview:slider];
    _c.albumArtSizeSlider = slider;
    y += kSliderHeight + 4 + kRowGap;

    // The cover cache's size at the left, [Clear] at the right, on one row.
    NSButton *clear = [_cards addRightButton:ns(prefs_text::kClearButton) action:@selector(clearArtCache:) x:x y:y width:w];
    clear.toolTip = ns(prefs_text::kCoverCacheHint);
    clear.identifier = SimPlaylistPrefsClearArtCacheId;
    _c.clearArtCacheButton = clear;
    const NSSize button = clear.frame.size;
    _c.artCacheSizeLabel = [_cards addSmallLabel:@""
                                           frame:NSMakeRect(x, y + (button.height - 15) / 2,
                                                            w - button.width - kButtonGap, 15)];
    y += button.height + 4;
    [_cards addHint:ns(prefs_text::kCoverCacheHint) x:x y:&y width:w lines:1];
    return [self closeCardAtX:cardX top:top bottom:y width:kColumnWidth];
}

// 5. Layout Lines: a line that binds a panel to one playlist, and how to try it.
- (CGFloat)buildLayoutLinesAtX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kInnerWidth;
    CGFloat y = top + kCardPad;
    NSTextField *title = [self addCardTitle:prefs_text::kLayoutLinesCard x:x y:&y];
    [self addHelpAfter:title text:prefs_text::kTryALineHelp topic:prefs_text::kTryALineTopic];

    [_cards addHint:ns(prefs_text::kLayoutLinesNote) x:x y:&y width:w lines:1];
    y += kRowGap;

    // The playlist pop-up and [Copy Line] right of it, on one row, the button centred on the pop-up.
    const CGFloat row = y;
    NSButton *copy = [_cards addRightButton:ns(prefs_text::kCopyLineButton) action:@selector(copyLayoutLine:) x:x y:row width:w];
    copy.identifier = SimPlaylistPrefsCopyLineId;
    _c.layoutLineCopyButton = copy;
    const NSSize button = copy.frame.size;
    _c.layoutLinePlaylistPopup = [_cards addPopup:@[] action:nil x:x y:&y width:w - button.width - kButtonGap - 2];
    _c.layoutLinePlaylistPopup.identifier = SimPlaylistPrefsLayoutLinePlaylistId;
    const CGFloat popupHeight = _c.layoutLinePlaylistPopup.frame.size.height;
    copy.frameOrigin = NSMakePoint(copy.frame.origin.x, row + (popupHeight - button.height) / 2);
    y = row + std::max(popupHeight, button.height);
    return [self closeCardAtX:cardX top:top bottom:y width:kColumnWidth];
}

// The Behavior page's second card, Browsing and Search (S20, U2-2): the suite switch (D210's checkbox and note); the
// search engine, and under it the search mode and Local's split (S43, K2 and K5), shown whenever the engine is; and the
// four panel lines (File Info's since display-profiles B.5), each on its own row with its button at the right.
- (CGFloat)buildBrowsingSearchAtX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kInnerWidth;
    CGFloat y = top + kCardPad;
    [self addCardTitle:simplaylist::kBrowsingSearchCardTitle x:x y:&y];

    _c.browsingCheckbox = [self addCheckbox:simplaylist::kBrowsingCheckboxTitle
                                       hint:simplaylist::kBrowsingNote
                                          x:x
                                          y:&y
                                     action:@selector(browsingChanged:)
                                 identifier:SimPlaylistPrefsBrowsingId];

    [self addHeading:simplaylist::kSearchEngineHeading x:x y:&y width:w];
    _c.searchEnginePopup = [_cards addPopup:itemsOf(simplaylist::kSearchEngineItems)
                                     action:@selector(searchEngineChanged:)
                                          x:x
                                          y:&y
                                      width:w];
    _c.searchEnginePopup.identifier = @"search_engine";
    [_cards addHint:ns(simplaylist::kSearchEngineHint) x:x y:&y width:w lines:1];
    y += kRowGap;

    [self addHeading:simplaylist::kSearchModeHeading x:x y:&y width:w];
    _c.searchModePopup = [_cards addPopup:itemsOf(simplaylist::kSearchModeItems)
                                   action:@selector(searchModeChanged:)
                                        x:x
                                        y:&y
                                    width:w];
    _c.searchModePopup.identifier = @"search_mode";
    [_cards addHint:ns(simplaylist::kSearchModeHint) x:x y:&y width:w lines:1];
    y += kRowGap;

    _c.searchSplitLocalCheckbox = [self addCheckbox:simplaylist::kSplitLocalTitle
                                               hint:simplaylist::kSplitLocalHint
                                                  x:x
                                                  y:&y
                                             action:@selector(searchSplitLocalChanged:)
                                         identifier:@"search_split_local"];
    _c.searchSplitLocalCheckbox.toolTip = ns(simplaylist::kSplitLocalToolTip);

    NSTextField *linesHeading = [self addHeading:simplaylist::kPanelLinesHeading x:x y:&y width:w];
    [self addHelpAfter:linesHeading text:simplaylist::kPanelLinesHelp topic:simplaylist::kPanelLinesTopic];
    [_cards addHint:ns(simplaylist::kPanelLinesHint) x:x y:&y width:w lines:1];
    y += kRowGap;
    struct LineButton {
        const char *title;
        SEL action;
        NSString *identifier;
    };
    const LineButton buttons[] = {
        {simplaylist::kCopySearchLineTitle, @selector(copySearchPanelLine:), SimPlaylistPrefsCopySearchLineId},
        {simplaylist::kCopyBrowserLineTitle, @selector(copyBrowserPanelLine:), SimPlaylistPrefsCopyBrowserLineId},
        {simplaylist::kCopyNowPlayingLineTitle, @selector(copyNowPlayingPanelLine:), SimPlaylistPrefsCopyNowPlayingLineId},
        {simplaylist::kCopyFileInfoLineTitle, @selector(copyFileInfoPanelLine:), SimPlaylistPrefsCopyFileInfoLineId},
    };
    NSMutableArray<NSButton *> *made = [NSMutableArray array];
    for (const LineButton &line : buttons) {
        NSButton *button = [_cards addRightButton:ns(line.title) action:line.action x:x y:y width:w];
        button.identifier = line.identifier;
        [made addObject:button];
        y += button.frame.size.height + 4;
    }
    // One width, the widest's, so the four read as a set; still at the inner right edge.
    CGFloat widest = 0;
    for (NSButton *button in made) widest = std::max(widest, NSWidth(button.frame));
    for (NSButton *button in made) {
        const NSRect frame = button.frame;
        button.frame = NSMakeRect(NSMaxX(frame) - widest, NSMinY(frame), widest, NSHeight(frame));
    }
    _c.searchLineCopyButton = made[0];
    _c.browserLineCopyButton = made[1];
    _c.nowPlayingLineCopyButton = made[2];
    _c.fileInfoLineCopyButton = made[3];
    return [self closeCardAtX:cardX top:top bottom:y - 4 width:kColumnWidth];
}

// A table as these pages have them: 20 pt rows, no gaps, one selection. Its columns go in before -addTable:inFrame: puts
// it on the page, in a bordered scroll view.
static NSTableView *newTable(CGFloat width, CGFloat height, NSString *identifier) {
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    table.rowHeight = 20;
    table.intercellSpacing = NSMakeSize(0, 0);
    table.usesAlternatingRowBackgroundColors = NO;
    table.allowsColumnReordering = NO;
    table.allowsMultipleSelection = NO;
    table.identifier = identifier;
    return table;
}

- (NSScrollView *)addTable:(NSTableView *)table inFrame:(NSRect)frame {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:frame];
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = NO;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSLineBorder;
    scroll.documentView = table;
    [_page addSubview:scroll];
    return scroll;
}

// The Custom Columns page: one full-width card around the table.
- (SimPlaylistCustomColumnsControls *)buildCustomColumns {
    SimPlaylistCustomColumnsControls *c = [[SimPlaylistCustomColumnsControls alloc] init];
    const CGFloat bottom = [self addCustomColumnsCardTo:c
                                              pageTitle:prefs_text::kCustomColumnsPageTitle
                                                   hint:prefs_text::kCustomColumnsHint
                                            tableHeight:kCustomColumnsTableHeight];
    return [self finishColumnsPage:c bottom:bottom];
}

// The Columns page (K3): that card, and the two sets' lists side by side under it.
- (SimPlaylistCustomColumnsControls *)buildColumns {
    SimPlaylistCustomColumnsControls *c = [[SimPlaylistCustomColumnsControls alloc] init];
    const CGFloat top = [self addCustomColumnsCardTo:c
                                           pageTitle:prefs_text::kColumnsPageTitle
                                                hint:prefs_text::kColumnsPageCustomHint
                                         tableHeight:kColumnsPageCustomTableHeight] + kCardGap;
    CGFloat listBottom = 0, rowsBottom = 0;
    c.listColumns = [self addColumnListAtX:kMargin
                                       top:top
                                     title:prefs_text::kListColumnsCard
                                      hint:prefs_text::kListColumnsHint
                                identifier:SimPlaylistPrefsListColumnsTableId
                                    widths:NO
                                    bottom:&listBottom];
    c.rowsColumns = [self addColumnListAtX:kMargin + kColumnWidth + kColumnGap
                                       top:top
                                     title:prefs_text::kRowsColumnsCard
                                      hint:prefs_text::kRowsColumnsHint
                                identifier:SimPlaylistPrefsRowsColumnsTableId
                                    widths:YES
                                    bottom:&rowsBottom];
    return [self finishColumnsPage:c bottom:std::max(listBottom, rowsBottom)];
}

- (SimPlaylistCustomColumnsControls *)finishColumnsPage:(SimPlaylistCustomColumnsControls *)c bottom:(CGFloat)bottom {
    c.cards = [_cardBoxes copy];
    c.pageHeight = bottom + kMargin;
    _page.frame = NSMakeRect(0, 0, pageWidth(2), c.pageHeight);
    return c;
}

// One set's list in a card of its own: a checkbox and the column's name, and with widths a width in points.
- (SimPlaylistColumnListControls *)addColumnListAtX:(CGFloat)cardX
                                                top:(CGFloat)top
                                              title:(const char *)title
                                               hint:(const char *)hint
                                         identifier:(NSString *)identifier
                                             widths:(BOOL)widths
                                             bottom:(CGFloat *)bottom {
    SimPlaylistColumnListControls *c = [[SimPlaylistColumnListControls alloc] init];
    const CGFloat x = cardX + kCardPad;
    CGFloat y = top + kCardPad;
    [self addCardTitle:title x:x y:&y];
    c.hintLabel = [_cards addHint:ns(hint) x:x y:&y width:kInnerWidth lines:2];
    y += kRowGap - 4;

    NSTableView *table = newTable(kInnerWidth, kColumnListTableHeight, identifier);
    // The name takes what the others, of a fixed width, leave.
    table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    const auto add = [&](NSString *key, NSString *columnTitle, CGFloat width, BOOL fixed) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:key];
        column.title = columnTitle;
        column.width = width;
        column.minWidth = fixed ? width : 60;
        if (fixed) column.maxWidth = width;
        column.resizingMask = fixed ? NSTableColumnNoResizing : NSTableColumnAutoresizingMask;
        [table addTableColumn:column];
        return column;
    };
    add(@"shown", @"", 24, YES);
    add(@"name", @"Column", widths ? 144 : 240, NO);
    if (widths) add(@"width", @"Width", 100, YES).headerToolTip = ns(prefs_text::kRowsWidthTooltip);
    [self addTable:table inFrame:NSMakeRect(x, y, kInnerWidth, kColumnListTableHeight)];
    [table sizeToFit];
    c.tableView = table;
    *bottom = [self closeCardAtX:cardX top:top bottom:y + kColumnListTableHeight width:kColumnWidth];
    return c;
}

// The page's title and the card around the custom columns' table. Returns the card's bottom.
- (CGFloat)addCustomColumnsCardTo:(SimPlaylistCustomColumnsControls *)c
                        pageTitle:(const char *)pageTitle
                             hint:(const char *)hint
                      tableHeight:(CGFloat)tableHeight {
    c.page = _page;
    NSButton *info = nil;
    c.titleLabel = [self addTitle:pageTitle info:&info];
    c.infoButton = info;

    const CGFloat cardX = kMargin;
    const CGFloat cardWidth = pageWidth(2) - 2 * kMargin;
    const CGFloat x = cardX + kCardPad, w = cardWidth - 2 * kCardPad;  // 592
    const CGFloat top = kCardsTop;
    CGFloat y = top + kCardPad;
    [self addCardTitle:prefs_text::kCustomColumnsCard x:x y:&y];
    c.hintLabel = [_cards addHint:ns(hint) x:x y:&y width:w lines:1];
    y += kRowGap - 4;

    // The table as the page had it before P9-4: its columns, widths, row height and grid.
    NSTableView *table = newTable(w, tableHeight, SimPlaylistPrefsCustomColumnsTableId);
    table.gridStyleMask = NSTableViewSolidVerticalGridLineMask;
    table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;

    NSTableColumn *nameColumn = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    nameColumn.title = @"Name";
    nameColumn.width = 120;
    nameColumn.minWidth = 60;
    [table addTableColumn:nameColumn];

    NSTableColumn *alignColumn = [[NSTableColumn alloc] initWithIdentifier:@"align"];
    alignColumn.title = @"Align";
    alignColumn.width = 65;
    alignColumn.minWidth = 65;
    alignColumn.maxWidth = 65;
    [table addTableColumn:alignColumn];

    // Takes the rest of the width
    NSTableColumn *patternColumn = [[NSTableColumn alloc] initWithIdentifier:@"pattern"];
    patternColumn.title = @"Pattern";
    patternColumn.width = 273;
    patternColumn.minWidth = 100;
    [table addTableColumn:patternColumn];

    c.tableScrollView = [self addTable:table inFrame:NSMakeRect(x, y, w, tableHeight)];
    c.tableView = table;
    y += tableHeight + kAddRemoveGap;

    // +/- under the table's bottom-left corner
    NSSegmentedControl *addRemove = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(x, y, 48, 24)];
    addRemove.segmentCount = 2;
    [addRemove setLabel:@"+" forSegment:0];
    [addRemove setLabel:@"-" forSegment:1];
    [addRemove setWidth:24 forSegment:0];
    [addRemove setWidth:24 forSegment:1];
    addRemove.segmentStyle = NSSegmentStyleSmallSquare;
    addRemove.target = _target;
    addRemove.action = @selector(addRemoveClicked:);
    [addRemove setEnabled:YES forSegment:0];
    [addRemove setEnabled:NO forSegment:1];
    addRemove.identifier = SimPlaylistPrefsCustomColumnsAddRemoveId;
    [_page addSubview:addRemove];
    c.addRemoveControl = addRemove;
    y += 24;

    return [self closeCardAtX:cardX top:top bottom:y width:cardWidth];
}

@end

#pragma mark - The pages

@implementation SimPlaylistPrefsPage

+ (NSView *)newPage {
    return [[SimPlaylistPrefsPageView alloc] initWithFrame:NSMakeRect(0, 0, pageWidth(2), 600)];
}

+ (NSScrollView *)scrollViewForPage:(NSView *)page {
    // The page keeps the width it sets itself: its columns' (P10-2), and a pane narrower than two scrolls sideways.
    page.autoresizingMask = 0;
    SimPlaylistPrefsScrollView *scrollView =
        [[SimPlaylistPrefsScrollView alloc] initWithFrame:NSMakeRect(0, 0, pageWidth(2), 600)];
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSNoBorder;
    scrollView.drawsBackground = NO;
    scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scrollView.documentView = page;
    [scrollView fitPage];
    return scrollView;
}

+ (SimPlaylistPrefsControls *)buildInto:(NSView *)page target:(id)target {
    SimPlaylistPrefsControls *controls = [[[SimPlaylistPrefsBuilder alloc] initWithPage:page target:target] buildMain];
    if ([page isKindOfClass:[SimPlaylistPrefsPageView class]]) ((SimPlaylistPrefsPageView *)page).controls = controls;
    // Built into a scroll view already sized (the controller makes it first): its columns at once (P10-D5).
    NSScrollView *scrollView = page.enclosingScrollView;
    if ([scrollView isKindOfClass:[SimPlaylistPrefsScrollView class]]) [(SimPlaylistPrefsScrollView *)scrollView fitPage];
    return controls;
}

+ (SimPlaylistPrefsControls *)buildBehaviorInto:(NSView *)page target:(id)target {
    SimPlaylistPrefsControls *controls = [[[SimPlaylistPrefsBuilder alloc] initWithPage:page target:target] buildBehavior];
    if ([page isKindOfClass:[SimPlaylistPrefsPageView class]]) ((SimPlaylistPrefsPageView *)page).controls = controls;
    return controls;
}

+ (CGFloat)paneWidthForPageWidth:(CGFloat)width {
    return width + legacyScrollerWidth();
}

+ (SimPlaylistCustomColumnsControls *)buildCustomColumnsInto:(NSView *)page target:(id)target {
    return [[[SimPlaylistPrefsBuilder alloc] initWithPage:page target:target] buildCustomColumns];
}

+ (SimPlaylistCustomColumnsControls *)buildColumnsInto:(NSView *)page target:(id)target {
    return [[[SimPlaylistPrefsBuilder alloc] initWithPage:page target:target] buildColumns];
}

+ (CGFloat)shellCardInnerWidth {
    return kWideInnerWidth;
}

@end
