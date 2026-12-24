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
//  selection ring, 3 points for a whole group and 1 for part of one; the play badge; the echo's outlined badge (W17), none
//  at -1, unlike the play badge, which wins on its own group. Geometry: the document as tall as
//  GridLayout says at clip widths of 400, 800 and 1,600 and always the clip's width; a width change across a column
//  threshold keeps the anchor's item at its screen y, one within a threshold keeps the height; a Grid anchor read, left
//  and applied comes back exactly, and so does the hint; a List anchor lands on its track's tile row; a point's row is a
//  tile's first track or nothing. With no groups every track is a List row. The art plan (with album colors, the
//  open group's cover deep in its block), the arrival rect and its marks, and the detection window's points per track
//  (D178). And List's bytes the same after a round trip through
//  Grid in the same process. Y11's open group and input, with keys on estimated tiles, a tile's press across a
//  playlist switch or a change of the tracks, a double-click on an open tile, and a press on a tile in a
//  multi-selection, which keeps it for a drag. The captions' and the open header's
//  badges, once their groups' decorations are prepared (prepareDecorationsForGroupRange:). Y12's drops through the fake
//  NSDraggingInfo: the drop row a point gives (a gap: the next group's start; the open group's block: its rows'
//  boundary; past the last tile: the end; over an estimated tile: the nearest real boundary), the index the delegate
//  receives, and the caret's redraws and pixels. The open group across edits, kept only while its first index gives the
//  track it opened on. The hint's and the open group's tracks let go of at quit (-dropPress). Art is at scale 1, as a
//  view with no window has it. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm src/Core/GroupLayout.mm
// TEST_DEPS: src/Core/SimPlaylistSettings.cpp
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "../src/UI/SimPlaylistView+Styles.h"
#import "../src/UI/SimPlaylistView+ListParts.h"
#import "../src/Core/DecorationStore.h"
#import "../../../shared/UIStyles.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/GridLayout.h"
#include "../src/Core/CoreNames.h"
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

// Records the row ranges the view asks decorations for (Y11's open rows).
@interface GridDecorationRecordingSource : FakeViewDataSource
@property (nonatomic, readonly) NSMutableArray<NSValue *> *decorationRanges;
@end

@implementation GridDecorationRecordingSource
- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForRowRange:(NSRange)rowRange {
    if (!_decorationRanges) _decorationRanges = [NSMutableArray array];
    [_decorationRanges addObject:[NSValue valueWithRange:rowRange]];
}
@end

// The decoration cache as the row provider keeps it, by hand: a group's badge, "GGGG" in pure green, only once a draw has
// asked for its group to be prepared (prepareDecorationsForGroupRange:), and the group ranges asked for, in order. Its
// row-range preparations are recorded too, to show they never name a group in Grid.
@interface GridGroupDecorationSource : FakeViewDataSource
@property (nonatomic, readonly) NSMutableArray<NSValue *> *groupRanges;
@property (nonatomic, readonly) NSMutableIndexSet *prepared;
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *badgesAsked;
@end

@implementation GridGroupDecorationSource
- (instancetype)init {
    self = [super init];
    if (self) {
        _groupRanges = [NSMutableArray array];
        _prepared = [NSMutableIndexSet indexSet];
        _badgesAsked = [NSMutableArray array];
    }
    return self;
}
- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForGroupRange:(NSRange)groupRange {
    [_groupRanges addObject:[NSValue valueWithRange:groupRange]];
    [_prepared addIndexesInRange:groupRange];
}
- (GroupDecoration *)playlistView:(SimPlaylistView *)view groupDecorationForGroup:(NSInteger)groupIndex {
    [_badgesAsked addObject:@(groupIndex)];
    if (![_prepared containsIndex:(NSUInteger)groupIndex]) return nil;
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

// The delegate for Grid's input (Y11): what a double-click plays, the menus and the drags it's asked for, one line each,
// in order. A press gets the index plus trackShift as its track, so a double-click has one to play, and a test can make
// every index another track; or with tracks set, that list's entry at the index, nil past its end, as the host's list
// after an edit; no drag source.
@interface GridInputDelegate : FakeViewDelegate
@property (nonatomic, readonly) NSMutableArray<NSString *> *log;
@property (nonatomic) NSInteger trackShift;
@property (nonatomic, copy) NSArray<NSNumber *> *tracks;
@end

@implementation GridInputDelegate

- (instancetype)init {
    self = [super init];
    if (self) _log = [NSMutableArray array];
    return self;
}

- (void)playlistView:(SimPlaylistView *)view activateIndex:(NSInteger)playlistIndex {
    [_log addObject:[NSString stringWithFormat:@"activate %ld", (long)playlistIndex]];
}

- (id)playlistView:(SimPlaylistView *)view pressedTrackAtIndex:(NSInteger)playlistIndex {
    if (_tracks) {
        const bool inList = playlistIndex >= 0 && playlistIndex < (NSInteger)_tracks.count;
        return inList ? _tracks[(NSUInteger)playlistIndex] : nil;
    }
    return @(playlistIndex + _trackShift);
}

- (void)playlistView:(SimPlaylistView *)view
    contextMenuForIndices:(NSIndexSet *)indices
             clickedIndex:(NSInteger)clickedIndex
                  atPoint:(NSPoint)point {
    self.lastClickedIndex = clickedIndex;
    [_log addObject:[NSString stringWithFormat:@"menu %@", rangesOf(indices)]];
}

- (SimPlaylistDragSource *)playlistView:(SimPlaylistView *)view dragSourceForIndices:(NSIndexSet *)indices {
    [_log addObject:[NSString stringWithFormat:@"drag %@", rangesOf(indices)]];
    return nil;
}

// Y12: where a drop goes, as -performDragOperation: gives it.
- (void)playlistView:(SimPlaylistView *)view didReceiveDrop:(SimPlaylistDropPayload *)drop atInsertionIndex:(NSInteger)insertionIndex {
    [_log addObject:[NSString stringWithFormat:@"drop %ld", (long)insertionIndex]];
}

@end

// A track as a host's handle is held: a real object, not a tagged NSNumber, so a __weak reference to it says when the
// last holder let go. Equal by its value, as PlaylistPressedTrack is by its playlist and track.
@interface GridHeldTrack : NSObject
@property (nonatomic, readonly) NSInteger value;
- (instancetype)initWithValue:(NSInteger)value;
@end

@implementation GridHeldTrack
- (instancetype)initWithValue:(NSInteger)value {
    self = [super init];
    if (self) _value = value;
    return self;
}
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:[GridHeldTrack class]] && ((GridHeldTrack *)other).value == _value;
}
- (NSUInteger)hash {
    return (NSUInteger)_value;
}
@end

// The input delegate with a new GridHeldTrack for each track asked for, the index plus trackShift, the last one given
// kept weakly, and every one given in a weak list.
@interface GridObjectTrackDelegate : GridInputDelegate
@property (nonatomic, weak) id lastTrack;
@property (nonatomic, readonly) NSPointerArray *given;
// How many of the tracks given are still alive, read inside a pool so the read keeps none.
- (NSUInteger)aliveCount;
@end

@implementation GridObjectTrackDelegate
- (instancetype)init {
    self = [super init];
    if (self) _given = [NSPointerArray weakObjectsPointerArray];
    return self;
}
- (id)playlistView:(SimPlaylistView *)view pressedTrackAtIndex:(NSInteger)playlistIndex {
    GridHeldTrack *track = [[GridHeldTrack alloc] initWithValue:playlistIndex + self.trackShift];
    self.lastTrack = track;
    [_given addPointer:(__bridge void *)track];
    return track;
}
- (NSUInteger)aliveCount {
    NSUInteger alive = 0;
    @autoreleasepool {
        for (NSUInteger i = 0; i < _given.count; i++) {
            if ([_given pointerAtIndex:i]) alive++;
        }
    }
    return alive;
}
@end

// The view's own, not in its header (as SimPlaylistViewListGoldenTests declares it), and the drop row it holds.
@interface SimPlaylistView (GridDropAccess)
- (NSInteger)dropRowForInfo:(id<NSDraggingInfo>)sender;
- (NSInteger)dropTargetRow;
@end

// Every rect a redraw is asked for, in order: CountingPlaylistView keeps only the last (Y12's caret).
@interface GridRedrawRecordingView : CountingPlaylistView
@property (nonatomic, readonly) NSMutableArray<NSValue *> *redrawRects;
@end

@implementation GridRedrawRecordingView
- (void)setNeedsDisplayInRect:(NSRect)rect {
    if (!_redrawRects) _redrawRects = [NSMutableArray array];
    [_redrawRects addObject:[NSValue valueWithRect:rect]];
    [super setNeedsDisplayInRect:rect];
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
    auto starts = std::make_shared<std::vector<int64_t>>();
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
    return sameRGB(bitmap.at(NSMinX(cover) + 5, NSMinY(cover) + 5), kMagenta, 2) &&
           sameRGB(bitmap.at(NSMidX(cover), NSMidY(cover)), kMagenta, 2) &&
           sameRGB(bitmap.at(NSMaxX(cover) - 6, NSMaxY(cover) - 6), kMagenta, 2);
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
            CHECK_EQ(inkCount(bitmap, NSMinX(cover) + 5, NSMinY(cover) + 5, NSMaxX(cover) - 5, NSMaxY(cover) - 5, background, 2),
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

// The echo (p7-design W17, D225): -1 draws what a view that never had one draws; at a track, its group's cover carries an
// outlined badge where the play badge goes: the accent ring at the disc's edge, a dark wash inside it where the play
// badge is solid accent, the cover elsewhere; no other cover changes; and on the playing group the play badge wins.
void testEchoBadge() {
    g_context = "echo badge";
    HostedView plain = gridView(NSMakeSize(400, 500), gridSettings(), rawGroups(6, 5));
    plain.source.artImage = solidCover();
    CHECK_EQ(plain.view.echoIndex, -1, "none by default");
    const Bitmap before = drawSlice(plain.view, plain.view.bounds, kLight);

    HostedView host = gridView(NSMakeSize(400, 500), gridSettings(), rawGroups(6, 5));
    host.source.artImage = solidCover();
    host.view.echoIndex = 7;  // group 1
    const GridLayout grid = expectedGrid(host.view, 400);
    const Bitmap bitmap = drawSlice(host.view, host.view.bounds, kLight);
    host.view.echoIndex = -1;
    CHECK(drawSlice(host.view, host.view.bounds, kLight).bytes == before.bytes, "-1, set back, draws today's bytes");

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
    const Bitmap both = drawSlice(host.view, host.view.bounds, kLight);
    CHECK(sameRGB(both.at(NSMinX(echoed) + 9.5, NSMaxY(echoed) - 18.5), accent, 2),
          "the playing group's own badge wins over the echo's");
    host.view.echoIndex = -1;
    CHECK(drawSlice(host.view, host.view.bounds, kLight).bytes == both.bytes, "the same bytes as the play badge alone");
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
    CHECK(sameRGB(selected.at(1, 4 * kRow + 11), refinedSelection(kLight), 1),
          "a selected row filled from x 1");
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

#pragma mark - Y11: the open group and Grid's input

const NSEventModifierFlags kCmd = NSEventModifierFlagCommand;
const NSEventModifierFlags kShift = NSEventModifierFlagShift;
const NSEventModifierFlags kCtrl = NSEventModifierFlagControl;
const NSEventModifierFlags kArrow = NSEventModifierFlagFunction | NSEventModifierFlagNumericPad;
const NSEventModifierFlags kFunction = NSEventModifierFlagFunction;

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

NSEvent *keyEvent(unichar character, unsigned short keyCode, NSEventModifierFlags modifiers) {
    NSString *characters = [NSString stringWithCharacters:&character length:1];
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:modifiers
                           timestamp:0
                        windowNumber:0
                             context:nil
                          characters:characters
         charactersIgnoringModifiers:characters
                           isARepeat:NO
                             keyCode:keyCode];
}

struct GridInput {
    HostedView host;
    GridInputDelegate *delegate = nil;

    SimPlaylistView *view() const { return host.view; }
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
    // A double-click: two clicks at one point on screen, the second with a click count of 2.
    void doubleClick(NSPoint viewPoint) const {
        const NSPoint root = rootPointFor(host, viewPoint);
        for (NSInteger clicks : {1, 2}) {
            [view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, root, 0, clicks)];
            [view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, root, 0, clicks)];
        }
    }
    void rightClick(NSPoint viewPoint) const {
        [view() rightMouseDown:mouseEvent(NSEventTypeRightMouseDown, rootPointFor(host, viewPoint), 0, 1)];
    }
    void key(unichar character, unsigned short keyCode, NSEventModifierFlags modifiers) const {
        [view() keyDown:keyEvent(character, keyCode, modifiers)];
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
    NSString *lastLog() const { return delegate.log.lastObject ?: @"-"; }
};

GridInput inputView(NSSize visible, const simplaylist::GroupLayout &raw, size_t estimatedK = 0,
                    const simplaylist::SimPlaylistSettings &s = gridSettings()) {
    GridInput input;
    input.host = gridView(visible, s, raw, estimatedK);
    input.delegate = [[GridInputDelegate alloc] init];
    input.host.delegate = input.delegate;
    input.host.view.delegate = input.delegate;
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

// An open whose block would end below the view scrolls down only as far as keeps the tile row in view: to the block's
// end, or with a block taller than the view, the tile row at the top.
void testOpenScrollsOnlyAsFarAsTheTileRow() {
    g_context = "an open scrolls to the block's end";
    {
        GridInput in = inputView(NSMakeSize(400, 450), rawGroups(60, 5));
        scrollTo(in.host, in.grid().rowTop(3) - 100);
        in.click(in.cover(6));
        const double blockEnd = in.grid().openBlockTop() + in.grid().openBlockHeight();
        CHECK(blockEnd - in.grid().rowTop(3) < 450, "a block that fits under the row");
        CHECK_DOUBLE_EQ(clipOriginY(in.host), blockEnd - 450, "scrolled so the block ends at the view's bottom");
        CHECK(in.screenY(6) > 0 && in.screenY(6) < 100, "the tile row moved up, still in view");
    }
    g_context = "an open taller than the view";
    {
        GridInput in = inputView(NSMakeSize(400, 300), rawGroups(20, 30));
        scrollTo(in.host, in.grid().rowTop(3) - 40);
        in.click(in.cover(6));
        CHECK(in.grid().openBlockHeight() > 300, "a block taller than the view");
        CHECK_DOUBLE_EQ(in.screenY(6), 0, "the tile row at the top, no further");
    }
    g_context = "an open that fits stays put";
    {
        GridInput in = inputView(NSMakeSize(400, 700), rawGroups(60, 5));
        scrollTo(in.host, in.grid().rowTop(3) - 20);
        const double top = clipOriginY(in.host);
        in.click(in.cover(7));
        CHECK_DOUBLE_EQ(clipOriginY(in.host), top, "no scroll");
    }
}

// A double-click on a tile plays the group from its first track (D167): the first click opens it, the second asks
// activateIndex with the group's start and leaves it open, even when the open scrolled the tile from under the mouse.
void testDoubleClickPlaysTheGroupStart() {
    g_context = "a double-click";
    {
        GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
        scrollTo(in.host, in.grid().rowTop(2) - 30);
        in.doubleClick(in.cover(5));
        CHECK_TEXT(in.lastLog(), @"activate 25", "activateIndex with the group's first track");
        CHECK_EQ(in.delegate.log.count, (NSUInteger)1, "once");
        CHECK_EQ(in.open(), 5, "and the group stays open");
        CHECK_TEXT(in.selection(), @"25-29", "selected");
    }
    g_context = "a double-click whose first click scrolled";
    {
        GridInput in = inputView(NSMakeSize(400, 300), rawGroups(20, 30));
        scrollTo(in.host, in.grid().rowTop(3) - 150);
        const NSPoint at = in.cover(6);
        const NSPoint root = rootPointFor(in.host, at);
        [in.view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, root, 0, 1)];
        [in.view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, root, 0, 1)];
        CHECK_EQ(in.open(), 6, "open");
        const NSPoint now = [in.view() convertPoint:root fromView:nil];
        CHECK(!NSPointInRect(now, rectOf(in.grid().coverRect(6))), "the open moved the tile from under the mouse");
        [in.view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, root, 0, 2)];
        [in.view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, root, 0, 2)];
        CHECK_TEXT(in.lastLog(), @"activate 180", "still the first click's group, from its first track");
        CHECK_EQ(in.open(), 6, "still open");
        CHECK_TEXT(in.selection(), @"180-209", "and selected");
    }
    g_context = "a double-click on an open tile";
    {
        GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
        scrollTo(in.host, in.grid().rowTop(2) - 30);
        in.click(in.cover(5));
        CHECK_EQ(in.open(), 5, "open");
        const double screenY = in.screenY(5);
        const NSPoint at = in.cover(5);
        const NSPoint root = rootPointFor(in.host, at);
        [in.view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, root, 0, 1)];
        [in.view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, root, 0, 1)];
        CHECK_EQ(in.open(), -1, "its first click closes it");
        [in.view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, root, 0, 2)];
        CHECK_EQ(in.open(), 5, "the second press opens it again");
        [in.view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, root, 0, 2)];
        CHECK_TEXT(in.lastLog(), @"activate 25", "activateIndex with the group's first track");
        CHECK_EQ(in.delegate.log.count, (NSUInteger)1, "once");
        CHECK_EQ(in.open(), 5, "and the group ends open");
        CHECK_DOUBLE_EQ(in.screenY(5), screenY, "its tile row where it was");
        CHECK_TEXT(in.selection(), @"25-29", "selected");
    }
    g_context = "a double-click on an open tile whose block ends below the view";
    {
        GridInput in = inputView(NSMakeSize(400, 300), rawGroups(20, 30));
        scrollTo(in.host, in.grid().rowTop(3) - 150);
        in.click(in.cover(6));
        CHECK_EQ(in.open(), 6, "open, the tile scrolled up");
        in.doubleClick(in.cover(6));
        CHECK_TEXT(in.lastLog(), @"activate 180", "the group's first track");
        CHECK_EQ(in.open(), 6, "open at the end");
        CHECK_TEXT(in.selection(), @"180-209", "and selected");
    }
    g_context = "a Cmd double-click on a closed tile";
    {
        GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
        const NSPoint root = rootPointFor(in.host, in.cover(3));
        for (NSInteger clicks : {1, 2}) {
            [in.view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, root, kCmd, clicks)];
            [in.view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, root, kCmd, clicks)];
        }
        CHECK_TEXT(in.lastLog(), @"activate 15", "plays the group's first track");
        CHECK_EQ(in.open(), -1, "and opens nothing, as a Cmd click opens nothing");
    }
    g_context = "a double-click on an open track";
    {
        GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
        in.click(in.cover(1));
        in.doubleClick(in.row(7));
        CHECK_TEXT(in.lastLog(), @"activate 7", "List's: that track");
        CHECK_EQ(in.open(), 1, "the group open");
    }
}

// A click in the open list is List's: that track alone, Cmd toggles it, Shift extends from the anchor. No open state
// changes.
void testClickInTheOpenListIsLists() {
    g_context = "a click in the open list";
    GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
    in.click(in.cover(2));
    CHECK_EQ(in.open(), 2, "open");
    in.click(in.row(12));
    CHECK_TEXT(in.selection(), @"12", "that track alone");
    CHECK_EQ(in.view().focusIndex, 12, "focused");
    CHECK_EQ(in.open(), 2, "still open");
    in.click(in.row(14), kCmd);
    CHECK_TEXT(in.selection(), @"12,14", "Cmd adds one");
    in.click(in.row(12), kCmd);
    CHECK_TEXT(in.selection(), @"14", "and takes one away");
    in.click(in.row(11));
    in.click(in.row(13), kShift);
    CHECK_TEXT(in.selection(), @"11-13", "Shift extends from the anchor");
    CHECK_EQ(in.open(), 2, "and nothing closed it");
    g_context = "a click in a gap";
    const NSRect cover = rectOf(in.grid().coverRect(0));
    in.click(NSMakePoint(NSMaxX(cover) + 10, NSMidY(cover)));
    CHECK_TEXT(in.selection(), @"-", "List's: nothing selected");
    CHECK_EQ(in.open(), 2, "and the group still open");
}

// Cmd toggles a tile's group, Shift extends to it (List's group click), and neither opens or closes it.
void testCmdAndShiftTileClicks() {
    g_context = "Cmd and Shift tile clicks";
    GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
    in.click(in.cover(1), kCmd);
    in.click(in.cover(3), kCmd);
    CHECK_TEXT(in.selection(), @"5-9,15-19", "Cmd adds the groups");
    CHECK_EQ(in.open(), -1, "and opens none");
    in.click(in.cover(1), kCmd);
    CHECK_TEXT(in.selection(), @"15-19", "Cmd on a group all selected takes it away");
    in.click(in.cover(0));
    CHECK_EQ(in.open(), 0, "a plain click opens");
    in.click(in.cover(3), kShift);
    CHECK_TEXT(in.selection(), @"0-19", "Shift extends from the anchor to the group's far edge");
    CHECK_EQ(in.view().focusIndex, 15, "the focus at its first track");
    CHECK_EQ(in.open(), 0, "and leaves the open group as it was");
}

// A right-click on a tile selects its group unless all of it is, then asks for the menu. Ctrl+click is the same. A
// right-click in the open list or a gap is List's.
void testRightClick() {
    g_context = "a right-click on a tile";
    GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
    in.rightClick(in.cover(3));
    CHECK_TEXT(in.lastLog(), @"menu 15-19", "the menu for the group's tracks");
    CHECK_EQ(in.delegate.lastClickedIndex, 15, "the track clicked: the group's first (K6)");
    CHECK_TEXT(in.selection(), @"15-19", "selected");
    CHECK_EQ(in.open(), -1, "and not opened");
    in.click(in.cover(1), kCmd);
    in.rightClick(in.cover(3));
    CHECK_TEXT(in.lastLog(), @"menu 5-9,15-19", "a group already all selected: the menu for the selection");
    in.press(in.cover(4), kCtrl);
    CHECK_TEXT(in.lastLog(), @"menu 20-24", "Ctrl+click: the same");
    CHECK_EQ(in.open(), -1, "and opens nothing");
    g_context = "a right-click in the open list";
    in.click(in.cover(4));
    in.rightClick(in.row(22));
    CHECK_TEXT(in.lastLog(), @"menu 20-24", "a track in the selection: List's menu for the selection");
    in.click(in.row(21));
    in.rightClick(in.row(23));
    CHECK_TEXT(in.lastLog(), @"menu 23", "one not in it: List's, that track");
    CHECK_EQ(in.delegate.lastClickedIndex, 23, "the track clicked: that one (K6)");
    const GridLayout &grid = in.grid();
    in.rightClick(NSMakePoint(200, grid.openBlockTop() + grid.metrics().openHeaderHeight / 2));
    CHECK_EQ(in.delegate.lastClickedIndex, 20, "on the open header: the group's first");
    in.rightClick(NSMakePoint(200, grid.totalHeight() + 5));
    CHECK_EQ(in.delegate.lastClickedIndex, -1, "past the last tile: none");
}

// A press on a tile selects its group, so a drag from it asks for the group; the mouse coming up after the drag
// doesn't open it.
void testDragStartAsksForTheGroup() {
    g_context = "a drag from a tile";
    GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
    const NSPoint at = in.cover(2);
    in.press(at);
    const NSPoint moved = NSMakePoint(at.x + 20, at.y + 5);
    [in.view() mouseDragged:mouseEvent(NSEventTypeLeftMouseDragged, rootPointFor(in.host, moved), 0, 1)];
    CHECK_TEXT(in.lastLog(), @"drag 10-14", "dragSourceForIndices with the group");
    in.release(moved);
    CHECK_EQ(in.open(), -1, "the mouse coming up after a drag opens nothing");
    g_context = "a press that moved under the threshold";
    in.press(at);
    in.release(NSMakePoint(at.x + 3, at.y));
    CHECK_EQ(in.open(), 2, "is a click: it opens");
}

// List's rule for a press on a track in a multi-selection, on tiles: a plain press on a tile whose group is all
// selected, with more selected besides, keeps the selection, so a drag from it carries every selected group; the mouse
// coming up with no drag selects the group alone and opens it, as any plain click. A press on a tile not all selected,
// or one that is the whole selection, selects at once as before; Cmd and Shift presses as before; a double-click as
// before.
void testPressInAMultiSelection() {
    g_context = "a press on a selected tile, then a drag";
    GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
    in.click(in.cover(1), kCmd);
    in.click(in.cover(3), kCmd);
    in.click(in.cover(4), kCmd);
    CHECK_TEXT(in.selection(), @"5-9,15-24", "three groups selected");
    const NSInteger focus = in.view().focusIndex;
    const NSPoint at = in.cover(3);
    in.press(at);
    CHECK_TEXT(in.selection(), @"5-9,15-24", "the press keeps the selection");
    CHECK_EQ(in.view().focusIndex, focus, "and the focus");
    const NSPoint moved = NSMakePoint(at.x + 20, at.y + 5);
    [in.view() mouseDragged:mouseEvent(NSEventTypeLeftMouseDragged, rootPointFor(in.host, moved), 0, 1)];
    CHECK_TEXT(in.lastLog(), @"drag 5-9,15-24", "the drag asks for every selected group");
    in.release(moved);
    CHECK_TEXT(in.selection(), @"5-9,15-24", "the mouse coming up after the drag leaves the selection");
    CHECK_EQ(in.open(), -1, "and opens nothing");

    g_context = "a press and release on a selected tile, no drag";
    in.press(in.cover(3));
    in.release(NSMakePoint(in.cover(3).x + 3, in.cover(3).y));  // under the drag threshold
    CHECK_TEXT(in.selection(), @"15-19", "the group alone");
    CHECK_EQ(in.view().focusIndex, 15, "the focus at its first track");
    CHECK_EQ(in.open(), 3, "and opened, as by any plain click");

    g_context = "a press on a tile that is the whole selection";
    in.press(in.cover(3));
    CHECK_TEXT(in.selection(), @"15-19", "still that group");
    in.release(in.cover(3));
    CHECK_EQ(in.open(), -1, "the click closes it");

    g_context = "a press on a tile not selected";
    in.click(in.cover(1), kCmd);
    CHECK_TEXT(in.selection(), @"5-9,15-19", "two groups");
    in.press(in.cover(6));
    CHECK_TEXT(in.selection(), @"30-34", "selected at once, as before");
    CHECK_EQ(in.view().focusIndex, 30, "focused at once");
    in.release(in.cover(6));
    CHECK_EQ(in.open(), 6, "opened");

    g_context = "a press on a tile partly selected";
    in.click(in.row(31));
    in.click(in.cover(1), kCmd);
    CHECK_TEXT(in.selection(), @"5-9,31", "one track of the open group and another group");
    in.press(in.cover(6));
    CHECK_TEXT(in.selection(), @"30-34", "selected at once, as before");
    in.release(in.cover(6));
    CHECK_EQ(in.open(), -1, "the click closes it");

    g_context = "Cmd and Shift presses on a selected tile in a multi-selection";
    {
        GridInput mod = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
        mod.click(mod.cover(0));
        mod.click(mod.cover(0));  // opened and closed again: the anchor at 0
        mod.click(mod.cover(3), kCmd);
        CHECK_TEXT(mod.selection(), @"0-4,15-19", "two groups");
        mod.press(mod.cover(3), kCmd);
        CHECK_TEXT(mod.selection(), @"0-4", "Cmd takes the group away at once, as before");
        mod.release(mod.cover(3), kCmd);
        mod.click(mod.cover(3), kCmd);
        mod.press(mod.cover(3), kShift);
        CHECK_TEXT(mod.selection(), @"0-19", "Shift extends from the anchor at once, as before");
        mod.release(mod.cover(3), kShift);
        CHECK_EQ(mod.open(), -1, "and neither opens anything");
    }

    g_context = "a double-click on a selected tile in a multi-selection";
    {
        GridInput dbl = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
        dbl.click(dbl.cover(1), kCmd);
        dbl.click(dbl.cover(3), kCmd);
        dbl.click(dbl.cover(4), kCmd);
        CHECK_TEXT(dbl.selection(), @"5-9,15-24", "three groups");
        dbl.doubleClick(dbl.cover(3));
        CHECK_TEXT(dbl.lastLog(), @"activate 15", "plays the group from its first track");
        CHECK_EQ(dbl.delegate.log.count, (NSUInteger)1, "once");
        CHECK_EQ(dbl.open(), 3, "and leaves it open");
        CHECK_TEXT(dbl.selection(), @"15-19", "the group alone selected");
    }
}

// An estimated tile takes no click: nothing selected, nothing taken away. The open group's header selects the group,
// and leaves it open.
void testEstimatedTileAndOpenHeader() {
    g_context = "an estimated tile";
    GridInput in = inputView(NSMakeSize(400, 700), rawSmallWindow(), 8);
    [in.view() applySelection:[NSIndexSet indexSetWithIndex:17]];
    const NSInteger changes = in.delegate.selectionChanges;
    in.click(in.cover(0));
    CHECK_TEXT(in.selection(), @"17", "the selection as it was");
    CHECK_EQ(in.delegate.selectionChanges, changes, "and no change sent");
    CHECK_EQ(in.open(), -1, "nothing opened");
    in.rightClick(in.cover(0));
    CHECK_TEXT(in.lastLog(), @"menu 17", "a right-click there is List's: the menu for the selection");
    g_context = "the open group's header";
    in.click(in.cover(2));
    CHECK_EQ(in.open(), 2, "a detected tile opens");
    in.click(in.cover(3), kCmd);
    const GridLayout &grid = in.grid();
    const NSPoint header = NSMakePoint(200, grid.openBlockTop() + grid.metrics().openHeaderHeight / 2);
    CHECK_EQ([in.view() rowAtPoint:header], -1, "the header is no track's row");
    in.click(header);
    CHECK_TEXT(in.selection(), @"16-19", "a click on it selects the group");
    CHECK_EQ(in.open(), 2, "and leaves it open");
}

// Keys: Left and Right go by group, Up and Down by column and through the open list a track at a time, leaving it at
// either end; Cmd+Down opens the focused group and focuses its first track, Cmd+Up and Escape close it and focus the
// tile; Home, End and Page; a tile selects its group, Shift extending by whole groups; a track is selected as List's
// arrows select one.
void testKeys() {
    GridInput in = inputView(NSMakeSize(800, 600), rawGroups(40, 5));
    CHECK_EQ(in.grid().columns(), 4, "four columns");
    const auto right = [&] { in.key(NSRightArrowFunctionKey, 124, kArrow); };
    const auto left = [&] { in.key(NSLeftArrowFunctionKey, 123, kArrow); };
    const auto down = [&] { in.key(NSDownArrowFunctionKey, 125, kArrow); };
    const auto up = [&] { in.key(NSUpArrowFunctionKey, 126, kArrow); };

    g_context = "arrows across the tiles";
    in.view().focusIndex = 0;
    right();
    CHECK_EQ(in.view().focusIndex, 5, "Right: the next group's tile");
    CHECK_TEXT(in.selection(), @"5-9", "its group selected");
    down();
    CHECK_EQ(in.view().focusIndex, 25, "Down: the tile under it");
    left();
    CHECK_EQ(in.view().focusIndex, 20, "Left: the group before");
    up();
    CHECK_EQ(in.view().focusIndex, 0, "Up: the tile above");
    CHECK_TEXT(in.selection(), @"0-4", "selected");
    CHECK_EQ(in.open(), -1, "nothing opened");

    g_context = "Cmd+Down and the open list";
    in.key(NSDownArrowFunctionKey, 125, kArrow | kCmd);
    CHECK_EQ(in.open(), 0, "Cmd+Down opens the focused group");
    CHECK_EQ(in.view().focusIndex, 0, "and focuses its first track");
    CHECK_TEXT(in.selection(), @"0-4", "the selection as it was");
    down();
    CHECK_EQ(in.view().focusIndex, 1, "Down: the next track");
    CHECK_TEXT(in.selection(), @"1", "that track alone, as List's Down");
    in.key(NSDownArrowFunctionKey, 125, kArrow | kShift);
    CHECK_TEXT(in.selection(), @"1-2", "Shift+Down extends from the anchor");
    down();
    down();
    CHECK_EQ(in.view().focusIndex, 4, "the last track");
    down();
    CHECK_EQ(in.view().focusIndex, 20, "Down from it: the next row's tile in the open group's column");
    CHECK_TEXT(in.selection(), @"20-24", "its group selected");
    CHECK_EQ(in.open(), 0, "still open");
    up();
    CHECK_EQ(in.view().focusIndex, 4, "Up: back into the open list, its last track");
    CHECK_TEXT(in.selection(), @"4", "selected");
    for (int i = 0; i < 4; i++) up();
    CHECK_EQ(in.view().focusIndex, 0, "its first track");
    up();
    CHECK_EQ(in.view().focusIndex, 0, "Up from it: its tile");
    CHECK_TEXT(in.selection(), @"0-4", "the group selected");
    right();
    CHECK_EQ(in.view().focusIndex, 5, "from the open group's tile, Right: the next group");

    g_context = "Escape and Cmd+Up";
    in.view().focusIndex = 2;
    in.key(0x1B, 53, 0);
    CHECK_EQ(in.open(), -1, "Escape closes it");
    CHECK_EQ(in.view().focusIndex, 0, "and focuses its tile");
    in.key(0x1B, 53, 0);
    CHECK_EQ(in.open(), -1, "with nothing open, nothing");
    in.key(NSDownArrowFunctionKey, 125, kArrow | kCmd);
    CHECK_EQ(in.open(), 0, "Cmd+Down again");
    in.key(NSUpArrowFunctionKey, 126, kArrow | kCmd);
    CHECK_EQ(in.open(), -1, "Cmd+Up closes it");
    CHECK_EQ(in.view().focusIndex, 0, "the focus on its tile");

    g_context = "Home, End and Page";
    in.key(NSEndFunctionKey, 119, kFunction);
    CHECK_EQ(in.view().focusIndex, 195, "End: the last group's tile");
    CHECK_TEXT(in.selection(), @"195-199", "selected");
    const NSRect last = [in.view() rectForRow:195];
    CHECK(NSMaxY(last) <= clipOriginY(in.host) + 600 && NSMinY(last) >= clipOriginY(in.host), "scrolled into view");
    in.key(NSHomeFunctionKey, 115, kFunction);
    CHECK_EQ(in.view().focusIndex, 0, "Home: the first");
    CHECK_DOUBLE_EQ(clipOriginY(in.host), 0, "at the top");
    const long page = expectedGrid(in.view(), 800).moveFocus(0, true, simplaylist::GridMove::PageDown, 600).index;
    in.key(NSPageDownFunctionKey, 121, kFunction);
    CHECK_EQ(in.view().focusIndex, page, "Page Down: GridLayout's page");
    CHECK(page >= 40, "two tile rows down or more");
    in.key(NSPageUpFunctionKey, 116, kFunction);
    CHECK_EQ(in.view().focusIndex, 0, "Page Up: back");

    g_context = "Shift extends by groups";
    in.key(NSRightArrowFunctionKey, 124, kArrow | kShift);
    CHECK_TEXT(in.selection(), @"0-9", "Shift+Right: the anchor's group to the next");
    in.key(NSDownArrowFunctionKey, 125, kArrow | kShift);
    CHECK_TEXT(in.selection(), @"0-29", "Shift+Down: to the group under it, whole groups");
    in.key(NSLeftArrowFunctionKey, 123, kArrow | kShift);
    CHECK_TEXT(in.selection(), @"0-24", "Shift+Left: back a group");
    right();
    CHECK_TEXT(in.selection(), @"25-29", "a plain move: that group alone");

    g_context = "other keys are List's";
    [in.delegate.log removeAllObjects];
    in.key('\r', 36, 0);
    CHECK_TEXT(in.lastLog(), @"activate 25", "Return on a tile plays its group's first track");
    in.key('q', 12, 0);
    in.key('a', 0, kCmd);
    CHECK_TEXT(in.selection(), @"0-199", "Cmd+A selects all");
}

// Keys on an estimated tile, which the mouse can't select (section 2.3): the focus goes there, the selection stays, with
// or without Shift; Shift onto a detected tile extends by detected groups alone, from an anchor in an estimated one too.
void testKeysOnEstimatedTiles() {
    GridInput in = inputView(NSMakeSize(400, 700), rawSmallWindow(), 8);
    CHECK_EQ(in.grid().groupCount(), 6, "estimated 0 and 1, detected 2 and 3, estimated 4 and 5");
    CHECK_EQ(in.grid().columns(), 2, "two columns");
    const auto right = [&](NSEventModifierFlags m) { in.key(NSRightArrowFunctionKey, 124, kArrow | m); };
    const auto left = [&](NSEventModifierFlags m) { in.key(NSLeftArrowFunctionKey, 123, kArrow | m); };

    g_context = "keys onto an estimated tile";
    in.click(in.cover(2), kCmd);
    CHECK_TEXT(in.selection(), @"16-19", "a detected group selected");
    in.view().focusIndex = 16;
    left(0);
    CHECK_EQ(in.view().focusIndex, 8, "Left: the focus on the estimated tile before it");
    CHECK_TEXT(in.selection(), @"16-19", "the selection as it was");
    in.key(NSUpArrowFunctionKey, 126, kArrow);
    CHECK_EQ(in.view().focusIndex, 8, "Up from row 0: nowhere");
    in.key(NSDownArrowFunctionKey, 125, kArrow);
    CHECK_EQ(in.view().focusIndex, 20, "Down: the detected tile under it");
    CHECK_TEXT(in.selection(), @"20-23", "selects its group");
    in.key(NSDownArrowFunctionKey, 125, kArrow);
    CHECK_EQ(in.view().focusIndex, 32, "Down again: the estimated tile under that");
    CHECK_TEXT(in.selection(), @"20-23", "the selection stays");
    in.key(NSHomeFunctionKey, 115, kFunction);
    CHECK_EQ(in.view().focusIndex, 0, "Home: the first tile, estimated");
    CHECK_TEXT(in.selection(), @"20-23", "stays");
    in.key(NSEndFunctionKey, 119, kFunction);
    CHECK_EQ(in.view().focusIndex, 32, "End: the last, estimated");
    in.key(NSPageUpFunctionKey, 116, kFunction);
    CHECK_EQ(in.view().focusIndex, 8, "Page Up: the first row's tile in its column, estimated");
    CHECK_TEXT(in.selection(), @"20-23", "still");
    in.key(NSDownArrowFunctionKey, 125, kArrow | kCmd);
    CHECK_EQ(in.open(), -1, "Cmd+Down opens no estimated group");

    g_context = "Shift past estimated tiles";
    in.view().focusIndex = 16;
    right(0);
    CHECK_TEXT(in.selection(), @"20-23", "Right: group 3");
    left(0);
    CHECK_TEXT(in.selection(), @"16-19", "Left: group 2, the anchor at its start");
    left(kShift);
    CHECK_EQ(in.view().focusIndex, 8, "Shift+Left: the focus on the estimated tile");
    CHECK_TEXT(in.selection(), @"16-19", "the selection doesn't extend to it");
    right(kShift);
    CHECK_EQ(in.view().focusIndex, 16, "Shift+Right: back to group 2");
    CHECK_TEXT(in.selection(), @"16-19", "the anchor's group alone");
    right(kShift);
    CHECK_TEXT(in.selection(), @"16-23", "Shift+Right: to group 3, whole groups");
    right(kShift);
    CHECK_EQ(in.view().focusIndex, 24, "Shift+Right: the estimated tile after them");
    CHECK_TEXT(in.selection(), @"16-23", "not extended");
    right(kShift);
    CHECK_EQ(in.view().focusIndex, 32, "and the next");
    CHECK_TEXT(in.selection(), @"16-23", "still not");
    left(kShift);
    left(kShift);
    CHECK_EQ(in.view().focusIndex, 20, "Shift+Left twice: group 3");
    CHECK_TEXT(in.selection(), @"16-23", "from the anchor's group to it");

    g_context = "Shift from an anchor in an estimated group";
    [in.view() selectRowAtIndex:5];
    CHECK_TEXT(in.selection(), @"5", "a track of estimated group 0, as List's rows select one, the anchor there");
    in.view().focusIndex = 16;
    right(kShift);
    CHECK_EQ(in.view().focusIndex, 20, "Shift+Right: group 3");
    CHECK_TEXT(in.selection(), @"16-23", "from the nearest detected group, no placeholder range");
}

// A tile's press and a double-click's tile are held by playlist index, so they go where List's press goes: a playlist
// switch drops them, and a change of the tracks drops the press when it drops List's. A mouse-up or a second press after
// that is no click on the other playlist's group at that index.
void testPressAcrossSwitches() {
    g_context = "a mouse-up after a playlist switch";
    {
        GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
        in.view().playlistToken = @"a";
        in.press(in.cover(3));
        CHECK_TEXT(in.selection(), @"15-19", "the press selected the group");
        in.view().playlistToken = @"b";
        showGrid(in.host, gridSettings(), rawGroups(60, 5));  // the other playlist, grouped alike
        in.release(in.cover(3));
        CHECK_EQ(in.open(), -1, "the mouse coming up opens nothing");
    }
    g_context = "a mouse-up after the tracks changed";
    {
        GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
        in.press(in.cover(3));
        [in.view() tracksMayHaveChanged];
        in.release(in.cover(3));
        CHECK_EQ(in.open(), 3, "the same track at the pressed index: List keeps its press, and the click opens");
        in.click(in.cover(3));
        CHECK_EQ(in.open(), -1, "closed again");
        in.press(in.cover(3));
        in.delegate.trackShift = 1000;
        [in.view() tracksMayHaveChanged];
        in.release(in.cover(3));
        CHECK_EQ(in.open(), -1, "another track there: List drops its press, and the mouse coming up opens nothing");
    }
    g_context = "a mouse-up after -dropPress";
    {
        GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
        in.press(in.cover(3));
        [in.view() dropPress];
        in.release(in.cover(3));
        CHECK_EQ(in.open(), -1, "opens nothing");
    }
    g_context = "a double-click's second press after a playlist switch";
    {
        GridInput in = inputView(NSMakeSize(400, 300), rawGroups(20, 30));
        in.view().playlistToken = @"a";
        scrollTo(in.host, in.grid().rowTop(3) - 150);
        const NSPoint root = rootPointFor(in.host, in.cover(6));
        [in.view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, root, 0, 1)];
        [in.view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, root, 0, 1)];
        CHECK_EQ(in.open(), 6, "the first click opened its group, at 180");
        in.view().playlistToken = @"b";
        showGrid(in.host, gridSettings(), rawGroups(60, 5));  // a group starts at 180 here too
        CHECK([in.view().groupStarts containsObject:@180], "a group at 180 in the other playlist");
        const NSPoint margin = rootPointFor(in.host, NSMakePoint(5, clipOriginY(in.host) + 100));
        [in.view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, margin, 0, 2)];
        [in.view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, margin, 0, 2)];
        CHECK_TEXT(in.lastLog(), @"-", "the second press, in the margin, plays nothing");
        CHECK_EQ(in.open(), -1, "opens nothing");
        CHECK_TEXT(in.selection(), @"-", "and selects nothing, as List's press in a gap");
    }
    g_context = "a double-click's second press after the tracks changed";
    {
        GridInput in = inputView(NSMakeSize(400, 300), rawGroups(20, 30));
        scrollTo(in.host, in.grid().rowTop(3) - 150);
        const NSPoint root = rootPointFor(in.host, in.cover(6));
        [in.view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, root, 0, 1)];
        [in.view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, root, 0, 1)];
        CHECK_EQ(in.open(), 6, "open");
        [in.view() tracksMayHaveChanged];
        const NSPoint margin = rootPointFor(in.host, NSMakePoint(5, clipOriginY(in.host) + 100));
        [in.view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, margin, 0, 2)];
        [in.view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, margin, 0, 2)];
        CHECK_TEXT(in.lastLog(), @"-", "the second press goes where it is: the margin, nothing played");
    }
}

// The open group is kept across a push while a detected group still starts at its first track, closed when none does,
// closed on a playlist switch, and kept across a switch to List and back.
void testOpenGroupAcrossPushesAndSwitches() {
    g_context = "a push";
    GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
    in.view().playlistToken = @"a";
    in.click(in.cover(3));
    CHECK_EQ(in.open(), 3, "open");
    showGrid(in.host, gridSettings(), rawGroups(60, 5));
    CHECK_EQ(in.open(), 3, "a push of the same groups keeps it");
    showGrid(in.host, gridSettings(), rawGroups(80, 5));
    CHECK_EQ(in.open(), 3, "and of more, a group still starting at 15");
    CHECK_DOUBLE_EQ(NSHeight(in.view().frame), in.grid().totalHeight(), "its block in the document");
    showGrid(in.host, gridSettings(), rawGroups(75, 4));
    CHECK_EQ(in.open(), -1, "no group starts at 15 any more: closed");
    showGrid(in.host, gridSettings(), rawGroups(60, 5));
    CHECK_EQ(in.open(), -1, "and a group starting there again doesn't open it");

    g_context = "a push that leaves it estimated";
    {
        GridInput window = inputView(NSMakeSize(400, 700), rawWideWindow(), 10);
        scrollTo(window.host, window.grid().rowTop(4) - 20);
        window.click(window.cover(9));
        CHECK_EQ(window.open(), 9, "a detected group open");
        simplaylist::GroupLayout moved = rawWideWindow();
        moved.detectedBegin = 0;
        moved.detectedEnd = 40;
        moved.groupStarts = @[@0, @5];
        moved.groupHeaders = @[@"Album 0", @"Album 5"];
        showGrid(window.host, gridSettings(), moved, 5);
        CHECK([window.view().groupStarts containsObject:@85], "a group still starts at 85, estimated");
        CHECK_EQ(window.open(), -1, "closed");
    }

    g_context = "a playlist switch";
    in.click(in.cover(2));
    CHECK_EQ(in.open(), 2, "open");
    in.view().playlistToken = @"a";
    CHECK_EQ(in.open(), 2, "the same playlist keeps it");
    in.view().playlistToken = @"b";
    CHECK_EQ(in.open(), -1, "another playlist closes it");

    g_context = "List and back";
    in.click(in.cover(4));
    CHECK_EQ(in.open(), 4, "open");
    const simplaylist::SimPlaylistSettings list = settings();
    in.view().groupColumnWidth = simplaylist_config::kDefaultGroupColumnWidth;
    [in.view() applySettings:list];
    [in.view() applyDisplayLayout:simplaylist::deriveDisplayLayout(rawGroups(60, 5), simplaylist::displayPolicy(list), 0)];
    CHECK_EQ([in.view() rowAtPoint:NSMakePoint(200, 5)], 0, "List's rows");
    showGrid(in.host, gridSettings(), rawGroups(60, 5));
    CHECK_EQ(in.open(), 4, "back in Grid, still open");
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
    GridDecorationRecordingSource *source = [[GridDecorationRecordingSource alloc] init];
    source.columnCount = in.host.source.columnCount;
    in.host.source = source;
    in.view().dataSource = source;
    in.view().decorationsEnabled = YES;
    in.click(in.cover(1));
    const GridLayout &grid = in.grid();
    [source.valuesAsked removeAllObjects];
    const Bitmap bitmap = drawSlice(in.view(), NSMakeRect(0, 0, 400, 700), kLight);
    const double padY = grid.openBlockTop() + grid.openBlockHeight() - 6;
    CHECK(sameRGB(bitmap.at(200, padY), band, 1), "the pad in the band's colour");
    CHECK(!sameRGB(band, background, 0), "which isn't the background's");
    CHECK(sameRGB(bitmap.at(200, grid.openBlockTop() - 3), background, 1), "above the block, the background");
    const double headerTop = grid.openBlockTop();
    CHECK(inkCount(bitmap, 8, headerTop, 120, headerTop + grid.metrics().openHeaderHeight, band, 24) > 20, "the header's text");
    checkArray(source.valuesAsked, (@[ @5, @6, @7, @8, @9 ]), "column values for the open group's tracks alone");
    const double row7 = grid.openTracksTop() + 2 * kRow;
    CHECK(inkCount(bitmap, 0, row7, 120, row7 + kRow, band, 24) > 0, "a track's text");
    CHECK(source.decorationRanges.count > 0, "decorations prepared");
    const NSRange prepared = source.decorationRanges.lastObject.rangeValue;
    CHECK(NSEqualRanges(prepared, NSMakeRange(5, 5)), "for the open group's rows, within the group");
    [in.view() applySelection:[NSIndexSet indexSetWithIndex:7]];
    const Bitmap selected = drawSlice(in.view(), NSMakeRect(0, 0, 400, 700), kLight);
    CHECK(sameRGB(selected.at(1, row7 + kRow / 2), refinedSelection(kLight), 1),
          "a selected open track filled from x 1, as a List row with no group column");

    g_context = "the open block under glass";
    simplaylist::SimPlaylistSettings glass = gridSettings();
    glass.glass = true;
    GridInput clear = inputView(NSMakeSize(400, 700), rawGroups(12, 5), 0, glass);
    clear.click(clear.cover(1));
    const Bitmap behind = drawSlice(clear.view(), NSMakeRect(0, 0, 400, 700), kLight);
    const double clearPad = clear.grid().openBlockTop() + clear.grid().openBlockHeight() - 6;
    CHECK_EQ(behind.at(200, clearPad).a, 0, "no band: nothing drawn in the pad");
}

// Album colors (P13): deep in a long open block no tile row is in view, yet the block draws its group's wash, so the
// plan holds the open group's cover, in view and wanted, as GridLayout's window with openCover gives it. With the
// option off, the plan is as before: nothing.
void testOpenBlockArtPlan() {
    for (const bool colors : {false, true}) {
        g_context = colors ? "open block art plan, album colors on" : "open block art plan, album colors off";
        simplaylist::SimPlaylistSettings s = gridSettings();
        s.albumColors = colors;
        GridInput in = inputView(kVisible, rawGroups(12, 60), 0, s);
        GridPlanRecordingSource *source = [[GridPlanRecordingSource alloc] init];
        source.columnCount = in.host.source.columnCount;
        in.host.source = source;
        in.view().dataSource = source;
        in.click(in.cover(1));
        CHECK_EQ(in.open(), 1, "group 1 open");
        const GridLayout grid = in.grid();
        const double top = grid.openTracksTop() + 600;
        CHECK(top - kVisible.height / 2 > grid.openBlockTop() &&
                  top + kVisible.height * 1.5 < grid.openBlockTop() + grid.openBlockHeight(),
              "the view and its overscan inside the block");
        scrollTo(in.host, top);
        source.plans = 0;
        drawSlice(in.view(), NSMakeRect(0, top, kVisible.width, kVisible.height), kLight);
        CHECK(source.plans > 0, "a draw sends a plan");
        const simplaylist::GridArtWindow window = grid.artGroupWindow(
            top, top + kVisible.height, kVisible.height * simplaylist::kGridArtOverscanScreens, in.view().artPixels,
            simplaylist::kGridArtMaxBytes, colors);
        CHECK(NSEqualRanges(source.lastVisibleGroups,
                            NSMakeRange((NSUInteger)window.visible.begin, (NSUInteger)window.visible.length())),
              "in view, as GridLayout gives it");
        CHECK(NSEqualRanges(source.lastGroups,
                            NSMakeRange((NSUInteger)window.wanted.begin, (NSUInteger)window.wanted.length())),
              "wanted, as GridLayout gives it");
        if (colors) {
            CHECK(NSEqualRanges(source.lastVisibleGroups, NSMakeRange(1, 1)), "on: the open group in view");
            CHECK(NSEqualRanges(source.lastGroups, NSMakeRange(1, 1)), "on: and wanted, alone");
        } else {
            CHECK(source.lastVisibleGroups.length == 0 && source.lastGroups.length == 0, "off: nothing, as before");
        }
    }
}

// An open beside the applied anchor's group moves neither the viewport's top nor the anchor's item, so the next capture
// is the anchor applied (the hint stays). Opening the anchor's own group moves its item: GridLayout's own anchor.
void testOpenBesideTheAnchorKeepsIt() {
    g_context = "an open beside the anchor";
    GridInput in = inputView(NSMakeSize(400, 600), rawGroups(60, 5));
    [in.view() scrollToPlaylistIndex:37 pixelOffset:-28];  // group 7, row 3's second column
    const double top = clipOriginY(in.host);
    in.click(in.cover(6));
    CHECK_EQ(in.open(), 6, "the group beside it open");
    CHECK_DOUBLE_EQ(clipOriginY(in.host), top, "no scroll");
    const Anchor kept = anchorOf(in.view());
    CHECK(kept.found && kept.index == 37 && kept.offset == -28, "the capture: the anchor applied");
    g_context = "an open of the anchor's own group";
    in.click(in.cover(6));
    [in.view() scrollToPlaylistIndex:37 pixelOffset:-28];
    in.click(in.cover(7));
    CHECK_EQ(in.open(), 7, "open");
    const Anchor own = anchorOf(in.view());
    CHECK(own.found && own.offset <= 0, "its item moved: GridLayout's own anchor");
    CHECK_EQ(own.index, in.grid().anchorAt(clipOriginY(in.host)).index, "the first item at or below the top");
}

#pragma mark - The hint across a correction (Y9 fix)

// The whole list's groups for rawWideWindow's 200 tracks, which a correction puts in the window's place: before 80 five
// groups of 16 where the window had eight estimated ones of 10, after 120 four of 20, so every tile from 80 on moves
// back by three places and the tile rows re-flow.
simplaylist::GroupLayout rawWholeOfWideWindow() {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    NSMutableArray<NSString *> *headers = [NSMutableArray array];
    const auto add = [&](long from, long to, long size) {
        for (long start = from; start < to; start += size) {
            [starts addObject:@(start)];
            [headers addObject:[NSString stringWithFormat:@"Album %ld", start]];
        }
    };
    add(0, 80, 16);
    add(80, 120, 5);
    add(120, 200, 20);
    return simplaylist::makeGroupLayout(200, 200, starts, headers, @[], @[]);
}

// The session's push, as SimPlaylistPanelSide::push makes it: the rows Grid's settings derive from the groups.
void pushLayout(const HostedView &host, const simplaylist::GroupLayout &raw, size_t estimatedK) {
    const simplaylist::SimPlaylistSettings s = gridSettings();
    [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(s), estimatedK)];
}

// The session's duration push (SimPlaylistPanelSide::pushDurations): three minutes a group.
void pushDurations(const HostedView &host) {
    NSMutableArray<NSNumber *> *durations = [NSMutableArray array];
    for (NSUInteger g = 0; g < host.view.groupStarts.count; g++) [durations addObject:@180];
    host.view.groupDurations = durations;
}

// A first visit's open in Grid, by the calls the session makes through SimPlaylistPanelSide (PlaylistViewportSession's
// open, openWindow and continuationDidFinish): the window's rows, the saved anchor applied, the durations, the open's
// reload; then the whole list's correction: the capture, the whole list's rows, the capture applied, the durations and
// the reload. The open's reload moves the layout generation on with nothing moved, which took the hint away, so the
// capture was GridLayout's own, the anchor's tile row's first track, which the real groups put a tile row above the
// anchor's track: p6-c's Grid miss, track 40000's item 218 pt down after the correction, anchor_drift 0. The capture must
// be the anchor applied, so its track's item stays at the top.
void testCorrectionKeepsTheAnchorTrack() {
    struct Case {
        CGFloat width;
        NSInteger anchor;
    };
    for (const Case c : {Case{400, 85}, Case{800, 95}}) {
        g_context = "a correction that re-flows the tiles, width " + std::to_string((long)c.width);
        HostedView host = hostedView(NSMakeSize(c.width, 300));
        [host.view tracksMayHaveChanged];                      // openBegan
        showGrid(host, gridSettings(), rawWideWindow(), 10);    // sync_apply
        [host.view scrollToPlaylistIndex:c.anchor pixelOffset:0];  // sync_restore
        pushDurations(host);                                    // sync_dur
        const uint64_t generation = host.view.layoutGeneration;
        [host.view reloadData];                                 // the open's reload
        CHECK(host.view.layoutGeneration != generation, "the open's reload moved the layout generation on");
        const GridLayout window = expectedGrid(host.view, c.width);
        const double top = clipOriginY(host);
        CHECK(top > 0, "a deep anchor");
        CHECK_DOUBLE_EQ(window.yOfIndex(c.anchor) - top, 0, "the first draws: the anchor's item at the top");
        const long rowFirst = window.anchorAt(top).index;
        CHECK(rowFirst != c.anchor, "the anchor isn't its tile row's first track");

        const Anchor captured = anchorOf(host.view);  // cont_merge
        pushLayout(host, rawWholeOfWideWindow(), 0);
        if (captured.found) [host.view scrollToPlaylistIndex:captured.index pixelOffset:captured.offset];  // cont_anchor
        pushDurations(host);                                    // cont_dur
        [host.view reloadData];                                 // cont_reload
        const GridLayout whole = expectedGrid(host.view, c.width);
        CHECK(whole.groupOf(rowFirst) / whole.columns() != whole.groupOf(c.anchor) / whole.columns(),
              "the real groups put the window's tile row's first track in another row than the anchor's");
        CHECK(captured.found && captured.index == c.anchor && captured.offset == 0, "the capture: the anchor applied");
        CHECK_DOUBLE_EQ(whole.yOfIndex(c.anchor) - clipOriginY(host), 0, "after it: the anchor's item still at the top");
        double offset = 1;
        CHECK([host.view offsetOfPlaylistIndex:captured.index offset:&offset] && offset == captured.offset,
              "the captured track where it was (anchor_drift 0)");
        const Anchor next = anchorOf(host.view);
        CHECK(next.found && next.index == c.anchor && next.offset == 0, "the next capture: the anchor still");
    }
}

// A reload that moves nothing keeps the hint; a scroll, and a push that moves the hint's item with nothing applied after
// it, still take it away, as does a change of the tracks with no track at its index (a switch: the playlist on screen
// isn't the active one any more), so a switch's outgoing capture is still its tile row's first track (D177).
void testWhatStillDropsTheHint() {
    g_context = "a reload, then a scroll";
    HostedView host = gridView(kVisible, gridSettings(), rawWideWindow(), 10);
    [host.view scrollToPlaylistIndex:85 pixelOffset:0];
    [host.view reloadData];
    const Anchor kept = anchorOf(host.view);
    CHECK(kept.found && kept.index == 85 && kept.offset == 0, "a reload that moves nothing: the hint");
    scrollTo(host, clipOriginY(host) + 1);
    const GridLayout window = expectedGrid(host.view, 400);
    const Anchor scrolled = anchorOf(host.view);
    CHECK(scrolled.found && scrolled.offset <= 0, "a scroll since: GridLayout's own");
    CHECK_EQ(scrolled.index, window.anchorAt(clipOriginY(host)).index, "the first item at or below the new top");

    g_context = "a push that moves the hint's item, nothing applied";
    [host.view scrollToPlaylistIndex:85 pixelOffset:0];
    const double top = clipOriginY(host);
    pushLayout(host, rawWholeOfWideWindow(), 0);
    const GridLayout whole = expectedGrid(host.view, 400);
    CHECK_DOUBLE_EQ(clipOriginY(host), top, "the top where it was");
    CHECK(whole.yOfIndex(85) != top, "the hint's item moved");
    const Anchor moved = anchorOf(host.view);
    CHECK(moved.found && moved.offset <= 0, "GridLayout's own");
    CHECK_EQ(moved.index, whole.anchorAt(top).index, "the first item at or below the top");

    g_context = "a switch: no track at the hint's index";
    [host.view scrollToPlaylistIndex:90 pixelOffset:0];  // the fixture's delegate gives no track
    const long rowFirst = whole.anchorAt(clipOriginY(host)).index;
    CHECK(rowFirst != 90, "90 isn't its tile row's first track");
    const Anchor before = anchorOf(host.view);
    CHECK(before.found && before.index == 90, "the hint, before the change");
    [host.view tracksMayHaveChanged];  // openBegan
    const Anchor out = anchorOf(host.view);
    CHECK(out.found && out.index == rowFirst && out.offset == 0, "the outgoing capture: its tile row's first track");
}

// An edit that puts a track in above the anchor: index 15 (group 3, beside group 2 in tile row 1 at two columns) then
// names the track before it, at the same item top, as both are in group 2's tile. With nothing applied after the edit
// (the session's commitEditedLayout with nothing held), the change of the tracks takes the hint away, as its index no
// longer gives its track: the capture is GridLayout's own, never the old index. With the anchor held through the edit
// (holdPositionThrough: captured before the rows change, moved through the edit, applied after), the hint is at the
// track's new index and the change of the tracks keeps it.
void testEditAboveTheAnchor() {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray arrayWithObject:@0];
    NSMutableArray<NSString *> *headers = [NSMutableArray arrayWithObject:@"Album 0"];
    for (NSInteger g = 1; g < 12; g++) {
        [starts addObject:@(g * 5 + 1)];
        [headers addObject:[NSString stringWithFormat:@"Album %ld", (long)g]];
    }
    const simplaylist::GroupLayout inserted = simplaylist::makeGroupLayout(61, 61, starts, headers, @[], @[]);

    g_context = "an edit above the anchor, nothing applied after it";
    GridInput loose = inputView(kVisible, rawGroups(12, 5));
    CHECK_EQ(loose.grid().columns(), 2, "two columns");
    [loose.view() scrollToPlaylistIndex:15 pixelOffset:0];
    const double itemTop = loose.grid().yOfIndex(15);
    loose.delegate.trackShift = -1;  // the host's list now: every track from index 3 on one later
    pushLayout(loose.host, inserted, 0);
    [loose.view() tracksMayHaveChanged];  // editFinished
    CHECK_DOUBLE_EQ(loose.grid().yOfIndex(15), itemTop, "index 15 at the same item top");
    CHECK_DOUBLE_EQ(clipOriginY(loose.host), itemTop, "and the top where it was");
    const Anchor anchor = anchorOf(loose.view());
    CHECK(anchor.found && anchor.index != 15, "the capture isn't the old index");
    CHECK_EQ(anchor.index, loose.grid().anchorAt(clipOriginY(loose.host)).index, "GridLayout's own");

    g_context = "an edit above the anchor, the anchor held through it";
    GridInput held = inputView(kVisible, rawGroups(12, 5));
    [held.view() scrollToPlaylistIndex:15 pixelOffset:0];
    held.delegate.trackShift = -1;
    const Anchor before = anchorOf(held.view());  // before the rows change
    CHECK(before.found && before.index == 15 && before.offset == 0, "held: the hint");
    pushLayout(held.host, inserted, 0);
    [held.view() scrollToPlaylistIndex:before.index + 1 pixelOffset:before.offset];  // one track in above it
    [held.view() tracksMayHaveChanged];
    const Anchor after = anchorOf(held.view());
    CHECK(after.found && after.index == 16 && after.offset == 0, "the capture: the hint, at the track's new index");
}

// Track ids for the host's list by hand: count of them from first, one apart.
NSMutableArray<NSNumber *> *trackIds(long first, long count) {
    NSMutableArray<NSNumber *> *ids = [NSMutableArray array];
    for (long track = first; track < first + count; track++) [ids addObject:@(track)];
    return ids;
}

// The groups' starts for a list whose groups are these sizes, first to last, all detected.
simplaylist::GroupLayout rawSized(const std::vector<long> &sizes) {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    NSMutableArray<NSString *> *headers = [NSMutableArray array];
    long start = 0;
    for (long size : sizes) {
        [starts addObject:@(start)];
        [headers addObject:[NSString stringWithFormat:@"Album %ld", start]];
        start += size;
    }
    return simplaylist::makeGroupLayout((size_t)start, (size_t)start, starts, headers, @[], @[]);
}

// The open group across an edit (D201): an edit moves no index, so the group open by its first index is kept only while
// that index still gives the track it opened on. Twelve albums of five, tracks 0 to 59 by id, album 3 (15-19) open;
// each row an edit as the session makes it: the host's list changed, the edit's push, then editFinished's change of
// the tracks and reload. The open group's tracks gone, an album put in just before it, or an earlier album of the same
// size gone leave another album at index 15: none of them is shown open, and the open one closes too (it isn't
// followed to its new index). An edit after it, or one inside it past its first track, keeps it. So does a correction
// or a push of the same groups, which changes no track. Its first track gone, it closes, though the album is still
// there.
void testOpenGroupAcrossEdits() {
    struct Edit {
        const char *name;
        NSArray<NSNumber *> *tracks;  // the host's list after the edit, by id
        simplaylist::GroupLayout raw;
        long open;                    // the open group after it, -1 for none
    };
    NSMutableArray<NSNumber *> *removedOpen = trackIds(0, 15);
    [removedOpen addObjectsFromArray:trackIds(20, 40)];
    NSMutableArray<NSNumber *> *droppedBefore = trackIds(0, 15);
    [droppedBefore addObjectsFromArray:trackIds(100, 5)];
    [droppedBefore addObjectsFromArray:trackIds(15, 45)];
    NSMutableArray<NSNumber *> *removedEarlier = trackIds(0, 5);
    [removedEarlier addObjectsFromArray:trackIds(10, 50)];
    NSMutableArray<NSNumber *> *removedAfter = trackIds(0, 30);
    [removedAfter addObjectsFromArray:trackIds(35, 25)];
    NSMutableArray<NSNumber *> *insertedInside = trackIds(0, 17);
    [insertedInside addObject:@100];
    [insertedInside addObjectsFromArray:trackIds(17, 43)];
    NSMutableArray<NSNumber *> *removedFirst = trackIds(0, 15);
    [removedFirst addObjectsFromArray:trackIds(16, 44)];
    const Edit edits[] = {
        {"the open album's tracks removed", removedOpen, rawGroups(11, 5), -1},
        {"an album dropped in the gap just before the open one", droppedBefore, rawGroups(13, 5), -1},
        {"an earlier album of the same size removed", removedEarlier, rawGroups(11, 5), -1},
        {"an album after the open one removed", removedAfter, rawGroups(11, 5), 3},
        {"a track put in inside the open album", insertedInside, rawSized({5, 5, 5, 6, 5, 5, 5, 5, 5, 5, 5, 5}), 3},
        {"the open album's first track removed", removedFirst, rawSized({5, 5, 5, 4, 5, 5, 5, 5, 5, 5, 5, 5}), -1},
        {"no edit: the same groups pushed again", trackIds(0, 60), rawGroups(12, 5), 3},
    };
    for (const Edit &edit : edits) {
        g_context = std::string("the open group across an edit: ") + edit.name;
        GridInput in = inputView(NSMakeSize(400, 600), rawGroups(12, 5));
        in.delegate.tracks = trackIds(0, 60);
        in.click(in.cover(3));
        CHECK_EQ(in.open(), 3, "album 3 open");
        in.delegate.tracks = edit.tracks;
        pushLayout(in.host, edit.raw, 0);
        [in.view() tracksMayHaveChanged];  // editFinished
        [in.view() reloadData];
        CHECK_EQ(in.open(), edit.open, "the open group after it");
        CHECK_DOUBLE_EQ(NSHeight(in.view().frame), in.grid().totalHeight(), "the document as the layout has it");
    }

    g_context = "the open group across a correction";
    {
        // rawWideWindow's 200 tracks, a detected group open, then the whole list's groups in the window's place: no
        // track changed, so the group starting at 85 stays open, now the sixth tile among the real groups.
        GridInput in = inputView(NSMakeSize(400, 700), rawWideWindow(), 10);
        scrollTo(in.host, in.grid().rowTop(4) - 20);
        in.click(in.cover(9));
        CHECK_EQ(in.open(), 9, "the group at 85 open");
        pushLayout(in.host, rawWholeOfWideWindow(), 0);
        CHECK_EQ(in.open(), 6, "kept, the same first track now the sixth tile");
        CHECK_EQ(in.grid().groupStart(in.open()), 85, "at 85");
    }

    g_context = "the open group with no track to go by";
    {
        GridInput in = inputView(NSMakeSize(400, 600), rawGroups(12, 5));
        in.delegate.tracks = @[];  // the delegate gives none, as with the rows not the active playlist's
        in.click(in.cover(3));
        CHECK_EQ(in.open(), 3, "opened all the same");
        in.delegate.tracks = trackIds(0, 60);
        pushLayout(in.host, rawGroups(12, 5), 0);
        CHECK_EQ(in.open(), -1, "the next push closes it: nothing says it's the same group");
    }
}

// Whether a weakly held object is still alive, read inside a pool so the read itself keeps nothing.
BOOL stillHeld(__weak id const &object) {
    BOOL alive = NO;
    @autoreleasepool {
        alive = object != nil;
    }
    return alive;
}

// At quit the view lets go of the tracks it holds (-dropPress, from the controller's -releaseTracksForQuit): the anchor
// hint holds the track its index gave when it was taken, one of the host's handles, which mustn't outlive on_quit.
void testQuitReleasesTheHintTrack() {
    g_context = "quit lets go of the hint's track";
    GridObjectTrackDelegate *delegate = [[GridObjectTrackDelegate alloc] init];
    HostedView host = gridView(kVisible, gridSettings(), rawGroups(60, 5));
    host.delegate = delegate;
    host.view.delegate = delegate;
    __weak id held = nil;
    @autoreleasepool {
        [host.view scrollToPlaylistIndex:40 pixelOffset:-10];
        held = delegate.lastTrack;
    }
    CHECK(stillHeld(held), "the hint holds the track it took");
    const Anchor hinted = anchorOf(host.view);
    CHECK(hinted.found && hinted.index == 40 && hinted.offset == -10, "the capture: the hint");
    @autoreleasepool {
        [host.view dropPress];
    }
    CHECK(!stillHeld(held), "let go of at quit");
    const Anchor after = anchorOf(host.view);
    CHECK(after.found && after.offset <= 0, "a capture after it: GridLayout's own");
    CHECK_EQ(after.index, expectedGrid(host.view, 400).anchorAt(clipOriginY(host)).index, "the first item at or below the top");

    g_context = "quit lets go of the open group's track";
    GridInput in;
    in.host = gridView(NSMakeSize(400, 600), gridSettings(), rawGroups(60, 5));
    GridObjectTrackDelegate *opener = [[GridObjectTrackDelegate alloc] init];
    in.delegate = opener;
    in.host.delegate = opener;
    in.host.view.delegate = opener;
    @autoreleasepool {
        in.click(in.cover(3));
        [in.view() scrollToPlaylistIndex:12 pixelOffset:0];  // and a hint
    }
    CHECK_EQ(in.open(), 3, "a group open");
    CHECK_EQ(opener.aliveCount, (NSUInteger)2, "the view holds two tracks: the open group's and the hint's");
    @autoreleasepool {
        [in.view() dropPress];
    }
    CHECK_EQ(opener.aliveCount, (NSUInteger)0, "none after the quit");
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
    source.columnCount = in.host.source.columnCount;
    in.host.source = source;
    in.view().dataSource = source;
    const GridLayout &grid = in.grid();
    const NSRect all = NSMakeRect(0, 0, 400, 700);

    const Bitmap off = drawSlice(in.view(), all, kLight);
    CHECK_EQ(source.groupRanges.count, (NSUInteger)0, "decorations off: nothing prepared");
    CHECK_EQ(source.badgesAsked.count, (NSUInteger)0, "and no badge asked");
    CHECK_EQ(greenCount(off, rectOf(grid.captionRect(2))), 0, "no badge");

    in.view().decorationsEnabled = YES;
    const Bitmap on = drawSlice(in.view(), all, kLight);
    CHECK(source.groupRanges.count > 0, "the draw asked for group decorations");
    CHECK(NSEqualRanges(source.groupRanges.firstObject.rangeValue, NSMakeRange(2, 2)),
          "for the detected tiles in view, as group indices, estimated ones left out");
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
    for (NSNumber *asked in source.badgesAsked) CHECK(grid.isDetected(asked.longValue), "a badge asked for a detected group");

    g_context = "a slice's preparation";
    [source.groupRanges removeAllObjects];
    drawSlice(in.view(), NSMakeRect(0, NSMaxY(rectOf(grid.tileRect(1))) - 5, 400, 5), kLight);
    CHECK(source.groupRanges.count == 1 && NSEqualRanges(source.groupRanges.firstObject.rangeValue, NSMakeRange(2, 2)),
          "a strip at the bottom of tile row 0: row 0's tiles and a tile row each way, the detected ones");

    g_context = "the open block's header badge";
    in.click(in.cover(2));
    CHECK_EQ(in.open(), 2, "group 2 open");
    const GridLayout &open = in.grid();
    const NSRect header = NSMakeRect(0, open.openBlockTop(), 400, open.metrics().openHeaderHeight);
    [source.groupRanges removeAllObjects];
    [source.prepared removeAllIndexes];
    const Bitmap headerOnly = drawSlice(in.view(), header, kLight);
    CHECK(source.groupRanges.count == 1 && NSLocationInRange(2, source.groupRanges.firstObject.rangeValue),
          "a draw of the header alone prepares the open group");
    CHECK(greenCount(headerOnly, header) > 10, "and its badge shows in the header");

    g_context = "List asks for no group range";
    for (long headerStyle : {0L, 1L, 2L}) {
        const simplaylist::SimPlaylistSettings list = settings(headerStyle);
        HostedView host = hostedView(NSMakeSize(400, 700), list);
        GridGroupDecorationSource *listSource = [[GridGroupDecorationSource alloc] init];
        listSource.columnCount = host.source.columnCount;
        host.source = listSource;
        host.view.dataSource = listSource;
        host.view.decorationsEnabled = YES;
        [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(rawGroups(12, 5), simplaylist::displayPolicy(list), 0)];
        drawSlice(host.view, NSMakeRect(0, 0, 400, 700), kLight);
        CHECK_EQ(listSource.groupRanges.count, (NSUInteger)0, ("header style " + std::to_string(headerStyle)).c_str());
    }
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
    const Bitmap before = drawSlice(host.view, slice, NSAppearanceNameDarkAqua);
    showGrid(host, gridSettings(), raw);
    GridInput in;
    in.host = host;
    in.delegate = [[GridInputDelegate alloc] init];
    host.view.delegate = in.delegate;
    in.click(in.cover(1));
    CHECK_EQ(in.open(), 1, "a group open in Grid");
    [host.view deselectAll];
    host.view.groupColumnWidth = simplaylist_config::kDefaultGroupColumnWidth;
    [host.view applySettings:list];
    [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(list), 0)];
    scrollTo(host, 0);
    host.view.focusIndex = -1;
    const Bitmap after = drawSlice(host.view, slice, NSAppearanceNameDarkAqua);
    CHECK(after.bytes == before.bytes, "List draws List's bytes, the open group kept for Grid");
}

#pragma mark - Y12: drops between tiles and into the open group

// A drag over a Grid view, through the fake NSDraggingInfo (Tests/ViewFixtures.h): a file URL, which any view takes as a
// copy, over points in the view's coordinates, as AppKit sends a destination its messages. The view records every
// redraw it asks for, and the delegate each drop's insertion index.
struct GridDrag {
    GridInput in;
    NSPasteboard *pasteboard = nil;
    FakeDraggingInfo *info = nil;

    GridRedrawRecordingView *view() const { return (GridRedrawRecordingView *)in.host.view; }
    const GridLayout &grid() const { return in.grid(); }
    void aim(NSPoint viewPoint) const { info.location = rootPointFor(in.host, viewPoint); }
    // Entered, then moved there: what the view says it would do. With the redraws asked for on the way only.
    NSDragOperation enter(NSPoint viewPoint) const {
        [view().redrawRects removeAllObjects];
        aim(viewPoint);
        [view() draggingEntered:info];
        return [view() draggingUpdated:info];
    }
    // Moved there, with the redraws asked for on the way only.
    NSDragOperation move(NSPoint viewPoint) const {
        [view().redrawRects removeAllObjects];
        aim(viewPoint);
        return [view() draggingUpdated:info];
    }
    // Dropped there: the insertion index the delegate received, or "-" for none.
    NSString *dropAt(NSPoint viewPoint) const {
        aim(viewPoint);
        [view() draggingUpdated:info];
        const NSUInteger logged = in.delegate.log.count;
        [view() prepareForDragOperation:info];
        [view() performDragOperation:info];
        [view() concludeDragOperation:info];
        return in.delegate.log.count > logged ? in.delegate.log.lastObject : @"-";
    }
    // Whether a redraw asked for since the last move covers the rect.
    bool redrawCovers(NSRect rect) const {
        for (NSValue *asked in view().redrawRects) {
            if (NSContainsRect(asked.rectValue, rect)) return true;
        }
        return false;
    }
    void done() const { [pasteboard releaseGlobally]; }
};

GridDrag dropView(NSSize visible, const simplaylist::GroupLayout &raw, size_t estimatedK = 0) {
    GridDrag drag;
    drag.in.host = hostedView(visible, settings(), [GridRedrawRecordingView class]);
    showGrid(drag.in.host, gridSettings(), raw, estimatedK);
    drag.in.delegate = [[GridInputDelegate alloc] init];
    drag.in.host.delegate = drag.in.delegate;
    drag.in.host.view.delegate = drag.in.delegate;
    drag.pasteboard = [NSPasteboard pasteboardWithUniqueName];
    [drag.pasteboard clearContents];
    [drag.pasteboard setString:@"file:///tmp/grid-drop-test.flac" forType:NSPasteboardTypeFileURL];
    drag.info = [[FakeDraggingInfo alloc] init];
    drag.info.pasteboard = drag.pasteboard;
    return drag;
}

// A vertical caret, 3 points wide down a tile row's covers and captions, centred on x: what the draw fills and what a
// redraw must cover (no window: scale 1, whole points).
NSRect verticalCaret(const GridLayout &grid, long group, double x) {
    const GridRect tile = grid.tileRect(group);
    return NSMakeRect(std::round(x - 1.5), tile.y, 3, tile.height);
}

// The bar between rows: from a point above the boundary to two below, across the width, as List's indicator.
NSRect barCaret(const GridLayout &grid, double y) {
    return NSMakeRect(0, y - 1, grid.contentWidth(), 3);
}

// Whether the caret's colour fills the rect's middle column or row of pixels, and what's a point either side across it
// isn't the caret's.
bool caretDrawn(const Bitmap &bitmap, NSRect caret, RGBA blue) {
    const bool vertical = NSHeight(caret) > NSWidth(caret);
    for (CGFloat t = 0.25; t < 1; t += 0.25) {
        const CGFloat x = vertical ? NSMidX(caret) : NSMinX(caret) + NSWidth(caret) * t;
        const CGFloat y = vertical ? NSMinY(caret) + NSHeight(caret) * t : NSMidY(caret);
        if (!sameRGB(bitmap.at(x, y), blue, 2)) return false;
        const CGFloat beforeX = vertical ? NSMinX(caret) - 1.5 : x;
        const CGFloat beforeY = vertical ? y : NSMinY(caret) - 1.5;
        const CGFloat afterX = vertical ? NSMaxX(caret) + 1.5 : x;
        const CGFloat afterY = vertical ? y : NSMaxY(caret) + 1.5;
        if (sameRGB(bitmap.at(beforeX, beforeY), blue, 8) || sameRGB(bitmap.at(afterX, afterY), blue, 8)) return false;
    }
    return true;
}

// No pixel of the caret's colour anywhere in the rect.
bool noCaretIn(const Bitmap &bitmap, NSRect rect, RGBA blue) {
    for (CGFloat y = NSMinY(rect); y < NSMaxY(rect); y++) {
        for (CGFloat x = NSMinX(rect); x < NSMaxX(rect); x++) {
            if (sameRGB(bitmap.at(x, y), blue, 2)) return false;
        }
    }
    return true;
}

// Between two tiles of a row, the drop goes before the second's group: its start, which the delegate receives; the caret
// is a line down the gap's middle, asked to redraw and drawn there. Over a tile, the side nearer its centre. Past a row's
// last tile, before the next row's first group.
void testDropBetweenTiles() {
    g_context = "a drop between tiles";
    const RGBA blue = resolved([NSColor systemBlueColor], kLight);
    const CGFloat high = 900;
    const NSRect all = NSMakeRect(0, 0, 400, high);
    GridDrag drag = dropView(NSMakeSize(400, high), rawGroups(20, 5));
    const GridLayout &grid = drag.grid();
    CHECK_EQ(grid.columns(), 2, "two columns at 400 points");
    const NSRect cover2 = rectOf(grid.coverRect(2));  // row 1, the first column
    const NSRect cover3 = rectOf(grid.coverRect(3));
    const double gapMiddle = (NSMaxX(cover2) + NSMinX(cover3)) / 2;
    const NSPoint gap = NSMakePoint(gapMiddle, NSMidY(cover2));
    CHECK_EQ(drag.enter(gap), NSDragOperationCopy, "a file URL is taken as a copy");
    CHECK_EQ(drag.view().dropTargetRow, 15, "the drop row: the next group's start, a row being an index");
    CHECK_EQ([drag.view() insertionPlaylistIndexForDropRow:15], 15, "which inserts before track 15");
    const NSRect caret = verticalCaret(grid, 2, gapMiddle);
    CHECK(drag.redrawCovers(NSInsetRect(caret, -0.5, -0.5)), "the caret's rect asked to redraw");
    drag.move(NSMakePoint(gapMiddle - 4, NSMidY(cover2) + 30));
    CHECK_EQ(drag.view().redrawRects.count, (NSUInteger)0, "another point of the same gap: no redraw");
    const Bitmap during = drawSlice(drag.view(), all, kLight);
    CHECK(caretDrawn(during, caret, blue), "the caret down the gap's middle, in the drop indicator's blue");
    CHECK(noCaretIn(during, NSMakeRect(0, 0, 400, NSMinY(caret) - 2), blue), "and nowhere above it");
    CHECK(noCaretIn(during, NSMakeRect(0, NSMaxY(caret) + 2, 400, high - NSMaxY(caret) - 2), blue), "or below it");
    CHECK_TEXT(drag.dropAt(gap), @"drop 15", "the delegate receives the next group's start");
    CHECK_EQ(drag.view().dropTargetRow, -1, "the drop row cleared");
    const Bitmap after = drawSlice(drag.view(), all, kLight);
    CHECK(noCaretIn(after, all, blue), "and no caret drawn after the drop");

    g_context = "a drop over a tile";
    drag.enter(NSMakePoint(NSMidX(cover3) - 20, NSMidY(cover3)));
    CHECK_EQ(drag.view().dropTargetRow, 15, "its left half: before its group");
    drag.move(NSMakePoint(NSMidX(cover3) + 20, NSMidY(cover3)));
    CHECK_EQ(drag.view().dropTargetRow, 20, "its right half: after it, before the next row's first group");
    CHECK_TEXT(drag.dropAt(NSMakePoint(NSMidX(cover2) - 20, NSMidY(cover2))), @"drop 10", "a row's first tile, left half");

    g_context = "a drop past a row's last tile";
    const NSPoint rightMargin = NSMakePoint(NSMaxX(cover3) + 10, NSMidY(cover3));
    drag.enter(rightMargin);
    CHECK_EQ(drag.view().dropTargetRow, 20, "before the next row's first group");
    const NSRect afterRow = verticalCaret(grid, 3, NSMaxX(cover3) + grid.metrics().margin / 2);
    const Bitmap past = drawSlice(drag.view(), all, kLight);
    CHECK(caretDrawn(past, afterRow, blue), "the caret after the row's last tile, in the margin's middle");

    g_context = "the same row, another place";
    const NSRect cover4 = rectOf(grid.coverRect(4));  // row 2, the first column
    drag.move(NSMakePoint(5, NSMidY(cover4)));
    CHECK_EQ(drag.view().dropTargetRow, 20, "the next row's left margin is the same insertion row");
    const NSRect beforeRow = verticalCaret(grid, 4, grid.metrics().margin / 2);
    CHECK(drag.redrawCovers(NSInsetRect(afterRow, -0.5, -0.5)), "a redraw where the caret was");
    CHECK(drag.redrawCovers(NSInsetRect(beforeRow, -0.5, -0.5)), "and where it goes, though the row didn't change");
    const Bitmap moved = drawSlice(drag.view(), all, kLight);
    CHECK(caretDrawn(moved, beforeRow, blue), "the caret before the row's first tile");
    CHECK(noCaretIn(moved, NSInsetRect(afterRow, -1, -1), blue), "and gone from after the row above's last");

    g_context = "another row";
    const NSRect cover5 = rectOf(grid.coverRect(5));
    const double gap45 = (NSMaxX(cover4) + NSMinX(cover5)) / 2;
    drag.move(NSMakePoint(gap45, NSMidY(cover4)));
    CHECK_EQ(drag.view().dropTargetRow, 25, "the gap of row 2: before group 5");
    CHECK(drag.redrawCovers(NSInsetRect(beforeRow, -0.5, -0.5)), "a redraw where the caret was");
    CHECK(drag.redrawCovers(NSInsetRect(verticalCaret(grid, 4, gap45), -0.5, -0.5)), "and where it goes");

    g_context = "the drag leaves";
    [drag.view() draggingExited:drag.info];
    CHECK_EQ(drag.view().dropTargetRow, -1, "no drop row");
    const Bitmap left = drawSlice(drag.view(), all, kLight);
    CHECK(noCaretIn(left, all, blue), "and no caret");
    drag.done();
}

// In the open group's block, List's boundary between its rows: the track whose row's top is nearest, its index the drop
// row and what the delegate receives, with a bar across the width. The header goes before the first track, the pad after
// the last.
void testDropIntoTheOpenGroup() {
    g_context = "a drop in the open group";
    const RGBA blue = resolved([NSColor systemBlueColor], kLight);
    GridDrag drag = dropView(NSMakeSize(400, 900), rawGroups(12, 5));
    drag.in.click(drag.in.cover(3));  // row 1
    [drag.view() deselectAll];        // the click selected the group: its rows' fill is near the caret's blue
    const GridLayout &grid = drag.grid();
    CHECK_EQ(grid.openGroup(), 3, "group 3 open");
    const double tracksTop = grid.openTracksTop();
    drag.enter(NSMakePoint(300, tracksTop + 2 * kRow + 3));
    CHECK_EQ(drag.view().dropTargetRow, 17, "near the top of track 17's row: before it");
    const NSRect bar = barCaret(grid, tracksTop + 2 * kRow);
    drag.move(NSMakePoint(120, tracksTop + 2 * kRow - 4));
    CHECK_EQ(drag.view().dropTargetRow, 17, "just above it too");
    const Bitmap during = drawSlice(drag.view(), NSMakeRect(0, 0, 400, 900), kLight);
    CHECK(caretDrawn(during, bar, blue), "a bar across the width at the boundary");
    CHECK(noCaretIn(during, NSMakeRect(0, 0, 400, NSMinY(bar) - 2), blue), "and nothing else above it");
    CHECK_TEXT(drag.dropAt(NSMakePoint(300, tracksTop + 2 * kRow + 3)), @"drop 17", "the delegate receives that row's index");

    g_context = "the open group's header and pad";
    CHECK_TEXT(drag.dropAt(NSMakePoint(300, grid.openBlockTop() + 4)), @"drop 15", "the header: before its first track");
    CHECK_TEXT(drag.dropAt(NSMakePoint(300, grid.openBlockTop() + grid.openBlockHeight() - 3)), @"drop 20",
               "the pad: after its last, before the next group");
    drag.enter(NSMakePoint(300, grid.openBlockTop() + grid.openBlockHeight() - 3));
    const Bitmap pad = drawSlice(drag.view(), NSMakeRect(0, 0, 400, 900), kLight);
    CHECK(caretDrawn(pad, barCaret(grid, tracksTop + 5 * kRow), blue), "the bar under the last track");

    g_context = "the open group's tile row";
    const NSRect cover2 = rectOf(grid.coverRect(2));
    const NSRect cover3 = rectOf(grid.coverRect(3));
    const double gapMiddle = (NSMaxX(cover2) + NSMinX(cover3)) / 2;
    CHECK_TEXT(drag.dropAt(NSMakePoint(gapMiddle, NSMidY(cover2))), @"drop 15", "between its tiles, as any row's");
    drag.done();
}

// Past the last tile, the end: the row count as the drop row, -1 to the delegate (List's convention for the end,
// -insertionPlaylistIndexForDropRow:). The caret after the last tile, or under the last group's tracks when it's open.
void testDropPastTheLastTile() {
    g_context = "a drop past the last tile";
    const RGBA blue = resolved([NSColor systemBlueColor], kLight);
    GridDrag drag = dropView(NSMakeSize(400, 600), rawGroups(11, 5));  // the last row holds one tile
    const GridLayout &grid = drag.grid();
    scrollTo(drag.in.host, maxScroll(drag.in.host));
    const double top = clipOriginY(drag.in.host);
    const NSRect slice = NSMakeRect(0, top, 400, 600);
    const NSRect last = rectOf(grid.coverRect(10));  // row 5, the first column
    drag.enter(NSMakePoint(200, grid.totalHeight() - 4));
    CHECK_EQ(drag.view().dropTargetRow, 55, "under the last row: the row count");
    CHECK_EQ([drag.view() insertionPlaylistIndexForDropRow:55], -1, "which inserts at the end");
    // Not the last column: half a gap after it, as between two tiles.
    const NSRect caret = verticalCaret(grid, 10, NSMaxX(last) + grid.gapX() / 2);
    CHECK(drag.redrawCovers(NSInsetRect(caret, -0.5, -0.5)), "the caret's rect asked to redraw");
    const Bitmap end = drawSlice(drag.view(), slice, kLight);
    CHECK(caretDrawn(end, caret, blue), "the caret after the last tile");
    CHECK_TEXT(drag.dropAt(NSMakePoint(200, grid.totalHeight() - 4)), @"drop -1", "the delegate receives -1");
    CHECK_TEXT(drag.dropAt(NSMakePoint(NSMidX(last) + 20, NSMidY(last))), @"drop -1", "the last tile's right half too");
    CHECK_TEXT(drag.dropAt(NSMakePoint(NSMaxX(last) + 60, NSMidY(last))), @"drop -1", "and the empty place after it");

    g_context = "past the end with the last group open";
    drag.in.click(drag.in.cover(10));
    [drag.view() deselectAll];
    CHECK_EQ(drag.grid().openGroup(), 10, "the last group open");
    scrollTo(drag.in.host, maxScroll(drag.in.host));
    const GridLayout &open = drag.grid();
    drag.enter(NSMakePoint(200, open.totalHeight() - 4));
    CHECK_EQ(drag.view().dropTargetRow, 55, "the end");
    const Bitmap under = drawSlice(drag.view(), NSMakeRect(0, clipOriginY(drag.in.host), 400, 600), kLight);
    CHECK(caretDrawn(under, barCaret(open, open.openTracksTop() + 5 * kRow), blue), "a bar under its last track");
    CHECK_TEXT(drag.dropAt(NSMakePoint(200, open.totalHeight() - 4)), @"drop -1", "the delegate receives -1");
    drag.done();
}

// Over an estimated tile, whose boundaries aren't a group's, the nearest real one: the first detected group's start
// before them; after them the first estimated group's start or the end, whichever is fewer tiles away; the end past the
// last tile. The caret goes there, not under the pointer.
void testDropOverEstimatedTiles() {
    g_context = "a drop over estimated tiles";
    const RGBA blue = resolved([NSColor systemBlueColor], kLight);
    GridDrag drag = dropView(NSMakeSize(400, 700), rawSmallWindow(), 8);
    const GridLayout &grid = drag.grid();
    CHECK_EQ(grid.groupCount(), 6, "six tiles: estimated 0 and 1, detected 2 and 3, estimated 4 and 5");
    const auto gapOf = [&](long row) {
        const NSRect a = rectOf(grid.coverRect(row * 2));
        const NSRect b = rectOf(grid.coverRect(row * 2 + 1));
        return NSMakePoint((NSMaxX(a) + NSMinX(b)) / 2, NSMidY(a));
    };
    drag.enter(gapOf(0));
    CHECK_EQ(drag.view().dropTargetRow, 16, "between the estimated tiles before the detected ones: the first detected start");
    const Bitmap before = drawSlice(drag.view(), NSMakeRect(0, 0, 400, 700), kLight);
    CHECK(caretDrawn(before, verticalCaret(grid, 2, grid.metrics().margin / 2), blue), "the caret before its tile");
    CHECK(noCaretIn(before, NSMakeRect(0, 0, 400, NSMinY(rectOf(grid.tileRect(2))) - 2), blue),
          "and none under the pointer");
    CHECK_TEXT(drag.dropAt(gapOf(0)), @"drop 16", "the delegate receives it");
    CHECK_TEXT(drag.dropAt(gapOf(1)), @"drop 20", "between the detected tiles, their boundary");
    CHECK_TEXT(drag.dropAt(gapOf(2)), @"drop 24", "between the estimated tiles after them: the first estimated start");
    drag.enter(gapOf(2));
    const Bitmap after = drawSlice(drag.view(), NSMakeRect(0, 0, 400, 700), kLight);
    CHECK(caretDrawn(after, verticalCaret(grid, 4, grid.metrics().margin / 2), blue), "the caret before that tile");
    const NSRect cover5 = rectOf(grid.coverRect(5));
    CHECK_TEXT(drag.dropAt(NSMakePoint(NSMaxX(cover5) + 8, NSMidY(cover5))), @"drop -1", "past the last tile: the end");
    drag.done();

    // After the detected tiles, the nearer of the first estimated group's start and the end, by tiles.
    g_context = "a drop over estimated tiles nearer the end";
    GridDrag wide = dropView(NSMakeSize(400, 900), rawWideWindow(), 10);
    const GridLayout &wideGrid = wide.grid();
    CHECK_EQ(wideGrid.groupCount(), 24, "24 tiles: estimated 0 to 7, detected 8 to 15, estimated 16 to 23");
    CHECK_EQ(wideGrid.columns(), 2, "two columns");
    scrollTo(wide.in.host, maxScroll(wide.in.host));
    const NSRect bottom = NSMakeRect(0, clipOriginY(wide.in.host), 400, 900);
    CHECK(NSContainsRect(bottom, rectOf(wideGrid.tileRect(16))) && NSContainsRect(bottom, rectOf(wideGrid.tileRect(23))),
          "tile rows 8 to 11 in view");
    const auto wideGap = [&](long row) {
        const NSRect a = rectOf(wideGrid.coverRect(row * 2));
        const NSRect b = rectOf(wideGrid.coverRect(row * 2 + 1));
        return NSMakePoint((NSMaxX(a) + NSMinX(b)) / 2, NSMidY(a));
    };
    CHECK_TEXT(wide.dropAt(wideGap(8)), @"drop 120", "boundary 17, a tile after the detected ones: the first estimated start");
    CHECK_TEXT(wide.dropAt(wideGap(9)), @"drop 120", "boundary 19, three tiles from it and five from the end: it");
    const NSRect cover20 = rectOf(wideGrid.coverRect(20));
    CHECK_TEXT(wide.dropAt(NSMakePoint(8, NSMidY(cover20))), @"drop 120", "boundary 20, four from either: the first");
    CHECK_TEXT(wide.dropAt(wideGap(10)), @"drop -1", "boundary 21, five from it and three from the end: the end");
    CHECK_TEXT(wide.dropAt(wideGap(11)), @"drop -1", "boundary 23, one from the end: the end");
    wide.enter(wideGap(10));
    CHECK_EQ(wide.view().dropTargetRow, 200, "the row count");
    const NSRect cover23 = rectOf(wideGrid.coverRect(23));
    const NSRect atEnd = verticalCaret(wideGrid, 23, NSMaxX(cover23) + wideGrid.metrics().margin / 2);
    CHECK(wide.redrawCovers(NSInsetRect(atEnd, -0.5, -0.5)), "the caret's rect at the end asked to redraw");
    const Bitmap end = drawSlice(wide.view(), bottom, kLight);
    CHECK(caretDrawn(end, atEnd, blue), "the caret after the last tile");
    const NSRect row10 = rectOf(wideGrid.tileRect(20));
    CHECK(noCaretIn(end, NSMakeRect(0, NSMinY(row10) - 2, 400, NSHeight(row10) + 4), blue), "and none under the pointer");
    wide.enter(wideGap(9));
    const Bitmap first = drawSlice(wide.view(), bottom, kLight);
    CHECK(caretDrawn(first, verticalCaret(wideGrid, 16, wideGrid.metrics().margin / 2), blue),
          "boundary 19's caret before the first estimated tile after them");
    wide.done();
}

// With no groups, the rows' nearest boundary and List's bar across the width.
void testDropWithNoGroups() {
    g_context = "a drop with no groups";
    const RGBA blue = resolved([NSColor systemBlueColor], kLight);
    GridDrag drag = dropView(kVisible, rawFlat(30));
    drag.enter(NSMakePoint(300, 3 * kRow + 4));
    CHECK_EQ(drag.view().dropTargetRow, 3, "the nearest boundary: before track 3");
    const Bitmap during = drawSlice(drag.view(), NSMakeRect(0, 0, 400, 300), kLight);
    CHECK(caretDrawn(during, barCaret(drag.grid(), 3 * kRow), blue), "List's bar at the boundary");
    CHECK_TEXT(drag.dropAt(NSMakePoint(300, 3 * kRow + 4)), @"drop 3", "the delegate receives 3");
    scrollTo(drag.in.host, maxScroll(drag.in.host));
    CHECK_TEXT(drag.dropAt(NSMakePoint(300, 30 * kRow - 3)), @"drop -1", "under the last row's middle: the end");
    drag.done();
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
        testEchoBadge();
        testDocumentSizeAtWidths();
        testWidthChangeKeepsTheAnchor();
        testGridAnchorRoundTrip();
        testListAnchorLandsOnTheTileRow();
        testIndexAtPoint();
        testNoGroupsDrawsRows();
        testArtPlanAndMarks();
        testWindowPointsPerTrack();
        testRoundTripThroughGrid();
        testClickOpensAndCloses();
        testOpenScrollsOnlyAsFarAsTheTileRow();
        testDoubleClickPlaysTheGroupStart();
        testClickInTheOpenListIsLists();
        testCmdAndShiftTileClicks();
        testRightClick();
        testDragStartAsksForTheGroup();
        testPressInAMultiSelection();
        testEstimatedTileAndOpenHeader();
        testKeys();
        testKeysOnEstimatedTiles();
        testPressAcrossSwitches();
        testOpenGroupAcrossPushesAndSwitches();
        testOpenBlockDraws();
        testOpenBlockArtPlan();
        testOpenBesideTheAnchorKeepsIt();
        testCorrectionKeepsTheAnchorTrack();
        testWhatStillDropsTheHint();
        testEditAboveTheAnchor();
        testOpenGroupAcrossEdits();
        testQuitReleasesTheHintTrack();
        testCaptionBadges();
        testListRoundTripWithAGroupOpen();
        testDropBetweenTiles();
        testDropIntoTheOpenGroup();
        testDropPastTheLastTile();
        testDropOverEstimatedTiles();
        testDropWithNoGroups();
    }
    TEST_MAIN_END();
}
