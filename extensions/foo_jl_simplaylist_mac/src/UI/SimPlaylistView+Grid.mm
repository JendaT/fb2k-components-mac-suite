//
//  SimPlaylistView+Grid.mm
//  foo_simplaylist_mac
//
//  The Grid style (prototype; p6-design Y9 with sections 2.2 to 2.5, D172-D178): one tile per group, the group's cover
//  over a two-line caption, in as many columns as the clip's width holds; with no groups, every track as a List row.
//
//  The layout model has no header, padding or subgroup rows in Grid (styledViewSettings and the styled derive), so a
//  model row is a playlist index and every user of the row API (the selection, the decorations, the controller's focus
//  echo, double-click and Return, the drop's insertion index) works unchanged. The pixels come from GridLayout.h, built
//  lazily here for the layout generation, the clip's width, the tile size, the display size, the row height and the
//  open group. SimPlaylistView.mm hands each geometry, viewport, width, art and draw entry point here with a one-line
//  guard while displayStyle is Grid (section 2.2's dispatch table).
//
//  - Covers (D174, D175): the group's, through albumArtForGroupAtIndex: with the group's first index, at one side per
//    tile size (120, 160 or 200 points), looked up only for a detected tile whose cover the rect meets. An estimated
//    tile is an outline: nothing looked up, no caption, never hit.
//  - The caption: the group header's text with its duration and badge (headerAttributedStringForGroup:titleAttrs:), in
//    the row font's size, semibold, two lines with the second cut short.
//  - Selection: a 3-point accent ring around the cover when all of the group is selected, 1 point when part of it is.
//    The playing group's cover carries a play badge, and the focused track's tile a focus ring inside its cover's edge.
//  - Anchors (D177, section 2.4): a capture gives the hint, the place -scrollToPlaylistIndex:pixelOffset: last put the
//    viewport, while nothing has moved since; else GridLayout::anchorAt, at an offset of 0 or less. A width change
//    captures with the layout built for the old width and, if the column count changed, scrolls the anchor's item back
//    to its screen y.
//  - Art (section 2.5): the plan is GridLayout::artGroupWindow (half a screen each way, 48 MiB); a cover's arrival
//    redraws the visible rect, and outside it the full width stays marked.
//
//  Until Grid's input (Y11) and drops (Y12), clicks, keys and drops are List's code on Grid's rows: a click on a tile
//  selects its group's first track, as a click on a List row selects its track. A drop goes where List's model puts the
//  pointer's y, which with groups isn't where the tiles are: Y12 gives Grid its own.
//
//  SDK-free, as the view is: check_sdk_free compiles this file plain and as the probe build. Every target that links
//  SimPlaylistView.mm links this file too (see SimPlaylistView+Styles.h).
//

#import "SimPlaylistView.h"
#import "SimPlaylistView+Styles.h"
#import "SimPlaylistView+ListParts.h"
#include "../Core/DisplayStyle.h"
#include "../Core/GridLayout.h"
#include "../Core/OpenPathTimers.h"
#import "../Core/PlaylistLayoutModel.h"
#include "../Core/PlaylistViewportSession.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif
#import "../../../../shared/UIStyles.h"

#include <algorithm>
#include <cmath>
#include <memory>
#include <vector>

namespace {

using simplaylist::GridLayout;
using simplaylist::GridRect;

// Out from the cover's edge: this gap, then the selection ring, 3 points wide when all of the group is selected and 1
// when part of it is. The widest reaches 5 points out, inside the 6 between the cover and its caption.
constexpr CGFloat kGridRingGap = 2;
constexpr CGFloat kGridRingWide = 3;
constexpr CGFloat kGridRingNarrow = 1;
constexpr CGFloat kGridRingReach = kGridRingGap + kGridRingWide;
// The play badge: a disc this wide, this far in from the cover's bottom left corner.
constexpr CGFloat kGridBadgeSide = 24;
constexpr CGFloat kGridBadgeInset = 6;

NSRect rectOf(const GridRect &rect) {
    return NSMakeRect(rect.x, rect.y, rect.width, rect.height);
}

// The rect grown out to whole device pixels at that scale, so a glyph or a line crossing its edge isn't blended twice.
NSRect outwardToPixels(NSRect rect, CGFloat scale) {
    const CGFloat x0 = std::floor(NSMinX(rect) * scale) / scale;
    const CGFloat y0 = std::floor(NSMinY(rect) * scale) / scale;
    const CGFloat x1 = std::ceil(NSMaxX(rect) * scale) / scale;
    const CGFloat y1 = std::ceil(NSMaxY(rect) * scale) / scale;
    return NSMakeRect(x0, y0, x1 - x0, y1 - y0);
}

// The caption's font: the row font's size for the display size (normal's for anything but compact or large), semibold.
// The duration and the badge take its size, regular (headerAttributedStringForGroup:titleAttrs:).
NSFont *captionFont(NSInteger displaySize) {
    return [NSFont systemFontOfSize:fb2k_ui::rowFontSize(static_cast<fb2k_ui::SizeVariant>(displaySize))
                             weight:NSFontWeightSemibold];
}

// A caption line, as the text system lays out that font, on whole points. Fonts don't change, so once per size; the
// draw and the geometry are main-thread only.
CGFloat captionLineHeight(NSInteger displaySize) {
    const int slot = displaySize == 0 ? 0 : displaySize == 2 ? 2 : 1;
    static CGFloat heights[3] = {0, 0, 0};
    if (heights[slot] == 0) {
        NSLayoutManager *manager = [[NSLayoutManager alloc] init];
        heights[slot] = std::ceil([manager defaultLineHeightForFont:captionFont(slot)]);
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

void strokeRect(NSRect rect, CGFloat width) {
    NSBezierPath *path = [NSBezierPath bezierPathWithRect:rect];
    path.lineWidth = width;
    [path stroke];
}

}  // namespace

@implementation SimPlaylistView (Grid)

#pragma mark - Geometry

- (simplaylist::GridMetrics)grid_metrics {
    const CGFloat rowHeight = self.rowHeight;
    simplaylist::GridMetrics metrics;
    metrics.coverSide = simplaylist::gridCoverSide(self.gridTileSize);
    metrics.captionHeight = simplaylist::gridCaptionHeight(captionLineHeight(self.displaySize));
    metrics.coverCaptionGap = simplaylist::kGridCoverCaptionGap;
    metrics.minGap = simplaylist::kGridMinGap;
    metrics.margin = simplaylist::kGridMargin;
    metrics.rowHeight = rowHeight;
    metrics.openHeaderHeight = simplaylist::gridOpenHeaderHeight(rowHeight);
    metrics.openPad = simplaylist::kGridOpenPad;
    return metrics;
}

// What the tiles have across: the clip's width, which the document takes, or with no clip the view's own.
- (CGFloat)grid_contentWidth {
    NSScrollView *scrollView = self.enclosingScrollView;
    return scrollView ? NSWidth(scrollView.contentView.bounds) : NSWidth(self.bounds);
}

// The group whose first track is at start, by a binary search of the starts; -1 for none.
- (long)grid_groupStartingAt:(long)start {
    if (start < 0 || !_grid.starts) return -1;
    const std::vector<long> &starts = *_grid.starts;
    const auto found = std::lower_bound(starts.begin(), starts.end(), start);
    return found != starts.end() && *found == start ? (long)(found - starts.begin()) : -1;
}

- (const simplaylist::GridLayout *)grid_layout {
    simplaylist::GridViewState &grid = _grid;
    const uint64_t generation = self.layoutGeneration;
    const double width = [self grid_contentWidth];
    const long tileSize = self.gridTileSize;
    const long displaySize = self.displaySize;
    const double rowHeight = self.rowHeight;
    if (grid.layout && grid.builtGeneration == generation && grid.builtWidth == width &&
        grid.builtTileSize == tileSize && grid.builtDisplaySize == displaySize && grid.builtRowHeight == rowHeight &&
        grid.builtOpenStart == grid.openStart) {
        return &*grid.layout;
    }

    PlaylistLayoutModel *layout = self.layout;
    if (!grid.starts || grid.startsGeneration != generation) {
        NSArray<NSNumber *> *starts = layout.groupStarts;
        auto copied = std::make_shared<std::vector<long>>();
        copied->reserve(starts.count);
        for (NSNumber *start in starts) copied->push_back(start.longValue);
        grid.starts = std::move(copied);
        grid.startsGeneration = generation;
    }
    simplaylist::GridInputs inputs;
    inputs.itemCount = layout.itemCount;
    inputs.groupStarts = grid.starts;
    const NSRange detected = layout.detectedGroupRange;
    inputs.detectedBegin = (long)std::min<NSUInteger>(detected.location, grid.starts->size());
    inputs.detectedEnd = (long)std::min<NSUInteger>(NSMaxRange(detected), grid.starts->size());
    inputs.contentWidth = width;
    inputs.metrics = [self grid_metrics];
    inputs.openGroup = [self grid_groupStartingAt:grid.openStart];
    grid.layout.emplace(std::move(inputs));
    grid.builtGeneration = generation;
    grid.builtWidth = width;
    grid.builtTileSize = tileSize;
    grid.builtDisplaySize = displaySize;
    grid.builtRowHeight = rowHeight;
    grid.builtOpenStart = grid.openStart;
    return &*grid.layout;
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
    return rectOf(grid->itemRectOfIndex(index));
}

// No open group yet (Y11), so a hit is a tile or, with no groups, a track row. An open group's header row is no track's.
- (NSInteger)grid_indexAtPoint:(NSPoint)point {
    const simplaylist::GridHit hit = [self grid_layout]->hitTest(point.x, point.y);
    switch (hit.kind) {
        case simplaylist::GridHit::Tile:
        case simplaylist::GridHit::Track:
            return hit.index;
        default:
            return -1;
    }
}

#pragma mark - The viewport

// Whether the hint still says where the viewport is in this layout: nothing has scrolled it, rebuilt the rows,
// changed the width or opened or closed a group since it was taken.
- (BOOL)grid_hint:(const simplaylist::GridViewState::Hint &)hint holdsIn:(const simplaylist::GridLayout &)grid top:(double)top {
    return hint.valid && hint.generation == self.layoutGeneration && hint.width == grid.contentWidth() &&
           hint.openGroup == grid.openGroup() && hint.top == top && hint.index >= 0 && hint.index < grid.itemCount();
}

- (BOOL)grid_anchorIndex:(NSInteger *)outIndex offset:(double *)outOffset {
    NSScrollView *scrollView = self.enclosingScrollView;
    if (!scrollView) return NO;
    if (self.itemCount == 0) return NO;
    const NSRect visible = scrollView.contentView.bounds;
    if (NSHeight(visible) <= 0) return NO;

    const GridLayout *grid = [self grid_layout];
    const simplaylist::GridAnchor anchor = [self grid_hint:_grid.hint holdsIn:*grid top:NSMinY(visible)]
                                               ? simplaylist::GridAnchor{_grid.hint.index, _grid.hint.offset}
                                               : grid->anchorAt(NSMinY(visible));
    if (anchor.index < 0) return NO;
    *outIndex = anchor.index;
    *outOffset = anchor.offset;
    return YES;
}

- (void)grid_noteAppliedIndex:(NSInteger)index offset:(CGFloat)offset {
    NSScrollView *scrollView = self.enclosingScrollView;
    if (!scrollView) return;
    const GridLayout *grid = [self grid_layout];
    simplaylist::GridViewState::Hint &hint = _grid.hint;
    hint.valid = true;
    hint.index = index;
    hint.offset = offset;
    hint.top = NSMinY(scrollView.contentView.bounds);
    hint.width = grid->contentWidth();
    hint.openGroup = grid->openGroup();
    hint.generation = self.layoutGeneration;
}

- (void)grid_clipFrameWillChange {
    simplaylist::GridViewState &grid = _grid;
    if (++grid.clipDepth != 1) return;  // a scroller showing or hiding, inside the first: that one captured
    grid.clipAnchored = false;
    grid.clipFromHint = false;
    NSScrollView *scrollView = self.enclosingScrollView;
    // The layout as built for the old width: the clip already has its new one.
    if (!scrollView || !grid.layout || grid.builtGeneration != self.layoutGeneration) return;
    const GridLayout &built = *grid.layout;
    if (built.itemCount() == 0) return;
    const double top = NSMinY(scrollView.contentView.bounds);
    if ([self grid_hint:grid.hint holdsIn:built top:top]) {
        grid.clipAnchor = simplaylist::GridAnchor{grid.hint.index, grid.hint.offset};
        grid.clipFromHint = true;
    } else {
        grid.clipAnchor = built.anchorAt(top);
    }
    grid.clipColumns = built.columns();
    grid.clipAnchored = grid.clipAnchor.index >= 0;
}

- (void)grid_clipFrameChangeEnded {
    simplaylist::GridViewState &grid = _grid;
    if (grid.clipDepth <= 0) return;
    if (grid.clipDepth == 1 && grid.clipAnchored && self.displayStyle == simplaylist::kDisplayStyleGrid) {
        // At the new width: -updateDocumentSize built it.
        const GridLayout *now = [self grid_layout];
        if (now->columns() != grid.clipColumns) {
            // The tile rows moved: the anchor's item back to its screen y, which takes the hint for it.
            [self scrollToPlaylistIndex:grid.clipAnchor.index pixelOffset:grid.clipAnchor.offset];
        } else if (grid.clipFromHint) {
            // Only the spacing across changed: every item's top is where it was, and so is the hint's place.
            grid.hint.width = now->contentWidth();
        }
    }
    if (--grid.clipDepth == 0) grid.clipAnchored = false;
}

- (CGFloat)grid_windowPointsPerTrack {
    // What the session's window reaches below its target (windowTracksAfter, PlaylistViewportSession.h): twice the
    // viewport, the screen or the floor, whichever is most.
    const double reach = std::max({(double)self.viewportHeight * 2, (double)NSHeight(NSScreen.mainScreen.frame),
                                   simplaylist::kWindowFloorPoints});
    // A tile row at this width and these sizes, whatever the playlist on screen now: a window opens the next one.
    simplaylist::GridInputs inputs;
    inputs.itemCount = 1;
    inputs.groupStarts = std::make_shared<const std::vector<long>>(1, 0L);
    inputs.detectedEnd = 1;
    inputs.contentWidth = [self grid_contentWidth];
    inputs.metrics = [self grid_metrics];
    return GridLayout(std::move(inputs))
        .pointsPerTrack(simplaylist::kGridWindowTracksPerGroup, reach, simplaylist::kGridWindowMaxTracks);
}

#pragma mark - Art

- (void)grid_prepareArtForDraw {
    id<SimPlaylistViewDataSource> dataSource = self.dataSource;
    if (!dataSource) return;
    NSRange groups = NSMakeRange(0, 0);
    NSRange visibleGroups = NSMakeRange(0, 0);
    const GridLayout *grid = [self grid_layout];
    if (grid->groupCount() > 0) {
        const NSRect visible = [self visibleRect];
        if (NSIsEmptyRect(visible)) return;
        const simplaylist::GridArtWindow window =
            grid->artGroupWindow(NSMinY(visible), NSMaxY(visible),
                                 NSHeight(visible) * simplaylist::kGridArtOverscanScreens, self.artPixels);
        groups = NSMakeRange((NSUInteger)window.wanted.begin, (NSUInteger)window.wanted.length());
        visibleGroups = NSMakeRange((NSUInteger)window.visible.begin, (NSUInteger)window.visible.length());
    }
    [dataSource playlistView:self
        prepareArtForGroupRange:groups
              visibleGroupRange:visibleGroups
               layoutGeneration:self.layoutGeneration];
}

- (NSRect)grid_artColumnRectInView {
    if ([self grid_layout]->groupCount() == 0) return NSZeroRect;
    return outwardToPixels([self visibleRect], [self artScale]);
}

- (void)grid_markArtColumnOutsideView {
    if ([self grid_layout]->groupCount() == 0) return;
    SPL_BEGIN(art_mark);
    const NSRect visible = outwardToPixels([self visibleRect], [self artScale]);
    const NSRect bounds = self.bounds;
    [[maybe_unused]] int marked = 0;  // the probe's art_mark count
    if (NSMinY(visible) > NSMinY(bounds)) {
        [self setNeedsDisplayInRect:NSMakeRect(NSMinX(bounds), NSMinY(bounds), NSWidth(bounds),
                                               NSMinY(visible) - NSMinY(bounds))];
        marked++;
    }
    if (NSMaxY(visible) < NSMaxY(bounds)) {
        [self setNeedsDisplayInRect:NSMakeRect(NSMinX(bounds), NSMaxY(visible), NSWidth(bounds),
                                               NSMaxY(bounds) - NSMaxY(visible))];
        marked++;
    }
    SPL_END(art_mark, marked);
}

#pragma mark - Drawing

- (void)grid_drawModelInRect:(NSRect)dirtyRect {
    const GridLayout *grid = [self grid_layout];
    if (grid->groupCount() == 0) {
        [self grid_drawRowsInRect:dirtyRect];
        return;
    }
    // The tiles of the tile rows the rect meets, with what a ring draws outside a tile.
    const simplaylist::GridGroupRange tiles =
        grid->groupsBetween(NSMinY(dirtyRect) - kGridRingReach, NSMaxY(dirtyRect) + kGridRingReach);
    const CGFloat side = grid->metrics().coverSide;

    // The covers where the rect meets them: a detected tile's, looked up then, or the placeholder; an estimated tile's
    // outline, with nothing looked up.
    SPL_BEGIN(draw_art);
    for (long g = tiles.begin; g < tiles.end; g++) {
        const GridRect cover = grid->coverRect(g);
        const NSRect artRect = [self artRectAtX:cover.x y:cover.y points:side];
        if (!NSIntersectsRect(artRect, dirtyRect)) continue;
        if (!grid->isDetected(g)) {
            [fb2k_ui::separatorColor() setStroke];
            strokeRect(NSInsetRect(artRect, 0.5, 0.5), 1);
            continue;
        }
        NSImage *image = [self.dataSource playlistView:self albumArtForGroupAtIndex:grid->groupStart(g)];
        SPL_NOTE_ART(image);
        SPL_NOTE_ART_RECT(self, (NSInteger)g, artRect, image);
        if (image) {
            [image drawInRect:artRect
                     fromRect:NSZeroRect
                    operation:NSCompositingOperationSourceOver
                     fraction:1.0
               respectFlipped:YES
                        hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
        } else {
            [self drawAlbumArtPlaceholderInRect:artRect];
        }
    }
    SPL_END(draw_art);

    // Around and over them: the selection rings, the play badge and the captions.
    NSIndexSet *selected = self.selectedIndices;
    const NSInteger playing = self.playingIndex;
    const long playingGroup = playing >= 0 && playing < grid->itemCount() ? grid->groupOf(playing) : -1;
    NSArray<NSString *> *headers = self.groupHeaders;
    NSDictionary *captionAttributes = nil;  // made for the first caption the rect meets
    for (long g = tiles.begin; g < tiles.end; g++) {
        const GridRect cover = grid->coverRect(g);
        const NSRect artRect = [self artRectAtX:cover.x y:cover.y points:side];

        const long start = grid->groupStart(g);
        const long end = grid->groupEnd(g);
        if (selected.count > 0 && end > start) {
            const NSUInteger count = [selected countOfIndexesInRange:NSMakeRange((NSUInteger)start, (NSUInteger)(end - start))];
            if (count > 0) {
                const CGFloat width = count == (NSUInteger)(end - start) ? kGridRingWide : kGridRingNarrow;
                const CGFloat out = kGridRingGap + width / 2;
                const NSRect ring = NSInsetRect(artRect, -out, -out);
                if (NSIntersectsRect(NSInsetRect(ring, -width / 2, -width / 2), dirtyRect)) {
                    [fb2k_ui::accentColor() setStroke];
                    strokeRect(ring, width);
                }
            }
        }
        if (!grid->isDetected(g)) continue;

        if (g == playingGroup && NSIntersectsRect(artRect, dirtyRect)) [self grid_drawPlayBadgeOnCover:artRect];

        const NSRect caption = rectOf(grid->captionRect(g));
        if (!NSIntersectsRect(caption, dirtyRect) || g >= (long)headers.count) continue;
        if (!captionAttributes) {
            captionAttributes = @{
                NSFontAttributeName: captionFont(self.displaySize),
                NSForegroundColorAttributeName: fb2k_ui::textColor(),
                NSParagraphStyleAttributeName: captionParagraphStyle()
            };
        }
        NSAttributedString *text = [self headerAttributedStringForGroup:(NSInteger)g titleAttrs:captionAttributes];
        [text drawWithRect:caption
                   options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
                   context:nil];
    }

    // The focus ring inside the edge of the focused track's tile's cover: not while dragging or over a drop.
    const NSInteger focus = self.focusIndex;
    if (!self.isDragging && self.dropTargetRow < 0 && !self.suppressFocusRing && self.window.firstResponder == self &&
        focus >= 0 && focus < grid->itemCount()) {
        const long g = grid->groupOf(focus);
        if (g >= tiles.begin && g < tiles.end) {
            const GridRect cover = grid->coverRect(g);
            [fb2k_ui::focusRingColor() setStroke];
            strokeRect(NSInsetRect([self artRectAtX:cover.x y:cover.y points:side], 1, 1), 2);
        }
    }
}

// The play badge in the cover's bottom left corner: an accent disc with a white triangle pointing right.
- (void)grid_drawPlayBadgeOnCover:(NSRect)cover {
    const NSRect disc = NSMakeRect(NSMinX(cover) + kGridBadgeInset, NSMaxY(cover) - kGridBadgeInset - kGridBadgeSide,
                                   kGridBadgeSide, kGridBadgeSide);
    [fb2k_ui::accentColor() setFill];
    [[NSBezierPath bezierPathWithOvalInRect:disc] fill];
    // About its centroid, so it sits in the disc's middle.
    const CGFloat height = kGridBadgeSide * 0.42;
    const CGFloat width = height * 0.87;
    NSBezierPath *triangle = [NSBezierPath bezierPath];
    [triangle moveToPoint:NSMakePoint(NSMidX(disc) - width / 3, NSMidY(disc) - height / 2)];
    [triangle lineToPoint:NSMakePoint(NSMidX(disc) + width * 2 / 3, NSMidY(disc))];
    [triangle lineToPoint:NSMakePoint(NSMidX(disc) - width / 3, NSMidY(disc) + height / 2)];
    [triangle closePath];
    [[NSColor whiteColor] setFill];
    [triangle fill];
}

// No groups: every track as a List row across the width, as List draws an ungrouped list with no group column. Here a
// row's y is List's model's too, so List's focus ring and drop indicator are right as they are.
- (void)grid_drawRowsInRect:(NSRect)dirtyRect {
    NSInteger firstRow = [self rowAtPoint:NSMakePoint(0, NSMinY(dirtyRect))];
    NSInteger lastRow = [self rowAtPoint:NSMakePoint(0, NSMaxY(dirtyRect))];
    const NSInteger totalRows = [self rowCount];
    if (firstRow < 0) firstRow = 0;
    if (lastRow < 0 || lastRow >= totalRows) lastRow = totalRows - 1;

    // Decorations prepared as List prepares them: the rows in the rect and 32 each way.
    if (self.decorationsEnabled) {
        const NSInteger overscan = 32;
        const NSInteger prepFirst = MAX((NSInteger)0, firstRow - overscan);
        const NSInteger prepLast = MIN(totalRows - 1, lastRow + overscan);
        [self.dataSource playlistView:self
            prepareDecorationsForRowRange:NSMakeRange(prepFirst, prepLast - prepFirst + 1)];
    }

    for (NSInteger row = firstRow; row <= lastRow; row++) {
        [self drawSparseRow:row inRect:[self rectForRow:row]];
    }

    const NSInteger focus = self.focusIndex;
    if (!self.isDragging && self.dropTargetRow < 0 && !self.suppressFocusRing && self.window.firstResponder == self &&
        focus >= firstRow && focus <= lastRow) {
        [self drawFocusRingForRect:[self rectForRow:focus]];
    }
    if (self.dropTargetRow >= 0) {
        [self drawDropIndicatorAtRow:self.dropTargetRow];
    }
}

#if SIMPLAYLIST_PROBE
#pragma mark - The probe (Y10)

// The tiles of the tile rows the rect crosses (groupsBetween, as the draw takes them less the rings' reach), and the open
// group's tracks it meets, each track row from the one holding the rect's top to the one holding its bottom. A rect that
// meets neither, inside the open group's header or pad, gives the item a capture would: the first whose top is at or below
// the rect's top. With no groups, the rows exactly as -grid_drawRowsInRect: takes them, List's way: (0, -1) with no
// tracks, and a rect past the last track from 0.
- (void)grid_probeRowsInRect:(NSRect)rect first:(NSInteger *)outFirst last:(NSInteger *)outLast {
    const GridLayout *grid = [self grid_layout];
    const long items = grid->itemCount();
    if (grid->groupCount() == 0) {
        NSInteger firstRow = [self rowAtPoint:NSMakePoint(0, NSMinY(rect))];
        NSInteger lastRow = [self rowAtPoint:NSMakePoint(0, NSMaxY(rect))];
        if (firstRow < 0) firstRow = 0;
        if (lastRow < 0 || lastRow >= items) lastRow = items - 1;
        *outFirst = firstRow;
        *outLast = lastRow;
        return;
    }
    const double row = grid->metrics().rowHeight;
    const auto trackRow = [&](double y, long count) {
        return std::clamp((long)std::floor(y / row), 0L, count - 1);
    };
    long first = items;
    long last = -1;
    const simplaylist::GridGroupRange tiles = grid->groupsBetween(NSMinY(rect), NSMaxY(rect));
    if (!tiles.empty()) {
        first = grid->groupStart(tiles.begin);
        last = grid->groupEnd(tiles.end - 1) - 1;
    }
    const long open = grid->openGroup();
    if (open >= 0) {
        const long start = grid->groupStart(open);
        const long count = grid->groupEnd(open) - start;
        const double top = grid->openTracksTop();
        if (count > 0 && NSMaxY(rect) >= top && NSMinY(rect) < top + count * row) {
            first = std::min(first, start + trackRow(NSMinY(rect) - top, count));
            last = std::max(last, start + trackRow(NSMaxY(rect) - top, count));
        }
    }
    if (last < first) {
        first = std::clamp(grid->anchorAt(NSMinY(rect)).index, 0L, items - 1);
        last = first;
    }
    *outFirst = first;
    *outLast = last;
}

// The detected tiles of the tile rows the visible rect crosses, each with its cover's rect, artRectAtX: at the cover's
// origin and side, which is where the draw puts the cover down and notes it (SPL_NOTE_ART_RECT): one cover a tile, so
// what's on screen folds the draw's rects as they are (-probeShownRectOfDrawnArt: is the bare rect in Grid). A tile whose
// caption alone is in view gives a cover rect out of view, which whoever asks leaves out.
- (void)grid_probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit {
    const GridLayout *grid = [self grid_layout];
    if (grid->groupCount() == 0) return;
    const NSRect visible = [self visibleRect];
    if (NSIsEmptyRect(visible)) return;
    const simplaylist::GridGroupRange tiles = grid->groupsBetween(NSMinY(visible), NSMaxY(visible));
    const CGFloat side = grid->metrics().coverSide;
    for (long g = tiles.begin; g < tiles.end; g++) {
        if (!grid->isDetected(g)) continue;
        const GridRect cover = grid->coverRect(g);
        visit((NSInteger)g, [self artRectAtX:cover.x y:cover.y points:side]);
    }
}

// The tiles of the tile rows the visible rect crosses: whether any of them is estimated. The detected groups are one run,
// so they all are detected exactly when the first and the last are.
- (BOOL)grid_probeEstimatedTileInView {
    const GridLayout *grid = [self grid_layout];
    if (grid->groupCount() == 0) return NO;
    const NSRect visible = [self visibleRect];
    if (NSIsEmptyRect(visible)) return NO;
    const simplaylist::GridGroupRange tiles = grid->groupsBetween(NSMinY(visible), NSMaxY(visible));
    return !tiles.empty() && !(grid->isDetected(tiles.begin) && grid->isDetected(tiles.end - 1));
}

- (NSInteger)grid_probeColumns {
    const GridLayout *grid = [self grid_layout];
    return grid->groupCount() > 0 ? (NSInteger)grid->columns() : 0;
}

- (NSRect)grid_probeTileRect:(NSInteger)group {
    return rectOf([self grid_layout]->tileRect((long)group));
}

// -grid_prepareArtForDraw's window, from the same inputs: the visible rect, half a screen of overscan, the panel's decode
// size and the 48 MiB cap (D175). The wanted bytes are the wanted tiles x pixels^2 x 4, as GridLayout counts them.
- (BOOL)grid_probeArtWanted:(NSInteger *)outWanted visible:(NSInteger *)outVisible bytes:(uint64_t *)outBytes {
    const GridLayout *grid = [self grid_layout];
    if (grid->groupCount() == 0) return NO;
    const NSRect visible = [self visibleRect];
    if (NSIsEmptyRect(visible)) return NO;
    const simplaylist::GridArtWindow window =
        grid->artGroupWindow(NSMinY(visible), NSMaxY(visible), NSHeight(visible) * simplaylist::kGridArtOverscanScreens,
                             self.artPixels);
    *outWanted = (NSInteger)window.wanted.length();
    *outVisible = (NSInteger)window.visible.length();
    *outBytes = window.wantedBytes;
    return YES;
}
#endif

@end
