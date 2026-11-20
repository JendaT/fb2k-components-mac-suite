//
//  SimPlaylistPrefsPage.h
//  foo_simplaylist_mac
//
//  The Preferences pages laid out in cards (p9-design P9-4, P9-D6, P9-D7): two columns of 302 pt cards on a 660 pt flipped
//  page, as Waveform Seekbar's preferences lay theirs out, with UI/SimPlaylistPrefsCards' helpers. Each setting is a
//  heading above its control. The words are Core/PrefsText.h's.
//
//  +buildInto:target: lays out SimPlaylist's page and returns its controls; the SDK controller
//  (UI/SimPlaylistPreferences.mm) keeps loading, saving and the handlers. Every control of Core/PrefsControls.h carries
//  its row's id as its identifier, so the unit tests and the probe's prefs trial find it by that id; the pattern fields,
//  the buttons and the Layout Lines pop-up carry ids of their own (SimPlaylistPrefs...Id below). +buildCustomColumnsInto:target:
//  lays out the Custom Columns page in the same frame: one full-width card around the table.
//
//  Grouping holds, under the header pattern, "Use different pattern for the group" (P9-6, after PR #26 by Scannou): its
//  box with a (?), its field indented under it with a preview or typo line, and a warning, always shown, that the right fix
//  is correct Album Artist tags.
//
//  Reading order. Left column: Grouping, Headers and Groups (Group headers, Column header), Album Art. Right column:
//  Display Style, Track Lines, Behavior (Playback, Library, Finder, Troubleshooting), Layout Lines. The page is as tall as
//  the taller column plus kMargin. The spacing slot holds Group header spacing and, for the Inline header display, Album
//  spacing, in one frame with one of them hidden (-showSpacingForHeaderStyle:), so the page is never rebuilt and no field
//  editor or pending save is lost (P9-D6).
//
//  -layoutReport is what the tests and the probe check: no two shown controls overlap, nor two cards; every control lies
//  inside a card (the title row aside) and everything inside the page; no label, checkbox or button cuts its text (a
//  checkbox title too long for the card wraps onto a second line), a label limited to its lines included; every (?)
//  button has a text. A pattern's line reserves the lines its longest note or fixed text needs (P9-Q), so the library
//  sort note shows whole; only a preview, the focused track's text, may be longer than its line, and is counted apart.
//
//  No SDK (Scripts/check_sdk_free.sh): AppKit and pure Core headers only. Tested offscreen, with no window, by
//  Tests/SimPlaylistPrefsPageTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Identifiers of the controls that aren't rows of Core/PrefsControls.h (whose ids are their keys).
extern NSString *const SimPlaylistPrefsPresetId;                 // the preset pop-up
extern NSString *const SimPlaylistPrefsHeaderPatternId;          // the group header pattern field
extern NSString *const SimPlaylistPrefsGroupPatternCheckboxId;   // "Use different pattern for the group"
extern NSString *const SimPlaylistPrefsGroupPatternId;           // its field, the group pattern
extern NSString *const SimPlaylistPrefsGroupPatternWarningId;    // the warning box under it
extern NSString *const SimPlaylistPrefsSubgroupPatternId;        // the subgroup pattern field
extern NSString *const SimPlaylistPrefsLibrarySortPatternId;     // the library selection's sort pattern field
extern NSString *const SimPlaylistPrefsClearArtCacheId;          // [Clear]
extern NSString *const SimPlaylistPrefsWelcomeSheetId;           // [Welcome Sheet…]
extern NSString *const SimPlaylistPrefsLayoutLinePlaylistId;     // Layout Lines' playlist pop-up
extern NSString *const SimPlaylistPrefsCopyLineId;               // [Copy Line]
extern NSString *const SimPlaylistPrefsCustomColumnsTableId;     // the Custom Columns table
extern NSString *const SimPlaylistPrefsCustomColumnsAddRemoveId;  // its +/- control

// The actions SimPlaylist's page sends its target: SimPlaylistPreferencesController's handlers.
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
- (void)rowsGroupHeadersChanged:(id)sender;
- (void)gridTileSizeChanged:(id)sender;
- (void)glassBackgroundChanged:(id)sender;
- (void)showWelcomeSheet:(id)sender;
- (void)displaySizeChanged:(id)sender;
- (void)nowPlayingShadingChanged:(id)sender;
- (void)dimParenthesesChanged:(id)sender;
- (void)queueDisplayStyleChanged:(id)sender;
- (void)preserveQueueChanged:(id)sender;
- (void)keepPlayingPlaylistChanged:(id)sender;
- (void)sortLibrarySelectionChanged:(id)sender;
- (void)finderOpenBehaviorChanged:(id)sender;
- (void)dragToFinderMoveChanged:(id)sender;
- (void)debugRenderingChanged:(id)sender;
- (void)copyLayoutLine:(id)sender;
@end

// The actions the Custom Columns page sends its target: SimPlaylistCustomColumnsController's.
@protocol SimPlaylistCustomColumnsPageActions <NSObject>
- (void)showComponentInfo:(NSButton *)sender;
- (void)addRemoveClicked:(NSSegmentedControl *)sender;
@end

// What -layoutReport found. overlaps: pairs of shown controls whose frames intersect, and pairs of cards; outside: views
// past the page's edges, and controls in no card (the title row aside); cut: shown labels, checkboxes and buttons that
// show less than their whole text: a line too narrow, wrapped lines too low, or more lines than a label limited to some
// (maximumNumberOfLines, a pattern's line) may show (P9-Q: before it, a limited label wasn't asked); previewsCut: a
// pattern's line showing a preview longer than its lines, cut at the end on purpose and not in cut.
typedef struct {
    NSUInteger cards;
    NSUInteger help;       // (?) buttons
    NSUInteger helpTexts;  // of those, the ones whose popover holds a text
    NSUInteger overlaps;
    NSUInteger outside;
    NSUInteger cut;
    NSUInteger previewsCut;
    CGFloat width;
    CGFloat height;
} SimPlaylistPrefsLayoutReport;

// SimPlaylist's page, as laid out: every control, the cards and (?) buttons, and the page's height.
@interface SimPlaylistPrefsControls : NSObject

@property (nonatomic, readonly) NSView *page;
@property (nonatomic, readonly) CGFloat pageHeight;  // the taller column plus kMargin
@property (nonatomic, readonly) CGFloat leftColumnBottom;
@property (nonatomic, readonly) CGFloat rightColumnBottom;
@property (nonatomic, readonly) NSArray<NSBox *> *cards;
@property (nonatomic, readonly) NSArray<NSButton *> *helpButtons;
@property (nonatomic, readonly) NSTextField *titleLabel;
@property (nonatomic, readonly) NSButton *infoButton;

// Grouping
@property (nonatomic, readonly) NSPopUpButton *presetPopup;
@property (nonatomic, readonly) NSTextField *headerPatternField;
@property (nonatomic, readonly) NSTextField *headerPatternLine;  // its typo warning, a field's note, or "Preview: ..."
@property (nonatomic, readonly) NSButton *groupPatternCheckbox;    // "Use different pattern for the group"
@property (nonatomic, readonly) NSTextField *groupPatternField;
@property (nonatomic, readonly) NSTextField *groupPatternLine;     // its typo warning, a field's note, or "Preview: ..."
@property (nonatomic, readonly) NSBox *groupPatternWarning;
@property (nonatomic, readonly) NSTextField *subgroupPatternField;
@property (nonatomic, readonly) NSTextField *subgroupPatternLine;
@property (nonatomic, readonly) NSButton *showFirstSubgroupCheckbox;
@property (nonatomic, readonly) NSButton *hideSingleSubgroupCheckbox;
// Headers and Groups
@property (nonatomic, readonly) NSPopUpButton *headerStylePopup;
@property (nonatomic, readonly) NSTextField *groupHeaderSpacingHeading;
@property (nonatomic, readonly) NSPopUpButton *groupHeaderSpacingPopup;
@property (nonatomic, readonly) NSTextField *albumSpacingHeading;
@property (nonatomic, readonly) NSPopUpButton *inlineAlbumSpacingPopup;  // in the spacing slot for Inline
@property (nonatomic, readonly) NSButton *showGroupDurationCheckbox;
@property (nonatomic, readonly) NSPopUpButton *headerSizePopup;
@property (nonatomic, readonly) NSPopUpButton *headerAccentPopup;
// Album Art
@property (nonatomic, readonly) NSSlider *albumArtSizeSlider;
@property (nonatomic, readonly) NSTextField *albumArtSizeLabel;  // "N px", right of the heading
@property (nonatomic, readonly) NSTextField *artCacheSizeLabel;  // "Cover cache: N MB"
@property (nonatomic, readonly) NSButton *clearArtCacheButton;
// Display Style
@property (nonatomic, readonly) NSPopUpButton *displayStylePopup;
@property (nonatomic, readonly) NSTextField *rowsGroupHeadersHeading;
@property (nonatomic, readonly) NSPopUpButton *rowsGroupHeadersPopup;
@property (nonatomic, readonly) NSTextField *gridTileSizeHeading;
@property (nonatomic, readonly) NSPopUpButton *gridTileSizePopup;
@property (nonatomic, readonly) NSButton *glassBackgroundCheckbox;
@property (nonatomic, readonly) NSButton *welcomeSheetButton;
// Track Lines
@property (nonatomic, readonly) NSPopUpButton *displaySizePopup;
@property (nonatomic, readonly) NSButton *nowPlayingShadingCheckbox;
@property (nonatomic, readonly) NSButton *dimParenthesesCheckbox;
@property (nonatomic, readonly) NSPopUpButton *queueDisplayStylePopup;
// Behavior
@property (nonatomic, readonly) NSButton *preserveQueueCheckbox;
@property (nonatomic, readonly) NSButton *keepPlayingPlaylistCheckbox;
@property (nonatomic, readonly) NSButton *sortLibrarySelectionCheckbox;
@property (nonatomic, readonly) NSTextField *librarySortPatternField;
@property (nonatomic, readonly) NSTextField *librarySortNote;  // its note, its typo warning, or a field's note
@property (nonatomic, readonly) NSPopUpButton *finderOpenBehaviorPopup;
@property (nonatomic, readonly) NSButton *dragToFinderMoveCheckbox;
@property (nonatomic, readonly) NSButton *debugRenderingCheckbox;
// Layout Lines
@property (nonatomic, readonly) NSPopUpButton *layoutLinePlaylistPopup;  // no items: the controller fills it
@property (nonatomic, readonly) NSButton *layoutLineCopyButton;

// The spacing slot: Album spacing for the Inline header display (Core/PrefsRules.h), Group header spacing for the others,
// each pop-up with its heading; the other pair hidden.
- (void)showSpacingForHeaderStyle:(int64_t)headerDisplayStyle;

// The page's first view, at any depth, with that identifier; nil for none.
- (nullable NSView *)viewWithIdentifier:(NSString *)identifier;

- (SimPlaylistPrefsLayoutReport)layoutReport;

@end

// The Custom Columns page, as laid out.
@interface SimPlaylistCustomColumnsControls : NSObject

@property (nonatomic, readonly) NSView *page;
@property (nonatomic, readonly) CGFloat pageHeight;
@property (nonatomic, readonly) NSArray<NSBox *> *cards;
@property (nonatomic, readonly) NSTextField *titleLabel;
@property (nonatomic, readonly) NSButton *infoButton;
@property (nonatomic, readonly) NSScrollView *tableScrollView;
@property (nonatomic, readonly) NSTableView *tableView;  // its columns, no data source: the controller is that
@property (nonatomic, readonly) NSSegmentedControl *addRemoveControl;

- (SimPlaylistPrefsLayoutReport)layoutReport;

@end

@interface SimPlaylistPrefsPage : NSObject

// A flipped view pageWidth(2) wide, for either page.
+ (NSView *)newPage;

// The scroll view around a page (N14): a vertical scroller, and a horizontal one that shows only while the pane is narrower
// than the page; both autohide; no border, no background. It fills the host's area.
+ (NSScrollView *)scrollViewForPage:(NSView *)page;

// Lays out SimPlaylist's page on page (flipped), every control's target the given one, and sets the page's frame to
// pageWidth(2) by its height. Writes nothing and reads no setting: the controller loads the values after.
+ (SimPlaylistPrefsControls *)buildInto:(NSView *)page target:(nullable id)target;

// The Custom Columns page the same way.
+ (SimPlaylistCustomColumnsControls *)buildCustomColumnsInto:(NSView *)page target:(nullable id)target;

@end

NS_ASSUME_NONNULL_END
