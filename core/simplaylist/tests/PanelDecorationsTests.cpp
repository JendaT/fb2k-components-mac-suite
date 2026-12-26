//
//  PanelDecorationsTests.cpp
//  foo_simplaylist_mac
//
//  Which rows and groups a draw has prepared, and what a change makes it prepare again. The component's
//  SimPlaylistRowProviderTests has the same with a whole panel.
//

#include "TestHarness.h"
#include "simplaylist/PanelDecorations.h"

#include <utility>

using namespace jl::simplaylist;

namespace {

using Lines = std::vector<std::string>;

struct Asks final : DecorationAsks {
    Lines lines;
    void prepareTracks(const std::vector<IndexRange> &places, size_t playlist) override {
        std::string line = "tracks";
        for (const IndexRange &run : places) line += " " + std::to_string(run.begin) + "-" + std::to_string(run.end);
        lines.push_back(line + " of " + std::to_string(playlist));
    }
    void prepareGroup(int64_t group, const std::string &header, IndexRange places, size_t playlist) override {
        lines.push_back(header + " " + std::to_string(group) + " " + std::to_string(places.begin) + "-" + std::to_string(places.end) +
                        " of " + std::to_string(playlist));
    }
    void mappingChanged() override { lines.push_back("mapping"); }
    void groupsChanged() override { lines.push_back("groups"); }
};

// Rows: H0 0 1 2, H1 3 4 and a padding row, H2 5 6.
struct Box {
    Asks asks;
    LayoutModel layout;
    std::optional<size_t> playlist = 2;
    int asked = 0;
    PanelDecorations decorations{{asks,
                                  [this] {
                                      asked++;
                                      return playlist;
                                  },
                                  [](int64_t group) { return "H" + std::to_string(group); }}};

    Box() {
        layout.itemCount = 7;
        layout.setGroupStarts(SharedList<int64_t>({0, 3, 5}));
        layout.setGroupPaddingRows(SharedList<int64_t>({0, 1, 0}));
        layout.rebuildPaddingCache();
        layout.rebuildSubgroupRowCache();
    }
    Lines rows(size_t from, size_t to) {
        decorations.prepareRows(layout, {from, to});
        return std::exchange(asks.lines, {});
    }
    Lines groups(size_t from, size_t to) {
        decorations.prepareGroups(layout, {from, to});
        return std::exchange(asks.lines, {});
    }
};

void testRows() {
    Box b;
    CHECK_EQ(b.layout.rowCount(), 11, "the rows these cases count on");
    CHECK(b.rows(0, 6) == Lines({"H0 0 0-3 of 2", "H1 1 3-5 of 2", "tracks 0-4 of 2"}), "groups by their header, tracks in one go");
    const int asked = b.asked;
    CHECK(b.rows(0, 6).empty() && b.asked == asked, "the same rows cost nothing");
    CHECK(b.rows(2, 9) == Lines({"H2 2 5-7 of 2", "tracks 4-5 of 2"}), "only those that came, and none for padding");
    CHECK(b.rows(0, 11) == Lines({"H0 0 0-3 of 2", "tracks 0-1 5-7 of 2"}), "at both ends");
    CHECK(b.rows(7, 8).empty(), "padding alone asks nobody");
    b.playlist.reset();
    CHECK(b.rows(0, 2).empty(), "nothing for a playlist that's gone");
    b.playlist = 4;
    CHECK(b.rows(0, 2) == Lines({"H0 0 0-3 of 4", "tracks 0-1 of 4"}), "but then it's not done yet");
}

void testChanges() {
    Box b;
    b.rows(0, 3);
    b.decorations.groupsChanged();
    b.decorations.rowsMayHaveMoved();
    CHECK(b.rows(0, 3) == Lines({"groups", "mapping"}), "answers go, and the rows stay prepared");
    b.decorations.prepareAgain();
    CHECK_EQ(b.rows(0, 3).size(), 2, "prepared again");
    b.decorations.editFinished();
    CHECK(b.rows(0, 3) == Lines({"mapping", "H0 0 0-3 of 2", "tracks 0-2 of 2"}), "both at an edit");
}

void testGroups() {
    Box b;
    CHECK(b.groups(1, 9) == Lines({"H1 1 3-5 of 2", "H2 2 5-7 of 2"}), "up to the last");
    CHECK_EQ(b.groups(1, 2).size(), 1, "each time anew");
    CHECK(b.groups(3, 9).empty(), "none past it");
    b.layout.detectedGroups = {1, 2};
    CHECK(b.groups(0, 3) == Lines{"H1 1 3-5 of 2"}, "not an estimated one");
    CHECK(b.rows(0, 6) == Lines({"H1 1 3-5 of 2", "tracks 0-4 of 2"}), "by its header row neither");
    b.playlist.reset();
    CHECK(b.groups(0, 3).empty(), "nothing for a playlist that's gone");
}

}  // namespace

int main() {
    testRows();
    testChanges();
    testGroups();
    TEST_MAIN_END();
}
