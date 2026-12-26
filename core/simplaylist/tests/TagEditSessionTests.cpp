//
//  TagEditSessionTests.cpp
//  foo_simplaylist_mac
//
//  Which text a press may edit and where its field goes. The wait is LinkSessionTests.cpp's, the Mac's field
//  Tests/SimPlaylistPanelInputTests.mm's.
//

#include "FakeListView.h"

using namespace fake_list;
using BrowserLinks::kArtistLinePlace;
using BrowserLinks::kTitleLinePlace;

namespace {

View listView() {
    View view;
    view.columnList = {column("builtin.title", "%title%"), column("builtin.duration", "%length%"), column("builtin.genre", "[%genre%]")};
    view.texts[{4, 0}] = "a title";
    view.texts[{4, 1}] = "3:21";
    view.texts[{4, 2}] = "?";
    return view;
}

void testPlaces() {
    g_context = "places";
    const View view = listView();
    const auto at = [&](double x, int64_t index = 4) { return TagEditSession::placeAt(view, view.inRow(index, x)); };
    CHECK(at(41) == (TextPlace{4, 0}), "on the text");
    CHECK(!at(43), "past it");
    CHECK(!at(110), "a length is no tag");
    CHECK(at(223) == (TextPlace{4, 2}) && !at(225), "a short text is hit over 24 points");
    CHECK(!at(10, 5), "no text, no place in List");
    CHECK(!at(350), "past the columns");
    CHECK(!TagEditSession::placeAt(view, view.inHeading(1, 10)) && !TagEditSession::placeAt(view, {10, -1}) &&
              !TagEditSession::placeAt(view, {400, 60}), "no track");

    CHECK(at(223.5) && !at(224.5), "24 points and no more");
    View first = listView();
    first.flat(5);
    first.texts[{0, 0}] = "a title";
    CHECK(TagEditSession::placeAt(first, {0, 0}) == (TextPlace{0, 0}), "the first track, from its corner on");

    View rows = listView();
    rows.displayStyle = kDisplayStyleRows;
    rows.texts[{4, kTitleLinePlace}] = "title";
    rows.texts[{4, kArtistLinePlace}] = "artist";
    const double top = rows.inRow(4, 0).y - 5;
    CHECK(TagEditSession::placeAt(rows, {10, top + 2}) == (TextPlace{4, kTitleLinePlace}), "the title");
    CHECK(TagEditSession::placeAt(rows, {10, top + 7}) == (TextPlace{4, kArtistLinePlace}), "the artist");
    CHECK(!TagEditSession::placeAt(rows, {60, top + 2}), "beside them");
    CHECK(TagEditSession::placeAt(rows, {290, rows.inRow(5, 0).y}) == (TextPlace{5, 0}), "a column without a text, all over");
    CHECK(!TagEditSession::placeAt(rows, {10, rows.inRow(5, 0).y}), "but not a line without one");
    rows.displayStyle = kDisplayStyleGrid;
    CHECK(!TagEditSession::placeAt(rows, {10, top + 2}), "Grid edits none");

    const auto column = TagEditSession::columnOf(rows, {4, kArtistLinePlace});
    CHECK(column && column->id == "builtin.artist" && column->pattern == "[%artist%]", "the artist's column");
    CHECK(!TagEditSession::columnOf(rows, {4, 3}) && !TagEditSession::columnOf(rows, {}), "no column");
}

void testPress() {
    g_context = "press";
    View view = listView();
    TagEditSession edit;
    const Point at = view.inRow(4, 10);
    edit.press(view, at, 0, false);
    CHECK(edit.pressed && !edit.wasOnlySelected, "not selected");
    view.selected.select(4, false);
    edit.press(view, at, jl::ModAlt, false);
    CHECK(edit.wasOnlySelected && edit.pressModifiers == jl::ModAlt, "the one selected");
    edit.press(view, at, 0, true);
    CHECK(!edit.wasOnlySelected, "the press brings the focus");
    view.selected.toggle(5);
    edit.press(view, at, 0, false);
    CHECK(!edit.wasOnlySelected, "one of two");
    edit.dropPressed();
    CHECK(!edit.pressed, "let go");
    view.selected.select(4, false);
    edit.press(view, at, 0, false);
    edit.dropPressed();
    CHECK(!edit.wasOnlySelected, "with what it found");
}

void testAsked() {
    g_context = "asked";
    const View view = listView();
    TagEditSession edit;
    edit.waitBegins(view, {4, 0});
    CHECK(edit.asked == (TextPlace{4, 0}) && edit.track && edit.track->same(Track(4)), "the text and its track");
    edit.preparing = true;
    const uint64_t serial = edit.serial;
    edit.dropAsked();
    CHECK(!edit.asked && !edit.track && !edit.preparing, "all of it dropped");
    CHECK(edit.serial != serial, "and an answer to it comes too late");
}

void testFrame() {
    g_context = "frame";
    View view = listView();
    TagEditSession edit;
    edit.opened({4, 0});
    const double top = view.inRow(4, 0).y - 5;
    auto frame = edit.frame(view, {});
    CHECK(frame == (Rect{-3, top, 106, 10}), "a margin around the cell, inside the row");
    view.texts.clear();
    view.columnList.clear();
    view.groupWidth = 20;
    frame = edit.frame(view, {-3, 0, 106, 10});
    CHECK(frame && frame->x == 17, "it follows the cell");

    struct NoCells : View {
        TextCellPlace textAt(const TextPlace &) const override { return {}; }
    } blank;
    edit.offsetInRow = 1;
    CHECK(edit.frame(blank, {5, 0, 50, 8}) == (Rect{5, top + 1, 50, 8}), "without a cell it keeps its place in the row");
    blank.flat(3);
    CHECK(!edit.frame(blank, {5, 0, 50, 8}), "the row is gone");
    edit.closed();
    CHECK(!edit.open(), "closed");

    struct Lines : View {                                    // of 10, in the middle of taller rows
        TextCellPlace textAt(const TextPlace &place) const override {
            TextCellPlace out = View::textAt(place);
            out.cell.y += 10;
            return out;
        }
    } tall;
    tall.columnList = {column("builtin.title", "%title%")};
    tall.flat(5);
    tall.layout.rowHeight = 30;
    edit.opened({0, 0});
    CHECK(edit.frame(tall, {}) == (Rect{-3, 8, 106, 14}), "the margins, on the first row");
    edit.opened({2, 0});
    CHECK(edit.frame(tall, {}) == (Rect{-3, 68, 106, 14}) && edit.offsetInRow == 8, "and its place in the row is kept");
}

void testColumns() {
    g_context = "columns";
    const auto a = column("a", "%a%"), b = column("b", "%b%");
    auto wide = column("a", "%a%");
    wide->width = 300;
    CHECK(sameTexts({a, b}, {wide, b}), "whatever their widths");
    CHECK(!sameTexts({a, b}, {b, a}) && !sameTexts({a, b}, {a}) && !sameTexts({a}, {column("a", "%b%")}), "other ones");
}

}  // namespace

int main() {
    testPlaces();
    testPress();
    testAsked();
    testFrame();
    testColumns();
    TEST_MAIN_END();
}
