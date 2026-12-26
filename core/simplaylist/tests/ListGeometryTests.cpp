//
//  ListGeometryTests.cpp
//  foo_simplaylist_mac
//
//  List's rectangles and scroll targets: over fixtures/list-geometry.txt, recorded from the Mac view, and the hit tests, fills and marks the fixture doesn't have.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "ListGeometryCases.h"
#include "FixtureFile.h"
#include "simplaylist/ListGeometry.h"

using namespace jl::simplaylist;
using jl::Rect;

namespace {

struct CoreAnswers : list_cases::Answers {
    list_cases::Case c;
    LayoutModel layout;
    ListMetrics m;

    explicit CoreAnswers(const list_cases::Case &given) : c(given) {
        const RowMetrics rows = rowMetrics(c.settings);
        setRowMetrics(layout, rows);
        layout.setLayout(c.display);
        layout.rebuildPaddingCache();
        layout.rebuildSubgroupRowCache();
        m = {.groupWidth = c.groupWidth, .gutter = c.gutter, .scale = c.scale, .spacingRows = rows.spacingRows};
        m.artSide = configuredArtSide(kDisplayStyleList, rows.headerStyle, c.settings.albumArtSize, rows.rowHeight, c.settings.displaySize, 1);
        const jl::Size content = this->content();
        m.view = {std::max(content.w, list_cases::kViewWidth), std::max(content.h, list_cases::kViewHeight)};
    }
    ListGeometry geometry() const { return ListGeometry(layout, m); }
    jl::Size content() override { return geometry().contentSize(list_cases::kColumnWidths); }
    double coverSide() override { return m.artSide; }
    int coverPixels() override { return geometry().artPixels(); }
    list_cases::GroupAnswer group(int64_t group) override {
        const ListGeometry g = geometry();
        const ArtPlace place = g.artPlace(group);
        return {place.top, place.height, place.artBottom, g.albumGap(group), place.art, g.washBand(group), g.headingLeft(group),
                g.captionBox(place)};
    }
    list_cases::ViewAnswer at(double y) override {
        const auto clamped = [&](double top) { return clampedTop(top, m.view.h, list_cases::kViewHeight); };
        const auto on = [&](double top) { return Rect{0, top, list_cases::kViewWidth, list_cases::kViewHeight}; };
        const ListGeometry g = geometry();
        const double top = clamped(y);
        const Rect visible = on(top), seven = g.rowBox(layout.rowForPlaylistIndex(7));
        ListMetrics colours = m;
        colours.albumColors = true;
        list_cases::ViewAnswer v;
        v.artColumn = g.artRedraw(visible);
        v.artColumnWithColors = ListGeometry(layout, colours).artRedraw(visible);
        const auto wanted = g.artWanted(visible);
        v.wanted = wanted->groups;
        v.visible = wanted->visible;
        if (const auto anchor = g.anchorAt(top)) {
            v.anchored = true;
            v.anchorIndex = (int64_t)anchor->index;
            v.anchorOffset = anchor->offset;
        }
        v.offsetOfSeven = top - seven.y;
        v.centred = clamped(centringTop(seven, visible.h));
        v.revealed = clamped(revealingTop(seven, visible).value_or(top));
        v.applied = clamped(seven.y - 13.5);
        return v;
    }
};

std::string all(const std::vector<Rect> &rects) {
    std::string out;
    for (const Rect &r : rects) out += list_cases::text(r);
    return out;
}
std::string all(const art::ArtColumnOutside &outside) {
    std::string out;
    for (int i = 0; i < outside.count; i++) {
        const art::ArtMarkRect &r = outside.rects[i];
        out += list_cases::text(Rect{r.x, r.y, r.width, r.height});
    }
    return out;
}

#define CHECK_TEXT(got, want, what)                                                     \
    do {                                                                                \
        g_checks++;                                                                     \
        const std::string chk_a = (got), chk_e = (want);                                \
        if (chk_a != chk_e) {                                                           \
            FAIL_AT(__FILE__, __LINE__, "%s: got %s, expected %s", what, chk_a.c_str(), chk_e.c_str()); \
        }                                                                               \
    } while (0)

// Groups of 1, 3, 12, 2, 20, 5 and 1 tracks, header style, the tidy defaults otherwise: rows of 22, headers of 28.
CoreAnswers plain(int64_t style, int64_t spacing = 0) {
    list_cases::Case c;
    c.settings.headerStyle = style;
    c.settings.inlineSpacing = spacing;
    c.settings.headerHeight = 28;
    c.settings.albumArtSize = 64;
    c.groupWidth = 80;
    c.gutter = 16;
    c.display = deriveDisplayLayout(list_cases::groups(44, 0, 44), displayPolicy(c.settings), 0);
    return CoreAnswers(c);
}

void testColumns() {
    g_context = "columns";
    const CoreAnswers a = plain(0);
    const ListGeometry g = a.geometry();
    const std::vector<double> widths = {150, 60.5, 90};
    CHECK_EQ(g.columnAt(widths, 95.9), -1, "the gutter is no column");
    CHECK_EQ(g.columnAt(widths, 96), 0, "a column has its left edge");
    CHECK_EQ(g.columnAt(widths, 246), 1, "and not its right one");
    CHECK_EQ(g.columnAt(widths, 396.4), 2, "the last");
    CHECK_EQ(g.columnAt(widths, 396.5), -1, "past them");
    CHECK_DOUBLE_EQ(g.columnX(widths, 2), 306.5, "where the third starts");
    CHECK_TEXT(list_cases::text(ListGeometry::cellBox({0, 100, 500, 22}, 96, 150, 15.7)), "(100 103 142 15.7)", "a cell's line, on a whole point");
    CHECK_TEXT(list_cases::text(g.rowBox(-1)) + list_cases::text(g.rowBox(100000)), "(0 0 0 0)(0 0 0 0)", "no such row");
    CHECK_TEXT(list_cases::text(g.besideGroups({0, 28, 520, 22})), "(80 28 440 22)", "beside the group column");
    CHECK_TEXT(list_cases::text(g.iconSlot({0, 28, 520, 22})), "(80 28 16 22)", "the gutter");
    CHECK_TEXT(list_cases::text(g.diagnosticBox({0, 28, 520, 22})), "(84 30 432 18)", "a diagnostic's place");
}

void testDraw() {
    g_context = "draw";
    const CoreAnswers a = plain(0), aligned = plain(1);
    const ListGeometry g = a.geometry();
    CHECK(g.rowsIn(-50, 40) == (RowSpan{0, 1}), "above the top counts as the first row");
    CHECK(g.rowsIn(0, 1e6) == (RowSpan{0, a.layout.rowCount() - 1}), "past the end as the last");
    CHECK(g.withOverscan({40, 50}) == (RowSpan{8, std::min<int64_t>(82, a.layout.rowCount() - 1)}), "32 rows ahead each way");
    CHECK(g.withOverscan({3, 5}).first == 0, "none before the first");
    CHECK(g.drawsRow(1, {0, 0, 81, 100}), "a draw past the group column draws rows");
    CHECK(!g.drawsRow(0, {0, 0, 80, 100}), "one inside it none");
    CHECK(aligned.geometry().drawsRow(0, {0, 0, 80, 100}), "but for a heading over the cover");
    CHECK(!aligned.geometry().drawsRow(1, {0, 0, 80, 100}), "and only that");
    const Rect visible{0, 0, 520, 300};
    CHECK_TEXT(all(g.groupColumnFills(g.rowsIn(20, 60), visible, {0, 20, 520, 40})), "(0 20 80 40)", "the column, where it's dirty");
    CHECK_TEXT(all(g.groupColumnFills(g.rowsIn(20, 60), visible, {100, 20, 20, 40})), "", "nothing beside it");
    const double height = a.layout.pixelHeightForGroup(0);
    CHECK_TEXT(all(aligned.geometry().groupColumnFills(aligned.geometry().rowsIn(0, height + 40), visible, {0, 0, 520, height + 40})),
               "(0 28 80 " + list_cases::text(height - 28) + ")(0 " + list_cases::text(height + 28) + " 80 12)", "without the headings in it");
    CHECK(g.detectedGroupsOf(g.rowsIn(0, height + 1)) == (IndexRange{0, 2}), "the groups of these rows");
    const double end = a.layout.totalContentHeight();
    CHECK(g.groupsBetween(-100, 10) == (IndexRange{0, 1}) && g.groupsBetween(end + 1, end + 100) == (IndexRange{6, 7}), "past an end, that end's group");
    CoreAnswers narrow = plain(3);
    CHECK(!narrow.geometry().captionBox(narrow.geometry().artPlace(4)).empty(), "a caption under the cover of a long group");
    narrow.m.groupWidth = 8;
    CHECK(narrow.geometry().captionBox(narrow.geometry().artPlace(4)) == Rect{}, "none in a column as narrow as its margins");
    narrow.m.groupWidth = 0;
    CHECK(narrow.geometry().detectedGroupsOf({0, 10}) == IndexRange{}, "none with no group column");
}

void testHeadings() {
    g_context = "headings";
    const Rect header{0, 200, 520, 34};
    const auto divider = [&](const CoreAnswers &a, int64_t group) {
        const auto line = a.geometry().divider(group, header);
        return line ? list_cases::text(*line) : std::string("none");
    };
    CHECK_TEXT(divider(plain(0), 1), "none", "a heading over the cover has a rule instead");
    CHECK_TEXT(divider(plain(2), 1), "(104 200 408 1)", "Inline has a line between groups");
    CHECK_TEXT(divider(plain(2), 0), "none", "but not over the first");
    CHECK_TEXT(divider(plain(2, 1), 1), "none", "nor where empty rows part them");
    CHECK(!plain(2).geometry().divider(1, {0, 200, 112, 34}) && plain(2).geometry().divider(1, {0, 200, 113, 34})->w == 1, "nor with no room");
    CoreAnswers inset = plain(0, 3);
    CHECK_TEXT(divider(inset, 1), "(104 200 408 1)", "Inset has it in any style");
    CHECK_TEXT(list_cases::text(inset.geometry().headingRow(header)), "(0 206 520 28)", "its heading is under the inset");
    inset.m.scale = 2;
    CHECK_TEXT(divider(inset, 1), "(104 200 408 0.5)", "a device pixel thick");
    CHECK(!plain(2).geometry().headingHasRule() && plain(1).geometry().headingHasRule(), "Inline has no rule after the heading");
    CHECK(plain(3).geometry().headingUnderCover() && !plain(2).geometry().headingUnderCover(), "only Under has it below the cover");
    CHECK_DOUBLE_EQ(plain(0).geometry().subgroupLeft(), 120, "a disc's heading is further in");
}

void testMarks() {
    g_context = "marks";
    CoreAnswers a = plain(0);
    const ListGeometry g = a.geometry();
    const double end = a.layout.totalContentHeight();
    CHECK_TEXT(list_cases::text(g.dropMark(1)) + list_cases::text(g.dropMarkArea(1)), "(80 27 440 3)(0 26 520 5)", "above a row");
    CHECK_TEXT(list_cases::text(g.dropMark(a.layout.rowCount())), "(80 " + list_cases::text(end - 1) + " 440 3)", "under the last");
    CHECK_TEXT(list_cases::text(g.dropMarkArea(-1)), "(0 0 0 0)", "no mark");
    const Rect visible{0, 100, 520, 300};
    const std::string below = list_cases::text(end - 400);
    CHECK_TEXT(all(g.artOutside(visible)), "(0 0 80 100)(0 400 80 " + below + ")", "the column above and below the view");
    CHECK_TEXT(all(g.washOutside(visible)), "(0 0 520 100)(0 400 520 " + below + ")", "the whole width with album colours");
    CHECK_TEXT(all(g.washOutside({5, 5, 0, 0})), "(0 0 520 " + list_cases::text(end) + ")", "all of it while hidden");
    a.m.albumColors = true;
    CHECK_TEXT(all(a.geometry().artOutside(visible)), all(g.washOutside(visible)), "a cover brings its wash");
    CoreAnswers noColumn = a;
    noColumn.m.groupWidth = 0;
    CHECK(noColumn.geometry().artOutside(visible).count == 0, "no group column, no covers and no washes");
    a.m.scale = 1.5;
    CHECK_TEXT(list_cases::text(a.geometry().washRedraw({0, 0.5, 520, 300})), "(0 0 520 300.666666667)", "out to whole pixels");
    CHECK(!g.artWanted({0, 100, 520, 0}), "nothing to ask for while nothing is in view");
    list_cases::Case flat;
    flat.groupWidth = 80;
    flat.display = deriveDisplayLayout(flatLayout(10), displayPolicy(flat.settings), 0);
    const CoreAnswers noGroups(flat);
    CHECK(noGroups.geometry().artOutside(visible).count == 0, "no groups, no covers to mark");
}

void testStyles() {
    g_context = "other styles";
    SimPlaylistSettings s;
    s.displayStyle = kDisplayStyleGrid;
    s.inlineSpacing = 3;
    CHECK_DOUBLE_EQ(rowMetrics(s).albumInset, 0, "the inset is List's alone");
    CHECK_DOUBLE_EQ(configuredArtSide(kDisplayStyleRows, 0, 64, 22, 1, 1), rowsArtSide(1), "Rows' covers go by the display size");
    CHECK_DOUBLE_EQ(configuredArtSide(kDisplayStyleGrid, 0, 64, 22, 1, 2), gridCoverSide(2), "Grid's by the tile size");
    CHECK_DOUBLE_EQ(clampedTop(500, 200, 300), 0, "a short document doesn't scroll");
    CHECK(!revealingTop({}, {0, 50, 10, 10}), "nothing to show");
    const Rect view{0, 50, 10, 10};
    CHECK(!nearestTop({}, view) && !nearestTop({0, 50, 10, 4}, view) && !nearestTop({0, 40, 10, 30}, view), "nothing to show, in view, all over the view");
    CHECK(nearestTop({0, 20, 10, 4}, view) == 20 && nearestTop({0, 48, 10, 4}, view) == 48, "an item above goes to the top");
    CHECK(nearestTop({0, 80, 10, 4}, view) == 74 && nearestTop({0, 58, 10, 4}, view) == 52, "one below to the bottom");
    CHECK(nearestTop({0, 30, 10, 25}, view) == 45 && nearestTop({0, 55, 10, 25}, view) == 55, "of a taller one the nearer end");
    CHECK(revealingTop({0, 0, 10, 4}, {0, 50, 10, 10}) == -3, "an item above the view goes to its middle, before the clamp");
}

void testNotes() {
    g_context = "a long run of notes at the top";
    LayoutModel m;
    m.itemCount = 20;
    std::vector<LayoutNote> notes(200, LayoutNote{3, false, 22});
    m.setNotes(notes);
    m.rebuildPaddingCache();
    m.rebuildSubgroupRowCache();
    const ListGeometry g(m, {});
    const double track = m.yOffsetForRow(m.rowForPlaylistIndex(3));
    for (const double above : {200.0, 4400.0}) {
        const std::optional<ScrollAnchor> anchor = g.anchorAt(track - above);
        CHECK(anchor && anchor->index == 3 && anchor->offset == -above, "the track below them");
    }
    m.setNotes({{20, false, 22}});
    CHECK(!ListGeometry(m, {}).anchorAt(m.totalContentHeight() - 5), "none below a note at the end");
}

}  // namespace

int main() {
    g_context = "fixture";
    fixture::checkLines("list-geometry.txt",
                        list_cases::lines([](const list_cases::Case &c) { return std::make_unique<CoreAnswers>(c); }));
    testColumns();
    testDraw();
    testHeadings();
    testMarks();
    testStyles();
    testNotes();
    TEST_MAIN_END();
}
