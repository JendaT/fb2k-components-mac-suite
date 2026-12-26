//
//  TextPlacesTests.cpp
//  foo_simplaylist_mac
//
//  A text is hit where it is painted: TextPlaces.h's answers against the plan's lines, in List and Rows. The Mac's, with its
//  own fonts and pixels, are in Tests/SimPlaylistViewNavigateTests.mm and SimPlaylistViewEditTests.mm.
//

#include "FakePaintSource.h"
#include "simplaylist/TextPlaces.h"

using namespace fake_list;
using BrowserLinks::kArtistLinePlace;
using BrowserLinks::kTitleLinePlace;

namespace {

struct Places : Scene {
    // The plan and the hit tests are to agree, so the view has all its rows on screen.
    Places() { resize(600); }
    void resize(double width) { state.metrics.view = {width, view.layout.totalContentHeight()}; }
    void rows() {
        state.style = view.displayStyle = kDisplayStyleRows;
        state.metrics.groupWidth = 0;
        view.layout.rowHeight = 48;
        resize(600);
    }
    TextPlaces places() { return TextPlaces(view.layout, view.columnList, state, *this); }
    RowPaintPlan all() { return plan({0, 0, state.metrics.view.w, state.metrics.view.h}); }
    PlacedText at(int64_t index, int place) { return places().placed({index, place}); }
};

// Each text of the plan is hit where it is.
void agree(Places &scene) {
    const RowPaintPlan plan = scene.all();
    const TextPlaces places = scene.places();
    int texts = 0;
    for (const PaintRow &row : plan.rows) {
        for (const PaintText &text : row.texts) {
            texts++;
            const PlacedText placed = places.placed({row.index, text.place});
            CHECK(placed.cell == text.line && placed.align == text.align && placed.font == plan.fonts[text.font], "the line painted");
            if (!scene.hasText(row.index, text.place)) {
                CHECK(placed.text.empty() && placed.mark == RowMark::None, "a mark alone is no text");
                continue;
            }
            CHECK(placed.mark == text.mark, "its mark");
            CHECK(placed.text == textBox(text.mark == RowMark::None ? 30 : 40, text.line, text.align), "in it the text");
            const TextCellPlace whole = places.textAt({row.index, text.place});
            CHECK(whole.cell == placed.cell && whole.text == placed.text && whole.align == placed.align &&
                      whole.value == std::to_string(row.index) + "/" + std::to_string(text.place), "and what it says");
            const int64_t column = text.place >= 0 ? text.place : -1;
            const double middle = row.box.y + row.box.h / 2;
            CHECK_EQ(places.columnAt({text.line.x, middle}, row.index), column, "its column, at its beginning");
            CHECK_EQ(places.columnAt({text.line.right() - 0.5, middle}, row.index), column, "and at its end");
        }
    }
    CHECK(texts > 20, "there are texts");
}

void testList() {
    g_context = "List";
    Places scene;
    agree(scene);
    scene.state.metrics.gutter = 16;
    scene.state.playing = 0;
    scene.state.echo = 4;
    scene.empty = {{0, 1}, {4, 0}, {5, 2}};
    scene.view.columnList[1]->alignment = columns::Alignment::Center;
    scene.view.columnList[2]->alignment = columns::Alignment::Right;
    scene.view.columnList[2]->width = 45;
    agree(scene);
    scene.state.metrics.groupWidth = 0;
    agree(scene);

    CHECK_EQ(scene.places().columnAt({15.5, 40}, 0), -1, "the gutter is no column");
    CHECK_EQ(scene.places().columnAt({116, 40}, 0), 1, "the next one begins where one ends");
    CHECK_EQ(scene.places().columnAt({261, 40}, 0), -1, "past the last");
    CHECK(!scene.at(5, 2).cell.empty() && scene.at(5, 2).text.empty(), "an empty text has its line");
    scene.noTexts = {5};
    CHECK(!scene.at(5, 1).cell.empty(), "one that isn't there yet too");
    for (const auto &[index, place] : {std::pair<int64_t, int>{4, 3}, {4, -1}, {4, kTitleLinePlace}, {10, 0}, {-1, 0}}) {
        CHECK(scene.at(index, place).cell.empty(), "no such text");
    }
    CHECK(scene.places().textAt({10, 0}).value.empty(), "with nothing to say");
    scene.asked.clear();
    scene.at(5, 1);
    CHECK(scene.asked == "5", "asked for once, as a draw would");
    scene.view.flat(10);
    scene.noTexts.clear();
    agree(scene);                                            // the first track on the first row
}

void testRows() {
    g_context = "Rows";
    Places scene;
    scene.rows();
    agree(scene);
    scene.state.metrics.gutter = 16;
    scene.state.playing = 4;
    scene.state.echo = 5;
    scene.empty = {{4, kArtistLinePlace}, {5, kTitleLinePlace}, {6, 1}};
    agree(scene);
    CHECK(scene.at(4, kTitleLinePlace).cell.y > scene.at(4, 0).cell.y - 8, "a title alone is in the middle");
    CHECK(scene.at(4, kArtistLinePlace).cell.empty(), "with no line for an artist");
    scene.resize(330);                                       // the last column alone has room
    agree(scene);
    CHECK(scene.at(4, 0).cell.empty() && !scene.at(4, 2).cell.empty(), "no room, no place");
    scene.noTexts = {7};
    CHECK(scene.at(7, kTitleLinePlace).cell.empty() && scene.places().columnAt({300, 0}, 7) == -1, "no texts yet");
    CHECK(scene.at(10, 0).cell.empty() && scene.places().columnAt({300, 0}, 10) == -1, "no such track");
    Places flat;
    flat.view.flat(10);
    flat.rows();
    agree(flat);

    g_context = "Rows with Duration alone";
    scene.view.columnList = {scene.view.columnList[2]};
    scene.noTexts.clear();
    scene.empty = {{2, 0}};
    agree(scene);
    CHECK_DOUBLE_EQ(scene.at(4, 0).cell.w, 30, "as wide as the length");
    CHECK(scene.at(2, 0).cell.empty() && scene.places().columnAt({310, 0}, 2) == -1, "none without one");
    CHECK(scene.at(2, kTitleLinePlace).cell.w > scene.at(4, kTitleLinePlace).cell.w, "and more room for the title");
}

void testHeadings() {
    g_context = "headings";
    Places scene;
    for (const bool rows : {false, true}) {
        if (rows) scene.rows();
        for (const PaintRow &row : scene.all().rows) {
            if (!row.heading) continue;
            const Rect box = scene.places().headingBox(row.heading->group);
            Rect painted = rows ? textBox(50, row.heading->row, jl::Align::Left)
                                : headingPlace({50, 12}, row.heading->row, *row.heading->left, true, 1)->text;
            painted.w = 50;                                  // not as far as it could go
            CHECK(box == painted, "where it is painted");
        }
        CHECK(!scene.places().headingBox(0).empty() && !scene.places().headingBox(1).empty(), "the first and the second");
        for (const int64_t group : {-1, 2, 3}) CHECK(scene.places().headingBox(group).empty(), "not of an estimated group, nor of none");
    }

    Places under;
    under.view.layout.setHeaderDisplayStyle(3);
    under.view.layout.rebuildSubgroupRowCache();
    under.view.layout.rowHeight = 22;
    under.state.metrics.artSide = 40;
    under.state.metrics.groupWidth = 60;
    under.resize(600);
    int captions = 0;
    for (const PaintCover &cover : under.all().covers) {
        const Rect box = under.places().headingBox(cover.group);
        CHECK(box == (cover.caption.empty() ? Rect{} : captionTextBox({50, 12}, cover.caption)), "in the lines under the cover");
        captions += !cover.caption.empty();
    }
    CHECK(captions > 0, "there are some");
    under.rows();
    CHECK(under.places().headingBox(0).empty(), "Rows has none there");
}

void testGrid() {
    g_context = "Grid";
    Places scene;
    scene.state.style = kDisplayStyleGrid;
    CHECK(scene.at(4, 0).cell.empty() && scene.places().columnAt({100, 10}, 4) == -1 && scene.places().headingBox(0).empty(), "has none");
}

}  // namespace

int main() {
    testList();
    testRows();
    testHeadings();
    testGrid();
    TEST_MAIN_END();
}
