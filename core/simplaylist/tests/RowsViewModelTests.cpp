//
//  RowsViewModelTests.cpp
//  foo_simplaylist_mac
//
//  The Rows style: over fixtures/rows-view.txt, recorded from the Mac view, and
//  the texts' heights, fonts and colours, and the rules between albums, which the fixture doesn't have.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "RowsViewCases.h"
#include "FixtureFile.h"
#include "simplaylist/RowsViewModel.h"

using namespace jl::simplaylist;
using jl::Rect;

namespace {

LayoutModel layoutOf(const SimPlaylistSettings &styled, const DisplayLayout &display) {
    LayoutModel layout;
    setRowMetrics(layout, rowMetrics(styled));
    layout.setLayout(display);
    layout.rebuildPaddingCache();
    layout.rebuildSubgroupRowCache();
    return layout;
}

std::vector<Rect> rectsOf(const art::ArtColumnOutside &outside) {
    std::vector<Rect> out;
    for (int i = 0; i < outside.count; i++) {
        const art::ArtMarkRect &r = outside.rects[i];
        out.push_back({r.x, r.y, r.width, r.height});
    }
    return out;
}

struct CoreAnswers : rows_cases::Answers {
    rows_cases::Case c;
    LayoutModel layout;

    explicit CoreAnswers(const rows_cases::Case &given) : c(given), layout(layoutOf(c.settings, c.display)) {}
    jl::Size size() const { return {c.width, std::max(layout.totalContentHeight(), rows_cases::kViewHeight)}; }
    RowsViewModel model(bool colours = false) const { return RowsViewModel(layout, {c.settings.displaySize, size(), c.scale, colours}); }
    RowsTrack track(int64_t index) const { return tracks().place(row(index), true); }
    RowsTracks tracks() const { return RowsTracks(model().textLeft(), c.width, c.icons, c.columns, 0, {15, 13, 14}); }
    Rect row(int64_t index) const { return model().list().rowBox(layout.rowForPlaylistIndex(index)); }

    double contentHeight() override { return size().h; }
    int coverPixels() override { return art::artDecodePixels(model().artSide(), c.scale); }
    rows_cases::Across title(int64_t index) override {
        const Rect line = track(index).title;
        return {line.x, line.w};
    }
    rows_cases::Across column(int64_t index, size_t column) override {
        for (const auto &cell : track(index).columns) {
            if (cell.column == column) return {cell.line.x, cell.line.w};
        }
        return {};
    }
    int64_t columnAt(int64_t index, double x) override { return tracks().columnAt(row(index), x); }
    rows_cases::GroupAnswer group(int64_t group) override {
        rows_cases::GroupAnswer a;
        const RowsViewModel m = model(true);
        if (m.hasHeading(group)) a.headingLeft = m.headingLine(m.list().rowBox(layout.rowForGroupHeader(group)), 14).x;
        if (const auto wash = m.wash(group)) {
            a.wash = wash->band;
            a.washCover = wash->cover;
        }
        return a;
    }
    rows_cases::DrawAnswer at(double y) override {
        rows_cases::DrawAnswer d;
        const RowsViewModel m = model(), coloured = model(true);
        const Rect visible{0, clampedTop(y, size().h, rows_cases::kViewHeight), c.width, rows_cases::kViewHeight};
        const auto draw = [&](const Rect &dirty, bool everything) {
            const RowSpan rows = m.list().rowsIn(dirty.y, dirty.bottom());
            int64_t texts = 0;
            for (int64_t r = rows.first; r <= rows.last; r++) {
                const int64_t index = layout.playlistIndexForRow(r);
                if (index < 0) continue;
                if (!m.onlyCovers(dirty) && texts++ == 0 && everything) d.firstText = index;
                if (everything && layout.isGroupDetected(layout.groupIndexForRow(r)) && m.grouped()) {
                    d.covers.push_back(m.coverBox(m.list().rowBox(r)));
                }
            }
            return texts;
        };
        d.texts = draw(visible, true);
        const RowSpan ahead = m.list().withOverscan(m.list().rowsIn(visible.y, visible.bottom()));
        d.prepared = {(size_t)ahead.first, (size_t)ahead.last + 1};
        d.redraw = m.artRedraw(visible);
        if (!d.redraw.empty()) d.textsBesideCovers = draw(d.redraw, false);
        const auto wanted = m.artWanted(visible);
        d.wanted = wanted->groups;
        d.visible = wanted->visible;
        d.outside = rectsOf(m.artOutside(visible));
        d.redrawWithColors = coloured.artRedraw(visible);
        d.outsideWithColors = rectsOf(coloured.artOutside(visible));
        return d;
    }
};

using list_cases::text;

#define CHECK_RECT(actual, ...)                                                                              \
    do {                                                                                                     \
        g_checks++;                                                                                          \
        const std::string chk_a = text(Rect(actual)), chk_e = text(Rect __VA_ARGS__);                        \
        if (chk_a != chk_e) FAIL_AT(__FILE__, __LINE__, "%s is %s, not %s", #actual, chk_a.c_str(), chk_e.c_str()); \
    } while (0)

columns::ColumnPtr column(const char *pattern, double width, columns::Alignment alignment = columns::Alignment::Left) {
    return std::make_shared<columns::Column>("C", pattern, width, alignment);
}
columns::ColumnPtr builtin(const char *id) {
    auto out = column("%x%", 60);
    out->setId(id);
    return out;
}

void testFontsAndInks() {
    g_context = "fonts and inks";
    CHECK(rowsFont(RowsFace::Title, 1) == (jl::Font{.size = 13, .weight = 500}), "the title: the row's size, medium");
    CHECK(rowsFont(RowsFace::Artist, 1) == (jl::Font{.size = 12, .weight = 400}), "the artist: a point smaller");
    CHECK(rowsFont(RowsFace::Digits, 1) == (jl::Font{.size = 13, .weight = 400, .fixedDigits = true}), "digits: the row's size");
    CHECK(rowsIconFont(1) == (jl::Font{.size = 13, .weight = 400}), "an icon: the row's font");
    CHECK(rowsFont(RowsFace::Artist, 0).size == jl::ui::rowFontSize(jl::ui::SizeVariant::Compact) - 1, "by the display size");
    CHECK(rowsFont(RowsFace::Artist, 2).size == jl::ui::rowFontSize(jl::ui::SizeVariant::Large) - 1, "large too");

    using columns::Alignment;
    using columns::Presentation;
    for (const Presentation p : {Presentation::Duration, Presentation::Number, Presentation::SampleRate}) {
        CHECK(rowsColumnFace(p, Alignment::Left) == RowsFace::Digits, "lengths, numbers and rates in digits");
    }
    for (const Presentation p : {Presentation::Default, Presentation::Title, Presentation::Credit, Presentation::Metadata,
                                 Presentation::MusicalKey}) {
        CHECK(rowsColumnFace(p, Alignment::Left) == RowsFace::Artist, "others as the artist");
        CHECK(rowsColumnFace(p, Alignment::Center) == RowsFace::Artist, "centred too");
        CHECK(rowsColumnFace(p, Alignment::Right) == RowsFace::Digits, "but on the right in digits");
    }

    const Ink plain{}, selected{jl::Role::HighlightText, {}, 0};
    CHECK(rowsInk(RowsFace::Title, false) == plain, "the title in the text's colour");
    CHECK(rowsInk(RowsFace::Artist, false) == kSupportingInk && rowsInk(RowsFace::Digits, false) == kSupportingInk, "the rest quieter");
    for (const RowsFace face : {RowsFace::Title, RowsFace::Artist, RowsFace::Digits}) {
        CHECK(rowsInk(face, true) == selected, "all the selection's on a selected row");
    }
    CHECK_DOUBLE_EQ(RowsLineHeights({1, 2, 3}).of(RowsFace::Title), 1, "a title's height");
    CHECK_DOUBLE_EQ(RowsLineHeights({1, 2, 3}).of(RowsFace::Artist), 2, "an artist's");
    CHECK_DOUBLE_EQ(RowsLineHeights({1, 2, 3}).of(RowsFace::Digits), 3, "and digits'");
}

void testMarks() {
    g_context = "marks";
    CHECK(rowMark(4, 4, 7) == RowMark::Playing, "the playing row");
    CHECK(rowMark(7, 4, 7) == RowMark::Echo, "its echo");
    CHECK(rowMark(4, 4, 4) == RowMark::Playing, "playing wins");
    CHECK(rowMark(5, 4, 7) == RowMark::None, "another");
    CHECK(rowMark(0, 0, -1) == RowMark::Playing, "the first track");
    CHECK(rowMark(-1, -1, -1) == RowMark::None, "no row and nothing playing");
    CHECK(markText(RowMark::Playing) == std::string("\xE2\x96\xB6 "), "a full triangle and a space");
    CHECK(markText(RowMark::Echo) == std::string("\xE2\x96\xB7 "), "an outlined one");
    CHECK(markText(RowMark::None) == std::string(), "nothing");
}

void testColumns() {
    g_context = "columns";
    const columns::Columns shown = {column("%a%", 60), column("__queue_position__", 60, columns::Alignment::Center),
                                    column("%b%", 60, columns::Alignment::Right)};
    const auto of = [&](int64_t queueStyle) { return RowsTracks(56, 500, false, shown, queueStyle, {}); };
    const auto plain = of(0), accented = of(1);
    CHECK_EQ(plain.columns().size(), 3, "one each");
    CHECK(plain.columns()[0].align == jl::Align::Left && plain.columns()[1].align == jl::Align::Centre &&
              plain.columns()[2].align == jl::Align::Right,
          "aligned as set");
    CHECK(plain.columns()[0].face == RowsFace::Artist && plain.columns()[2].face == RowsFace::Digits, "in their faces");
    CHECK(!plain.columns()[1].accent, "the queue's position as any other");
    CHECK(accented.columns()[1].accent && !accented.columns()[0].accent && !accented.columns()[2].accent,
          "or in the accent colour, alone");
    CHECK(!plain.sizedToText(), "slots of their widths");
    CHECK_EQ(plain.columnsShown(), 3, "all shown");
    CHECK_EQ(RowsTracks(56, 300, false, shown, 0, {}).columnsShown(), 1, "one with no more room");
    CHECK_EQ(RowsTracks(56, 300, false, {}, 0, {}).columnsShown(), 0, "none for none");
}

void testLines() {
    g_context = "lines";
    const Rect row{0, 100, 400, 48};
    const RowsLineHeights heights{15.5, 14, 13};
    const RowsTracks two(56, 400, false, {column("%a%", 60), column("%b%", 50, columns::Alignment::Right)}, 0, heights);
    const RowsTrack both = two.place(row, true);
    CHECK_EQ(both.columns.size(), 2, "both columns");
    CHECK_RECT(both.columns[0].line, {270, 117, 60, 14});
    CHECK_RECT(both.columns[1].line, {342, 118, 50, 13});
    CHECK_RECT(both.title, {56, 109, 202, 15.5});
    CHECK_RECT(both.artist, {56, 125.5, 202, 14});
    CHECK(!both.icon, "no icons");
    const RowsTrack alone = two.place(row, false);
    CHECK_RECT(alone.title, {56, 116, 202, 15.5});
    CHECK(alone.artist.empty(), "no artist");
    CHECK_EQ(two.columnAt(row, 269.9), -1, "the gap");
    CHECK_EQ(two.columnAt(row, 270), 0, "the first");
    CHECK_EQ(two.columnAt(row, 330), -1, "past it");
    CHECK_EQ(two.columnAt(row, 391.9), 1, "the second");

    const RowsTracks icons(56, 400, true, {column("%a%", 60)}, 0, heights);
    CHECK_RECT(*icons.place(row, true).icon, {304, 100, 16, 48});
    CHECK_RECT(icons.place(row, true).title, {56, 109, 248, 15.5});
    const RowsTracks tight(56, 80, true, {}, 0, heights);
    CHECK_RECT(*tight.place(row, true).icon, {56, 100, 16, 48});
    CHECK(tight.place(row, true).title.empty(), "an icon and no room for a title");
    CHECK(!RowsTracks(56, 79, true, {}, 0, heights).place(row, true).icon, "no room for the icon");
    CHECK(RowsTracks(56, 64, false, {}, 0, heights).place(row, true).artist.empty(), "nor for texts without one");
    CHECK_RECT(RowsTracks(56, 65, false, {}, 0, heights).place(row, true).artist, {56, 125.5, 1, 14});

    g_context = "duration alone";
    const RowsTracks length(56, 400, false, columns::defaultRowsColumns(), 1, heights);
    CHECK(length.sizedToText(), "goes by its text");
    CHECK_EQ(length.columnsShown(), 1, "one");
    CHECK(!length.columns()[0].accent && length.columns()[0].face == RowsFace::Digits, "in digits");
    const RowsTrack timed = length.place(row, true, 28.2);
    CHECK_RECT(timed.columns[0].line, {363, 118, 29, 13});
    CHECK_RECT(timed.title, {56, 109, 295, 15.5});
    CHECK_EQ(length.columnAt(row, 363, 28.2), 0, "its slot");
    CHECK_EQ(length.columnAt(row, 362.9, 28.2), -1, "and the gap");
    const RowsTrack untimed = length.place(row, true);
    CHECK(untimed.columns.empty(), "a track with no length");
    CHECK_RECT(untimed.title, {56, 109, 336, 15.5});
    CHECK(!RowsTracks(56, 400, false, {builtin("builtin.duration"), column("%a%", 20)}, 0, heights).sizedToText(), "not with another");
}

struct Album {
    LayoutModel layout;
    explicit Album(bool headings, const GroupLayout &raw = list_cases::groups(44, 0, 44), size_t estimated = 0) {
        SimPlaylistSettings s;
        s.displayStyle = kDisplayStyleRows;
        s.displaySize = 1;
        s.rowsGroupHeaders = headings;
        layout = layoutOf(styledViewSettings(s), deriveDisplayLayout(raw, displayPolicy(s), estimated));
    }
    RowsViewModel model(double width = 400, double scale = 2) const { return {layout, {1, {width, layout.totalContentHeight()}, scale, false}}; }
};

void testCovers() {
    g_context = "covers";
    const Album album(true);
    const RowsViewModel m = album.model();
    CHECK(m.grouped() && m.artSide() == 40 && m.coverColumn() == 52 && m.textLeft() == 56, "40 points, 6 on either side, 4 to the text");
    CHECK_RECT(m.coverBox({0, 28, 400, 48}), {6, 32, 40, 40});
    CHECK_RECT(m.coverBox({0, 28.3, 400, 48}), {6, 32.5, 40, 40});
    CHECK(m.onlyCovers({0, 0, 52, 10}), "the covers' column");
    CHECK(!m.onlyCovers({0, 0, 53, 10}), "a point more");
    CHECK(!m.onlyCovers({40, 0, 20, 10}), "past its end");
    const Album flat(true, flatLayout(20));
    CHECK(!flat.model().grouped() && flat.model().textLeft() == 8, "no covers: the texts from 8");
    CHECK(!flat.model().onlyCovers({0, 0, 20, 10}), "and any draw has them");
    CHECK(flat.model().artRedraw({0, 0, 400, 300}).empty() && flat.model().artOutside({0, 0, 400, 300}).count == 0, "nothing to redraw");
    CHECK(flat.model().artWanted({}) && !m.artWanted({}), "nothing is wanted for good, or as long as nothing is in view");

    CHECK(m.groupsOf({0, 0}) == (IndexRange{0, 1}), "the first album");
    CHECK(m.groupsOf({2, 7}) == (IndexRange{1, 3}), "some");
    CHECK(flat.model().groupsOf({0, 5}) == IndexRange{}, "none");

    const Album window(false, list_cases::groups(300, 100, 160), 8);
    const auto detected = (int64_t)window.layout.detectedGroups.begin;
    CHECK(!window.model().wash(detected - 1) && window.model().wash(detected), "no wash without a cover");
}

void testHeadings() {
    g_context = "headings";
    const Album album(true);
    const RowsViewModel m = album.model();
    CHECK(m.hasHeading(0) && m.hasHeading(6) && !m.hasHeading(-1) && !m.hasHeading(1000), "every album's");
    CHECK_RECT(m.headingLine({0, 76, 400, 28}, 15.6), {6, 82, 388, 15.6});
    CHECK(!m.headingRule({0, 0, 400, 28}), "no rule at the top");
    CHECK_RECT(*m.headingRule({0, 76, 400, 28}), {6, 76, 388, 0.5});
    CHECK_RECT(*album.model(400, 0.5).headingRule({0, 76, 400, 28}), {6, 76, 388, 2});
    CHECK(!m.albumRule(album.layout.rowForPlaylistIndex(1), false), "and no other rule");
    const Album window(true, list_cases::groups(300, 100, 160), 8);
    const auto detected = (int64_t)window.layout.detectedGroups.begin;
    CHECK(!window.model().hasHeading(detected - 1) && window.model().hasHeading(detected), "none that is estimated");
}

void testAlbumRules() {
    g_context = "rules between albums";
    const Album album(false);
    const RowsViewModel m = album.model();
    CHECK(!m.hasHeading(1), "no headings");
    CHECK(!m.albumRule(0, false), "none over the first album");
    CHECK_RECT(*m.albumRule(1, false), {56, 48, 336, 0.5});
    CHECK(!m.albumRule(2, false), "nor inside one");
    CHECK(!m.albumRule(1, true), "nor on a selected track");
    CHECK_RECT(*album.model(400, 0.5).albumRule(1, false), {56, 48, 336, 1});
    CHECK(!album.model(64).albumRule(1, false), "nor with no room");
    CHECK_RECT(*album.model(65).albumRule(1, false), {56, 48, 1, 0.5});
    const Album window(false, list_cases::groups(300, 100, 160), 8);
    const auto detected = (int64_t)window.layout.detectedGroups.begin, end = (int64_t)window.layout.detectedGroups.end;
    const auto rule = [&](int64_t group) {
        return window.model().albumRule(window.layout.rowForPlaylistIndex(window.layout.groupStarts()[(size_t)group]), false).has_value();
    };
    CHECK(rule(detected) && !rule(detected - 1) && !rule(end), "nor by an estimated album");
}

std::string covers(const RowsViewModel &m, const Rect &visible) {
    std::string out;
    for (const auto &cover : m.firstCovers(visible)) out += std::to_string(cover.group) + text(cover.box);
    return out;
}

void testFirstCovers() {
    g_context = "the first cover of each album in view";
    // Albums of 1, 3 and 12 tracks, headings of 28 and tracks of 48 points.
    const Album album(true);
    const RowsViewModel m = album.model();
    CHECK(covers(m, {0, 0, 400, 100}) == "0(6 32 40 40)1(6 108 40 40)", "the second's is below the view");
    CHECK(covers(m, {0, 30, 400, 60}) == "0(6 32 40 40)1(6 108 40 40)", "a row half out of view");
    CHECK(covers(m, {0, 150, 400, 20}) == "1(6 156 40 40)", "a cover that has gone: the next row's");
    CHECK(covers(m, {0, 245, 400, 20}) == "1(6 204 40 40)2(6 280 40 40)", "but none of the next album");
    const double end = album.layout.totalContentHeight();
    CHECK(covers(m, {0, end - 20, 400, 20}).size() > 0 || covers(m, {0, end - 30, 400, 30}).size() > 0, "the last row");
    CHECK(covers(m, {0, 0, 0, 0}).empty() && covers(Album(true, flatLayout(9)).model(), {0, 0, 400, 90}).empty(), "none");
    const Album window(true, list_cases::groups(300, 100, 160), 8);
    CHECK(covers(window.model(), {0, 0, 400, 300}).empty(), "nor of estimated ones");

    // Notes have no covers. The second album's tracks are at 104, 152 and 200, its notes are 28 high.
    Album noted(true);
    noted.layout.setNotes({{2, false, 28}, {2, false, 28}});    // at 152 and 180, the tracks below them at 208 and 256
    const RowsViewModel n = noted.model();
    CHECK(covers(n, {0, 160, 400, 60}) == "1(6 212 40 40)", "a note at the top: the next track's");
    CHECK(covers(n, {0, 150, 400, 60}) == "1(6 212 40 40)", "past notes under a cover that has gone");
    CHECK(covers(n, {0, 145, 400, 60}) == "1(6 108 40 40)", "not while some of it is there");
    noted.layout.setNotes({{44, false, 28}});
    const Rect note = noted.model().list().rowBox(noted.layout.rowForNote(0));
    CHECK(covers(noted.model(), {0, note.y + 1, 400, 10}).empty(), "a note at the end, alone in view");
}

}  // namespace

int main() {
    g_context = "fixture";
    fixture::checkLines("rows-view.txt", rows_cases::lines([](const rows_cases::Case &c) { return std::make_unique<CoreAnswers>(c); }));
    testFontsAndInks();
    testMarks();
    testColumns();
    testLines();
    testCovers();
    testHeadings();
    testAlbumRules();
    testFirstCovers();
    TEST_MAIN_END();
}
