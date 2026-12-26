//
//  SimPlaylistViewGridTests.mm
//  foo_simplaylist_mac
//
//  What the Grid style draws, in the panel's list with no window (HostedView.h), against a GridLayout built here from the
//  list's groups. Pixel probes, not an image compare: a solid fake cover in each detected tile's cover rect and only an
//  outline for an estimated tile; covers looked up only for detected tiles whose cover a slice meets; the selection ring,
//  3 points for a whole group and 1 for part of one; the play badge and the echo's outlined one, over which it wins; the
//  document at three widths; with no groups List's rows; the open group's block, opened with the mouse; the captions' and
//  the open header's decoration badges; and List's bytes the same after a round trip through Grid. What clicks, keys,
//  widths, pushes and drags do is core's GridViewModelTests'. Run by Scripts/build.sh.
//
// TEST_LIBS: panel
//

#import "HostedView.h"
#import "TestHarness.h"
#import "../../../shared/UIStyles.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/GridLayout.h"
#include "../src/Core/CoreNames.h"
#include "simplaylist/PlaylistViewportSession.h"

#include <algorithm>
#include <cmath>
#include <memory>
#include <string>
#include <vector>

using namespace fixtures;

// A group's badge, "GGGG" in pure green, and the groups and rows a provider was asked about: each once.
@interface GridGroupDecorationSource : FakeViewDataSource
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *badgesAsked, *rowsDecorated;
@end

@implementation GridGroupDecorationSource
- (instancetype)init {
    self = [super init];
    if (self) {
        _badgesAsked = [NSMutableArray array];
        _rowsDecorated = [NSMutableArray array];
    }
    return self;
}
- (RowDecoration *)rowDecorationForIndex:(NSInteger)index {
    [_rowsDecorated addObject:@(index)];
    return nil;
}
- (GroupDecoration *)groupDecorationForGroup:(NSInteger)group {
    [_badgesAsked addObject:@(group)];
    GroupDecoration *decoration = [[GroupDecoration alloc] init];
    decoration.badgeText = @"GGGG";
    decoration.badgeRGBA = 0x00FF00FF;
    return decoration;
}
@end

namespace {

// "-" for none, else "a-b,c" with each range's last index.
NSString *rangesOf(NSIndexSet *set) {
    NSMutableString *text = [NSMutableString string];
    [set enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
        if (text.length > 0) [text appendString:@","];
        if (range.length == 1) {
            [text appendFormat:@"%lu", (unsigned long)range.location];
        } else {
            [text appendFormat:@"%lu-%lu", (unsigned long)range.location, (unsigned long)(NSMaxRange(range) - 1)];
        }
    }];
    return text.length > 0 ? text : @"-";
}

}  // namespace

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
    std::vector<int64_t> starts;
    std::vector<std::string> headers;
    for (NSInteger g = 0; g < groups; g++) {
        starts.push_back(g * size);
        headers.push_back("Album " + std::to_string(g));
    }
    return simplaylist::makeGroupLayout((size_t)(groups * size), (size_t)(groups * size), starts, headers, {}, {});
}

// 40 tracks, detection over [16, 24) with groups at 16 and 20: with K 8, estimated groups at 0, 8, 24 and 32. Six
// tiles, the detected ones third and fourth.
simplaylist::GroupLayout rawSmallWindow() {
    simplaylist::GroupLayout window;
    window.itemCount = 40;
    window.detectedBegin = 16;
    window.detectedEnd = 24;
    window.groupStarts = {16, 20};
    window.groupHeaders = {"Album X", "Album Y"};
    return window;
}

// 200 tracks, detection over [80, 120) with groups every 5: with K 10, eight estimated groups either side. 24 tiles,
// the detected ones 8 to 15.
simplaylist::GroupLayout rawWideWindow() {
    simplaylist::GroupLayout window;
    window.itemCount = 200;
    window.detectedBegin = 80;
    window.detectedEnd = 120;
    std::vector<int64_t> starts;
    std::vector<std::string> headers;
    for (NSInteger start = 80; start < 120; start += 5) {
        starts.push_back(start);
        headers.push_back("Album " + std::to_string(start));
    }
    window.groupStarts = starts;
    window.groupHeaders = headers;
    return window;
}

simplaylist::GroupLayout rawFlat(size_t items) {
    return simplaylist::makeGroupLayout(items, items, {}, {}, {}, {});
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
        host.source = source;
        host.view.dataSource = source;
    }
    showGrid(host, s, raw, estimatedK);
    return host;
}

// What the view should be laying out: a GridLayout of its groups at that width, with its metrics.
GridLayout expectedGrid(SimPlaylistPanelList *view, double width) {
    simplaylist::GridInputs inputs;
    const jl::simplaylist::LayoutModel &rows = view.at.rows();
    inputs.itemCount = view.itemCount;
    const std::vector<int64_t> starts(rows.groupStarts().begin(), rows.groupStarts().end());
    inputs.groupStarts = std::make_shared<const std::vector<int64_t>>(starts);
    const auto detected = rows.detectedGroups;
    inputs.detectedBegin = (long)detected.begin;
    inputs.detectedEnd = (long)detected.end;
    inputs.contentWidth = width;
    inputs.metrics = view.grid_layout->metrics();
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
    return sameRGB(bitmap.at(NSMinX(cover) + 5, NSMinY(cover) + 5), kMagenta, 2) &&
           sameRGB(bitmap.at(NSMidX(cover), NSMidY(cover)), kMagenta, 2) &&
           sameRGB(bitmap.at(NSMaxX(cover) - 6, NSMaxY(cover) - 6), kMagenta, 2);
}

// A detected tile shows its cover; an estimated one an outline, empty inside, and no caption; art is asked for the
// detected tiles alone, once each.
void testCoversAndEstimatedOutlines() {
    g_context = "covers and outlines";
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    HostedView host = gridView(NSMakeSize(400, 700), gridSettings(), rawSmallWindow(), 8);
    host.source.artImage = solidCover();
    CHECK_EQ(host.view.at.rows().groupStarts().size(), (size_t)6, "two detected groups and four estimated around them");
    const GridLayout grid = expectedGrid(host.view, 400);
    CHECK_EQ(grid.columns(), 2, "two columns at 400 points");
    const Bitmap bitmap = drawHosted(host.view, host.view.bounds, kLight);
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
            CHECK_EQ(inkCount(bitmap, NSMinX(cover) + 5, NSMinY(cover) + 5, NSMaxX(cover) - 5, NSMaxY(cover) - 5, background, 2),
                     0, "nor a placeholder: empty inside");
            CHECK(inkCount(bitmap, NSMinX(cover), NSMinY(cover), NSMaxX(cover), NSMinY(cover) + 1, background, 2) > 100,
                  "an outline along its top");
            CHECK_EQ(inkCount(bitmap, NSMinX(caption), NSMinY(caption), NSMaxX(caption), NSMaxY(caption), background, 2), 0,
                     "and no caption");
        }
    }
    g_context = "covers and outlines";
    checkArray(host.source.artAsked, (@[ @16, @20, @16, @20 ]), "art asked for the detected groups' starts alone, once each ahead and in the draw");
    CHECK_EQ(magentaCount(bitmap, NSMakeRect(0, 0, 16, 700)), 0, "nothing in the left margin");
}

// Art is asked only for the detected tiles whose cover the slice meets, by their first index.
void testArtAskedForDetectedTilesInTheSlice() {
    HostedView host = gridView(kVisible, gridSettings(), rawWideWindow(), 10);
    CHECK_EQ(host.view.at.rows().groupStarts().size(), (size_t)24, "24 groups, 8 of them detected");
    const GridLayout grid = expectedGrid(host.view, 400);
    for (CGFloat top : {(CGFloat)0, (CGFloat)654, (CGFloat)760, (CGFloat)1100, (CGFloat)1500}) {
        g_context = "art asked, slice from y " + std::to_string((long)top);
        scrollTo(host, top);
        [host.source.artAsked removeAllObjects];
        const NSRect slice = NSMakeRect(0, top, kVisible.width, kVisible.height);
        drawHosted(host.view, slice, kLight);
        NSMutableArray<NSNumber *> *expected = [NSMutableArray array];
        for (long g = 0; g < grid.groupCount(); g++) {
            if (grid.isDetected(g) && NSIntersectsRect(rectOf(grid.coverRect(g)), slice)) {
                [expected addObject:@(grid.groupStart(g))];
            }
        }
        NSArray<NSNumber *> *asked = host.source.artAsked;  // ahead first, then what it draws
        CHECK(asked.count >= expected.count, "asked");
        if (asked.count < expected.count) continue;
        checkArray([asked subarrayWithRange:NSMakeRange(asked.count - expected.count, expected.count)], expected, "the detected tiles the slice meets, each once");
    }
    g_context = "art asked, a slice with estimated and detected tiles";
    scrollTo(host, 654);
    [host.source.artAsked removeAllObjects];
    drawHosted(host.view, NSMakeRect(0, 654, kVisible.width, kVisible.height), kLight);
    checkArray(host.source.artAsked, (@[ @80, @85, @90, @95, @80, @85 ]), "tile row 3's estimated tiles asked nothing, row 4's detected did");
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
        const Bitmap bitmap = drawHosted(host.view, host.view.bounds, appearance);
        const RGBA accent = resolved([NSColor controlAccentColor], appearance);
        const RGBA background = resolved([NSColor controlBackgroundColor], appearance);

        const NSRect whole = rectOf(grid.coverRect(1));
        CHECK(sameRGB(bitmap.at(NSMinX(whole) - 4.5, NSMidY(whole)), accent, 2), "a whole group: the ring 4 points out");
        CHECK(sameRGB(bitmap.at(NSMinX(whole) - 2.5, NSMidY(whole)), accent, 2), "from 2");
        CHECK(sameRGB(bitmap.at(NSMinX(whole) - 4.5, NSMinY(whole) - 4.5), background, 2), "the ring leaves the outer corner clear");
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
    const Bitmap bitmap = drawHosted(host.view, host.view.bounds, kLight);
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

// The echo (p7-design W17, D225): -1 draws what a view that never had one draws; at a track, its group's cover carries an
// outlined badge where the play badge goes: the accent ring at the disc's edge, a dark wash inside it where the play
// badge is solid accent, the cover elsewhere; no other cover changes; and on the playing group the play badge wins.
void testEchoBadge() {
    g_context = "echo badge";
    HostedView plain = gridView(NSMakeSize(400, 500), gridSettings(), rawGroups(6, 5));
    plain.source.artImage = solidCover();
    CHECK_EQ(plain.view.echoIndex, -1, "none by default");
    const Bitmap before = drawHosted(plain.view, plain.view.bounds, kLight);

    HostedView host = gridView(NSMakeSize(400, 500), gridSettings(), rawGroups(6, 5));
    host.source.artImage = solidCover();
    host.view.echoIndex = 7;  // group 1
    const GridLayout grid = expectedGrid(host.view, 400);
    const Bitmap bitmap = drawHosted(host.view, host.view.bounds, kLight);
    host.view.echoIndex = -1;
    CHECK(drawHosted(host.view, host.view.bounds, kLight).bytes == before.bytes, "-1, set back, draws today's bytes");

    const RGBA accent = resolved([NSColor controlAccentColor], kLight);
    const NSRect echoed = rectOf(grid.coverRect(1));
    // The disc is 24 points, 6 in from the corner, its centre 18 in: the ring 2 points wide at its edge, 10 to 12 out.
    CHECK(sameRGB(bitmap.at(NSMinX(echoed) + 7.5, NSMaxY(echoed) - 18.5), accent, 8), "the accent ring at the disc's edge");
    const RGBA inside = bitmap.at(NSMinX(echoed) + 9.5, NSMaxY(echoed) - 18.5);
    CHECK(!sameRGB(inside, accent, 30), "inside it, where the play badge is solid accent, no accent fill");
    CHECK(!sameRGB(inside, kMagenta, 30), "but a wash over the cover");
    CHECK(sameRGB(bitmap.at(NSMinX(echoed) + 5, NSMinY(echoed) + 5), kMagenta, 2) &&
              sameRGB(bitmap.at(NSMidX(echoed), NSMidY(echoed)), kMagenta, 2),
          "the cover elsewhere as it was");
    for (long g = 0; g < 6; g++) {
        if (g == 1) continue;
        const NSRect other = rectOf(grid.coverRect(g));
        if (!NSIntersectsRect(other, host.view.bounds)) continue;
        CHECK(sameRGB(bitmap.at(NSMinX(other) + 9.5, NSMaxY(other) - 18.5), kMagenta, 2), "no badge on another cover");
    }

    host.view.playingIndex = 6;  // group 1 too
    host.view.echoIndex = 7;
    const Bitmap both = drawHosted(host.view, host.view.bounds, kLight);
    CHECK(sameRGB(both.at(NSMinX(echoed) + 9.5, NSMaxY(echoed) - 18.5), accent, 2),
          "the playing group's own badge wins over the echo's");
    host.view.echoIndex = -1;
    CHECK(drawHosted(host.view, host.view.bounds, kLight).bytes == both.bytes, "the same bytes as the play badge alone");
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
    const Bitmap bitmap = drawHosted(host.view, NSMakeRect(0, 0, 400, 300), kLight);
    CHECK(host.source.valuesAsked.count > 0 && host.source.valuesAsked.count <= 15, "column values for the rows in view");
    CHECK_EQ(host.source.rowsAsked.count, (NSUInteger)0, "no Rows text");
    CHECK_EQ(host.source.artAsked.count, (NSUInteger)0, "no art");
    CHECK(inkCount(bitmap, 0, 3 * kRow, 60, 4 * kRow, background, 24) > 0, "a row's text from the left");
    CHECK(NSIsEmptyRect(host.view.artColumnRectInView), "no covers for an arrival to redraw");
    [host.view applySelection:[NSIndexSet indexSetWithIndex:4]];
    const Bitmap selected = drawHosted(host.view, NSMakeRect(0, 0, 400, 300), kLight);
    CHECK(sameRGB(selected.at(1, 4 * kRow + 11), refinedSelection(kLight), 1),
          "a selected row filled from x 1");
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
            const Bitmap before = drawHosted(host.view, slice, appearance);

            showGrid(host, grid, raw);
            scrollTo(host, top);
            const Bitmap gridA = drawHosted(host.view, slice, appearance);
            const Bitmap gridB = drawHosted(host.view, slice, appearance);
            CHECK(gridA.bytes == gridB.bytes, "Grid: two draws of the slice give identical bytes");
            CHECK(gridA.bytes != before.bytes, "and not List's");

            host.view.groupColumnWidth = simplaylist_config::kDefaultGroupColumnWidth;
            [host.view applySettings:list];
            [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(list), 0)];
            scrollTo(host, top);
            const Bitmap after = drawHosted(host.view, slice, appearance);
            CHECK(after.bytes == before.bytes, "List after Grid draws List's bytes");
        }
    }
}

#pragma mark - Y11: the open group and Grid's input

// Where a point in the view is in the root's coordinates, which with no window is the scroll view's, unflipped: what an
// event's locationInWindow holds (SimPlaylistViewListGoldenTests, D135).
NSPoint rootPointFor(const HostedView &host, NSPoint viewPoint) {
    return NSMakePoint(viewPoint.x, host.view.viewportHeight - (viewPoint.y - clipOriginY(host)));
}

NSEvent *mouseEvent(NSEventType type, NSPoint rootPoint, NSEventModifierFlags modifiers, NSInteger clickCount) {
    const bool up = type == NSEventTypeLeftMouseUp || type == NSEventTypeRightMouseUp;
    return [NSEvent mouseEventWithType:type
                              location:rootPoint
                         modifierFlags:modifiers
                             timestamp:0
                          windowNumber:0
                               context:nil
                           eventNumber:0
                            clickCount:clickCount
                              pressure:up ? 0 : 1];
}

struct GridInput {
    HostedView host;

    SimPlaylistPanelList *view() const { return host.view; }
    const GridLayout &grid() const { return *host.view.grid_layout; }
    long open() const { return grid().openGroup(); }

    void press(NSPoint viewPoint, NSEventModifierFlags modifiers = 0, NSInteger clicks = 1) const {
        [view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, rootPointFor(host, viewPoint), modifiers, clicks)];
    }
    void release(NSPoint viewPoint, NSEventModifierFlags modifiers = 0, NSInteger clicks = 1) const {
        [view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, rootPointFor(host, viewPoint), modifiers, clicks)];
    }
    void click(NSPoint viewPoint, NSEventModifierFlags modifiers = 0, NSInteger clicks = 1) const {
        // The press and the release at the same place on screen: the root point, wherever the press scrolled the view.
        const NSPoint root = rootPointFor(host, viewPoint);
        [view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, root, modifiers, clicks)];
        [view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, root, modifiers, clicks)];
    }
    // The centre of a group's cover, and of a track's row in the open block, as the view lays them out now.
    NSPoint cover(long group) const {
        const NSRect rect = rectOf(grid().coverRect(group));
        return NSMakePoint(NSMidX(rect), NSMidY(rect));
    }
    NSPoint row(long index) const {
        const NSRect rect = [view() rectForRow:index];
        return NSMakePoint(NSMidX(rect), NSMidY(rect));
    }
    NSString *selection() const { return rangesOf(view().selectedIndices); }
    double screenY(long group) const { return grid().rowTop(group / grid().columns()) - clipOriginY(host); }
};

GridInput inputView(NSSize visible, const simplaylist::GroupLayout &raw, size_t estimatedK = 0,
                    const simplaylist::SimPlaylistSettings &s = gridSettings()) {
    GridInput input;
    input.host = gridView(visible, s, raw, estimatedK);
    return input;
}

// Two strings the same, both printed when they aren't.
#define CHECK_TEXT(actual, expected, what)                                                                   \
    do {                                                                                                     \
        g_checks++;                                                                                          \
        NSString *chk_a = (actual);                                                                          \
        NSString *chk_e = (expected);                                                                        \
        if (![chk_a isEqualToString:chk_e]) {                                                                \
            g_failures++;                                                                                    \
            printf("FAIL %s:%d [%s] %s: got %s, expected %s\n", __FILE__, __LINE__, g_context.c_str(), what, \
                   chk_a.UTF8String, chk_e.UTF8String);                                                      \
        }                                                                                                    \
    } while (0)

// A plain click on a tile selects its group and, as the mouse comes up, opens it under its row of tiles: the document
// grows by the block, the tile row stays at its screen y. A second click closes it, and the document is as it was.
void testClickOpensAndCloses() {
    g_context = "a click opens";
    GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
    const long g = 6;  // row 3, the first column
    scrollTo(in.host, in.grid().rowTop(3) - 40);
    const double height = NSHeight(in.view().frame);
    CHECK_DOUBLE_EQ(in.screenY(g), 40, "the tile row 40 points down");
    in.press(in.cover(g));
    CHECK_TEXT(in.selection(), @"30-34", "the press selects the group");
    CHECK_EQ(in.open(), -1, "and opens nothing yet");
    in.release(in.cover(g));
    CHECK_EQ(in.open(), g, "the mouse coming up opens it");
    const double block = in.grid().openBlockHeight();
    CHECK_DOUBLE_EQ(block, (kRow + 10) + 5 * kRow + 12, "a header, its five tracks and the pad");
    CHECK_DOUBLE_EQ(NSHeight(in.view().frame), height + block, "the document grows by the block");
    CHECK_DOUBLE_EQ(in.screenY(g), 40, "the tile row where it was");
    CHECK_DOUBLE_EQ(in.grid().openBlockTop(), in.grid().rowTop(3) + in.grid().tileRowHeight(), "the block right under the row");
    CHECK_EQ([in.view() rowAtPoint:in.row(32)], 32, "its tracks are rows of their own");
    CHECK(NSEqualRects([in.view() rectForRow:32], NSMakeRect(0, in.grid().openTracksTop() + 2 * kRow, 400, kRow)),
          "across the width");
    CHECK_TEXT(in.selection(), @"30-34", "the group still selected");

    g_context = "a second click closes";
    in.click(in.cover(g));
    CHECK_EQ(in.open(), -1, "closed");
    CHECK_DOUBLE_EQ(NSHeight(in.view().frame), height, "the document as it was");
    CHECK_DOUBLE_EQ(in.screenY(g), 40, "the tile row where it was");

    g_context = "another tile, with one open above it";
    GridInput tall = inputView(NSMakeSize(400, 900), rawGroups(60, 5));
    scrollTo(tall.host, tall.grid().rowTop(1) - 10);
    tall.click(tall.cover(2));  // row 1
    CHECK_EQ(tall.open(), 2, "row 1's tile open");
    const double before = tall.screenY(4);  // row 2, under the block
    CHECK(before > 300 && before < 500, "row 2 in view under it");
    tall.click(tall.cover(4));
    CHECK_EQ(tall.open(), 4, "one group open at a time");
    CHECK_DOUBLE_EQ(tall.screenY(4), before, "the clicked tile row kept its screen y as the block above it went");
    CHECK_DOUBLE_EQ(NSHeight(tall.view().frame), height + block, "one block");
}

// The open block: a band in the alternate row colour, none under glass; the header's text; List's rows, column values
// for the open group's tracks alone, with their decorations prepared within the group.
void testOpenBlockDraws() {
    g_context = "the open block";
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    // A blend, made from the dynamic colours as the appearance current where it's made has them, as the draw makes it.
    __block RGBA band;
    [[NSAppearance appearanceNamed:kLight] performAsCurrentDrawingAppearance:^{
        band = resolved(fb2k_ui::alternateRowColor(), kLight);
    }];
    GridInput in = inputView(NSMakeSize(400, 700), rawGroups(12, 5));
    GridGroupDecorationSource *source = [[GridGroupDecorationSource alloc] init];
    in.host.source = source;
    in.view().dataSource = source;
    in.view().decorationsEnabled = YES;
    in.click(in.cover(1));
    const GridLayout &grid = in.grid();
    [source.valuesAsked removeAllObjects];
    const Bitmap bitmap = drawHosted(in.view(), NSMakeRect(0, 0, 400, 700), kLight);
    const double padY = grid.openBlockTop() + grid.openBlockHeight() - 6;
    CHECK(sameRGB(bitmap.at(200, padY), band, 1), "the pad in the band's colour");
    CHECK(!sameRGB(band, background, 0), "which isn't the background's");
    CHECK(sameRGB(bitmap.at(200, grid.openBlockTop() - 3), background, 1), "above the block, the background");
    const double headerTop = grid.openBlockTop();
    CHECK(inkCount(bitmap, 8, headerTop, 120, headerTop + grid.metrics().openHeaderHeight, band, 24) > 20, "the header's text");
    checkArray(source.valuesAsked, (@[ @5, @6, @7, @8, @9 ]), "column values for the open group's tracks alone");
    const double row7 = grid.openTracksTop() + 2 * kRow;
    CHECK(inkCount(bitmap, 0, row7, 120, row7 + kRow, band, 24) > 0, "a track's text");
    checkArray(source.rowsDecorated, (@[ @5, @6, @7, @8, @9 ]), "decorations for the open group's rows, within the group");
    [in.view() applySelection:[NSIndexSet indexSetWithIndex:7]];
    const Bitmap selected = drawHosted(in.view(), NSMakeRect(0, 0, 400, 700), kLight);
    CHECK(sameRGB(selected.at(1, row7 + kRow / 2), refinedSelection(kLight), 1),
          "a selected open track filled from x 1, as a List row with no group column");

    g_context = "the open block under glass";
    simplaylist::SimPlaylistSettings glass = gridSettings();
    glass.glass = true;
    GridInput clear = inputView(NSMakeSize(400, 700), rawGroups(12, 5), 0, glass);
    clear.click(clear.cover(1));
    const Bitmap behind = drawHosted(clear.view(), NSMakeRect(0, 0, 400, 700), kLight);
    const double clearPad = clear.grid().openBlockTop() + clear.grid().openBlockHeight() - 6;
    CHECK_EQ(behind.at(200, clearPad).a, 0, "no band: nothing drawn in the pad");
}

// A caption's badge (Y9) and the open block's header's (Y11) are the decoration cache's, which only a preparation fills:
// Grid's model has no header rows, so the draw asks for the groups of the tiles it meets, detected ones only, one tile row
// each way, and the open group with its header. The badge then shows; never before it's prepared, never with decorations
// off. List's draw asks for no group range in header styles 0, 1 and 2, whose header rows are in its row range; style 3's
// asks (p9s-design G2) are SimPlaylistViewDrawTests'.
void testCaptionBadges() {
    const RGBA green = {0, 255, 0, 255};
    const auto greenCount = [&](const Bitmap &bitmap, NSRect rect) {
        int count = 0;
        for (CGFloat y = NSMinY(rect); y < NSMaxY(rect); y++) {
            for (CGFloat x = NSMinX(rect); x < NSMaxX(rect); x++) {
                if (sameRGB(bitmap.at(x, y), green, 40)) count++;
            }
        }
        return count;
    };
    g_context = "caption badges";
    GridInput in = inputView(NSMakeSize(400, 700), rawSmallWindow(), 8);
    GridGroupDecorationSource *source = [[GridGroupDecorationSource alloc] init];
    in.host.source = source;
    in.view().dataSource = source;
    const GridLayout &grid = in.grid();
    const NSRect all = NSMakeRect(0, 0, 400, 700);

    const Bitmap off = drawHosted(in.view(), all, kLight);
    CHECK_EQ(source.badgesAsked.count, (NSUInteger)0, "decorations off: no badge asked");
    CHECK_EQ(greenCount(off, rectOf(grid.captionRect(2))), 0, "no badge");

    in.view().decorationsEnabled = YES;
    const Bitmap on = drawDecorated(in.view(), all, kLight);
    checkArray(source.badgesAsked, (@[ @2, @3 ]), "asked for the detected tiles in view, estimated ones left out");
    for (long g = 0; g < grid.groupCount(); g++) {
        g_context = "caption badges, tile " + std::to_string(g);
        const NSRect caption = rectOf(grid.captionRect(g));
        if (grid.isDetected(g)) {
            CHECK(greenCount(on, caption) > 10, "the badge in the caption, in its colour");
        } else {
            CHECK_EQ(greenCount(on, caption), 0, "an estimated tile: no caption, no badge");
        }
    }
    g_context = "caption badges";

    g_context = "a slice's preparation";
    [source.badgesAsked removeAllObjects];
    in.view().decorationsEnabled = NO;  // nothing is kept
    in.view().decorationsEnabled = YES;
    drawDecorated(in.view(), NSMakeRect(0, NSMaxY(rectOf(grid.tileRect(1))) - 5, 400, 5), kLight);
    checkArray(source.badgesAsked, (@[ @2, @3 ]),
          "a strip at the bottom of tile row 0: row 0's tiles and a tile row each way, the detected ones");

    g_context = "the open block's header badge";
    in.click(in.cover(2));
    CHECK_EQ(in.open(), 2, "group 2 open");
    const GridLayout &open = in.grid();
    const NSRect header = NSMakeRect(0, open.openBlockTop(), 400, open.metrics().openHeaderHeight);
    [source.badgesAsked removeAllObjects];
    in.view().decorationsEnabled = NO;
    in.view().decorationsEnabled = YES;
    const Bitmap headerOnly = drawDecorated(in.view(), header, kLight);
    CHECK([source.badgesAsked containsObject:@2],
          "a draw of the header alone prepares the open group");
    CHECK(greenCount(headerOnly, header) > 10, "and its badge shows in the header");
}

// List's bytes after a round trip through Grid with a group open: List draws nothing of it.
void testListRoundTripWithAGroupOpen() {
    g_context = "List round trip with a group open";
    const simplaylist::SimPlaylistSettings list = settings();
    const simplaylist::GroupLayout raw = rawGroups(12, 5);
    HostedView host = hostedView(kVisible, list);
    host.source.artImage = solidCover();
    [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(list), 0)];
    const NSRect slice = NSMakeRect(0, 0, kVisible.width, kVisible.height);
    const Bitmap before = drawHosted(host.view, slice, NSAppearanceNameDarkAqua);
    showGrid(host, gridSettings(), raw);
    GridInput in;
    in.host = host;
    in.click(in.cover(1));
    CHECK_EQ(in.open(), 1, "a group open in Grid");
    [host.view deselectAll];
    host.view.groupColumnWidth = simplaylist_config::kDefaultGroupColumnWidth;
    [host.view applySettings:list];
    [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(list), 0)];
    scrollTo(host, 0);
    host.view.focusIndex = -1;
    const Bitmap after = drawHosted(host.view, slice, NSAppearanceNameDarkAqua);
    CHECK(after.bytes == before.bytes, "List draws List's bytes, the open group kept for Grid");
}

}  // namespace

int main() {
    @autoreleasepool {
        startHostedViews();
        testCoversAndEstimatedOutlines();
        testArtAskedForDetectedTilesInTheSlice();
        testSelectionRing();
        testPlayBadge();
        testEchoBadge();
        testDocumentSizeAtWidths();
        testNoGroupsDrawsRows();
        testRoundTripThroughGrid();
        testClickOpensAndCloses();
        testOpenBlockDraws();
        testCaptionBadges();
        testListRoundTripWithAGroupOpen();
    }
    TEST_MAIN_END();
}
