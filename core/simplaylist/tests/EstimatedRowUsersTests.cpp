//
//  EstimatedRowUsersTests.cpp
//  foo_simplaylist_mac
//
//  What goes by the rows of a window shown with estimated groups around it: a keyboard move, a drop, and a click and a drop
//  that a correction lands in the middle of. What those rows are is EstimatedLayoutTests.cpp's.
//


#include "simplaylist/DetectionCore.h"
#include "simplaylist/LayoutModel.h"
#include "simplaylist/SelectionModel.h"
#include "TestHarness.h"
#include "FakeTrackSource.h"

#include <random>
#include <string>
#include <vector>

using namespace jl::simplaylist;

namespace {

void applyTo(LayoutModel &model, const DisplayLayout &d) {
    model.setLayout(d);
    model.rebuildPaddingCache();
    model.rebuildSubgroupRowCache();
}

LayoutModel modelOf(const DisplayLayout &d, const DisplayPolicy &p) {
    LayoutModel model;
    model.rowHeight = p.rowHeight;
    model.headerHeight = p.rowHeight + 6;
    model.setHeaderDisplayStyle(p.headerStyle);
    applyTo(model, d);
    return model;
}

double yOfTrack(const LayoutModel &model, int64_t index) {
    return model.yOffsetForRow(model.rowForPlaylistIndex(index));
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
    LayoutModel model = modelOf(shown, p);
    const int64_t itemCount = (int64_t)shown.itemCount;
    const int64_t rows = model.rowCount();
    if (itemCount == 0) return;

    // Up and down, one track at a time, over headers and padding.
    SelectionModel selection(model);
    selection.select(0, false);
    for (int64_t i = 1; i < itemCount; i++) {
        const int64_t row = selection.moveFocusBy(1, false);
        CHECK_EQ(selection.focus, i, "down goes to the next track");
        CHECK_EQ(row, model.rowForPlaylistIndex(i), "and that's the row to scroll to");
        CHECK_EQ(selection.selected().count(), 1, "selecting it alone");
    }
    for (int64_t i = itemCount - 2; i >= 0; i--) {
        selection.moveFocusBy(-1, false);
        CHECK_EQ(selection.focus, i, "up goes to the track before");
    }

    // Shift, across as many groups as it takes.
    selection.select(0, false);
    const int64_t reach = std::min<int64_t>(itemCount - 1, 40);
    for (int64_t i = 0; i < reach; i++) selection.moveFocusBy(1, true);
    CHECK_EQ(selection.selected().count(), reach + 1, "shift selects every track between");
    CHECK(selection.selected().contains({0, reach + 1}), "those tracks");

    // A page lands on a track, however many header and padding rows that is.
    selection.select(0, false);
    for (int64_t step = 0; step < 50; step++) {
        const int64_t row = selection.moveFocusBy(17, false);
        if (row < 0) break;
        CHECK_EQ(model.playlistIndexForRow(row), selection.focus, "a page down lands on a track");
    }

    // A drop on any row goes before the next track, and past the last one appends.
    int64_t nextTrack = -1;
    std::vector<int64_t> nextTrackAt((size_t)rows);
    for (int64_t row = rows - 1; row >= 0; row--) {
        const int64_t index = model.playlistIndexForRow(row);
        if (index >= 0) nextTrack = index;
        nextTrackAt[(size_t)row] = nextTrack;
    }
    for (int64_t row = 0; row < rows; row++) {
        CHECK_EQ(model.insertionPlaylistIndexForDropRow(row), nextTrackAt[(size_t)row], "a drop goes before the next track");
    }

    // A position on a track's top is that track's.
    for (int64_t i = 0; i < itemCount; i++) {
        const int64_t row = model.rowForPlaylistIndex(i);
        CHECK_EQ(model.dropPositionNearY(model.yOffsetForRow(row), 32), row, "a drop at a track's top");
    }

    // On a blank band it's the group below, or the end of the list.
    const size_t groups = shown.groupStarts.size();
    for (size_t g = 0; g < groups; g++) {
        if (model.isGroupDetected((int64_t)g)) continue;
        const int64_t header = model.rowForGroupHeader((int64_t)g);
        const int64_t start = shown.groupStarts[g];
        if (p.headerStyle != 3) {
            CHECK_EQ(model.playlistIndexForRow(header), -1, "an estimated header's row maps to no track");
            if (g > 0) {
                const int64_t position = model.dropPositionNearY(model.yOffsetForRow(header) + p.rowHeight / 2, 32);
                CHECK_EQ(model.insertionPlaylistIndexForDropRow(position), start, "a drop on a blank header");
            }
        }
        const IndexRange tracks = model.playlistIndexRangeForGroup((int64_t)g).value();
        const int64_t lastTrackRow = model.rowForPlaylistIndex((int64_t)tracks.end - 1);
        if (lastTrackRow + 1 < rows && model.isRowPaddingRow(lastTrackRow + 1)) {
            const int64_t position = model.dropPositionNearY(model.yOffsetForRow(lastTrackRow + 1) + p.rowHeight / 2, 32);
            const int64_t below = (int64_t)tracks.end < itemCount ? (int64_t)tracks.end : -1;
            CHECK_EQ(model.insertionPlaylistIndexForDropRow(position), below, "a drop on blank padding");
        }
    }
}

DisplayPolicy policyOf(int64_t style, bool hideSingle, double art, double rowHeight) {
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
    g_context = "keyboard and drop";
    {
        std::mt19937 rng(9);
        const Tracks tracks = randomTracks(rng, 300);
        const GroupSpec spec = specOf(true, true);
        for (int64_t style = 0; style <= 3; style++) {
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
        LayoutModel model = modelOf(deriveDisplayLayout(*window, p, 3), p);
        SelectionModel selection(model);

        constexpr int64_t kTrack = 805;
        constexpr double kIntoRow = 3;
        selection.add({800, 810});
        selection.press(kTrack, nullptr);
        selection.holdClickOnPress();
        const int64_t rowAtPress = model.rowForPlaylistIndex(kTrack);
        const int64_t dropRowBefore = model.dropPositionNearY(yOfTrack(model, kTrack) + kIntoRow, 32);
        CHECK_EQ(model.insertionPlaylistIndexForDropRow(dropRowBefore), kTrack, "before: a drop goes before the track");

        applyTo(model, deriveDisplayLayout(*whole, p));
        CHECK(model.rowForPlaylistIndex(kTrack) != rowAtPress, "the correction renumbers it");
        CHECK(model.playlistIndexForRow(rowAtPress) != kTrack, "so its old row is another place");

        CHECK(selection.commitHeldClick(), "the mouse comes up");
        CHECK_EQ(selection.selected().count(), 1, "one track");
        CHECK(selection.selected().contains(kTrack), "the one that was under the mouse");
        CHECK_EQ(selection.pressed(), kTrack, "and a double-click's track is that one, not its old row's");
        CHECK(model.rowForPlaylistIndex(selection.pressed()) != rowAtPress, "found at its row now");

        const int64_t dropRowAfter = model.dropPositionNearY(yOfTrack(model, kTrack) + kIntoRow, 32);
        CHECK_EQ(model.insertionPlaylistIndexForDropRow(dropRowAfter), kTrack, "asked again, a drop goes where the mouse is");
        CHECK(model.insertionPlaylistIndexForDropRow(dropRowBefore) != kTrack, "the row from before would go elsewhere");
    }
    TEST_MAIN_END();
}
