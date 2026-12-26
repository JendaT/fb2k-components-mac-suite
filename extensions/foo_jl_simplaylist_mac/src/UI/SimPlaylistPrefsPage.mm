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

#include "Bridge.h"
#include "simplaylist/ColumnsPage.h"
#include "simplaylist/ConfigDefaults.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "simplaylist/KindStyle.h"
#include "simplaylist/PrefsPages.h"
#include "simplaylist/PrefsRules.h"
#include "simplaylist/PrefsText.h"
#include "../Core/CoreNames.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <span>

using namespace simplaylist::prefs_cards;
using Kind = jl::SettingRow::Kind;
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

constexpr CGFloat kNilHintAdvance = 8;       // what addCheckbox adds after a checkbox with no hint
constexpr CGFloat kButtonGap = 8;            // between a pop-up or a label and the button right of it
constexpr CGFloat kSliderHeight = 21;
constexpr int kPatternLineLines = 2;         // a pattern's line at least: its preview or typo warning
constexpr CGFloat kHintLineHeight = 14;      // a line of an 11 pt hint, as addHint: reserves them
constexpr CGFloat kValueLabelReserve = 64;   // a heading's width left to the value label right of it
constexpr CGFloat kBadgeGap = 1;            // between Try JL Shell's title and its badge: with the labels' insets, a space
constexpr CGFloat kGateHintGap = 2;         // between the gate and its hint
constexpr CGFloat kShellPreviewWidth = 176;  // the drawing of JL Shell's default layout (P16), 1280 x 800 scaled
constexpr CGFloat kShellPreviewHeight = 110;
constexpr CGFloat kShellPreviewGap = 16;     // between the intro and the drawing
constexpr CGFloat kShellLineGap = 4;        // between the switch row's lines
constexpr CGFloat kShellButtonsGap = 8;     // between its lines and its buttons
constexpr CGFloat kShellButtonStep = 4;     // between two of its buttons' frames, as the gate places its own
constexpr CGFloat kNoteIconSide = 14;       // the info symbol's frame, a line of the note high
constexpr CGFloat kNoteTextInset = 17;      // the note's text right of the row's x: the symbol and 3 pt

// The wide card, two columns wide at every count (Try JL Shell, P10-D4; Custom Columns' card), and what it holds.
constexpr CGFloat kWideCardWidth = pageWidth(2) - 2 * kMargin;  // 620
constexpr CGFloat kWideInnerWidth = kWideCardWidth - 2 * kCardPad;  // 592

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

// What the core has no words for: the action a row's control sends, and the properties of SimPlaylistPrefsControls that
// hold the control, its heading, and the label under or beside it.
struct ControlSpec {
    const char *id;
    SEL action;
    NSString *control, *heading, *label, *noteRow;
};

const ControlSpec *controlSpec(const std::string &id) {
    namespace row = jl::simplaylist::prefs_row;
    static const ControlSpec specs[] = {
        {row::kPreset, @selector(presetChanged:), @"presetPopup"},
        {row::kHeaderPattern, nullptr, @"headerPatternField", nil, @"headerPatternLine", @"headerPatternNoteRow"},
        {row::kGroupPatternOn, @selector(groupPatternEnabledChanged:), @"groupPatternCheckbox"},
        {row::kGroupPattern, nullptr, @"groupPatternField", nil, @"groupPatternLine", @"groupPatternNoteRow"},
        {row::kSubgroupPattern, nullptr, @"subgroupPatternField", nil, @"subgroupPatternLine", @"subgroupPatternNoteRow"},
        {"show_first_subgroup_header", @selector(showFirstSubgroupChanged:), @"showFirstSubgroupCheckbox"},
        {"hide_single_subgroup", @selector(hideSingleSubgroupChanged:), @"hideSingleSubgroupCheckbox"},
        {"display_style", @selector(displayStyleChanged:), @"displayStylePopup"},
        {"linked_display_style", @selector(linkedDisplayStyleChanged:), @"linkedStylePopup"},
        {"search_display_style", @selector(searchDisplayStyleChanged:), @"searchStylePopup"},
        {"radio_display_style", @selector(radioDisplayStyleChanged:), @"radioStylePopup"},
        {"rows_group_headers", @selector(rowsGroupHeadersChanged:), @"rowsGroupHeadersPopup", @"rowsGroupHeadersHeading"},
        {"grid_tile_size", @selector(gridTileSizeChanged:), @"gridTileSizePopup", @"gridTileSizeHeading"},
        {"header_display_style", @selector(headerStyleChanged:), @"headerStylePopup", @"headerDisplayHeading"},
        {"group_header_spacing", @selector(groupHeaderSpacingChanged:), @"groupHeaderSpacingPopup", @"groupHeaderSpacingHeading"},
        {"inline_album_spacing", @selector(inlineAlbumSpacingChanged:), @"inlineAlbumSpacingPopup", @"albumSpacingHeading"},
        {"show_group_duration", @selector(showGroupDurationChanged:), @"showGroupDurationCheckbox"},
        {"column_header_size", @selector(headerSizeChanged:), @"headerSizePopup"},
        {"header_accent_color", @selector(headerAccentChanged:), @"headerAccentPopup"},
        {"glass_background", @selector(glassBackgroundChanged:), @"glassBackgroundCheckbox"},
        {"album_colors", @selector(albumColorsChanged:), @"albumColorsCheckbox"},
        {row::kWelcomeSheet, @selector(showWelcomeSheet:), @"welcomeSheetButton"},
        {"display_size", @selector(displaySizeChanged:), @"displaySizePopup"},
        {"now_playing_shading", @selector(nowPlayingShadingChanged:), @"nowPlayingShadingCheckbox"},
        {"dim_parentheses", @selector(dimParenthesesChanged:), @"dimParenthesesCheckbox"},
        {"queue_display_style", @selector(queueDisplayStyleChanged:), @"queueDisplayStylePopup"},
        {"album_art_size", @selector(albumArtSizeChanged:), @"albumArtSizeSlider", nil, @"albumArtSizeLabel"},
        {row::kClearArtCache, @selector(clearArtCache:), @"clearArtCacheButton", nil, @"artCacheSizeLabel"},
        {row::kLayoutLinePlaylist, nullptr, @"layoutLinePlaylistPopup"},
        {row::kCopyLayoutLine, @selector(copyLayoutLine:), @"layoutLineCopyButton"},
        {"doubleclick_preserves_queue", @selector(preserveQueueChanged:), @"preserveQueueCheckbox"},
        {"keep_playing_playlist", @selector(keepPlayingPlaylistChanged:), @"keepPlayingPlaylistCheckbox"},
        {"link_click", @selector(linkClickChanged:), @"linkClickPopup"},
        {"sort_library_selection", @selector(sortLibrarySelectionChanged:), @"sortLibrarySelectionCheckbox"},
        {row::kLibrarySortPattern, nullptr, @"librarySortPatternField", nil, @"librarySortNote", @"librarySortNoteRow"},
        {"finder_open_behavior", @selector(finderOpenBehaviorChanged:), @"finderOpenBehaviorPopup"},
        {"drag_to_finder_move", @selector(dragToFinderMoveChanged:), @"dragToFinderMoveCheckbox"},
        {"debug_rendering", @selector(debugRenderingChanged:), @"debugRenderingCheckbox"},
        {row::kBrowsing, @selector(browsingChanged:), @"browsingCheckbox"},
        {"search_engine", @selector(searchEngineChanged:), @"searchEnginePopup"},
        {"search_mode", @selector(searchModeChanged:), @"searchModePopup"},
        {"search_split_local", @selector(searchSplitLocalChanged:), @"searchSplitLocalCheckbox"},
        {row::kCopySearchLine, @selector(copySearchPanelLine:), @"searchLineCopyButton"},
        {row::kCopyBrowserLine, @selector(copyBrowserPanelLine:), @"browserLineCopyButton"},
        {row::kCopyNowPlayingLine, @selector(copyNowPlayingPanelLine:), @"nowPlayingLineCopyButton"},
        {row::kCopyFileInfoLine, @selector(copyFileInfoPanelLine:), @"fileInfoLineCopyButton"},
    };
    for (const ControlSpec &spec : specs) {
        if (id == spec.id) return &spec;
    }
    return nullptr;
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
@property (nonatomic, readwrite, nullable) NSView *suiteButton;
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
// The cards and rows it was built from.
- (void)setLayout:(jl::simplaylist::PrefsPage)layout;
@end

@implementation SimPlaylistPrefsControls {
    NSMutableArray<NSView *> *_shellViews;  // Try JL Shell's views on the page, its box included
    NSInteger _columns;                     // 0 until -showColumns: first places the cards
    jl::simplaylist::PrefsPage _layout;
    jl::simplaylist::PlacedCards _placed;
}

- (void)setLayout:(jl::simplaylist::PrefsPage)layout {
    _layout = std::move(layout);
}

- (NSInteger)columns {
    return _columns;
}

- (NSArray<NSNumber *> *)columnBottoms {
    NSMutableArray<NSNumber *> *bottoms = [NSMutableArray array];
    for (const double bottom : _placed.bottoms) [bottoms addObject:@(bottom)];
    return bottoms;
}

// The lowest column's bottom; with no column placed yet, where a first card's gap would start.
- (CGFloat)lowestColumnBottom {
    return _placed.bottoms.empty() ? kCardsTop - kCardGap : _placed.lowest;
}

- (void)showColumns:(NSInteger)columns {
    std::vector<double> heights;
    for (NSUInteger i = 0; i < _cardViews.count; i++) heights.push_back(NSHeight(_cards[i].frame));
    _placed = jl::simplaylist::placeCards(_layout, heights, (int)std::clamp<NSInteger>(columns, kMinColumns, kMaxColumns));
    for (NSUInteger i = 0; i < _placed.at.size(); i++) {
        const NSPoint now = _cards[i].frame.origin;
        moveViews(_cardViews[i], _placed.at[i].x - now.x, _placed.at[i].y - now.y);
    }
    _columns = (NSInteger)_placed.bottoms.size();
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
    if (_cardViews.count == 0) return NO;
    const int columns = columnsForWidth(usable, (int)_columns, _layout.mostColumns);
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
    const jl::simplaylist::StyleRowsEnabled on = jl::simplaylist::styleRowsEnabled(styles, _headerStylePopup.indexOfSelectedItem);
    enableWithHeading(_rowsGroupHeadersPopup, _rowsGroupHeadersHeading, on.rowsGroupHeaders);
    enableWithHeading(_gridTileSizePopup, _gridTileSizeHeading, on.gridTileSize);
    enableWithHeading(_headerStylePopup, _headerDisplayHeading, on.headerDisplay);
    enableWithHeading(_groupHeaderSpacingPopup, _groupHeaderSpacingHeading, on.headerSpacing);
    enableWithHeading(_inlineAlbumSpacingPopup, _albumSpacingHeading, on.albumSpacing);
}

- (void)showSettingsFrom:(jl::SettingsStore &)store {
    for (const jl::simplaylist::PrefsCard &card : _layout.cards) {
        for (const jl::simplaylist::PrefsRow &row : card.rows) {
            if (!row.row.key.empty() && !row.pattern) [self showSetting:row from:store];
        }
    }
}

- (void)showSetting:(NSString *)identifier ofStore:(jl::SettingsStore &)store {
    if (const auto *const row = jl::simplaylist::findRow(_layout, jl::str(identifier))) [self showSetting:*row from:store];
}

- (void)showSetting:(const jl::simplaylist::PrefsRow &)row from:(jl::SettingsStore &)store {
    NSControl *control = [self valueForKey:controlSpec(row.row.id)->control];
    const double value = jl::settingValue(row.row, store);
    switch (row.row.kind) {
        case Kind::Toggle:
            ((NSButton *)control).state = value != 0 ? NSControlStateValueOn : NSControlStateValueOff;
            break;
        case Kind::Choice:
            for (std::size_t i = 0; i < row.row.choices.size(); i++) {
                if ((double)row.row.choices[i].first == value) [(NSPopUpButton *)control selectItemAtIndex:(NSInteger)i];
            }
            break;
        default:  // the slider stays in its range, its label says what is stored
            control.integerValue = (NSInteger)store.getInt(row.row.key, (int64_t)row.row.fallback);
            _albumArtSizeLabel.stringValue = jl::ns(jl::simplaylist::artSizeText(store.getInt(row.row.key, (int64_t)row.row.fallback)));
            break;
    }
}

- (const jl::simplaylist::PrefsRow *)storeSettingOf:(NSControl *)control into:(jl::SettingsStore &)store {
    const auto *const row = jl::simplaylist::findRow(_layout, jl::str(control.identifier));
    if (!row) return nullptr;
    double value = 0;
    if (row->row.kind == Kind::Toggle) {
        value = ((NSButton *)control).state == NSControlStateValueOn ? 1 : 0;
    } else {
        const NSInteger item = ((NSPopUpButton *)control).indexOfSelectedItem;
        if (item < 0 || item >= (NSInteger)row->row.choices.size()) return nullptr;
        value = (double)row->row.choices[(std::size_t)item].first;
    }
    return jl::simplaylist::changeRow(*row, store, value) ? row : nullptr;
}

- (void)showPatternLine:(const jl::simplaylist::PatternLine &)shown inRow:(SimPlaylistPatternNoteRow *)row {
    row.line.stringValue = jl::ns(shown.line);
    row.line.textColor = shown.warning ? [NSColor systemOrangeColor] : [NSColor secondaryLabelColor];
    [self showNote:jl::ns(shown.note) replaceTitle:jl::ns(shown.replaceTitle) inRow:row];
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
    if (_suiteButton) [header addObject:_suiteButton];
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
@property (nonatomic, readwrite, nullable) NSView *suiteButton;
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
    if (_suiteButton) [header addObject:_suiteButton];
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
    NSView *_suiteButton;    // the title row's, from addTitle:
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

// The page's title at the top left, and at the right end of its row the component info button and the suite popover's,
// which comes with it.
- (NSTextField *)addTitle:(const char *)text info:(NSButton *__strong *)info {
    NSTextField *title = JLCreatePreferencesTitle(ns(text));
    title.frame = NSMakeRect(kMargin, kTitleY, 400, 20);
    [_page addSubview:title];
    *info = JLAddPreferencesInfoButton(_page, title, _target, @selector(showComponentInfo:));
    NSView *last = _page.subviews.lastObject;
    _suiteButton = last == *info ? nil : last;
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

// The line under a pattern field: a typo warning or "Preview: ..."; the controller sets it. A row's help shows instead
// of a preview (the library sort note), and the line holds it until the controller sets it. The line reserves
// kPatternLineLines, or as many lines as a typo warning or that help needs at its width, so each of those shows whole; a
// longer preview or list of typos is cut at the end of its last line.
- (NSTextField *)addPatternLineOf:(const jl::simplaylist::PrefsRow &)row x:(CGFloat)x y:(CGFloat *)y width:(CGFloat)width {
    const CGFloat top = *y;
    NSTextField *line = [_cards addHint:@"" x:x y:y width:width lines:kPatternLineLines];
    CGFloat height = NSHeight(line.frame);
    for (const std::string &text : jl::simplaylist::fixedPatternLines(row)) {
        line.stringValue = jl::ns(text);
        height = std::max(height, std::ceil([line.cell cellSizeForBounds:NSMakeRect(0, 0, width, 10000)].height));
    }
    const int lines = std::max(kPatternLineLines, (int)std::ceil(height / kHintLineHeight - 0.01));
    height = std::max(height, lines * kHintLineHeight);
    line.stringValue = jl::ns(row.row.help);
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

// Each card built at the first column's top, the views it added to the page recorded (its box, labels, hints, controls,
// (?) buttons and hidden notes), so -showColumns: can move them together (P10-D3). Until they are placed they overlap;
// nothing reads them in between.
- (void)buildCardsOf:(jl::simplaylist::PrefsPage)layout {
    _c = [[SimPlaylistPrefsControls alloc] init];
    _c.page = _page;
    NSButton *info = nil;
    _c.titleLabel = [self addTitle:layout.title.c_str() info:&info];
    _c.infoButton = info;
    _c.suiteButton = _suiteButton;
    NSMutableArray<NSArray<NSView *> *> *cardViews = [NSMutableArray array];
    NSMutableArray<SimPlaylistPatternNoteRow *> *noteRows = [NSMutableArray array];
    for (const jl::simplaylist::PrefsCard &card : layout.cards) {
        NSSet<NSView *> *before = [NSSet setWithArray:_page.subviews];
        const NSUInteger rowsBefore = noteRows.count;
        [self buildCard:card noteRows:noteRows];
        for (NSUInteger i = rowsBefore; i < noteRows.count; i++) noteRows[i].cardIndex = (NSInteger)cardViews.count;
        NSMutableArray<NSView *> *added = [NSMutableArray array];
        for (NSView *view in _page.subviews) {
            if (![before containsObject:view]) [added addObject:view];
        }
        [cardViews addObject:[added copy]];
    }
    _c.cardViews = [cardViews copy];
    _c.cards = [_cardBoxes copy];
    _c.helpButtons = [_help copy];
    _c.layoutHelper = _cards;
    [_c setLayout:std::move(layout)];
    [_c showColumns:kMinColumns];
}

- (SimPlaylistPrefsControls *)buildMain {
    [self buildCardsOf:jl::simplaylist::mainPrefsPage()];
    // Try JL Shell under every column (P9-10, P10-D4): no gate and no row until the controller lays it out with its
    // mode; it sets the page's height and frame.
    [_c layoutShellCard:simplaylist::ShellCardRow{}
                   help:ns(simplaylist::shellTrialHelpText("", true).c_str())
                   gate:nil
               elements:simplaylist::ShellElements{}];
    [_c showSpacingForHeaderStyle:simplaylist_config::kDefaultHeaderDisplayStyle];
    return _c;
}

- (SimPlaylistPrefsControls *)buildBehavior {
    [self buildCardsOf:jl::simplaylist::behaviorPrefsPage()];
    return _c;
}

// A control with what goes by its row: its identifier, tool tip, (?) and the properties that hold it.
- (void)keep:(NSControl *)control
       ofRow:(const jl::simplaylist::PrefsRow &)row
     heading:(NSTextField *)heading
       label:(NSTextField *)label {
    const ControlSpec *const spec = controlSpec(row.row.id);
    control.identifier = jl::ns(row.row.id);
    if (!row.toolTip.empty()) control.toolTip = jl::ns(row.toolTip);
    [_c setValue:control forKey:spec->control];
    if (spec->heading) [_c setValue:heading forKey:spec->heading];
    if (spec->label) [_c setValue:label forKey:spec->label];
}

// One card at the first column's top, its rows under each other.
- (void)buildCard:(const jl::simplaylist::PrefsCard &)card noteRows:(NSMutableArray<SimPlaylistPatternNoteRow *> *)noteRows {
    const CGFloat x = kMargin + kCardPad, w = kInnerWidth, top = kCardsTop;
    CGFloat y = top + kCardPad;
    NSTextField *title = [self addCardTitle:card.title.c_str() x:x y:&y];
    if (!card.helpTopic.empty()) [self addHelpAfter:title text:card.helpMarkup.c_str() topic:card.helpTopic.c_str()];

    CGFloat gap = 0;                                       // what the last row left under it for a next one
    NSMutableArray<NSButton *> *buttons = [NSMutableArray array];  // one under another
    for (std::size_t i = 0; i < card.rows.size(); i++) {
        const jl::simplaylist::PrefsRow &row = card.rows[i];
        const ControlSpec *const spec = controlSpec(row.row.id);
        const char *const label = row.row.label.c_str(), *const hint = row.row.help.empty() ? nullptr : row.row.help.c_str();
        const auto addLabel = [&](CGFloat width) -> NSTextField * {
            if (row.row.label.empty()) return nil;
            NSTextField *heading = [self addHeading:label x:x y:&y width:width];
            if (!row.helpTopic.empty()) [self addHelpAfter:heading text:row.helpMarkup.c_str() topic:row.helpTopic.c_str()];
            return heading;
        };
        const auto addHint = [&] {
            if (hint) [_cards addHint:ns(hint) x:x y:&y width:w lines:row.hintLines];
        };
        if (row.row.kind != Kind::Button) [buttons removeAllObjects];
        gap = kRowGap;
        switch (row.row.kind) {
            case Kind::Heading:
                [self addSubsection:label x:x y:&y];
                gap = 0;
                break;
            case Kind::Note:
                addLabel(w);
                addHint();
                y += gap;
                break;
            case Kind::Toggle: {
                NSButton *box = [self addCheckbox:label hint:hint x:x y:&y action:spec->action identifier:nil];
                if (row.warns) _lastHint.textColor = [NSColor systemOrangeColor];
                if (!row.helpTopic.empty()) [self addHelpAfter:box text:row.helpMarkup.c_str() topic:row.helpTopic.c_str()];
                [self keep:box ofRow:row heading:nil label:nil];
                if (!hint) gap = kNilHintAdvance;
                break;
            }
            case Kind::Choice: {
                NSTextField *heading = addLabel(w);
                NSMutableArray<NSString *> *items = [NSMutableArray array];
                for (const auto &[value, item] : row.row.choices) [items addObject:jl::ns(item)];
                if (i + 1 < card.rows.size() && card.rows[i + 1].row.sameLine) {
                    // With a button right of it, centred on it.
                    const jl::simplaylist::PrefsRow &beside = card.rows[++i];
                    const CGFloat line = y;
                    NSButton *button = [_cards addRightButton:jl::ns(beside.row.label)
                                                       action:controlSpec(beside.row.id)->action
                                                            x:x
                                                            y:line
                                                        width:w];
                    const NSSize size = button.frame.size;
                    NSPopUpButton *popup = [_cards addPopup:items action:spec->action x:x y:&y width:w - size.width - kButtonGap - 2];
                    const CGFloat height = popup.frame.size.height;
                    button.frameOrigin = NSMakePoint(button.frame.origin.x, line + (height - size.height) / 2);
                    y = line + std::max(height, size.height);
                    [self keep:popup ofRow:row heading:heading label:nil];
                    [self keep:button ofRow:beside heading:nil label:nil];
                } else {
                    [self keep:[_cards addPopup:items action:spec->action x:x y:&y width:w] ofRow:row heading:heading label:nil];
                }
                addHint();
                y += gap;
                break;
            }
            case Kind::Text: {
                const CGFloat indent = row.under ? kHintIndent : 0;
                if (row.under) y -= kFieldUnderCheckbox;
                NSTextField *heading = addLabel(w);
                NSTextField *field = [_cards addTextField:@""
                                              placeholder:jl::ns(row.row.prompt)
                                                        x:x + indent
                                                        y:&y
                                                    width:w - indent];
                NSTextField *line = [self addPatternLineOf:row x:x + indent y:&y width:w - indent];
                [self keep:field ofRow:row heading:heading label:line];
                SimPlaylistPatternNoteRow *note = [self addNoteRowUnderLine:line];
                [_c setValue:note forKey:spec->noteRow];
                [noteRows addObject:note];
                y += gap;
                break;
            }
            case Kind::Slider: {
                const CGFloat headingY = y;
                NSTextField *heading = addLabel(w - kValueLabelReserve);
                NSTextField *value = [_cards addValueLabel:@"" x:x y:headingY width:w];
                NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(x, y, w, kSliderHeight)];
                slider.minValue = row.row.low;
                slider.maxValue = row.row.high;
                slider.target = _target;
                slider.action = spec->action;
                [_page addSubview:slider];
                [self keep:slider ofRow:row heading:heading label:value];
                y += kSliderHeight + 4 + gap;
                break;
            }
            case Kind::Button: {
                NSButton *button = [_cards addRightButton:ns(label) action:spec->action x:x y:y width:w];
                const NSSize size = button.frame.size;
                NSTextField *status = nil;
                if (row.status) {
                    status = [_cards addSmallLabel:@""
                                             frame:NSMakeRect(x, y + (size.height - 15) / 2, w - size.width - kButtonGap, 15)];
                }
                [self keep:button ofRow:row heading:nil label:status];
                y += size.height + 4;
                gap = 4;
                if (hint) {
                    addHint();
                    y += gap = kRowGap;
                }
                // Those under each other are as wide as the widest, so they read as a set, still at the inner right edge.
                [buttons addObject:button];
                CGFloat widest = 0;
                for (NSButton *each in buttons) widest = std::max(widest, NSWidth(each.frame));
                for (NSButton *each in buttons) {
                    const NSRect frame = each.frame;
                    each.frame = NSMakeRect(NSMaxX(frame) - widest, NSMinY(frame), widest, NSHeight(frame));
                }
                break;
            }
            default: break;  // these pages have no others
        }
    }
    [self closeCardAtX:kMargin top:top bottom:y - gap width:kColumnWidth];
}

// A table as these pages have them: 20 pt rows, no gaps, one selection. Its columns go in before -addTable:inFrame: puts
// it on the page, in a bordered scroll view.
static NSTableView *newTable(CGFloat width, CGFloat height, NSString *identifier) {
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    table.rowHeight = columns_page::kRowHeight;
    table.intercellSpacing = NSMakeSize(0, 0);
    table.usesAlternatingRowBackgroundColors = NO;
    table.allowsColumnReordering = NO;
    table.allowsMultipleSelection = NO;
    table.identifier = identifier;
    return table;
}

static NSTableColumn *addTableColumn(NSTableView *table, const columns_page::TableColumn &each) {
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@(each.id)];
    column.title = @(each.title);
    column.width = each.width;
    column.minWidth = each.minWidth;
    if (each.fixed) column.maxWidth = each.width;
    [table addTableColumn:column];
    return column;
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
                                            tableHeight:columns_page::kCustomTableHeight];
    return [self finishColumnsPage:c bottom:bottom];
}

// The Columns page (K3): that card, and the two sets' lists side by side under it.
- (SimPlaylistCustomColumnsControls *)buildColumns {
    SimPlaylistCustomColumnsControls *c = [[SimPlaylistCustomColumnsControls alloc] init];
    const CGFloat top = [self addCustomColumnsCardTo:c
                                           pageTitle:prefs_text::kColumnsPageTitle
                                                hint:prefs_text::kColumnsPageCustomHint
                                         tableHeight:columns_page::kCustomTableHeightOverLists] + kCardGap;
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
    c.hintLabel = [_cards addHint:ns(hint) x:x y:&y width:kInnerWidth lines:columns_page::kListHintLines];
    y += columns_page::kHintGap;

    NSTableView *table = newTable(kInnerWidth, columns_page::kListTableHeight, identifier);
    // The name takes what the others, of a fixed width, leave.
    table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    for (const columns_page::TableColumn &each :
         widths ? std::span<const columns_page::TableColumn>(columns_page::kRowsTable) : columns_page::kListTable) {
        NSTableColumn *column = addTableColumn(table, each);
        column.resizingMask = each.fixed ? NSTableColumnNoResizing : NSTableColumnAutoresizingMask;
        if ([column.identifier isEqualToString:@(columns_page::kWidth)]) column.headerToolTip = ns(prefs_text::kRowsWidthTooltip);
    }
    [self addTable:table inFrame:NSMakeRect(x, y, kInnerWidth, columns_page::kListTableHeight)];
    [table sizeToFit];
    c.tableView = table;
    *bottom = [self closeCardAtX:cardX top:top bottom:y + columns_page::kListTableHeight width:kColumnWidth];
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
    c.suiteButton = _suiteButton;

    const CGFloat cardX = kMargin;
    const CGFloat cardWidth = pageWidth(2) - 2 * kMargin;
    const CGFloat x = cardX + kCardPad, w = cardWidth - 2 * kCardPad;  // 592
    const CGFloat top = kCardsTop;
    CGFloat y = top + kCardPad;
    [self addCardTitle:prefs_text::kCustomColumnsCard x:x y:&y];
    c.hintLabel = [_cards addHint:ns(hint) x:x y:&y width:w lines:columns_page::kCustomHintLines];
    y += columns_page::kHintGap;

    // The table as the page had it before P9-4: its columns, widths, row height and grid.
    NSTableView *table = newTable(w, tableHeight, SimPlaylistPrefsCustomColumnsTableId);
    table.gridStyleMask = NSTableViewSolidVerticalGridLineMask;
    table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;

    for (const columns_page::TableColumn &each : columns_page::kCustomTable) addTableColumn(table, each);

    c.tableScrollView = [self addTable:table inFrame:NSMakeRect(x, y, w, tableHeight)];
    c.tableView = table;
    y += tableHeight + columns_page::kAddRemoveGap;

    // +/- under the table's bottom-left corner
    NSSegmentedControl *addRemove = [[NSSegmentedControl alloc]
        initWithFrame:NSMakeRect(x, y, columns_page::kAddRemoveWidth, columns_page::kAddRemoveHeight)];
    addRemove.segmentCount = 2;
    [addRemove setLabel:@"+" forSegment:0];
    [addRemove setLabel:@"-" forSegment:1];
    [addRemove setWidth:columns_page::kAddRemoveWidth / 2 forSegment:0];
    [addRemove setWidth:columns_page::kAddRemoveWidth / 2 forSegment:1];
    addRemove.segmentStyle = NSSegmentStyleSmallSquare;
    addRemove.target = _target;
    addRemove.action = @selector(addRemoveClicked:);
    [addRemove setEnabled:YES forSegment:0];
    [addRemove setEnabled:NO forSegment:1];
    addRemove.identifier = SimPlaylistPrefsCustomColumnsAddRemoveId;
    [_page addSubview:addRemove];
    c.addRemoveControl = addRemove;
    y += columns_page::kAddRemoveHeight;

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
