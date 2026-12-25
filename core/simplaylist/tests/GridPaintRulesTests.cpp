//
//  GridPaintRulesTests.cpp
//  foo_simplaylist_mac
//
//  What a draw of the Grid style paints: 32 albums of 5 tracks, 3 tiles in a row at 600 points. A row of tiles is 218
//  points: 16, a cover of 160, 6 and a caption of 36. An open album's block is 154: 32, 5 tracks of 22 and 12.
//

#include "GridViewCases.h"
#include "TestHarness.h"
#include "simplaylist/GridPaintRules.h"

using namespace jl::simplaylist;
using grid_cases::text;
using jl::Rect;

namespace {

#define CHECK_RECT(actual, ...)                                                                              \
    do {                                                                                                     \
        g_checks++;                                                                                          \
        const std::string chk_a = text(Rect(actual)), chk_e = text(Rect __VA_ARGS__);                        \
        if (chk_a != chk_e) FAIL_AT(__FILE__, __LINE__, "%s is %s, not %s", #actual, chk_a.c_str(), chk_e.c_str()); \
    } while (0)

#define CHECK_TEXT(actual, expected, what)                                                                   \
    do {                                                                                                     \
        g_checks++;                                                                                          \
        const std::string chk_a = (actual);                                                                  \
        if (chk_a != (expected)) FAIL_AT(__FILE__, __LINE__, "%s: %s, not %s", what, chk_a.c_str(), expected); \
    } while (0)

GridLayout albums(int64_t open = -1, int64_t detectedBegin = 0, int64_t detectedEnd = 32, double width = 600, double heading = 32) {
    auto starts = std::make_shared<std::vector<int64_t>>();
    for (int64_t at = 0; at < 160; at += 5) starts->push_back(at);
    GridInputs in;
    in.itemCount = 160;
    in.groupStarts = std::move(starts);
    in.detectedBegin = detectedBegin;
    in.detectedEnd = detectedEnd;
    in.contentWidth = width;
    in.metrics = {.coverSide = 160, .captionHeight = 36, .coverCaptionGap = 6, .minGap = 16, .margin = 16, .rowHeight = 22,
                  .openHeaderHeight = heading, .openPad = 12};
    in.openGroup = open;
    return GridLayout(std::move(in));
}

const jl::IndexSet kNone;

std::string points(const std::array<jl::Point, 3> &t) {
    std::string out;
    for (const jl::Point &p : t) out += "(" + text(p.x) + " " + text(p.y) + ")";
    return out;
}

std::string rows(const RowSpan &r) { return std::to_string(r.first) + "-" + std::to_string(r.last); }
std::string groups(const GridGroupRange &r) { return std::to_string(r.begin) + "-" + std::to_string(r.end); }

void testShapes() {
    g_context = "shapes";
    const Rect cover{100, 200, 160, 160};
    const Outline estimated = gridTileOutline(cover);
    CHECK_RECT(estimated.line, {100.5, 200.5, 159, 159});
    CHECK_DOUBLE_EQ(estimated.width, 1, "a thin line");
    CHECK_DOUBLE_EQ(estimated.radius, coverRadius(159), "with its own corners");
    const Outline whole = gridSelectionRing(cover, true), part = gridSelectionRing(cover, false);
    CHECK_RECT(whole.line, {96.5, 196.5, 167, 167});
    CHECK_DOUBLE_EQ(whole.width, 3, "a whole album");
    CHECK_DOUBLE_EQ(whole.radius, coverRadius(167), "its corners");
    CHECK_RECT(part.line, {97.5, 197.5, 165, 165});
    CHECK_DOUBLE_EQ(part.width, 1, "a part of one");
    const Outline focus = gridFocusRing(cover);
    CHECK_RECT(focus.line, {101, 201, 158, 158});
    CHECK_DOUBLE_EQ(focus.width, 2, "the focus");
    CHECK_DOUBLE_EQ(focus.radius, coverRadius(158), "its corners");
    CHECK(gridCoverHasSheen(true, 200) && !gridCoverHasSheen(true, 199) && !gridCoverHasSheen(false, 200), "large covers on glass shine");

    const GridBadge badge = gridBadge(cover);
    CHECK_RECT(badge.disc, {106, 330, 24, 24});
    CHECK_TEXT(points(badge.triangle), "(115.0768 336.96)(123.8464 342)(115.0768 347.04)", "points right");
    CHECK(kEchoDiscAlpha == 0.45 && kEchoRingWidth == 2 && kEchoTriangleWidth == 1.5, "the echo's");
    CHECK_DOUBLE_EQ(gridHeadingLeft(16), 24, "the open album's heading after the icons");

    const GridLayout grid = albums(-1, 0, 32, 601);
    CHECK_RECT(gridCover(grid, 1, 1), {221, 16, 160, 160});
    CHECK_RECT(gridCover(grid, 1, 2), {220.5, 16, 160, 160});
}

void testTiles() {
    g_context = "tiles";
    const GridLayout grid = albums();
    const auto tiles = [&](const Rect &dirty, const GridMarks &marks) { return GridDraw(grid, 1, dirty).tiles(marks); };
    const auto plain = tiles({0, 0, 600, 218}, {.selected = kNone, .anyMatch = {}});
    CHECK_EQ(tiles({0, 0, 600, 213}, {.selected = kNone, .anyMatch = {}}).size(), 3, "one row of tiles");
    CHECK(plain[1].group == 1 && plain[1].start == 5 && plain[1].drawsCover && !plain[1].estimated, "the second");
    CHECK_RECT(plain[1].cover, {220, 16, 160, 160});
    CHECK_RECT(*plain[1].caption, {220, 182, 160, 36});
    CHECK(!plain[1].selection && !plain[1].match && plain[1].badge == GridTile::Badge::None, "with no marks");
    CHECK_EQ(tiles({0, 0, 600, 214}, {.selected = kNone, .anyMatch = {}}).size(), 6, "the next one's rings could reach here");
    CHECK_EQ(tiles({0, 223, 600, 10}, {.selected = kNone, .anyMatch = {}}).size(), 3, "five points under the first row");
    CHECK_EQ(tiles({0, 222, 600, 10}, {.selected = kNone, .anyMatch = {}}).size(), 6, "less");

    const auto caption = tiles({220, 190, 10, 4}, {.selected = kNone, .anyMatch = {}, .playing = 5});
    CHECK(!caption[1].drawsCover && caption[1].caption && caption[1].badge == GridTile::Badge::None, "a caption alone");
    CHECK(!caption[0].caption, "not the one beside it");

    g_context = "selection";
    jl::IndexSet selected;
    selected.add({0, 5});
    selected.add({7, 8});
    const auto chosen = tiles({0, 0, 600, 218}, {.selected = selected, .anyMatch = {}});
    CHECK(chosen[0].selection && chosen[0].selection->width == 3, "all of an album");
    CHECK(chosen[1].selection && chosen[1].selection->width == 1, "a track of one");
    CHECK(!chosen[2].selection, "none");
    CHECK(tiles({0, 180, 600, 1}, {.selected = selected, .anyMatch = {}})[0].selection.has_value(), "the ring's last point below the cover");
    CHECK(!tiles({0, 181, 600, 1}, {.selected = selected, .anyMatch = {}})[0].selection, "and past it");

    CHECK(tiles({178, 0, 3, 218}, {.selected = selected, .anyMatch = {}})[0].selection.has_value(), "its last points beside it");
    CHECK(!tiles({181, 0, 3, 218}, {.selected = selected, .anyMatch = {}})[0].selection, "and past them");

    g_context = "find";
    const auto third = [](IndexRange tracks) { return tracks.begin <= 7 && 7 < tracks.end; };
    const auto found = tiles({0, 0, 600, 218}, {.selected = kNone, .anyMatch = third, .currentMatch = 7});
    CHECK(!found[0].match && found[1].match && found[1].currentMatch && found[1].match->width == 4, "the current one's album");
    CHECK_RECT(found[1].match->line, {222, 18, 156, 156});
    const auto beside = tiles({0, 0, 600, 218}, {.selected = kNone, .anyMatch = third, .currentMatch = 12});
    CHECK(beside[1].match && !beside[1].currentMatch && beside[1].match->width == 2 && !beside[2].match, "another's");
    CHECK(!tiles({0, 190, 600, 4}, {.selected = kNone, .anyMatch = third})[1].match, "not with the cover out of the draw");

    g_context = "badges";
    using Badge = GridTile::Badge;
    const auto playing = tiles({0, 0, 600, 218}, {.selected = kNone, .anyMatch = {}, .playing = 6, .echo = 14});
    CHECK(playing[0].badge == Badge::None && playing[1].badge == Badge::Playing && playing[2].badge == Badge::Echo, "each its album's");
    CHECK(tiles({0, 0, 600, 218}, {.selected = kNone, .anyMatch = {}, .playing = 6, .echo = 7})[1].badge == Badge::Playing, "playing wins");
    CHECK(tiles({0, 2100, 600, 218}, {.selected = kNone, .anyMatch = {}, .playing = 160}).back().badge == Badge::None, "a track past the end");

    g_context = "estimated";
    const GridLayout window = albums(-1, 1, 2);
    jl::IndexSet all;
    all.add({0, 160});
    const auto est = GridDraw(window, 1, {0, 0, 600, 218})
                         .tiles({.selected = all, .anyMatch = [](IndexRange) { return true; }, .playing = 0, .echo = 10});
    CHECK(est[0].estimated && !est[1].estimated && est[2].estimated, "all but the second");
    CHECK(est[0].drawsCover && !est[0].caption && est[0].badge == Badge::None && est[2].badge == Badge::None, "an outline alone");
    CHECK(est[0].selection && est[0].match, "and the rings");
}

void testBlock() {
    g_context = "block";
    CHECK(!GridDraw(albums(), 1, {0, 0, 600, 600}).block(), "none open");
    const GridLayout grid = albums(1);
    const auto block = [&](double y, double h) { return GridDraw(grid, 1, {0, y, 600, h}).block(); };
    CHECK(!block(0, 218) && !block(372, 50), "beside it");
    const auto all = block(0, 600);
    CHECK(all && all->group == 1 && all->start == 5, "the album");
    CHECK_RECT(all->box, {0, 218, 600, 154});
    CHECK_RECT(all->fill, {0, 218, 600, 154});
    CHECK_RECT(*all->heading, {0, 218, 600, 32});
    CHECK_TEXT(points(*all->pointer), "(295 222)(300 218)(305 222)", "under the middle of its cover");
    CHECK(rows(all->tracks) == "5-9" && rows(all->ahead) == "5-9", "its tracks");
    const auto inside = block(272, 22);
    CHECK_RECT(inside->fill, {0, 272, 600, 22});
    CHECK(!inside->heading && !inside->pointer && rows(inside->tracks) == "6-6", "one track");
    CHECK(block(249, 1)->heading && !block(250, 1)->heading, "the heading's end");
    CHECK(block(221.5, 1)->pointer && !block(222, 1)->pointer, "the pointer's");
    CHECK(rows(block(271, 2)->tracks) == "5-6", "across an edge");
    const auto pad = block(362, 5);
    CHECK(pad && pad->tracks.last < pad->tracks.first, "under the tracks");

    // One album of all tracks.
    GridInputs in;
    in.itemCount = 160;
    in.groupStarts = std::make_shared<const std::vector<int64_t>>(1, 0);
    in.detectedEnd = 1;
    in.contentWidth = 600;
    in.metrics = grid.metrics();
    in.openGroup = 0;
    const GridLayout one(std::move(in));
    CHECK_TEXT(rows(GridDraw(one, 1, {0, 250 + 50 * 22, 600, 44}).block()->ahead), "18-83", "32 either way");
    CHECK_TEXT(rows(GridDraw(one, 1, {0, 250 + 5 * 22, 600, 22}).block()->ahead), "0-37", "from the first");
}

void testAhead() {
    g_context = "decorations ahead";
    const auto ahead = [](const GridLayout &grid, double y, double h) { return groups(GridDraw(grid, 1, {0, y, 600, h}).albumsAhead()); };
    CHECK_TEXT(ahead(albums(), 436, 218), "3-12", "a row of tiles either way");
    CHECK_TEXT(ahead(albums(-1, 5, 8), 436, 218), "5-8", "detected ones");
    CHECK(GridDraw(albums(-1, 30, 32), 1, {0, 0, 600, 100}).albumsAhead().empty(), "or none");

    CHECK_TEXT(ahead(albums(0, 0, 32, 600, 500), 218 + 250, 10), "0-3", "the first too");
    CHECK_TEXT(ahead(albums(4, 0, 32, 600, 500), 0, 100), "0-6", "not with its heading out of the draw");
    CHECK_TEXT(ahead(albums(4, 0, 32, 600, 500), 436 + 250, 10), "4-6", "from the open one with its heading, however high that is");
}

void testFocus() {
    g_context = "focus";
    const GridLayout grid = albums(1);
    const auto focus = [&](int64_t index, bool onTile, double y, double h) { return GridDraw(grid, 1, {0, y, 600, h}).focus(index, onTile); };
    const auto tile = focus(12, true, 0, 218);
    CHECK(tile.tile && !tile.row, "a tile");
    CHECK_RECT(tile.tile->line, {425, 17, 158, 158});
    CHECK(!focus(12, true, 380, 100).tile, "out of the draw");
    CHECK(focus(0, true, 0, 100).tile && !focus(15, true, 0, 218).tile, "the first of the draw's, and the first past them");
    const auto row = focus(6, false, 0, 600);
    CHECK(row.row && !row.tile, "a track");
    CHECK_RECT(*row.row, {0, 272, 600, 22});
    CHECK(!focus(6, false, 0, 272).row && !focus(6, false, 294, 10).row, "out of it");
    CHECK(!focus(-1, true, 0, 600).tile && !focus(160, true, 0, 9000).tile, "no focus");
}

void testCaret() {
    g_context = "caret";
    CHECK_RECT(gridCaret({.vertical = false, .caret = {0, 250, 600, 0}}, 2), {0, 249, 600, 3});
    CHECK_RECT(gridCaret({.vertical = true, .caret = {198.3, 16, 0, 202}}, 1), {197, 16, 3, 202});
    CHECK_RECT(gridCaret({.vertical = true, .caret = {198.3, 16, 0, 202}}, 2), {197, 16, 3, 202});
    CHECK_RECT(gridCaret({.vertical = true, .caret = {198.8, 16, 0, 202}}, 2), {197.5, 16, 3, 202});
}

void testArt() {
    g_context = "covers";
    const GridLayout grid = albums(1), flat = GridLayout({});
    const Rect visible{0, 1000.3, 600, 300};
    const auto wanted = gridArtWanted(grid, visible, 160, false);
    CHECK(groups(wanted->visible) == "9-18" && groups(wanted->wanted) == "9-18", "half a screen either way");
    CHECK_EQ(wanted->wantedBytes, 9u * 160 * 160 * 4, "their size");
    CHECK_TEXT(groups(gridArtWanted(grid, visible, 1200, false)->wanted), "9-18", "what is in view, whatever its size");
    CHECK_TEXT(groups(gridArtWanted(grid, {0, 230, 600, 100}, 160, true)->wanted), "0-6", "the open album's for its wash");
    CHECK(!gridArtWanted(grid, {}, 160, false), "nothing to say with nothing in view");
    CHECK(gridArtWanted(flat, {}, 160, false) && gridArtWanted(flat, visible, 160, false)->wanted.empty(), "none for tracks alone");

    CHECK_RECT(gridArtRedraw(grid, visible, 1), {0, 1000, 600, 301});
    CHECK_RECT(gridArtRedraw(grid, visible, 2), {0, 1000, 600, 300.5});
    CHECK_RECT(gridArtRedraw(grid, {10.4, 0, 100.4, 50}, 1), {10, 0, 101, 50});
    CHECK(gridArtRedraw(flat, visible, 1).empty(), "no covers");
    const auto outside = gridArtOutside(grid, visible, {620, 2552}, 1);
    CHECK_EQ(outside.size(), 2, "above and below");
    CHECK_RECT(outside[0], {0, 0, 620, 1000});
    CHECK_RECT(outside[1], {0, 1301, 620, 1251});
    CHECK_EQ(gridArtOutside(grid, {0, 0, 600, 300}, {600, 2552}, 1).size(), 1, "nothing above the top");
    CHECK_EQ(gridArtOutside(grid, {0, 2252, 600, 300}, {600, 2552}, 1).size(), 1, "nor below the end");
    CHECK(gridArtOutside(flat, visible, {600, 2552}, 1).empty(), "no covers");
}

void testTracksBetween() {
    g_context = "tracks between";
    const GridLayout grid = albums(1);
    const auto between = [&](double top, double bottom) { return rows(gridTracksBetween(grid, top, bottom)); };
    CHECK_TEXT(between(0, 100), "0-14", "a row of tiles");
    CHECK_TEXT(between(255, 300), "5-7", "open tracks");
    CHECK_TEXT(between(0, 300), "0-14", "both");
    CHECK_TEXT(between(300, 400), "7-29", "from one into the next row's tiles");
    CHECK_TEXT(between(225, 240), "5-5", "in the heading: the next item");
    CHECK_TEXT(between(340, 365), "9-9", "the last track and what is under it");
    CHECK_TEXT(between(230, 250), "5-5", "as far as the first track");
    CHECK_TEXT(rows(gridTracksBetween(albums(0), 255, 300)), "0-2", "of the first album");
    CHECK_TEXT(rows(gridTracksBetween(albums(31), 10 * 218 + 250 + 5 * 22, 5000)), "159-159", "past the last track");
}

}  // namespace

int main() {
    testShapes();
    testTiles();
    testBlock();
    testAhead();
    testFocus();
    testCaret();
    testArt();
    testTracksBetween();
    TEST_MAIN_END();
}
