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
//    the row font's size, semibold, two lines with the second cut short. The badge is the decoration cache's, which the
//    draw fills for the tiles it meets (and the open group's header) through prepareDecorationsForGroupRange:, as
//    Grid's model has no header rows for the row ranges to name.
//  - Selection: a 3-point accent ring around the cover when all of the group is selected, 1 point when part of it is.
//    The playing group's cover carries a play badge, and the focused track's tile a focus ring inside its cover's edge.
//    The echo's group (W17, D225), in a panel showing the Browser, an outlined one in the same place, unless it plays too.
//  - Anchors (D177, section 2.4): a capture gives the hint, the place -scrollToPlaylistIndex:pixelOffset: last put the
//    viewport, while nothing has moved since (the top, the hint's item, the width, the open group; a reload that moves
//    nothing isn't a move, so a correction keeps the anchored track) and its index still gives its track across a change
//    of the tracks; else GridLayout::anchorAt, at an offset of 0 or less. A width change captures with the layout built
//    for the old width and, if the column count changed, scrolls the anchor's item back to its screen y.
//  - Art (section 2.5): the plan is GridLayout::artGroupWindow (half a screen each way, 48 MiB; with album colors the
//    open group while its block is in reach); a cover's arrival redraws the visible rect, and outside it the full width
//    stays marked.
//  - The open group (Y11, section 2.4): under its row of tiles a band (UIStyles' alternate row colour, none under glass)
//    holds a header row, the group's header text with its duration and badge as List's header row draws it, then its
//    tracks drawn by List's own -drawSparseRow:inRect: across the width, with their decorations prepared, then a pad.
//    Opening or closing keeps the clicked tile row at its screen y; an open whose block would end below the view
//    scrolls down only as far as keeps that tile row in view. One group open at a time.
//  - Input (Y11, sections 2.2 and 2.3, D167): a click on a tile selects its group by List's group click (Cmd toggles,
//    Shift extends) and, plain and with no drag, opens or closes it as the mouse comes up. A plain press on a tile
//    whose group is all selected, with more selected besides, keeps the selection, so a drag carries all of it, and
//    selects the group alone as the mouse comes up with no drag, as List's press on a track in a multi-selection. A
//    double-click plays the group from its first track through List's activateIndex, and leaves it open (its second
//    press opens it again if the first closed it); a click on the open group's header selects the group; an estimated
//    tile takes no click. A
//    click on an open track or in a gap is List's, on rows that are playlist indices with no group column. A right-click
//    on a tile selects its group unless all of it is, then asks for the menu. Keys move between tiles and through the
//    open group's tracks (GridLayout::moveFocus): a detected tile selects its group, Shift extending by whole detected
//    groups from the anchor's; an estimated tile takes the focus and leaves the selection; a track as List's arrows
//    select it. Every other key, Return on a tile's group start included, is List's. With no groups all of it is List's.
//
//  - Drops (Y12, D181): GridLayout::dropTarget picks the insertion row, a playlist index, for the pointer: in a gap
//    between tiles (or over a tile, the side nearer its centre) before the next group, with a vertical caret down the
//    gap; in the open group's block the boundary between its tracks nearest the pointer, with a bar across the width
//    as List's; past the last tile the end. A boundary over estimated tiles goes to the nearest real one, the caret
//    with it. -performDragOperation: is List's: it gives the delegate -insertionPlaylistIndexForDropRow: of that row,
//    -1 for the end. The caret's rect is kept with the row, as one row can have two places (before a row's first tile,
//    after the row above's last), and the draw fills it. With no groups, the rows' nearest boundary and List's bar.
//
//  SDK-free, as the view is: check_sdk_free compiles this file plain and as the probe build. Every target that links
//  SimPlaylistView.mm links this file too (see SimPlaylistView+Styles.h).
//

#import "SimPlaylistView.h"
#import "SimPlaylistView+Styles.h"
#import "SimPlaylistView+ListParts.h"
#import "SimPlaylistViewDrawing.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/GridLayout.h"
#include "../Core/CoreNames.h"
#include "../Core/OpenPathTimers.h"
#import "../Core/PlaylistLayoutModel.h"
#import "../Core/PlaylistSelectionModel.h"
#include "simplaylist/PlaylistViewportSession.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif
#import "../../../../shared/UIStyles.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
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
// The duration uses smaller monospaced digits (headerAttributedStringForGroup:titleAttrs:).
NSFont *captionFont(NSInteger displaySize) {
    return simplaylist::drawing::albumFont(displaySize);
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
    const CGFloat radius = simplaylist::drawing::coverRadius(NSWidth(rect));
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
    path.lineWidth = width;
    [path stroke];
}

// A tile's place as an item: its column of its tile row, the gap above the cover included, as -grid_rectForIndex: gives a
// closed group's track. Also for the open group, whose tracks have rows of their own.
NSRect tileItemRect(const GridLayout &grid, int64_t group) {
    const GridRect tile = grid.tileRect(group);
    return NSMakeRect(tile.x, grid.rowTop(group / grid.columns()), tile.width, grid.tileRowHeight());
}

// A group's tracks as a playlist index range.
NSRange rangeOfGroup(const GridLayout &grid, int64_t group) {
    const int64_t start = grid.groupStart(group);
    return NSMakeRange((NSUInteger)start, (NSUInteger)std::max<int64_t>(grid.groupEnd(group) - start, 0));
}

// List's drag threshold (-mouseDragged:): a mouse that moved this far, squared, from its press dragged.
constexpr CGFloat kGridDragThresholdSquared = 25;

constexpr unichar kEscapeCharacter = 0x1B;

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
- (int64_t)grid_groupStartingAt:(int64_t)start {
    if (start < 0 || !_grid.starts) return -1;
    const std::vector<int64_t> &starts = *_grid.starts;
    const auto found = std::lower_bound(starts.begin(), starts.end(), start);
    return found != starts.end() && *found == start ? (int64_t)(found - starts.begin()) : -1;
}

- (const simplaylist::GridLayout *)grid_layout {
    simplaylist::GridViewState &grid = _grid;
    const uint64_t generation = self.layoutGeneration;
    const double width = [self grid_contentWidth];
    const int64_t tileSize = self.gridTileSize;
    const int64_t displaySize = self.displaySize;
    const double rowHeight = self.rowHeight;
    if (grid.layout && grid.builtGeneration == generation && grid.builtWidth == width &&
        grid.builtTileSize == tileSize && grid.builtDisplaySize == displaySize && grid.builtRowHeight == rowHeight &&
        grid.builtOpenStart == grid.openStart) {
        return &*grid.layout;
    }

    PlaylistLayoutModel *layout = self.layout;
    if (!grid.starts || grid.startsGeneration != generation) {
        NSArray<NSNumber *> *starts = layout.groupStarts;
        auto copied = std::make_shared<std::vector<int64_t>>();
        copied->reserve(starts.count);
        for (NSNumber *start in starts) copied->push_back(start.longValue);
        grid.starts = std::move(copied);
        grid.startsGeneration = generation;
    }
    simplaylist::GridInputs inputs;
    inputs.itemCount = layout.itemCount;
    inputs.groupStarts = grid.starts;
    const NSRange detected = layout.detectedGroupRange;
    inputs.detectedBegin = (int64_t)std::min<NSUInteger>(detected.location, grid.starts->size());
    inputs.detectedEnd = (int64_t)std::min<NSUInteger>(NSMaxRange(detected), grid.starts->size());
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

// A tile gives its group's first track; an open group's track, or with no groups any track, its own index. The open
// group's header row and pad are no track's.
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

// Whether the hint still says where the viewport is in this layout: nothing has scrolled it, moved its item, changed
// the width or opened or closed a group since it was taken. A reload or a push that leaves its item where it was keeps
// it: the session captures before a push that moves rows and applies after it, which takes the hint again.
- (BOOL)grid_hint:(const simplaylist::GridViewState::Hint &)hint holdsIn:(const simplaylist::GridLayout &)grid top:(double)top {
    return hint.valid && hint.index >= 0 && hint.index < grid.itemCount() && hint.top == top &&
           hint.width == grid.contentWidth() && hint.openGroup == grid.openGroup() &&
           grid.yOfIndex(hint.index) == hint.itemTop;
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
    hint.itemTop = grid->yOfIndex(index);
    hint.track = [self trackAtPlaylistIndex:index];
}

- (void)grid_tracksMayHaveChanged {
    simplaylist::GridViewState::Hint &hint = _grid.hint;
    if (!hint.valid) return;
    if (hint.track && [hint.track isEqual:[self trackAtPlaylistIndex:hint.index]]) return;
    hint.valid = false;
    hint.track = nil;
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
    // viewport, the screen or the floor, whichever is most. kGridWindowMaxTracks caps the tracks that reach reads after
    // the target, at 1,024; the window reads 64 more before it (kWindowTracksBefore) and extends both ends to whole
    // groups (DetectionCore.h's detectWindow), so in all it can read more than the cap.
    const double reach = std::max({(double)self.viewportHeight * 2, (double)NSHeight(NSScreen.mainScreen.frame),
                                   simplaylist::kWindowFloorPoints});
    // A tile row at this width and these sizes, whatever the playlist on screen now: a window opens the next one.
    simplaylist::GridInputs inputs;
    inputs.itemCount = 1;
    inputs.groupStarts = std::make_shared<const std::vector<int64_t>>(1, 0);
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
        // With album colors the open block draws its group's wash, so the plan holds that group's cover while the block
        // is in view, its tile row or not: else a draw deep in a long block finds the cover unwanted and marks the
        // plan.
        const simplaylist::GridArtWindow window =
            grid->artGroupWindow(NSMinY(visible), NSMaxY(visible),
                                 NSHeight(visible) * simplaylist::kGridArtOverscanScreens, self.artPixels,
                                 simplaylist::kGridArtMaxBytes, self.albumColors);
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

    // The group decorations the captions' badges and the open block's header read, prepared first, as List's draw
    // prepares its header rows'.
    if (self.decorationsEnabled) [self grid_prepareGroupDecorationsForRect:dirtyRect layout:*grid];

    // The covers where the rect meets them: a detected tile's, looked up then, or the placeholder; an estimated tile's
    // outline, with nothing looked up.
    SPL_BEGIN(draw_art);
    for (int64_t g = tiles.begin; g < tiles.end; g++) {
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
            simplaylist::drawing::drawCover(image, artRect, [self artScale], self.glassFinish && side >= 200);
        } else {
            [self drawAlbumArtPlaceholderInRect:artRect];
        }
    }
    SPL_END(draw_art);

    // Around and over them: the selection rings, the play badge and the captions.
    NSIndexSet *selected = self.selectedIndices;
    const NSInteger playing = self.playingIndex;
    const int64_t playingGroup = playing >= 0 && playing < grid->itemCount() ? grid->groupOf(playing) : -1;
    const NSInteger echo = self.echoIndex;
    const int64_t echoGroup = echo >= 0 && echo < grid->itemCount() ? grid->groupOf(echo) : -1;
    // Find's marks (H4): a ring inside the cover of a tile whose group holds a match, the current's wider.
    NSIndexSet *findMatches = self.findMatches;
    const NSInteger findCurrent = self.findCurrentIndex;
    const int64_t findCurrentGroup =
        findCurrent >= 0 && findCurrent < grid->itemCount() ? grid->groupOf(findCurrent) : -1;
    NSArray<NSString *> *headers = self.groupHeaders;
    NSDictionary *captionAttributes = nil;  // made for the first caption the rect meets
    for (int64_t g = tiles.begin; g < tiles.end; g++) {
        const GridRect cover = grid->coverRect(g);
        const NSRect artRect = [self artRectAtX:cover.x y:cover.y points:side];

        const int64_t start = grid->groupStart(g);
        const int64_t end = grid->groupEnd(g);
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
        if (findMatches.count > 0 && end > start && NSIntersectsRect(artRect, dirtyRect) &&
            [findMatches intersectsIndexesInRange:NSMakeRange((NSUInteger)start, (NSUInteger)(end - start))]) {
            simplaylist::drawing::ringFindMatch(artRect, g == findCurrentGroup);
        }
        if (!grid->isDetected(g)) continue;

        if (g == playingGroup && NSIntersectsRect(artRect, dirtyRect)) {
            [self grid_drawPlayBadgeOnCover:artRect];
        } else if (g == echoGroup && NSIntersectsRect(artRect, dirtyRect)) {
            [self grid_drawEchoBadgeOnCover:artRect];
        }

        const NSRect caption = rectOf(grid->captionRect(g));
        if (!NSIntersectsRect(caption, dirtyRect) || g >= (int64_t)headers.count) continue;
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

    // Under the open group's row of tiles: its block.
    [self grid_drawOpenBlockInRect:dirtyRect layout:*grid];

    // The focus ring: inside the edge of the focused track's tile's cover, or on its row when it's a track of the open
    // group (List's ring); not while dragging or over a drop.
    const NSInteger focus = self.focusIndex;
    if (!self.isDragging && self.dropTargetRow < 0 && !self.suppressFocusRing && self.window.firstResponder == self &&
        focus >= 0 && focus < grid->itemCount()) {
        const int64_t g = grid->groupOf(focus);
        if (![self grid_focusIsOnTile:focus layout:*grid]) {
            const NSRect row = [self rectForRow:focus];
            if (NSIntersectsRect(row, dirtyRect)) [self drawFocusRingForRect:row];
        } else if (g >= tiles.begin && g < tiles.end) {
            const GridRect cover = grid->coverRect(g);
            [fb2k_ui::focusRingColor() setStroke];
            strokeRect(NSInsetRect([self artRectAtX:cover.x y:cover.y points:side], 1, 1), 2);
        }
    }

    // Over everything, the drop caret while a drag is over the view (Y12).
    [self grid_drawDropCaret];
}

// The detected groups of the tile rows the rect meets and one tile row each way, and the open group when the rect meets
// its header, to the data source for their group decorations (the badges in their captions and header). Grid's model has
// no header rows (D172), so the row ranges List's draw and the open block prepare never name a group. A caption shows its
// badge once the provider's answer is in and its redraw comes, as a List header row does.
- (void)grid_prepareGroupDecorationsForRect:(NSRect)dirtyRect layout:(const GridLayout &)grid {
    const double reach = grid.tileRowHeight();
    simplaylist::GridGroupRange groups = grid.groupsBetween(NSMinY(dirtyRect) - reach, NSMaxY(dirtyRect) + reach);
    const int64_t open = grid.openGroup();
    const NSRect header = NSMakeRect(0, grid.openBlockTop(), grid.contentWidth(), grid.metrics().openHeaderHeight);
    if (open >= 0 && NSIntersectsRect(header, dirtyRect)) {
        groups.begin = std::min(groups.begin, open);
        groups.end = std::max(groups.end, open + 1);
    }
    const int64_t begin = std::clamp(groups.begin, grid.detectedBegin(), grid.detectedEnd());
    const int64_t end = std::clamp(groups.end, begin, grid.detectedEnd());
    if (end <= begin) return;
    [self.dataSource playlistView:self
        prepareDecorationsForGroupRange:NSMakeRange((NSUInteger)begin, (NSUInteger)(end - begin))];
}

// The open group's block where the rect meets it (section 2.4): the band, unless the view has no fill of its own (glass,
// as List's background); with album colors on, the group's wash over it; the header row; the tracks as List's rows across
// the width, from x 0 with the group column at 0, with their decorations prepared as List prepares its rows', the rows the
// rect meets and 32 each way, within the group; the pad is the band alone.
- (void)grid_drawOpenBlockInRect:(NSRect)dirtyRect layout:(const GridLayout &)grid {
    const int64_t open = grid.openGroup();
    if (open < 0) return;
    const NSRect block = NSMakeRect(0, grid.openBlockTop(), grid.contentWidth(), grid.openBlockHeight());
    if (!NSIntersectsRect(block, dirtyRect)) return;
    if (!self.glassBackground) {
        [fb2k_ui::alternateRowColor() setFill];
        NSRectFill(NSIntersectionRect(block, dirtyRect));
    }
    // Album colors (experimental): the open group's wash from the block's top, over its band, or alone under glass, falling
    // from its top: no cover beside it, so no glow. The tiles stay as they are: there the cover is the colour.
    if (self.albumColors && grid.isDetected(open)) {
        NSImage *cover = [self.dataSource playlistView:self albumArtForGroupAtIndex:grid.groupStart(open)];
        [self fillWashOfCover:cover band:block coverRect:NSZeroRect dirtyRect:dirtyRect dark:[self drawsDarkAppearance]];
    }

    // Mark the originating tile inside the existing block, without changing its hit area.
    if (grid.isDetected(open) && NSMinY(dirtyRect) < NSMinY(block) + 4) {
        const GridRect tile = grid.coverRect(open);
        const CGFloat x = tile.x + tile.width / 2, y = NSMinY(block);
        NSBezierPath *pointer = [NSBezierPath bezierPath];
        [pointer moveToPoint:NSMakePoint(x - 5, y + 4)];
        [pointer lineToPoint:NSMakePoint(x, y)];
        [pointer lineToPoint:NSMakePoint(x + 5, y + 4)];
        [pointer closePath];
        [fb2k_ui::accentColor() setFill];
        [pointer fill];
    }
    const NSRect header = NSMakeRect(0, grid.openBlockTop(), grid.contentWidth(), grid.metrics().openHeaderHeight);
    if (NSIntersectsRect(header, dirtyRect) && open < (int64_t)self.groupHeaders.count) {
        [self grid_drawOpenHeaderForGroup:open inRect:header];
    }

    const double tracksTop = grid.openTracksTop();
    const double rowHeight = grid.metrics().rowHeight;
    const int64_t start = grid.groupStart(open);
    const int64_t count = grid.groupEnd(open) - start;
    const double from = std::max((double)NSMinY(dirtyRect), tracksTop);
    const double to = std::min((double)NSMaxY(dirtyRect), tracksTop + count * rowHeight);
    if (count <= 0 || !(to > from)) return;
    const int64_t first = start + std::clamp<int64_t>((int64_t)std::floor((from - tracksTop) / rowHeight), 0, count - 1);
    const int64_t last = start + std::clamp<int64_t>((int64_t)std::ceil((to - tracksTop) / rowHeight) - 1, 0, count - 1);
    if (self.decorationsEnabled) {
        const int64_t overscan = 32;
        const int64_t prepFirst = std::max(start, first - overscan);
        const int64_t prepLast = std::min(start + count - 1, last + overscan);
        [self.dataSource playlistView:self
            prepareDecorationsForRowRange:NSMakeRange((NSUInteger)prepFirst, (NSUInteger)(prepLast - prepFirst + 1))];
    }
    for (int64_t index = first; index <= last; index++) {
        [self drawSparseRow:(NSInteger)index inRect:[self rectForRow:(NSInteger)index]];
    }
}

// As List's header row in its style 0: the text from the gutter's edge and 8, centred down the row, then a line to 8 from
// the right edge.
- (void)grid_drawOpenHeaderForGroup:(int64_t)group inRect:(NSRect)rect {
    NSDictionary *attrs = @{NSFontAttributeName: simplaylist::drawing::albumFont(self.displaySize),
                            NSForegroundColorAttributeName: fb2k_ui::textColor()};
    NSAttributedString *text = [self headerAttributedStringForGroup:group titleAttrs:attrs];
    simplaylist::drawing::drawHeading(text, rect, self.decorationGutterWidth + 8, true, [self artScale]);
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

// The echo's badge (W17, D225): the play badge's disc and triangle in outline, the disc's ring in the accent colour over a
// dark wash so it reads on any cover, the triangle a white line.
- (void)grid_drawEchoBadgeOnCover:(NSRect)cover {
    const NSRect disc = NSMakeRect(NSMinX(cover) + kGridBadgeInset, NSMaxY(cover) - kGridBadgeInset - kGridBadgeSide,
                                   kGridBadgeSide, kGridBadgeSide);
    const CGFloat ring = 2;
    NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(disc, ring / 2, ring / 2)];
    [[NSColor colorWithWhite:0 alpha:0.45] setFill];
    [circle fill];
    [fb2k_ui::accentColor() setStroke];
    circle.lineWidth = ring;
    [circle stroke];
    const CGFloat height = kGridBadgeSide * 0.42;
    const CGFloat width = height * 0.87;
    NSBezierPath *triangle = [NSBezierPath bezierPath];
    [triangle moveToPoint:NSMakePoint(NSMidX(disc) - width / 3, NSMidY(disc) - height / 2)];
    [triangle lineToPoint:NSMakePoint(NSMidX(disc) + width * 2 / 3, NSMidY(disc))];
    [triangle lineToPoint:NSMakePoint(NSMidX(disc) - width / 3, NSMidY(disc) + height / 2)];
    [triangle closePath];
    triangle.lineWidth = 1.5;
    triangle.lineJoinStyle = NSLineJoinStyleRound;
    [[NSColor whiteColor] setStroke];
    [triangle stroke];
}

// No groups: every track as a List row across the width, as List draws an ungrouped list with no group column. Here a
// row's y is List's model's too, so List's focus ring is right as it is; the drop caret is List's bar at the boundary
// -grid_dropRowForInfo: chose.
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
    [self grid_drawDropCaret];
}

#pragma mark - Drops (Y12)

// The rect the caret fills for a drop GridLayout placed. Between rows a bar 3 points high from a point above the boundary,
// across the width, as List's indicator. Between tiles a line 3 points wide down the tile row's covers and captions,
// centred on the gap's middle and put on whole device pixels, which the justified gaps' fractional x isn't.
- (NSRect)grid_caretRectOf:(const simplaylist::GridDrop &)drop {
    if (!drop.vertical) return NSMakeRect(drop.caret.x, drop.caret.y - 1, drop.caret.width, 3);
    const CGFloat scale = [self artScale];
    return NSMakeRect(std::round((drop.caret.x - 1.5) * scale) / scale, drop.caret.y, 3, drop.caret.height);
}

- (NSInteger)grid_dropRowForInfo:(id<NSDraggingInfo>)sender {
    const NSPoint location = [self convertPoint:[sender draggingLocation] fromView:nil];
    const simplaylist::GridDrop drop = [self grid_layout]->dropTarget(location.x, location.y);
    const NSRect caret = [self grid_caretRectOf:drop];
    simplaylist::GridViewState &state = _grid;
    if (self.dropTargetRow >= 0 && !NSEqualRects(caret, state.dropCaret)) {
        // The caret on screen moves. -updateDropTargetRow: asks for the rows' redraws only when the row changes, and
        // only by row: this one knows where the caret was.
        if (!NSIsEmptyRect(state.dropCaret)) [self setNeedsDisplayInRect:NSInsetRect(state.dropCaret, -1, -1)];
        [self setNeedsDisplayInRect:NSInsetRect(caret, -1, -1)];
    }
    state.dropCaret = caret;
    return drop.row;
}

- (void)grid_invalidateDropIndicatorAtRow:(NSInteger)row {
    if (row < 0 || NSIsEmptyRect(_grid.dropCaret)) return;
    [self setNeedsDisplayInRect:NSInsetRect(_grid.dropCaret, -1, -1)];
}

// The caret where -grid_dropRowForInfo: last put it, in List's drop indicator's colour, while a drag is over the view.
- (void)grid_drawDropCaret {
    if (self.dropTargetRow < 0 || NSIsEmptyRect(_grid.dropCaret)) return;
    [fb2k_ui::dropIndicatorColor() setFill];
    NSRectFill(_grid.dropCaret);
}

#pragma mark - The open group (Y11)

// Opens group, or with -1 closes the open one, keeping keptGroup's tile row at its screen y (section 2.4). The rows above
// the open group's never move, so that's a scroll only when a group above keptGroup's row closes or keptGroup's row moves
// down past a shrinking document's end. An open whose block would then end below the view scrolls down as far as that
// needs, but never so far that keptGroup's tile row's top leaves the view's top. The hint stays when neither the
// viewport's top nor its item moved, so a group opened beside the anchor's leaves the next capture where it was.
- (void)grid_openGroup:(int64_t)group keepingRowOfGroup:(int64_t)keptGroup {
    simplaylist::GridViewState &state = _grid;
    const GridLayout *before = [self grid_layout];
    const int64_t start = group >= 0 ? before->groupStart(group) : -1;
    if (start == state.openStart && before->openGroup() == group) return;
    NSClipView *clip = self.enclosingScrollView.contentView;
    const double top = clip ? NSMinY(clip.bounds) : 0;
    const bool keeps = keptGroup >= 0 && keptGroup < before->groupCount();
    const double keptScreenY = keeps ? before->rowTop(keptGroup / before->columns()) - top : 0;
    simplaylist::GridViewState::Hint &hint = state.hint;
    const bool hintHeld = clip && [self grid_hint:hint holdsIn:*before top:top];
    const double hintItemY = hintHeld ? before->yOfIndex(hint.index) : 0;

    state.openStart = start;
    state.openTrack = start >= 0 ? [self trackAtPlaylistIndex:start] : nil;  // what a push checks it by
    [self updateDocumentSize];  // builds the layout for the new open group and sizes the document
    const GridLayout *after = [self grid_layout];
    if (clip && keeps) {
        const double rowTop = after->rowTop(keptGroup / after->columns());
        double wanted = rowTop - keptScreenY;
        if (after->openGroup() >= 0) {
            const double blockEnd = after->openBlockTop() + after->openBlockHeight();
            const double height = NSHeight(clip.bounds);
            if (blockEnd > wanted + height) wanted = std::max(wanted, std::min(blockEnd - height, rowTop));
        }
        [self scrollViewportToY:wanted];  // clamped to the document, which may have shrunk
    }
    if (hintHeld && NSMinY(clip.bounds) == hint.top && after->yOfIndex(hint.index) == hintItemY) {
        hint.openGroup = after->openGroup();
    }
    [self setNeedsDisplay:YES];
}

// A tile's click on its open state: opens the group, or closes it if it's the open one, its tile row kept.
- (void)grid_toggleGroup:(int64_t)group {
    const GridLayout *grid = [self grid_layout];
    [self grid_openGroup:(grid->openGroup() == group ? -1 : group) keepingRowOfGroup:group];
}

- (void)grid_keepOpenGroupAcrossPush {
    simplaylist::GridViewState &state = _grid;
    if (state.openStart < 0) return;
    NSArray<NSNumber *> *starts = self.groupStarts;
    const NSUInteger found = [starts indexOfObject:@(state.openStart)
                                     inSortedRange:NSMakeRange(0, starts.count)
                                           options:NSBinarySearchingFirstEqual
                                   usingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
                                       return [a compare:b];
                                   }];
    // And the track it opened on still at its first index: after an edit that took the group away or moved it, that
    // index is another group's start, or none's, which mustn't be shown open in its place.
    if (found == NSNotFound || ![self isGroupDetected:(NSInteger)found] || !state.openTrack ||
        ![state.openTrack isEqual:[self trackAtPlaylistIndex:state.openStart]]) {
        state.openStart = -1;
        state.openTrack = nil;
    }
}

// Whether the focus is on a tile: anywhere but the open group's tracks, and at the open group's first track only when
// it went there as its tile.
- (BOOL)grid_focusIsOnTile:(NSInteger)focus layout:(const GridLayout &)grid {
    const int64_t open = grid.openGroup();
    if (open < 0 || focus < 0 || focus >= grid.itemCount() || grid.groupOf(focus) != open) return YES;
    return focus == grid.groupStart(open) && _grid.focusOnTile;
}

#pragma mark - Input (Y11)

- (BOOL)grid_mouseDown:(NSEvent *)event {
    simplaylist::GridViewState &state = _grid;
    const NSInteger clicks = event.clickCount;
    const int64_t toggled = state.toggledTileStart;
    state.pressedTileStart = -1;
    state.toggledTileStart = -1;
    state.tileClickHeld = false;
    // The secondary click is List's to send to -rightMouseDown:, and a list with no groups is List's rows.
    if (event.modifierFlags & NSEventModifierFlagControl) return NO;
    const GridLayout *grid = [self grid_layout];
    if (grid->groupCount() == 0) return NO;

    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    simplaylist::GridHit hit = grid->hitTest(point.x, point.y);
    // The second press of a double-click whose first opened or closed a tile: that tile, wherever it moved to.
    const int64_t toggledGroup = clicks == 2 ? [self grid_groupStartingAt:toggled] : -1;
    if (toggledGroup >= 0 && grid->isDetected(toggledGroup)) {
        hit = simplaylist::GridHit{simplaylist::GridHit::Tile, toggledGroup, grid->groupStart(toggledGroup)};
    }
    int64_t estimated = -1;
    if (hit.kind == simplaylist::GridHit::None) {
        // An estimated tile's cover or caption: no hit, and no gap either.
        const int64_t row = grid->tileRowAt(point.y);
        const int64_t columns = grid->columns();
        for (int64_t g = row * columns; row >= 0 && g < std::min((row + 1) * columns, grid->groupCount()); g++) {
            if (!grid->isDetected(g) && NSPointInRect(point, rectOf(grid->tileRect(g)))) estimated = g;
        }
    }
    if (hit.kind == simplaylist::GridHit::Track) state.focusOnTile = false;  // List's click puts the focus on its row
    if (hit.kind == simplaylist::GridHit::Track || (hit.kind == simplaylist::GridHit::None && estimated < 0)) return NO;

    // What List's body does first with any press: where a drag would start from, and no press held from before.
    self.dragStartInWindow = event.locationInWindow;
    [self setIsDragging:NO];
    PlaylistSelectionModel *selection = self.selection;
    [selection dropPress];
    if (estimated >= 0) return YES;  // an estimated tile takes no click, as List's estimated header row selects nothing

    const BOOL command = (event.modifierFlags & NSEventModifierFlagCommand) != 0;
    const BOOL shift = (event.modifierFlags & NSEventModifierFlagShift) != 0;
    const NSRange range = rangeOfGroup(*grid, hit.group);
    if (hit.kind == simplaylist::GridHit::Tile) {
        // What a double-click plays: the group from its first track (D167), by the track, as List holds a row's.
        [selection pressPlaylistIndex:(NSInteger)range.location track:[self trackAtPlaylistIndex:(NSInteger)range.location]];
        if (!command && !shift && clicks == 1) state.pressedTileStart = (int64_t)range.location;
    }
    // List's rule for a press on a track in a multi-selection: a plain press on a tile whose group is all selected,
    // with more selected besides, leaves the selection as it is, so a drag from here carries all of it. The mouse
    // coming up with no drag selects the group alone (-grid_mouseUp:). The focus stays till then, as List's does.
    NSIndexSet *selected = self.selectedIndices;
    if (state.pressedTileStart >= 0 && selected.count > range.length && [selected containsIndexesInRange:range]) {
        state.tileClickHeld = true;
        return YES;
    }
    [selection clickGroupRange:range commandKey:command shiftKey:shift];
    // A plain double-click leaves its group open (D167): the first click's mouse-up opened it, or, on the open group's
    // tile, closed it, which this opens again, its tile row kept.
    if (hit.kind == simplaylist::GridHit::Tile && clicks == 2 && !command && !shift && grid->openGroup() != hit.group) {
        [self grid_openGroup:hit.group keepingRowOfGroup:hit.group];
    }
    // The header is the open group's first row's, a tile its own.
    state.focusOnTile = hit.kind == simplaylist::GridHit::Tile;
    [self notifySelectionChanged];
    [self setNeedsDisplay:YES];
    return YES;
}

- (void)grid_mouseUp:(NSEvent *)event {
    simplaylist::GridViewState &state = _grid;
    const int64_t start = state.pressedTileStart;
    const bool held = state.tileClickHeld;
    state.pressedTileStart = -1;
    state.tileClickHeld = false;
    if (start < 0 || event.clickCount != 1 || self.isDragging) return;
    const NSPoint down = self.dragStartInWindow;
    const CGFloat dx = event.locationInWindow.x - down.x;
    const CGFloat dy = event.locationInWindow.y - down.y;
    if (dx * dx + dy * dy >= kGridDragThresholdSquared) return;  // the mouse dragged: not a click
    const GridLayout *grid = [self grid_layout];
    const int64_t group = [self grid_groupStartingAt:start];  // a push with the mouse down may have moved the groups
    if (group < 0 || !grid->isDetected(group)) return;
    if (held) {
        // The press kept a multi-selection for a drag, and none came: the group alone, as the press would have.
        [self.selection clickGroupRange:rangeOfGroup(*grid, group) commandKey:NO shiftKey:NO];
        state.focusOnTile = true;
        [self notifySelectionChanged];
        [self setNeedsDisplay:YES];
    }
    [self grid_toggleGroup:group];
    state.toggledTileStart = start;
}

- (BOOL)grid_rightMouseDown:(NSEvent *)event {
    const GridLayout *grid = [self grid_layout];
    if (grid->groupCount() == 0) return NO;
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    const simplaylist::GridHit hit = grid->hitTest(point.x, point.y);
    if (hit.kind != simplaylist::GridHit::Tile) return NO;
    const NSRange range = rangeOfGroup(*grid, hit.group);
    if (![self.selectedIndices containsIndexesInRange:range]) {
        [self.selection clickGroupRange:range commandKey:NO shiftKey:NO];
        _grid.focusOnTile = true;
        [self notifySelectionChanged];
        [self setNeedsDisplay:YES];
    }
    // The menu for the selection, as List's for a row already in it: the group's tracks, or a selection that holds all
    // of them.
    [self.delegate playlistView:self
          contextMenuForIndices:[self.selectedIndices copy]
                   clickedIndex:(NSInteger)range.location
                        atPoint:point];
    return YES;
}

- (NSInteger)grid_clickedIndexAtPoint:(NSPoint)point {
    return [self grid_layout]->hitTest(point.x, point.y).index;  // a tile's and the open header's: the group's first track
}

- (BOOL)grid_keyDown:(NSEvent *)event {
    NSString *characters = event.charactersIgnoringModifiers;
    if (characters.length == 0) return NO;
    const GridLayout *grid = [self grid_layout];
    if (grid->groupCount() == 0) return NO;  // List's rows: List's keys
    const BOOL command = (event.modifierFlags & NSEventModifierFlagCommand) != 0;
    const BOOL shift = (event.modifierFlags & NSEventModifierFlagShift) != 0;
    simplaylist::GridMove move;
    switch ([characters characterAtIndex:0]) {
        case NSLeftArrowFunctionKey: move = simplaylist::GridMove::Left; break;
        case NSRightArrowFunctionKey: move = simplaylist::GridMove::Right; break;
        case NSUpArrowFunctionKey: move = command ? simplaylist::GridMove::Close : simplaylist::GridMove::Up; break;
        case NSDownArrowFunctionKey: move = command ? simplaylist::GridMove::Open : simplaylist::GridMove::Down; break;
        case NSPageUpFunctionKey: move = simplaylist::GridMove::PageUp; break;
        case NSPageDownFunctionKey: move = simplaylist::GridMove::PageDown; break;
        case NSHomeFunctionKey: move = simplaylist::GridMove::Home; break;
        case NSEndFunctionKey: move = simplaylist::GridMove::End; break;
        case kEscapeCharacter: move = simplaylist::GridMove::Close; break;
        default: return NO;
    }
    const bool opens = move == simplaylist::GridMove::Open;
    const bool closes = move == simplaylist::GridMove::Close;
    if (closes && grid->openGroup() < 0) return YES;  // nothing open: nothing to close, and no focus to give
    const NSInteger focus = self.focusIndex;
    const simplaylist::GridFocus to =
        grid->moveFocus(focus, [self grid_focusIsOnTile:focus layout:*grid], move, self.viewportHeight);
    if (!to.moved) return YES;

    // The open state first, so the focus's item has its place in the layout it ends in: its tile row kept.
    if (to.openGroup != grid->openGroup()) {
        [self grid_openGroup:to.openGroup keepingRowOfGroup:grid->groupOf(to.index)];
        grid = [self grid_layout];
    }
    PlaylistSelectionModel *selection = self.selection;
    if (opens || closes) {
        selection.focusIndex = to.index;  // Cmd+Down, Cmd+Up and Escape move the focus alone
    } else if (to.onTile) {
        const int64_t group = grid->groupOf(to.index);
        const NSInteger anchor = selection.anchorIndex;
        if (!grid->isDetected(group)) {
            // An estimated tile, which the mouse can't select either (section 2.3): the focus goes there, the selection
            // stays, with or without Shift.
            selection.focusIndex = to.index;
        } else if (shift && anchor >= 0 && anchor < grid->itemCount()) {
            // Whole groups, from the anchor's to this one, the anchor kept: detected groups only, so an anchor in an
            // estimated one extends from the nearest detected group and no placeholder range is selected.
            const int64_t anchorGroup = std::clamp(grid->groupOf(anchor), grid->detectedBegin(), grid->detectedEnd() - 1);
            const int64_t first = std::min(anchorGroup, group);
            const int64_t last = std::max(anchorGroup, group);
            const int64_t begin = grid->groupStart(first);
            [selection deselectAll];
            [selection addIndexesInRange:NSMakeRange((NSUInteger)begin, (NSUInteger)(grid->groupEnd(last) - begin))];
            selection.focusIndex = to.index;
        } else {
            [selection clickGroupRange:rangeOfGroup(*grid, group) commandKey:NO shiftKey:NO];
        }
    } else {
        [selection selectPlaylistIndex:to.index extendFromAnchor:shift];  // as List's arrows select a track
    }
    _grid.focusOnTile = to.onTile;
    [self scrollRectToVisible:to.onTile ? tileItemRect(*grid, grid->groupOf(to.index)) : [self rectForRow:to.index]];
    [self notifySelectionChanged];
    [self setNeedsDisplay:YES];
    return YES;
}

#if SIMPLAYLIST_PROBE
#pragma mark - The probe (Y10, Y11)

- (BOOL)grid_probeToggleGroupAt:(NSInteger)playlistIndex {
    const GridLayout *grid = [self grid_layout];
    const int64_t group = grid->groupOf(playlistIndex);
    if (group < 0 || !grid->isDetected(group)) return NO;
    [self grid_toggleGroup:group];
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

// The tiles of the tile rows the rect crosses (groupsBetween, as the draw takes them less the rings' reach), and the open
// group's tracks it meets, each track row from the one holding the rect's top to the one holding its bottom. A rect that
// meets neither, inside the open group's header or pad, gives the item a capture would: the first whose top is at or below
// the rect's top. With no groups, the rows exactly as -grid_drawRowsInRect: takes them, List's way: (0, -1) with no
// tracks, and a rect past the last track from 0.
- (void)grid_probeRowsInRect:(NSRect)rect first:(NSInteger *)outFirst last:(NSInteger *)outLast {
    const GridLayout *grid = [self grid_layout];
    const int64_t items = grid->itemCount();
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
    const auto trackRow = [&](double y, int64_t count) {
        return std::clamp<int64_t>((int64_t)std::floor(y / row), 0, count - 1);
    };
    int64_t first = items;
    int64_t last = -1;
    const simplaylist::GridGroupRange tiles = grid->groupsBetween(NSMinY(rect), NSMaxY(rect));
    if (!tiles.empty()) {
        first = grid->groupStart(tiles.begin);
        last = grid->groupEnd(tiles.end - 1) - 1;
    }
    const int64_t open = grid->openGroup();
    if (open >= 0) {
        const int64_t start = grid->groupStart(open);
        const int64_t count = grid->groupEnd(open) - start;
        const double top = grid->openTracksTop();
        if (count > 0 && NSMaxY(rect) >= top && NSMinY(rect) < top + count * row) {
            first = std::min(first, start + trackRow(NSMinY(rect) - top, count));
            last = std::max(last, start + trackRow(NSMaxY(rect) - top, count));
        }
    }
    if (last < first) {
        first = std::clamp<int64_t>(grid->anchorAt(NSMinY(rect)).index, 0, items - 1);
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
    for (int64_t g = tiles.begin; g < tiles.end; g++) {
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
    return rectOf([self grid_layout]->tileRect((int64_t)group));
}

// -grid_prepareArtForDraw's window, from the same inputs: the visible rect, half a screen of overscan, the panel's decode
// size, the 48 MiB cap (D175) and album colors' open group. The wanted bytes are the wanted tiles x pixels^2 x 4, as
// GridLayout counts them.
- (BOOL)grid_probeArtWanted:(NSInteger *)outWanted visible:(NSInteger *)outVisible bytes:(uint64_t *)outBytes {
    const GridLayout *grid = [self grid_layout];
    if (grid->groupCount() == 0) return NO;
    const NSRect visible = [self visibleRect];
    if (NSIsEmptyRect(visible)) return NO;
    const simplaylist::GridArtWindow window =
        grid->artGroupWindow(NSMinY(visible), NSMaxY(visible), NSHeight(visible) * simplaylist::kGridArtOverscanScreens,
                             self.artPixels, simplaylist::kGridArtMaxBytes, self.albumColors);
    *outWanted = (NSInteger)window.wanted.length();
    *outVisible = (NSInteger)window.visible.length();
    *outBytes = window.wantedBytes;
    return YES;
}
#endif

@end
