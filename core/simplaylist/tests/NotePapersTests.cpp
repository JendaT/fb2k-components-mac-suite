//
//  NotePapersTests.cpp
//  foo_simplaylist_mac
//
//  Where the sticky notes of a list lie, and what a press on one does. NoteLookTests.cpp has a paper's own geometry.
//

#include "TestHarness.h"
#include "simplaylist/NotePapers.h"

#include <vector>

using namespace jl::simplaylist;
using jl::Point;
using jl::Rect;

namespace {

constexpr double kLine = 16;

// Ten tracks, 22 high, with no groups, 400 points wide.
struct Scene {
    LayoutModel layout;
    PaintState state;
    std::vector<ShownNote> rows, over;

    Scene(std::vector<ShownNote> inRows, std::vector<ShownNote> overTracks) : rows(std::move(inRows)), over(std::move(overTracks)) {
        DisplayLayout display;
        display.itemCount = 10;
        layout.rowHeight = 22;
        layout.setLayout(display);
        state.metrics.view = {400, 600};
        state.visibleWidth = 400;
        place();
    }
    void place() {
        std::vector<LayoutNote> places;
        for (const ShownNote &note : rows) places.push_back({note.at, note.underHeader, noteHeight(note, state.style, 22, 1, kLine)});
        layout.setNotes(places);
        state.notes = rows;
        state.notesOver = over;
    }
    NotePapers papers() const { return NotePapers(layout, state, kLine); }
    Rect box(uint64_t id) const { return papers().of(id)->box; }
};

ShownNote sticky(uint64_t id, int64_t at, NoteLook look = {}, bool over = false) {
    return {.id = id, .words = "n", .style = "sticky", .at = at, .over = over, .look = look};
}

void testPlaces() {
    g_context = "places";
    const Scene scene({sticky(1, 2), {.id = 2, .words = "p", .style = "plain", .at = 3}},
                      {sticky(3, 5, {}, true), sticky(4, 5, {.collapsed = true}, true), sticky(5, 6, {.collapsed = true}, true)});
    const NotePapers papers = scene.papers();
    CHECK(scene.box(1) == (Rect{4, 49, 250, 48}), "in its row");
    CHECK(papers.of(2) && papers.of(2)->box.empty() && papers.of(2)->partAt({10, 100}) == NotePart::Beside, "another style has no paper");
    CHECK(!papers.of(9), "nor a note that isn't here");
    const double track = scene.layout.yOffsetForRow(scene.layout.rowForPlaylistIndex(5));
    CHECK(papers.over(0) == (Rect{98, track + 2, 250, 48}) && scene.box(3) == papers.over(0), "over its track");
    CHECK(papers.over(1).x == 292 && papers.over(2).x == 322, "each beside the one before it over the same track");
    const Rect tag = papers.over(1);
    CHECK(papers.overTrackAt(tag.centre())->id == 4, "the last is on top");
    CHECK(papers.overTrackAt({100, track + 5})->id == 3 && !papers.overTrackAt({97, track + 5}), "and beside it the track");
    CHECK(!papers.overTrackAt(scene.box(1).centre()), "one with a row is over none");
    Scene narrow({}, {sticky(3, 5, {}, true)});
    narrow.state.visibleWidth = 200;
    CHECK(narrow.papers().over(0).right() == 148, "in the part that is seen");
}

void testCorner() {
    g_context = "the corner";
    Scene scene({sticky(1, 2)}, {sticky(3, 5, {}, true)});
    NotePress press;
    const Rect paper = scene.box(1);
    const Point corner{paper.right() - 4, paper.bottom() - 4};
    press.begin(scene.papers(), 1, corner, 1);
    CHECK(press.onCorner(), "it is on it");
    CHECK(!press.drag(scene.papers(), corner, kLine) && !press.drag(scene.papers(), {corner.x + 2, corner.y + 7}, kLine), "a little is nothing");
    CHECK(press.drag(scene.papers(), {corner.x + 2, corner.y + 33}, kLine) == (NoteLook{4, 250}), "the height goes by lines");
    const auto look = press.drag(scene.papers(), {corner.x - 50, corner.y + 33}, kLine);
    CHECK(look == (NoteLook{4, 200}), "the width with the mouse");
    scene.rows[0].look = *look;
    scene.place();
    CHECK(press.drag(scene.papers(), {-900, -900}, kLine) == (NoteLook{1, 80}), "no smaller than this");
    const NotePress::Outcome outcome = press.end(scene.papers(), {0, 0}, 1);
    CHECK(outcome.look == look && !outcome.edits, "saved as it is shown");
    CHECK(!press.onCorner() && !press.drag(scene.papers(), {-900, -900}, kLine), "and over");
    press.begin(scene.papers(), 1, {scene.box(1).right() - 4, scene.box(1).bottom() - 4}, 1);
    CHECK(!press.end(scene.papers(), corner, 1).look, "a click there does nothing");

    const Rect over = scene.box(3);
    press.begin(scene.papers(), 3, {over.x + 4, over.bottom() - 4}, 1);
    CHECK(press.drag(scene.papers(), {over.x + 44, over.bottom() - 4}, kLine) == (NoteLook{2, 210}), "over a track the left edge goes");

    Scene narrow({sticky(1, 2, {2, 600})}, {});
    const Rect cut = narrow.box(1);
    press.begin(narrow.papers(), 1, {cut.right() - 4, cut.bottom() - 4}, 1);
    CHECK(press.drag(narrow.papers(), {cut.right() - 14, cut.bottom() - 4}, kLine) == (NoteLook{2, 381}), "from the width it is drawn at");
}

void testClicks() {
    g_context = "clicks";
    Scene scene({sticky(1, 2), {.id = 2, .words = "p", .style = "plain", .at = 3}}, {});
    NotePress press;
    const auto click = [&](uint64_t id, Point down, Point up, int clicks) {
        press.begin(scene.papers(), id, down, clicks);
        return press.end(scene.papers(), up, clicks);
    };
    const Rect paper = scene.box(1);
    const Point button{paper.right() - 8, paper.y + 8}, body{paper.x + 20, paper.y + 20};
    CHECK(!click(1, body, body, 1).look && !click(1, body, body, 1).edits, "one on the paper does nothing");
    CHECK(click(1, body, body, 2).edits, "two open it");
    CHECK(click(2, {10, 110}, {10, 110}, 2).edits, "as with any style");
    CHECK(!click(1, button, body, 1).look, "let go off the button");
    const NotePress::Outcome folds = click(1, button, button, 1);
    CHECK(folds.look == (NoteLook{.collapsed = true}) && !folds.edits, "the button folds it away");
    scene.rows[0].look = *folds.look;
    scene.place();
    const Point middle = scene.box(1).centre();
    CHECK(!click(1, middle, middle, 2).edits && !click(1, middle, middle, 2).look, "the second click of that double-click opens nothing");
    CHECK(click(1, middle, middle, 1).look == NoteLook{}, "a click brings it back");
    CHECK(click(1, middle, middle, 2).edits, "and the second one there opens it");
    const NotePress::Outcome gone = click(7, middle, middle, 2);
    CHECK(!gone.look && !gone.edits, "a note that is gone");
}

}  // namespace

int main() {
    testPlaces();
    testCorner();
    testClicks();
    TEST_MAIN_END();
}
