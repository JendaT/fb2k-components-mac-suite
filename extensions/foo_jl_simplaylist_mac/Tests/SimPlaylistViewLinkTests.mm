//
//  SimPlaylistViewLinkTests.mm
//  foo_simplaylist_mac
//
//  The view links with no foobar2000 SDK: the binary holds SimPlaylistView and what it draws and drops with, and
//  nothing from src/Integration. It asks only for the class, so it needs no window. Scripts/check_sdk_free.sh is the
//  compile half. A link error naming a file in src/Integration means the view reaches the SDK again. Run by
//  Scripts/build.sh.
//
//  The style categories (p6-design section 2.2): a category file left out of a target compiles and links, then fails at
//  run time with an unrecognized selector, so the class is asked for each Rows, Grid and Links entry point SimPlaylistView.mm's
//  lines call, and for each List method SimPlaylistView+ListParts.h declares for the style files, which only the main
//  @implementation defines.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
// TEST_DEPS: src/Core/GroupLists.mm src/Core/LayoutModel.cpp src/Core/GroupLayout.mm ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "../src/UI/SimPlaylistView.h"
#import "../src/UI/SimPlaylistView+Styles.h"
#import "../src/UI/SimPlaylistView+Links.h"
#import "../src/UI/SimPlaylistView+ListParts.h"
#import "../src/UI/AlbumArtPlaceholder.h"
#import "TestHarness.h"

#include <string>

namespace {

void testTheViewLinks() {
    g_context = "link";
    Class view = [SimPlaylistView class];
    CHECK(view != Nil, "the view's class is in the binary");
    CHECK([view isSubclassOfClass:[NSView class]], "and it is an NSView");
    CHECK([AlbumArtPlaceholder class] != Nil, "the placeholder it draws is in the binary too");
}

void testTheStyleCategoriesLink() {
    struct Entry {
        SEL selector;
        const char *name;
    };
    const Entry rows[] = {
        {@selector(rows_drawModelInRect:), "rows_drawModelInRect:"},
        {@selector(rows_prepareArtForDraw), "rows_prepareArtForDraw"},
        {@selector(rows_artColumnRectInView), "rows_artColumnRectInView"},
        {@selector(rows_markArtColumnOutsideView), "rows_markArtColumnOutsideView"},
    };
    for (const Entry &entry : rows) {
        g_context = std::string("Rows entry point ") + entry.name;
        CHECK([SimPlaylistView instancesRespondToSelector:entry.selector], "the view answers it: the Rows file is linked");
    }

    const Entry grid[] = {
        {@selector(grid_layout), "grid_layout"},
        {@selector(grid_metrics), "grid_metrics"},
        {@selector(grid_contentSize), "grid_contentSize"},
        {@selector(grid_yOffsetForIndex:), "grid_yOffsetForIndex:"},
        {@selector(grid_rectForIndex:), "grid_rectForIndex:"},
        {@selector(grid_indexAtPoint:), "grid_indexAtPoint:"},
        {@selector(grid_anchorIndex:offset:), "grid_anchorIndex:offset:"},
        {@selector(grid_noteAppliedIndex:offset:), "grid_noteAppliedIndex:offset:"},
        {@selector(grid_clipFrameWillChange), "grid_clipFrameWillChange"},
        {@selector(grid_clipFrameChangeEnded), "grid_clipFrameChangeEnded"},
        {@selector(grid_drawModelInRect:), "grid_drawModelInRect:"},
        {@selector(grid_prepareArtForDraw), "grid_prepareArtForDraw"},
        {@selector(grid_artColumnRectInView), "grid_artColumnRectInView"},
        {@selector(grid_markArtColumnOutsideView), "grid_markArtColumnOutsideView"},
        {@selector(grid_windowPointsPerTrack), "grid_windowPointsPerTrack"},
        {@selector(grid_mouseDown:), "grid_mouseDown:"},
        {@selector(grid_mouseUp:), "grid_mouseUp:"},
        {@selector(grid_rightMouseDown:), "grid_rightMouseDown:"},
        {@selector(grid_keyDown:), "grid_keyDown:"},
        {@selector(grid_keepOpenGroupAcrossPush), "grid_keepOpenGroupAcrossPush"},
        {@selector(grid_dropRowForInfo:), "grid_dropRowForInfo:"},
        {@selector(grid_invalidateDropIndicatorAtRow:), "grid_invalidateDropIndicatorAtRow:"},
    };
    for (const Entry &entry : grid) {
        g_context = std::string("Grid entry point ") + entry.name;
        CHECK([SimPlaylistView instancesRespondToSelector:entry.selector], "the view answers it: the Grid file is linked");
    }
    // K6: what SimPlaylistView.mm and the Rows and Grid files call of the links' file.
    const Entry links[] = {
        {@selector(links_hoveredPlaceAtIndex:), "links_hoveredPlaceAtIndex:"},
        {@selector(links_updateTrackingArea), "links_updateTrackingArea"},
        {@selector(links_offeredChanged), "links_offeredChanged"},
        {@selector(links_mouseAt:asksHeaders:cursor:), "links_mouseAt:asksHeaders:cursor:"},
        {@selector(links_mouseGone), "links_mouseGone"},
        {@selector(links_viewportMoved), "links_viewportMoved"},
        {@selector(links_layoutReloaded), "links_layoutReloaded"},
        {@selector(links_textsChanged), "links_textsChanged"},
        {@selector(links_pressedAt:), "links_pressedAt:"},
        {@selector(links_mouseUp:), "links_mouseUp:"},
        {@selector(links_dropPressed), "links_dropPressed"},
        {@selector(links_scrolled:), "links_scrolled:"},
        {@selector(links_cancelPending), "links_cancelPending"},
    };
    for (const Entry &entry : links) {
        g_context = std::string("Links entry point ") + entry.name;
        CHECK([SimPlaylistView instancesRespondToSelector:entry.selector], "the view answers it: the Links file is linked");
    }
    // S48: where the links' file asks for the parts of a text.
    CHECK([SimPlaylistView instancesRespondToSelector:@selector(cellPartRectsForIndex:column:ranges:)] &&
              [SimPlaylistView instancesRespondToSelector:@selector(rows_columnPartRectsForIndex:column:ranges:)],
          "List and Rows say where a genre is");
    // S47: what SimPlaylistView.mm and the links' file call of the tag edit's.
    const Entry edits[] = {
        {@selector(edit_becameFirstResponder), "edit_becameFirstResponder"},
        {@selector(edit_pressedAt:event:), "edit_pressedAt:event:"},
        {@selector(edit_dropPressed), "edit_dropPressed"},
        {@selector(edit_userLeft), "edit_userLeft"},
        {@selector(edit_placeAt:), "edit_placeAt:"},
        {@selector(edit_waitBegins:), "edit_waitBegins:"},
        {@selector(edit_prepareAt:), "edit_prepareAt:"},
        {@selector(edit_dropAsked), "edit_dropAsked"},
        {@selector(edit_placeField), "edit_placeField"},
        {@selector(edit_tracksMayHaveChanged), "edit_tracksMayHaveChanged"},
        {@selector(edit_columnsChangedFrom:to:inStyle:), "edit_columnsChangedFrom:to:inStyle:"},
        {@selector(edit_cancel), "edit_cancel"},
    };
    for (const Entry &entry : edits) {
        g_context = std::string("Edit entry point ") + entry.name;
        CHECK([SimPlaylistView instancesRespondToSelector:entry.selector], "the view answers it: the Edit file is linked");
    }
    g_context = "windowPointsPerTrack";
    CHECK([SimPlaylistView instancesRespondToSelector:@selector(windowPointsPerTrack)],
          "the view answers what the panel side reads for the detection window");

    // Not -layout: NSView answers that selector itself, so asking proves nothing; every Rows draw test reads it.
    const Entry listParts[] = {
        {@selector(drawTrackBackground:row:index:selected:echo:), "drawTrackBackground:row:index:selected:echo:"},
        {@selector(drawSparseRow:inRect:), "drawSparseRow:inRect:"},
        {@selector(drawDropIndicatorAtRow:), "drawDropIndicatorAtRow:"},
        {@selector(drawFocusRingForRect:), "drawFocusRingForRect:"},
        {@selector(drawAlbumArtPlaceholderInRect:), "drawAlbumArtPlaceholderInRect:"},
        {@selector(headerAttributedStringForGroup:titleAttrs:), "headerAttributedStringForGroup:titleAttrs:"},
        {@selector(appendGroupBadgeForGroup:to:titleAttrs:), "appendGroupBadgeForGroup:to:titleAttrs:"},
        {@selector(attributedString:font:textColor:dimmedColor:paragraphStyle:),
         "attributedString:font:textColor:dimmedColor:paragraphStyle:"},
        {@selector(artRectAtX:y:points:), "artRectAtX:y:points:"},
        {@selector(artScale), "artScale"},
        {@selector(groupRangeFromY:toY:), "groupRangeFromY:toY:"},
        {@selector(notifySelectionChanged), "notifySelectionChanged"},
        {@selector(trackAtPlaylistIndex:), "trackAtPlaylistIndex:"},
        {@selector(selection), "selection"},
        {@selector(layoutGeneration), "layoutGeneration"},
        {@selector(dropTargetRow), "dropTargetRow"},
        {@selector(setDropTargetRow:), "setDropTargetRow:"},
        {@selector(dragStartInWindow), "dragStartInWindow"},
        {@selector(setDragStartInWindow:), "setDragStartInWindow:"},
        {@selector(setIsDragging:), "setIsDragging:"},
        {@selector(suppressFocusRing), "suppressFocusRing"},
    };
    for (const Entry &entry : listParts) {
        g_context = std::string("ListParts ") + entry.name;
        CHECK([SimPlaylistView instancesRespondToSelector:entry.selector], "the view answers what the category declares");
    }
}

}  // namespace

int main() {
    @autoreleasepool {
        testTheViewLinks();
        testTheStyleCategoriesLink();
    }
    TEST_MAIN_END();
}
