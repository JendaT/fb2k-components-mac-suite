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
//  the clip, whatever the columns and the gutter. The detection window's points per track (p6-design D178, Y9) are the
//  row height in List and in Rows, at any width; Grid's are Tests/SimPlaylistViewGridTests.mm's.
//  The panel's stack (W7, UI/SimPlaylistRoleBand.h), what the controller's -layoutHeaderAndScrollView lays out through, in
//  a root with the real header bar and a scroll view: with no band, the frames that method set before the band, exactly,
//  in each header size with the header shown and hidden (Active panels' frames are identical); with a band, the band at
//  the top at the header's height, the header under it and the scroll view below, kept so by the autoresizing masks
//  through a host's resize. The band's button: hidden with no title, at the right end with one, its click calling its
//  action.
//  Shown again (p8-design L8, the welcome sheet's re-check on a shown tab): SimPlaylistViewRevealedNotification, with the
//  view, once each time a hidden ancestor is shown in a window or a tab view puts the view back into one; never with no
//  window, under a page still hidden, or for a hide or a removal. The one test here with a window: borderless, deferred,
//  never ordered in.
//  Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm src/UI/SimPlaylistTagField.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/SimPlaylistRoleBand.mm src/UI/SimPlaylistHeaderBar.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm Tests/ColumnFitter.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacText.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "ColumnFitter.h"
#import "../src/Core/SimPlaylistNotifications.h"
#import "../src/UI/SimPlaylistHeaderBar.h"
#import "../src/UI/SimPlaylistRoleBand.h"
#include "simplaylist/DisplayStyle.h"
#include "../src/Core/CoreNames.h"

#include <string>

using namespace fixtures;

// A host view above the band with a menu of its own, as JL Shell's.
@interface MenuHostView : NSView
@property (nonatomic, strong) NSMenu *hostMenu;
@end
@implementation MenuHostView
- (NSMenu *)menuForEvent:(NSEvent *)event {
    return self.hostMenu;
}
@end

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

Anchor anchorOf(SimPlaylistView *view) {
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
    // Some other size first, so the floor has somewhere to come from.
    [host.view setFrameSize:NSMakeSize(10, 10)];
    [host.view resetCounts];
    [host.view reloadData];
    CHECK_SIZE(host.view.frame.size, kVisible.width, kVisible.height,
               "3 tracks, 290 wide: the document is the visible size");
    CHECK_EQ(host.view.frameSizes.count, 1, "one frame change");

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
    CHECK_EQ(host.delegate.visibleWidthChanges, 0, "no width change went to the delegate");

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
// document's size asks for none, and neither does -updateDocumentSize with nothing to change, as the columns
// controller's no-fit branch calls it.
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
    [host.view updateDocumentSize];
    CHECK_EQ(host.view.frameSizes.count, 0, "no frame change");
    CHECK_EQ(host.view.redrawRequests, 0, "no redraw");
    [host.view applyDisplayLayout:fixtures::flatLayout(100)];
    [host.view resetCounts];
    [host.scrollView setFrameSize:NSMakeSize(kVisible.width, 350)];
    CHECK_EQ(host.view.frameSizes.count, 0, "a long list's clip change leaves the size");
    CHECK_EQ(host.view.redrawRequests, 0, "and asks for no redraw");

    g_context = "-updateDocumentSize after a frame from elsewhere";
    [host.view setFrameSize:NSMakeSize(kVisible.width, 10)];
    [host.view resetCounts];
    [host.view updateDocumentSize];
    CHECK_SIZE(host.view.frame.size, kVisible.width, 100 * kRow, "it takes the content's size back");
    CHECK(host.view.redrawRequests >= 1, "and asks for a redraw");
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

// The clip's width goes to the delegate once per change, never for a height alone, and before the document is sized to
// it, so the columns can be fitted to the new width first.
void testVisibleWidthDidChangeOncePerWidthChange() {
    g_context = "a new visible width";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:fixtures::flatLayout(3)];
    CHECK_EQ(host.delegate.visibleWidthChanges, 0, "nothing at the start");

    [host.scrollView setFrameSize:NSMakeSize(500, kVisible.height)];
    CHECK_EQ(host.delegate.visibleWidthChanges, 1, "a wider clip: once");
    CHECK(host.delegate.lastVisibleWidth == 500, "with the clip's new width");
    CHECK_SIZE(host.delegate.documentSizeAtVisibleWidthChange, kVisible.width, kVisible.height,
               "the document wasn't sized yet when it came");
    CHECK_SIZE(host.view.frame.size, 500, kVisible.height, "and is after it");

    [host.scrollView setFrameSize:NSMakeSize(500, 450)];
    CHECK_EQ(host.delegate.visibleWidthChanges, 1, "a height alone: not again");
    [host.scrollView setFrameSize:NSMakeSize(500, 450)];
    CHECK_EQ(host.delegate.visibleWidthChanges, 1, "the same frame: not again");

    [host.scrollView setFrameSize:NSMakeSize(450, 350)];
    CHECK_EQ(host.delegate.visibleWidthChanges, 2, "width and height together: once");
    CHECK(host.delegate.lastVisibleWidth == 450, "with the new width");
    [host.scrollView setFrameSize:NSMakeSize(300, 350)];
    CHECK_EQ(host.delegate.visibleWidthChanges, 3, "a narrower clip: once");
    CHECK(host.delegate.lastVisibleWidth == 300, "with the new width");
    CHECK_SIZE(host.view.frame.size, 300, 350, "the document: the clip's size, as 3 tracks 290 wide are under it");
}

// The watch is on the clip the view is the document of: taken off when it leaves, put on the next one's.
void testWatchFollowsTheClip() {
    g_context = "the watch leaves with the view";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:fixtures::flatLayout(3)];
    [host.view removeFromSuperview];
    [host.view resetCounts];
    [host.scrollView setFrameSize:NSMakeSize(500, 450)];
    CHECK_EQ(host.delegate.visibleWidthChanges, 0, "the old clip's new width doesn't reach the delegate");
    CHECK_EQ(host.view.frameSizes.count, 0, "and doesn't size the view");

    g_context = "the watch comes with the next clip";
    NSScrollView *next = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 350, 250)];
    next.borderType = NSNoBorder;
    next.hasVerticalScroller = NO;
    next.hasHorizontalScroller = NO;
    next.documentView = host.view;
    [next setFrameSize:NSMakeSize(360, 250)];
    CHECK_EQ(host.delegate.visibleWidthChanges, 1, "the new clip's new width reaches it, once");
    CHECK(host.delegate.lastVisibleWidth == 360, "with that width");
    [next setFrameSize:NSMakeSize(360, 420)];
    CHECK_SIZE(host.view.frame.size, 360, 420, "and its height sizes the view");
    CHECK_EQ(host.delegate.visibleWidthChanges, 1, "with no width change");
    // The old scroll view once more, now that the view has a new one.
    [host.scrollView setFrameSize:NSMakeSize(600, 600)];
    CHECK_EQ(host.delegate.visibleWidthChanges, 1, "the old clip still doesn't reach it");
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
// Each leaves what it was given. With no scroll view the scrolls do nothing.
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

    g_context = "no anchor: no scroll view";
    [host.scrollView setFrameSize:kVisible];
    scrollTo(host, 500);
    CHECK(anchorOf(host.view).found, "in the scroll view there is one");
    [host.view removeFromSuperview];
    [host.view resetCounts];
    const NSRect frame = host.view.frame;
    CHECK_DOUBLE_EQ(host.view.viewportHeight, 0, "out of it, no viewport");
    CHECK(!anchorOf(host.view).found, "and no anchor");
    offset = 0.25;
    CHECK(![host.view offsetOfPlaylistIndex:3 offset:&offset], "no offset");
    CHECK_DOUBLE_EQ(offset, 0.25, "and it's left as it was");
    [host.view scrollViewportToY:500];
    [host.view scrollToPlaylistIndex:10 pixelOffset:0];
    [host.view scrollPlaylistIndexToCenter:10];
    CHECK(NSEqualRects(host.view.frame, frame), "the scrolls leave the view's frame");
    CHECK_EQ(host.view.frameSizes.count, 0, "and size nothing");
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
        host.source.columnCount = stored.count;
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
        CHECK_DOUBLE_EQ(host.view.rowHeight, kRowsTrack, "the view's rows are Rows' tracks");
        CHECK_DOUBLE_EQ(host.view.headerHeight, kRowsHeader, "and its headers Rows' light ones");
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

// What the controller's detection window counts a track as (SimPlaylistPanelSide::rowHeight, D178): in List and Rows
// the view's row height, List's 22 points and Rows' 48 (40 compact), whatever the width.
void testWindowPointsPerTrackIsRowHeight() {
    g_context = "window points per track: List";
    {
        HostedView host = hostedView(kVisible);
        [host.view applyDisplayLayout:groupedLayout(100, 10)];
        CHECK_DOUBLE_EQ(host.view.windowPointsPerTrack, host.view.rowHeight, "the row height");
        CHECK_DOUBLE_EQ(host.view.windowPointsPerTrack, kRow, "22 points");
        [host.scrollView setFrameSize:NSMakeSize(1600, 300)];
        CHECK_DOUBLE_EQ(host.view.windowPointsPerTrack, kRow, "and at another width");
    }

    for (long headers : {1L, 0L}) {
        g_context = headers ? "window points per track: Rows, light headers" : "window points per track: Rows, none";
        HostedView host = rowsView(NSMakeSize(400, 300), rowsSettings(headers), rawWithSubgroups());
        CHECK_DOUBLE_EQ(host.view.windowPointsPerTrack, host.view.rowHeight, "the row height");
        CHECK_DOUBLE_EQ(host.view.windowPointsPerTrack, kRowsTrack, "Rows' 48 points");
        [host.scrollView setFrameSize:NSMakeSize(1600, 300)];
        CHECK_DOUBLE_EQ(host.view.windowPointsPerTrack, kRowsTrack, "and at another width");
    }

    g_context = "window points per track: Rows, compact";
    simplaylist::SimPlaylistSettings compact = rowsSettings(1);
    compact.displaySize = 0;
    HostedView small = rowsView(NSMakeSize(400, 300), compact, rawWithSubgroups());
    CHECK_DOUBLE_EQ(small.view.windowPointsPerTrack, 40, "Rows' compact 40 points");
}

#define CHECK_RECT(actual, x, y, w, h, what)                                                                         \
    do {                                                                                                               \
        g_checks++;                                                                                                    \
        const NSRect chk_r = (actual);                                                                                 \
        if (!NSEqualRects(chk_r, NSMakeRect((x), (y), (w), (h)))) {                                                   \
            FAIL_AT(__FILE__, __LINE__, "%s: got %g,%g %gx%g, expected %g,%g %gx%g", what, (double)NSMinX(chk_r),     \
                    (double)NSMinY(chk_r), (double)NSWidth(chk_r), (double)NSHeight(chk_r), (double)(x), (double)(y), \
                    (double)(w), (double)(h));                                                                         \
        }                                                                                                              \
    } while (0)

// A panel's root and its subviews as -loadView makes them: the header bar (its masks), a band when asked for, then the
// scroll view (its masks, set after the first layout as loadView does).
struct PanelStack {
    NSView *root;
    SimPlaylistHeaderBar *header;
    NSScrollView *scrollView;
    SimPlaylistRoleBand *band;
};

PanelStack panelStack(NSSize size, BOOL withBand) {
    PanelStack stack;
    stack.root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
    stack.header = [[SimPlaylistHeaderBar alloc] initWithFrame:NSZeroRect];
    stack.header.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [stack.root addSubview:stack.header];
    stack.band = withBand ? [[SimPlaylistRoleBand alloc] initWithFrame:NSZeroRect] : nil;
    if (stack.band) [stack.root addSubview:stack.band];
    stack.scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    return stack;
}

void layOut(PanelStack &stack, BOOL headerShown, CGFloat headerHeight) {
    SimPlaylistLayoutPanelStack(stack.root, stack.band, stack.header, stack.scrollView, headerShown, headerHeight);
    if (!stack.scrollView.superview) {
        stack.scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [stack.root addSubview:stack.scrollView];
    }
}

// Active panels (W7: no band on them): the frames -layoutHeaderAndScrollView set before the band, written out here as it
// had them, header at the root's top at its height and the scroll view below it, or the whole height with the header
// hidden, which keeps its frame. In each header size and two root sizes, the stack lays out exactly those.
void testPanelStackWithoutBandIsAsBefore() {
    for (fb2k_ui::SizeVariant size : {fb2k_ui::SizeVariant::Compact, fb2k_ui::SizeVariant::Normal, fb2k_ui::SizeVariant::Large}) {
        const CGFloat headerHeight = fb2k_ui::headerHeight(size);
        for (NSSize root : {NSMakeSize(400, 300), NSMakeSize(1028, 1272.5)}) {
            for (BOOL shown : {YES, NO}) {
                g_context = std::string("no band: header ") + std::to_string((int)headerHeight) + (shown ? ", shown" : ", hidden");
                PanelStack stack = panelStack(root, NO);
                layOut(stack, shown, headerHeight);
                CHECK_RECT(stack.header.frame, 0, root.height - headerHeight, root.width, headerHeight,
                           "the header at the root's top, as before");
                CHECK(stack.header.hidden == !shown, "hidden as asked");
                CHECK_RECT(stack.scrollView.frame, 0, 0, root.width, shown ? root.height - headerHeight : root.height,
                           "the scroll view below it, or the whole height, as before");
                CHECK_EQ(stack.root.subviews.count, 2, "no band among the subviews");
            }
        }
    }
}

// A bound panel's (D224): the band on top at the header's height, the header right under it, the scroll view below; the
// header hidden (Rows, Grid) keeps its frame under the band, and the scroll view reaches up to the band, which shows in
// every style. A host's resize keeps the stack by the masks alone, as the controller lays out again only on a header
// change.
void testPanelStackWithBand() {
    const NSSize root = NSMakeSize(400, 300);
    for (fb2k_ui::SizeVariant size : {fb2k_ui::SizeVariant::Compact, fb2k_ui::SizeVariant::Normal, fb2k_ui::SizeVariant::Large}) {
        const CGFloat h = fb2k_ui::headerHeight(size);
        for (BOOL shown : {YES, NO}) {
            g_context = std::string("band: header ") + std::to_string((int)h) + (shown ? ", shown" : ", hidden");
            PanelStack stack = panelStack(root, YES);
            layOut(stack, shown, h);
            CHECK_RECT(stack.band.frame, 0, root.height - h, root.width, h, "the band at the top, the header's height");
            CHECK(!stack.band.hidden, "shown, in every style");
            CHECK_RECT(stack.header.frame, 0, root.height - 2 * h, root.width, h, "the header right under the band");
            CHECK(stack.header.hidden == !shown, "hidden as asked");
            CHECK_RECT(stack.scrollView.frame, 0, 0, root.width, shown ? root.height - 2 * h : root.height - h,
                       "the scroll view below the header, or up to the band");
            // The list's top from the root's top, as the probe's scroll_top reads it: band plus header.
            CHECK_DOUBLE_EQ(root.height - NSMaxY(stack.scrollView.frame), (shown ? 2 : 1) * h, "scroll_top");

            [stack.root setFrameSize:NSMakeSize(640, 520)];
            CHECK_RECT(stack.band.frame, 0, 520 - h, 640, h, "after a resize: the band still on top");
            CHECK_RECT(stack.header.frame, 0, 520 - 2 * h, 640, h, "the header still under it");
            CHECK_RECT(stack.scrollView.frame, 0, 0, 640, shown ? 520 - 2 * h : 520 - h, "the scroll view took the height");
        }
    }

    g_context = "band: laid out again";
    PanelStack stack = panelStack(root, YES);
    layOut(stack, YES, 28);
    layOut(stack, YES, 34);
    CHECK_RECT(stack.band.frame, 0, 300 - 34, 400, 34, "a new header size: the band takes it too");
    CHECK_RECT(stack.scrollView.frame, 0, 0, 400, 300 - 68, "and the scroll view gives it up");
    layOut(stack, NO, 34);
    CHECK_RECT(stack.scrollView.frame, 0, 0, 400, 300 - 34, "the header gone (a style switch): the scroll view to the band");
}

// The find bar's room at the top (H4), more than there is too: the scroll view then ends up below the root.
void testPanelStackUnderAnInset() {
    const struct {
        CGFloat inset, band, header, scrollY, scrollHeight;
    } rows[] = {{30, 242, 214, 0, 214}, {300, -28, -56, -56, 56}, {900, -28, -56, -56, 56}};
    for (const auto &row : rows) {
        g_context = "top inset " + std::to_string((int)row.inset);
        PanelStack stack = panelStack(NSMakeSize(400, 300), YES);
        [stack.root addSubview:stack.scrollView];
        SimPlaylistLayoutPanelStack(stack.root, stack.band, stack.header, stack.scrollView, YES, 28, row.inset);
        CHECK_RECT(stack.band.frame, 0, row.band, 400, 28, "the band under it");
        CHECK_RECT(stack.header.frame, 0, row.header, 400, 28, "the header under the band");
        CHECK_RECT(stack.scrollView.frame, 0, row.scrollY, 400, row.scrollHeight, "the scroll view below");
    }
}

// The band's text and its optional button (a guid panel's states have none; a role panel's have, W14).
void testRoleBandButton() {
    g_context = "band: text and button";
    SimPlaylistRoleBand *band = [[SimPlaylistRoleBand alloc] initWithFrame:NSMakeRect(0, 0, 400, 28)];
    CHECK([band.text isEqualToString:@""], "no text to start with");
    band.text = nil;
    CHECK([band.text isEqualToString:@""], "nil reads as empty");
    band.text = @"A name";
    CHECK([band.text isEqualToString:@"A name"], "the text as set");
    CHECK(band.button.hidden, "no button to start with");

    __block int clicks = 0;
    [band setButtonTitle:@"Do It" action:^{
        clicks++;
    }];
    CHECK(!band.button.hidden, "a title shows it");
    CHECK([band.button.title isEqualToString:@"Do It"], "with that title");
    const NSRect frame = band.button.frame;
    CHECK_DOUBLE_EQ(NSMaxX(frame), 400 - 8, "at the right end, 8 points in");
    CHECK(NSMinY(frame) >= 0 && NSMaxY(frame) <= 28, "inside the band's height");
    CHECK_DOUBLE_EQ(NSMinY(frame), floor((28 - NSHeight(frame)) / 2), "centred");
    [band.button performClick:nil];
    CHECK_EQ(clicks, 1, "a click calls the action once");

    [band setFrameSize:NSMakeSize(600, 28)];
    CHECK_DOUBLE_EQ(NSMaxX(band.button.frame), 600 - 8, "a wider band: still at the right end");

    [band setButtonTitle:nil action:^{
        clicks += 10;
    }];
    CHECK(band.button.hidden, "nil hides it");
    [band.button performClick:nil];
    CHECK_EQ(clicks, 1, "and its action is gone");
    [band setButtonTitle:@"" action:nil];
    CHECK(band.button.hidden, "an empty title too");
}

// S46: the band's right-click menu: the host's items, then Preferences; the host's own menu left as it is.
void testRoleBandMenu() {
    g_context = "band: menu";
    MenuHostView *host = [[MenuHostView alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
    NSView *middle = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
    SimPlaylistRoleBand *band = [[SimPlaylistRoleBand alloc] initWithFrame:NSMakeRect(0, 0, 400, 28)];
    [host addSubview:middle];
    [middle addSubview:band];
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:NSMakePoint(10, 10) modifierFlags:0
                                       timestamp:0 windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1];
    CHECK([band menuForEvent:event] == nil, "no action: no menu of its own");
    __block int opened = 0;
    band.onPreferences = ^{
        opened++;
    };
    CHECK([band menuForEvent:event].numberOfItems == 1, "a host with none: Preferences alone");
    host.hostMenu = [[NSMenu alloc] initWithTitle:@"Host"];
    host.hostMenu.autoenablesItems = NO;
    [host.hostMenu addItemWithTitle:@"Host's" action:nil keyEquivalent:@""].enabled = NO;
    NSMenu *menu = [band menuForEvent:event];
    CHECK(menu.numberOfItems == 3 && [menu.itemArray[0].title isEqualToString:@"Host's"] && menu.itemArray[1].isSeparatorItem,
          "the host's items first");
    CHECK(!menu.autoenablesItems && !menu.itemArray[0].enabled && menu.itemArray[2].enabled, "one it disabled stays so");
    CHECK(host.hostMenu.numberOfItems == 1, "the host's menu unchanged");
    [menu performActionForItemAtIndex:2];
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
    CountingPlaylistView *mine = host.view;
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
    [page addSubview:host.scrollView];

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
        startAppKitWithNoWindow();
        testPanelStackWithoutBandIsAsBefore();
        testPanelStackWithBand();
        testPanelStackUnderAnInset();
        testRoleBandButton();
        testRoleBandMenu();
        testReloadFloorsAtVisibleSize();
        testApplyThatShrinksThenGrowsKeepsClipOrigin();
        testDocumentNeverBelowVisibleSize();
        testClipHeightChangeSizesDocument();
        testSizeChangeAloneAsksForRedraw();
        testWidthSettersSizeDocument();
        testVisibleWidthDidChangeOncePerWidthChange();
        testWatchFollowsTheClip();
        testScrollClampsAtTheEnds();
        testScrollCentresTrack();
        testNegativeOffsetShowsHeader();
        testAnchorRoundTrip();
        testNoAnchor();
        testForcedFillDocumentIsClipWidth();
        testRowsDocumentHeight();
        testWindowPointsPerTrackIsRowHeight();
        testRevealedWhenShownInAWindow();
    }
    TEST_MAIN_END();
}
