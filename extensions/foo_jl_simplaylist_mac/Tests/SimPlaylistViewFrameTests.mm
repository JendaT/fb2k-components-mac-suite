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
//  is the columns' fit. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_FRAMEWORKS: AppKit QuartzCore

#import "ViewFixtures.h"
#import "TestHarness.h"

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

NSArray<ColumnDefinition *> *wideColumns() {
    return @[[ColumnDefinition columnWithName:@"A" pattern:@"%artist%" width:200 alignment:ColumnAlignmentLeft],
             [ColumnDefinition columnWithName:@"B" pattern:@"%album%" width:200 alignment:ColumnAlignmentLeft],
             [ColumnDefinition columnWithName:@"C" pattern:@"%title%" width:200 alignment:ColumnAlignmentLeft]];
}

// -reloadData sizes the document to its content, and no smaller than what the clip shows, in each direction.
void testReloadFloorsAtVisibleSize() {
    g_context = "reload floors at the visible size";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:flatLayout(3)];
    // Some other size first, so the floor has somewhere to come from.
    [host.view setFrameSize:NSMakeSize(10, 10)];
    [host.view resetCounts];
    [host.view reloadData];
    CHECK_SIZE(host.view.frame.size, kVisible.width, kVisible.height,
               "3 tracks, 290 wide: the document is the visible size");
    CHECK_EQ(host.view.frameSizes.count, 1, "one frame change");

    g_context = "reload sizes to content past the visible size";
    [host.view applyDisplayLayout:flatLayout(100)];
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
    [host.view applyDisplayLayout:flatLayout(120)];
    CHECK_EQ(host.view.frameSizes.count, 1, "one frame change");
    CHECK_SIZE(host.view.frame.size, kVisible.width, 120 * kRow, "to the final size");
    CHECK(clipOriginY(host) == 2100, "the clip is where it was");

    g_context = "apply that shrinks, then one that grows";
    [host.view resetCounts];
    [host.view applyDisplayLayout:groupedLayout(100, 10)];
    CHECK(clipOriginY(host) == 2100, "a shorter layout that still reaches the clip's bottom keeps the clip");
    [host.view applyDisplayLayout:flatLayout(120)];
    CHECK(clipOriginY(host) == 2100, "and so does the taller one after it");

    // Control: a document that ends above the clip's bottom does move the clip (AppKit keeps it inside the document),
    // so the origin kept above is the single size's doing.
    g_context = "apply that shrinks past the clip";
    [host.view applyDisplayLayout:flatLayout(50)];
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
        {"3 tracks", flatLayout(3), kVisible.height},
        {"no tracks", flatLayout(0), kVisible.height},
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
    [host.view applyDisplayLayout:flatLayout(3)];
    CHECK_SIZE(host.view.frame.size, kVisible.width, 200, "3 tracks: the document is the new visible size");
}

// The view watches its clip (B1a, M14): a clip that changes in height alone, as a legacy horizontal scroller showing or
// hiding makes it, sizes the document at once. Before, nothing did: a short list's document stayed as tall as the clip
// had been, and the strip below it took no clicks or drops until the next reload or panel resize. A list taller than
// the clip either way keeps its height.
void testClipHeightChangeSizesDocument() {
    g_context = "a clip change in height only, short list";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:flatLayout(3)];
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
    [host.view applyDisplayLayout:flatLayout(100)];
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
    [host.view applyDisplayLayout:flatLayout(3)];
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
    [host.view applyDisplayLayout:flatLayout(100)];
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
    [host.view applyDisplayLayout:flatLayout(100)];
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
    host.view.columns = columns();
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
    [host.view applyDisplayLayout:flatLayout(3)];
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
    [host.view applyDisplayLayout:flatLayout(3)];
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

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testReloadFloorsAtVisibleSize();
        testApplyThatShrinksThenGrowsKeepsClipOrigin();
        testDocumentNeverBelowVisibleSize();
        testClipHeightChangeSizesDocument();
        testSizeChangeAloneAsksForRedraw();
        testWidthSettersSizeDocument();
        testVisibleWidthDidChangeOncePerWidthChange();
        testWatchFollowsTheClip();
    }
    TEST_MAIN_END();
}
