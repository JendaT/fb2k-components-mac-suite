//
//  SimPlaylistViewFrameTests.mm
//  foo_simplaylist_mac
//
//  The view's frame, in a borderless NSScrollView with no window (Tests/ViewFixtures.h): a reload sizes the document to
//  its content, floored at the visible size; a layout applied in one call sizes it once, so a layout that would shrink on
//  the way and ends taller keeps the clip where it was; the document never ends a sizing below the visible size. The
//  view is the only writer of its frame (B1a, M14): a clip change in height alone sizes the document, as the width
//  setters do, a size change alone asks for a redraw, and a new clip width goes to the delegate once, before the
//  document is sized, never for a height alone. No controller is here: in the app the delegate's answer to a new width
//  is the columns' fit. The viewport by playlist index (B1b), what the controller's viewport session places and reads
//  the clip through: the scrolls clamp at both ends, a track centres, a negative offset shows the header above it, an
//  anchor read, scrolled away from and applied comes back the same, and with no track near the top, no clip height or
//  no scroll view there's none. A shell panel's columns (F4c): a forced ColumnFitter's display list, fitted to the
//  clip, makes the document exactly the clip's width, with the columns ending under a device pixel short of its edge.
//  Rows (p6-design Y4): a view given Rows' styled settings and the styled derive's layout, as the controller hands them
//  over, is as tall as its tracks at 48 points and its light headers at 28, or its tracks alone with none, whatever the
//  raw layout's subgroups and List's padding would be; no width input changes that height. Since Y6 it is as wide as
//  the clip, whatever the columns and the gutter.
//  The band's menu: the layout's items first, then its own.
//  Shown again (p8-design L8, the welcome sheet's re-check on a shown tab): SimPlaylistViewRevealedNotification, with the
//  view, once each time a hidden ancestor is shown in a window or a tab view puts the view back into one; never with no
//  window, under a page still hidden, or for a hide or a removal. The one test here with a window: borderless, deferred,
//  never ordered in.
//  Run by Scripts/build.sh.
//
// TEST_DEPS: Tests/ColumnFitter.mm
// TEST_LIBS: panel
//

#import "HostedView.h"
#import "TestHarness.h"
#import "ColumnFitter.h"
#import "../src/Core/SimPlaylistNotifications.h"
#import "../src/UI/SimPlaylistPanelMenu.h"
#include "simplaylist/DisplayStyle.h"
#include "../src/Core/CoreNames.h"

#include <string>

using namespace fixtures;

namespace {

// The defaults: 22-point rows and 28-point headers, an 80-point group column, and columns of 150 and 60, so the content
// is 290 wide.
const NSSize kVisible = NSMakeSize(400, 300);
const CGFloat kRow = 22;
const CGFloat kHeader = 28;

#define CHECK_SIZE(actual, expectedWidth, expectedHeight, what)                                         \
    do {                                                                                              \
        g_checks++;                                                                                   \
        const NSSize chk_a = (actual);                                                                \
        if (chk_a.width != (expectedWidth) || chk_a.height != (expectedHeight)) {                     \
            FAIL_AT(__FILE__, __LINE__, "%s: got %gx%g, expected %gx%g", what, (double)chk_a.width,   \
                    (double)chk_a.height, (double)(expectedWidth), (double)(expectedHeight));         \
        }                                                                                             \
    } while (0)

// What -anchorIndex:offset: reads now. When it finds none, index and offset keep these sentinels.
struct Anchor {
    BOOL found = NO;
    NSInteger index = -7;
    double offset = 0.25;
};

Anchor anchorOf(SimPlaylistPanelList *view) {
    Anchor anchor;
    anchor.found = [view anchorIndex:&anchor.index offset:&anchor.offset];
    return anchor;
}

#define CHECK_ANCHOR(view, expectedIndex, expectedOffset, what)     \
    do {                                                            \
        const Anchor chk_anchor = anchorOf(view);                   \
        CHECK(chk_anchor.found, what);                              \
        CHECK_EQ(chk_anchor.index, (expectedIndex), what);          \
        CHECK_DOUBLE_EQ(chk_anchor.offset, (expectedOffset), what); \
    } while (0)

// Where track i's row starts in groupedLayout(n, 10): group g's header at g x 248, its track k 28 + 22k below that.
// Track 50, group 5's first, is at 1,268, under its header at 1,240.
CGFloat groupedTrackY(NSInteger index) {
    return (CGFloat)(index / 10) * (kHeader + 10 * kRow) + kHeader + (CGFloat)(index % 10) * kRow;
}

NSArray<ColumnDefinition *> *wideColumns() {
    return @[[ColumnDefinition columnWithName:@"A" pattern:@"%artist%" width:200 alignment:ColumnAlignmentLeft],
             [ColumnDefinition columnWithName:@"B" pattern:@"%album%" width:200 alignment:ColumnAlignmentLeft],
             [ColumnDefinition columnWithName:@"C" pattern:@"%title%" width:200 alignment:ColumnAlignmentLeft]];
}

// -reloadData sizes the document to its content, and no smaller than what the clip shows, in each direction.
void testReloadFloorsAtVisibleSize() {
    g_context = "reload floors at the visible size";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:fixtures::flatLayout(3)];
    CHECK_SIZE(host.view.frame.size, kVisible.width, kVisible.height,
               "3 tracks, 290 wide: the document is the visible size");

    g_context = "reload sizes to content past the visible size";
    [host.view applyDisplayLayout:fixtures::flatLayout(100)];
    CHECK_SIZE(host.view.frame.size, kVisible.width, 100 * kRow, "100 tracks: taller than the clip, as wide as it");
    host.view.columns = wideColumns();
    [host.view reloadData];
    CHECK_SIZE(host.view.frame.size, 80 + 600, 100 * kRow, "columns past the clip's width: as wide as the content");

    g_context = "reload with nothing to change";
    [host.view resetCounts];
    [host.view reloadData];
    CHECK_EQ(host.view.frameSizes.count, 0, "the same size is not set again");
}

// A layout applied in one call sets everything, then sizes once. Ten groups of 10 are 2,480 points; 120 tracks with no
// groups are 2,640. Taking the groups away first would make it 2,200 for a moment, under the clip's bottom at 2,400,
// and the clip would move up. One size, the final one, keeps the clip where it was.
void testApplyThatShrinksThenGrowsKeepsClipOrigin() {
    g_context = "apply that shrinks then grows, in one call";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:groupedLayout(100, 10)];
    CHECK_SIZE(host.view.frame.size, kVisible.width, 100 * kRow + 10 * kHeader, "ten groups of 10");
    scrollTo(host, 2100);
    CHECK(clipOriginY(host) == 2100, "scrolled near the end");

    [host.view resetCounts];
    [host.view applyDisplayLayout:fixtures::flatLayout(120)];
    CHECK_EQ(host.view.frameSizes.count, 1, "one frame change");
    CHECK_SIZE(host.view.frame.size, kVisible.width, 120 * kRow, "to the final size");
    CHECK(clipOriginY(host) == 2100, "the clip is where it was");

    g_context = "apply that shrinks, then one that grows";
    [host.view resetCounts];
    [host.view applyDisplayLayout:groupedLayout(100, 10)];
    CHECK(clipOriginY(host) == 2100, "a shorter layout that still reaches the clip's bottom keeps the clip");
    [host.view applyDisplayLayout:fixtures::flatLayout(120)];
    CHECK(clipOriginY(host) == 2100, "and so does the taller one after it");

    // Control: a document that ends above the clip's bottom does move the clip (AppKit keeps it inside the document),
    // so the origin kept above is the single size's doing.
    g_context = "apply that shrinks past the clip";
    [host.view applyDisplayLayout:fixtures::flatLayout(50)];
    CHECK(clipOriginY(host) <= 50 * kRow - kVisible.height, "a layout ending above the clip's bottom moves the clip up");
}

// Whatever a layout's content comes to, a sizing never leaves the document smaller than what the clip shows.
void testDocumentNeverBelowVisibleSize() {
    g_context = "never below the visible size";
    HostedView host = hostedView(kVisible);
    struct Step {
        const char *what;
        simplaylist::DisplayLayout layout;
        CGFloat height;
    };
    const Step steps[] = {
        {"ten groups of 10", groupedLayout(100, 10), 100 * kRow + 10 * kHeader},
        {"3 tracks", fixtures::flatLayout(3), kVisible.height},
        {"no tracks", fixtures::flatLayout(0), kVisible.height},
        {"two groups of 8", groupedLayout(16, 8), 16 * kRow + 2 * kHeader},
        {"one group of 1", groupedLayout(1, 8), kVisible.height},
    };
    for (const Step &step : steps) {
        [host.view applyDisplayLayout:step.layout];
        const NSSize size = host.view.frame.size;
        CHECK(size.width >= kVisible.width && size.height >= kVisible.height, step.what);
        CHECK_SIZE(size, kVisible.width, step.height, step.what);
    }

    g_context = "the floor follows the clip";
    [host.scrollView setFrameSize:NSMakeSize(kVisible.width, 200)];
    CHECK_SIZE(host.scrollView.contentView.frame.size, kVisible.width, 200, "the clip is 200 high");
    CHECK_SIZE(host.view.frame.size, kVisible.width, 200, "one group of 1: the clip's change sizes the document at once");
    [host.view applyDisplayLayout:fixtures::flatLayout(3)];
    CHECK_SIZE(host.view.frame.size, kVisible.width, 200, "3 tracks: the document is the new visible size");
}

// The view watches its clip (B1a, M14): a clip that changes in height alone, as a legacy horizontal scroller showing or
// hiding makes it, sizes the document at once. Before, nothing did: a short list's document stayed as tall as the clip
// had been, and the strip below it took no clicks or drops until the next reload or panel resize. A list taller than
// the clip either way keeps its height.
void testClipHeightChangeSizesDocument() {
    g_context = "a clip change in height only, short list";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:fixtures::flatLayout(3)];
    CHECK_SIZE(host.view.frame.size, kVisible.width, kVisible.height, "a short list fills the clip");
    [host.view resetCounts];
    [host.scrollView setFrameSize:NSMakeSize(kVisible.width, 450)];
    CHECK_SIZE(host.scrollView.contentView.frame.size, kVisible.width, 450, "the clip is 450 high");
    CHECK_EQ(host.view.frameSizes.count, 1, "one frame change");
    CHECK_SIZE(host.view.frame.size, kVisible.width, 450, "the document grows with the clip");
    [host.scrollView setFrameSize:NSMakeSize(kVisible.width, 280)];
    CHECK_SIZE(host.view.frame.size, kVisible.width, 280, "and shrinks with it");

    g_context = "a clip change in height only, long list";
    [host.view applyDisplayLayout:fixtures::flatLayout(100)];
    scrollTo(host, 1000);
    [host.view resetCounts];
    [host.scrollView setFrameSize:NSMakeSize(kVisible.width, 350)];
    CHECK_EQ(host.view.frameSizes.count, 0, "no frame change");
    CHECK_SIZE(host.view.frame.size, kVisible.width, 100 * kRow, "the document keeps its content's height");
    CHECK(clipOriginY(host) == 1000, "the clip stays where it was");
}

// A new size alone asks for a redraw: the layer redraws only when asked, and would otherwise stretch what it drew over
// the new bounds. No groups here, so nothing else in a clip change asks for one. A clip change that leaves the
// document's size asks for none.
void testSizeChangeAloneAsksForRedraw() {
    g_context = "a size change alone asks for a redraw";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:fixtures::flatLayout(3)];
    [host.view resetCounts];
    [host.scrollView setFrameSize:NSMakeSize(kVisible.width, 450)];
    CHECK_SIZE(host.view.frame.size, kVisible.width, 450, "the clip's change sized the document");
    CHECK(host.view.redrawRequests >= 1, "a redraw was asked for");
    CHECK(NSContainsRect(host.view.lastRedrawRect, NSMakeRect(0, kVisible.height, kVisible.width, 450 - kVisible.height)),
          "the redraw covers the strip the clip gained");

    g_context = "the same size asks for none";
    [host.view resetCounts];
    [host.view reloadData];
    CHECK_EQ(host.view.frameSizes.count, 0, "no frame change");
    [host.view applyDisplayLayout:fixtures::flatLayout(100)];
    [host.view resetCounts];
    [host.scrollView setFrameSize:NSMakeSize(kVisible.width, 350)];
    CHECK_EQ(host.view.frameSizes.count, 0, "a long list's clip change leaves the size");
    CHECK_EQ(host.view.redrawRequests, 0, "and asks for no redraw");
}

// Columns, the group column width and the decoration gutter size the document as they're set (B1a, M14). They change
// its width only, so the clip's vertical offset stays. Before, the next reload did.
void testWidthSettersSizeDocument() {
    g_context = "the width setters";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:fixtures::flatLayout(100)];
    scrollTo(host, 1000);
    [host.view resetCounts];
    host.view.columns = wideColumns();
    CHECK_SIZE(host.view.frame.size, 80 + 600, 100 * kRow, "columns 600 wide take the document past the clip");
    CHECK(clipOriginY(host) == 1000, "the clip stays after the columns");
    host.view.groupColumnWidth = 150;
    CHECK_SIZE(host.view.frame.size, 150 + 600, 100 * kRow, "a wider group column widens it");
    CHECK(clipOriginY(host) == 1000, "the clip stays after the group column");
    host.view.decorationGutterWidth = 20;
    CHECK_SIZE(host.view.frame.size, 150 + 600 + 20, 100 * kRow, "a decoration gutter widens it");
    CHECK(clipOriginY(host) == 1000, "the clip stays after the gutter");
    CHECK_EQ(host.view.frameSizes.count, 3, "one frame change for each");
    CHECK(host.view.redrawRequests >= 3, "each asked for a redraw");

    g_context = "the width setters, back under the clip";
    host.view.columns = viewColumns();
    CHECK_SIZE(host.view.frame.size, kVisible.width, 100 * kRow, "150 + 210 + 20 is under 400: the visible width");
    [host.view resetCounts];
    host.view.groupColumnWidth = 150;
    CHECK_EQ(host.view.frameSizes.count, 0, "the same width again changes nothing");
}

// The scrolls clamp to the document (B1b): never above its top, never past where its end meets the clip's bottom. A
// list shorter than the clip, its document floored at the clip's height, doesn't scroll at all.
void testScrollClampsAtTheEnds() {
    g_context = "scroll clamps at the bottom";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:fixtures::flatLayout(100)];
    const CGFloat maxY = 100 * kRow - kVisible.height;  // 1,900
    [host.view scrollViewportToY:5000];
    CHECK_DOUBLE_EQ(clipOriginY(host), maxY, "a y past the end: the end at the clip's bottom");
    [host.view scrollViewportToY:-50];
    CHECK_DOUBLE_EQ(clipOriginY(host), 0, "a y above the top: the top");
    [host.view scrollToPlaylistIndex:95 pixelOffset:0];
    CHECK_DOUBLE_EQ(clipOriginY(host), maxY, "a track near the end can't come to the top");
    CHECK_ANCHOR(host.view, 86, maxY - 86 * kRow, "the anchor reads where it stopped: track 86, 8 points in");
    [host.view scrollToPlaylistIndex:3 pixelOffset:-500];
    CHECK_DOUBLE_EQ(clipOriginY(host), 0, "an offset above the top: the top");
    [host.view scrollToPlaylistIndex:99 pixelOffset:500];
    CHECK_DOUBLE_EQ(clipOriginY(host), maxY, "an offset past the end: the end");
    [host.view scrollPlaylistIndexToCenter:99];
    CHECK_DOUBLE_EQ(clipOriginY(host), maxY, "the last track centred: the end at the clip's bottom");

    g_context = "scroll in a list shorter than the clip";
    [host.view applyDisplayLayout:fixtures::flatLayout(3)];
    CHECK_DOUBLE_EQ(clipOriginY(host), 0, "the shorter document took the clip to the top");
    [host.view scrollViewportToY:100];
    CHECK_DOUBLE_EQ(clipOriginY(host), 0, "the document is the clip's height: nowhere to go");
    [host.view scrollToPlaylistIndex:2 pixelOffset:0];
    CHECK_DOUBLE_EQ(clipOriginY(host), 0, "nor for a track");
}

// A centred track's row has its middle at the clip's middle, for the clip's height as it is now, clamped as every
// scroll is. A track with no row moves nothing.
void testScrollCentresTrack() {
    g_context = "centring";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:groupedLayout(100, 10)];
    CHECK_DOUBLE_EQ(host.view.viewportHeight, kVisible.height, "the viewport is the clip's height");
    [host.view scrollPlaylistIndexToCenter:50];
    CHECK_DOUBLE_EQ(clipOriginY(host), groupedTrackY(50) + kRow / 2 - kVisible.height / 2,
                    "track 50's row's middle at the clip's middle");
    double offset = 0;
    CHECK([host.view offsetOfPlaylistIndex:50 offset:&offset], "track 50 has a row");
    CHECK_DOUBLE_EQ(offset, kRow / 2 - kVisible.height / 2, "139 points below the top");
    [host.view scrollPlaylistIndexToCenter:0];
    CHECK_DOUBLE_EQ(clipOriginY(host), 0, "the first track centred: clamped at the top");

    g_context = "centring in a shorter clip";
    [host.scrollView setFrameSize:NSMakeSize(kVisible.width, 200)];
    CHECK_DOUBLE_EQ(host.view.viewportHeight, 200, "the viewport follows the clip");
    [host.view scrollPlaylistIndexToCenter:50];
    CHECK_DOUBLE_EQ(clipOriginY(host), groupedTrackY(50) + kRow / 2 - 100, "centred in 200 points");

    g_context = "a track with no row";
    const CGFloat before = clipOriginY(host);
    [host.view scrollPlaylistIndexToCenter:100];
    [host.view scrollPlaylistIndexToCenter:-1];
    [host.view scrollToPlaylistIndex:100 pixelOffset:0];
    [host.view scrollToPlaylistIndex:-1 pixelOffset:0];
    CHECK_DOUBLE_EQ(clipOriginY(host), before, "past the end or below 0: nothing moves");
    offset = 0.25;
    CHECK(![host.view offsetOfPlaylistIndex:100 offset:&offset], "no offset past the end");
    CHECK_DOUBLE_EQ(offset, 0.25, "and it's left as it was");
}

// A negative offset puts the track's row that far below the clip's top: a header's height shows the track's group
// header above it, and the anchor reads it back as that track and that offset. A positive one is into the row.
void testNegativeOffsetShowsHeader() {
    g_context = "a negative offset shows the header";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:groupedLayout(100, 10)];
    [host.view scrollToPlaylistIndex:50 pixelOffset:-kHeader];
    CHECK_DOUBLE_EQ(clipOriginY(host), groupedTrackY(50) - kHeader, "the clip's top a header above track 50");
    const NSInteger topRow = [host.view rowAtPoint:NSMakePoint(0, clipOriginY(host))];
    CHECK([host.view isRowGroupHeader:topRow], "the row at the top is a group header");
    CHECK_EQ([host.view groupIndexForRow:topRow], 5, "track 50's group's");
    CHECK_ANCHOR(host.view, 50, -kHeader, "the anchor reads track 50, a header's height below the top");

    g_context = "a positive offset";
    [host.view scrollToPlaylistIndex:50 pixelOffset:10];
    CHECK_DOUBLE_EQ(clipOriginY(host), groupedTrackY(50) + 10, "10 points into track 50's row");
    CHECK_ANCHOR(host.view, 50, 10, "the anchor reads it back");
}

// The session's round trip: the anchor read at a place, the clip scrolled elsewhere, the anchor applied, and the clip
// is at the same place, read back as the same track and offset. offsetOfPlaylistIndex: gives that track the anchor's
// offset.
void testAnchorRoundTrip() {
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:groupedLayout(100, 10)];
    struct Place {
        const char *what;
        CGFloat y;
        NSInteger index;
        double offset;
    };
    const Place places[] = {
        {"inside group 5's header", 1250, 50, 1250 - groupedTrackY(50)},
        {"part way into a track's row", 1300.5, 51, 1300.5 - groupedTrackY(51)},
        {"at the top, on group 0's header", 0, 0, -kHeader},
        {"at the end", 100 * kRow + 10 * kHeader - kVisible.height, 87,
         100 * kRow + 10 * kHeader - kVisible.height - groupedTrackY(87)},
    };
    for (const Place &place : places) {
        g_context = std::string("anchor round trip, ") + place.what;
        scrollTo(host, place.y);
        CHECK_DOUBLE_EQ(clipOriginY(host), place.y, "the clip is at the place");
        const Anchor read = anchorOf(host.view);
        CHECK(read.found, "an anchor is read");
        CHECK_EQ(read.index, place.index, "its track");
        CHECK_DOUBLE_EQ(read.offset, place.offset, "its offset");
        double offset = 0;
        CHECK([host.view offsetOfPlaylistIndex:read.index offset:&offset], "the track has an offset");
        CHECK_DOUBLE_EQ(offset, read.offset, "the anchor's");

        [host.view scrollViewportToY:place.y < 1000 ? 1500 : 200];
        CHECK(anchorOf(host.view).index != read.index, "scrolled elsewhere");

        [host.view scrollToPlaylistIndex:read.index pixelOffset:read.offset];
        CHECK_DOUBLE_EQ(clipOriginY(host), place.y, "applied: the clip is back at the place");
        CHECK_ANCHOR(host.view, read.index, read.offset, "and reads the same anchor");
    }
}

// No anchor: no tracks, no track within 50 rows of the viewport's top, a clip with no height, or no scroll view at all.
// Each leaves what it was given.
void testNoAnchor() {
    g_context = "no anchor: no tracks";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:fixtures::flatLayout(0)];
    Anchor none = anchorOf(host.view);
    CHECK(!none.found, "an empty list has none");
    CHECK(none.index == -7 && none.offset == 0.25, "and leaves what it was given");

    // Group 0: one track and 60 padding rows. Group 1: the other 19. Track 1's row is row 63, at
    // 28 + 22 + 60 x 22 + 28.
    g_context = "no anchor: no track within 50 rows";
    simplaylist::DisplayLayout padded;
    padded.itemCount = 20;
    padded.groupStarts = {0, 1};
    padded.groupHeaders = {"Album 0", "Album 1"};
    padded.groupPaddingRows = {60, 0};
    padded.subgroupCountPerGroup = {0, 0};
    padded.detectedGroups = {0, 2};
    [host.view applyDisplayLayout:padded];
    const CGFloat track1Y = kHeader + kRow + 60 * kRow + kHeader;
    CHECK_DOUBLE_EQ([host.view yOffsetForRow:63], track1Y, "track 1's row");
    CHECK_EQ([host.view playlistIndexForRow:63], 1, "is track 1");
    scrollTo(host, kHeader + kRow + 11 * kRow);  // Row 13, a padding row: rows 13 to 62 hold no track
    none = anchorOf(host.view);
    CHECK(!none.found, "track 1 is the 51st row from the top: none");
    CHECK(none.index == -7 && none.offset == 0.25, "and it leaves what it was given");
    double offset = 0;
    CHECK([host.view offsetOfPlaylistIndex:1 offset:&offset], "offsetOfPlaylistIndex: goes by no such limit");
    CHECK_DOUBLE_EQ(offset, kHeader + kRow + 11 * kRow - track1Y, "track 1, far below the top");
    scrollTo(host, kHeader + kRow + 12 * kRow);  // Row 14: track 1's row is the 50th
    CHECK_ANCHOR(host.view, 1, kHeader + kRow + 12 * kRow - track1Y, "the 50th row from the top: track 1");

    g_context = "no anchor: no clip height";
    [host.view applyDisplayLayout:fixtures::flatLayout(100)];
    [host.scrollView setFrameSize:NSMakeSize(kVisible.width, 0)];
    CHECK_DOUBLE_EQ(host.view.viewportHeight, 0, "the clip has no height");
    CHECK(!anchorOf(host.view).found, "none");
}

// A shell panel's columns (F4c). The columns controller, an SDK file, gives the view a forced fitter's display list,
// fitted to the clip less the group column and the gutter at the window's scale, after each change of the clip's width
// and each drag tick. Done here by hand, as it does it. The widths are an 11-column shape whose fill copy, were it the
// room less the others with no floor, would sum to a hair over the clip (2.3e-13 pt at 1,280), so the document would be
// wider than the clip and bring up a horizontal scroller. Classic's display list, the stored array, leaves a band.
void testForcedFillDocumentIsClipWidth() {
    const ColumnAlignment L = ColumnAlignmentLeft, R = ColumnAlignmentRight, C = ColumnAlignmentCenter;
    const CGFloat widths[] = {24, 32, 171, 385.94, 83.77, 55, 50.22, 40.73, 71.67, 40.04, 39.94};
    const ColumnAlignment alignments[] = {C, R, L, L, L, R, L, R, L, L, R};
    const NSInteger kFill = 3;  // The widest left-aligned column
    const CGFloat kScale = 2;
    const NSSize kClip = NSMakeSize(1280, 300);

    for (CGFloat gutter : {(CGFloat)0, (CGFloat)16}) {
        const std::string label = std::string(", gutter ") + std::to_string((int)gutter);
        NSMutableArray<ColumnDefinition *> *stored = [NSMutableArray array];
        for (size_t i = 0; i < sizeof(widths) / sizeof(widths[0]); i++) {
            [stored addObject:[ColumnDefinition columnWithName:[NSString stringWithFormat:@"C%zu", i]
                                                       pattern:@"%title%"
                                                         width:widths[i]
                                                     alignment:alignments[i]]];
        }
        HostedView host = hostedView(kClip);
        host.view.groupColumnWidth = 163;
        host.view.decorationGutterWidth = gutter;
        [host.view applyDisplayLayout:groupedLayout(100, 10)];
        // What the columns controller fits to, and where the columns end: as -columnRoomInClipWidth: and the view's
        // content width add them up.
        auto room = [&host]() {
            return host.scrollView.contentView.bounds.size.width - host.view.groupColumnWidth -
                   host.view.decorationGutterWidth;
        };
        auto columnsEnd = [&host]() {
            CGFloat sum = 0;
            for (ColumnDefinition *column in host.view.columns) sum += column.width;
            return sum + host.view.groupColumnWidth + host.view.decorationGutterWidth;
        };

        g_context = "forced fill, classic's band" + label;
        ColumnFitter *classic = [[ColumnFitter alloc] initWithForceFill:NO];
        [classic setColumns:stored];
        [classic fitToWidth:room() scale:kScale];
        host.view.columns = classic.displayColumns;
        [host.view reloadData];
        CHECK(host.view.frame.size.width == kClip.width, "classic: the document is the clip's width, floored at it");
        CHECK(kClip.width - columnsEnd() > 100, "with a band of over 100 pt right of the columns");

        g_context = "forced fill, on a 1280 pt clip" + label;
        ColumnFitter *fitter = [[ColumnFitter alloc] initWithForceFill:YES];
        [fitter setColumns:stored];
        CHECK_EQ(fitter.fillIndex, kFill, "the widest left-aligned column fills");
        [fitter fitToWidth:room() scale:kScale];
        host.view.columns = fitter.displayColumns;
        [host.view reloadData];
        CHECK(host.view.frame.size.width == kClip.width, "the document width equals the clip width");
        CHECK(columnsEnd() <= kClip.width, "the columns end within the clip");
        CHECK(kClip.width - columnsEnd() < 1 / kScale, "short of its edge by under a device pixel: no band");
        CHECK(host.view.columns[kFill] != stored[kFill], "the view draws the copy");
        CHECK_DOUBLE_EQ(stored[kFill].width, widths[kFill], "and the stored fill width is unchanged");

        g_context = "forced fill, a drag tick" + label;
        // A column left of the fill column, 40 pt wider, as -headerBar:didResizeColumn: writes it.
        stored[0].width = 64;
        [fitter refillToWidth:room() scale:kScale];
        [host.view reloadData];
        CHECK(host.view.frame.size.width == kClip.width, "the document stays the clip's width");
        CHECK(kClip.width - columnsEnd() < 1 / kScale && columnsEnd() <= kClip.width, "and the columns fill it");
        CHECK_DOUBLE_EQ(stored[kFill].width, widths[kFill], "the stored fill width is unchanged");

        g_context = "forced fill, a wider clip" + label;
        [host.scrollView setFrameSize:NSMakeSize(1440.5, kClip.height)];
        [fitter fitToWidth:room() scale:kScale];
        [host.view reloadData];
        CHECK(host.view.frame.size.width == 1440.5, "the document is the new clip's width");
        CHECK(1440.5 - columnsEnd() < 1 / kScale && columnsEnd() <= 1440.5, "and the columns fill it");

        g_context = "forced fill, a clip narrower than the stored columns" + label;
        [host.scrollView setFrameSize:NSMakeSize(900, kClip.height)];
        [fitter fitToWidth:room() scale:kScale];
        [host.view reloadData];
        CHECK_DOUBLE_EQ(host.view.columns[kFill].width, widths[kFill], "the copy is back at the stored width");
        CHECK_DOUBLE_EQ(host.view.frame.size.width, columnsEnd(), "and the document is as wide as the stored columns");
    }
}

// Rows at display size 1 (D171): 48-point tracks, 28-point light headers. A raw layout with subgroups and groups
// small enough that List would pad them for its art, so Rows' height can only come out right with neither.
const CGFloat kRowsTrack = 48;
const CGFloat kRowsHeader = 28;

simplaylist::SimPlaylistSettings rowsSettings(long groupHeaders) {
    simplaylist::SimPlaylistSettings s = settings();
    s.displayStyle = simplaylist::kDisplayStyleRows;
    s.rowsGroupHeaders = groupHeaders;
    s.displaySize = 1;
    s.albumArtSize = 300;  // past a 3-track group's rows in List, which would pad it
    return s;
}

// 30 tracks in 10 groups of 3, each but the first with two subgroups.
simplaylist::GroupLayout rawWithSubgroups() {
    std::vector<int64_t> starts;
    std::vector<std::string> headers;
    std::vector<int64_t> subStarts;
    std::vector<std::string> subHeaders;
    for (NSInteger g = 0; g < 10; g++) {
        starts.push_back(g * 3);
        headers.push_back("Album " + std::to_string(g));
        if (g == 0) continue;
        subStarts.push_back(g * 3);
        subHeaders.push_back("Disc 1");
        subStarts.push_back(g * 3 + 2);
        subHeaders.push_back("Disc 2");
    }
    return simplaylist::makeGroupLayout(30, 30, starts, headers, subStarts, subHeaders);
}

// What the controller hands the view in Rows: styledViewSettings of its settings, then the layout the push derives with
// displayPolicy of the same settings.
HostedView rowsView(NSSize visible, const simplaylist::SimPlaylistSettings &s, const simplaylist::GroupLayout &raw,
                    size_t estimatedK = 0) {
    HostedView host = hostedView(visible, simplaylist::styledViewSettings(s));
    [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(s), estimatedK)];
    return host;
}

void testRowsDocumentHeight() {
    g_context = "Rows: light headers";
    {
        HostedView host = rowsView(NSMakeSize(400, 300), rowsSettings(1), rawWithSubgroups());
        CHECK_DOUBLE_EQ(host.view.at.rows().rowHeight, kRowsTrack, "the view's rows are Rows' tracks");
        CHECK_DOUBLE_EQ(host.view.at.rows().headerHeight, kRowsHeader, "and its headers Rows' light ones");
        CHECK_EQ([host.view rowCount], 30 + 10, "a row per track and per group: no subgroup or padding rows");
        CHECK_SIZE(host.view.frame.size, 400, 30 * kRowsTrack + 10 * kRowsHeader, "tracks x 48 + groups x 28");
    }

    g_context = "Rows: no headers";
    {
        HostedView host = rowsView(NSMakeSize(400, 300), rowsSettings(0), rawWithSubgroups());
        CHECK_EQ([host.view rowCount], 30, "a row per track");
        CHECK_SIZE(host.view.frame.size, 400, 30 * kRowsTrack, "tracks x 48");
    }

    g_context = "Rows: a window with estimated groups";
    {
        simplaylist::GroupLayout window;
        window.itemCount = 100;
        window.detectedBegin = 40;
        window.detectedEnd = 60;
        window.groupStarts = {40, 45, 52};
        window.groupHeaders = {"X", "Y", "Z"};
        window.subgroupStarts = {45, 48};
        window.subgroupHeaders = {"Disc 1", "Disc 2"};
        // Every 8 around the real ones: 0, 8, ..., 32, then 40, 45, 52, then 60, ..., 92. 13 groups.
        HostedView light = rowsView(NSMakeSize(400, 300), rowsSettings(1), window, 8);
        CHECK_SIZE(light.view.frame.size, 400, 100 * kRowsTrack + 13 * kRowsHeader, "light: tracks x 48 + 13 groups x 28");
        HostedView none = rowsView(NSMakeSize(400, 300), rowsSettings(0), window, 8);
        CHECK_SIZE(none.view.frame.size, 400, 100 * kRowsTrack, "none: tracks x 48");
    }

    g_context = "Rows: compact and large";
    {
        simplaylist::SimPlaylistSettings compact = rowsSettings(1);
        compact.displaySize = 0;
        HostedView small = rowsView(NSMakeSize(400, 300), compact, rawWithSubgroups());
        CHECK_SIZE(small.view.frame.size, 400, 30 * 40 + 10 * 25, "compact: 40 and 25");
        simplaylist::SimPlaylistSettings large = rowsSettings(1);
        large.displaySize = 2;
        HostedView big = rowsView(NSMakeSize(400, 300), large, rawWithSubgroups());
        CHECK_SIZE(big.view.frame.size, 400, 30 * 56 + 10 * 32, "large: 56 and 32");
    }

    // The frame rule in Rows as in List: no width input changes the height, so none moves the clip's vertical offset.
    // Since Y6, which draws Rows' own rows, Rows' content is as wide as the clip (-calculatedContentSize, p6-design
    // section 2.2): Rows draws none of the user's columns, so their widths and the gutter's don't widen the document,
    // and the length on the right of each row stays in view. Y4's version of this case had Rows on List's renderer,
    // as wide as the columns.
    g_context = "Rows: width changes";
    {
        HostedView host = rowsView(NSMakeSize(400, 300), rowsSettings(1), rawWithSubgroups());
        const CGFloat height = 30 * kRowsTrack + 10 * kRowsHeader;
        scrollTo(host, 900);
        host.view.groupColumnWidth = 0;
        CHECK_SIZE(host.view.frame.size, 400, height, "the group column hidden, as the columns controller shows it");
        host.view.columns = wideColumns();
        CHECK_SIZE(host.view.frame.size, 400, height, "columns past the clip change nothing: the clip's width");
        host.view.decorationGutterWidth = 16;
        CHECK_SIZE(host.view.frame.size, 400, height, "nor does a gutter");
        [host.scrollView setFrameSize:NSMakeSize(700, 300)];
        CHECK_SIZE(host.view.frame.size, 700, height, "a wider clip widens it only");
        [host.scrollView setFrameSize:NSMakeSize(250, 300)];
        CHECK_SIZE(host.view.frame.size, 250, height, "a narrower one narrows it only");
        CHECK(clipOriginY(host) == 900, "the clip stayed where it was throughout");
    }
}

// S46: the band's right-click menu: the host's items, then Preferences; the host's own menu left as it is.
void testRoleBandMenu() {
    g_context = "band: menu";
    int opened = 0;
    const auto made = [&](NSMenu *layout) {
        jl::simplaylist::PanelMenu menu;
        menu.items = {{.id = 7, .title = "Preferences"}};
        menu.layoutItems = true;
        menu.chosen = [&](int id) { opened += id == 7; };
        return [[SimPlaylistPanelMenu alloc] initWithMenu:std::move(menu) layoutMenu:layout];
    };
    CHECK(made(nil).menu.numberOfItems == 1, "a host with none: Preferences alone");
    NSMenu *layout = [[NSMenu alloc] initWithTitle:@"Host"];
    layout.autoenablesItems = NO;
    [layout addItemWithTitle:@"Host's" action:nil keyEquivalent:@""].enabled = NO;
    SimPlaylistPanelMenu *both = made(layout);
    NSMenu *menu = both.menu;
    CHECK(menu.numberOfItems == 3 && [menu.itemArray[0].title isEqualToString:@"Host's"] && menu.itemArray[1].isSeparatorItem,
          "the host's items first");
    CHECK(!menu.autoenablesItems && !menu.itemArray[0].enabled && menu.itemArray[2].enabled, "one it disabled stays so");
    CHECK(layout.numberOfItems == 1, "the host's menu unchanged");
    panel_fixture::g_onMenu = [](NSMenu *open) { [open performActionForItemAtIndex:2]; };
    [both showAtScreenPoint:NSZeroPoint];
    panel_fixture::g_onMenu = nullptr;
    CHECK_EQ(opened, 1, "choosing it opens Preferences");
}

// What the posts of SimPlaylistViewRevealedNotification were, for one view, and for any other object.
struct RevealCount {
    int mine = 0;
    int others = 0;
};

// The view says when it can be seen where it couldn't (SimPlaylistNotifications.h; the welcome sheet's re-check on a
// shown tab, p8-design L8): a hidden ancestor shown again in a window (a shell page, which only toggles hidden), or the
// view put back into a window with nothing above it hidden (a tab view's tab). Never with no window, never while
// anything above it is still hidden, never for a hide or a removal. A borderless window, never ordered in.
void testRevealedWhenShownInAWindow() {
    HostedView host = hostedView(kVisible);
    __block RevealCount count;
    SimPlaylistPanelList *mine = host.view;
    id token = [[NSNotificationCenter defaultCenter] addObserverForName:SimPlaylistViewRevealedNotification
                                                                 object:nil
                                                                  queue:nil
                                                             usingBlock:^(NSNotification *note) {
                                                                 if (note.object == mine) {
                                                                     count.mine++;
                                                                 } else {
                                                                     count.others++;
                                                                 }
                                                             }];
    NSView *page = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kVisible.width, kVisible.height)];
    [page addSubview:host.panel.view];

    g_context = "reveal: no window";
    page.hidden = YES;
    page.hidden = NO;
    host.view.hidden = YES;
    host.view.hidden = NO;
    CHECK_EQ(count.mine, 0, "a page hidden and shown with no window: no post");

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 500, 400)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:YES];
    window.releasedWhenClosed = NO;

    g_context = "reveal: a shell page";
    page.hidden = YES;
    [window.contentView addSubview:page];
    CHECK(host.view.window == window, "the view is in the window");
    CHECK_EQ(count.mine, 0, "put into the window under a hidden page: no post");
    page.hidden = NO;
    CHECK_EQ(count.mine, 1, "the page shown: one post, the view as its object");
    page.hidden = YES;
    CHECK_EQ(count.mine, 1, "the page hidden: none");
    page.hidden = NO;
    CHECK_EQ(count.mine, 2, "shown again: one more");
    window.contentView.hidden = YES;
    page.hidden = YES;
    window.contentView.hidden = NO;
    CHECK_EQ(count.mine, 2, "the window's content shown with the page still hidden: none");
    page.hidden = NO;
    CHECK_EQ(count.mine, 3, "then the page shown: one");
    host.view.hidden = YES;
    host.view.hidden = NO;
    CHECK_EQ(count.mine, 4, "the view itself hidden and shown: one");

    g_context = "reveal: a tab view";
    [page removeFromSuperview];
    CHECK_EQ(count.mine, 4, "taken out of the window: none");
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
    NSTabViewItem *other = [[NSTabViewItem alloc] initWithIdentifier:@"other"];
    other.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
    NSTabViewItem *panel = [[NSTabViewItem alloc] initWithIdentifier:@"panel"];
    panel.view = page;
    [tabs addTabViewItem:other];
    [tabs addTabViewItem:panel];
    [window.contentView addSubview:tabs];
    CHECK_EQ(count.mine, 4, "the tab view in the window, another tab selected: none");
    [tabs selectTabViewItem:panel];
    CHECK_EQ(count.mine, 5, "its tab selected: one");
    [tabs selectTabViewItem:other];
    CHECK_EQ(count.mine, 5, "another tab selected: none");
    [tabs selectTabViewItem:panel];
    CHECK_EQ(count.mine, 6, "its tab again: one");
    CHECK_EQ(count.others, 0, "nothing else posts it");

    [[NSNotificationCenter defaultCenter] removeObserver:token];
    [tabs removeFromSuperview];
    [window close];
}

}  // namespace

int main() {
    @autoreleasepool {
        startHostedViews();
        testRoleBandMenu();
        testReloadFloorsAtVisibleSize();
        testApplyThatShrinksThenGrowsKeepsClipOrigin();
        testDocumentNeverBelowVisibleSize();
        testClipHeightChangeSizesDocument();
        testSizeChangeAloneAsksForRedraw();
        testWidthSettersSizeDocument();
        testScrollClampsAtTheEnds();
        testScrollCentresTrack();
        testNegativeOffsetShowsHeader();
        testAnchorRoundTrip();
        testNoAnchor();
        testForcedFillDocumentIsClipWidth();
        testRowsDocumentHeight();
        testRevealedWhenShownInAWindow();
    }
    TEST_MAIN_END();
}
