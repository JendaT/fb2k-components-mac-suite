//
//  SimPlaylistView+Styles.h
//  foo_simplaylist_mac
//
//  The view's display style state (p6-design section 2.2): a class extension, imported by SimPlaylistView.mm, whose
//  @implementation synthesizes it, and by the style category files. Apart from the view's own extension, so List's
//  lines stay as they are. Grid's state is one C++ struct ivar, GridViewState, which the main @implementation constructs
//  and destroys with the view and the Grid file reads and writes.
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
#include "simplaylist/GridLayout.h"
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

// The Grid style's state in the view (p6-design sections 2.2 and 2.4). Plain data, read and written only by
// SimPlaylistView+Grid.mm and SimPlaylistView.mm's one-line guards, which test clipDepth, close the open group on a
// playlist switch and check it at a push, and drop the tile press where List's press goes (a playlist switch, a change
// that took List's press, -dropPress) and the hint with its track at quit (-dropPress too), and the probe category's
// readout of the open group.
struct GridViewState {
    // The geometry, built lazily for what it was built from (built*): a change in the layout generation, the clip's
    // width, the tile size, the display size, the row height or the open group builds it again at its next use.
    std::optional<GridLayout> layout;
    uint64_t builtGeneration = 0;
    double builtWidth = 0;
    int64_t builtTileSize = 0;
    int64_t builtDisplaySize = 0;
    double builtRowHeight = 0;
    int64_t builtOpenStart = -1;
    // The group starts as GridLayout takes them, copied from the layout model once per layout generation: a build for a
    // width or the open group copies nothing.
    std::shared_ptr<const std::vector<int64_t>> starts;
    uint64_t startsGeneration = 0;
    // The open group, by its first track; -1 for none (Y11, section 2.4). A plain click on a tile or Cmd+Down opens one,
    // a click on its tile again, Cmd+Up or Escape closes it. Kept in any style, so a switch to List or Rows and back
    // finds it open; kept by a push while a detected group still starts there and that index still gives openTrack,
    // else closed; closed on a playlist switch. An edit moves no index, so one that takes the group away, or puts
    // tracks in or takes them out before it, leaves another group's first track, or none, at openStart: that closes it,
    // and never opens the group that's there now. A correction changes no track, so it keeps it while a group starts
    // there.
    int64_t openStart = -1;
    // The delegate's track at openStart when it opened (-trackAtPlaylistIndex:), nil for none or if the delegate gave
    // none, which the next push then closes. One of the host's handles: let go of at quit (-dropPress) and on a switch.
    id openTrack = nil;
    // A plain single click's press on a tile, by its group's first track, -1 for none: the mouse coming up with no drag
    // opens or closes that group. Dropped with List's press (the same index), and on a playlist switch.
    int64_t pressedTileStart = -1;
    // That press found its group all selected with more selected besides, and kept the selection, so a drag carries all
    // of it: the mouse coming up with no drag selects the group alone (List's rule for a track in a multi-selection).
    // Read only while pressedTileStart is 0 or more; set and cleared by the press and the mouse coming up.
    bool tileClickHeld = false;
    // The group that mouse-up opened or closed, by its first track, -1 for none: a double-click's second press goes to
    // that tile wherever the open moved it, so it plays the group the first press was on (D167), and opens it again if
    // the first click closed it. Dropped on a playlist switch and whenever the tracks may have changed, as an index alone
    // may name another group then.
    int64_t toggledTileStart = -1;
    // Whether a focus at the open group's first track is on its tile (true) or on its first row (false). A focus
    // anywhere else needs no flag: in a closed group it's on the tile, at another track of the open group on its row.
    bool focusOnTile = true;
    // The anchor hint (section 2.4): the last -scrollToPlaylistIndex:pixelOffset: in Grid, which a capture gives back
    // while the viewport's top, the width, the open group and its item's top are as it left them, so a switch away and
    // back with no scroll is exact, and a correction that re-flows the tile rows (captured before its push, applied
    // after) keeps the anchored track at its place. Not the layout generation: a reload moves it on with nothing moved
    // (the open's last, after the restore), and a push that moves the item shows in its top. A change of the tracks
    // (-grid_tracksMayHaveChanged) keeps it only while its index still gives the track it gave when it was taken, so an
    // edit with nothing applied after it can't leave it on another track at the same place. At quit -dropPress drops it and
    // lets go of its track, one of the host's handles, which mustn't outlive on_quit.
    struct Hint {
        bool valid = false;
        int64_t index = -1;
        double offset = 0;
        double top = 0;
        double width = 0;
        int64_t openGroup = -1;
        double itemTop = 0;
        id track = nil;  // the delegate's track at index when taken (-trackAtPlaylistIndex:), nil for none
    } hint;
    // A change of the clip's frame (section 2.4): how deep the calls are (a scroller showing or hiding changes the clip
    // again inside the first), and what the outermost captured with the layout still built for the old width.
    int clipDepth = 0;
    bool clipAnchored = false;
    bool clipFromHint = false;
    GridAnchor clipAnchor;
    int64_t clipColumns = 0;
    // The drop caret (Y12, D181) as -grid_dropRowForInfo: last placed it, the rect the draw fills while the view's
    // dropTargetRow is 0 or more: a line between tiles, or a bar between rows. A row alone doesn't say where the caret is
    // (before a row's first tile and after the row above's last are one insertion row), so the draw and the redraws go by
    // this, not by the row. Empty before any drag.
    NSRect dropCaret = NSZeroRect;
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
    simplaylist::GridViewState _grid;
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
// a playlist index and the row API keeps its meaning; GridLayout.h gives the pixels.
@interface SimPlaylistView (Grid)
// The geometry for the view as it is now, built again first if anything it was built from changed.
- (const simplaylist::GridLayout *)grid_layout;
// What GridLayout takes for the tile size, display size and row height: DisplayStyle.h's Grid constants, and a caption
// two lines of the caption's font tall.
- (simplaylist::GridMetrics)grid_metrics;
// -calculatedContentSize: no width of its own (the document is the clip's width), GridLayout's height.
- (NSSize)grid_contentSize;
// -yOffsetForRow:, -rectForRow: and -rowAtPoint:, a row being a playlist index: a track's item top and rect (its tile's
// column of its tile row, or its own row with no groups), and what a point hits: a detected tile's first track, a track
// row, or -1 for a gap, a caption gap, a margin or an estimated tile.
- (CGFloat)grid_yOffsetForIndex:(NSInteger)index;
- (NSRect)grid_rectForIndex:(NSInteger)index;
- (NSInteger)grid_indexAtPoint:(NSPoint)point;
// -anchorIndex:offset: (D177, section 2.4): the hint while it holds, else the first item whose top is at or below the
// viewport's top, at an offset of 0 or less.
- (BOOL)grid_anchorIndex:(NSInteger *)outIndex offset:(double *)outOffset;
// The end of -scrollToPlaylistIndex:pixelOffset:, which scrolled: the hint, for the place the viewport then shows.
- (void)grid_noteAppliedIndex:(NSInteger)index offset:(CGFloat)offset;
// -tracksMayHaveChanged's (an open's start, an edit's end): the hint goes unless its index still gives its track, which
// the delegate gives as for a press. At a switch it gives none, so a switch's outgoing capture is GridLayout's own.
- (void)grid_tracksMayHaveChanged;
// -clipFrameDidChange:, at its top and after it sized the document (section 2.4): the outermost call captures the anchor
// with the layout built for the old width, and once the document has its new size scrolls the anchor's item back to its
// screen y if the column count changed.
- (void)grid_clipFrameWillChange;
- (void)grid_clipFrameChangeEnded;
// -drawSparseModelInRect:'s draw: the tiles the rect meets, or with no groups every track as a List row.
- (void)grid_drawModelInRect:(NSRect)dirtyRect;
// -prepareArtForDraw's plan: GridLayout::artGroupWindow, half a screen each way within 48 MiB (D175), and with album
// colors the open group while its block is in reach.
- (void)grid_prepareArtForDraw;
// -artColumnRectInView and -markArtColumnOutsideView: covers are across the width, so the visible rect, and outside it
// the full width above and below, on whole device pixels. Empty and nothing marked with no groups, which have no covers.
- (NSRect)grid_artColumnRectInView;
- (void)grid_markArtColumnOutsideView;
// -windowPointsPerTrack in Grid (D178): GridLayout::pointsPerTrack at 8 tracks a tile for the clip's width, never so few
// that the detection window reads more than 1,024 tracks after its target (windowTracksAfter). The cap is on those: the
// window also reads the 64 before the target (kWindowTracksBefore) and goes out to whole groups at both ends.
- (CGFloat)grid_windowPointsPerTrack;
// Input (Y11, sections 2.2 and 2.3, D167). -mouseDown:'s first line: a press on a detected tile selects its group by
// List's group click (Cmd toggles, Shift extends) and holds its first track for a double-click, whose second press opens
// the group again if the first click closed it; a plain single press on a tile whose group is all selected, with more
// selected besides, keeps the selection for a drag, as List's press on a track in a multi-selection does; on the open
// group's header it selects the group; on an estimated tile it takes the press and selects nothing. YES when it took
// the press; NO for an open row, a gap, a Ctrl+click and a playlist with no groups, which List's body takes.
- (BOOL)grid_mouseDown:(NSEvent *)event;
// -mouseUp:'s first line, which returns nothing: a plain single click on a tile, with no drag, selects its group alone
// if its press kept the selection, then opens it or closes it if it's the open one. List's body goes on to commit a
// held click and send a double-click's activateIndex.
- (void)grid_mouseUp:(NSEvent *)event;
// -rightMouseDown:'s first line: on a detected tile, its group selected unless all of it is, then the delegate's menu
// for the selection. NO anywhere else, for List's body.
- (BOOL)grid_rightMouseDown:(NSEvent *)event;
// The track a right-click there is on (K6): an open track, or the first of the tile's or the open header's group; -1 for none.
- (NSInteger)grid_clickedIndexAtPoint:(NSPoint)point;
// -keyDown:'s first line: the arrows, Page Up and Down, Home and End move between tiles and through the open group's
// tracks (GridLayout::moveFocus), Cmd+Down opens the focused group, Cmd+Up and Escape close the open one. A detected tile
// selects its group (Shift: whole detected groups from the anchor's); an estimated one takes the focus and leaves the
// selection, as the mouse can't select it. YES for those keys, whatever they moved; NO for any other key and with no
// groups, for List's switch.
- (BOOL)grid_keyDown:(NSEvent *)event;
// -applyDisplayLayout:'s line after it took the groups (section 2.4): the open group stays open while a detected group
// still starts at its first track and that index still gives the track it opened on (the delegate's, as for a press),
// else it closes. In any style.
- (void)grid_keepOpenGroupAcrossPush;
// Drops (Y12, D181). -dropRowForInfo:'s first line: the insertion row GridLayout::dropTarget gives for the pointer, a row
// being a playlist index: in a gap between tiles the next group's start, in the open group's block the boundary between
// its tracks nearest the pointer, past the last tile the row count (the end, which -insertionPlaylistIndexForDropRow:
// gives as -1), and over an estimated tile the nearest real boundary. It keeps the caret's rect, and while a caret shows
// asks a redraw where it was and where it goes when that moves, as it can with the row unchanged.
// -invalidateDropIndicatorAtRow:'s first line: for a row of 0 or more, a redraw around the caret's rect. With no groups
// the rows' nearest boundary and a bar across the width, as List's.
- (NSInteger)grid_dropRowForInfo:(id<NSDraggingInfo>)sender;
- (void)grid_invalidateDropIndicatorAtRow:(NSInteger)row;
#if SIMPLAYLIST_PROBE
// The probe's open group (Y11; SimPlaylistView.h's OpenPathProbe category says what each is for): a tile's click on the
// track's group, and a detected group beside the track's in its tile row.
- (BOOL)grid_probeToggleGroupAt:(NSInteger)playlistIndex;
- (NSInteger)grid_probeGroupStartBeside:(NSInteger)playlistIndex;
// The probe's answers in Grid (Y10; SimPlaylistView.h's OpenPathProbe category says what each is for). The rows a rect
// covers: the playlist indices of the tiles of the tile rows it crosses and of the open group's tracks it meets, first to
// last; with no groups, its track rows as List takes them. Each detected tile of the tile rows the visible rect crosses,
// with its cover's rect as the draw puts it down. Whether one of those tiles is estimated. The column count, 0 with no
// groups; a tile's rect, cover and caption, empty for no such group. And the art window the plan is given, as
// -grid_prepareArtForDraw takes it: NO with no groups or nothing in view.
- (void)grid_probeRowsInRect:(NSRect)rect first:(NSInteger *)outFirst last:(NSInteger *)outLast;
- (void)grid_probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit;
- (BOOL)grid_probeEstimatedTileInView;
- (NSInteger)grid_probeColumns;
- (NSRect)grid_probeTileRect:(NSInteger)group;
- (BOOL)grid_probeArtWanted:(NSInteger *)outWanted visible:(NSInteger *)outVisible bytes:(uint64_t *)outBytes;
#endif
@end
