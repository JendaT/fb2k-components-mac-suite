//
//  SimPlaylistViewGridTests.mm
//  foo_simplaylist_mac
//
//  The Grid style (p6-design Y9), window-less as the other view suites are (Tests/ViewFixtures.h): a view given Grid's
//  styled settings, the group column at 0 as the columns controller shows it in Grid (D173), and the layout the push
//  derives with displayPolicy of the same settings. What's expected comes from a GridLayout built here from the view's
//  groups and -grid_metrics, so these check the view against GridLayout.h, which Tests/GridLayoutTests.cpp checks.
//  Pixel probes, not an image compare: a solid fake cover in each detected tile's cover rect and none, only an outline,
//  for an estimated tile; covers looked up only for detected tiles whose cover a slice meets; caption ink; the
//  selection ring, 3 points for a whole group and 1 for part of one; the play badge. Geometry: the document as tall as
//  GridLayout says at clip widths of 400, 800 and 1,600 and always the clip's width; a width change across a column
//  threshold keeps the anchor's item at its screen y, one within a threshold keeps the height; a Grid anchor read, left
//  and applied comes back exactly, and so does the hint; a List anchor lands on its track's tile row; a point's row is a
//  tile's first track or nothing. With no groups every track is a List row. The art plan, the arrival rect and its
//  marks, and the detection window's points per track (D178). And List's bytes the same after a round trip through
//  Grid in the same process. Art is at scale 1, as a view with no window has it. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm src/Core/GroupLayout.mm
// TEST_DEPS: src/Core/SimPlaylistSettings.mm
// TEST_FRAMEWORKS: AppKit QuartzCore

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "../src/UI/SimPlaylistView+Styles.h"
#include "../src/Core/DisplayStyle.h"
#include "../src/Core/GridLayout.h"
#include "../src/Core/PlaylistViewportSession.h"

#include <algorithm>
#include <cmath>
#include <memory>
#include <string>
#include <vector>

using namespace fixtures;

// Records the art plans the view sends, which the fixture's data source takes and drops.
@interface GridPlanRecordingSource : FakeViewDataSource
@property (nonatomic) NSInteger plans;
@property (nonatomic) NSRange lastGroups;
@property (nonatomic) NSRange lastVisibleGroups;
@end

@implementation GridPlanRecordingSource
- (void)playlistView:(SimPlaylistView *)view
    prepareArtForGroupRange:(NSRange)groups
          visibleGroupRange:(NSRange)visibleGroups
           layoutGeneration:(uint64_t)layoutGeneration {
    _plans++;
    _lastGroups = groups;
    _lastVisibleGroups = visibleGroups;
}
@end

namespace {

using simplaylist::GridLayout;
using simplaylist::GridRect;

const NSSize kVisible = NSMakeSize(400, 300);
const NSAppearanceName kLight = NSAppearanceNameAqua;
const CGFloat kRow = 22;  // List's row, which Grid keeps for its rows with no groups

simplaylist::SimPlaylistSettings gridSettings(long tileSize = 1, long displaySize = 1) {
    simplaylist::SimPlaylistSettings s = settings();
    s.displayStyle = simplaylist::kDisplayStyleGrid;
    s.gridTileSize = tileSize;
    s.displaySize = displaySize;
    return s;
}

// groups of size tracks each, "Album <g>", all detected.
simplaylist::GroupLayout rawGroups(NSInteger groups, NSInteger size) {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    NSMutableArray<NSString *> *headers = [NSMutableArray array];
    for (NSInteger g = 0; g < groups; g++) {
        [starts addObject:@(g * size)];
        [headers addObject:[NSString stringWithFormat:@"Album %ld", (long)g]];
    }
    return simplaylist::makeGroupLayout((size_t)(groups * size), (size_t)(groups * size), starts, headers, @[], @[]);
}

// 40 tracks, detection over [16, 24) with groups at 16 and 20: with K 8, estimated groups at 0, 8, 24 and 32. Six
// tiles, the detected ones third and fourth.
simplaylist::GroupLayout rawSmallWindow() {
    simplaylist::GroupLayout window;
    window.itemCount = 40;
    window.detectedBegin = 16;
    window.detectedEnd = 24;
    window.groupStarts = @[@16, @20];
    window.groupHeaders = @[@"Album X", @"Album Y"];
    return window;
}

// 200 tracks, detection over [80, 120) with groups every 5: with K 10, eight estimated groups either side. 24 tiles,
// the detected ones 8 to 15.
simplaylist::GroupLayout rawWideWindow() {
    simplaylist::GroupLayout window;
    window.itemCount = 200;
    window.detectedBegin = 80;
    window.detectedEnd = 120;
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    NSMutableArray<NSString *> *headers = [NSMutableArray array];
    for (NSInteger start = 80; start < 120; start += 5) {
        [starts addObject:@(start)];
        [headers addObject:[NSString stringWithFormat:@"Album %ld", (long)start]];
    }
    window.groupStarts = starts;
    window.groupHeaders = headers;
    return window;
}

simplaylist::GroupLayout rawFlat(size_t items) {
    return simplaylist::makeGroupLayout(items, items, @[], @[], @[], @[]);
}

// As the controller hands a view over to Grid: the group column hidden, Grid's styled settings, then the layout the
// push derives from the raw groups with displayPolicy of the same settings.
void showGrid(const HostedView &host, const simplaylist::SimPlaylistSettings &s, const simplaylist::GroupLayout &raw,
              size_t estimatedK = 0) {
    host.view.groupColumnWidth = 0;
    [host.view applySettings:simplaylist::styledViewSettings(s)];
    [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(s), estimatedK)];
}

HostedView gridView(NSSize visible, const simplaylist::SimPlaylistSettings &s, const simplaylist::GroupLayout &raw,
                    size_t estimatedK = 0, Class sourceClass = Nil) {
    HostedView host = hostedView(visible);
    if (sourceClass) {
        FakeViewDataSource *source = [[sourceClass alloc] init];
        source.columnCount = host.source.columnCount;
        host.source = source;
        host.view.dataSource = source;
    }
    showGrid(host, s, raw, estimatedK);
    return host;
}

// What the view should be laying out: a GridLayout of its groups at that width, with its metrics.
GridLayout expectedGrid(SimPlaylistView *view, double width) {
    simplaylist::GridInputs inputs;
    auto starts = std::make_shared<std::vector<long>>();
    for (NSNumber *start in view.groupStarts) starts->push_back(start.longValue);
    inputs.itemCount = view.itemCount;
    inputs.groupStarts = starts;
    const NSRange detected = view.detectedGroupRange;
    inputs.detectedBegin = (long)std::min<NSUInteger>(detected.location, starts->size());
    inputs.detectedEnd = (long)std::min<NSUInteger>(NSMaxRange(detected), starts->size());
    inputs.contentWidth = width;
    inputs.metrics = [view grid_metrics];
    return GridLayout(inputs);
}

NSRect rectOf(const GridRect &rect) {
    return NSMakeRect(rect.x, rect.y, rect.width, rect.height);
}

// Opaque magenta, no other colour the view draws.
NSImage *solidCover() {
    return [NSImage imageWithSize:NSMakeSize(64, 64)
                          flipped:NO
                   drawingHandler:^BOOL(NSRect rect) {
                       [[NSColor colorWithSRGBRed:1 green:0 blue:1 alpha:1] setFill];
                       NSRectFill(rect);
                       return YES;
                   }];
}

const RGBA kMagenta = {255, 0, 255, 255};

int magentaCount(const Bitmap &bitmap, NSRect rect) {
    int count = 0;
    for (CGFloat y = NSMinY(rect); y < NSMaxY(rect); y++) {
        for (CGFloat x = NSMinX(rect); x < NSMaxX(rect); x++) {
            if (sameRGB(bitmap.at(x, y), kMagenta, 8)) count++;
        }
    }
    return count;
}

bool coverShown(const Bitmap &bitmap, NSRect cover) {
    return sameRGB(bitmap.at(NSMinX(cover) + 2, NSMinY(cover) + 2), kMagenta, 2) &&
           sameRGB(bitmap.at(NSMidX(cover), NSMidY(cover)), kMagenta, 2) &&
           sameRGB(bitmap.at(NSMaxX(cover) - 3, NSMaxY(cover) - 3), kMagenta, 2);
}

struct Anchor {
    BOOL found = NO;
    NSInteger index = -7;
    double offset = 0.25;
};

Anchor anchorOf(SimPlaylistView *view) {
    Anchor anchor;
    anchor.found = [view anchorIndex:&anchor.index offset:&anchor.offset];
    return anchor;
}

double maxScroll(const HostedView &host) {
    return std::max(0.0, (double)(NSHeight(host.view.frame) - NSHeight(host.scrollView.contentView.bounds)));
}

// The metrics GridLayout gets: DisplayStyle.h's constants for the tile size, List's row, a caption two lines tall.
void testMetrics() {
    g_context = "metrics";
    for (long tile : {0L, 1L, 2L}) {
        HostedView host = gridView(kVisible, gridSettings(tile), rawGroups(4, 5));
        const simplaylist::GridMetrics m = [host.view grid_metrics];
        CHECK_DOUBLE_EQ(m.coverSide, simplaylist::gridCoverSide(tile), "the cover side for the tile size");
        CHECK_EQ(host.view.artPixels, (int)simplaylist::gridCoverSide(tile), "covers decoded to it at scale 1");
        CHECK_DOUBLE_EQ(m.coverCaptionGap, 6, "6 points from the cover to its caption");
        CHECK_DOUBLE_EQ(m.minGap, 16, "16 between tiles at least");
        CHECK_DOUBLE_EQ(m.margin, 16, "and 16 at either side");
        CHECK_DOUBLE_EQ(m.rowHeight, kRow, "List's row for rows");
        CHECK_DOUBLE_EQ(m.openHeaderHeight, kRow + 10, "an open list's header a row and 10");
        CHECK_DOUBLE_EQ(m.openPad, 12, "and its pad 12");
        const double line = (m.captionHeight - 4) / 2;
        CHECK(line >= 13 && line == std::floor(line), "a caption two whole lines of at least the font's size, and 4");
    }
    CHECK_DOUBLE_EQ([gridView(kVisible, gridSettings(1, 0), rawGroups(4, 5)).view grid_metrics].rowHeight,
                    simplaylist::SimPlaylistSettings().rowHeight, "the row is the settings' row: styledViewSettings keeps it");
}

// A detected tile shows its cover; an estimated one an outline, empty inside, and no caption; art is asked for the
// detected tiles alone, once each.
void testCoversAndEstimatedOutlines() {
    g_context = "covers and outlines";
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    HostedView host = gridView(NSMakeSize(400, 700), gridSettings(), rawSmallWindow(), 8);
    host.source.artImage = solidCover();
    CHECK_EQ(host.view.groupStarts.count, (NSUInteger)6, "two detected groups and four estimated around them");
    const GridLayout grid = expectedGrid(host.view, 400);
    CHECK_EQ(grid.columns(), 2, "two columns at 400 points");
    const Bitmap bitmap = drawSlice(host.view, host.view.bounds, kLight);
    for (long g = 0; g < 6; g++) {
        g_context = "covers and outlines, tile " + std::to_string(g);
        const NSRect cover = rectOf(grid.coverRect(g));
        const NSRect caption = rectOf(grid.captionRect(g));
        if (grid.isDetected(g)) {
            CHECK(coverShown(bitmap, cover), "a detected tile shows its cover in its cover rect");
            CHECK(inkCount(bitmap, NSMinX(caption), NSMinY(caption), NSMaxX(caption), NSMaxY(caption), background, 24) > 10,
                  "and its caption");
        } else {
            CHECK_EQ(magentaCount(bitmap, cover), 0, "an estimated tile has no cover");
            CHECK_EQ(inkCount(bitmap, NSMinX(cover) + 2, NSMinY(cover) + 2, NSMaxX(cover) - 2, NSMaxY(cover) - 2, background, 2),
                     0, "nor a placeholder: empty inside");
            CHECK(inkCount(bitmap, NSMinX(cover), NSMinY(cover), NSMaxX(cover), NSMinY(cover) + 1, background, 2) > 100,
                  "an outline along its top");
            CHECK_EQ(inkCount(bitmap, NSMinX(caption), NSMinY(caption), NSMaxX(caption), NSMaxY(caption), background, 2), 0,
                     "and no caption");
        }
    }
    g_context = "covers and outlines";
    checkArray(host.source.artAsked, (@[ @16, @20 ]), "art asked for the detected groups' starts alone, once each");
    CHECK_EQ(magentaCount(bitmap, NSMakeRect(0, 0, 16, 700)), 0, "nothing in the left margin");
}

// Art is asked only for the detected tiles whose cover the slice meets, by their first index.
void testArtAskedForDetectedTilesInTheSlice() {
    HostedView host = gridView(kVisible, gridSettings(), rawWideWindow(), 10);
    CHECK_EQ(host.view.groupStarts.count, (NSUInteger)24, "24 groups, 8 of them detected");
    const GridLayout grid = expectedGrid(host.view, 400);
    for (CGFloat top : {(CGFloat)0, (CGFloat)654, (CGFloat)760, (CGFloat)1100, (CGFloat)1500}) {
        g_context = "art asked, slice from y " + std::to_string((long)top);
        scrollTo(host, top);
        [host.source.artAsked removeAllObjects];
        const NSRect slice = NSMakeRect(0, top, kVisible.width, kVisible.height);
        drawSlice(host.view, slice, kLight);
        NSMutableArray<NSNumber *> *expected = [NSMutableArray array];
        for (long g = 0; g < grid.groupCount(); g++) {
            if (grid.isDetected(g) && NSIntersectsRect(rectOf(grid.coverRect(g)), slice)) {
                [expected addObject:@(grid.groupStart(g))];
            }
        }
        checkArray(host.source.artAsked, expected, "the detected tiles the slice meets, each once");
    }
    g_context = "art asked, a slice with estimated and detected tiles";
    scrollTo(host, 654);
    [host.source.artAsked removeAllObjects];
    drawSlice(host.view, NSMakeRect(0, 654, kVisible.width, kVisible.height), kLight);
    checkArray(host.source.artAsked, (@[ @80, @85 ]), "tile row 3's estimated tiles asked nothing, row 4's detected did");
}

// The selection ring: 3 points from 2 to 5 out of the cover when all of the group is selected, 1 point from 2 to 3
// when part of it is, none when none is.
void testSelectionRing() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("selection ring, ") + ([appearance isEqualToString:kLight] ? "light" : "dark");
        HostedView host = gridView(NSMakeSize(400, 500), gridSettings(), rawGroups(6, 5));
        host.source.artImage = solidCover();
        NSMutableIndexSet *selection = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(5, 5)];  // group 1
        [selection addIndex:11];                                                                         // part of group 2
        [host.view applySelection:selection];
        const GridLayout grid = expectedGrid(host.view, 400);
        const Bitmap bitmap = drawSlice(host.view, host.view.bounds, appearance);
        const RGBA accent = resolved([NSColor controlAccentColor], appearance);
        const RGBA background = resolved([NSColor controlBackgroundColor], appearance);

        const NSRect whole = rectOf(grid.coverRect(1));
        CHECK(sameRGB(bitmap.at(NSMinX(whole) - 4.5, NSMidY(whole)), accent, 2), "a whole group: the ring 4 points out");
        CHECK(sameRGB(bitmap.at(NSMinX(whole) - 2.5, NSMidY(whole)), accent, 2), "from 2");
        CHECK(sameRGB(bitmap.at(NSMinX(whole) - 4.5, NSMinY(whole) - 4.5), accent, 2), "round the corner");
        CHECK(sameRGB(bitmap.at(NSMaxX(whole) + 3.5, NSMidY(whole)), accent, 2), "on the right");
        CHECK(sameRGB(bitmap.at(NSMinX(whole) - 1.5, NSMidY(whole)), background, 2), "with a gap at the cover");
        CHECK(sameRGB(bitmap.at(NSMinX(whole) - 5.5, NSMidY(whole)), background, 2), "and 3 points wide");
        CHECK(coverShown(bitmap, whole), "the cover inside it");

        const NSRect part = rectOf(grid.coverRect(2));
        CHECK(sameRGB(bitmap.at(NSMinX(part) - 2.5, NSMidY(part)), accent, 2), "part of a group: the ring 2 points out");
        CHECK(sameRGB(bitmap.at(NSMinX(part) - 3.5, NSMidY(part)), background, 2), "1 point wide");
        CHECK(sameRGB(bitmap.at(NSMaxX(part) + 2.5, NSMidY(part)), accent, 2), "on the right too");

        const NSRect none = rectOf(grid.coverRect(0));
        CHECK_EQ(inkCount(bitmap, NSMinX(none) - 6, NSMinY(none), NSMinX(none), NSMaxY(none), background, 2), 0,
                 "no ring round a group with nothing selected");
    }
}

// The playing group's cover carries the badge in its bottom left corner; the others don't.
void testPlayBadge() {
    g_context = "play badge";
    HostedView host = gridView(NSMakeSize(400, 500), gridSettings(), rawGroups(6, 5));
    host.source.artImage = solidCover();
    host.view.playingIndex = 7;  // group 1
    const GridLayout grid = expectedGrid(host.view, 400);
    const Bitmap bitmap = drawSlice(host.view, host.view.bounds, kLight);
    const RGBA accent = resolved([NSColor controlAccentColor], kLight);
    const NSRect playing = rectOf(grid.coverRect(1));
    // The disc is 24 points, 6 in from the corner: a point near its left edge, clear of the triangle.
    CHECK(sameRGB(bitmap.at(NSMinX(playing) + 9.5, NSMaxY(playing) - 18.5), accent, 2), "the badge on the playing cover");
    CHECK(sameRGB(bitmap.at(NSMinX(playing) + 18.5, NSMaxY(playing) - 18.5), (RGBA){255, 255, 255, 255}, 8),
          "with its white triangle");
    const NSRect other = rectOf(grid.coverRect(0));
    CHECK(sameRGB(bitmap.at(NSMinX(other) + 9.5, NSMaxY(other) - 18.5), kMagenta, 2), "no badge on another cover");
    CHECK(coverShown(bitmap, other), "which shows its cover alone");
}

// The document is as tall as GridLayout says, and as wide as the clip, whatever the columns and the gutter.
void testDocumentSizeAtWidths() {
    for (CGFloat width : {(CGFloat)400, (CGFloat)800, (CGFloat)1600}) {
        g_context = "document at " + std::to_string((long)width);
        HostedView host = gridView(NSMakeSize(width, 300), gridSettings(), rawGroups(60, 5));
        const GridLayout grid = expectedGrid(host.view, width);
        CHECK(grid.totalHeight() > 300, "taller than the clip");
        CHECK_DOUBLE_EQ(NSHeight(host.view.frame), grid.totalHeight(), "GridLayout's height");
        CHECK_DOUBLE_EQ(NSWidth(host.view.frame), width, "the clip's width");
        CHECK_DOUBLE_EQ(host.view.grid_layout->totalHeight(), grid.totalHeight(), "the view's own layout agrees");
        host.view.columns = @[[ColumnDefinition columnWithName:@"A" pattern:@"%title%" width:2400 alignment:ColumnAlignmentLeft]];
        host.view.decorationGutterWidth = 16;
        CHECK_DOUBLE_EQ(NSWidth(host.view.frame), width, "columns past the clip and a gutter widen nothing");
        CHECK_DOUBLE_EQ(NSHeight(host.view.frame), grid.totalHeight(), "nor change the height");
    }
    g_context = "document at three widths";
    const double h400 = expectedGrid(gridView(NSMakeSize(400, 300), gridSettings(), rawGroups(60, 5)).view, 400).totalHeight();
    const double h1600 = expectedGrid(gridView(NSMakeSize(1600, 300), gridSettings(), rawGroups(60, 5)).view, 1600).totalHeight();
    CHECK(h1600 < h400, "more columns, a shorter document");
    g_context = "document floored at the clip";
    HostedView few = gridView(NSMakeSize(800, 600), gridSettings(), rawGroups(3, 5));
    CHECK_DOUBLE_EQ(NSHeight(few.view.frame), 600, "three tiles: the clip's height");
}

// A clip width across a column threshold rebuilds at the new width and scrolls the anchor's item back to its screen y;
// one within a threshold changes only the spacing, and the height and the clip's place stay.
void testWidthChangeKeepsTheAnchor() {
    HostedView host = gridView(kVisible, gridSettings(), rawGroups(60, 5));
    for (CGFloat top : {(CGFloat)1000, (CGFloat)1090, (CGFloat)2400}) {
        g_context = "across a threshold, from y " + std::to_string((long)top);
        [host.scrollView setFrameSize:kVisible];
        scrollTo(host, top);
        CHECK(clipOriginY(host) == top, "scrolled there");
        const GridLayout before = expectedGrid(host.view, 400);
        const simplaylist::GridAnchor anchor = before.anchorAt(top);
        const double screenY = before.yOfIndex(anchor.index) - top;
        CHECK(screenY >= 0, "the anchor's item at or below the top");

        [host.scrollView setFrameSize:NSMakeSize(600, 300)];
        const GridLayout after = expectedGrid(host.view, 600);
        CHECK_EQ(after.columns(), 3, "three columns at 600");
        CHECK_DOUBLE_EQ(NSHeight(host.view.frame), after.totalHeight(), "the height for three");
        CHECK_DOUBLE_EQ(after.yOfIndex(anchor.index) - clipOriginY(host), screenY, "the anchor's item at its screen y");

        g_context = "within a threshold, from y " + std::to_string((long)top);
        const double height = NSHeight(host.view.frame);
        const double kept = clipOriginY(host);
        [host.scrollView setFrameSize:NSMakeSize(700, 300)];
        CHECK_EQ(expectedGrid(host.view, 700).columns(), 3, "still three at 700");
        CHECK_DOUBLE_EQ(NSHeight(host.view.frame), height, "the same height");
        CHECK_DOUBLE_EQ(clipOriginY(host), kept, "the clip where it was");
        CHECK_DOUBLE_EQ(NSWidth(host.view.frame), 700, "only the width changed");
    }

    g_context = "across and back, from an applied anchor";
    [host.scrollView setFrameSize:kVisible];
    [host.view scrollToPlaylistIndex:122 pixelOffset:-40];
    const double topBefore = clipOriginY(host);
    CHECK_DOUBLE_EQ(topBefore, expectedGrid(host.view, 400).yOfIndex(122) - 40, "applied");
    [host.scrollView setFrameSize:NSMakeSize(900, 300)];
    CHECK_DOUBLE_EQ(clipOriginY(host), expectedGrid(host.view, 900).yOfIndex(122) - 40, "its item kept 40 points down");
    const Anchor wide = anchorOf(host.view);
    CHECK(wide.found && wide.index == 122 && wide.offset == -40, "and the capture is the anchor applied");
    [host.scrollView setFrameSize:NSMakeSize(1000, 300)];
    const Anchor within = anchorOf(host.view);
    CHECK(within.found && within.index == 122 && within.offset == -40, "still, after a width within the threshold");
    [host.scrollView setFrameSize:kVisible];
    CHECK_DOUBLE_EQ(clipOriginY(host), topBefore, "back at 400: where it started");
}

// A Grid anchor read, scrolled away from and applied comes back to the same top; the read is the first item at or
// below the top, at an offset of 0 or less; and right after an apply the read is the anchor applied (the hint).
void testGridAnchorRoundTrip() {
    HostedView host = gridView(kVisible, gridSettings(), rawGroups(60, 5));
    const GridLayout grid = expectedGrid(host.view, 400);
    for (CGFloat top : {(CGFloat)0, (CGFloat)17, (CGFloat)218, (CGFloat)300, (CGFloat)1234, (CGFloat)3000}) {
        g_context = "Grid anchor round trip, y " + std::to_string((long)top);
        scrollTo(host, top);
        CHECK(clipOriginY(host) == top, "scrolled there");
        const Anchor anchor = anchorOf(host.view);
        CHECK(anchor.found, "an anchor");
        CHECK(anchor.offset <= 0, "at an offset of 0 or less");
        CHECK_DOUBLE_EQ(grid.yOfIndex(anchor.index) + anchor.offset, top, "naming the top");
        CHECK_EQ(anchor.index, grid.anchorAt(top).index, "GridLayout's anchor");
        scrollTo(host, top > 500 ? 0 : 2000);
        [host.view scrollToPlaylistIndex:anchor.index pixelOffset:anchor.offset];
        CHECK_DOUBLE_EQ(clipOriginY(host), top, "applied, the same top");
        const Anchor again = anchorOf(host.view);
        CHECK(again.found && again.index == anchor.index && again.offset == anchor.offset, "read again, the same anchor");
    }

    g_context = "the hint";
    scrollTo(host, 500);
    [host.view scrollToPlaylistIndex:13 pixelOffset:25];  // a positive offset: no item's top is at the top
    const double applied = clipOriginY(host);
    CHECK_DOUBLE_EQ(applied, grid.yOfIndex(13) + 25, "applied");
    const Anchor hinted = anchorOf(host.view);
    CHECK(hinted.found && hinted.index == 13 && hinted.offset == 25, "read back as applied, not GridLayout's own");
    scrollTo(host, applied + 1);
    const Anchor moved = anchorOf(host.view);
    CHECK(moved.found && moved.offset <= 0, "a scroll since: GridLayout's own");
    CHECK_EQ(moved.index, grid.anchorAt(applied + 1).index, "the first item at or below the new top");

    g_context = "the hint, clamped at the end";
    [host.view scrollToPlaylistIndex:299 pixelOffset:0];
    CHECK_DOUBLE_EQ(clipOriginY(host), maxScroll(host), "the last track: as far as the document goes");
    const Anchor end = anchorOf(host.view);
    CHECK(end.found && end.index == 299 && end.offset == 0, "the read is the anchor applied");

    g_context = "the hint, a new layout";
    [host.view scrollToPlaylistIndex:40 pixelOffset:-10];
    showGrid(host, gridSettings(), rawGroups(60, 5));
    const Anchor rebuilt = anchorOf(host.view);
    CHECK(rebuilt.found && rebuilt.offset <= 0, "a new layout generation: GridLayout's own");
}

// From List, the anchor the controller hands over (re-based by anchorAcrossStyles with no header either side) puts the
// track's tile row at the top, or the few points List had above the track below it.
void testListAnchorLandsOnTheTileRow() {
    const simplaylist::GroupLayout raw = rawGroups(60, 5);
    const simplaylist::SimPlaylistSettings list = settings();
    for (CGFloat top : {(CGFloat)0, (CGFloat)140, (CGFloat)1000, (CGFloat)2345}) {
        g_context = "List to Grid, y " + std::to_string((long)top);
        HostedView host = hostedView(kVisible, list);
        [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(list), 0)];
        scrollTo(host, top);
        const Anchor captured = anchorOf(host.view);
        CHECK(captured.found, "List's anchor");
        const simplaylist::ScrollAnchor rebased =
            simplaylist::anchorAcrossStyles(simplaylist::ScrollAnchor{(size_t)captured.index, captured.offset}, false, 0);

        showGrid(host, gridSettings(), raw);
        [host.view scrollToPlaylistIndex:(NSInteger)rebased.index pixelOffset:rebased.offset];
        const GridLayout grid = expectedGrid(host.view, 400);
        const long row = grid.groupOf(captured.index) / grid.columns();
        const double rowTop = grid.rowTop(row);
        const double expected = std::clamp(rowTop + std::min(captured.offset, 0.0), 0.0, maxScroll(host));
        CHECK_DOUBLE_EQ(clipOriginY(host), expected, "the track's tile row top, less List's offset above it");
        CHECK(rowTop - clipOriginY(host) >= 0 && rowTop - clipOriginY(host) <= 80, "at or a little below the top");
        CHECK(NSIntersectsRect(rectOf(grid.tileRect(grid.groupOf(captured.index))), host.view.visibleRect),
              "its tile in view");
    }
}

// A point's row is a playlist index: a detected tile's cover or caption gives its group's first track; the gaps, a
// margin and an estimated tile give nothing.
void testIndexAtPoint() {
    g_context = "index at a point";
    HostedView host = gridView(NSMakeSize(400, 700), gridSettings(), rawSmallWindow(), 8);
    const GridLayout grid = expectedGrid(host.view, 400);
    const NSRect cover2 = rectOf(grid.coverRect(2));
    const NSRect caption3 = rectOf(grid.captionRect(3));
    CHECK_EQ([host.view rowAtPoint:NSMakePoint(NSMidX(cover2), NSMidY(cover2))], 16, "a cover: its group's start");
    CHECK_EQ([host.view rowAtPoint:NSMakePoint(NSMidX(caption3), NSMidY(caption3))], 20, "a caption: its group's start");
    CHECK_EQ([host.view rowAtPoint:NSMakePoint(NSMidX(cover2), NSMinY(cover2) - 4)], -1, "the gap above a cover");
    CHECK_EQ([host.view rowAtPoint:NSMakePoint(NSMidX(cover2), NSMaxY(cover2) + 3)], -1, "the gap under it");
    CHECK_EQ([host.view rowAtPoint:NSMakePoint(NSMaxX(cover2) + 10, NSMidY(cover2))], -1, "between tiles");
    CHECK_EQ([host.view rowAtPoint:NSMakePoint(8, NSMidY(cover2))], -1, "the margin");
    const NSRect estimated = rectOf(grid.coverRect(0));
    CHECK_EQ([host.view rowAtPoint:NSMakePoint(NSMidX(estimated), NSMidY(estimated))], -1, "an estimated tile");
    CHECK_EQ([host.view playlistIndexForRow:20], 20, "and a row is the index");
    CHECK(NSEqualRects([host.view rectForRow:21], rectOf(grid.itemRectOfIndex(21))), "a track's rect: its tile's column");
    CHECK_DOUBLE_EQ([host.view yOffsetForRow:21], grid.yOfIndex(21), "its top: its tile row's");
    CHECK(NSEqualRects([host.view rectForRow:40], NSZeroRect), "past the end: none");
}

// With no groups every track is a List row across the clip, drawn by List's row code: column values, no art.
void testNoGroupsDrawsRows() {
    g_context = "no groups";
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    HostedView host = gridView(kVisible, gridSettings(), rawFlat(50));
    host.source.artImage = solidCover();
    CHECK_DOUBLE_EQ(NSHeight(host.view.frame), 50 * kRow, "tracks x 22");
    CHECK(NSEqualRects([host.view rectForRow:3], NSMakeRect(0, 3 * kRow, 400, kRow)), "a row across the width");
    CHECK_EQ([host.view rowAtPoint:NSMakePoint(200, 3 * kRow + 5)], 3, "a point's row");
    [host.source.valuesAsked removeAllObjects];
    const Bitmap bitmap = drawSlice(host.view, NSMakeRect(0, 0, 400, 300), kLight);
    CHECK(host.source.valuesAsked.count > 0 && host.source.valuesAsked.count <= 15, "column values for the rows in view");
    CHECK_EQ(host.source.rowsAsked.count, (NSUInteger)0, "no Rows text");
    CHECK_EQ(host.source.artAsked.count, (NSUInteger)0, "no art");
    CHECK(inkCount(bitmap, 0, 3 * kRow, 60, 4 * kRow, background, 24) > 0, "a row's text from the left");
    CHECK(NSIsEmptyRect(host.view.artColumnRectInView), "no covers for an arrival to redraw");
    [host.view applySelection:[NSIndexSet indexSetWithIndex:4]];
    const Bitmap selected = drawSlice(host.view, NSMakeRect(0, 0, 400, 300), kLight);
    CHECK(sameRGB(selected.at(1, 4 * kRow + 11), resolved([NSColor selectedContentBackgroundColor], kLight), 1),
          "a selected row filled from x 0");
}

// The art plan: GridLayout's art window for the visible rect, half a screen each way; the arrival redraws the visible
// rect, and the full width above and below it is marked.
void testArtPlanAndMarks() {
    g_context = "art plan";
    HostedView host = gridView(kVisible, gridSettings(), rawWideWindow(), 10, [GridPlanRecordingSource class]);
    GridPlanRecordingSource *source = (GridPlanRecordingSource *)host.source;
    const GridLayout grid = expectedGrid(host.view, 400);
    scrollTo(host, 1000);
    drawSlice(host.view, NSMakeRect(0, 1000, kVisible.width, kVisible.height), kLight);
    const simplaylist::GridArtWindow window = grid.artGroupWindow(1000, 1300, 150, 160);
    CHECK(source.plans > 0, "a draw sends a plan");
    CHECK(NSEqualRanges(source.lastVisibleGroups, NSMakeRange((NSUInteger)window.visible.begin, (NSUInteger)window.visible.length())),
          "the detected tiles in view");
    CHECK(NSEqualRanges(source.lastGroups, NSMakeRange((NSUInteger)window.wanted.begin, (NSUInteger)window.wanted.length())),
          "and half a screen each way");
    CHECK(window.visible.length() > 0 && window.wanted.length() > window.visible.length(), "both something");

    g_context = "arrival rect and marks";
    CHECK(NSEqualRects(host.view.artColumnRectInView, NSMakeRect(0, 1000, 400, 300)), "the visible rect");
    [host.view resetCounts];
    [host.view markArtColumnOutsideView];
    CHECK_EQ(host.view.redrawRequests, 2, "above and below the view");
    CHECK(NSEqualRects(host.view.lastRedrawRect, NSMakeRect(0, 1300, 400, NSHeight(host.view.bounds) - 1300)),
          "below, the full width");
}

// The detection window's points per track (D178): a tile row over its columns times 8, never so few that the window's
// reach takes more than 1,024 tracks.
void testWindowPointsPerTrack() {
    const double screen = NSHeight(NSScreen.mainScreen.frame);
    {
        g_context = "window points per track, 400 points";
        HostedView host = gridView(kVisible, gridSettings(), rawGroups(60, 5));
        const GridLayout grid = expectedGrid(host.view, 400);
        const double perTrack = grid.tileRowHeight() / (grid.columns() * 8.0);
        CHECK_DOUBLE_EQ(host.view.windowPointsPerTrack, perTrack, "a tile row over 2 columns x 8");
        CHECK(host.view.windowPointsPerTrack < host.view.rowHeight, "more tracks a screen than List's rows");
    }
    {
        g_context = "window points per track, capped";
        HostedView host = gridView(NSMakeSize(3000, 1000), gridSettings(0), rawGroups(60, 5));
        const double reach = std::max({2.0 * 1000, screen, simplaylist::kWindowFloorPoints});
        const double perTrack = host.view.windowPointsPerTrack;
        CHECK(std::ceil(reach / perTrack) <= 1024, "the window reads at most 1,024 tracks");
        CHECK(std::ceil(reach / perTrack) >= 1023, "and the cap is what holds it");
    }
    {
        g_context = "window points per track, no groups on screen";
        HostedView host = gridView(kVisible, gridSettings(), rawFlat(50));
        HostedView grouped = gridView(kVisible, gridSettings(), rawGroups(60, 5));
        CHECK_DOUBLE_EQ(host.view.windowPointsPerTrack, grouped.view.windowPointsPerTrack,
                        "the tile rows', whatever is on screen: a window opens the next playlist");
    }
}

// The same slice twice in Grid gives the same bytes; List, then Grid, then List again in one process gives List's bytes
// back, at the top and scrolled, in light and dark.
void testRoundTripThroughGrid() {
    const simplaylist::SimPlaylistSettings list = settings();
    const simplaylist::SimPlaylistSettings grid = gridSettings();
    const simplaylist::GroupLayout raw = rawGroups(12, 5);
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        for (CGFloat top : {(CGFloat)0, (CGFloat)200}) {
            g_context = std::string("round trip, ") + ([appearance isEqualToString:kLight] ? "light" : "dark") +
                        ", y " + std::to_string((long)top);
            HostedView host = hostedView(kVisible, list);
            host.source.artImage = solidCover();
            [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(list), 0)];
            [host.view applySelection:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 2)]];
            host.view.playingIndex = 5;
            const NSRect slice = NSMakeRect(0, top, kVisible.width, kVisible.height);
            scrollTo(host, top);
            const Bitmap before = drawSlice(host.view, slice, appearance);

            showGrid(host, grid, raw);
            scrollTo(host, top);
            const Bitmap gridA = drawSlice(host.view, slice, appearance);
            const Bitmap gridB = drawSlice(host.view, slice, appearance);
            CHECK(gridA.bytes == gridB.bytes, "Grid: two draws of the slice give identical bytes");
            CHECK(gridA.bytes != before.bytes, "and not List's");

            host.view.groupColumnWidth = simplaylist_config::kDefaultGroupColumnWidth;
            [host.view applySettings:list];
            [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(list), 0)];
            scrollTo(host, top);
            const Bitmap after = drawSlice(host.view, slice, appearance);
            CHECK(after.bytes == before.bytes, "List after Grid draws List's bytes");
        }
    }
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testMetrics();
        testCoversAndEstimatedOutlines();
        testArtAskedForDetectedTilesInTheSlice();
        testSelectionRing();
        testPlayBadge();
        testDocumentSizeAtWidths();
        testWidthChangeKeepsTheAnchor();
        testGridAnchorRoundTrip();
        testListAnchorLandsOnTheTileRow();
        testIndexAtPoint();
        testNoGroupsDrawsRows();
        testArtPlanAndMarks();
        testWindowPointsPerTrack();
        testRoundTripThroughGrid();
    }
    TEST_MAIN_END();
}
