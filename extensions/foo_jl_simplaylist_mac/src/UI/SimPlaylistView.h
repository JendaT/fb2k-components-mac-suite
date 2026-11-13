//
//  SimPlaylistView.h
//  foo_simplaylist_mac
//
//  Main playlist view with virtual scrolling
//

#pragma once

#import <Cocoa/Cocoa.h>

#include <vector>

NS_ASSUME_NONNULL_BEGIN

@class ColumnDefinition;
@class RowDecoration;
@class GroupDecoration;
@protocol SimPlaylistViewDelegate;

namespace simplaylist { struct DisplayLayout; struct SimPlaylistSettings; struct HostFileStats; }

// Pasteboard type for internal drag & drop
extern NSPasteboardType const SimPlaylistPasteboardType;

@interface SimPlaylistView : NSView <NSDraggingSource, NSDraggingDestination>

// Delegate for view events
@property (nonatomic, weak, nullable) id<SimPlaylistViewDelegate> delegate;

// Column definitions
@property (nonatomic, strong) NSArray<ColumnDefinition *> *columns;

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

// Formatted column values cache (lazily populated during draw, auto-evicts under memory pressure)
@property (nonatomic, strong) NSCache<NSNumber *, NSArray<NSString *> *> *formattedValuesCache;

// Layout metrics. These and the appearance settings below change only through -applySettings:.
@property (nonatomic, readonly) CGFloat rowHeight;
@property (nonatomic, readonly) CGFloat headerHeight;
@property (nonatomic, readonly) CGFloat albumArtSize;  // Preferred album art size (actual may be smaller)
// What this panel's covers are decoded to, in pixels: the device pixels it draws them at, as far as
// the store has them. See Core/ArtSize.h.
@property (nonatomic, readonly) int artPixels;
// What a cover's arrival has to redraw. Empty if there's no art column in view.
@property (nonatomic, readonly) NSRect artColumnRectInView;
// Marks the art column outside what's in view, which draws nothing until it comes back into view, and then the
// column there and nothing else. See Core/ArtColumnMarks.h. For whatever changes the visible rect, and for an
// answer that can't be in view.
- (void)markArtColumnOutsideView;
// SimPlaylistColumnsController is the one writer: it keeps the header bar and the fit in step.
@property (nonatomic, assign) CGFloat groupColumnWidth;

// State
@property (nonatomic, strong) NSMutableIndexSet *selectedIndices;
@property (nonatomic, assign) NSInteger focusIndex;
@property (nonatomic, assign) NSInteger playingIndex;  // -1 if not playing
@property (nonatomic, assign) NSInteger sourcePlaylistIndex;  // For the drag payload. Changes when tabs move
@property (nonatomic, copy, nullable) NSString *sourcePlaylistRef;  // GUID text. Changes only on a switch
@property (nonatomic, readonly) BOOL isDragging;  // True during active drag operation

// Appearance settings
@property (nonatomic, readonly) BOOL showNowPlayingShading;  // Yellow background for playing row
@property (nonatomic, readonly) NSInteger headerDisplayStyle;  // 0 = above tracks, 1 = album art aligned, 2 = inline, 3 = under album art
@property (nonatomic, readonly) BOOL dimParentheses;  // Dim text inside () and []
@property (nonatomic, readonly) BOOL showGroupDuration;  // Show total duration in group headers
@property (nonatomic, readonly) NSInteger queueDisplayStyle;  // 0 = brackets [1], 1 = accent color
@property (nonatomic, readonly) NSInteger displaySize;  // 0 = compact, 1 = normal, 2 = large
@property (nonatomic, readonly) BOOL glassBackground;  // Transparent mode for glass effect
@property (nonatomic, readonly) NSInteger inlineAlbumSpacing;  // Inline style: empty rows between albums (0-2)

// Row decorator providers (intake doc 04 Part A). Set once by the controller
// at panel init. When NO (zero providers registered — the common case) the
// draw path takes the pre-decorator code path: no delegate calls, no cache
// work, gutter width 0.
@property (nonatomic, assign) BOOL decorationsEnabled;
@property (nonatomic, assign) CGFloat decorationGutterWidth;  // 0 unless a provider exists

// Reload data and redraw
- (void)reloadData;
// The frame part of that alone, with no redraw. Costs a width sum and a compare.
- (void)sizeFrameToContent;

// Everything about the rows at once, then the caches over them, then the frame, once. The
// frame is right when this returns, so a scroll can follow at once.
- (void)applyDisplayLayout:(const simplaylist::DisplayLayout &)layout;

// Selection management
- (void)selectRowAtIndex:(NSInteger)index;
- (void)selectRowAtIndex:(NSInteger)index extendSelection:(BOOL)extend;
- (void)selectAll;
- (void)deselectAll;
- (void)toggleSelectionAtIndex:(NSInteger)index;
// What a playlist index names may have changed: a press held for the mouse coming up, and the click it
// holds, are dropped unless the delegate says its index still has the track pressed. Not for a
// correction: that moves rows, and no track.
- (void)tracksMayHaveChanged;
// The press and the track it holds go: at quit, as a held track is one of the host's handles.
- (void)dropPress;

// Focus management
- (void)setFocusIndex:(NSInteger)index;
- (void)moveFocusBy:(NSInteger)delta extendSelection:(BOOL)extend;
- (void)scrollRowToVisible:(NSInteger)row;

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

// Clear cached data (call when playlist changes)
- (void)clearFormattedValuesCache;

// Says which groups' art it needs now rather than at the next draw, for when what's in view has
// changed. Does nothing until it's in a window.
- (void)prepareArt;

// Update playing state
- (void)setPlayingIndex:(NSInteger)index;

// Takes everything it holds from the snapshot and redraws. Not the group column width,
// which has its own writer (above). It doesn't size itself: if the rows move,
// -applyDisplayLayout: follows, and that sizes once, with everything in.
- (void)applySettings:(const simplaylist::SimPlaylistSettings &)settings;

@end

@protocol SimPlaylistViewDelegate <NSObject>

@optional
// Called when selection changes
- (void)playlistView:(SimPlaylistView *)view selectionDidChange:(NSIndexSet *)selectedIndices;

// Called when user double-clicks a row: the row the second press's track is at now, which a correction
// with the mouse down can have moved.
- (void)playlistView:(SimPlaylistView *)view didDoubleClickRow:(NSInteger)row;

// What a press holds to know its track again after the playlist changes, compared with isEqual:. nil if
// there's none at that index, or the rows on screen aren't the active playlist's.
- (nullable id)playlistView:(SimPlaylistView *)view trackAtPlaylistIndex:(NSInteger)playlistIndex;

// Called when user right-clicks for context menu
- (void)playlistView:(SimPlaylistView *)view requestContextMenuForRows:(NSIndexSet *)rows atPoint:(NSPoint)point;

// Called when user presses delete key
- (void)playlistViewDidRequestRemoveSelection:(SimPlaylistView *)view;

// Called when user presses Q to queue selected tracks
- (void)playlistView:(SimPlaylistView *)view didRequestQueueTracks:(NSIndexSet *)playlistIndices;

// Album art for a group, from memory: the image, the placeholder while it's coming, or nil if there's none.
- (nullable NSImage *)playlistView:(SimPlaylistView *)view albumArtForGroupAtPlaylistIndex:(NSInteger)playlistIndex;

// Which groups' art this view needs. Called in every draw before any art is looked up, so the same
// numbers come round often. groups is what's in view plus a screen each way, visibleGroups the part in
// view, both empty if it draws no art. Detected groups only, so visibleGroups may be empty with groups not.
// It's always inside groups. layoutGeneration moves on with every reload of the layout.
- (void)playlistView:(SimPlaylistView *)view
    prepareArtForGroupRange:(NSRange)groups
          visibleGroupRange:(NSRange)visibleGroups
           layoutGeneration:(uint64_t)layoutGeneration;

// Called when group column width changes (Ctrl+scroll resize)
- (void)playlistView:(SimPlaylistView *)view didChangeGroupColumnWidth:(CGFloat)newWidth;

// Drag & drop - capture what a drag carries, at drag start. Opaque to the view,
// which keeps it for the length of the drag and never archives it. nil is
// allowed: the drag then behaves like a payload from another process.
- (nullable id)playlistView:(SimPlaylistView *)view dragSnapshotForPlaylistIndices:(NSIndexSet *)indices;

// Drag & drop - a drop whose drag began in a SimPlaylist view in this process,
// in this playlist or another. snapshot is what the source view's delegate
// returned at drag start.
// operation: NSDragOperationMove moves, NSDragOperationCopy leaves the source unchanged
- (void)playlistView:(SimPlaylistView *)view didReceiveLocalDrag:(id)snapshot atRow:(NSInteger)row operation:(NSDragOperation)operation;

// Drag & drop - paths from a payload with no snapshot, such as another process's.
// Copy only: its indices name that process's playlists.
- (void)playlistView:(SimPlaylistView *)view didReceiveDroppedPaths:(NSArray<NSString *> *)paths atRow:(NSInteger)row;

// Drag & drop - import files from Finder
- (void)playlistView:(SimPlaylistView *)view didReceiveDroppedURLs:(NSArray<NSURL *> *)urls atRow:(NSInteger)row;

// Drag & drop - URLs whose order the source chose (TIDAL browser drags):
// inserted as given, not sorted like a Finder drop
- (void)playlistView:(SimPlaylistView *)view didReceiveOrderedURLs:(NSArray<NSURL *> *)urls atRow:(NSInteger)row;

// Drag & drop - foobar2000 native locations (paths and subsongs are parallel arrays)
- (void)playlistView:(SimPlaylistView *)view didReceiveDroppedLocations:(NSArray<NSString *> *)paths subsongs:(NSArray<NSNumber *> *)subsongs atRow:(NSInteger)row;

// Get file paths for playlist indices (for drag data capture). With stats, also what the host keeps in memory for each
// one's file, its size and modification time, in the same order, for a drag's promise read with no resolver answer.
- (nullable NSArray<NSString *> *)playlistView:(SimPlaylistView *)view
                   filePathsForPlaylistIndices:(NSIndexSet *)indices
                                     hostStats:(std::vector<simplaylist::HostFileStats> *_Nullable)stats;

// Lazy column value formatting - called when drawing track rows with nil columnValues
- (nullable NSArray<NSString *> *)playlistView:(SimPlaylistView *)view columnValuesForPlaylistIndex:(NSInteger)playlistIndex;

// Row decorator providers (only called when decorationsEnabled is YES).
// Synchronous cache-only lookup for a visible row; nil = no decoration.
- (nullable RowDecoration *)playlistView:(SimPlaylistView *)view rowDecorationForPlaylistIndex:(NSInteger)playlistIndex;

// Synchronous cache-only lookup for a group header badge; nil = none.
- (nullable GroupDecoration *)playlistView:(SimPlaylistView *)view groupDecorationForGroupIndex:(NSInteger)groupIndex;

// Called once per draw with the visible row range + overscan so the delegate
// can batch-query providers off-main for uncached items and invalidate later.
- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForRowRange:(NSRange)rowRange;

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
// The shots render at 2x whatever the display, so the art has to be decoded for that and not for the
// window's scale. 0 is the window's.
- (void)probeSetArtScale:(CGFloat)scale;
// Moves on with every reload of the layout.
- (uint64_t)probeLayoutGeneration;
// Each detected group with rows in view, and where its cover goes, in or out of view.
- (void)probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit;
- (BOOL)probeIsRowPadding:(NSInteger)row;
// The decoration a draw of that track's row, or that group's header, takes now, from where the draw takes it. nil for none
// yet. Whether decorations are on is the caller's to ask, as the draw asks it first.
- (nullable RowDecoration *)probeRowDecorationAt:(NSInteger)playlistIndex;
- (nullable GroupDecoration *)probeGroupDecorationAt:(NSInteger)groupIndex;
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
