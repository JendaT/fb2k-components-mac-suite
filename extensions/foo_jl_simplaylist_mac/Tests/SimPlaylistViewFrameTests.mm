//
//  SimPlaylistViewFrameTests.mm
//  foo_simplaylist_mac
//
//  The view's frame as it behaves today, in a borderless NSScrollView with no window (Tests/ViewFixtures.h): a reload
//  sizes the document to its content, floored at the visible size; a layout applied in one call sizes it once, so a
//  layout that would shrink on the way and ends taller keeps the clip where it was; the document never ends a sizing
//  below the visible size. Two cases pin what's wrong today, and B1a (M14) flips them: a clip change in height alone
//  leaves the document as it is, and the width setters don't size the view. No controller is here: in the app, its
//  scroll-view observer and the columns controller size the document after most such changes. Run by Scripts/build.sh.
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

    g_context = "the floor follows the clip at the next sizing";
    [host.scrollView setFrameSize:NSMakeSize(kVisible.width, 200)];
    CHECK_SIZE(host.scrollView.contentView.frame.size, kVisible.width, 200, "the clip is 200 high");
    [host.view applyDisplayLayout:flatLayout(3)];
    CHECK_SIZE(host.view.frame.size, kVisible.width, 200, "3 tracks: the document is the new visible size");
}

// PIN, today's behaviour, which B1a flips: the view doesn't watch its clip, so a clip that grows taller leaves the
// document as it was, shorter than the clip. In the app the controller's scroll-view observer sizes it when the scroll
// view's frame brought the change; its clip observer acts on a width change only, so a clip that changes in height
// alone, a legacy scroller showing or hiding, is sized by nothing.
void testPinClipHeightChangeLeavesDocument() {
    g_context = "pin: a clip change in height only";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:flatLayout(3)];
    CHECK_SIZE(host.view.frame.size, kVisible.width, kVisible.height, "a short list fills the clip");
    [host.view resetCounts];
    [host.scrollView setFrameSize:NSMakeSize(kVisible.width, 450)];
    CHECK_SIZE(host.scrollView.contentView.frame.size, kVisible.width, 450, "the clip is 450 high");
    CHECK_EQ(host.view.frameSizes.count, 0, "pinned: the view gives itself no frame");
    CHECK_SIZE(host.view.frame.size, kVisible.width, kVisible.height, "pinned: the document stays 300 high");
}

// PIN, today's behaviour, which B1a flips: setting columns, the group column width or the decoration gutter doesn't size
// the view. The next reload or -sizeFrameToContent does.
void testPinWidthSettersDontSize() {
    g_context = "pin: the width setters";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:flatLayout(100)];
    [host.view resetCounts];
    host.view.columns = wideColumns();
    CHECK_SIZE(host.view.frame.size, kVisible.width, 100 * kRow, "pinned: columns 600 wide leave the width");
    host.view.groupColumnWidth = 150;
    CHECK_SIZE(host.view.frame.size, kVisible.width, 100 * kRow, "pinned: a wider group column leaves it");
    host.view.decorationGutterWidth = 20;
    CHECK_SIZE(host.view.frame.size, kVisible.width, 100 * kRow, "pinned: a decoration gutter leaves it");
    CHECK_EQ(host.view.frameSizes.count, 0, "pinned: no frame change from any of them");

    [host.view sizeFrameToContent];
    CHECK_SIZE(host.view.frame.size, 150 + 600 + 20, 100 * kRow, "-sizeFrameToContent then takes the content's width");
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testReloadFloorsAtVisibleSize();
        testApplyThatShrinksThenGrowsKeepsClipOrigin();
        testDocumentNeverBelowVisibleSize();
        testPinClipHeightChangeLeavesDocument();
        testPinWidthSettersDontSize();
    }
    TEST_MAIN_END();
}
