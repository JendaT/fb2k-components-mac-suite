//
//  SimPlaylistViewRowsTests.mm
//  foo_simplaylist_mac
//
//  The Rows style's draw (p6-design Y6), window-less as the other view suites are (Tests/ViewFixtures.h): a view given
//  Rows' styled settings, the group column at 0 as the columns controller shows it in Rows (D173), and the layout the
//  push derives with displayPolicy of the same settings. Pixel probes, not an image compare: a solid fake cover in each
//  track row's cell for detected groups and none for estimated groups or an ungrouped playlist; covers looked up only
//  by group starts, once a draw; title and artist inked in their bands and the length in the right 60 points; no column
//  values asked, and Rows text only for the rows a 300-point slice meets; a light header 28 points tall with its rule,
//  and with none the first track at 0; the selection and the playing row filled from x 1; the art plan with no group
//  column to gate it; the cell column a cover's arrival redraws and marks, and a draw inside it that lays out no text;
//  and List's bytes the same after a round trip through Rows in the same process; the echo (W17): -1 draws as before it
//  existed, a row from x 0 in the playing tint at half its alpha with the title's mark, unlike a plain or the playing row;
//  a decorator's row icon (p9s-design G1): inked in the 16-point slot just left of the length's gap and nowhere else, in
//  its own colour or the text's, the title cut where the slot starts, none with decorations off (today's bytes) or for no
//  or an unknown icon, and none where the row has no room for the slot; the title's, the artist's and the length's ends
//  with Duration alone, against fixed numbers (K3); other columns (Core/RowsBandTests.cpp has the geometry's every case):
//  in the same slots on every row, their fonts and colours, struck through and selected, left out for room, none at all, and
//  a queue change in one style that the other shows once it's back. Art is at scale 1, as a view with no window has it.
//  Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm src/UI/SimPlaylistTagField.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "../src/UI/SimPlaylistView+Styles.h"
#import "../src/Core/DecorationStore.h"
#import "../../../shared/UIStyles.h"
#include "simplaylist/DisplayStyle.h"
#include "../src/Core/CoreNames.h"

#include <cmath>
#include <set>
#include <string>
#include <vector>

using namespace fixtures;

// Records the art plans the view sends, which the fixture's data source takes and drops.
@interface PlanRecordingSource : FakeViewDataSource
@property (nonatomic) NSInteger plans;
@property (nonatomic) NSRange lastGroups;
@property (nonatomic) NSRange lastVisibleGroups;
@end

@implementation PlanRecordingSource
- (void)playlistView:(SimPlaylistView *)view
    prepareArtForGroupRange:(NSRange)groups
          visibleGroupRange:(NSRange)visibleGroups
           layoutGeneration:(uint64_t)layoutGeneration {
    _plans++;
    _lastGroups = groups;
    _lastVisibleGroups = visibleGroups;
}
@end

// Decorations as a provider's come back (G1): every track iconId in iconRGBA, no tint, and with iconId 0 a decoration
// with no icon. With longTitles each title is 200 l's, which runs into the length and, being narrow, is cut within a few
// points of where its band ends.
@interface IconDecorationSource : FakeViewDataSource
@property (nonatomic) uint32_t iconId;
@property (nonatomic) uint32_t iconRGBA;
@property (nonatomic) BOOL longTitles;
@end

@implementation IconDecorationSource
- (RowDecoration *)playlistView:(SimPlaylistView *)view rowDecorationForIndex:(NSInteger)playlistIndex {
    RowDecoration *decoration = [[RowDecoration alloc] init];
    decoration.iconId = _iconId;
    decoration.iconRGBA = _iconRGBA;
    return decoration;
}
- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view rowsTextForIndex:(NSInteger)playlistIndex {
    NSArray<NSString *> *values = [super playlistView:view rowsTextForIndex:playlistIndex];
    if (!_longTitles) return values;
    return @[[@"" stringByPaddingToLength:200 withString:@"l" startingAtIndex:0], values[1], values[2]];
}
@end

// A text that keeps where it was last drawn, to the point: the draw hands the data source's own strings to
// -drawInRect:withAttributes:.
@interface DrawnText : NSString
@property (nonatomic) NSRect drawn;  // NSZeroRect: not drawn
@property (nonatomic, copy) NSDictionary *attributes;
@property (nonatomic) NSInteger draws;
@end

@implementation DrawnText {
    NSString *_text;
}
+ (instancetype)text:(NSString *)text {
    DrawnText *drawn = [[self alloc] init];
    drawn->_text = [text copy];
    return drawn;
}
- (NSUInteger)length {
    return _text.length;
}
- (unichar)characterAtIndex:(NSUInteger)index {
    return [_text characterAtIndex:index];
}
- (void)drawInRect:(NSRect)rect withAttributes:(NSDictionary<NSAttributedStringKey, id> *)attributes {
    self.drawn = rect;
    self.attributes = attributes;
    self.draws++;
    [super drawInRect:rect withAttributes:attributes];
}
@end

// Title, artist and columnCount texts for each row, DrawnText, kept by playlist index. A column's text is "c<column> r<row>",
// but nothing in every third row, and where queueColumn says, the queue's: "q<queue>".
@interface ColumnTextSource : FakeViewDataSource
@property (nonatomic) NSInteger queueColumn;  // -1 for none
@property (nonatomic) NSInteger queue;
@property (nonatomic) BOOL strikes;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSArray<DrawnText *> *> *given;
@end

@implementation ColumnTextSource
- (instancetype)init {
    self = [super init];
    if (self) {
        _queueColumn = -1;
        _given = [NSMutableDictionary dictionary];
    }
    return self;
}
- (NSString *)textForRow:(NSInteger)row column:(NSInteger)column {
    if (column == _queueColumn) return [NSString stringWithFormat:@"q%ld", (long)_queue];
    return row % 3 == 2 ? @"" : [NSString stringWithFormat:@"c%ld r%ld", (long)column, (long)row];
}
- (NSArray<NSString *> *)textsForIndex:(NSInteger)index startingWith:(NSArray<NSString *> *)first {
    NSMutableArray<DrawnText *> *texts = [NSMutableArray array];
    for (NSString *text in first) [texts addObject:[DrawnText text:text]];
    for (NSUInteger i = 0; i < self.columnCount; i++) {
        [texts addObject:[DrawnText text:[self textForRow:index column:(NSInteger)i]]];
    }
    _given[@(index)] = texts;
    return texts;
}
- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view rowsTextForIndex:(NSInteger)playlistIndex {
    [self.rowsAsked addObject:@(playlistIndex)];
    return [self textsForIndex:playlistIndex
                  startingWith:@[[NSString stringWithFormat:@"Title %ld", (long)playlistIndex], @"Artist"]];
}
- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view columnValuesForIndex:(NSInteger)playlistIndex {
    [self.valuesAsked addObject:@(playlistIndex)];
    return [self textsForIndex:playlistIndex startingWith:@[]];
}
- (RowDecoration *)playlistView:(SimPlaylistView *)view rowDecorationForIndex:(NSInteger)playlistIndex {
    RowDecoration *decoration = [[RowDecoration alloc] init];
    decoration.strikethrough = _strikes;
    return decoration;
}
@end

// The same texts for every row, DrawnText or not.
@interface FixedTextSource : FakeViewDataSource
@property (nonatomic, copy) NSArray<NSString *> *texts;
@end

@implementation FixedTextSource
- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view rowsTextForIndex:(NSInteger)playlistIndex {
    [self.rowsAsked addObject:@(playlistIndex)];
    return _texts;
}
@end

namespace {

// Rows at display size 1 (D171): 48-point tracks, 28-point light headers, a 40-point cover 6 points in from the left
// and 4 from the row's top, the cell 52 points wide, the text from x 56 to 8 points short of the right edge.
const NSSize kVisible = NSMakeSize(400, 300);
const NSRect kSlice = NSMakeRect(0, 0, 400, 300);
const CGFloat kTrack = 48;
const CGFloat kHeader = 28;
const CGFloat kCoverLeft = 6;
const CGFloat kCoverSide = 40;
const CGFloat kCell = 52;
const CGFloat kTextX = 56;

const NSAppearanceName kLight = NSAppearanceNameAqua;

simplaylist::SimPlaylistSettings rowsSettings(long groupHeaders, long displaySize = 1) {
    simplaylist::SimPlaylistSettings s = settings();
    s.displayStyle = simplaylist::kDisplayStyleRows;
    s.rowsGroupHeaders = groupHeaders;
    s.displaySize = displaySize;
    return s;
}

// 24 tracks in four groups of 5, 7, 8 and 4, the third with two subgroups, all detected.
simplaylist::GroupLayout rawGrouped() {
    return simplaylist::makeGroupLayout(24, 24, {0, 5, 12, 20}, {"Album 0", "Album 1", "Album 2", "Album 3"},
                                        {12, 16}, {"Disc 1", "Disc 2"});
}

// 40 tracks, detection over [16, 24) with groups at 16 and 20: with K 8, estimated groups at 0, 8, 24 and 32.
simplaylist::GroupLayout rawWindow() {
    simplaylist::GroupLayout window;
    window.itemCount = 40;
    window.detectedBegin = 16;
    window.detectedEnd = 24;
    window.groupStarts = {16, 20};
    window.groupHeaders = {"Album X", "Album Y"};
    return window;
}

simplaylist::GroupLayout rawFlat(size_t items) {
    return simplaylist::makeGroupLayout(items, items, {}, {}, {}, {});
}

// As the controller hands a view over to Rows: the group column hidden, Rows' styled settings, then the layout the
// push derives from the raw groups with displayPolicy of the same settings.
void showRows(const HostedView &host, const simplaylist::SimPlaylistSettings &s, const simplaylist::GroupLayout &raw,
              size_t estimatedK = 0) {
    host.view.groupColumnWidth = 0;
    [host.view applySettings:simplaylist::styledViewSettings(s)];
    [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(s), estimatedK)];
}

HostedView rowsView(const simplaylist::SimPlaylistSettings &s, const simplaylist::GroupLayout &raw, size_t estimatedK = 0,
                    Class sourceClass = Nil) {
    HostedView host = hostedView(kVisible);
    if (sourceClass) {
        FakeViewDataSource *source = [[sourceClass alloc] init];
        source.columnCount = host.source.columnCount;
        host.source = source;
        host.view.dataSource = source;
    }
    showRows(host, s, raw, estimatedK);
    return host;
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

NSRect trackRect(const HostedView &host, NSInteger index) {
    return [host.view rectForRow:[host.view rowForPlaylistIndex:index]];
}

bool coverInCell(const Bitmap &bitmap, NSRect row) {
    const CGFloat top = NSMinY(row) + 4;
    return sameRGB(bitmap.at(kCoverLeft + 2, top + 2), kMagenta, 2) &&
           sameRGB(bitmap.at(kCoverLeft + kCoverSide / 2, top + kCoverSide / 2), kMagenta, 2) &&
           sameRGB(bitmap.at(kCoverLeft + kCoverSide - 3, top + kCoverSide - 3), kMagenta, 2);
}

int magentaCount(const Bitmap &bitmap, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1) {
    int count = 0;
    for (CGFloat y = y0; y < y1; y++) {
        for (CGFloat x = x0; x < x1; x++) {
            if (sameRGB(bitmap.at(x, y), kMagenta, 8)) count++;
        }
    }
    return count;
}

// Each track row of a detected group shows its group's cover in the cell, header rows none, light headers and none.
void testCoverInEachTrackRow() {
    for (long headers : {1L, 0L}) {
        g_context = headers ? "covers, light headers" : "covers, no headers";
        HostedView host = rowsView(rowsSettings(headers), rawGrouped());
        host.source.artImage = solidCover();
        const NSRect whole = host.view.bounds;
        CHECK_DOUBLE_EQ(NSHeight(whole), 24 * kTrack + (headers ? 4 * kHeader : 0), "the document: Rows' rows");
        const Bitmap bitmap = drawSlice(host.view, whole, kLight);
        bool every = true;
        for (NSInteger i = 0; i < 24; i++) {
            if (!coverInCell(bitmap, trackRect(host, i))) every = false;
        }
        CHECK(every, "every track row has the cover in its cell, 6 points in and 4 down");
        if (headers) {
            int inHeaders = 0;
            for (NSInteger g = 0; g < 4; g++) {
                const NSRect header = [host.view rectForRow:[host.view rowForGroupHeader:g]];
                inHeaders += magentaCount(bitmap, 0, NSMinY(header), NSWidth(whole), NSMaxY(header));
            }
            CHECK_EQ(inHeaders, 0, "and no header row has any of it");
        }
        CHECK_EQ(magentaCount(bitmap, kCell, 0, NSWidth(whole), NSHeight(whole)), 0, "nor anything right of the cell");
    }
}

// An estimated group's cell is blank and asks for nothing; an ungrouped playlist has no cell, and its text starts at
// x 8.
void testNoCoverForEstimatedOrFlat() {
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    {
        g_context = "estimated groups";
        HostedView host = rowsView(rowsSettings(1), rawWindow(), 8);
        host.source.artImage = solidCover();
        CHECK_EQ(host.view.groupStarts.count, (NSUInteger)6, "two detected groups and four estimated around them");
        const Bitmap bitmap = drawSlice(host.view, host.view.bounds, kLight);
        bool estimatedBlank = true;
        bool detectedShown = true;
        for (NSInteger i = 0; i < 40; i++) {
            const NSRect row = trackRect(host, i);
            if (i >= 16 && i < 24) {
                if (!coverInCell(bitmap, row)) detectedShown = false;
            } else if (inkCount(bitmap, 0, NSMinY(row), kCell, NSMaxY(row), background, 4) != 0) {
                estimatedBlank = false;
            }
        }
        CHECK(detectedShown, "a detected group's tracks show its cover");
        CHECK(estimatedBlank, "an estimated group's cells are blank: no cover, no placeholder");
        checkArray(host.source.artAsked, (@[ @16, @20 ]), "art asked for the detected groups' starts alone, once each");
    }
    {
        g_context = "ungrouped";
        HostedView host = rowsView(rowsSettings(1), rawFlat(30));
        host.source.artImage = solidCover();
        CHECK_EQ(host.view.groupStarts.count, (NSUInteger)0, "no groups");
        const Bitmap bitmap = drawSlice(host.view, host.view.bounds, kLight);
        CHECK_EQ(magentaCount(bitmap, 0, 0, NSWidth(host.view.bounds), NSHeight(host.view.bounds)), 0, "no cover drawn");
        CHECK_EQ(host.source.artAsked.count, (NSUInteger)0, "and none asked for");
        const NSRect row = trackRect(host, 3);
        CHECK_EQ(inkCount(bitmap, 0, NSMinY(row), 8, NSMaxY(row), background, 24), 0, "nothing left of x 8");
        CHECK(inkCount(bitmap, 8, NSMinY(row), 40, NSMidY(row), background, 24) > 0, "the title starts at x 8");
        CHECK(NSIsEmptyRect(host.view.artColumnRectInView), "no cell column for a cover's arrival to redraw");
    }
}

// One lookup per group a draw, by the group's first index: never per track row.
void testArtAskedAtGroupStarts() {
    g_context = "art asked";
    HostedView host = rowsView(rowsSettings(1), rawGrouped());
    drawSlice(host.view, host.view.bounds, kLight);
    checkArray(host.source.artAsked, (@[ @0, @5, @12, @20 ]), "the whole document: each group's start once");
    [host.source.artAsked removeAllObjects];
    drawSlice(host.view, kSlice, kLight);
    // Header 0 to 28, tracks 0-4 to 268, header 1 to 296, then track 5's row.
    checkArray(host.source.artAsked, (@[ @0, @5 ]), "300 points: the two groups the slice meets");
}

// Title over artist from x 56, the length in the right 60 points, and nothing between the cover and the text.
void testTextBands() {
    g_context = "text bands";
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    HostedView host = rowsView(rowsSettings(1), rawGrouped());
    const Bitmap bitmap = drawSlice(host.view, host.view.bounds, kLight);
    const CGFloat width = NSWidth(host.view.bounds);
    CHECK_DOUBLE_EQ(width, kVisible.width, "the document is the clip's width");
    bool titles = true, artists = true, lengths = true, gaps = true, middles = true;
    for (NSInteger i = 0; i < 24; i++) {
        const NSRect row = trackRect(host, i);
        const CGFloat split = NSMinY(row) + 25;
        if (inkCount(bitmap, kTextX, NSMinY(row), width - 60, split, background, 24) < 10) titles = false;
        if (inkCount(bitmap, kTextX, split, width - 60, NSMaxY(row), background, 24) < 10) artists = false;
        if (inkCount(bitmap, width - 60, NSMinY(row), width, NSMaxY(row), background, 24) < 10) lengths = false;
        if (inkCount(bitmap, kCoverLeft + kCoverSide + 1, NSMinY(row), kTextX, NSMaxY(row), background, 4) != 0) gaps = false;
        // T<i> and A<i> are short: past them, and short of the length, nothing.
        if (inkCount(bitmap, kTextX + 60, NSMinY(row), width - 60, NSMaxY(row), background, 4) != 0) middles = false;
    }
    CHECK(titles, "each track's title inks its upper band");
    CHECK(artists, "and its artist the lower band");
    CHECK(lengths, "and its length the right 60 points");
    CHECK(gaps, "nothing between the cover and the text");
    CHECK(middles, "nothing between the text and the length");
    CHECK_EQ(host.source.valuesAsked.count, (NSUInteger)0, "a Rows draw asks for no column values");
}

// Rows text only for the rows a 300-point slice meets, wherever it is, each once, and no column values.
void testRowsTextFitsTheRect() {
    const NSInteger rowsTheRectHolds = (NSInteger)std::ceil(kVisible.height / kTrack) + 1;
    HostedView host = rowsView(rowsSettings(0), rawFlat(100000));
    for (CGFloat top : {(CGFloat)0, (CGFloat)10000, (CGFloat)(100000 * kTrack - 300)}) {
        g_context = "Rows text asked, from y " + std::to_string((long)top);
        scrollTo(host, top);
        CHECK(clipOriginY(host) == top, "scrolled there");
        [host.view clearFormattedValuesCache];
        [host.source.rowsAsked removeAllObjects];
        drawSlice(host.view, NSMakeRect(0, top, kVisible.width, kVisible.height), kLight);

        NSArray<NSNumber *> *asked = host.source.rowsAsked;
        CHECK(asked.count > 0, "the rows in the rect are asked for");
        CHECK(asked.count <= (NSUInteger)rowsTheRectHolds, "no more rows than the rect holds");
        const NSInteger first = (NSInteger)std::floor(top / kTrack);
        std::set<NSInteger> seen;
        bool inRect = true;
        for (NSNumber *index in asked) {
            const NSInteger i = index.integerValue;
            if (i < first || i >= first + rowsTheRectHolds) inRect = false;
            seen.insert(i);
        }
        CHECK(inRect, "every one of them meets the rect");
        CHECK(seen.size() == asked.count, "and none twice");
        CHECK_EQ(host.source.valuesAsked.count, (NSUInteger)0, "no column values asked");
    }

    g_context = "Rows text cached";
    [host.source.rowsAsked removeAllObjects];
    drawSlice(host.view, NSMakeRect(0, clipOriginY(host), kVisible.width, kVisible.height), kLight);
    CHECK_EQ(host.source.rowsAsked.count, (NSUInteger)0, "the same rows again come from the cache");
}

// With no headers a rule from the text to 8 points short of the right edge parts an album from the one above it: none over the
// first, beside the cover, above a selected track or between estimated groups.
void testRuleBetweenAlbums() {
    g_context = "a rule between albums";
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    const auto ink = [&](const Bitmap &bitmap, const HostedView &host, NSInteger index, CGFloat x0, CGFloat x1) {
        const CGFloat y = NSMinY(trackRect(host, index));
        return inkCount(bitmap, x0, y, x1, y + 1, background, 2);
    };
    HostedView host = rowsView(rowsSettings(0), rawGrouped());
    [host.view selectAndFocusPlaylistIndex:12];
    const Bitmap bitmap = drawSlice(host.view, host.view.bounds, kLight);
    CHECK_EQ(ink(bitmap, host, 5, kTextX, 392), 392 - (int)kTextX, "the whole rule over the second album's first track");
    CHECK_EQ(ink(bitmap, host, 5, 0, kTextX) + ink(bitmap, host, 5, 392, 400), 0, "and nothing beside it");
    CHECK_EQ(inkCount(bitmap, kTextX, NSMinY(trackRect(host, 5)) + 1, 392, NSMinY(trackRect(host, 5)) + 2, background, 2), 0,
             "one point thick");
    CHECK_EQ(ink(bitmap, host, 0, 0, 400), 0, "none over the first album");
    CHECK_EQ(ink(bitmap, host, 6, 0, 400), 0, "nor inside one");
    [host.view selectAndFocusPlaylistIndex:0];
    const Bitmap other = drawSlice(host.view, host.view.bounds, kLight);
    CHECK_EQ(ink(other, host, 12, kTextX, 392), 392 - (int)kTextX, "a selected track's comes back when it isn't");
    CHECK(sameRGB(bitmap.at(392 - 1, NSMinY(trackRect(host, 12))), bitmap.at(394, NSMinY(trackRect(host, 12))), 2),
          "and is hidden while it is");
    HostedView window = rowsView(rowsSettings(0), rawWindow(), 8);
    const Bitmap estimated = drawSlice(window.view, window.view.bounds, kLight);
    CHECK(ink(estimated, window, 20, kTextX, 392) > 300, "a detected album has it");
    CHECK_EQ(ink(estimated, window, 24, 0, 400) + ink(estimated, window, 8, 0, 400), 0, "an estimated one none");
}

// Light headers are 28 points at display size 1 (25 and 32 at the other two), with the header's text and a rule along
// the top of every one but the first; with none the first track's row starts at 0.
void testHeaderGeometry() {
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    {
        g_context = "light header";
        HostedView host = rowsView(rowsSettings(1), rawGrouped());
        CHECK([host.view isRowGroupHeader:0], "row 0 is group 0's header");
        CHECK(NSEqualRects([host.view rectForRow:0], NSMakeRect(0, 0, 400, kHeader)), "28 points tall, full width");
        CHECK(NSEqualRects(trackRect(host, 0), NSMakeRect(0, kHeader, 400, kTrack)), "the first track under it, 48 tall");
        CHECK_EQ([host.view rowCount], 24 + 4, "a row per track and per group: no subgroup rows");
        const NSRect header1 = [host.view rectForRow:[host.view rowForGroupHeader:1]];
        CHECK_DOUBLE_EQ(NSMinY(header1), kHeader + 5 * kTrack, "group 1's header after group 0's five tracks");

        const Bitmap bitmap = drawSlice(host.view, host.view.bounds, kLight);
        CHECK(inkCount(bitmap, kCoverLeft, 0, 200, kHeader, background, 24) > 20, "the header's text, from the covers' edge");
        CHECK(inkCount(bitmap, 300, NSMinY(header1), 390, NSMinY(header1) + 1, background, 2) > 80,
              "a rule along the top of group 1's header");
        CHECK_EQ(inkCount(bitmap, 300, NSMinY(header1) + 1, 390, NSMaxY(header1), background, 2), 0,
                 "and nothing else across the right of it");
        CHECK_EQ(inkCount(bitmap, 300, 0, 390, 1, background, 2), 0, "no rule at the document's top");
    }
    {
        g_context = "no headers";
        HostedView host = rowsView(rowsSettings(0), rawGrouped());
        host.source.artImage = solidCover();
        CHECK_EQ([host.view rowCount], 24, "a row per track");
        CHECK_EQ([host.view playlistIndexForRow:0], 0, "row 0 is track 0");
        CHECK(NSEqualRects([host.view rectForRow:0], NSMakeRect(0, 0, 400, kTrack)), "starting at 0");
        const Bitmap bitmap = drawSlice(host.view, kSlice, kLight);
        CHECK(coverInCell(bitmap, NSMakeRect(0, 0, 400, kTrack)), "its cover 4 points from the top");
    }
    {
        g_context = "compact and large";
        HostedView compact = rowsView(rowsSettings(1, 0), rawGrouped());
        CHECK(NSEqualRects([compact.view rectForRow:0], NSMakeRect(0, 0, 400, 25)), "compact: a 25-point header");
        CHECK(NSEqualRects(trackRect(compact, 0), NSMakeRect(0, 25, 400, 40)), "and 40-point tracks");
        CHECK_EQ(compact.view.artPixels, 32, "a 32-point cover");
        HostedView large = rowsView(rowsSettings(1, 2), rawGrouped());
        CHECK(NSEqualRects([large.view rectForRow:0], NSMakeRect(0, 0, 400, 32)), "large: a 32-point header");
        CHECK(NSEqualRects(trackRect(large, 0), NSMakeRect(0, 32, 400, 56)), "and 56-point tracks");
        CHECK_EQ(large.view.artPixels, 48, "a 48-point cover");
    }
}

// The selection and the playing row fill their rows from x 0: no group column, and under the cover's cell too.
void testSelectionFromZero() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("selection, ") + ([appearance isEqualToString:kLight] ? "light" : "dark");
        HostedView host = rowsView(rowsSettings(1), rawGrouped());
        host.source.artImage = solidCover();
        [host.view applySelection:[NSIndexSet indexSetWithIndex:2]];
        host.view.playingIndex = 4;
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
        const RGBA background = resolved([NSColor controlBackgroundColor], appearance);
        const RGBA selection = refinedSelection(appearance);
        const NSRect selected = trackRect(host, 2);
        CHECK(sameRGB(bitmap.at(1, NSMidY(selected)), selection, 1), "the selected row is filled from x 1");
        CHECK(sameRGB(bitmap.at(kCoverLeft + kCoverSide + 2, NSMidY(selected)), selection, 1), "past the cover");
        CHECK(sameRGB(bitmap.at(395, NSMinY(selected) + 2), selection, 1), "to the right edge");
        CHECK(coverInCell(bitmap, selected), "with its cover over it");
        CHECK(sameRGB(bitmap.at(1, NSMidY(trackRect(host, 3))), background, 1), "an unselected row is the background");

        const RGBA yellow = resolved([NSColor systemYellowColor], appearance);
        const RGBA tint = {(int)std::lround(yellow.r * 0.15), (int)std::lround(yellow.g * 0.15),
                           (int)std::lround(yellow.b * 0.15), (int)std::lround(255 * 0.15)};
        const RGBA playing = bitmap.at(1, NSMidY(trackRect(host, 4)));
        CHECK(sameRGB(playing, tint, 2) && std::abs(playing.a - tint.a) <= 2, "the playing row's tint from x 0 too");
    }
}

// Whether two draws of one slice have the same bytes in [x0, x1) x [y0, y1), view coordinates.
bool sameRegion(const Bitmap &a, const Bitmap &b, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1) {
    for (CGFloat y = y0; y < y1; y++) {
        for (CGFloat x = x0; x < x1; x++) {
            const RGBA p = a.at(x, y);
            const RGBA q = b.at(x, y);
            if (p.r != q.r || p.g != q.g || p.b != q.b || p.a != q.a) return false;
        }
    }
    return true;
}

// The echo (p7-design W17, D225) in Rows: -1 draws what a view that never had one draws; at track 4 the row from x 0 holds
// the playing tint at half its alpha, the cover over it, and the title "\u25B7 " in front, every other row as before;
// the playing row's fill and mark differ from it, and the playing row wins on its own row.
void testEcho() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("echo, ") + ([appearance isEqualToString:kLight] ? "light" : "dark");
        HostedView plain = rowsView(rowsSettings(1), rawGrouped());
        plain.source.artImage = solidCover();
        CHECK_EQ(plain.view.echoIndex, -1, "none by default");
        const Bitmap before = drawSlice(plain.view, kSlice, appearance);

        HostedView host = rowsView(rowsSettings(1), rawGrouped());
        host.source.artImage = solidCover();
        host.view.echoIndex = 4;
        const Bitmap echo = drawSlice(host.view, kSlice, appearance);
        host.view.echoIndex = -1;
        CHECK(drawSlice(host.view, kSlice, appearance).bytes == before.bytes, "-1, set back, draws today's bytes");

        const RGBA yellow = resolved([NSColor systemYellowColor], appearance);
        const RGBA half = {(int)std::lround(yellow.r * 0.075), (int)std::lround(yellow.g * 0.075),
                           (int)std::lround(yellow.b * 0.075), (int)std::lround(255 * 0.075)};
        const NSRect row = trackRect(host, 4);
        const RGBA tinted = echo.at(1, NSMidY(row));
        CHECK(sameRGB(tinted, half, 2) && std::abs(tinted.a - half.a) <= 2, "the row from x 0: half the playing tint");
        CHECK(coverInCell(echo, row), "with its cover over it");
        CHECK(!sameRegion(echo, before, kTextX, NSMinY(row), kTextX + 40, NSMidY(row)), "the title's start: the mark");
        CHECK(sameRegion(echo, before, 0, 0, NSWidth(kSlice), NSMinY(row)) &&
                  sameRegion(echo, before, 0, NSMaxY(row), NSWidth(kSlice), NSHeight(kSlice)),
              "every other row as before");

        HostedView playingHost = rowsView(rowsSettings(1), rawGrouped());
        playingHost.source.artImage = solidCover();
        playingHost.view.playingIndex = 4;
        const Bitmap playing = drawSlice(playingHost.view, kSlice, appearance);
        CHECK(std::abs(playing.at(1, NSMidY(row)).a - tinted.a) > 10, "the echo's fill isn't the playing row's");
        CHECK(!sameRegion(echo, playing, kTextX, NSMinY(row), kTextX + 40, NSMidY(row)), "nor its mark");
        playingHost.view.echoIndex = 4;
        CHECK(drawSlice(playingHost.view, kSlice, appearance).bytes == playing.bytes,
              "the playing row wins on the same row");
    }
}

// Rows plans art with no group column to gate it: List's plan sends nothing at a group column of 0.
void testArtPlanWithNoGroupColumn() {
    g_context = "art plan";
    HostedView host = rowsView(rowsSettings(1), rawGrouped(), 0, [PlanRecordingSource class]);
    PlanRecordingSource *source = (PlanRecordingSource *)host.source;
    // Viewing 300-600: group 1's tracks (296-632). A screen each way, 0-900, takes in group 0 and group 2 (from 632).
    scrollTo(host, 300);
    drawSlice(host.view, NSMakeRect(0, 300, kVisible.width, kVisible.height), kLight);
    CHECK(source.plans > 0, "a draw sends a plan");
    CHECK(NSEqualRanges(source.lastVisibleGroups, NSMakeRange(1, 1)), "the group in view: 1");
    CHECK(NSEqualRanges(source.lastGroups, NSMakeRange(0, 3)), "and a screen each way: groups 0 to 2");
    CHECK_EQ(host.view.artPixels, 40, "covers decoded to Rows' 40 points at scale 1");
}

// A cover's arrival redraws the cell column in view, ArtColumnMarks.h's column 52 points wide; the rest of the column
// is marked; and a draw inside the column paints backgrounds and covers and lays out no text.
void testCellColumn() {
    g_context = "cell column";
    HostedView host = rowsView(rowsSettings(1), rawGrouped());
    host.source.artImage = solidCover();
    scrollTo(host, 300);
    CHECK(NSEqualRects(host.view.artColumnRectInView, NSMakeRect(0, 300, kCell, 300)), "the cell column in view");

    [host.view resetCounts];
    [host.view markArtColumnOutsideView];
    const CGFloat height = NSHeight(host.view.bounds);
    CHECK_EQ(host.view.redrawRequests, 2, "above and below the view");
    CHECK(NSEqualRects(host.view.lastRedrawRect, NSMakeRect(0, 600, kCell, height - 600)), "below, the cell's width");

    [host.view applySelection:[NSIndexSet indexSetWithIndex:6]];
    [host.view clearFormattedValuesCache];
    [host.source.rowsAsked removeAllObjects];
    const Bitmap cell = drawSlice(host.view, host.view.artColumnRectInView, kLight);
    CHECK_EQ(host.source.rowsAsked.count, (NSUInteger)0, "a draw inside the cell column lays out no text");
    const NSRect selected = trackRect(host, 6);
    CHECK(coverInCell(cell, selected), "it draws the covers");
    CHECK(sameRGB(cell.at(1, NSMidY(selected)), refinedSelection(kLight), 1),
          "and the rows' backgrounds");
    drawSlice(host.view, NSMakeRect(0, 300, kCell + 1, 300), kLight);
    CHECK(host.source.rowsAsked.count > 0, "one a point wider does");
}

// The same slice twice in Rows gives the same bytes; List, then Rows, then List again in one process gives List's bytes
// back, at the top and scrolled, in light and dark.
void testRoundTripThroughRows() {
    const simplaylist::SimPlaylistSettings list = settings();
    const simplaylist::SimPlaylistSettings rows = rowsSettings(1);
    const simplaylist::GroupLayout raw = rawGrouped();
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

            showRows(host, rows, raw);
            scrollTo(host, top);
            const Bitmap rowsA = drawSlice(host.view, slice, appearance);
            const Bitmap rowsB = drawSlice(host.view, slice, appearance);
            CHECK(rowsA.bytes == rowsB.bytes, "Rows: two draws of the slice give identical bytes");
            CHECK(rowsA.bytes != before.bytes, "and not List's");
            CHECK(host.source.rowsAsked.count > 0, "Rows asked for its text");

            host.view.groupColumnWidth = simplaylist_config::kDefaultGroupColumnWidth;
            [host.view applySettings:list];
            [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(list), 0)];
            scrollTo(host, top);
            const Bitmap after = drawSlice(host.view, slice, appearance);
            CHECK(after.bytes == before.bytes, "List after Rows draws List's bytes");
        }
    }
}

// --- A decorator's row icon (p9s-design G1) ---

// Pure green, 0xRRGGBBAA, which nothing else in Rows draws.
const uint32_t kGreenRGBA = 0x00FF00FF;
// jl_icon_circle_filled (shared/jl_decorator_api.h): the most ink of the glyphs.
const uint32_t kIconFilled = 4;

// Pixels at least half covered by pure green over the light background: the icon.
int greenCount(const Bitmap &bitmap, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1) {
    int count = 0;
    for (CGFloat y = y0; y < y1; y++) {
        for (CGFloat x = x0; x < x1; x++) {
            const RGBA p = bitmap.at(x, y);
            if (p.g > 200 && p.r < 128 && p.b < 128) count++;
        }
    }
    return count;
}

// As the controller makes a view with a provider: decorations on and List's 16-point gutter.
void decorate(const HostedView &host) {
    host.view.decorationsEnabled = YES;
    host.view.decorationGutterWidth = 16;
}

// Track index's icon slot as the draw takes it: its length "D<index>" right-aligned 8 points in from the right, 12 points
// between the length and the text band, and the band's last 16 points, across the row's height.
NSRect iconSlot(const HostedView &host, NSInteger index) {
    NSFont *lengthFont = fb2k_ui::monospacedDigitFont(static_cast<fb2k_ui::SizeVariant>(1));
    NSString *length = [NSString stringWithFormat:@"D%ld", (long)index];
    const CGFloat width = std::ceil([length sizeWithAttributes:@{NSFontAttributeName: lengthFont}].width);
    const NSRect row = trackRect(host, index);
    const CGFloat textRight = NSMaxX(row) - 8 - width - 12;
    return NSMakeRect(textRight - 16, NSMinY(row), 16, NSHeight(row));
}

// With a provider each track row's icon is in its slot, in the decoration's colour, and nowhere else: not in the cover's
// cell, the text, the length or a header; the covers and titles draw as before.
void testDecoratorIcon() {
    g_context = "decorator icon";
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    HostedView host = rowsView(rowsSettings(1), rawGrouped(), 0, [IconDecorationSource class]);
    IconDecorationSource *source = (IconDecorationSource *)host.source;
    source.iconId = kIconFilled;
    source.iconRGBA = kGreenRGBA;
    source.artImage = solidCover();
    decorate(host);
    CHECK_DOUBLE_EQ(NSWidth(host.view.bounds), kVisible.width, "the gutter widens no Rows document");
    const Bitmap bitmap = drawSlice(host.view, host.view.bounds, kLight);
    bool inked = true, onlyThere = true, centred = true, covers = true, titles = true, lengths = true;
    for (NSInteger i = 0; i < 24; i++) {
        const NSRect row = trackRect(host, i);
        const NSRect slot = iconSlot(host, i);
        const int inSlot = greenCount(bitmap, NSMinX(slot), NSMinY(slot), NSMaxX(slot), NSMaxY(slot));
        if (inSlot < 20) inked = false;
        if (greenCount(bitmap, 0, NSMinY(row), NSWidth(row), NSMaxY(row)) != inSlot) onlyThere = false;
        const int left = greenCount(bitmap, NSMinX(slot), NSMinY(slot), NSMidX(slot), NSMaxY(slot));
        const int top = greenCount(bitmap, NSMinX(slot), NSMinY(slot), NSMaxX(slot), NSMidY(slot));
        if (std::abs(2 * left - inSlot) > inSlot / 4 || std::abs(2 * top - inSlot) > inSlot / 4) centred = false;
        if (!coverInCell(bitmap, row)) covers = false;
        if (inkCount(bitmap, kTextX, NSMinY(row), NSMinX(slot), NSMinY(row) + 25, background, 24) < 10) titles = false;
        if (inkCount(bitmap, NSMaxX(slot) + 12, NSMinY(row), NSWidth(row), NSMaxY(row), background, 24) < 10) {
            lengths = false;
        }
    }
    CHECK(inked, "each track row's icon inks its 16-point slot");
    CHECK(onlyThere, "and none of it falls anywhere else in the row");
    CHECK(centred, "centred in the slot, across and down");
    CHECK(covers, "the covers stay in their cells");
    CHECK(titles, "the titles still draw from x 56");
    CHECK(lengths, "and the lengths right of the slot's gap");
    int inHeaders = 0;
    for (NSInteger g = 0; g < 4; g++) {
        const NSRect header = [host.view rectForRow:[host.view rowForGroupHeader:g]];
        inHeaders += greenCount(bitmap, 0, NSMinY(header), NSWidth(header), NSMaxY(header));
    }
    CHECK_EQ(inHeaders, 0, "no header row has an icon");
    CHECK_EQ(host.source.valuesAsked.count, (NSUInteger)0, "still no column values asked");
}

// A colour as it lands over an opaque one: the secondary text colour is translucent.
RGBA over(RGBA top, RGBA under) {
    const double a = top.a / 255.0;
    return {(int)std::lround(top.r * a + under.r * (1 - a)), (int)std::lround(top.g * a + under.g * (1 - a)),
            (int)std::lround(top.b * a + under.b * (1 - a)), 255};
}

// A decoration with no colour of its own: List's rule, the secondary text colour, and the selected text colour on a
// selected row, in light and dark.
void testDecoratorIconColour() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("decorator icon colour, ") + ([appearance isEqualToString:kLight] ? "light" : "dark");
        HostedView host = rowsView(rowsSettings(1), rawGrouped(), 0, [IconDecorationSource class]);
        ((IconDecorationSource *)host.source).iconId = kIconFilled;
        decorate(host);
        [host.view applySelection:[NSIndexSet indexSetWithIndex:2]];
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
        const RGBA background = resolved([NSColor controlBackgroundColor], appearance);
        const RGBA selection = refinedSelection(appearance);
        const RGBA secondary = over(resolved(fb2k_ui::secondaryTextColor(), appearance), background);
        const RGBA selectedText = over(resolved(fb2k_ui::selectedTextColor(), appearance), selection);
        const NSRect plain = iconSlot(host, 3);
        const NSRect selected = iconSlot(host, 2);
        CHECK(inkCount(bitmap, NSMinX(plain), NSMinY(plain), NSMaxX(plain), NSMaxY(plain), background, 24) > 20,
              "an unselected row's icon inks its slot");
        CHECK(sameRGB(bitmap.at(NSMidX(plain), NSMidY(plain)), secondary, 40), "in the secondary text colour");
        CHECK(inkCount(bitmap, NSMinX(selected), NSMinY(selected), NSMaxX(selected), NSMaxY(selected), selection, 24) > 20,
              "a selected row's icon inks its slot over the selection");
        CHECK(sameRGB(bitmap.at(NSMidX(selected), NSMidY(selected)), selectedText, 40), "in the selected text colour");
    }
}

// With decorations off, as with no provider, a source full of icons changes nothing: no icon, and today's bytes, at the top
// and scrolled, light and dark.
void testNoIconWithDecorationsOff() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        for (CGFloat top : {(CGFloat)0, (CGFloat)200}) {
            g_context = std::string("no icon with decorations off, ") +
                        ([appearance isEqualToString:kLight] ? "light" : "dark") + ", y " + std::to_string((long)top);
            const NSRect slice = NSMakeRect(0, top, kVisible.width, kVisible.height);
            HostedView plain = rowsView(rowsSettings(1), rawGrouped());
            plain.source.artImage = solidCover();
            scrollTo(plain, top);
            const Bitmap before = drawSlice(plain.view, slice, appearance);

            HostedView host = rowsView(rowsSettings(1), rawGrouped(), 0, [IconDecorationSource class]);
            ((IconDecorationSource *)host.source).iconId = kIconFilled;
            ((IconDecorationSource *)host.source).iconRGBA = kGreenRGBA;
            host.source.artImage = solidCover();
            scrollTo(host, top);
            CHECK(!host.view.decorationsEnabled && host.view.decorationGutterWidth == 0, "off, as with no provider");
            const Bitmap off = drawSlice(host.view, slice, appearance);
            CHECK_EQ(greenCount(off, 0, top, kVisible.width, top + kVisible.height), 0, "no icon");
            CHECK(off.bytes == before.bytes, "and the bytes of a view with no decorations at all");
        }
    }
}

// The slot is taken whenever a provider exists, so a title stops where it starts whether or not its row has an icon, and
// nothing moves when an icon arrives; no icon, or an id with no glyph, leaves it blank. With decorations off the same title
// runs on into it.
void testIconSlotCutsTheTitle() {
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    {
        g_context = "long titles, decorations off";
        HostedView host = rowsView(rowsSettings(1), rawGrouped(), 0, [IconDecorationSource class]);
        ((IconDecorationSource *)host.source).longTitles = YES;
        const Bitmap bitmap = drawSlice(host.view, kSlice, kLight);
        const NSRect slot = iconSlot(host, 1);
        CHECK(inkCount(bitmap, NSMinX(slot), NSMinY(slot), NSMaxX(slot), NSMinY(slot) + 25, background, 24) > 10,
              "the title runs on through where the slot would be");
    }
    for (uint32_t icon : {0u, 99u}) {
        g_context = "long titles, icon " + std::to_string(icon);
        HostedView host = rowsView(rowsSettings(1), rawGrouped(), 0, [IconDecorationSource class]);
        IconDecorationSource *source = (IconDecorationSource *)host.source;
        source.longTitles = YES;
        source.iconId = icon;
        source.iconRGBA = kGreenRGBA;
        decorate(host);
        const Bitmap bitmap = drawSlice(host.view, kSlice, kLight);
        const NSRect slot = iconSlot(host, 1);
        CHECK_EQ(inkCount(bitmap, NSMinX(slot), NSMinY(slot), NSMaxX(slot), NSMaxY(slot), background, 4), 0,
                 "the slot stays blank: the title stops where it starts, and no icon");
        CHECK(inkCount(bitmap, NSMinX(slot) - 20, NSMinY(slot), NSMinX(slot), NSMinY(slot) + 25, background, 24) > 10,
              "the title reaches up to it");
    }
}

// A row with no room for the slot right of where the text starts draws no icon, and nothing over the cover's cell.
void testNoRoomForTheSlot() {
    g_context = "no room for the slot";
    HostedView host = hostedView(NSMakeSize(100, 300));
    IconDecorationSource *source = [[IconDecorationSource alloc] init];
    source.columnCount = host.source.columnCount;
    source.iconId = kIconFilled;
    source.iconRGBA = kGreenRGBA;
    source.artImage = solidCover();
    host.source = source;
    host.view.dataSource = source;
    showRows(host, rowsSettings(1), rawGrouped());
    decorate(host);
    const Bitmap bitmap = drawSlice(host.view, NSMakeRect(0, 0, 100, 300), kLight);
    CHECK_EQ(greenCount(bitmap, 0, 0, 100, 300), 0, "no icon");
    CHECK(coverInCell(bitmap, trackRect(host, 0)), "the cover in its cell");
}

// Where a row's title, artist and length go with Duration alone, today's set: numbers taken from the draw as it was before
// Rows had columns (20d82b70), so what drew then draws the same now. A title that ends elsewhere moves every row's text.
void testDurationAloneStaysPut() {
    struct Row {
        const char *what;
        long size;
        CGFloat width;
        bool grouped;
        bool slot;
        const char *length;
        CGFloat textLeft, textRight;      // the title's and the artist's; 0, 0: not drawn
        CGFloat lengthLeft, lengthRight;  // 0, 0: not drawn
    };
    const Row rows[] = {
        {"compact", 0, 400, true, false, "4:32", 48, 353, 365, 392},
        {"compact, none", 0, 400, true, false, "", 48, 392, 0, 0},
        {"normal", 1, 400, true, false, "4:32", 56, 351, 363, 392},
        {"normal, long", 1, 400, true, false, "1:02:03", 56, 331, 343, 392},
        {"normal, none", 1, 400, true, false, "", 56, 392, 0, 0},
        {"normal, slot", 1, 400, true, true, "4:32", 56, 335, 363, 392},
        {"normal, slot, none", 1, 400, true, true, "", 56, 376, 0, 0},
        {"normal, ungrouped", 1, 400, false, false, "4:32", 8, 351, 363, 392},
        {"normal, ungrouped, none", 1, 400, false, false, "", 8, 392, 0, 0},
        {"large", 2, 400, true, false, "4:32", 64, 349, 361, 392},
        {"large, slot, long", 2, 400, true, true, "1:02:03", 64, 312, 340, 392},
        {"narrow", 1, 180, true, false, "4:32", 56, 131, 143, 172},
        {"narrow, slot", 1, 180, true, true, "4:32", 56, 115, 143, 172},
        {"narrow, slot, none", 1, 180, true, true, "", 56, 156, 0, 0},
        {"very narrow", 1, 120, true, false, "4:32", 56, 71, 83, 112},
        {"very narrow, slot", 1, 120, true, true, "4:32", 0, 0, 83, 112},
    };
    for (const Row &row : rows) {
        g_context = std::string("Duration alone: ") + row.what;
        HostedView host = hostedView(NSMakeSize(row.width, 300));
        FixedTextSource *source = [[FixedTextSource alloc] init];
        DrawnText *title = [DrawnText text:[@"" stringByPaddingToLength:200 withString:@"l" startingAtIndex:0]];
        DrawnText *artist = [DrawnText text:title];
        DrawnText *length = [DrawnText text:@(row.length)];
        source.texts = @[title, artist, length];
        host.source = source;
        host.view.dataSource = source;
        simplaylist::SimPlaylistSettings s = rowsSettings(0, row.size);
        s.dimParentheses = false;  // or the title is drawn from an attributed string of the view's
        showRows(host, s, row.grouped ? rawGrouped() : rawFlat(24));
        if (row.slot) decorate(host);
        drawSlice(host.view, NSMakeRect(0, 0, row.width, 20), kLight);
        CHECK_DOUBLE_EQ(NSMinX(title.drawn), row.textLeft, "the title's left end");
        CHECK_DOUBLE_EQ(NSMaxX(title.drawn), row.textRight, "its right end");
        CHECK_DOUBLE_EQ(NSMinX(artist.drawn), row.textLeft, "the artist's left end");
        CHECK_DOUBLE_EQ(NSMaxX(artist.drawn), row.textRight, "its right end");
        CHECK_DOUBLE_EQ(NSMinX(length.drawn), row.lengthLeft, "the length's left end");
        CHECK_DOUBLE_EQ(NSMaxX(length.drawn), row.lengthRight, "its right end");
    }
}

// --- Columns of the user's own (K3, S44) ---

ColumnDefinition *rowsColumn(NSString *identifier, NSString *pattern, CGFloat width,
                             ColumnAlignment alignment = ColumnAlignmentLeft) {
    ColumnDefinition *made = [ColumnDefinition columnWithName:identifier pattern:pattern width:width alignment:alignment];
    made.identifier = identifier;
    return made;
}

// The columns and their source in a view of that width, List's the same as Rows'. rows: show Rows, List otherwise.
struct ColumnHost {
    HostedView host;
    ColumnTextSource *source = nil;
    simplaylist::SimPlaylistSettings rows, list;

    void show(bool inRows) const {
        const simplaylist::SimPlaylistSettings &s = inRows ? rows : list;
        host.view.groupColumnWidth = 0;
        [host.view applySettings:simplaylist::styledViewSettings(s)];
        [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(rawGrouped(), simplaylist::displayPolicy(s), 0)];
    }
    void draw() const { drawSlice(host.view, NSMakeRect(0, 0, NSWidth(host.view.bounds), 300), kLight); }
    // The text last given for that place, nil for none.
    DrawnText *text(NSInteger index, NSUInteger place) const {
        NSArray<DrawnText *> *texts = source.given[@(index)];
        return place < texts.count ? texts[place] : nil;
    }
};

ColumnHost columnHost(NSArray<ColumnDefinition *> *columns, CGFloat width, long queueStyle = 0) {
    ColumnHost made;
    made.host = hostedView(NSMakeSize(width, 300));
    made.source = [[ColumnTextSource alloc] init];
    made.source.columnCount = columns.count;
    made.host.source = made.source;
    made.host.view.dataSource = made.source;
    made.host.view.columns = columns;
    made.host.view.rowsColumns = columns;
    made.rows = rowsSettings(0);
    made.list = settings();
    made.rows.dimParentheses = made.list.dimParentheses = false;
    made.rows.queueStyle = made.list.queueStyle = queueStyle;
    made.show(true);
    return made;
}

NSArray<ColumnDefinition *> *threeColumns() {
    return @[rowsColumn(@"builtin.codec", @"%codec%", 60), rowsColumn(@"custom.1", @"%mine%", 100, ColumnAlignmentCenter),
             rowsColumn(@"builtin.date", @"%date%", 40, ColumnAlignmentLeft)];
}

// 700 wide: 692 less 40, 12, 100, 12 and 60 is where the first slot starts, and 12 more left of it the text block ends.
void testColumnsLineUp() {
    g_context = "columns";
    ColumnHost in = columnHost(threeColumns(), 700);
    in.draw();
    const CGFloat left[] = {468, 540, 652}, right[] = {528, 640, 692};
    NSFont *digits = fb2k_ui::monospacedDigitFont(static_cast<fb2k_ui::SizeVariant>(1));
    const NSTextAlignment alignments[] = {NSTextAlignmentLeft, NSTextAlignmentCenter, NSTextAlignmentLeft};
    CHECK(in.source.given.count >= 6, "a slice of rows, the third and the sixth with nothing in their columns");
    for (NSNumber *index in in.source.given) {
        g_context = "columns, row " + std::to_string(index.integerValue);
        const NSRect row = trackRect(in.host, index.integerValue);
        for (NSUInteger c = 0; c < 3; c++) {
            DrawnText *text = in.text(index.integerValue, 2 + c);
            if (text.length == 0) {
                CHECK_EQ(text.draws, 0, "nothing drawn for an empty text");
                continue;
            }
            CHECK_DOUBLE_EQ(NSMinX(text.drawn), left[c], "its slot's left end");
            CHECK_DOUBLE_EQ(NSMaxX(text.drawn), right[c], "and right");
            CHECK(std::fabs(NSMidY(text.drawn) - NSMidY(row)) <= 1, "in the middle of the row's height");
            NSParagraphStyle *style = text.attributes[NSParagraphStyleAttributeName];
            CHECK_EQ(style.alignment, alignments[c], "aligned in it");
            CHECK_EQ(style.lineBreakMode, NSLineBreakByTruncatingTail, "and cut at its end");
            NSFont *font = text.attributes[NSFontAttributeName];
            CHECK([font isEqual:c == 2 ? digits : in.text(index.integerValue, 1).attributes[NSFontAttributeName]],
                  "a number in the length's digits, anything else as the artist");
        }
        CHECK_DOUBLE_EQ(NSMaxX(in.text(index.integerValue, 0).drawn), 456, "the title ends 12 left of the band in every row");
        CHECK_DOUBLE_EQ(NSMaxX(in.text(index.integerValue, 1).drawn), 456, "and the artist");
    }

    g_context = "columns, icon slot";
    decorate(in.host);
    in.host.view.rowsColumns = threeColumns();
    in.draw();
    CHECK_DOUBLE_EQ(NSMaxX(in.text(0, 0).drawn), 440, "the icon slot is the text block's last 16");
    CHECK_DOUBLE_EQ(NSMinX(in.text(0, 2).drawn), 468, "and moves no column");
}

void testWhichFont() {
    g_context = "columns, fonts";
    NSFont *digits = fb2k_ui::monospacedDigitFont(static_cast<fb2k_ui::SizeVariant>(1));
    struct Row {
        ColumnDefinition *column;
        bool digits;
    };
    const Row rows[] = {
        {rowsColumn(@"builtin.duration", @"[%length%]", 60, ColumnAlignmentLeft), true},
        {rowsColumn(@"builtin.bpm", @"%BPM%", 60, ColumnAlignmentLeft), true},
        {rowsColumn(@"builtin.samplerate", @"%samplerate%", 60, ColumnAlignmentLeft), true},
        {rowsColumn(@"custom.1", @"%mine%", 60, ColumnAlignmentRight), true},
        {rowsColumn(@"custom.1", @"%mine%", 60, ColumnAlignmentCenter), false},
        {rowsColumn(@"builtin.key", @"$if2(%INITIAL KEY%,%INITIALKEY%)", 60, ColumnAlignmentLeft), false},
        {rowsColumn(@"sdk.A", @"%rating%", 60, ColumnAlignmentLeft), false},
    };
    for (const Row &row : rows) {
        g_context = std::string("columns, font of ") + row.column.name.UTF8String;
        ColumnHost in = columnHost(@[row.column, rowsColumn(@"custom.2", @"%other%", 40)], 700);
        in.draw();
        NSFont *font = in.text(0, 2).attributes[NSFontAttributeName];
        CHECK_EQ([font isEqual:digits], row.digits, "digits");
    }
}

// Which of the two ways goes by the set: Duration beside another has a slot, and so does another alone.
void testSetsOfOneAndNone() {
    g_context = "another column alone";
    ColumnHost in = columnHost(@[rowsColumn(@"builtin.codec", @"%codec%", 60)], 400);
    in.draw();
    CHECK_DOUBLE_EQ(NSMinX(in.text(0, 2).drawn), 332, "has a slot, not its text's width");
    CHECK_DOUBLE_EQ(NSMaxX(in.text(0, 0).drawn), 320, "with the title ending left of it");
    CHECK_DOUBLE_EQ(NSMaxX(in.text(2, 0).drawn), 320, "in a row where it's empty too");

    g_context = "Duration set as a column";
    in = columnHost([ColumnDefinition defaultRowsColumns], 400);
    in.draw();
    CHECK(NSMinX(in.text(0, 2).drawn) > 332 && NSMaxX(in.text(0, 2).drawn) == 392, "is the width of its text");
    CHECK_DOUBLE_EQ(NSMaxX(in.text(2, 0).drawn), 392, "and takes nothing where it's empty");

    g_context = "no columns";
    in = columnHost(@[], 400);
    in.draw();
    CHECK_DOUBLE_EQ(NSMaxX(in.text(0, 0).drawn), 392, "the title runs to 8 from the edge");
    CHECK_EQ(in.source.given[@0].count, (NSUInteger)2, "with nothing but the title and the artist");

    g_context = "fewer texts than columns";
    in = columnHost(threeColumns(), 700);
    in.source.columnCount = 1;  // as a provider's answer after a throw, which has none at all
    in.draw();
    CHECK_DOUBLE_EQ(NSMinX(in.text(0, 2).drawn), 468, "the ones there are drawn");
    CHECK_DOUBLE_EQ(NSMaxX(in.text(0, 0).drawn), 456, "and the others are empty slots");
}

// RowsBandTests has every width; here, that what goes isn't drawn and what stays is by its own number.
void testNoRoomForAColumn() {
    g_context = "a narrow panel";
    ColumnHost in = columnHost(threeColumns(), 390);
    in.draw();
    CHECK_EQ(in.text(0, 2).draws, 0, "the first column isn't drawn");
    CHECK(in.text(0, 3).draws == 1 && in.text(0, 4).draws == 1, "the two right of it are");
    CHECK_DOUBLE_EQ(NSMinX(in.text(0, 3).drawn), 230, "the second where it fits");
    CHECK_DOUBLE_EQ(NSMaxX(in.text(0, 4).drawn), 382, "the last at the edge");
    CHECK_DOUBLE_EQ(NSMaxX(in.text(0, 0).drawn), 218, "and the title has 162");
}

void testColumnsStruckAndSelected() {
    g_context = "columns, struck";
    NSArray<ColumnDefinition *> *columns =
        @[rowsColumn(@"builtin.queue_position", @"__queue_position__", 40, ColumnAlignmentCenter), threeColumns()[0]];
    for (long queueStyle : {0L, 1L}) {
        g_context = "columns, queue style " + std::to_string(queueStyle);
        ColumnHost in = columnHost(columns, 700, queueStyle);
        in.source.queueColumn = 0;
        in.source.strikes = YES;
        decorate(in.host);
        [in.host.view applySelection:[NSIndexSet indexSetWithIndex:1]];
        in.draw();
        for (NSInteger row = 0; row < 2; row++) {
            for (NSUInteger place = 0; place < 4; place++) {
                CHECK([in.text(row, place).attributes[NSStrikethroughStyleAttributeName] isEqual:@(NSUnderlineStyleSingle)],
                      "every text is struck");
            }
        }
        const auto color = [&](NSInteger row, NSUInteger place) -> NSColor * {
            return in.text(row, place).attributes[NSForegroundColorAttributeName];
        };
        CHECK([color(0, 3) isEqual:color(0, 1)], "a column has the artist's colour");
        CHECK([color(1, 3) isEqual:color(1, 0)] && ![color(1, 3) isEqual:color(0, 3)], "and the selected text's when selected");
        CHECK_EQ([color(0, 2) isEqual:fb2k_ui::accentColor()], queueStyle == 1, "Queue # has the accent as in List");
        CHECK([color(1, 2) isEqual:color(1, 0)], "and not in a selected row");
        in.source.strikes = NO;
        in.draw();
        CHECK(in.text(0, 2).attributes[NSStrikethroughStyleAttributeName] == nil, "no line without the decoration");
    }
}

// Each style keeps its texts over a switch, so a queue change while one shows must reach the other's.
void testQueueChangeInTheOtherStyle() {
    ColumnDefinition *queue = rowsColumn(@"builtin.queue_position", @"__queue_position__", 40, ColumnAlignmentCenter);
    ColumnDefinition *codec = rowsColumn(@"builtin.codec", @"%codec%", 60);
    for (const bool rowsHasIt : {true, false}) {
        g_context = rowsHasIt ? "queue change while List shows" : "queue change while Rows shows";
        ColumnHost in = columnHost(@[queue], 700);
        in.source.queueColumn = 0;
        in.source.queue = 1;
        if (rowsHasIt) {
            in.host.view.columns = @[codec];
        } else {
            in.host.view.rowsColumns = @[codec];
        }
        in.show(rowsHasIt);
        in.draw();
        const NSUInteger place = rowsHasIt ? 2 : 0;
        CHECK([in.text(0, place) isEqualToString:@"q1"] && in.text(0, place).draws == 1, "drawn with the position");

        in.show(!rowsHasIt);
        in.draw();
        [in.host.view resetCounts];
        in.source.queue = 2;
        [in.host.view queuePositionsChanged];
        CHECK_EQ(in.host.view.redrawRequests, 0, "the style that shows has no Queue #: nothing to redraw");

        in.show(rowsHasIt);
        in.draw();
        CHECK([in.text(0, place) isEqualToString:@"q2"] && in.text(0, place).draws == 1, "back, with the new one");
        [in.host.view resetCounts];
        in.source.queue = 3;
        [in.host.view queuePositionsChanged];
        CHECK(in.host.view.redrawRequests > 0, "and in view it redraws");
        in.draw();
        CHECK([in.text(0, place) isEqualToString:@"q3"], "with the next");
    }

    g_context = "queue change with no Queue #";
    ColumnHost in = columnHost(@[codec], 700);
    in.host.view.rowsColumns = nil;  // not loaded: it has none
    in.draw();
    const NSUInteger asked = in.source.rowsAsked.count;
    [in.host.view resetCounts];
    [in.host.view queuePositionsChanged];
    CHECK_EQ(in.host.view.redrawRequests, 0, "nothing redrawn");
    in.draw();
    CHECK_EQ(in.source.rowsAsked.count, asked, "and the texts kept");
}

// The setter drops Rows' texts, and redraws only what draws them.
void testRowsColumnsSetter() {
    g_context = "rowsColumns";
    ColumnHost in = columnHost(threeColumns(), 700);
    in.draw();
    NSUInteger asked = in.source.rowsAsked.count;
    [in.host.view resetCounts];
    in.host.view.rowsColumns = @[threeColumns()[0]];
    CHECK(in.host.view.redrawRequests > 0, "set in Rows: redrawn");
    in.draw();
    CHECK(in.source.rowsAsked.count > asked, "with its texts asked again");

    in.show(false);
    in.draw();
    CHECK(!in.host.view.drawsRowsColumns, "List draws the other set");
    asked = in.source.valuesAsked.count;
    [in.host.view resetCounts];
    in.host.view.rowsColumns = threeColumns();
    CHECK_EQ(in.host.view.redrawRequests, 0, "set in List: nothing to redraw");
    in.draw();
    CHECK_EQ(in.source.valuesAsked.count, asked, "and List's values kept");
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testCoverInEachTrackRow();
        testNoCoverForEstimatedOrFlat();
        testArtAskedAtGroupStarts();
        testTextBands();
        testRowsTextFitsTheRect();
        testRuleBetweenAlbums();
        testHeaderGeometry();
        testSelectionFromZero();
        testEcho();
        testArtPlanWithNoGroupColumn();
        testCellColumn();
        testRoundTripThroughRows();
        testDecoratorIcon();
        testDecoratorIconColour();
        testNoIconWithDecorationsOff();
        testIconSlotCutsTheTitle();
        testNoRoomForTheSlot();
        testDurationAloneStaysPut();
        testColumnsLineUp();
        testWhichFont();
        testSetsOfOneAndNone();
        testNoRoomForAColumn();
        testColumnsStruckAndSelected();
        testQueueChangeInTheOtherStyle();
        testRowsColumnsSetter();
    }
    TEST_MAIN_END();
}
