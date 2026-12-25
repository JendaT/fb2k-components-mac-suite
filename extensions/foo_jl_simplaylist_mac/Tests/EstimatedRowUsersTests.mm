//
//  EstimatedRowUsersTests.mm
//  foo_simplaylist_mac
//
//  What goes by the rows of a window shown with estimated groups around it: a keyboard move, a drop, and a click and a drop
//  that a correction lands in the middle of. What those rows are is core/simplaylist/tests/EstimatedLayoutTests.cpp's.
//

// TEST_DEPS: src/Core/DetectionCore.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/GroupLists.mm src/Core/LayoutModel.cpp src/Core/GroupLayout.mm ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist
// TEST_FRAMEWORKS: AppKit

#import <Foundation/Foundation.h>
#import "../src/Core/DetectionCore.h"
#import "../src/Core/GroupLists.h"
#import "../src/Core/PlaylistLayoutModel.h"
#import "../src/Core/PlaylistSelectionModel.h"
#import "TestHarness.h"
#include "FakeTrackSource.h"

#include <random>
#include <string>
#include <vector>

using namespace simplaylist;

namespace {

void applyTo(PlaylistLayoutModel *model, const DisplayLayout &d) {
    [model setDisplayLayout:d];
    [model rebuildPaddingCache];
    [model rebuildSubgroupRowCache];
}

PlaylistLayoutModel *modelOf(const DisplayLayout &d, const DisplayPolicy &p) {
    PlaylistLayoutModel *model = [[PlaylistLayoutModel alloc] init];
    model.rowHeight = p.rowHeight;
    model.headerHeight = p.rowHeight + 6;
    model.headerDisplayStyle = p.headerStyle;
    applyTo(model, d);
    return model;
}

CGFloat yOfTrack(PlaylistLayoutModel *model, NSInteger index) {
    return [model yOffsetForRow:[model rowForPlaylistIndex:index]];
}

// Albums of 1 to 24 tracks, a third of them on more than one disc.
Tracks randomTracks(std::mt19937 &rng, size_t count) {
    Tracks tracks;
    tracks.reserve(count);
    for (size_t album = 0; tracks.size() < count; album++) {
        const size_t size = 1 + rng() % 24;
        const size_t discs = rng() % 3 == 0 ? 2 + rng() % 2 : 1;
        for (size_t t = 0; t < size && tracks.size() < count; t++) {
            Track track;
            track.header = "Album " + std::to_string(album);
            track.subgroup = "Disc " + std::to_string(1 + t * discs / size);
            track.length = 100 + (double)(rng() % 200);
            tracks.push_back(track);
        }
    }
    return tracks;
}

// What goes by row mapping, over whatever's estimated in this display.
void checkRowUsers(const DisplayLayout &shown, const DisplayPolicy &p) {
    PlaylistLayoutModel *model = modelOf(shown, p);
    const NSInteger itemCount = (NSInteger)shown.itemCount;
    const NSInteger rows = [model rowCount];
    if (itemCount == 0) return;

    // Up and down, one track at a time, over headers and padding.
    PlaylistSelectionModel *selection = [[PlaylistSelectionModel alloc] initWithLayout:model];
    [selection selectPlaylistIndex:0 extendFromAnchor:NO];
    for (NSInteger i = 1; i < itemCount; i++) {
        const NSInteger row = [selection moveFocusBy:1 extendSelection:NO];
        CHECK_EQ(selection.focusIndex, i, "down goes to the next track");
        CHECK_EQ(row, [model rowForPlaylistIndex:i], "and that's the row to scroll to");
        CHECK_EQ(selection.selectedIndices.count, 1, "selecting it alone");
    }
    for (NSInteger i = itemCount - 2; i >= 0; i--) {
        [selection moveFocusBy:-1 extendSelection:NO];
        CHECK_EQ(selection.focusIndex, i, "up goes to the track before");
    }

    // Shift, across as many groups as it takes.
    [selection selectPlaylistIndex:0 extendFromAnchor:NO];
    const NSInteger reach = MIN(itemCount - 1, (NSInteger)40);
    for (NSInteger i = 0; i < reach; i++) [selection moveFocusBy:1 extendSelection:YES];
    CHECK_EQ(selection.selectedIndices.count, reach + 1, "shift selects every track between");
    CHECK([selection.selectedIndices containsIndexesInRange:NSMakeRange(0, (NSUInteger)reach + 1)], "those tracks");

    // A page lands on a track, however many header and padding rows that is.
    [selection selectPlaylistIndex:0 extendFromAnchor:NO];
    for (NSInteger step = 0; step < 50; step++) {
        const NSInteger row = [selection moveFocusBy:17 extendSelection:NO];
        if (row < 0) break;
        CHECK_EQ([model playlistIndexForRow:row], selection.focusIndex, "a page down lands on a track");
    }

    // A drop on any row goes before the next track, and past the last one appends.
    NSInteger nextTrack = -1;
    std::vector<NSInteger> nextTrackAt((size_t)rows);
    for (NSInteger row = rows - 1; row >= 0; row--) {
        const NSInteger index = [model playlistIndexForRow:row];
        if (index >= 0) nextTrack = index;
        nextTrackAt[(size_t)row] = nextTrack;
    }
    for (NSInteger row = 0; row < rows; row++) {
        CHECK_EQ([model insertionPlaylistIndexForDropRow:row], nextTrackAt[(size_t)row], "a drop goes before the next track");
    }

    // A position on a track's top is that track's.
    for (NSInteger i = 0; i < itemCount; i++) {
        const NSInteger row = [model rowForPlaylistIndex:i];
        CHECK_EQ([model dropPositionNearY:[model yOffsetForRow:row] radius:32], row, "a drop at a track's top");
    }

    // On a blank band it's the group below, or the end of the list.
    const NSUInteger groups = shown.groupStarts.size();
    for (NSUInteger g = 0; g < groups; g++) {
        if ([model isGroupDetected:(NSInteger)g]) continue;
        const NSInteger header = [model rowForGroupHeader:(NSInteger)g];
        const NSInteger start = shown.groupStarts[g];
        if (p.headerStyle != 3) {
            CHECK_EQ([model playlistIndexForRow:header], -1, "an estimated header's row maps to no track");
            if (g > 0) {
                const NSInteger position = [model dropPositionNearY:[model yOffsetForRow:header] + p.rowHeight / 2 radius:32];
                CHECK_EQ([model insertionPlaylistIndexForDropRow:position], start, "a drop on a blank header");
            }
        }
        const NSRange tracks = [model playlistIndexRangeForGroup:(NSInteger)g];
        const NSInteger lastTrackRow = [model rowForPlaylistIndex:(NSInteger)NSMaxRange(tracks) - 1];
        if (lastTrackRow + 1 < rows && [model isRowPaddingRow:lastTrackRow + 1]) {
            const NSInteger position = [model dropPositionNearY:[model yOffsetForRow:lastTrackRow + 1] + p.rowHeight / 2 radius:32];
            const NSInteger below = (NSInteger)NSMaxRange(tracks) < itemCount ? (NSInteger)NSMaxRange(tracks) : -1;
            CHECK_EQ([model insertionPlaylistIndexForDropRow:position], below, "a drop on blank padding");
        }
    }
}

DisplayPolicy policyOf(long style, bool hideSingle, double art, double rowHeight) {
    DisplayPolicy p;
    p.hideSingleSubgroup = hideSingle;
    p.albumArtSize = art;
    p.rowHeight = rowHeight;
    p.headerStyle = style;
    p.inlineSpacingRows = 1;
    return p;
}

}  // namespace

int main() {
    @autoreleasepool {
        g_context = "keyboard and drop";
        {
            std::mt19937 rng(9);
            const Tracks tracks = randomTracks(rng, 300);
            const GroupSpec spec = specOf(true, true);
            for (long style = 0; style <= 3; style++) {
                for (bool hideSingle : {false, true}) {
                    const DisplayPolicy p = policyOf(style, hideSingle, 154, 22);
                    for (size_t target : {(size_t)0, (size_t)150, (size_t)299}) {
                        FakeSource source(tracks);
                        const GroupLayoutPtr window = detectWindow(source, spec, target, 30, 30);
                        for (size_t k : {(size_t)2, (size_t)8}) {
                            g_context = "keyboard and drop, style " + std::to_string(style) + ", target " + std::to_string(target);
                            checkRowUsers(deriveDisplayLayout(*window, p, k), p);
                        }
                    }
                }
            }
        }

        // A click and a drop that a correction lands in the middle of. Albums of 10 against a K of 3, so
        // every row of the window has another number after it, and what's held on screen is the track.
        g_context = "across a correction";
        {
            Tracks tracks(1000);
            for (size_t i = 0; i < tracks.size(); i++) {
                tracks[i].header = "Album " + std::to_string(i / 10);
                tracks[i].length = 200;
            }
            const GroupSpec spec = specOf(false, true);
            const DisplayPolicy p = policyOf(0, false, 0, 22);
            FakeSource windowSource(tracks);
            const GroupLayoutPtr window = detectWindow(windowSource, spec, 805, 30, 30);
            FakeSource wholeSource(tracks);
            const GroupLayoutPtr whole = detectFull(wholeSource, spec, nullptr);
            PlaylistLayoutModel *model = modelOf(deriveDisplayLayout(*window, p, 3), p);
            PlaylistSelectionModel *selection = [[PlaylistSelectionModel alloc] initWithLayout:model];

            constexpr NSInteger kTrack = 805;
            constexpr CGFloat kIntoRow = 3;
            [selection addIndexesInRange:NSMakeRange(800, 10)];
            [selection pressPlaylistIndex:kTrack track:@"the pressed track"];
            [selection holdClickOnPress];
            const NSInteger rowAtPress = [model rowForPlaylistIndex:kTrack];
            const NSInteger dropRowBefore = [model dropPositionNearY:yOfTrack(model, kTrack) + kIntoRow radius:32];
            CHECK_EQ([model insertionPlaylistIndexForDropRow:dropRowBefore], kTrack, "before: a drop goes before the track");

            applyTo(model, deriveDisplayLayout(*whole, p));
            CHECK([model rowForPlaylistIndex:kTrack] != rowAtPress, "the correction renumbers it");
            CHECK([model playlistIndexForRow:rowAtPress] != kTrack, "so its old row is another place");

            CHECK([selection commitHeldClick], "the mouse comes up");
            CHECK_EQ(selection.selectedIndices.count, 1, "one track");
            CHECK([selection.selectedIndices containsIndex:kTrack], "the one that was under the mouse");
            CHECK_EQ(selection.pressedPlaylistIndex, kTrack, "and a double-click's track is that one, not its old row's");
            CHECK([model rowForPlaylistIndex:selection.pressedPlaylistIndex] != rowAtPress, "found at its row now");

            const NSInteger dropRowAfter = [model dropPositionNearY:yOfTrack(model, kTrack) + kIntoRow radius:32];
            CHECK_EQ([model insertionPlaylistIndexForDropRow:dropRowAfter], kTrack, "asked again, a drop goes where the mouse is");
            CHECK([model insertionPlaylistIndexForDropRow:dropRowBefore] != kTrack, "the row from before would go elsewhere");
        }
    }
    TEST_MAIN_END();
}
