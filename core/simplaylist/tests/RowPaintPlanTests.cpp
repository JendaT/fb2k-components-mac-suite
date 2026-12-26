//
//  RowPaintPlanTests.cpp
//  foo_simplaylist_mac
//
//  What a draw paints: which rows, marks, texts and covers are in the plan, in which colours, and what is asked for on the
//  way. Where things are is ListGeometry's, RowsViewModel's and GridDraw's, with tests of their own. The Mac's pixels are in
//  Tests/SimPlaylistViewDrawTests.mm, SimPlaylistViewRowsTests.mm and SimPlaylistViewGridTests.mm.
//

#include "FakePaintSource.h"
#include "simplaylist/GridViewModel.h"
#include "simplaylist/TextPlaces.h"

using namespace fake_list;
using BrowserLinks::kArtistLinePlace;
using BrowserLinks::kHeaderPlace;
using BrowserLinks::kTitleLinePlace;

namespace {

void testList() {
    g_context = "List";
    Scene scene;
    RowPaintPlan plan = scene.plan();
    // Ten tracks and the headings of the two albums that are detected. The empty row and the estimated heading are blank.
    CHECK_EQ(plan.rows.size(), 12, "rows");
    CHECK(scene.asked == "0 1 2 3 4 5 6 7 8 9", "each track's texts, and no decorations");
    CHECK(plan.rows[0].heading && plan.rows[0].heading->group == 0 && plan.rows[0].heading->left && plan.rows[0].heading->rule, "a heading");
    CHECK(!plan.noTracks && !plan.focus && !plan.dropMark && plan.washes.empty() && plan.tiles.empty() && !plan.block, "nothing else");
    CHECK_EQ(plan.columnFills.size(), 1, "the group column's background");
    CHECK_EQ(plan.covers.size(), 2, "covers");
    CHECK(plan.covers[1].group == 1 && plan.covers[1].start == 3 && plan.covers[1].caption.empty() && !plan.covers[1].sheen, "the second's");
    const PaintRow &row = *rowOf(plan, 4);
    CHECK(row.content == (Rect{60, row.box.y, 340, 10}), "beside the covers");
    CHECK_EQ(row.texts.size(), 3, "a text for each column");
    CHECK(row.texts[0].line == ListGeometry::cellBox(row.box, 60, 100, 8) && row.texts[2].line == ListGeometry::cellBox(row.box, 260, 100, 8), "in its cell");
    CHECK(plan.fonts[row.texts[2].font] == faceFont(cellFace(scene.view.columnList[2]->presentation()), 1), "in its column's font");
    CHECK(!row.tint && !row.match && !row.selection && !row.playing && !row.current && !row.icon && !row.struck, "plain");

    scene.empty = {{4, 1}};
    scene.noTexts = {5};
    plan = scene.plan();
    CHECK_EQ(rowOf(plan, 4)->texts.size(), 2, "an empty text isn't painted");
    CHECK(rowOf(plan, 5)->texts.empty() && rowOf(plan, 5)->trouble == PaintRow::Trouble::None, "nor one that isn't there");
    scene.state.diagnostics = true;
    plan = scene.plan();
    CHECK(rowOf(plan, 5)->trouble == PaintRow::Trouble::NoTexts && rowOf(plan, 5)->troubleText == "NIL VALUES idx5", "which the diagnostics tell");
    CHECK(rowOf(plan, 5)->troubleBox == ListGeometry(scene.view.layout, scene.state.metrics).diagnosticBox(rowOf(plan, 5)->box), "in their place");

    plan = scene.plan({0, 85, 400, 10});
    CHECK(plan.rows.size() == 2 && plan.rows[0].index == 3 && plan.rows[1].index == 4, "only the rows the draw meets");
    plan = scene.plan({0, 0, 60, 170});
    CHECK(plan.rows.empty() && scene.asked.empty() && plan.covers.size() == 2, "a draw of the group column has no rows");

    scene.state.glass = true;
    CHECK(scene.plan().columnFills.empty(), "nothing behind them on glass");
    scene.view.flat(0);
    CHECK(scene.plan().noTracks, "no tracks");
}

void testMarks() {
    g_context = "marks";
    Scene scene;
    scene.state.playing = 4;
    scene.state.echo = 5;
    RowPaintPlan plan = scene.plan();
    CHECK(!rowOf(plan, 4)->playing, "the shading is a setting");
    CHECK(rowOf(plan, 4)->texts[0].mark == RowMark::Playing && rowOf(plan, 5)->texts[0].mark == RowMark::Echo, "the marks are not");
    CHECK(rowOf(plan, 4)->texts[1].mark == RowMark::None, "in the first column alone");
    scene.empty = {{4, 0}};
    CHECK(textOf(*rowOf(scene.plan(), 4), 0), "a mark goes without a text too");
    scene.state.shading = true;
    scene.view.selected.add({5, 7});
    plan = scene.plan();
    CHECK(rowOf(plan, 4)->playing == playingFill(false, false), "the playing row");
    CHECK(!rowOf(plan, 5)->playing && rowOf(plan, 5)->selection, "a selected one has the selection instead");
    CHECK(rowOf(plan, 5)->texts[1].ink.role == jl::Role::HighlightText, "and its texts");
    const auto &first = *rowOf(plan, 5)->selection, &second = *rowOf(plan, 6)->selection;
    CHECK(first.rounded.bottom() > first.box.bottom() && second.rounded.y < second.box.y && first.rounded.y >= first.box.y, "the two are joined");

    scene.state.anyMatch = [](IndexRange tracks) { return tracks.begin <= 4 && tracks.end > 4; };
    plan = scene.plan();
    CHECK(rowOf(plan, 4)->match == findFill(false) && !rowOf(plan, 4)->current && !rowOf(plan, 5)->match && !rowOf(plan, 3)->match,
          "a match");
    scene.state.currentMatch = 4;
    plan = scene.plan();
    CHECK(rowOf(plan, 4)->match == findFill(true) && rowOf(plan, 4)->current, "the current one");

    scene.state.queueStyle = 1;
    scene.view.columnList[1]->setPattern("%queue_index%");
    scene.state.dimBrackets = true;
    plan = scene.plan();
    CHECK(rowOf(plan, 2)->texts[0].brackets == dimmedInk(false) && rowOf(plan, 5)->texts[0].brackets == dimmedInk(true), "brackets");
    const bool queue = scene.view.columnList[1]->kind() != scene.view.columnList[0]->kind();
    CHECK(!queue || !rowOf(plan, 2)->texts[1].brackets, "not in the queue's accent colour");
}

void testDecorations() {
    g_context = "decorations";
    Scene scene;
    scene.state.decorations = true;
    scene.state.metrics.gutter = 16;
    scene.looks[4] = {.tint = 0xFF000033, .iconRgba = 0x00FF00FF, .icon = true, .struck = true};
    RowPaintPlan plan = scene.plan({0, 85, 400, 10});
    CHECK(scene.asked == "rows0-13 look3 3 look4 4", "ahead first, then row by row");
    const PaintRow &row = *rowOf(plan, 4);
    CHECK(row.tint == 0xFF000033 && row.struck && row.icon && row.icon->ink == iconInk(0x00FF00FF, false) && row.icon->lineHeight == 8, "all of it");
    CHECK(row.icon->slot == (Rect{60, row.box.y, 16, 10}) && row.texts[0].line.x == ListGeometry::cellBox(row.box, 76, 100, 8).x, "the gutter");
    scene.state.metrics.gutter = 0;
    CHECK(!rowOf(scene.plan(), 4)->icon, "no gutter, no icon");
    scene.view.layout.setHeaderDisplayStyle(3);
    scene.view.layout.rebuildSubgroupRowCache();
    plan = scene.plan();
    CHECK(scene.asked.find("groups0-2") != std::string::npos, "the badges under the covers");
    CHECK(!plan.covers.empty() && plan.rows[0].index == 0, "with no rows of headings");
}

void testHover() {
    g_context = "hover";
    Scene scene;
    scene.links.hover = {LinkKind::Artist, 4, 0, {}};
    RowPaintPlan plan = scene.plan();
    CHECK(rowOf(plan, 4)->texts[0].hovered && !rowOf(plan, 4)->texts[1].hovered && !rowOf(plan, 5)->texts[0].hovered && !plan.hoverPart, "one text");
    scene.links.hoverPart = jl::text::Match{2, 3};
    plan = scene.plan();
    CHECK(plan.hoverPart && plan.hoverPart->at == 2 && plan.hoverPart->length == 3, "a part of it");
    scene.links.hoverPart.reset();
    scene.links.hover = {LinkKind::Album, 3, kHeaderPlace, {}};
    plan = scene.plan();
    for (const PaintRow &row : plan.rows) {
        if (row.heading) CHECK(row.heading->hovered == (row.heading->group == 1), "a heading");
        else CHECK(!row.texts[0].hovered, "no text");
    }
    CHECK(!plan.covers[0].hovered && plan.covers[1].hovered, "nor the caption under another cover");
}

void testFocusAndDrop() {
    g_context = "focus and drop";
    Scene scene;
    scene.view.selected.focus = 4;
    CHECK(!scene.plan().focus, "without the keyboard");
    scene.state.focused = true;
    RowPaintPlan plan = scene.plan();
    CHECK(plan.focus && plan.focus->line == focusRing(rowOf(plan, 4)->content, false).line && plan.focusInk == focusInk(false), "a ring beside the covers");
    scene.view.selected.select(4, false);
    CHECK(scene.plan().focusInk == focusInk(true), "on a selected row");
    CHECK(!scene.plan({0, 100, 400, 60}).focus, "out of the draw");
    scene.state.dragging = true;
    CHECK(!scene.plan().focus, "in a drag");
    scene.state.dragging = false;
    scene.state.dropRow = 3;
    plan = scene.plan();
    CHECK(!plan.focus && plan.dropMark == ListGeometry(scene.view.layout, scene.state.metrics).dropMark(3), "over a drop");
}

void testAlbumColours() {
    g_context = "album colours";
    Scene scene;
    scene.state.metrics.albumColors = true;
    const RowPaintPlan plan = scene.plan();
    CHECK(plan.washes.size() == 2 && plan.washes[1].start == 3 && plan.washes[1].cover == plan.covers[1].box, "a wash around each cover");
    scene.state.metrics.groupWidth = 0;
    CHECK(scene.plan().washes.empty() && scene.plan().covers.empty() && scene.plan().columnFills.empty(), "no group column");
}

void testRows() {
    g_context = "Rows";
    Scene scene;
    scene.state.style = scene.view.displayStyle = kDisplayStyleRows;
    scene.state.metrics.groupWidth = 0;
    scene.view.layout.rowHeight = 48;
    scene.state.metrics.view = {600, scene.view.layout.totalContentHeight()};
    const Rect all{0, 0, 600, scene.view.layout.totalContentHeight()};
    RowPaintPlan plan = scene.plan(all);
    CHECK_EQ(plan.covers.size(), 8, "a cover on each track of a detected album");
    const PaintRow &row = *rowOf(plan, 4);
    CHECK(row.content == row.box && row.texts.size() == 5, "three columns, the title and the artist");
    CHECK(row.texts[3].place == kTitleLinePlace && row.texts[4].place == kArtistLinePlace, "in this order");
    CHECK(plan.fonts[row.texts[3].font] == rowsFont(RowsFace::Title, 1) && plan.fonts[row.texts[4].font] == rowsFont(RowsFace::Artist, 1), "fonts");
    CHECK(plan.rows[0].heading && !plan.rows[0].heading->left && !plan.rows[0].line, "the first heading has no line over it");

    scene.empty = {{4, kArtistLinePlace}, {4, 0}};
    scene.state.playing = 4;
    scene.state.dimBrackets = true;
    scene.links.hover = {LinkKind::Artist, 5, kArtistLinePlace, {}};
    plan = scene.plan(all);
    CHECK(!textOf(*rowOf(plan, 4), kArtistLinePlace) && !textOf(*rowOf(plan, 4), 0), "empty ones");
    CHECK(textOf(*rowOf(plan, 4), kTitleLinePlace)->line.y > textOf(*rowOf(plan, 3), kTitleLinePlace)->line.y + 48, "the title alone in the middle");
    CHECK(textOf(*rowOf(plan, 4), kTitleLinePlace)->mark == RowMark::Playing && textOf(*rowOf(plan, 4), kTitleLinePlace)->brackets, "the title's mark");
    CHECK(!textOf(*rowOf(plan, 5), 0)->brackets, "brackets are dimmed in the title alone");
    CHECK(textOf(*rowOf(plan, 5), kArtistLinePlace)->hovered && !textOf(*rowOf(plan, 5), kTitleLinePlace)->hovered, "the artist's link");

    scene.state.anyMatch = [](IndexRange) { return true; };
    scene.state.currentMatch = 4;
    plan = scene.plan({0, 0, 20, all.h});
    CHECK(scene.asked.empty() && plan.covers.size() == 8 && rowOf(plan, 4)->texts.empty() && rowOf(plan, 4)->match,
          "a draw of the covers has the fills under them and no texts");
    CHECK(rowOf(plan, 4)->current && !rowOf(plan, 5)->current, "and the current match's outline, which starts left of them");
}

void testGrid() {
    g_context = "Grid";
    Scene scene;
    scene.state.style = kDisplayStyleGrid;
    scene.state.metrics.groupWidth = 0;
    scene.state.metrics.albumColors = true;
    scene.state.decorations = true;
    const std::vector<int64_t> starts{0, 3, 8};
    // A row of the model is a track, as Grid's layout has it.
    DisplayLayout display;
    display.itemCount = 10;
    display.groupStarts = starts;
    display.groupHeaders = std::vector<std::string>{"One", "Two", ""};
    display.detectedGroups = {0, 2};
    scene.view.layout.setHeaderDisplayStyle(3);
    scene.view.take(display);
    CHECK_EQ(scene.view.layout.rowCount(), 10, "rows");
    const GridMetrics metrics = gridMetrics(0, 10, 16);
    const auto layout = [&](int64_t open) {
        GridInputs in;
        in.groupStarts = std::make_shared<const std::vector<int64_t>>(starts);
        in.itemCount = 10;
        in.detectedEnd = 2;
        in.openGroup = open;
        in.contentWidth = 400;
        in.metrics = metrics;
        scene.grid.emplace(in);
    };
    layout(1);
    const Rect all{0, 0, 400, scene.grid->totalHeight()};
    RowPaintPlan plan = scene.plan(all);
    CHECK_EQ(plan.tiles.size(), 3, "a tile for each album");
    CHECK(plan.block && plan.blockFill && plan.blockHeading && plan.blockHeading->group == 1, "the open album");
    CHECK(plan.blockWash && plan.blockWash->start == 3 && plan.blockWash->cover.empty() && plan.washes.empty(), "its wash");
    CHECK(plan.rows.size() == 5 && plan.rows[0].index == 3 && plan.rows[4].index == 7, "its tracks alone");
    CHECK(plan.covers.empty(), "the tiles have the covers");
    CHECK(plan.blockHeading->rule && plan.blockHeading->left == gridHeadingLeft(0), "its heading's rule");
    scene.state.glassFinish = true;
    CHECK(scene.plan(all).tileSheen == gridCoverHasSheen(true, gridCoverSide(1)) && !plan.tileSheen, "the covers' sheen");
    scene.state.glassFinish = false;
    CHECK(scene.asked.starts_with("groups0-2 rows3-7 look3 3"), "decorations of the albums, then of the tracks");
    scene.state.focused = true;
    scene.view.selected.focus = 4;
    CHECK(scene.plan(all).focus->line == focusRing(rowOf(plan, 4)->box, false).line, "the focus on a row");
    scene.state.focusOnTile = true;
    scene.view.selected.focus = 0;
    CHECK(scene.plan(all).focus->line == gridFocusRing(plan.tiles[0].cover).line, "or on a tile");
    CHECK(scene.plan(all).focusInk == focusInk(false), "in its colour there");
    scene.state.focused = false;
    CHECK(!scene.plan(all).focus, "and without the keyboard nowhere");
    scene.state.dropRow = 3;
    CHECK(!scene.plan(all).dropMark, "no caret");
    scene.state.caret = {5, 5, 2, 100};
    CHECK(scene.plan(all).dropMark == scene.state.caret, "the caret");
}

void testListRows() {
    g_context = "List's other rows";
    Scene scene;
    DisplayLayout display;
    display.itemCount = 10;
    display.groupStarts = std::vector<int64_t>{0, 3, 8};
    display.groupHeaders = std::vector<std::string>{"One", "Two", ""};
    display.groupPaddingRows = std::vector<int64_t>{1, 0, 0};
    display.subgroupStarts = std::vector<int64_t>{3, 5};
    display.subgroupHeaders = std::vector<std::string>{"Disc 1", ""};
    display.subgroupCountPerGroup = std::vector<int64_t>{0, 2, 0};
    display.detectedGroups = {0, 2};
    scene.view.take(display);
    scene.state.metrics.view.h = scene.view.layout.totalContentHeight();
    const Rect all{0, 0, 400, scene.state.metrics.view.h};
    const ListGeometry geometry(scene.view.layout, scene.state.metrics);
    RowPaintPlan plan = scene.plan(all);
    int discs = 0;
    for (const PaintRow &row : plan.rows) {
        CHECK(!scene.view.layout.isRowPaddingRow(row.row), "an empty row isn't painted");
        if (!row.heading) continue;
        if (row.heading->subgroup < 0) {
            CHECK(row.line == geometry.divider(row.heading->group, row.box), "an album's line");
            continue;
        }
        discs++;
        CHECK(row.heading->subgroup == 0 && row.heading->group == -1 && row.heading->row == row.box, "a disc's heading");
        CHECK(row.heading->left == geometry.subgroupLeft() && row.heading->rule && !row.line, "with its rule");
    }
    CHECK_EQ(discs, 1, "a disc without a name has none");
    CHECK(plan.style == kDisplayStyleList && plan.covers.size() == 2, "covers");
    plan = scene.plan({0, geometry.rowBox(scene.view.layout.rowForPlaylistIndex(8)).y + 2, 400, 5});
    CHECK(plan.covers.empty() && plan.rows.size() == 1, "none for an album that isn't detected");
}

void testListTexts() {
    g_context = "List's texts";
    Scene scene;
    scene.view.columnList[2]->alignment = columns::Alignment::Right;
    scene.state.playing = 3;
    RowPaintPlan plan = scene.plan();
    const PaintRow &row = *rowOf(plan, 3);
    CHECK(row.texts[1].place == 1 && row.texts[2].align == jl::Align::Right && row.texts[0].align == jl::Align::Left, "place and side");
    const auto ink = [&](size_t column, bool marked) {
        return cellInk(cellTone(scene.view.columnList[column]->presentation(), false, marked,
                                queueAccent(scene.view.columnList[column]->kind(), scene.state.queueStyle, true)), false);
    };
    CHECK(row.texts[0].ink == ink(0, true) && row.texts[1].ink == ink(1, false) && row.texts[2].ink == ink(2, false), "inks");
    CHECK(!row.texts[0].brackets, "brackets as the rest");
}

void testRowsMore() {
    g_context = "Rows' marks";
    Scene scene;
    scene.state.style = scene.view.displayStyle = kDisplayStyleRows;
    scene.view.layout.rowHeight = 48;
    scene.state.metrics.groupWidth = 0;
    scene.state.metrics.gutter = 16;
    scene.state.metrics.albumColors = true;
    scene.state.metrics.view = {600, scene.view.layout.totalContentHeight()};
    scene.state.decorations = true;
    scene.state.glassFinish = true;
    scene.state.focused = true;
    scene.looks[4] = {.iconRgba = 0x00FF00FF, .icon = true};
    scene.view.selected.focus = 4;
    const Rect all{0, 0, 600, scene.view.layout.totalContentHeight()};
    const RowsViewModel model(scene.view.layout, {.displaySize = 1, .view = scene.state.metrics.view, .albumColors = true});
    RowPaintPlan plan = scene.plan(all);
    CHECK(scene.asked.starts_with("rows0-"), "decorations ahead");
    CHECK(plan.washes.size() == 2 && plan.washes[1].group == 1 && plan.washes[1].start == 3, "washes of the detected albums");
    for (const PaintRow &row : plan.rows) {
        const int64_t group = scene.view.layout.groupIndexForRow(row.row);
        if (row.heading) CHECK(group < 2 && row.line == model.headingRule(row.box) && !row.heading->rule, "a heading's line");
        else CHECK(row.line == model.albumRule(row.row, false), "an album's line");
    }
    CHECK(rowOf(plan, 9), "to the last row");
    const PaintRow &row = *rowOf(plan, 4);
    CHECK(row.icon && row.icon->lineHeight == 0 && !rowOf(plan, 5)->icon, "an icon");
    CHECK(row.icon && row.icon->font < plan.fonts.size() && plan.fonts[row.icon->font] == rowsIconFont(1), "in its font");
    CHECK(!plan.covers[0].sheen, "no sheen on its small covers");
    CHECK(plan.focus && plan.focus->line == focusRing(row.box, false).line, "the focus");
    scene.state.dropRow = 0;
    scene.state.metrics.albumColors = false;
    plan = scene.plan(all);
    CHECK(plan.dropMark == model.list().dropMark(0) && !plan.focus && plan.washes.empty(), "a drop before the first track");
}

void testGridMore() {
    g_context = "Grid without albums";
    Scene scene;
    scene.view.flat(10);
    scene.state.style = kDisplayStyleGrid;
    scene.state.metrics.groupWidth = 0;
    scene.state.decorations = scene.state.focused = true;
    GridInputs in;
    in.itemCount = 10;
    in.contentWidth = 400;
    in.metrics = gridMetrics(0, 10, 16);
    scene.grid.emplace(in);
    RowPaintPlan plan = scene.plan({0, 0, 400, 1000});
    CHECK(plan.rows.size() == 10 && plan.tiles.empty() && !plan.block && scene.asked.starts_with("rows0-9 look0"), "rows as List's");
    CHECK(plan.rows[9].box == jlRect(scene.grid->itemRectOfIndex(9)) && plan.rows[9].texts.size() == 3, "across the view");
    CHECK(plan.rows[9].texts[0].line.h == 8, "in the middle of the row");
    for (const int64_t focus : {0, 9}) {
        scene.view.selected.focus = focus;
        plan = scene.plan({0, 0, 400, 1000});
        CHECK(plan.focus && plan.focus->line == focusRing(plan.rows[(size_t)focus].box, false).line, "the focus, first and last");
    }
    scene.state.dropRow = 0;
    scene.state.caret = {5, 5, 2, 100};
    plan = scene.plan({0, 0, 400, 1000});
    CHECK(plan.dropMark && !plan.focus, "a drop before the first");
}

const PaintRow *noteRow(const RowPaintPlan &plan, const std::string &words) {
    for (const PaintRow &row : plan.rows) {
        if (row.note && row.note->words == words) return &row;
    }
    return nullptr;
}

void testNotes() {
    g_context = "notes";
    Scene scene;
    const std::vector<ShownNote> notes = {{.id = 1, .words = "one", .style = "quiet", .at = 1},
                                          {.id = 2, .words = "two", .style = "sticky", .at = 3},
                                          {.id = 3, .words = "end", .style = "plain", .at = 10, .lost = true}};
    scene.state.notes = notes;
    scene.state.metrics.gutter = 16;
    scene.state.diagnostics = true;
    scene.view.layout.setNotes({{1, false, 10}, {3, false, 74}, {10, false, 10}});
    RowPaintPlan plan = scene.plan({0, 0, 400, 400});
    const PaintRow *row = noteRow(plan, "one");
    CHECK(row && row->index == -1 && row->box == scene.view.rowBox(scene.view.layout.rowForNote(0)), "in its own row");
    CHECK(row && row->texts.empty() && row->trouble == PaintRow::Trouble::None && !row->heading && !row->selection, "and nothing else there");
    CHECK(row && row->note->left == 80 && row->note->row == row->box, "right of the covers and the gutter");
    CHECK(noteRow(plan, "two") && noteRow(plan, "two")->note->sticky && noteRow(plan, "end") && !noteRow(plan, "end")->note->mark.empty(), "each");
    CHECK(rowOf(plan, 1) && rowOf(plan, 9), "beside the tracks");
    CHECK(scene.asked == "0 1 2 3 4 5 6 7 8 9", "nothing is asked for them");
    CHECK(!noteRow(scene.plan({0, 0, 60, 400}), "one"), "a draw of the group column has none");
    scene.view.selected.add({0, 10});
    CHECK(!noteRow(scene.plan({0, 0, 400, 400}), "one")->selection, "nor are they selected");

    scene.state.style = scene.view.displayStyle = kDisplayStyleRows;
    scene.state.metrics.groupWidth = scene.state.metrics.gutter = 0;
    plan = scene.plan({0, 0, 400, 400});
    row = noteRow(plan, "one");
    CHECK(row && row->note->left == rowsModel(scene.view.layout, scene.state).textLeft() && row->note->left > 40 && row->box == scene.view.rowBox(scene.view.layout.rowForNote(0)), "Rows: right of the covers");
    CHECK(noteRow(plan, "two") && noteRow(plan, "end"), "all of them");
    CHECK(!noteRow(scene.plan({0, 0, 40, 400}), "one"), "a draw of the covers alone has none");

    scene.state.style = scene.view.displayStyle = kDisplayStyleList;
    const std::vector<ShownNote> over = {{.id = 4, .words = "over", .style = "sticky", .at = 4, .over = true},
                                         {.id = 5, .words = "far", .style = "sticky", .at = 9, .over = true}};
    scene.state.notesOver = over;
    scene.state.visibleWidth = 300;
    scene.state.metrics.view.h = 1000;
    for (const DisplayStyle style : {kDisplayStyleList, kDisplayStyleRows}) {
        scene.state.style = scene.view.displayStyle = style;
        const Rect track = scene.view.rowBox(scene.view.layout.rowForPlaylistIndex(4));
        plan = scene.plan({0, track.y, 400, 5});
        CHECK(plan.notesOver.size() == 1 && plan.notesOver[0].words == "over", "those that the draw meets");
        CHECK(!plan.notesOver.empty() && plan.notesOver[0].sticky->sheet[1] == (jl::Point{248, track.y + 2}), "from its track down, at the right of what is seen");
        CHECK(!noteRow(plan, "over") && rowOf(plan, 4), "with no row, over one");
    }
    scene.state.style = scene.view.displayStyle = kDisplayStyleList;
    scene.state.notesOver = {};

    scene.view.flat(0);
    CHECK(noteRow(scene.plan(), "one") && !scene.plan().noTracks, "an emptied list shows its notes");
    scene.view.layout.setNotes({});
    CHECK(scene.plan().noTracks, "and says it's empty without them");
}

}  // namespace

int main() {
    testList();
    testMarks();
    testDecorations();
    testHover();
    testFocusAndDrop();
    testAlbumColours();
    testRows();
    testGrid();
    testListRows();
    testListTexts();
    testRowsMore();
    testGridMore();
    testNotes();
    TEST_MAIN_END();
}
