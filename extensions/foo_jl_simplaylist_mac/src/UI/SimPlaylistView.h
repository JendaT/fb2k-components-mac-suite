//
//  SimPlaylistView.h
//  foo_simplaylist_mac
//
//  Main playlist view with virtual scrolling
//
//  No foobar2000 SDK, here or in the .mm: Scripts/check_sdk_free.sh compiles the view without one on every build, and
//  Tests/SimPlaylistViewLinkTests.mm links it with none of src/Integration.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "SimPlaylistDropPayload.h"
#include "../Core/CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

@class ColumnDefinition;
@class RowDecoration;
@class GroupDecoration;
@class SimPlaylistDragSource;
@class SimPlaylistTagEdit;
@protocol SimPlaylistViewDataSource;
@protocol SimPlaylistViewDelegate;

namespace simplaylist { struct DisplayLayout; }
JL_COMPONENT_BEGIN(simplaylist)
struct SimPlaylistSettings;
namespace BrowserLinks { enum class LinkKind; }
JL_COMPONENT_END

@interface SimPlaylistView : NSView <NSDraggingSource, NSDraggingDestination, NSViewToolTipOwner>

// What the rows show that the view doesn't hold, asked while drawing. With none, rows draw with no text, covers as
// the placeholder, and no decorations.
@property (nonatomic, weak, nullable) id<SimPlaylistViewDataSource> dataSource;
// What the user does in the view. With none, it still selects, focuses and scrolls, starts no drag, and passes Space and
// the key equivalents it would take to super.
@property (nonatomic, weak, nullable) id<SimPlaylistViewDelegate> delegate;

// Column definitions. Setting them sizes the document (-updateDocumentSize), as setting groupColumnWidth or
// decorationGutterWidth does: each changes its width only.
@property (nonatomic, strong) NSArray<ColumnDefinition *> *columns;
// What the Rows style draws right of a row's title and artist, in order (K3; core/simplaylist/RowsBand.h says where). nil, the default,
// is the built-in Duration alone; an empty list is no columns. Setting it drops Rows' texts and the link under the mouse,
// and redraws a view drawing Rows.
@property (nonatomic, copy, nullable) NSArray<ColumnDefinition *> *rowsColumns;

// SPARSE GROUP MODEL - O(G) storage for G groups instead of O(N) for N tracks. What the view
// shows, not what detection found: the controller holds that. These change only through
// -applyDisplayLayout:.
@property (nonatomic, readonly) NSInteger itemCount;  // Total playlist items
@property (nonatomic, readonly) NSArray<NSNumber *> *groupStarts;  // Playlist indices where groups start
@property (nonatomic, readonly) NSArray<NSString *> *groupHeaders;  // Header text per group
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *groupDurations;  // Total seconds per group, or nil if disabled
@property (nonatomic, readonly) NSArray<NSNumber *> *groupPaddingRows;  // Extra padding rows per group for min height
// Which of these groups detection found. Any other only says where rows go: it has no real first
// track and no header text, so it gets no art, no badge, no decoration and no group click. Its
// tracks are real, and go by row mapping like any others.
@property (nonatomic, readonly) NSRange detectedGroupRange;
- (BOOL)isGroupDetected:(NSInteger)groupIndex;

// SUBGROUPS - playlist indices where subgroups start, header text per subgroup
@property (nonatomic, readonly) NSArray<NSNumber *> *subgroupStarts;  // Playlist indices where subgroups start
@property (nonatomic, readonly) NSArray<NSString *> *subgroupHeaders;  // Header text per subgroup
@property (nonatomic, readonly) NSArray<NSNumber *> *subgroupCountPerGroup;  // Pre-computed subgroup count per group

// Layout metrics. These and the appearance settings below change only through -applySettings:.
@property (nonatomic, readonly) CGFloat rowHeight;
@property (nonatomic, readonly) CGFloat headerHeight;
@property (nonatomic, readonly) CGFloat albumArtSize;  // Preferred album art size (actual may be smaller)
// What this panel's covers are decoded to, in pixels: the device pixels it draws them at, as far as
// the store has them. See core/simplaylist/ArtSize.h.
@property (nonatomic, readonly) int artPixels;
// What a cover's arrival has to redraw. Empty if there's no art column in view.
@property (nonatomic, readonly) NSRect artColumnRectInView;
// Marks the art column outside what's in view, which draws nothing until it comes back into view, and then the
// column there and nothing else. See core/simplaylist/ArtColumnMarks.h. For whatever changes the visible rect, and for an
// answer that can't be in view.
- (void)markArtColumnOutsideView;
// SimPlaylistColumnsController is the one writer: it keeps the header bar and the fit in step.
@property (nonatomic, assign) CGFloat groupColumnWidth;

// State
// The selected playlist indices: the selection model's own set, not a copy, so it changes as the selection does.
// Copy it to keep it.
@property (nonatomic, readonly) NSIndexSet *selectedIndices;
@property (nonatomic, assign) NSInteger focusIndex;
@property (nonatomic, assign) NSInteger playingIndex;  // -1 if not playing
// The echo (p7-design D225, W17): in a panel showing the Browser, the row Now Playing is playing, which it was filled with
// from there. -1 for none, the default, and then every draw is as before it existed. List and Rows draw the playing row's
// fill at half its alpha (with Now Playing shading on, as the playing row's) and "\u25B7 " before the first column's or the
// title's text; Grid an outlined play badge on its group's cover. The playing row wins on the same row. Setting it redraws,
// unless it's unchanged.
@property (nonatomic, assign) NSInteger echoIndex;
// Find in the playlist (H4, unified-search design S37): the matches the panel's find bar marks, playlist indices, and the
// current one, -1 for none. nil, the default, draws every row as before. The selection is untouched: List and Rows fill a
// match's row under the selection's and the playing row's fills, the current's stronger
// (SimPlaylistViewDrawing.h, findMatchFill); Grid rings the inside of a tile whose group holds a match, the current's
// wider, and fills the open group's rows as List does. Setting them redraws, unless both are unchanged.
- (void)setFindMatches:(nullable NSIndexSet *)matches current:(NSInteger)current;
@property (nonatomic, readonly, nullable) NSIndexSet *findMatches;
@property (nonatomic, readonly) NSInteger findCurrentIndex;
// Names the playlist the rows are from, opaque to the view. Changes only on a switch.
@property (nonatomic, copy, nullable) NSString *playlistToken;
@property (nonatomic, readonly) BOOL isDragging;  // True during active drag operation
// Whether the playlist this view's drag is from gives up no track to a Move (S43, K1: the router's Browser): a drop of
// the drag on a view of another playlist says Copy. The delegate sets it as it gives the drag's source; read only while
// a drag from this view has a capture.
@property (nonatomic, assign) BOOL dragFromProtected;

// The Artist and Album links (unified-search design S43, K6; SimPlaylistView+Links.h). linksOffered: Browsing is on and the
// panel has a playlist, so its artist and album texts can link; NO, the default, installs and draws nothing new. Whether
// they do right now is the delegate's -playlistViewLinksLive:, asked at each mouse move and click. showsBrowser: the
// playlist is the router's Browser, the one whose group headers link too. The controller sets both.
@property (nonatomic, assign) BOOL linksOffered;
@property (nonatomic, assign) BOOL showsBrowser;
// A clicked link waits for the double-click interval before it goes anywhere, and a clicked text before its tag is edited
// (S47): this drops what waits, for a change of the playlist the view can't see itself. Nothing when none does.
- (void)cancelPendingLink;
// An open tag edit (S47) closed with nothing saved, for a change the view can't see itself: another playlist, the quit.
- (void)closeTagEdit;
// The clip shows another part of the document under a mouse that may not have moved: the link under it is read again. The
// controller calls it from its watch on the clip's bounds.
- (void)viewportDidMove;

// Appearance settings
@property (nonatomic, readonly) BOOL showNowPlayingShading;  // Yellow background for playing row
@property (nonatomic, readonly) NSInteger headerDisplayStyle;  // 0 = above tracks, 1 = album art aligned, 2 = inline, 3 = under album art
@property (nonatomic, readonly) BOOL dimParentheses;  // Dim text inside () and []
@property (nonatomic, readonly) BOOL showGroupDuration;  // Show total duration in group headers
@property (nonatomic, readonly) NSInteger queueDisplayStyle;  // 0 = brackets [1], 1 = accent color
@property (nonatomic, readonly) NSInteger displaySize;  // 0 = compact, 1 = normal, 2 = large
@property (nonatomic, readonly) BOOL glassFinish;  // User choice, independent of the host backdrop
@property (nonatomic, readonly) BOOL glassBackground;  // No fill of its own: glass mode, or hosted by the shell
@property (nonatomic, readonly) NSInteger inlineAlbumSpacing;  // List: untinted rows between albums (0-2)
// Album colors (P13 S1, experimental, off by default): each album group washed in a colour from its cover, which the cover
// image carries (Core/ArtWash.h); a cover with none, the placeholder, or a List with no art column draws no wash. List and
// Rows wash each group's band evenly across the full width, with the cover's colours glowing around it, Grid the open
// group's block, falling from its top; the playing and echo rows' tints go SourceOver so the wash shows through; a
// cover's arrival redraws the whole visible rect. With it off every draw is as before.
@property (nonatomic, readonly) BOOL albumColors;

// Row decorator providers (intake doc 04 Part A). Set once by the controller
// at panel init. When NO (zero providers registered — the common case) the
// draw path takes the pre-decorator code path: no data-source calls, no cache
// work, gutter width 0.
@property (nonatomic, assign) BOOL decorationsEnabled;
@property (nonatomic, assign) CGFloat decorationGutterWidth;  // 0 unless a provider exists

// Reload data and redraw
- (void)reloadData;
// The frame part of that alone: the document sized to its content, and no smaller than what the clip shows, and redrawn
// only if that changed its size. The view is the only writer of its frame (M14): this runs from -reloadData, the width
// setters and every change to the clip's frame, a change in height alone included. Costs a width sum and a compare.
- (void)updateDocumentSize;

// Everything about the rows at once, then the caches over them, then the frame, once. The
// frame is right when this returns, so a scroll can follow at once.
- (void)applyDisplayLayout:(const simplaylist::DisplayLayout &)layout;

// Selection management
- (void)selectRowAtIndex:(NSInteger)index;
- (void)selectRowAtIndex:(NSInteger)index extendSelection:(BOOL)extend;
- (void)selectAll;
- (void)deselectAll;
- (void)toggleSelectionAtIndex:(NSInteger)index;
// The host's selection, written into the view's set: tells the delegate nothing, and doesn't redraw.
- (void)applySelection:(NSIndexSet *)selection;
// What a playlist index names may have changed: a press held for the mouse coming up, and the click it
// holds, are dropped unless the delegate says its index still has the track pressed. Not for a
// correction: that moves rows, and no track.
- (void)tracksMayHaveChanged;
// The press and the track it holds go: at quit, as a held track is one of the host's handles.
// So do Grid's anchor hint and the track it took (Y9), and the open group's track, whatever the style: only the quit
// calls this.
- (void)dropPress;

// Focus management
- (void)setFocusIndex:(NSInteger)index;
- (void)moveFocusBy:(NSInteger)delta extendSelection:(BOOL)extend;
- (void)scrollRowToVisible:(NSInteger)row;
// Find's jump (H4): the track's row, or in Grid its tile or its row in the open group, to the viewport's middle when any
// of it is out of view; nothing when it's all in view, or the track has no row.
- (void)revealPlaylistIndex:(NSInteger)playlistIndex;
// Find's Esc (H4): that track alone selected, focused and the shift-selection anchor, revealed as above, the delegate
// told of the selection as a click tells it. Nothing for an index outside the list.
- (void)selectAndFocusPlaylistIndex:(NSInteger)playlistIndex;

// Coordinate conversion
- (NSInteger)rowAtPoint:(NSPoint)point;
- (NSRect)rectForRow:(NSInteger)row;
- (CGFloat)yOffsetForRow:(NSInteger)row;

// Row mapping for sparse groups (O(log g) operations)
- (NSInteger)rowCount;  // Total display rows = tracks + headers + subgroups + padding
- (NSInteger)playlistIndexForRow:(NSInteger)row;  // -1 for header rows
- (BOOL)isRowGroupHeader:(NSInteger)row;
- (NSInteger)groupIndexForRow:(NSInteger)row;  // Which group does row belong to
- (NSInteger)rowForGroupHeader:(NSInteger)groupIndex;  // Row number for group header
- (NSInteger)rowForPlaylistIndex:(NSInteger)playlistIndex;  // Convert playlist index to row
- (NSInteger)insertionPlaylistIndexForDropRow:(NSInteger)row;  // Index a drop at this row inserts before; -1 = append

// The viewport, by playlist index: how the controller's viewport session reads and places the clip, and how the
// probe scrolls. While the view is no scroll view's document the scrolls do nothing, the reads answer NO and the
// height is 0. A read that answers NO leaves its out-parameters as they were.
// What the clip shows of the document, in height.
@property (nonatomic, readonly) CGFloat viewportHeight;
// The points of document the detection window counts for a track (p6-design D178), the session's
// ViewportProbe::rowHeight: the row height in List and Rows; in Grid a tile row's height over its columns times 8
// tracks a tile, never so few that the window reads more than 1,024 tracks after its target. The window reads those, the
// 64 before the target (kWindowTracksBefore) and out to whole groups at both ends, so it can read more in all.
@property (nonatomic, readonly) CGFloat windowPointsPerTrack;
// Moves on with every reload of the layout, as the data source's layoutGeneration does: what the controller's style
// switch pin (core/simplaylist/StylePreview.h, ViewportMark) goes by to know no push came between two switches (p6-design D190).
@property (nonatomic, readonly) uint64_t reloadGeneration;
// The viewport's position, pixel-exact: the track whose row is at the viewport's top, or else the first below it
// within 50 rows, and the viewport's top less that track's row top, negative when header, subgroup or padding rows
// above it are in view. NO when there are no tracks, the clip has no height, or no track is within those 50 rows.
- (BOOL)anchorIndex:(NSInteger *)outIndex offset:(double *)outOffset;
// That track's offset as -anchorIndex:offset: would give it if it were the first in view, wherever it is. NO if the
// track has no row.
- (BOOL)offsetOfPlaylistIndex:(NSInteger)playlistIndex offset:(double *)outOffset;
// Scrolls the track's row top to offset points below the viewport's top, negative to show the header above it,
// clamped as -scrollViewportToY: clamps. Nothing if the track has no row.
- (void)scrollToPlaylistIndex:(NSInteger)playlistIndex pixelOffset:(CGFloat)offset;
// Scrolls the track's row to the viewport's middle, clamped the same way. Nothing if the track has no row.
- (void)scrollPlaylistIndexToCenter:(NSInteger)playlistIndex;
// Scrolls the viewport's top to y exactly, clamped to the document. Unlike -scrollRectToVisible:, which scrolls as
// little as it can and so lets a restored anchor land at the bottom edge.
- (void)scrollViewportToY:(CGFloat)y;

// Clear cached data (call when playlist changes)
- (void)clearFormattedValuesCache;

// The queue changed (K3): each style keeps its texts over a switch to another, so both styles' go when either set shows the
// queue position, whichever is drawn, and it redraws when the drawn one does.
- (void)queuePositionsChanged;
// Whether what's drawn has rowsColumns: Rows does, and List and Grid, whose open group is List's, have columns.
@property (nonatomic, readonly) BOOL drawsRowsColumns;

// Says which groups' art it needs now rather than at the next draw, for when what's in view has
// changed. Does nothing until it's in a window.
- (void)prepareArt;

// Update playing state
- (void)setPlayingIndex:(NSInteger)index;

// Takes everything it holds from the snapshot and redraws. Not the group column width,
// which has its own writer (above). It doesn't size itself: if the rows move,
// -applyDisplayLayout: follows, and that sizes once, with everything in.
- (void)applySettings:(const simplaylist::SimPlaylistSettings &)settings;
- (void)applySettings:(const simplaylist::SimPlaylistSettings &)settings
           transparent:(BOOL)transparent glassFinish:(BOOL)glassFinish;

@end

// Called while drawing, so each answer comes from memory. Every index is a playlist index unless it says otherwise.
@protocol SimPlaylistViewDataSource <NSObject>

// The track's text, one string a column, formatted when a draw first needs it. The view caches it but may drop it and
// ask again for the row at any time (an NSCache, which evicts past its count limit or under memory pressure);
// -clearFormattedValuesCache makes it ask again for every row. nil draws the row with no text and asks again at the next draw.
- (nullable NSArray<NSString *> *)playlistView:(SimPlaylistView *)view columnValuesForIndex:(NSInteger)playlistIndex;

// The Rows style's text for a track (p6-design Y5, K3): title, artist, then one string for each of rowsColumns, as drawn, any
// of them possibly empty (with rowsColumns nil, the length). Asked only by a Rows draw, never by List's. The view caches it
// as it does the column values, in an NSCache of its own that -clearFormattedValuesCache empties too, and takes a string
// that isn't there as empty. nil draws the row with no text and asks again at the next draw.
- (nullable NSArray<NSString *> *)playlistView:(SimPlaylistView *)view rowsTextForIndex:(NSInteger)playlistIndex;

// Album art for the group whose first track is at playlistIndex, from memory: the image, the placeholder while it's
// coming, or nil if there's none.
- (nullable NSImage *)playlistView:(SimPlaylistView *)view albumArtForGroupAtIndex:(NSInteger)playlistIndex;

// Which groups' art this view needs. Called in every draw before any art is looked up, so the same
// numbers come round often. groups is what's in view plus a screen each way, visibleGroups the part in
// view, both empty if it draws no art. Group indices, detected groups only, so visibleGroups may be empty with groups
// not. It's always inside groups. layoutGeneration moves on with every reload of the layout.
- (void)playlistView:(SimPlaylistView *)view
    prepareArtForGroupRange:(NSRange)groups
          visibleGroupRange:(NSRange)visibleGroups
           layoutGeneration:(uint64_t)layoutGeneration;

// Row decorator providers: these three only while decorationsEnabled is YES.
// Synchronous cache-only lookup for a visible track's row; nil = no decoration.
- (nullable RowDecoration *)playlistView:(SimPlaylistView *)view rowDecorationForIndex:(NSInteger)playlistIndex;

// Synchronous cache-only lookup for a group header's badge, by group index; nil = none.
- (nullable GroupDecoration *)playlistView:(SimPlaylistView *)view groupDecorationForGroup:(NSInteger)groupIndex;

// Called once per draw with the rows in view plus an overscan, as display rows, so the data source
// can batch-query providers off-main for uncached items and invalidate later.
- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForRowRange:(NSRange)rowRange;

// The Grid style's (p6-design Y9, Y11), also only while decorationsEnabled is YES: called once per draw with the groups
// whose captions, or the open group's header, the draw may show, as group indices, detected groups only, so the data
// source can prepare their group decorations, the badge -groupDecorationForGroup: then gives, as it prepares a header
// row's. Grid's model has no header rows (D172), so no row range above names a group. List calls it too in header style 3
// alone, which has no header rows either: the detected groups the rows it prepares meet, while a group column shows their
// badges under the covers (p9s-design G2). Never called by Rows.
- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForGroupRange:(NSRange)groupRange;

@end

// What the user does in the view. Every index is a playlist index.
@protocol SimPlaylistViewDelegate <NSObject>

// The user changed the selection in the view: not sent for -applySelection:.
- (void)playlistView:(SimPlaylistView *)view selectionDidChange:(NSIndexSet *)selectedIndices;

// A double-click, on the track the second press was on, wherever a correction with the mouse down has moved its row,
// and Return or keypad Enter on the focused track. Not sent if that press wasn't on a track, or for a key repeat.
- (void)playlistView:(SimPlaylistView *)view activateIndex:(NSInteger)playlistIndex;

// What a press holds to know its track again after the playlist changes, compared with isEqual:. nil if
// there's none at that index, or the rows on screen aren't the active playlist's.
- (nullable id)playlistView:(SimPlaylistView *)view pressedTrackAtIndex:(NSInteger)playlistIndex;

// A right-click or Ctrl+click, after the row under it is selected if it wasn't: the selection, the track clicked, and
// where in the view. clickedIndex can't be read off the selection, which a click inside it keeps: a row's track; on a group
// header, in the group column or on a Grid tile, the group's first track; -1 where there is none.
- (void)playlistView:(SimPlaylistView *)view
    contextMenuForIndices:(NSIndexSet *)indices
             clickedIndex:(NSInteger)clickedIndex
                  atPoint:(NSPoint)point;

// The links (S43, K6), asked only while linksOffered is YES. Whether a link would lead anywhere now: asked at each mouse
// move, press and wait's end, never kept.
- (BOOL)playlistViewLinksLive:(SimPlaylistView *)view;
// The album's, artist's, year's or BPM's key of a track, as the link would go by it; empty or nil for none. Reads that one
// track.
- (nullable NSString *)playlistView:(SimPlaylistView *)view
                      linkKeyOfKind:(BrowserLinks::LinkKind)kind
                    atPlaylistIndex:(NSInteger)playlistIndex;
// A tag of several values (S48), Genre: a track's, each as its tag has it, in order; nil for none. Asked once a cell as the
// mouse moves over it.
- (nullable NSArray<NSString *> *)playlistView:(SimPlaylistView *)view
                              linkValuesOfKind:(BrowserLinks::LinkKind)kind
                               atPlaylistIndex:(NSInteger)playlistIndex;
// Where a group's header leads, from its tracks, at most BrowserLinks::kGroupLinkMaxTracks of them: formats them all, so it
// is asked once a group between two reloads of the layout, from a mouse move, never from a draw. showsBrowser only.
- (BrowserLinks::LinkKind)playlistView:(SimPlaylistView *)view linkKindForGroupRange:(NSRange)range;
// A link was clicked and its wait is over: go to the track's album, artist, year, genre or BPM. value: which genre, "" for
// the others. A header's is its group's first track.
- (void)playlistView:(SimPlaylistView *)view
        navigateLink:(BrowserLinks::LinkKind)kind
               value:(NSString *)value
     atPlaylistIndex:(NSInteger)playlistIndex;

// Tag editing (S47; SimPlaylistView+Edit.h). A click on a track's text has had its wait: whether that column's tag can be
// edited, and what the field starts with. Answers on main, once, now or later; nil: it can't.
- (void)playlistView:(SimPlaylistView *)view
    prepareTagEditOfColumnId:(NSString *)columnId
                     pattern:(NSString *)pattern
             atPlaylistIndex:(NSInteger)playlistIndex
                  completion:(void (^)(SimPlaylistTagEdit *_Nullable edit))completion;
// Whether that index of the playlist on screen still holds the edit's track.
- (BOOL)playlistView:(SimPlaylistView *)view tagEdit:(SimPlaylistTagEdit *)edit isAtPlaylistIndex:(NSInteger)playlistIndex;
// NO: the text is refused, said with a beep. YES: taken; written, or nothing to write.
- (BOOL)playlistView:(SimPlaylistView *)view saveTagEdit:(SimPlaylistTagEdit *)edit text:(NSString *)text;

// Delete, Backspace or forward delete: the selection, the view's own set as -selectedIndices returns it. Sent once
// -playlistView:handlesDeleteKey: has answered NO.
- (void)playlistView:(SimPlaylistView *)view removeIndices:(NSIndexSet *)indices;

// Delete, Backspace or forward delete with any modifiers, key repeats too, before the view asks for a removal (S43, K1).
// YES: the delegate took the key, and the view does nothing more (the controller, in a panel showing the router's
// Browser). NO, with nothing done: -playlistView:removeIndices: follows, as it always did. With Command down it is asked
// in -performKeyEquivalent: too, while the view is its window's first responder, before the menu bar can take the key.
- (BOOL)playlistView:(SimPlaylistView *)view handlesDeleteKey:(NSEvent *)event;

// Whether a Move from another playlist into the one on screen copies instead (S43, K1: the router's Browser), for what
// a drag over the view says it will do. Asked once as such a drag comes over the view, and again if the view's
// playlistToken changes under it.
- (BOOL)playlistViewTakesMovesAsCopies:(SimPlaylistView *)view;

// Q, once a press, with something selected: the selection.
- (void)playlistView:(SimPlaylistView *)view queueIndices:(NSIndexSet *)indices;

// Drag & drop - a drop, as SimPlaylistDropPayload read it: a capture this process's drag start took, the paths of a
// payload with none, TIDAL's ordered URLs, other URLs, foobar2000 locations, or nothing to do. insertionIndex is where it
// goes in the playlist on screen, -1 for the end. The delegate prints the payload's notes, in order, before it acts.
- (void)playlistView:(SimPlaylistView *)view didReceiveDrop:(SimPlaylistDropPayload *)drop atInsertionIndex:(NSInteger)insertionIndex;

// Drag & drop - what a drag of these playlist indices carries, built at drag start with no session or event
// (SimPlaylistDragItem.h): the payload and its archive, each file's writer for Finder, what its promises share, and the
// capture, opaque to the view, which keeps it for the length of the drag and never archives it. nil: no drag.
- (nullable SimPlaylistDragSource *)playlistView:(SimPlaylistView *)view dragSourceForIndices:(NSIndexSet *)indices;

// Ctrl+scroll asks for this group column width. It only asks: the width comes back through groupColumnWidth.
- (void)playlistView:(SimPlaylistView *)view didChangeGroupColumnWidth:(CGFloat)newWidth;

// Cmd+Z and Cmd+Shift+Z, while the view is its window's first responder: the view has taken the key. With no delegate
// the key goes to the rest of the view tree and the menu bar.
- (void)playlistViewRequestsUndo:(SimPlaylistView *)view;
- (void)playlistViewRequestsRedo:(SimPlaylistView *)view;

// Space, once a press: a key repeat doesn't come here. With no delegate every Space, repeats included, goes up the
// responder chain.
- (void)playlistViewRequestsPlayPause:(SimPlaylistView *)view;

// Option+Return or Option+keypad Enter, once a press, before the view plays the focus as Return does (p7-design 3.8, W16;
// K14: no other modifier is asked about in phase 7): modifiers are the event's device-independent flags, focusIndex the
// view's focus, -1 for none. YES: the delegate took the key, and the view does nothing more. NO: the view goes on as for
// Return, which is all it did with the key before W16 (the controller answers NO with Browsing off, and YES for Show in
// Browser with it on).
- (BOOL)playlistView:(SimPlaylistView *)view
    handleReturnWithModifiers:(NSEventModifierFlags)modifiers
                   focusIndex:(NSInteger)focusIndex;

// Cmd+F, while the view is its window's first responder: the panel's find bar (H4, unified-search design S37). The view
// has taken the key. With no delegate the key goes to the rest of the view tree and the menu bar.
- (void)playlistViewRequestsFind:(SimPlaylistView *)view;

// Cmd+G (backward NO) and Cmd+Shift+G (backward YES), while the view is its window's first responder: the find bar's next
// or previous match. YES when the delegate took the key (its find bar is open); NO, or no delegate, and the key goes to the
// rest of the view tree and the menu bar.
- (BOOL)playlistView:(SimPlaylistView *)view requestsFindNextBackward:(BOOL)backward;

// The clip shows a width it didn't before, from a resize or a scroller showing or hiding: once per change, never for a
// change in height alone. Sent from the view's watch on its clip, before the view sizes its document to it, so a fit of
// the columns to the new width comes first.
- (void)playlistView:(SimPlaylistView *)view visibleWidthDidChange:(CGFloat)width;

// The view is becoming its window's first responder: once each time, from -becomeFirstResponder, which accepts. The
// window holds it as its first responder only once that returns, so view.window.firstResponder doesn't name it yet.
- (void)playlistViewDidBecomeFirstResponder:(SimPlaylistView *)view;

@optional
// Left (-1) or Right (+1) with no modifier, in List and Rows (S46). YES: taken; NO: the key goes up as ever.
- (BOOL)playlistView:(SimPlaylistView *)view showsSourceBy:(NSInteger)delta;
// A fresh Up with no modifier and the focus on the first track, in List and Rows (S49). YES: taken, the focus went to the
// search field; NO: Up as ever.
- (BOOL)playlistViewMovesUpToField:(SimPlaylistView *)view;
// The view's first draw has ended: once in its life, at the end of the first -drawRect:, an empty list's included, after
// everything it draws. The status line host (p9s-design S5) waits for it before it asks a provider anything. Optional: a
// delegate without it is never asked.
- (void)playlistViewDidFirstDraw:(SimPlaylistView *)view;

@end

#if SIMPLAYLIST_PROBE
@class SimPlaylistDragStart;

// What Integration/OpenPathProbe.mm reads from the view, and the only way it reads
// it. Compiled out of normal builds. Code that moves keeps this working.
@interface SimPlaylistView (OpenPathProbe)
// The rows a draw of this rect covers, derived as -drawSparseModelInRect: does.
- (void)probeRowsInRect:(NSRect)rect first:(NSInteger *)outFirst last:(NSInteger *)outLast;
// The groups detection found. Estimated ones aren't groups to anything that reads this.
- (NSInteger)probeGroupCount;
// Whether any group with rows in view is estimated.
- (BOOL)probeEstimatedGroupInView;
// For the reference shots.
- (NSInteger)probeSubgroupCount;
// The playlist index of the first subgroup, -1 if there is none.
- (NSInteger)probeFirstSubgroupPlaylistIndex;
- (NSUInteger)probeSelectedCount;
- (NSInteger)probePlayingIndex;
// Playback is never allowed in the sandbox, so a shot of the playing row sets this. Any
// rebuild takes it back.
- (void)probeSetPlayingIndex:(NSInteger)index;
// The echo, likewise (W17): with nothing playing the panel never sets one, so the roles shots set it.
- (NSInteger)probeEchoIndex;
- (void)probeSetEchoIndex:(NSInteger)index;
// The shots render at 2x whatever the display, so the art has to be decoded for that and not for the
// window's scale. 0 is the window's.
- (void)probeSetArtScale:(CGFloat)scale;
// Moves on with every reload of the layout.
- (uint64_t)probeLayoutGeneration;
// The display style the view took from its settings (DisplayStyle.h): what the shots' and the styles trial's style= say.
- (NSInteger)probeDisplayStyle;
// How many columns a row of Rows draws right of its text (K3), as the draw works it out for the panel's width. -1 in the
// other styles.
- (NSInteger)probeRowsColumnsDrawn;
// Each detected group with rows in view, and where its cover goes, in or out of view.
- (void)probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit;
// Rows (Y7): each of a group's track rows draws the group's cover in a cell at its left, so -probeEachArtRectInView: gives
// the group's first cell that reaches below the view's top, out of view when only the group's header is in it.
// And this: what a cover drawn at rect stands for when what's on screen is folded by group (ArtRectShown, one run of y per
// group). The rect itself in List, which draws a group's cover once. In Rows the cell's x across its row's full height, so
// a group's rows, whose cells are a few points apart, join into one run.
- (NSRect)probeShownRectOfDrawnArt:(NSRect)rect;
// Grid (Y10): -probeRowsInRect:first:last: gives the playlist indices of the tiles of the tile rows the rect crosses and of
// the open group's tracks it meets; -probeEachArtRectInView: each detected tile of the tile rows in view with its cover's
// rect; -probeEstimatedGroupInView whether one of those tiles is estimated. A tile draws its cover once, so
// -probeShownRectOfDrawnArt: is the rect itself, as in List. And these, outside Grid 0, empty and NO: the column count (0
// with no groups); a tile's rect, its cover and caption, by group (empty for no such group); and the art window the panel
// plans, as Grid's draw gives it: the tiles wanted and in view, and the wanted bytes, tiles x pixels^2 x 4 (D175's 48 MiB
// cap), NO with no groups or nothing in view.
- (NSInteger)probeGridColumns;
- (NSRect)probeGridTileRect:(NSInteger)group;
- (BOOL)probeGridArtWanted:(NSInteger *)outWanted visible:(NSInteger *)outVisible bytes:(uint64_t *)outBytes;
// Grid's open group (Y11). What a plain click on a tile does, for the group of that track: opens it, or closes it if it's
// the open one, its tile row kept at its screen y; NO outside Grid, with no groups, or for an estimated group or no track.
// The open group's first track, -1 for none: kept across a switch to another style and back, so read in any style. And a
// detected group beside the track's in its tile row, by its first track: the next, or at the row's end the one before
// (one column: the next row's); -1 outside Grid or with none. Opening that one leaves the anchor's item where it was.
- (BOOL)probeGridToggleGroupAt:(NSInteger)playlistIndex;
- (NSInteger)probeGridOpenStart;
- (NSInteger)probeGridGroupStartBeside:(NSInteger)playlistIndex;
- (BOOL)probeIsRowPadding:(NSInteger)row;
// The decoration a draw of that track's row, or that group's header, takes now, from where the draw takes it. nil for none
// yet. Whether decorations are on is the caller's to ask, as the draw asks it first.
- (nullable RowDecoration *)probeRowDecorationAt:(NSInteger)playlistIndex;
- (nullable GroupDecoration *)probeGroupDecorationAt:(NSInteger)groupIndex;
// Where a track row's decorator icon goes as its style draws it (p9s-design G1; the decorated trial, C9): List's gutter
// column, Rows' slot left of the length's gap. Empty with no provider (no gutter), for a row that isn't a track's, in Grid,
// and in Rows for a row with no text cached (its draw drew none) or no room for the slot. Named for C5's release gate.
- (NSRect)spl_probeIconSlotForRow:(NSInteger)row;
// How many wheel events -scrollWheel: has handed to the scroll view as a scroll (not a Ctrl resize): the status trial's hit
// step (P9S-G) counts that a wheel sent to the pill reaches the list's own scroll handling, which a display that's off can't
// show by the scroll itself. Named for C5's release gate.
- (NSUInteger)probeStatusWheelScrolls;
// The list-operations trial's drags (BT3). A drop reads the keyboard for Option, to copy rather than move: this holds it
// down, or up, for the drops the trial drives, until -probeEndDrag gives it back to the keyboard.
- (void)probeSetOptionHeld:(BOOL)held;
// What -mouseDragged: does once past its threshold, with no session and no event: the view dragging, the drag start built
// by -buildDragStart: and installed. nil, with nothing left installed, where it would begin no drag: no indices, or
// nothing to put on a pasteboard.
- (nullable SimPlaylistDragStart *)probeBeginDrag:(NSIndexSet *)indices;
// What the session's end does, but for the pasteboard, which a drag with no session never wrote, and the focus ring's
// pause, which only a draw sees.
- (void)probeEndDrag;
@end
#endif

NS_ASSUME_NONNULL_END
