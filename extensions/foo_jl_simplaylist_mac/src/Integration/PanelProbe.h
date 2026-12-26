//
//  PanelProbe.h
//  foo_simplaylist_mac
//
//  What Integration/OpenPathProbe.mm reads from a panel and drives in it, and the only way it does: the panel's list view
//  and its view controller, with what core's PanelController holds read through PanelAccess.h. NOT SHIPPED: the generated
//  project leaves PanelProbe.mm out of normal builds (PROBE_ONLY_SOURCES in Scripts/generate_xcode_project.rb). Everything
//  answers for a panel whose window has closed too, with nothing. See docs/OPEN_PATH_PROBE.md. Main thread.
//

#pragma once

#if SIMPLAYLIST_PROBE

#import "../UI/SimPlaylistPanelController.h"
#include "simplaylist/fb2k/PanelAccess.h"

#include <optional>
#include <string>
#include <vector>

@class SimPlaylistFindBar, SimPlaylistTagField, SimPlaylistDragSource, SimPlaylistStatusPopover;

NS_ASSUME_NONNULL_BEGIN

// The panels that have been made and are still there.
NSArray<SimPlaylistPanelController *> *SimPlaylistProbePanels(void);

// Core's id of an item of a panel's menu that the probe has made, 0 for one of the host's.
int SimPlaylistProbeMenuId(NSMenuItem *_Nullable item);

// A drag with no session: what a panel's start of one with this content puts together.
@interface SimPlaylistProbeDrag : NSObject
- (instancetype)initWithContent:(const jl::simplaylist::PanelDragContent &)content NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) SimPlaylistDragSource *source;
@property (nonatomic, readonly, nullable) id<NSPasteboardWriting> firstItem;
@property (nonatomic, readonly) BOOL captured;               // the tracks could be read
- (const metadb_handle_list &)tracks;                        // those
@end

@interface SimPlaylistPanelList (OpenPathProbe)

// The rows, as the panel has them now
- (NSInteger)itemCount;
- (NSInteger)rowCount;
- (NSArray<NSNumber *> *)groupStarts;
- (NSArray<NSString *> *)groupHeaders;
- (NSRange)detectedGroupRange;
- (NSInteger)headerDisplayStyle;
- (NSInteger)displayStyle;
- (double)groupColumnWidth;
- (double)decorationGutterWidth;
- (BOOL)decorationsEnabled;
- (int)artPixels;
- (NSIndexSet *)selectedIndices;
- (NSInteger)focusIndex;
- (NSIndexSet *)findMatches;
- (NSInteger)findCurrentIndex;
- (jl::simplaylist::columns::Columns)listColumns;            // List's, as they are drawn
- (jl::simplaylist::columns::Columns)styleColumns;           // the style's
- (BOOL)isGroupDetected:(NSInteger)group;
- (BOOL)isRowGroupHeader:(NSInteger)row;
- (NSInteger)groupIndexForRow:(NSInteger)row;
- (NSInteger)rowForGroupHeader:(NSInteger)group;
- (NSInteger)playlistIndexForRow:(NSInteger)row;
- (NSInteger)rowForPlaylistIndex:(NSInteger)index;
- (NSInteger)rowAtPoint:(NSPoint)point;
- (NSRect)rectForRow:(NSInteger)row;
- (double)yOffsetForRow:(NSInteger)row;
- (BOOL)anchorIndex:(NSInteger *)outIndex offset:(double *)outOffset;
- (void)selectAll;
- (void)deselectAll;

// The rows a draw of this rect covers. In Grid the playlist indices of the tiles of the tile rows the rect crosses and of
// the open group's tracks it meets.
- (void)probeRowsInRect:(NSRect)rect first:(NSInteger *)outFirst last:(NSInteger *)outLast;
// The groups detection found. Estimated ones aren't groups to anything that reads this.
- (NSInteger)probeGroupCount;
- (BOOL)probeEstimatedGroupInView;                           // with rows in view, or a tile
- (NSInteger)probeSubgroupCount;
- (NSInteger)probeFirstSubgroupPlaylistIndex;                // -1 for none
- (NSUInteger)probeSelectedCount;
// Playback is never allowed in the sandbox, so a shot of the playing row sets this, and the echo likewise. Any rebuild takes
// them back.
- (NSInteger)probePlayingIndex;
- (void)probeSetPlayingIndex:(NSInteger)index;
- (NSInteger)probeEchoIndex;
- (void)probeSetEchoIndex:(NSInteger)index;
// The shots render at 2x whatever the display, so the art has to be decoded for that. 0 is the window's.
- (void)probeSetArtScale:(CGFloat)scale;
- (uint64_t)probeLayoutGeneration;                           // moves on with every reload of the rows
- (NSInteger)probeDisplayStyle;
- (NSInteger)probeRowsColumnsDrawn;                          // right of a row's text, as the draw works it out. -1 outside Rows
// Each detected group with rows in view, and where its cover goes, in or out of view. In Rows, whose rows each have a cell,
// the first one that reaches below the view's top; in Grid each detected tile of the tile rows in view.
- (void)probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit;
// What a cover drawn at rect stands for when what's on screen is folded by group (ArtRectShown): in Rows the cell's x across
// its row's full height, so a group's rows join into one run, and else the rect itself.
- (NSRect)probeShownRectOfDrawnArt:(NSRect)rect;
// Grid's, outside it 0, empty and NO: the column count (0 with no groups); a tile's rect, its cover and caption; and the art
// window the panel plans: the tiles wanted and in view, and the wanted bytes, tiles x pixels^2 x 4 (D175's 48 MiB cap).
- (NSInteger)probeGridColumns;
- (NSRect)probeGridTileRect:(NSInteger)group;
- (BOOL)probeGridArtWanted:(NSInteger *)outWanted visible:(NSInteger *)outVisible bytes:(uint64_t *)outBytes;
// What a plain click on a tile does, for the group of that track: opens it, or closes it if it's the open one; NO outside
// Grid, for an estimated group or no track. The open group's first track, -1 for none, in any style. And a detected group
// beside the track's in its tile row, by its first track (one column: the next row's); -1 for none.
- (BOOL)probeGridToggleGroupAt:(NSInteger)playlistIndex;
- (NSInteger)probeGridOpenStart;
- (NSInteger)probeGridGroupStartBeside:(NSInteger)playlistIndex;
- (BOOL)probeIsRowPadding:(NSInteger)row;
// The decoration a draw of that track's row, or that group's header, takes now. NULL for none yet. Whether decorations are
// on is the caller's to ask, as the draw asks it first.
- (const jl::simplaylist::RowDecorationData *_Nullable)probeRowDecorationAt:(NSInteger)playlistIndex;
- (const jl::simplaylist::GroupDecorationData *_Nullable)probeGroupDecorationAt:(NSInteger)group;
// Where a track row's decorator icon goes as its style draws it. Empty with no gutter, for a row that isn't a track's, in
// Grid, and in Rows for one with no texts kept or no room.
- (NSRect)spl_probeIconSlotForRow:(NSInteger)row;
- (NSUInteger)probeStatusWheelScrolls;                       // the wheel events it has scrolled by, not a Ctrl resize
// A drop reads the keyboard for Option, to copy rather than move: held down, or up, until -probeEndDrag.
- (void)probeSetOptionHeld:(BOOL)held;
// What the mouse does once past its threshold, with no session and no event. nil, with nothing left behind, where no drag
// would begin.
- (nullable SimPlaylistProbeDrag *)probeBeginDrag:(NSIndexSet *)indices;
- (void)probeEndDrag;

// Links and tags
- (const jl::simplaylist::LinkSession &)links;
- (jl::simplaylist::LinkSession::Hit)linkAt:(NSPoint)point;
- (NSRange)linkHoverRange;                                   // of the shown text that is underlined
- (BOOL)linksLive;
- (BOOL)linksWaiting;
- (BOOL)buttonsDown;
- (void)mouseGone;
- (void)sawPress:(NSEvent *)event;                           // as the app's monitor tells it
- (void)firePendingLinkAt:(NSTimeInterval)now;
- (jl::simplaylist::TextPlace)tagPlaceAt:(NSPoint)point;
- (jl::simplaylist::TextCellPlace)textAt:(const jl::simplaylist::TextPlace &)place;
- (nullable SimPlaylistTagField *)tagField;
- (void)closeTagField;
// List's texts of a track, in any style; none for a track that isn't there.
- (std::optional<std::vector<std::string>>)listTextsOf:(NSInteger)index;

@end

@interface SimPlaylistPanelController (OpenPathProbe)

- (SimPlaylistPanelList *)playlistView;
- (std::optional<jl::simplaylist::PanelAccess>)access;       // none once its window has closed

- (NSString *)probeHostParams;                               // PanelHostParams.h's describe
- (BOOL)probeAnchorIndex:(NSInteger *)outIndex offset:(double *)outOffset;
// The position this playlist would open at: the one held in memory, else its persisted one.
- (BOOL)probeSavedAnchorForPlaylist:(NSUInteger)playlist index:(NSInteger *)outIndex offset:(double *)outOffset;
// For the reference shots: the panel stops hearing the host and the settings, for good, so a shot panel next to it is the
// only one that rebuilds. It stays on screen as it is.
- (void)probeDetachFromHost;
- (void)probeRemoveScrollers;                                // their style is a system preference, and an overlay fades
- (void)probeScrollToPlaylistIndex:(NSInteger)index offset:(double)offset;
- (void)probeScrollToTop;
- (void)probeScrollBy:(double)points;
- (double)probeScrollY;
// The covers' plan (PanelCovers.h), and what memory has for a group's cover, with nothing asked for.
- (BOOL)probeArtPlanStale;
- (BOOL)probeArtSizeHolding;
- (BOOL)probeArtRedrawScheduled;
- (void)probeArtForGroup:(NSInteger)group held:(BOOL *)outHeld noArt:(BOOL *)outNoArt;
// A detection job of this panel's is out, a rebuild's or an edit's, or a lookup of changed tracks (S20).
- (BOOL)probeEditWorkPending;
// The scroller's knob reads held until NO, which lets go of it as the end of a live scroll does, and takes what waited.
- (void)probeSetKnobHeld:(BOOL)held;
- (BOOL)probeKnobWaiting;
// The panels trial: what one panel shows, by NSNumber unless noted. params (NSString): the parsed layout parameters,
// "host=1 slot=main chrome=full bind=active". scroll_draws_background, header_glass, view_glass: the three fills' flags.
// blur: an NSVisualEffectView is a subview of the root. header_hidden, header_accent. clip_w: the clip view's width.
// content_w: group column, gutter and List's columns' widths. fill_index: the column that fills the width, -1 in classic
// and with no columns; stored_fill_w: that column's width in the stored layout, -1 with none. scroll_x, scroll_top,
// scroll_w, scroll_h: the scroll view's rect in the root, in points from its top left. current (NSString): the playlist on
// screen as its GUID's text, empty for none; opens: the session's so far; bind_text (NSString): jl_bind as the host passed
// it. band (NSString): the band's state as RoleBandText.h names it, "-" for a panel with no band; band_h, header_h: their
// heights, 0 for none; band_button: whether the band shows its button. style_pin: the style jl_style fixes, "-" for none.
- (NSDictionary<NSString *, id> *)probePanelSummary;
// A drag of a column's divider: the first column that isn't the fill column, to its width plus points over steps moves, then
// the drag's end, which stores the layout and tells the other panels. column: which, -1 for none (nothing else then);
// width_before, width_after: what it shows; stored_before, stored_after: its width in the stored layout, -1 for none.
- (NSDictionary<NSString *, NSNumber *> *)probeResizeColumnBy:(double)points steps:(NSInteger)steps;
// The live style preview as the Display Style menu drives it, with no menu and no delay: a session begins pinned at that
// track as a right-click on it pins it (-1: the column header menu's rule), each choice shows (kDisplayStyleChoices' index,
// -1 the stored settings), and the end reverts, or with a choice of 0 or more commits it.
- (void)probeStylePreviewBegin:(NSInteger)index;
- (void)probeStylePreviewChoice:(NSInteger)choice;
- (void)probeStylePreviewEnd:(NSInteger)commitChoice;
- (BOOL)probeStylePreviewActive;
// What the panel draws, a preview's included. style; size: the one the welcome sheet's pop-up names for that style;
// welcome: 1 while the sheet's preview is under way, 2 while a menu's is, 0 with none.
- (NSDictionary<NSString *, NSNumber *> *)probeAppliedLook;
- (void)welcomePreviewShow:(const jl::simplaylist::PreviewLook &)look;
- (void)welcomePreviewEndKeeping:(BOOL)keep;
// The panels trial's menu_preview: the track menu popped at the middle of that track's row (blocks while it tracks); a
// highlight of an option in the menu's Display Style, opened first if AppKit hasn't: 1 if it was open, 3 if this opened it
// too, 0 with no menu; and that menu's tracking cancelled, NO with no menu.
- (void)probePopTrackMenuAt:(NSInteger)index;
- (NSInteger)probeStyleMenuHighlight:(NSInteger)choice;
- (BOOL)probeStyleMenuCancelTracking;
- (NSDictionary<NSNumber *, NSNumber *> *)probeQueueMap;     // the queue column's, row to 1-based position
// The band as it says the state RoleBandText.h names state with text as that state's text (a label, a name). nil for state
// reads the band again. NO, with nothing changed, for a panel with no band or a name no state has. And whether it is up and
// shows exactly text: only the answer leaves the panel, never its text, which names a playlist.
- (BOOL)probeSetBandText:(nullable NSString *)text state:(nullable NSString *)state;
- (BOOL)probeBandShows:(NSString *)text;
- (BOOL)probeFollowsActive;
- (NSInteger)probeShownPlaylistIndex;                        // the host's number for the playlist on screen, -1 for none
// The kind pin the panel last resolved. kind, from (NSString): KindStyle.h's names; pinned: the style it pins, -1 for none;
// style: the display style of the settings the panel applied; view_style: the drawn one.
- (NSDictionary<NSString *, id> *)probeKindPin;
// The status trial: the pill and what it sits over, by NSNumber unless noted. has_pill: it has had a line; pill_views: how
// many of the root's subviews are pills with one; shown, visible: not hidden, and nothing above it either; above: it is
// above the scroll view among the subviews; draws: its -drawRect: count; popover: its list is open; rows: that list's, -1
// while it isn't; stale: the line shows dimmed; progress (NSString): the open list's first row's "n/m". NSValue rects in the
// root's coordinates: pill_frame, scroll_frame, clip_frame; and clip_bounds, doc_frame. right_margin, bottom_margin: the
// pill from the clip's right and bottom edges (0 with no pill).
- (NSDictionary<NSString *, id> *)probeStatusSummary;
- (nullable SimPlaylistPanelPart *)probeStatusPill;          // nil until its first line
- (nullable SimPlaylistStatusPopover *)probeStatusList;      // while it is open
- (jl::simplaylist::status::PanelFacts)probeStatusFacts;
// Whether this panel's track menu would offer Show in Browser now. And that menu for a track of the playlist on screen, as a
// right-click builds it and not shown; nil with no track.
- (BOOL)probeShowsShowInBrowser;
- (nullable NSMenu *)probeTrackMenu;
- (nullable NSMenu *)probeTrackMenuAt:(NSInteger)index;
- (void)goToLink:(jl::simplaylist::BrowserLinks::LinkKind)kind value:(NSString *)value atIndex:(NSInteger)index;

// Find
- (nullable SimPlaylistFindBar *)probeFindBar;
- (BOOL)probeFindReady;
- (NSInteger)probeFindCount;
- (NSInteger)probeFindPosition;
- (NSInteger)probeFindCurrent;

// The header's sort. A column to sort by, the title's or the artist's first, with its kind (title, artist, another built-in,
// provider or custom) and its pattern, -1 for none; the first with none; a click on a column's header through its view, NO
// with no window or header; the sort items of its menu, and its sort key; the mark, and what the header shows of it; a sort
// under way; its commands where no header shows; and the windows the session has noted as its own (S41).
- (NSInteger)probeSortColumnKind:(NSString *_Nullable *_Nonnull)outKind pattern:(NSString *_Nullable *_Nonnull)outPattern;
- (NSInteger)probeUnsortableColumn;
- (BOOL)probeClickHeaderColumn:(NSInteger)index clickCount:(NSInteger)clickCount travel:(double)travel;
- (NSArray<NSMenuItem *> *)probeSortMenuItemsForColumn:(NSInteger)index;
- (nullable NSString *)probeSortKeyOfColumn:(NSInteger)index;
- (nullable NSString *)probeSortMark;
- (nullable NSString *)probeSortIndicator;
- (BOOL)probeSortRunning;
- (void)probeSortByPattern:(NSString *)pattern;
- (void)probeReverse;
- (NSInteger)probeOwnWindows;

@end

NS_ASSUME_NONNULL_END

#endif  // SIMPLAYLIST_PROBE
