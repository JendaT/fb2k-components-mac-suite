//
//  SimPlaylistView+Grid.mm
//  foo_simplaylist_mac
//
//  The Grid style (prototype; p6-design Y9, Y11 and Y12 with sections 2.2 to 2.5): a tile per group, its cover over a
//  two-line caption, and under the open group's row of tiles its tracks. core/simplaylist/GridViewModel.h has the state,
//  the viewport's anchor and the input, GridPaintRules.h what is painted where; here is what they need of the view, and the
//  drawing. SimPlaylistView.mm hands each geometry, viewport, input, art and draw entry point here with a one-line guard
//  while displayStyle is Grid.
//
//  - A model row is a playlist index, so every user of the row API (the selection, the decorations, the controller's focus
//    echo, double-click and Return, the drop's insertion index) works unchanged.
//  - Covers (D174): the group's, through albumArtForGroupAtIndex: with the group's first index, looked up only for a
//    detected tile whose cover the rect meets.
//  - The caption: the group header's text with its duration and badge (headerAttributedStringForGroup:titleAttrs:). The
//    badge is the decoration cache's, which the draw fills through prepareDecorationsForGroupRange:, as Grid's model has no
//    header rows for the row ranges to name.
//
//  SDK-free, as the view is: check_sdk_free compiles this file plain and as the probe build. Every target that links
//  SimPlaylistView.mm links this file too (see SimPlaylistView+Styles.h).
//

#import "SimPlaylistView.h"
#import "SimPlaylistView+Styles.h"
#import "SimPlaylistView+ListParts.h"
#import "SimPlaylistViewDrawing.h"
#include "simplaylist/GridPaintRules.h"
#include "simplaylist/ListGeometry.h"
#include "../Core/CoreNames.h"
#import "../Core/GroupLists.h"
#include "../Core/OpenPathTimers.h"
#import "../Core/PlaylistLayoutModel.h"
#import "../Core/PlaylistSelectionModel.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif
#import "../../../../shared/UIStyles.h"

#include <array>
#include <cstdint>
#include <functional>
#include <optional>
#include <vector>

namespace {

namespace drawing = simplaylist::drawing;
using simplaylist::GridBlock;
using simplaylist::GridDraw;
using simplaylist::GridLayout;
using simplaylist::GridTile;

// What the model asks of the view, for one call.
class ViewHost final : public simplaylist::GridHost {
public:
    explicit ViewHost(SimPlaylistView *view) : view_(view) {}

    const simplaylist::LayoutModel &rows() const override { return view_.layout.model; }
    uint64_t generation() const override { return view_.layoutGeneration; }
    double width() const override {
        NSScrollView *scrollView = view_.enclosingScrollView;
        return NSWidth(scrollView ? scrollView.contentView.bounds : view_.bounds);
    }
    simplaylist::GridMetrics metrics() const override { return [view_ grid_metrics]; }
    std::optional<Viewport> viewport() const override {
        NSScrollView *scrollView = view_.enclosingScrollView;
        if (!scrollView) return std::nullopt;
        const NSRect visible = scrollView.contentView.bounds;
        return Viewport{NSMinY(visible), NSHeight(visible)};
    }
    simplaylist::PressedTrackPtr trackAt(int64_t index) const override {
        return simplaylist::pressedTrack([view_ trackAtPlaylistIndex:(NSInteger)index]);
    }

    const simplaylist::SelectionModel &selection() const override { return view_.selection.model; }
    void changeSelection(const std::function<void(simplaylist::SelectionModel &)> &change) override { [view_.selection change:change]; }
    void selectionChanged() override { [view_ notifySelectionChanged]; }
    void takesPress() override { [view_ setIsDragging:NO]; }

    void resizeDocument() override { [view_ updateDocumentSize]; }
    void scrollTo(double top) override { [view_ scrollViewportToY:top]; }
    void reveal(const jl::Rect &item) override { [view_ scrollRectToVisible:jl::cg(item)]; }
    void redraw() override { [view_ setNeedsDisplay:YES]; }
    void redraw(const jl::Rect &area) override { [view_ setNeedsDisplayInRect:jl::cg(area)]; }

private:
    __unsafe_unretained SimPlaylistView *view_;
};

// As the text system lays out a line of the caption's font. Fonts don't change, so once per size; the draw and the
// geometry are main-thread only.
CGFloat captionLineHeight(NSInteger displaySize) {
    const int slot = displaySize == 0 ? 0 : displaySize == 2 ? 2 : 1;
    static CGFloat heights[3] = {0, 0, 0};
    if (heights[slot] == 0) {
        NSLayoutManager *manager = [[NSLayoutManager alloc] init];
        heights[slot] = simplaylist::gridCaptionLine([manager defaultLineHeightForFont:drawing::albumFont(slot)]);
    }
    return heights[slot];
}

// Immutable, one for the process: the caption wraps at words, and the draw cuts its last line short.
NSParagraphStyle *captionParagraphStyle() {
    static NSParagraphStyle *style;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableParagraphStyle *mutableStyle = [[NSMutableParagraphStyle alloc] init];
        mutableStyle.lineBreakMode = NSLineBreakByWordWrapping;
        mutableStyle.alignment = NSTextAlignmentLeft;
        style = [mutableStyle copy];
    });
    return style;
}

NSBezierPath *trianglePath(const std::array<jl::Point, 3> &points) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint:jl::cg(points[0])];
    [path lineToPoint:jl::cg(points[1])];
    [path lineToPoint:jl::cg(points[2])];
    [path closePath];
    return path;
}

void drawPlayBadge(const simplaylist::GridBadge &badge) {
    [fb2k_ui::accentColor() setFill];
    [[NSBezierPath bezierPathWithOvalInRect:jl::cg(badge.disc)] fill];
    [[NSColor whiteColor] setFill];
    [trianglePath(badge.triangle) fill];
}

// The echo's (W17, D225), in outline, over a dark wash so it reads on any cover.
void drawEchoBadge(const simplaylist::GridBadge &badge) {
    const CGFloat ring = simplaylist::kEchoRingWidth;
    NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(jl::cg(badge.disc), ring / 2, ring / 2)];
    [[NSColor colorWithWhite:0 alpha:simplaylist::kEchoDiscAlpha] setFill];
    [circle fill];
    [fb2k_ui::accentColor() setStroke];
    circle.lineWidth = ring;
    [circle stroke];
    NSBezierPath *triangle = trianglePath(badge.triangle);
    triangle.lineWidth = simplaylist::kEchoTriangleWidth;
    triangle.lineJoinStyle = NSLineJoinStyleRound;
    [[NSColor whiteColor] setStroke];
    [triangle stroke];
}

NSRange rowRange(const simplaylist::RowSpan &rows) {
    return NSMakeRange((NSUInteger)rows.first, (NSUInteger)(rows.last - rows.first + 1));
}

NSRange groupRange(const simplaylist::GridGroupRange &groups) {
    return NSMakeRange((NSUInteger)groups.begin, (NSUInteger)groups.length());
}

}  // namespace

@implementation SimPlaylistView (Grid)

#pragma mark - Geometry

- (simplaylist::GridMetrics)grid_metrics {
    return simplaylist::gridMetrics(self.gridTileSize, self.rowHeight, captionLineHeight(self.displaySize));
}

- (const simplaylist::GridLayout *)grid_layout {
    return &_grid.layout(ViewHost(self));
}

- (NSSize)grid_contentSize {
    return NSMakeSize(0, [self grid_layout]->totalHeight());
}

- (CGFloat)grid_yOffsetForIndex:(NSInteger)index {
    return [self grid_layout]->yOfIndex(index);
}

- (NSRect)grid_rectForIndex:(NSInteger)index {
    const GridLayout *grid = [self grid_layout];
    if (index < 0 || index >= grid->itemCount()) return NSZeroRect;
    return jl::cg(simplaylist::jlRect(grid->itemRectOfIndex(index)));
}

- (NSInteger)grid_indexAtPoint:(NSPoint)point {
    const simplaylist::GridHit hit = [self grid_layout]->hitTest(point.x, point.y);
    const bool item = hit.kind == simplaylist::GridHit::Tile || hit.kind == simplaylist::GridHit::Track;
    return item ? (NSInteger)hit.index : -1;
}

- (NSInteger)grid_clickedIndexAtPoint:(NSPoint)point {
    return (NSInteger)[self grid_layout]->hitTest(point.x, point.y).index;
}

- (CGFloat)grid_windowPointsPerTrack {
    return simplaylist::gridPointsPerTrack(ViewHost(self).width(), [self grid_metrics], self.viewportHeight,
                                           NSHeight(NSScreen.mainScreen.frame));
}

#pragma mark - The viewport and the playlist

- (BOOL)grid_anchorIndex:(NSInteger *)outIndex offset:(double *)outOffset {
    const std::optional<simplaylist::GridAnchor> anchor = _grid.anchor(ViewHost(self));
    if (!anchor) return NO;
    *outIndex = (NSInteger)anchor->index;
    *outOffset = anchor->offset;
    return YES;
}

- (void)grid_noteAppliedIndex:(NSInteger)index offset:(CGFloat)offset {
    _grid.anchorApplied(ViewHost(self), index, offset);
}

- (void)grid_clipFrameWillChange {
    _grid.widthWillChange(ViewHost(self));
}

- (void)grid_clipFrameChangeEnded {
    if (self.displayStyle != simplaylist::kDisplayStyleGrid) _grid.dropWidthAnchor();
    ViewHost host(self);
    _grid.widthChanged(host);
}

- (void)grid_tracksMayHaveChanged {
    _grid.tracksMayHaveChanged(ViewHost(self));
}

- (void)grid_rowsChanged {
    _grid.rowsChanged(ViewHost(self));
}

#pragma mark - Art

- (void)grid_prepareArtForDraw {
    id<SimPlaylistViewDataSource> dataSource = self.dataSource;
    if (!dataSource) return;
    const std::optional<simplaylist::GridArtWindow> window =
        simplaylist::gridArtWanted(*[self grid_layout], jl::rect([self visibleRect]), self.artPixels, self.albumColors);
    if (!window) return;
    [dataSource playlistView:self
        prepareArtForGroupRange:groupRange(window->wanted)
              visibleGroupRange:groupRange(window->visible)
               layoutGeneration:self.layoutGeneration];
}

- (NSRect)grid_artColumnRectInView {
    return jl::cg(simplaylist::gridArtRedraw(*[self grid_layout], jl::rect([self visibleRect]), [self artScale]));
}

- (void)grid_markArtColumnOutsideView {
    if ([self grid_layout]->groupCount() == 0) return;
    SPL_BEGIN(art_mark);
    const std::vector<jl::Rect> outside = simplaylist::gridArtOutside(*[self grid_layout], jl::rect([self visibleRect]),
                                                                      jl::size(self.bounds.size), [self artScale]);
    for (const jl::Rect &rect : outside) [self setNeedsDisplayInRect:jl::cg(rect)];
    SPL_END(art_mark, (int)outside.size());
}

#pragma mark - Drawing

- (void)grid_drawModelInRect:(NSRect)dirtyRect {
    const GridLayout &grid = *[self grid_layout];
    if (grid.groupCount() == 0) {
        [self grid_drawRowsInRect:dirtyRect];
        return;
    }
    const GridDraw draw(grid, [self artScale], jl::rect(dirtyRect));
    if (self.decorationsEnabled) {
        const simplaylist::GridGroupRange ahead = draw.albumsAhead();
        if (!ahead.empty()) [self.dataSource playlistView:self prepareDecorationsForGroupRange:groupRange(ahead)];
    }

    NSIndexSet *findMatches = self.findMatches;
    simplaylist::GridMarks marks{.selected = self.selection.model.selected(),
                                 .currentMatch = self.findCurrentIndex,
                                 .playing = self.playingIndex,
                                 .echo = self.echoIndex};
    if (findMatches.count > 0) {
        marks.anyMatch = [findMatches](simplaylist::IndexRange tracks) {
            return [findMatches intersectsIndexesInRange:simplaylist::nsRange(tracks)] == YES;
        };
    }
    const std::vector<GridTile> tiles = draw.tiles(marks);

    SPL_BEGIN(draw_art);
    for (const GridTile &tile : tiles) {
        if (tile.drawsCover) [self grid_drawCoverOf:tile];
    }
    SPL_END(draw_art);

    NSArray<NSString *> *headers = self.groupHeaders;
    NSDictionary *captionAttributes = nil;  // made for the first caption the rect meets
    for (const GridTile &tile : tiles) {
        if (tile.selection) {
            [fb2k_ui::accentColor() setStroke];
            [drawing::pathOf(*tile.selection) stroke];
        }
        if (tile.match) drawing::ringFindMatch(jl::cg(tile.cover), tile.currentMatch);
        if (tile.badge == GridTile::Badge::Playing) drawPlayBadge(simplaylist::gridBadge(tile.cover));
        if (tile.badge == GridTile::Badge::Echo) drawEchoBadge(simplaylist::gridBadge(tile.cover));
        if (!tile.caption || tile.group >= (int64_t)headers.count) continue;
        if (!captionAttributes) {
            captionAttributes = @{
                NSFontAttributeName: drawing::albumFont(self.displaySize),
                NSForegroundColorAttributeName: fb2k_ui::textColor(),
                NSParagraphStyleAttributeName: captionParagraphStyle()
            };
        }
        NSAttributedString *text = [self headerAttributedStringForGroup:(NSInteger)tile.group titleAttrs:captionAttributes];
        [text drawWithRect:jl::cg(*tile.caption)
                   options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
                   context:nil];
    }

    if (const std::optional<GridBlock> block = draw.block()) [self grid_drawOpenBlock:*block inRect:dirtyRect];

    if ([self grid_showsFocus]) {
        const NSInteger index = self.focusIndex;
        const GridDraw::Focus focus = draw.focus(index, _grid.focusOnTile(grid, index));
        if (focus.row) [self drawFocusRingForRect:jl::cg(*focus.row)];
        if (focus.tile) {
            [drawing::inkColor(simplaylist::focusInk(false), nil) setStroke];
            [drawing::pathOf(*focus.tile) stroke];
        }
    }
    [self grid_drawDropCaret];
}

// Not while dragging or over a drop.
- (BOOL)grid_showsFocus {
    return !self.isDragging && self.dropTargetRow < 0 && !self.suppressFocusRing && self.window.firstResponder == self;
}

- (void)grid_drawCoverOf:(const GridTile &)tile {
    if (tile.estimated) {
        [fb2k_ui::separatorColor() setStroke];
        [drawing::pathOf(simplaylist::gridTileOutline(tile.cover)) stroke];
        return;
    }
    const NSRect artRect = jl::cg(tile.cover);
    NSImage *image = [self.dataSource playlistView:self albumArtForGroupAtIndex:(NSInteger)tile.start];
    SPL_NOTE_ART(image);
    SPL_NOTE_ART_RECT(self, (NSInteger)tile.group, artRect, image);
    if (image) {
        drawing::drawCover(image, artRect, [self artScale],
                           simplaylist::gridCoverHasSheen(self.glassFinish, simplaylist::gridCoverSide(self.gridTileSize)));
    } else {
        [self drawAlbumArtPlaceholderInRect:artRect];
    }
}

- (void)grid_drawOpenBlock:(const GridBlock &)block inRect:(NSRect)dirtyRect {
    if (!self.glassBackground) {
        [fb2k_ui::alternateRowColor() setFill];
        NSRectFill(jl::cg(block.fill));
    }
    if (self.albumColors) {
        NSImage *cover = [self.dataSource playlistView:self albumArtForGroupAtIndex:(NSInteger)block.start];
        [self fillWashOfCover:cover band:jl::cg(block.box) coverRect:NSZeroRect dirtyRect:dirtyRect dark:[self drawsDarkAppearance]];
    }
    if (block.pointer) {
        [fb2k_ui::accentColor() setFill];
        [trianglePath(*block.pointer) fill];
    }
    if (block.heading && block.group < (int64_t)self.groupHeaders.count) {
        NSDictionary *attrs = @{NSFontAttributeName: drawing::albumFont(self.displaySize),
                                NSForegroundColorAttributeName: fb2k_ui::textColor()};
        drawing::drawHeading([self headerAttributedStringForGroup:(NSInteger)block.group titleAttrs:attrs],
                             jl::cg(*block.heading), simplaylist::gridHeadingLeft(self.decorationGutterWidth), true,
                             [self artScale]);
    }
    if (block.tracks.last >= block.tracks.first) [self grid_drawTracks:block.tracks ahead:block.ahead];
}

- (void)grid_drawTracks:(simplaylist::RowSpan)tracks ahead:(simplaylist::RowSpan)ahead {
    if (self.decorationsEnabled) [self.dataSource playlistView:self prepareDecorationsForRowRange:rowRange(ahead)];
    for (int64_t index = tracks.first; index <= tracks.last; index++) {
        [self drawSparseRow:(NSInteger)index inRect:[self rectForRow:(NSInteger)index]];
    }
}

// No groups: every track as a List row across the width.
- (void)grid_drawRowsInRect:(NSRect)dirtyRect {
    const simplaylist::ListGeometry list(self.layout.model, {});
    const simplaylist::RowSpan rows = list.rowsIn(NSMinY(dirtyRect), NSMaxY(dirtyRect));
    [self grid_drawTracks:rows ahead:list.withOverscan(rows)];
    const NSInteger focus = self.focusIndex;
    if ([self grid_showsFocus] && focus >= rows.first && focus <= rows.last) {
        [self drawFocusRingForRect:[self rectForRow:focus]];
    }
    [self grid_drawDropCaret];
}

- (void)grid_drawDropCaret {
    if (self.dropTargetRow < 0 || _grid.caret().empty()) return;
    drawing::fillMark(jl::cg(_grid.caret()), simplaylist::dropFill());
}

#pragma mark - Drops

- (NSInteger)grid_dropRowForInfo:(id<NSDraggingInfo>)sender {
    const NSPoint location = [self convertPoint:[sender draggingLocation] fromView:nil];
    ViewHost host(self);
    return (NSInteger)_grid.drag(host, jl::point(location), [self artScale], self.dropTargetRow >= 0);
}

- (void)grid_invalidateDropIndicatorAtRow:(NSInteger)row {
    if (row >= 0 && !_grid.caret().empty()) [self setNeedsDisplayInRect:jl::cg(_grid.caretArea())];
}

#pragma mark - Input

- (BOOL)grid_mouseDown:(NSEvent *)event {
    ViewHost host(self);
    if (!_grid.press(host, jl::pointer(event, self))) return NO;
    self.dragStartInWindow = event.locationInWindow;
    return YES;
}

- (void)grid_mouseUp:(NSEvent *)event {
    const NSPoint down = self.dragStartInWindow, up = event.locationInWindow;
    ViewHost host(self);
    _grid.release(host, (int)event.clickCount, {up.x - down.x, up.y - down.y}, self.isDragging);
}

- (BOOL)grid_rightMouseDown:(NSEvent *)event {
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    ViewHost host(self);
    const std::optional<int64_t> index = _grid.menuPress(host, jl::point(point));
    if (!index) return NO;
    [self.delegate playlistView:self
          contextMenuForIndices:[self.selectedIndices copy]
                   clickedIndex:(NSInteger)*index
                        atPoint:point];
    return YES;
}

- (BOOL)grid_keyDown:(NSEvent *)event {
    const std::optional<jl::KeyInput> key = jl::key(event);
    ViewHost host(self);
    return key && _grid.key(host, *key);
}

#if SIMPLAYLIST_PROBE
#pragma mark - The probe

- (BOOL)grid_probeToggleGroupAt:(NSInteger)playlistIndex {
    const GridLayout *grid = [self grid_layout];
    const int64_t group = grid->groupOf(playlistIndex);
    if (group < 0 || !grid->isDetected(group)) return NO;
    ViewHost host(self);
    _grid.toggle(host, group);
    return YES;
}

- (NSInteger)grid_probeGroupStartBeside:(NSInteger)playlistIndex {
    const GridLayout *grid = [self grid_layout];
    const int64_t group = grid->groupOf(playlistIndex);
    if (group < 0) return -1;
    const int64_t columns = grid->columns();
    const int64_t column = group % columns;
    int64_t beside = -1;
    if (column + 1 < columns && group + 1 < grid->groupCount()) {
        beside = group + 1;
    } else if (column > 0) {
        beside = group - 1;
    } else if (group + 1 < grid->groupCount()) {
        beside = group + 1;  // one column: the next row's
    }
    return beside >= 0 && grid->isDetected(beside) ? (NSInteger)grid->groupStart(beside) : -1;
}

- (void)grid_probeRowsInRect:(NSRect)rect first:(NSInteger *)outFirst last:(NSInteger *)outLast {
    const GridLayout *grid = [self grid_layout];
    const simplaylist::RowSpan rows = grid->groupCount() == 0
                                          ? simplaylist::ListGeometry(self.layout.model, {}).rowsIn(NSMinY(rect), NSMaxY(rect))
                                          : simplaylist::gridTracksBetween(*grid, NSMinY(rect), NSMaxY(rect));
    *outFirst = (NSInteger)rows.first;
    *outLast = (NSInteger)rows.last;
}

// Each cover where the draw puts it down and notes it (SPL_NOTE_ART_RECT). A tile whose caption alone is in view gives a
// cover rect out of view, which whoever asks leaves out.
- (void)grid_probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit {
    const GridLayout *grid = [self grid_layout];
    const simplaylist::GridGroupRange tiles = [self grid_probeTilesInView];
    for (int64_t g = tiles.begin; g < tiles.end; g++) {
        if (grid->isDetected(g)) visit((NSInteger)g, jl::cg(simplaylist::gridCover(*grid, g, [self artScale])));
    }
}

// The tiles of the tile rows the visible rect crosses.
- (simplaylist::GridGroupRange)grid_probeTilesInView {
    const GridLayout *grid = [self grid_layout];
    const NSRect visible = [self visibleRect];
    if (grid->groupCount() == 0 || NSIsEmptyRect(visible)) return {};
    return grid->groupsBetween(NSMinY(visible), NSMaxY(visible));
}

// The detected groups are one run, so all of them are detected exactly when the first and the last are.
- (BOOL)grid_probeEstimatedTileInView {
    const GridLayout *grid = [self grid_layout];
    const simplaylist::GridGroupRange tiles = [self grid_probeTilesInView];
    return !tiles.empty() && !(grid->isDetected(tiles.begin) && grid->isDetected(tiles.end - 1));
}

- (NSInteger)grid_probeColumns {
    const GridLayout *grid = [self grid_layout];
    return grid->groupCount() > 0 ? (NSInteger)grid->columns() : 0;
}

- (NSRect)grid_probeTileRect:(NSInteger)group {
    return jl::cg(simplaylist::jlRect([self grid_layout]->tileRect((int64_t)group)));
}

// -grid_prepareArtForDraw's window. The wanted bytes are the wanted tiles x pixels^2 x 4, as GridLayout counts them.
- (BOOL)grid_probeArtWanted:(NSInteger *)outWanted visible:(NSInteger *)outVisible bytes:(uint64_t *)outBytes {
    const GridLayout *grid = [self grid_layout];
    if (grid->groupCount() == 0) return NO;
    const std::optional<simplaylist::GridArtWindow> window =
        simplaylist::gridArtWanted(*grid, jl::rect([self visibleRect]), self.artPixels, self.albumColors);
    if (!window) return NO;
    *outWanted = (NSInteger)window->wanted.length();
    *outVisible = (NSInteger)window->visible.length();
    *outBytes = window->wantedBytes;
    return YES;
}
#endif

@end
