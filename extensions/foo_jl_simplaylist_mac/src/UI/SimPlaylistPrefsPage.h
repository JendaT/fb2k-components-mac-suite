//
//  SimPlaylistPrefsPage.h
//  foo_simplaylist_mac
//
//  The Preferences pages laid out in cards (p9-design P9-4, P9-D6, P9-D7): columns of 302 pt cards on a flipped page, as
//  Waveform Seekbar's preferences lay theirs out, with UI/SimPlaylistPrefsCards' helpers. SimPlaylist's page shows two,
//  three or four columns as the pane's width allows (P10-2, D339), 660, 978 or 1296 pt wide; the pages under it, Behavior,
//  Columns and Custom Columns, stay 660. SimPlaylist's page holds what the list looks like, Behavior what it does (S47).
//  Each setting is a heading above its control. The words are core/simplaylist/PrefsText.h's.
//
//  +buildInto:target: lays out SimPlaylist's page and returns its controls; the SDK controller
//  (UI/SimPlaylistPreferences.mm) keeps loading, saving and the handlers. Every control of core/simplaylist/PrefsControls.h carries
//  its row's id as its identifier, so the unit tests and the probe's prefs trial find it by that id; the pattern fields,
//  the buttons and the Layout Lines pop-up carry ids of their own (SimPlaylistPrefs...Id below). +buildBehaviorInto:target:
//  lays out the Behavior page with the same controls class, holding only that page's controls; its SDK controller is
//  UI/SimPlaylistBehaviorPreferences.mm. +buildCustomColumnsInto:target: lays out the Custom Columns page in the same
//  frame: one full-width card around the table. +buildColumnsInto:target: lays out the Columns page (K3): that card with a lower
//  table, and under it List Columns and Rows Columns side by side.
//
//  Grouping holds, under the header pattern, "Use different pattern for the group" (P9-6, after PR #26 by Scannou): its
//  box with a (?), its field indented under it with a preview or typo line, and a warning, always shown, that the right fix
//  is correct Album Artist tags.
//
//  Under each pattern field: its line, the preview or a typo warning (the library sort field's own note in place of a
//  preview), and under the line a note row (P11-2, D356): an info symbol and a field's note (core/simplaylist/PatternWarnings.h's
//  kPatternNotes, a trade-off), or under a typo warning a small button that replaces the typo, or nothing.
//  -showNote:replaceTitle:inRow: sets it. A row that shows nothing takes no height; one that shows a note or the button
//  takes what it needs, and the views of its card under it, its card's box, the cards under that in its column and Try
//  JL Shell move by the difference (moved, never rebuilt, as a change of column count moves them), so a field being
//  edited keeps its editor. A whole note runs to six lines, which every pattern field would otherwise keep empty.
//
//  Reading order. SimPlaylist's five column cards are built in this order, and within a column they stack in it, kCardGap
//  apart: Grouping, Display Style (the style, the linked playlists' and the search view's (A2b), Rows' and Grid's options,
//  then Group headers, Column header and Panel), Track Lines, Album Art, Layout Lines. Which column holds which is fixed
//  (P10-D2; the cards and rows of both pages are core/simplaylist/PrefsPages.h's), so a reworded hint never reshuffles them, and Grouping stays top left, so its three fields never move:
//    2 columns: Grouping, Track Lines, Album Art, Layout Lines | Display Style
//    3 columns: Grouping, Album Art, Layout Lines | Display Style | Track Lines
//    4 columns: Grouping, Album Art | Display Style | Track Lines | Layout Lines
//  Try JL Shell (P9-10) is the last card at every count: 620 wide at the left, kCardGap under the lowest column (P10-D4).
//  The page is as tall as its bottom plus kMargin.
//  Display Style took in what was the Headers and Groups card (P10-1, D339), whose group header settings only List reads.
//  The page dims settings the selected style doesn't use. Changing styles keeps
//  the controls in place and preserves pending edits and saves.
//  (P9-D6).
//
//  The Behavior page has two cards side by side, at every pane width: Behavior (Playback, Clicks, Library, Finder,
//  Troubleshooting) | Browsing and Search (S20, U2-2: the Browsing checkbox, the search engine, the search mode and
//  Local's split, the panel lines). No Try JL Shell: it ends under the taller card.
//
//  The column count (P10-D1, columnsForWidth in core/simplaylist/PrefsLayout.h): from the scroll view's frame width
//  less a legacy vertical scroller's (read from AppKit: 17 pt on macOS 27), whatever scroller style shows, so the page's
//  height never changes it. A column more once that width is 16 pt past where it fits, one fewer once the page no longer
//  fits: three from 994 and four from 1312, back to three under 1296 and two under 978, so with a 17 pt scroller from a
//  1011 pt pane, 1329, 1313 and 995. Narrower than two columns, the page stays 660 wide and the pane scrolls sideways.
//  A change of count only moves views (P9-D6, P10-D3): each card's views, recorded as it was
//  built, and Try JL Shell's are moved by the same amount, never rebuilt, taken off the page, resized or re-wrapped, so a
//  field being edited keeps its editor (it sits inside the field), an open (?) popover follows its button, and the gate
//  stays on the page. The scroll view +scrollViewForPage: makes fits the page whenever its frame is set (the host sets it
//  before adding it to the pane, and window resizes set it), and once more as +buildInto:target: ends (P10-D5).
//
//  Try JL Shell: its title with the "· Experimental" badge and a (?), the intro, and at the card's top right, level with
//  the title, a drawing of JL Shell's default layout 176 x 110 (P16, UI/SimPlaylistShellPreview.h; a click enlarges it in
//  a popover), the panels of the elements given that aren't installed dashed; the intro narrows beside it. Then, under
//  whichever of the two ends lower, what -layoutShellCard:help:gate:elements: is given: the install gate (jl_dependency's
//  JLDependencyGate, which the SDK controller makes) with its hint under it, and the switch row of
//  Core/ShellTrialCard.h, its lines and then its buttons. It is the page's last card, so laying it
//  out again for another mode moves nothing else: only its own views and the page's height change, and no field editor
//  is in it. A gate that stays is moved, never taken off the page; once the gate is in a window the page asks it to
//  refresh (SimPlaylistPrefsSizedView's refreshInWindow), so a busy-elsewhere gate starts its poll (P9-L). It is two
//  columns wide at every count, so the gate keeps the width it was made for. Laying it out again closes the drawing's
//  popover first (R5): the drawing goes with the card's other views.
//
//  -layoutReport is what the tests and the probe check: no two shown controls overlap, nor two cards; every view of a
//  card, hidden or shown, lies inside its own card, and any other view of the page but the title row counts as outside
//  (P10-D6); everything shown lies inside the page at its width; no label, checkbox or button cuts its text (a checkbox
//  title too long for the card wraps onto a second line), a label limited to its lines included; every (?) button has a
//  text. A pattern's line reserves the lines its longest typo warning or fixed text needs (P9-Q), so the library sort
//  note shows whole; only a preview, the focused track's text, may be longer than its line, and is counted apart. A
//  note row is as tall as what it shows. It lays the page out first, so the info button is measured where it will be
//  drawn.
//
//  No SDK (Scripts/check_sdk_free.sh): AppKit and pure Core headers only. Tested offscreen by
//  Tests/SimPlaylistPrefsPageTests.mm: with no window, and for the gate's refresh and the column count's changes in a
//  borderless window never ordered in.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/DisplayStyleOptions.h"
#include "simplaylist/PrefsPages.h"
#include "../Core/CoreNames.h"
#include "../Core/ShellTrialCard.h"

@class SimPlaylistShellPreviewButton;

NS_ASSUME_NONNULL_BEGIN

// Identifiers of the controls that aren't rows of core/simplaylist/PrefsControls.h (whose ids are their keys).
extern NSString *const SimPlaylistPrefsPresetId;                 // the preset pop-up
extern NSString *const SimPlaylistPrefsHeaderPatternId;          // the group header pattern field
extern NSString *const SimPlaylistPrefsGroupPatternCheckboxId;   // "Use different pattern for the group"
extern NSString *const SimPlaylistPrefsGroupPatternId;           // its field, the group pattern
extern NSString *const SimPlaylistPrefsSubgroupPatternId;        // the subgroup pattern field
extern NSString *const SimPlaylistPrefsLibrarySortPatternId;     // the library selection's sort pattern field
extern NSString *const SimPlaylistPrefsClearArtCacheId;          // [Clear]
extern NSString *const SimPlaylistPrefsWelcomeSheetId;           // [Welcome Sheet…]
extern NSString *const SimPlaylistPrefsLayoutLinePlaylistId;     // Layout Lines' playlist pop-up
extern NSString *const SimPlaylistPrefsCopyLineId;               // [Copy Line]
extern NSString *const SimPlaylistPrefsBrowsingId;               // Browsing and Search's checkbox (jl.browsing.enabled)
extern NSString *const SimPlaylistPrefsCopySearchLineId;         // [Copy Search Panel Line]
extern NSString *const SimPlaylistPrefsCopyBrowserLineId;        // [Copy Browser Panel Line]
extern NSString *const SimPlaylistPrefsCopyNowPlayingLineId;     // [Copy Now Playing Panel Line]
extern NSString *const SimPlaylistPrefsCopyFileInfoLineId;       // [Copy File Info Panel Line]
extern NSString *const SimPlaylistPrefsCustomColumnsTableId;     // the Custom Columns table
extern NSString *const SimPlaylistPrefsCustomColumnsAddRemoveId;  // its +/- control
extern NSString *const SimPlaylistPrefsListColumnsTableId;       // the Columns page's table of List's columns
extern NSString *const SimPlaylistPrefsRowsColumnsTableId;       // and of Rows'
extern NSString *const SimPlaylistPrefsShellGateId;              // Try JL Shell's install gate, as given
extern NSString *const SimPlaylistPrefsShellSwitchId;            // [Switch to JL Shell…]
extern NSString *const SimPlaylistPrefsShellBackId;              // [Back to My Layout…]
extern NSString *const SimPlaylistPrefsShellShowSavedId;         // [Show Saved Layout in Finder]
extern NSString *const SimPlaylistPrefsShellShowFolderId;        // [Show in Finder]
extern NSString *const SimPlaylistPrefsShellRestartId;           // [Restart foobar2000]
extern NSString *const SimPlaylistPrefsShellPreviewId;           // the drawing of JL Shell's default layout (P16)

// A view that knows its height at the width it was given, such as jl_dependency's JLDependencyGate: the card sizes the gate
// to it. refreshInWindow, when the gate answers it, is asked once the gate is on a page in a window: when a page made by
// +newPage moves into one, and when the gate is laid onto a page already in one (P9-L). JLDependencyGate starts its 2 s
// poll of another component's install only from an update with a window, and the refresh asked as the page opens runs
// before the page has one, so without this the card kept "being installed from ..." after that install ended. The
// controller's gate (a SimPlaylist subclass of JLDependencyGate, as shared/ stays as it is) answers it with its manager's
// refresh, which only reads.
@protocol SimPlaylistPrefsSizedView <NSObject>
- (CGFloat)preferredHeight;
@optional
- (void)refreshInWindow;
@end

// The actions SimPlaylist's page sends its target: SimPlaylistPreferencesController's handlers. What the Behavior page
// sends is SimPlaylistBehaviorPageActions.
@protocol SimPlaylistPrefsPageActions <NSObject>
- (void)showComponentInfo:(NSButton *)sender;
- (void)presetChanged:(id)sender;
- (void)groupPatternEnabledChanged:(id)sender;
- (void)showFirstSubgroupChanged:(id)sender;
- (void)hideSingleSubgroupChanged:(id)sender;
- (void)headerStyleChanged:(id)sender;
- (void)groupHeaderSpacingChanged:(id)sender;
- (void)inlineAlbumSpacingChanged:(id)sender;
- (void)showGroupDurationChanged:(id)sender;
- (void)headerSizeChanged:(id)sender;
- (void)headerAccentChanged:(id)sender;
- (void)albumArtSizeChanged:(id)sender;
- (void)clearArtCache:(id)sender;
- (void)displayStyleChanged:(id)sender;
- (void)linkedDisplayStyleChanged:(id)sender;
- (void)searchDisplayStyleChanged:(id)sender;
- (void)radioDisplayStyleChanged:(id)sender;
- (void)rowsGroupHeadersChanged:(id)sender;
- (void)gridTileSizeChanged:(id)sender;
- (void)glassBackgroundChanged:(id)sender;
- (void)albumColorsChanged:(id)sender;
- (void)showWelcomeSheet:(id)sender;
- (void)displaySizeChanged:(id)sender;
- (void)nowPlayingShadingChanged:(id)sender;
- (void)dimParenthesesChanged:(id)sender;
- (void)queueDisplayStyleChanged:(id)sender;
- (void)copyLayoutLine:(id)sender;
// Try JL Shell's buttons
- (void)switchToShell:(id)sender;
- (void)backToMyLayout:(id)sender;
- (void)showSavedLayout:(id)sender;
- (void)showShellFolder:(id)sender;
- (void)restartForShell:(id)sender;
// A note row's button under a typo warning (P11-2): the sender is the row's replaceButton.
- (void)replacePatternTypo:(id)sender;
@end

// The actions the Behavior page sends its target: SimPlaylistBehaviorPreferencesController's handlers.
@protocol SimPlaylistBehaviorPageActions <NSObject>
- (void)showComponentInfo:(NSButton *)sender;
- (void)preserveQueueChanged:(id)sender;
- (void)keepPlayingPlaylistChanged:(id)sender;
- (void)linkClickChanged:(id)sender;
- (void)sortLibrarySelectionChanged:(id)sender;
- (void)finderOpenBehaviorChanged:(id)sender;
- (void)dragToFinderMoveChanged:(id)sender;
- (void)debugRenderingChanged:(id)sender;
// Browsing and Search (U2-2)
- (void)browsingChanged:(id)sender;
- (void)searchEngineChanged:(id)sender;
- (void)searchModeChanged:(id)sender;
- (void)searchSplitLocalChanged:(id)sender;
- (void)copySearchPanelLine:(id)sender;
- (void)copyBrowserPanelLine:(id)sender;
- (void)copyNowPlayingPanelLine:(id)sender;
- (void)copyFileInfoPanelLine:(id)sender;
// The library sort pattern's note row's button, as above.
- (void)replacePatternTypo:(id)sender;
@end

// The actions the Custom Columns and Columns pages send their target: SimPlaylistColumnsPage's.
@protocol SimPlaylistCustomColumnsPageActions <NSObject>
- (void)showComponentInfo:(NSButton *)sender;
- (void)addRemoveClicked:(NSSegmentedControl *)sender;
@end

// What -layoutReport found. overlaps: pairs of shown controls whose frames intersect, and pairs of cards; outside: shown
// views past the page's edges, and on SimPlaylist's page views of a card outside their own card, hidden ones included,
// and views of no card (the title row aside), or on Custom Columns controls in no card; cut: shown labels, checkboxes and
// buttons that show less than their whole text: a line too narrow, wrapped lines too low, or more lines than a label
// limited to some (maximumNumberOfLines, a pattern's line) may show (P9-Q: before it, a limited label wasn't asked);
// previewsCut: a pattern's line showing a preview longer than its lines, cut at the end on purpose and not in cut.
// columns: the columns SimPlaylist's page shows (2 for Custom Columns); width: the page's own.
typedef struct {
    NSUInteger cards;
    NSUInteger columns;
    NSUInteger help;       // (?) buttons
    NSUInteger helpTexts;  // of those, the ones whose popover holds a text
    NSUInteger overlaps;
    NSUInteger outside;
    NSUInteger cut;
    NSUInteger previewsCut;
    CGFloat width;
    CGFloat height;
} SimPlaylistPrefsLayoutReport;

// The row under a pattern field's line (P11-2, D356), at the line's x and width: an info symbol (info.circle) and a
// note beside it, both in the hint colour; or a small button that replaces a known typo; or nothing, hidden and no
// height. SimPlaylistPrefsControls' -showNote:replaceTitle:inRow: sets it.
@interface SimPlaylistPatternNoteRow : NSObject
@property (nonatomic, readonly) NSTextField *line;          // the pattern's line it sits under
@property (nonatomic, readonly) NSImageView *icon;          // info.circle, before the note's first line
@property (nonatomic, readonly) NSTextField *label;         // the note, 11 pt, wrapped, as tall as its text
@property (nonatomic, readonly) NSButton *replaceButton;    // small; its action replacePatternTypo:
@property (nonatomic, readonly) CGFloat height;             // what it takes under the line: 0 while it shows nothing
@property (nonatomic, readonly) BOOL showsNote;
@property (nonatomic, readonly) BOOL showsReplaceButton;
@end

// SimPlaylist's page or the Behavior page, as laid out: every control, the cards and (?) buttons, and the page's height.
// The other page's controls are nil: core/simplaylist/PrefsControls.h's page says which page a row is on.
@interface SimPlaylistPrefsControls : NSObject

@property (nonatomic, readonly) NSView *page;
@property (nonatomic, readonly) CGFloat pageHeight;  // its lowest card's bottom plus kMargin
@property (nonatomic, readonly) NSInteger columns;   // 2 to 4; always 2 on Behavior
@property (nonatomic, readonly) NSArray<NSNumber *> *columnBottoms;  // each column's last card's bottom, left to right
@property (nonatomic, readonly) NSArray<NSBox *> *cards;  // the column cards in build order, then Try JL Shell
// Each column card's views on the page, its box included, in the page's order: what -showColumns: moves together.
@property (nonatomic, readonly) NSArray<NSArray<NSView *> *> *cardViews;
@property (nonatomic, readonly) NSArray<NSButton *> *helpButtons;
@property (nonatomic, readonly) NSTextField *titleLabel;
@property (nonatomic, readonly) NSButton *infoButton;
@property (nonatomic, readonly, nullable) NSView *suiteButton;  // left of it

// Grouping
@property (nonatomic, readonly) NSPopUpButton *presetPopup;
@property (nonatomic, readonly) NSTextField *headerPatternField;
@property (nonatomic, readonly) NSTextField *headerPatternLine;  // its typo warning, or "Preview: ..."
@property (nonatomic, readonly) SimPlaylistPatternNoteRow *headerPatternNoteRow;
@property (nonatomic, readonly) NSButton *groupPatternCheckbox;    // "Use different pattern for the group"
@property (nonatomic, readonly) NSTextField *groupPatternField;
@property (nonatomic, readonly) NSTextField *groupPatternLine;     // its typo warning, or "Preview: ..."
@property (nonatomic, readonly) SimPlaylistPatternNoteRow *groupPatternNoteRow;
@property (nonatomic, readonly) NSTextField *subgroupPatternField;
@property (nonatomic, readonly) NSTextField *subgroupPatternLine;
@property (nonatomic, readonly) SimPlaylistPatternNoteRow *subgroupPatternNoteRow;
@property (nonatomic, readonly) NSButton *showFirstSubgroupCheckbox;
@property (nonatomic, readonly) NSButton *hideSingleSubgroupCheckbox;
// Display Style: the style and its options
@property (nonatomic, readonly) NSPopUpButton *displayStylePopup;
// The kinds' own styles (display-profiles design A.5): Same as Playlists, List, Rows, Grid
@property (nonatomic, readonly) NSPopUpButton *linkedStylePopup;
@property (nonatomic, readonly) NSPopUpButton *searchStylePopup;
@property (nonatomic, readonly) NSPopUpButton *radioStylePopup;
@property (nonatomic, readonly) NSTextField *rowsGroupHeadersHeading;
@property (nonatomic, readonly) NSPopUpButton *rowsGroupHeadersPopup;
@property (nonatomic, readonly) NSTextField *gridTileSizeHeading;
@property (nonatomic, readonly) NSPopUpButton *gridTileSizePopup;
// Display Style: Group headers
@property (nonatomic, readonly) NSTextField *headerDisplayHeading;
@property (nonatomic, readonly) NSPopUpButton *headerStylePopup;
@property (nonatomic, readonly) NSTextField *groupHeaderSpacingHeading;
@property (nonatomic, readonly) NSPopUpButton *groupHeaderSpacingPopup;
@property (nonatomic, readonly) NSTextField *albumSpacingHeading;
@property (nonatomic, readonly) NSPopUpButton *inlineAlbumSpacingPopup;
@property (nonatomic, readonly) NSButton *showGroupDurationCheckbox;
// Display Style: Column header
@property (nonatomic, readonly) NSPopUpButton *headerSizePopup;
@property (nonatomic, readonly) NSPopUpButton *headerAccentPopup;
// Display Style: Panel
@property (nonatomic, readonly) NSButton *glassBackgroundCheckbox;
@property (nonatomic, readonly) NSButton *albumColorsCheckbox;  // experimental (P13 S1)
@property (nonatomic, readonly) NSButton *welcomeSheetButton;
// Track Lines
@property (nonatomic, readonly) NSPopUpButton *displaySizePopup;
@property (nonatomic, readonly) NSButton *nowPlayingShadingCheckbox;
@property (nonatomic, readonly) NSButton *dimParenthesesCheckbox;
@property (nonatomic, readonly) NSPopUpButton *queueDisplayStylePopup;
// The Behavior page: Behavior
@property (nonatomic, readonly) NSButton *preserveQueueCheckbox;
@property (nonatomic, readonly) NSButton *keepPlayingPlaylistCheckbox;
@property (nonatomic, readonly) NSPopUpButton *linkClickPopup;  // link_click (S47)
@property (nonatomic, readonly) NSButton *sortLibrarySelectionCheckbox;
@property (nonatomic, readonly) NSTextField *librarySortPatternField;
@property (nonatomic, readonly) NSTextField *librarySortNote;  // its note, or its typo warning
@property (nonatomic, readonly) SimPlaylistPatternNoteRow *librarySortNoteRow;  // a sort pattern's note: %year%'s only
@property (nonatomic, readonly) NSPopUpButton *finderOpenBehaviorPopup;
@property (nonatomic, readonly) NSButton *dragToFinderMoveCheckbox;
@property (nonatomic, readonly) NSButton *debugRenderingCheckbox;
// Album Art
@property (nonatomic, readonly) NSSlider *albumArtSizeSlider;
@property (nonatomic, readonly) NSTextField *albumArtSizeLabel;  // "N px", right of the heading
@property (nonatomic, readonly) NSTextField *artCacheSizeLabel;  // "Cover cache: N MB"
@property (nonatomic, readonly) NSButton *clearArtCacheButton;
// Layout Lines
@property (nonatomic, readonly) NSPopUpButton *layoutLinePlaylistPopup;  // no items: the controller fills it
@property (nonatomic, readonly) NSButton *layoutLineCopyButton;
// The Behavior page: Browsing and Search (S20, U2-2)
@property (nonatomic, readonly) NSButton *browsingCheckbox;  // writes jl.browsing.enabled, not one of the rows
@property (nonatomic, readonly) NSPopUpButton *searchEnginePopup;
@property (nonatomic, readonly) NSPopUpButton *searchModePopup;         // search_mode (S43, K2)
@property (nonatomic, readonly) NSButton *searchSplitLocalCheckbox;  // search_split_local (K5)
@property (nonatomic, readonly) NSButton *searchLineCopyButton;
@property (nonatomic, readonly) NSButton *browserLineCopyButton;
@property (nonatomic, readonly) NSButton *nowPlayingLineCopyButton;
@property (nonatomic, readonly) NSButton *fileInfoLineCopyButton;
// Try JL Shell, as laid out last
@property (nonatomic, readonly) NSBox *shellCard;
@property (nonatomic, readonly) NSButton *shellHelpButton;
@property (nonatomic, readonly) SimPlaylistShellPreviewButton *shellPreview;  // the layout's drawing, top right
@property (nonatomic, readonly) NSTextField *shellIntro;                      // left of it
@property (nonatomic, readonly, nullable) NSView *shellGate;            // the gate given, nil for none
@property (nonatomic, readonly, nullable) NSTextField *shellGateHint;   // under the gate, nil with no gate
@property (nonatomic, readonly) NSArray<NSTextField *> *shellRowLines;  // the row's lines, in order
@property (nonatomic, readonly) NSArray<NSButton *> *shellButtons;      // the row's buttons, in order

// Lays Try JL Shell out again under every column, at the same place, with this row, this (?) text, this gate (nil for
// none, otherwise sized at the card's width to its preferredHeight when it answers one) and the drawing marking which of
// the shell's default panels resolve (elements: Playlist Organizer, Biography and Waveform Seekbar are dashed when they
// don't). Its old views go, an open popover of the drawing closed first; the cards, the (?) buttons, the page's height
// and its frame follow. Moves no column card. Writes nothing.
- (void)layoutShellCard:(const simplaylist::ShellCardRow &)row
                   help:(NSString *)helpText
                   gate:(nullable NSView *)gate
               elements:(const simplaylist::ShellElements &)elements;

// Places the column cards in n columns (clamped to 2-4) by the reading order's table, Try JL Shell under them, and sets
// the page's frame to pageWidth(n) by its height. Moves views only (P10-D3): nothing is added, taken off, resized or laid
// out again, and a card already in place isn't touched. The Behavior page places its two in two columns whatever n is.
// Writes nothing.
- (void)showColumns:(NSInteger)columns;

// The columns for a scroll view this much wider than a legacy vertical scroller (columnsForWidth, from the columns shown):
// shown, and YES, when they differ; NO, and nothing moved, otherwise, and always on the Behavior
// page.
- (BOOL)fitToUsableWidth:(CGFloat)usable;

// The row's button for that kind, nil when the row has none.
- (nullable NSButton *)shellButton:(simplaylist::ShellCardButton)button;

// Dim Group header spacing when the selected List header has no adjustable height.
- (void)showSpacingForHeaderStyle:(int64_t)headerDisplayStyle;

// The Display Style card's settings for the styles in use (core/simplaylist/DisplayStyleOptions.h, display-profiles design M1): Rows'
// and Grid's pop-ups enabled only while their own style is one of them, and List's own settings (Header display and
// spacing) only while List is, each heading dimmed with its pop-up. The card's other settings, the kind pop-ups among
// them, are read in every style and stay enabled. Moves and hides nothing.
- (void)enableSettingsForStyles:(simplaylist::StylesInUse)styles;
// The same for one style and no other in use.
- (void)enableSettingsForDisplayStyle:(long)displayStyle;
// The same for the styles the four pop-ups select: the Style pop-up's, and each kind pop-up's, Main's for "Same as
// Playlists" (core/simplaylist/KindStyle.h's kindStylesInUse). The controller calls it as it loads and on a change of any of them.
- (void)enableSettingsForSelectedStyles;

// A note row (P11-2): the button titled title when it isn't empty, otherwise the note when it isn't, otherwise nothing.
// When what it shows takes another height, the views of its card under it, its card's box, the cards under that in
// its column and Try JL Shell move by the difference, and the page's height follows; nothing is added, taken off or
// rebuilt. Writes nothing.
- (void)showNote:(nullable NSString *)note
    replaceTitle:(nullable NSString *)title
           inRow:(SimPlaylistPatternNoteRow *)row;

#if defined(__cplusplus)
// Every setting of the page as the store has it, but the pattern fields. Writes nothing.
- (void)showSettingsFrom:(jl::SettingsStore &)store;
- (void)showSetting:(NSString *)identifier ofStore:(jl::SettingsStore &)store;
// What the checkbox or pop-up says now, stored. The row whose Tell has to hear of it; null for none.
- (nullable const jl::simplaylist::PrefsRow *)storeSettingOf:(NSControl *)control into:(jl::SettingsStore &)store;
// The line under a pattern's field, with the note row under it.
- (void)showPatternLine:(const jl::simplaylist::PatternLine &)shown inRow:(SimPlaylistPatternNoteRow *)row;
#endif

// The page's first view, at any depth, with that identifier; nil for none.
- (nullable NSView *)viewWithIdentifier:(NSString *)identifier;

- (SimPlaylistPrefsLayoutReport)layoutReport;

@end

// One of the Columns page's two lists (K3), as laid out: table columns "shown" (a checkbox), "name", and in Rows' "width".
@interface SimPlaylistColumnListControls : NSObject
@property (nonatomic, readonly) NSTextField *hintLabel;  // two lines high, for either the hint or kColumnsUnavailable
@property (nonatomic, readonly) NSTableView *tableView;  // in a scroll view, with no data source
@end

// The Custom Columns page, or the Columns page, as laid out.
@interface SimPlaylistCustomColumnsControls : NSObject

@property (nonatomic, readonly) NSView *page;
@property (nonatomic, readonly) CGFloat pageHeight;
@property (nonatomic, readonly) NSArray<NSBox *> *cards;
@property (nonatomic, readonly) NSTextField *titleLabel;
@property (nonatomic, readonly) NSButton *infoButton;
@property (nonatomic, readonly, nullable) NSView *suiteButton;  // left of it
@property (nonatomic, readonly) NSScrollView *tableScrollView;
@property (nonatomic, readonly) NSTextField *hintLabel;
@property (nonatomic, readonly) NSTableView *tableView;  // its columns, no data source: the controller is that
@property (nonatomic, readonly) NSSegmentedControl *addRemoveControl;
@property (nonatomic, readonly, nullable) SimPlaylistColumnListControls *listColumns;  // nil on the Custom Columns page
@property (nonatomic, readonly, nullable) SimPlaylistColumnListControls *rowsColumns;

- (SimPlaylistPrefsLayoutReport)layoutReport;

@end

@interface SimPlaylistPrefsPage : NSObject

// A flipped view pageWidth(2) wide, for any of the pages.
+ (NSView *)newPage;

// The scroll view around a page (N14): a vertical scroller, and a horizontal one that shows only while the pane is narrower
// than the page; both autohide; no border, no background. It fills the host's area. The page keeps the width it sets
// itself (no autoresizing); whenever this view's frame is set, and once here, SimPlaylist's page fits its columns to it
// (-fitToUsableWidth:, P10-D5). The other pages stay as they are.
+ (NSScrollView *)scrollViewForPage:(NSView *)page;

// Lays out SimPlaylist's page on page (flipped), every control's target the given one, in two columns, and sets the
// page's frame to pageWidth(2) by its height; then, in a scroll view +scrollViewForPage: made, fits the columns to its
// width. Writes nothing and reads no setting: the controller loads the values after. Try JL Shell starts with no gate
// and no row, its (?) naming the files inside the profile folder, until the controller lays it out.
+ (SimPlaylistPrefsControls *)buildInto:(NSView *)page target:(nullable id)target;

// The scroll view frame width at which a page of this width just fits beside a legacy vertical scroller: what the column
// rule takes off a frame's width, read from AppKit at run time. The tests and the probe size their panes with it.
+ (CGFloat)paneWidthForPageWidth:(CGFloat)width;

// The width of what Try JL Shell holds (the two-column card less its padding, at every count): a gate made for it is made
// this wide.
+ (CGFloat)shellCardInnerWidth;

// The Behavior page the same way (S47): two cards, 660 wide in any pane.
+ (SimPlaylistPrefsControls *)buildBehaviorInto:(NSView *)page target:(nullable id)target;

// The Custom Columns page the same way.
+ (SimPlaylistCustomColumnsControls *)buildCustomColumnsInto:(NSView *)page target:(nullable id)target;
// And the Columns page.
+ (SimPlaylistCustomColumnsControls *)buildColumnsInto:(NSView *)page target:(nullable id)target;

@end

NS_ASSUME_NONNULL_END
