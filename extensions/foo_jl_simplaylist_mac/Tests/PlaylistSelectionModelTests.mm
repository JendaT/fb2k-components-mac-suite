//
//  PlaylistSelectionModelTests.mm
//  foo_simplaylist_mac
//
//  PlaylistSelectionModel is core/simplaylist/SelectionModel.h with Foundation's types, whose rules
//  core/simplaylist/tests/SelectionModelTests.cpp covers. Here: the one index set it hands out follows every change, a
//  range with no location, and a pressed track known by -isEqual:. Compiled standalone (no SDK); gating phase of
//  Scripts/build.sh.
//

// TEST_DEPS: src/Core/PlaylistLayoutModel.mm
// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist
// TEST_FRAMEWORKS: AppKit

#import <Foundation/Foundation.h>
#import "../src/Core/PlaylistLayoutModel.h"
#import "../src/Core/PlaylistSelectionModel.h"
#import "TestHarness.h"

static NSIndexSet *rangeSet(NSUInteger start, NSUInteger end) {  // inclusive
    return [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(start, end - start + 1)];
}

int main(void) {
    @autoreleasepool {

    PlaylistLayoutModel *layout = [[PlaylistLayoutModel alloc] init];
    layout.itemCount = 12;

    {
        g_context = "the set follows every change";
        PlaylistSelectionModel *sel = [[PlaylistSelectionModel alloc] initWithLayout:layout];
        NSIndexSet *set = sel.selectedIndices;
        CHECK_EQ(set.count, 0, "nothing selected");
        CHECK_EQ(sel.focusIndex, -1, "no focus");
        CHECK_EQ(sel.anchorIndex, -1, "no anchor");
        CHECK_EQ(sel.pressedPlaylistIndex, -1, "nothing pressed");

        [sel selectPlaylistIndex:3 extendFromAnchor:NO];
        CHECK([set isEqualToIndexSet:rangeSet(3, 3)], "select");
        [sel selectPlaylistIndex:5 extendFromAnchor:YES];
        CHECK([set isEqualToIndexSet:rangeSet(3, 5)], "extend");
        [sel togglePlaylistIndex:5];
        CHECK([set isEqualToIndexSet:rangeSet(3, 4)], "toggle");
        [sel addIndexesInRange:NSMakeRange(5, 2)];
        CHECK([set isEqualToIndexSet:rangeSet(3, 6)], "add");
        [sel replaceSelection:rangeSet(7, 40)];
        CHECK([set isEqualToIndexSet:rangeSet(7, 40)], "replace, past the end too");
        [sel replaceSelection:nil];
        CHECK_EQ(set.count, 0, "replace by nil");
        [sel selectAll];
        CHECK([set isEqualToIndexSet:rangeSet(0, 11)], "select all");
        [sel deselectAll];
        CHECK_EQ(set.count, 0, "deselect all");
        [sel clickGroupRange:NSMakeRange(4, 6) commandKey:NO shiftKey:NO];
        CHECK([set isEqualToIndexSet:rangeSet(4, 9)], "a group");
        CHECK_EQ(sel.anchorIndex, 4, "its first track the anchor");
        CHECK_EQ([sel moveFocusBy:1 extendSelection:NO], 5, "the row to scroll to");
        CHECK([set isEqualToIndexSet:rangeSet(5, 5)], "a key");
        CHECK_EQ(sel.focusIndex, 5, "the focus with it");
        [sel selectAll];
        [sel pressPlaylistIndex:8 track:nil];
        [sel holdClickOnPress];
        CHECK([sel commitHeldClick], "a held click");
        CHECK([set isEqualToIndexSet:rangeSet(8, 8)], "selects its track");
        sel.focusIndex = 2;
        sel.anchorIndex = 1;
        CHECK_EQ(sel.focusIndex, 2, "the focus set");
        CHECK_EQ(sel.anchorIndex, 1, "the anchor set");
        CHECK(set == sel.selectedIndices, "one set for the model's lifetime");
    }
    {
        g_context = "a range with no location";
        PlaylistSelectionModel *sel = [[PlaylistSelectionModel alloc] initWithLayout:layout];
        [sel clickGroupRange:NSMakeRange(NSNotFound, 0) commandKey:NO shiftKey:NO];
        CHECK_EQ(sel.selectedIndices.count, 0, "selects nothing");
        CHECK_EQ(sel.focusIndex, -1, "and moves nothing");
    }
    {
        g_context = "a pressed track is known by isEqual:";
        PlaylistSelectionModel *sel = [[PlaylistSelectionModel alloc] initWithLayout:layout];
        [sel pressPlaylistIndex:4 track:@"track 4"];
        [sel keepPressIfTrackIsAt:^id(NSInteger index) {
            return [@"track " stringByAppendingFormat:@"%ld", (long)index];
        }];
        CHECK_EQ(sel.pressedPlaylistIndex, 4, "equal, not the same object: kept");
        [sel keepPressIfTrackIsAt:^id(NSInteger index) { return nil; }];
        CHECK_EQ(sel.pressedPlaylistIndex, -1, "none there: gone");
        [sel pressPlaylistIndex:4 track:@"track 4"];
        [sel keepPressIfTrackIsAt:^id(NSInteger index) { return @"track 3"; }];
        CHECK_EQ(sel.pressedPlaylistIndex, -1, "another: gone");
    }

    TEST_MAIN_END();

    }
}
