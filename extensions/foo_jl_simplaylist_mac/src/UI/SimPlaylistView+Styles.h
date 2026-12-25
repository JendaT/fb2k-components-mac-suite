//
//  SimPlaylistView+Styles.h
//  foo_simplaylist_mac
//
//  The view's display style state (p6-design section 2.2): a class extension, imported by SimPlaylistView.mm, whose
//  @implementation synthesizes it, and by the style category files. Apart from the view's own extension, so List's
//  lines stay as they are. Grid's state is one C++ ivar, core/simplaylist/GridViewModel.h's.
//
//  And each style's entry points, the methods SimPlaylistView.mm's one-line guards call (p6-design section 2.2's
//  dispatch table): a named category per style, implemented in its own file (SimPlaylistView+Rows.mm,
//  SimPlaylistView+Grid.mm). Every target that links SimPlaylistView.mm links those files, the links' (K6,
//  SimPlaylistView+Links.mm) and tag editing's (S47, SimPlaylistView+Edit.mm) too: a missing one compiles and links, then
//  fails at run time with an unrecognized selector the first time it is called.
//
//  SDK-free, as the view is: check_sdk_free compiles it through SimPlaylistView.mm.
//

#pragma once

#import "SimPlaylistView.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/GridViewModel.h"
#include "simplaylist/RowsViewModel.h"
#include "../Core/CoreNames.h"

#include <cstdint>
#include <memory>
#include <optional>
#include <vector>

namespace simplaylist {

// One text of a track's row: its cell, which is the text's line across the whole width it may take, and in it the text as
// drawn, a mark before it included. The text is empty for none; the cell too where there is no such row or no room.
struct TextCell {
    NSRect cell = NSZeroRect;
    NSRect text = NSZeroRect;
    NSFont *font = nil;
    NSTextAlignment alignment = NSTextAlignmentLeft;
};

// Album colors (P13 S1, experimental): one List or Rows draw's covers, by group, each looked up once. The wash pass fills it
// before the rows, and the covers pass reads it after them, so a draw with album colors on asks the data source for no
// cover twice. Only while album colors are on: with them off the covers pass looks each up as it always has.
struct GroupCovers {
    NSInteger first = 0;           // the first group's index
    std::vector<NSImage *> images; // one a group from first on; nil for none, or an estimated group
    bool holds(NSInteger group) const {
        return group >= first && group - first < (NSInteger)images.size();
    }
    NSImage *at(NSInteger group) const {
        return holds(group) ? images[(size_t)(group - first)] : nil;
    }
};

}  // namespace simplaylist

@interface SimPlaylistView ()
// Album colors (P13 S1), each only while albumColors is on, in SimPlaylistView.mm for every style:
// - whether the draw's appearance is a dark one, which picks the dark scheme's wash (Core/ArtWashImage.h);
// - the wash band: the cover's wash for that appearance, if it has one, SourceOver, clipped to the band and the dirty rect.
//   With the cover's rect (List and Rows): the band evenly at floorAlpha, then the cover's glow cells (Core/ArtWashImage.h)
//   scaled smoothly to a square 4.5 times the cover's side centred on it, through a round smoothstep mask, at glowAlpha.
//   With NSZeroRect (Grid's open block): one gradient, at topAlpha at the band's top and falling straight to floorAlpha
//   160 points down (or at the band's end, if that's nearer), flat after. Nothing is drawn outside the band;
// - what a cover's arrival redraws while washes are drawn: the visible rect on whole device pixels, as Grid's arrivals
//   always have; and all of the full width outside it marked (ArtColumnMarks.h's outsideViewUpTo): above and below it,
//   as Grid marks it, and in the rows in view left and right of it when List is scrolled sideways.
- (BOOL)drawsDarkAppearance;
- (void)fillWashOfCover:(NSImage *)cover  // may be nil
                   band:(NSRect)band
              coverRect:(NSRect)coverRect  // NSZeroRect for none
              dirtyRect:(NSRect)dirtyRect
                   dark:(BOOL)dark;
- (NSRect)albumColorsRedrawRect;
- (void)albumColorsMarkOutsideView;

// From the settings the view takes, styled as the controller gives them (DisplayStyle.h's styledViewSettings). List until
// a style can draw. Change only through -applySettings:.
@property (nonatomic, assign) simplaylist::DisplayStyle displayStyle;
// grid_tile_size, 0 small to 2 large. Grid's alone, and taken whatever the style.
@property (nonatomic, assign) int64_t gridTileSize;
// Rows' text by playlist index, as the data source's -playlistView:rowsTextForIndex: gives it: filled lazily by the
// Rows draw, never by List's. An NSCache with the column values' count limit (1000, made in commonInit), so it may drop
// a row at any time; -clearFormattedValuesCache empties it with the column values.
@property (nonatomic, strong) NSCache<NSNumber *, NSArray<NSString *> *> *rowsTextCache;
@end

// Grid's state, constructed and destroyed with the view by the main @implementation, which sees this extension.
@interface SimPlaylistView () {
    simplaylist::GridViewModel _grid;
}
@end

// Rows (p6-design Y6, section 2.3), in SimPlaylistView+Rows.mm: what List's methods hand over to while displayStyle is
// Rows. Rows has no geometry of its own: the layout model has Rows' metrics (DisplayStyle.h's styledViewSettings) and
// the styled derive's rows, so row mapping, hit testing, keys, selection and drops are List's.
@interface SimPlaylistView (Rows)
// core/simplaylist/RowsViewModel.h, for the view as it is now.
- (simplaylist::RowsViewModel)rows_model;
// -drawSparseModelInRect:'s draw: the rows the rect meets, each with its group's cover, title over artist and columns.
- (void)rows_drawModelInRect:(NSRect)dirtyRect;
// -prepareArtForDraw's plan: the groups in view and a screen each way, with no group column to gate it.
- (void)rows_prepareArtForDraw;
// -artColumnRectInView and -markArtColumnOutsideView over the covers' cell column: ArtColumnMarks.h's functions with a
// column rowsArtSide + 2 x kArtColumnGap wide. Empty and nothing marked for an ungrouped playlist, which has no covers.
- (NSRect)rows_artColumnRectInView;
- (void)rows_markArtColumnOutsideView;
// One text of a track's row (TextCell) by its place: a shown column's number,
// BrowserLinks::kTitleLinePlace or kArtistLinePlace; and the text without the title's mark.
- (simplaylist::TextCell)rows_cellForIndex:(NSInteger)playlistIndex
                                     place:(int)place
                                      text:(NSString *_Nullable *_Nullable)text;
// Where a track row's title, its mark included (S47), its artist line and a group's heading are drawn, the text alone, and
// the title's and the artist's text (K6's links). Empty for none.
- (NSRect)rows_titleTextRectForIndex:(NSInteger)playlistIndex text:(NSString *_Nullable *_Nullable)title;
- (NSRect)rows_artistTextRectForIndex:(NSInteger)playlistIndex text:(NSString *_Nullable *_Nullable)artist;
- (NSRect)rows_headingTextRectForGroup:(NSInteger)groupIndex;
// rowsColumns, or Duration for its nil.
- (NSArray<ColumnDefinition *> *)rows_shownColumns;
// The shown column, by its index among those, whose slot in that track's row holds x: -1 for the text block and the gaps,
// and for a column the panel has no room for. And where its text is drawn in the slot, the text alone, and the text (K3).
// Empty for none.
- (NSInteger)rows_columnAtX:(CGFloat)x index:(NSInteger)playlistIndex;
- (NSRect)rows_columnTextRectForIndex:(NSInteger)playlistIndex
                               column:(NSInteger)column
                                 text:(NSString *_Nullable *_Nullable)text;
// Where parts of a shown column's text are drawn (S48): UTF-16 ranges in it, a rect each, empty for one that isn't seen.
- (std::vector<NSRect>)rows_columnPartRectsForIndex:(NSInteger)playlistIndex
                                             column:(NSInteger)column
                                             ranges:(const std::vector<NSRange> &)ranges;
#if SIMPLAYLIST_PROBE
// The probe's answers in Rows (Y7; SimPlaylistView.h's OpenPathProbe category says what each is for): each detected
// group's first cell that reaches below the view's top, and a drawn cover's cell across its row's full height.
- (void)rows_probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit;
- (NSRect)rows_probeShownRectOfDrawnArt:(NSRect)rect;
// A track row's icon slot (G1) as the draw takes it, from the row's cached text: empty with no provider, no text cached or
// no room for it.
- (NSRect)rows_spl_probeIconSlotForRow:(NSInteger)row;
// The columns a row has a slot for at the view's width (K3), from the draw's band. 1 for Duration alone, whose slot is
// each row's.
- (NSInteger)rows_probeColumnsDrawn;
#endif
@end

// Grid (p6-design Y9, Y11 and Y12, sections 2.2 to 2.5), in SimPlaylistView+Grid.mm: what List's methods hand over to
// while displayStyle is Grid. The layout model has no header, padding or subgroup rows in Grid (D172), so a model row is
// a playlist index and the row API keeps its meaning. GridViewModel.h says what each does.
@interface SimPlaylistView (Grid)
// The geometry for the view as it is now, built again first if anything it was built from changed.
- (const simplaylist::GridLayout *)grid_layout;
- (simplaylist::GridMetrics)grid_metrics;
// -calculatedContentSize: no width of its own, as the document has the clip's.
- (NSSize)grid_contentSize;
// -yOffsetForRow:, -rectForRow: and -rowAtPoint:, a row being a playlist index. A tile's point gives its group's first
// track; -1 for a gap, the open group's header and an estimated tile.
- (CGFloat)grid_yOffsetForIndex:(NSInteger)index;
- (NSRect)grid_rectForIndex:(NSInteger)index;
- (NSInteger)grid_indexAtPoint:(NSPoint)point;
// -anchorIndex:offset:, the end of -scrollToPlaylistIndex:pixelOffset:, and -clipFrameDidChange: at its top and after it
// sized the document.
- (BOOL)grid_anchorIndex:(NSInteger *)outIndex offset:(double *)outOffset;
- (void)grid_noteAppliedIndex:(NSInteger)index offset:(CGFloat)offset;
- (void)grid_clipFrameWillChange;
- (void)grid_clipFrameChangeEnded;
// -tracksMayHaveChanged's, after the selection's press, and -applyDisplayLayout:'s line after it took the groups. In any
// style.
- (void)grid_tracksMayHaveChanged;
- (void)grid_rowsChanged;
- (void)grid_drawModelInRect:(NSRect)dirtyRect;
- (void)grid_prepareArtForDraw;
- (NSRect)grid_artColumnRectInView;
- (void)grid_markArtColumnOutsideView;
- (CGFloat)grid_windowPointsPerTrack;
// The first line of -mouseDown:, -rightMouseDown: and -keyDown:. YES when it took the event, NO for List's body. After
// -mouseUp:'s, List's body goes on to commit a held click and send a double-click's activateIndex.
- (BOOL)grid_mouseDown:(NSEvent *)event;
- (void)grid_mouseUp:(NSEvent *)event;
- (BOOL)grid_rightMouseDown:(NSEvent *)event;
- (BOOL)grid_keyDown:(NSEvent *)event;
// The track a right-click there is on (K6): an open track, or the first of the tile's or the open header's group; -1 for none.
- (NSInteger)grid_clickedIndexAtPoint:(NSPoint)point;
// The first line of -dropRowForInfo: and -invalidateDropIndicatorAtRow:, which goes by the caret, not the row.
- (NSInteger)grid_dropRowForInfo:(id<NSDraggingInfo>)sender;
- (void)grid_invalidateDropIndicatorAtRow:(NSInteger)row;
#if SIMPLAYLIST_PROBE
// The probe's answers in Grid (Y10, Y11; SimPlaylistView.h's OpenPathProbe category says what each is for).
- (BOOL)grid_probeToggleGroupAt:(NSInteger)playlistIndex;
- (NSInteger)grid_probeGroupStartBeside:(NSInteger)playlistIndex;
- (void)grid_probeRowsInRect:(NSRect)rect first:(NSInteger *)outFirst last:(NSInteger *)outLast;
- (void)grid_probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit;
- (BOOL)grid_probeEstimatedTileInView;
- (NSInteger)grid_probeColumns;
- (NSRect)grid_probeTileRect:(NSInteger)group;
- (BOOL)grid_probeArtWanted:(NSInteger *)outWanted visible:(NSInteger *)outVisible bytes:(uint64_t *)outBytes;
#endif
@end
