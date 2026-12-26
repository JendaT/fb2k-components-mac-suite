//
//  SelectionModelTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for SelectionModel (selection/anchor/focus state math).
//
//  Uses a fixed grouped layout (style 0) whose row structure is spelled out
//  below, so every keyboard-navigation expectation is written against known
//  rows.
//


#include "simplaylist/LayoutModel.h"
#include "simplaylist/SelectionModel.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace jl::simplaylist;
using jl::IndexSet;

static std::string rangesOf(const IndexSet &set) {
    std::string out;
    for (const IndexSet::Range &range : set.ranges()) {
        out += "[" + std::to_string(range.begin) + "," + std::to_string(range.end) + ")";
    }
    return out;
}
// Selection must equal exactly this set of playlist indices.
static void checkSelectionImpl(const SelectionModel &sel, const IndexSet &expected, const char *what, const char *file,
                               int line) {
    g_checks++;
    if (!(sel.selected() == expected)) {
        FAIL_AT(file, line, "%s: selection mismatch (got %s, expected %s)", what, rangesOf(sel.selected()).c_str(),
                rangesOf(expected).c_str());
    }
}
// Variadic: set literals as arguments contain bare commas.
#define checkSelection(...) checkSelectionImpl(__VA_ARGS__, __FILE__, __LINE__)

static IndexSet rangeSet(int64_t start, int64_t end) {  // inclusive
    IndexSet set;
    set.add({start, end + 1});
    return set;
}

static IndexSet singleSet(int64_t i) {
    return rangeSet(i, i);
}

// A pressed track known by its name.
struct NamedTrack final : PressedTrack {
    explicit NamedTrack(std::string n) : name(std::move(n)) {}
    bool same(const PressedTrack &other) const override { return static_cast<const NamedTrack &>(other).name == name; }
    std::string name;
};
static PressedTrackPtr track(const char *name) {
    return std::make_shared<NamedTrack>(name);
}

// ---------------------------------------------------------------------------
// Fixture: style 0, 12 tracks, 3 groups, subgroups at 4 and 7, padding {0,1,2}
//
// Row structure (verified by LayoutModelTests' reference walk):
//   0: header G0        5: header G1       15: header G2
//   1: track 0          6: subgroup @4     16: track 10
//   2: track 1          7: track 4         17: track 11
//   3: track 2          8: track 5         18: padding
//   4: track 3          9: track 6         19: padding
//                      10: subgroup @7
//                      11: track 7
//                      12: track 8
//                      13: track 9
//                      14: padding
// ---------------------------------------------------------------------------

static LayoutModel makeGroupedLayout() {
    LayoutModel layout;
    layout.itemCount = 12;
    layout.setHeaderDisplayStyle(0);
    layout.rowHeight = 22;
    layout.headerHeight = 28;
    layout.setGroupStarts({0, 4, 10});
    layout.setSubgroupStarts({4, 7});
    layout.subgroupHeaders = {"Disc 1", "Disc 2"};
    layout.subgroupCountPerGroup = {0, 2, 0};
    layout.setGroupPaddingRows({0, 1, 2});
    layout.rebuildPaddingCache();
    layout.rebuildSubgroupRowCache();
    return layout;
}

static LayoutModel makeFlatLayout(int64_t itemCount) {
    LayoutModel layout;
    layout.itemCount = itemCount;
    return layout;
}

int main(void) {
    const LayoutModel layout = makeGroupedLayout();

    // --- Basic select / extend / toggle ---
    {
        g_context = "select+extend";
        SelectionModel sel(layout);

        sel.select(5, false);
        checkSelection(sel, singleSet(5), "single select");
        CHECK_EQ(sel.anchor(), 5, "anchor after single");
        CHECK_EQ(sel.focus, 5, "focus after single");

        sel.select(9, true);
        checkSelection(sel, rangeSet(5, 9), "extend down");
        CHECK_EQ(sel.anchor(), 5, "anchor preserved on extend");
        CHECK_EQ(sel.focus, 9, "focus follows extend");

        sel.select(2, true);
        checkSelection(sel, rangeSet(2, 5), "extend up crosses anchor");
        CHECK_EQ(sel.focus, 2, "focus follows upward extend");
    }
    {
        g_context = "extend-without-anchor";
        SelectionModel sel(layout);
        sel.select(3, true);  // no anchor yet
        checkSelection(sel, singleSet(3), "falls back to single select");
        CHECK_EQ(sel.anchor(), 3, "anchor set by fallback");
    }
    {
        g_context = "toggle";
        SelectionModel sel(layout);
        sel.select(5, false);
        sel.toggle(3);
        IndexSet threeAndFive = singleSet(3);
        threeAndFive.add({5, 6});
        checkSelection(sel, threeAndFive, "toggle adds");
        CHECK_EQ(sel.focus, 5, "toggle leaves focus");
        CHECK_EQ(sel.anchor(), 5, "toggle leaves anchor");
        sel.toggle(3);
        checkSelection(sel, singleSet(5), "toggle removes");
    }
    {
        g_context = "add";
        SelectionModel sel(layout);
        sel.select(1, false);
        sel.add({4, 7});  // adds 4, 5, 6
        IndexSet expected = singleSet(1);
        expected.add({4, 7});
        checkSelection(sel, expected, "range added on top of existing selection");
        CHECK_EQ(sel.anchor(), 1, "add leaves anchor");
        CHECK_EQ(sel.focus, 1, "add leaves focus");
    }

    // --- selectAll / deselectAll ---
    {
        g_context = "selectAll";
        SelectionModel sel(layout);
        sel.select(2, false);
        sel.selectAll();
        checkSelection(sel, rangeSet(0, 11), "selectAll covers all tracks");
        CHECK_EQ(sel.anchor(), 2, "selectAll leaves anchor");
        CHECK_EQ(sel.focus, 2, "selectAll leaves focus");

        sel.deselectAll();
        checkSelection(sel, {}, "deselectAll clears");
        CHECK_EQ(sel.anchor(), 2, "deselectAll leaves anchor");
        CHECK_EQ(sel.focus, 2, "deselectAll leaves focus");
    }
    {
        g_context = "selectAll-empty";
        const LayoutModel flat = makeFlatLayout(0);
        SelectionModel sel(flat);
        sel.selectAll();
        checkSelection(sel, {}, "selectAll no-op when empty");
    }

    {
        g_context = "replace";
        SelectionModel sel(layout);
        sel.select(5, false);
        sel.replace(rangeSet(7, 40));
        checkSelection(sel, rangeSet(7, 40), "the host's selection, as it is, past the end too");
        CHECK_EQ(sel.anchor(), 5, "replace leaves anchor");
        CHECK_EQ(sel.focus, 5, "replace leaves focus");
        sel.replace({});
        checkSelection(sel, {}, "an empty one clears");
    }

    // --- Group clicks (G1 = tracks 4..9) ---
    {
        g_context = "group-click";
        const IndexRange g1{4, 10};
        SelectionModel sel(layout);

        sel.clickGroup(g1, false, false);
        checkSelection(sel, rangeSet(4, 9), "regular click selects group");
        CHECK_EQ(sel.anchor(), 4, "anchor at group start");
        CHECK_EQ(sel.focus, 4, "focus at group start");

        sel.clickGroup(g1, true, false);
        checkSelection(sel, {}, "cmd on fully selected group deselects");
        CHECK_EQ(sel.focus, 4, "focus still at group start");

        sel.toggle(6);  // partial selection inside group
        sel.clickGroup(g1, true, false);
        checkSelection(sel, rangeSet(4, 9), "cmd on partial group selects whole");

        sel.select(0, false);  // anchor 0
        sel.clickGroup(g1, false, true);
        checkSelection(sel, rangeSet(0, 9), "shift extends from anchor to group end");
        CHECK_EQ(sel.anchor(), 0, "shift keeps anchor");
        CHECK_EQ(sel.focus, 4, "shift moves focus to group start");

        sel.select(11, false);  // anchor 11 (past group)
        sel.clickGroup(g1, false, true);
        checkSelection(sel, rangeSet(4, 11), "shift extends from group start to anchor");
    }
    {
        g_context = "group-shift-no-anchor";
        SelectionModel sel(layout);
        sel.clickGroup({4, 10}, false, true);
        checkSelection(sel, rangeSet(4, 9), "shift without anchor behaves like regular");
        CHECK_EQ(sel.anchor(), 4, "anchor set by fallback branch");
    }

    // --- Keyboard focus navigation (rows documented in the fixture header) ---
    {
        g_context = "moveFocus-skip-headers";
        SelectionModel sel(layout);

        sel.select(3, false);  // track 3 = row 4
        int64_t row = sel.moveFocusBy(1, false);
        CHECK_EQ(sel.focus, 4, "down from track 3 skips header+subgroup to track 4");
        CHECK_EQ(row, 7, "scroll row is track 4's row");
        checkSelection(sel, singleSet(4), "selection follows focus");

        row = sel.moveFocusBy(-1, false);
        CHECK_EQ(sel.focus, 3, "up from track 4 skips subgroup+header to track 3");
        CHECK_EQ(row, 4, "scroll row is track 3's row");
    }
    {
        g_context = "moveFocus-clamp-top";
        SelectionModel sel(layout);
        sel.select(0, false);  // track 0 = row 1
        int64_t row = sel.moveFocusBy(-1, false);
        CHECK_EQ(sel.focus, 0, "up from first track stays on it");
        CHECK_EQ(row, 1, "scroll row is first track's row");
    }
    {
        g_context = "moveFocus-clamp-bottom";
        SelectionModel sel(layout);
        sel.select(11, false);  // track 11 = row 17
        int64_t row = sel.moveFocusBy(1, false);
        CHECK_EQ(sel.focus, 11, "down from last track stays on it (skips trailing padding)");
        CHECK_EQ(row, 17, "scroll row is last track's row");
    }
    {
        g_context = "moveFocus-extend";
        SelectionModel sel(layout);
        sel.select(4, false);
        sel.moveFocusBy(1, true);
        checkSelection(sel, rangeSet(4, 5), "shift+down extends by one track");
        CHECK_EQ(sel.anchor(), 4, "anchor preserved");
        CHECK_EQ(sel.focus, 5, "focus advanced");
    }
    {
        g_context = "moveFocus-extend-without-anchor";
        const LayoutModel flat = makeFlatLayout(6);
        SelectionModel sel(flat);
        sel.focus = 3;
        sel.moveFocusBy(1, true);
        checkSelection(sel, rangeSet(3, 4), "shift+down with a focus only extends from the focus");
        CHECK_EQ(sel.anchor(), 3, "the focus becomes the anchor");
        CHECK_EQ(sel.focus, 4, "focus advanced");
    }
    {
        g_context = "moveFocus-no-focus";
        SelectionModel sel(layout);
        int64_t row = sel.moveFocusBy(1, false);
        // No focus: navigation starts from row 0 (header), lands on row 1 = track 0
        CHECK_EQ(sel.focus, 0, "first down with no focus lands on track 0");
        CHECK_EQ(row, 1, "scroll row is track 0's row");
    }
    {
        g_context = "moveFocus-empty";
        const LayoutModel flat = makeFlatLayout(0);
        SelectionModel sel(flat);
        int64_t row = sel.moveFocusBy(1, false);
        CHECK_EQ(row, -1, "empty list is a no-op");
        CHECK_EQ(sel.focus, -1, "focus untouched");
    }
    {
        g_context = "moveFocus-flat";
        const LayoutModel flat = makeFlatLayout(5);
        SelectionModel sel(flat);
        sel.select(2, false);
        int64_t row = sel.moveFocusBy(2, false);
        CHECK_EQ(sel.focus, 4, "flat mode moves by rows directly");
        CHECK_EQ(row, 4, "row == playlist index in flat mode");
        row = sel.moveFocusBy(10, false);
        CHECK_EQ(sel.focus, 4, "over-shoot clamps to last track");
        CHECK_EQ(row, 4, "clamped row");
    }

    // --- Multi-row deltas in grouped mode (Page/Home/End use these) ---
    // The delta is in DISPLAY ROWS, not playlist indices, and the landing row
    // may be a header/subgroup/padding row that has to be skipped.
    {
        g_context = "moveFocus-multi-row-down";
        SelectionModel sel(layout);
        sel.select(0, false);  // track 0 = row 1
        int64_t row = sel.moveFocusBy(5, false);
        // row 1 + 5 = row 6 = subgroup @4, skipped forward to row 7 = track 4
        CHECK_EQ(sel.focus, 4, "lands past the subgroup row");
        CHECK_EQ(row, 7, "scroll row is track 4's row");
    }
    {
        g_context = "moveFocus-multi-row-up";
        SelectionModel sel(layout);
        sel.select(4, false);  // track 4 = row 7
        int64_t row = sel.moveFocusBy(-2, false);
        // row 7 - 2 = row 5 = header G1, skipped backward to row 4 = track 3
        CHECK_EQ(sel.focus, 3, "lands before the group header row");
        CHECK_EQ(row, 4, "scroll row is track 3's row");
    }
    {
        g_context = "moveFocus-home";
        SelectionModel sel(layout);
        sel.select(11, false);  // track 11 = row 17
        int64_t row = sel.moveFocusBy(-20, false);
        // Clamps to row 0 (header G0), then searches forward to row 1
        CHECK_EQ(sel.focus, 0, "Home-sized delta reaches the first track");
        CHECK_EQ(row, 1, "scroll row is the first track's row");
        checkSelection(sel, singleSet(0), "selection follows focus to the top");
    }
    {
        g_context = "moveFocus-end";
        SelectionModel sel(layout);
        sel.select(0, false);  // track 0 = row 1
        int64_t row = sel.moveFocusBy(20, false);
        // Clamps to row 19 (trailing padding), then searches back to row 17
        CHECK_EQ(sel.focus, 11, "End-sized delta reaches the last track");
        CHECK_EQ(row, 17, "scroll row is the last track's row");
        checkSelection(sel, singleSet(11), "selection follows focus to the bottom");
    }
    {
        g_context = "moveFocus-multi-row-extend";
        SelectionModel sel(layout);
        sel.select(8, false);  // track 8 = row 12
        sel.moveFocusBy(-5, true);
        // row 12 - 5 = row 7 = track 4
        checkSelection(sel, rangeSet(4, 8), "shift + multi-row up extends to the landing track");
        CHECK_EQ(sel.anchor(), 8, "anchor preserved across a multi-row move");
        CHECK_EQ(sel.focus, 4, "focus at the landing track");
    }

    // --- A press held for the mouse coming up: by the track, whatever its row is by then ---
    {
        g_context = "held-click";
        LayoutModel moving = makeGroupedLayout();
        SelectionModel sel(moving);
        sel.add({0, 6});
        const int64_t rowAtPress = moving.rowForPlaylistIndex(4);

        sel.press(4, track("track 4"));
        sel.holdClickOnPress();
        checkSelection(sel, rangeSet(0, 5), "the selection waits for the mouse");
        CHECK_EQ(sel.pressed(), 4, "the press is held");

        moving.setGroupStarts({0, 2, 4, 10});
        moving.rebuildPaddingCache();
        moving.rebuildSubgroupRowCache();
        CHECK(moving.playlistIndexForRow(rowAtPress) != 4, "its old row is something else now");

        CHECK(sel.commitHeldClick(), "the mouse comes up");
        checkSelection(sel, singleSet(4), "the track that was under it");
        CHECK_EQ(sel.focus, 4, "focus follows, as for a single click");
        CHECK_EQ(sel.anchor(), 4, "and the anchor");
        CHECK(!sel.commitHeldClick(), "and it's held no longer");
        CHECK_EQ(sel.pressed(), 4, "the press is still there for a double-click");
        sel.dropPress();
        CHECK_EQ(sel.pressed(), -1, "until the mouse is done with it");
    }
    {
        g_context = "held-click-dropped";
        SelectionModel sel(layout);
        sel.add({0, 6});
        CHECK(!sel.commitHeldClick(), "nothing held");
        sel.press(4, track("track 4"));
        sel.holdClickOnPress();
        sel.dropHeldClick();
        CHECK(!sel.commitHeldClick(), "a drag began");
        checkSelection(sel, rangeSet(0, 5), "and the selection stays");
        sel.holdClickOnPress();
        sel.dropPress();
        CHECK(!sel.commitHeldClick(), "a new press drops what the last one held");
        sel.holdClickOnPress();
        CHECK(!sel.commitHeldClick(), "and with nothing pressed there's nothing to hold");
    }
    {
        g_context = "held-click-pressed-again";
        SelectionModel sel(layout);
        sel.add({0, 6});
        sel.press(2, nullptr);
        sel.holdClickOnPress();
        sel.press(5, nullptr);
        CHECK(!sel.commitHeldClick(), "the second press doesn't take over the click the first one held");
        checkSelection(sel, rangeSet(0, 5), "so the selection stays");
        CHECK_EQ(sel.pressed(), 5, "the second press is the one that counts");
    }
    {
        g_context = "held-click-gone";
        LayoutModel shrinking = makeGroupedLayout();
        SelectionModel sel(shrinking);
        sel.add({0, 12});
        sel.press(11, track("track 11"));
        sel.holdClickOnPress();
        shrinking.itemCount = 11;
        CHECK(!sel.commitHeldClick(), "nothing at that index any more");
        checkSelection(sel, rangeSet(0, 11), "so nothing changes");
    }
    {
        // A rebuild: the playlist changed, or another came up. The press stays only if its index still has its track.
        g_context = "held-click across a change that kept the track there";
        SelectionModel sel(layout);
        sel.add({0, 6});
        sel.press(4, track("track 4"));
        sel.holdClickOnPress();
        int64_t asked = -1;
        sel.keepPressIfTrackIsAt([&](int64_t index) -> PressedTrackPtr {
            asked = index;
            return track("track 4");  // equal, not the same object
        });
        CHECK_EQ(asked, 4, "it asks what's at the pressed index");
        CHECK_EQ(sel.pressed(), 4, "the same track: kept");
        CHECK(sel.commitHeldClick(), "and the click acts when the mouse comes up");
        checkSelection(sel, singleSet(4), "on that track");
    }
    {
        g_context = "held-click across a change that put another track there";
        SelectionModel sel(layout);
        sel.add({0, 6});
        sel.press(4, track("track 4"));
        sel.holdClickOnPress();
        sel.keepPressIfTrackIsAt([](int64_t) -> PressedTrackPtr { return track("track 3"); });
        CHECK_EQ(sel.pressed(), -1, "another track: the press goes");
        CHECK(!sel.commitHeldClick(), "and the click with it");
        checkSelection(sel, rangeSet(0, 5), "so nothing changes");

        sel.press(4, track("track 4"));
        sel.keepPressIfTrackIsAt([](int64_t) -> PressedTrackPtr { return nullptr; });
        CHECK_EQ(sel.pressed(), -1, "nothing there, or not the list on screen: it goes too");

        sel.press(4, nullptr);
        sel.keepPressIfTrackIsAt([](int64_t) -> PressedTrackPtr { return track("track 4"); });
        CHECK_EQ(sel.pressed(), -1, "a press with no track to know it by doesn't outlast a change");

        sel.keepPressIfTrackIsAt([](int64_t) -> PressedTrackPtr {
            CHECK(false, "nothing pressed: nothing asked");
            return nullptr;
        });
    }

    {
        g_context = "the anchor across an edit that kept its track there";
        SelectionModel sel(layout);
        sel.select(5, false);
        sel.noteAnchorTrack(track("track 5"));
        sel.keepAnchorIfTrackIsAt([](int64_t index) { return track(("track " + std::to_string(index)).c_str()); });
        sel.focus = 9;
        sel.select(7, true);
        checkSelection(sel, rangeSet(5, 7), "extends from the anchor, not the focus");
    }
    {
        g_context = "the anchor across an edit that put another track there";
        SelectionModel sel(layout);
        const auto lose = [&] {
            sel.select(5, false);
            sel.noteAnchorTrack(track("track 5"));
            sel.keepAnchorIfTrackIsAt([](int64_t) { return track("track 6"); });
        };
        lose();
        CHECK_EQ(sel.anchor(), -1, "it goes");
        sel.focus = 2;  // where the edit left it, told after
        sel.select(4, true);
        checkSelection(sel, rangeSet(2, 4), "the next extend starts at the focus");
        sel.select(0, true);
        checkSelection(sel, rangeSet(0, 2), "and the one after from there too");

        lose();
        sel.focus = 1;
        sel.clickGroup({4, 7}, false, true);
        checkSelection(sel, rangeSet(1, 6), "a group's click does as well");

        lose();
        sel.focus = -1;
        sel.select(4, true);
        checkSelection(sel, singleSet(4), "no focus: one track");

        lose();
        sel.setAnchor(-1);  // another playlist
        sel.focus = 2;
        sel.select(4, true);
        checkSelection(sel, singleSet(4), "none in another playlist: one track, as before");
    }

    TEST_MAIN_END();
}
