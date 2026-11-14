//
//  SimPlaylistViewLinkTests.mm
//  foo_simplaylist_mac
//
//  The view links with no foobar2000 SDK: the binary holds SimPlaylistView and what it draws and drops with, and
//  nothing from src/Integration. It asks only for the class, so it needs no window. Scripts/check_sdk_free.sh is the
//  compile half. A link error naming a file in src/Integration means the view reaches the SDK again. Run by
//  Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_FRAMEWORKS: AppKit QuartzCore

#import "../src/UI/SimPlaylistView.h"
#import "../src/UI/AlbumArtPlaceholder.h"
#import "TestHarness.h"

namespace {

void testTheViewLinks() {
    g_context = "link";
    Class view = [SimPlaylistView class];
    CHECK(view != Nil, "the view's class is in the binary");
    CHECK([view isSubclassOfClass:[NSView class]], "and it is an NSView");
    CHECK([AlbumArtPlaceholder class] != Nil, "the placeholder it draws is in the binary too");
}

}  // namespace

int main() {
    @autoreleasepool {
        testTheViewLinks();
    }
    TEST_MAIN_END();
}
