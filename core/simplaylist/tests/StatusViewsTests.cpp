#include "simplaylist/StatusViews.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
using namespace jl;
using namespace jl::simplaylist::status;

namespace {
FixedTextMeasurer measurer(7, 15);                                 // a line box is 16 high, the capitals 7.5
Line line(std::string s, Icon icon = Icon::None, std::uint32_t done = 0, std::uint32_t total = 0, State state = State::Running) { return {std::move(s), done, total, icon, state}; }
Item item(std::string title, State state, std::string detail = {}, std::uint32_t done = 0, std::uint32_t total = 0, std::int64_t started = 0, std::int64_t ended = 0) {
    return {.title = std::move(title), .detail = std::move(detail), .state = state, .done = done, .total = total, .startedMs = started, .endedMs = ended};
}
std::string clockOf(std::int64_t ms) { return "@" + std::to_string(ms); }
}

TEST(tints) {
    CHECK(glyphTint(State::Queued) == Tint::SecondaryText && glyphTint(State::Running) == Tint::SecondaryText);
    CHECK(barTint(State::Queued) == Tint::Accent && barTint(State::Running) == Tint::Accent);
    for (auto tint : {glyphTint, barTint}) CHECK(tint(State::Succeeded) == Tint::Good && tint(State::Failed) == Tint::Bad);
}

TEST(theBar) {
    const jl::Rect track{8, 15, 45, 2};
    CHECK((barPiece(track, 0.5, State::Running).done == jl::Rect{8, 15, 23, 2}));
    CHECK(barPiece(track, 0.01, State::Running).done.w == 0);
    CHECK(barPiece(track, 1.5, State::Running).done == track);
    CHECK(barPiece(track, -1, State::Running).done.w == 0);
}

TEST(thePillsWidth) {
    CHECK_EQ(pillWidth(line("Probe"), measurer), 8 + 35 + 8);
    CHECK_EQ(pillWidth(line("Probe", Icon::CircleOpen), measurer), 8 + 7 + 4 + 35 + 8);
    CHECK_EQ(pillWidth(line("", Icon::CircleOpen), measurer), 8 + 7 + 8);
    CHECK_EQ(pillWidth(line("", Icon::None, 0, 3), measurer), 8 + 48 + 8);   // room for a bar
    CHECK_EQ(pillWidth(line("Probe 3/10", Icon::None, 3, 10), measurer), 8 + 70 + 8);
}

TEST(thePill) {
    PillPlan p = pillPlan({62, 20}, line("Probe", Icon::Check, 0, 0, State::Succeeded), false, measurer);
    CHECK(p.radius == 10 && p.borderRadius == 9.5 && (p.border == jl::Rect{0.5, 0.5, 61, 19}));
    CHECK(p.glyph && p.glyph->text == "\u2713" && (p.glyph->box == jl::Rect{8, 3, 7, 15}) && p.glyph->tint == Tint::Good);
    CHECK(p.text && p.text->text == "Probe" && (p.text->box == jl::Rect{19, 3, 35, 16}) && p.text->tint == Tint::Text);
    CHECK(p.text && p.text->font.fixedDigits && p.text->font.size == 11);
    CHECK(!p.bar);

    p = pillPlan({62, 20}, line("Probe", Icon::CircleOpen, 3, 10), true, measurer);
    CHECK(p.glyph && p.glyph->box.y == 0 && p.text && p.text->box.y == 0 && p.text->tint == Tint::SecondaryText);
    CHECK(p.bar && (p.bar->track == jl::Rect{8, 15, 46, 2}) && p.bar->done.w == 14);

    p = pillPlan({64, 20}, line("", Icon::CircleOpen, 1, 2), false, measurer);
    CHECK(p.glyph && p.glyph->box.x == 29 && !p.text);             // alone, in the middle
    p = pillPlan({26, 20}, line("Probe", Icon::CircleOpen), false, measurer);
    CHECK(p.glyph && !p.text);                                     // no room
}

TEST(theCapsule) {
    const jl::Rect box{100, 50, 60, 20};
    for (jl::Point in : {jl::Point{130, 60}, {101, 60}, {159, 60}, {110, 50}, {103, 53}}) CHECK(capsuleContains(box, in));
    for (jl::Point out : {jl::Point{101, 51}, {102, 52}, {159, 69}, {99, 60}, {130, 70}, {160, 60}}) CHECK(!capsuleContains(box, out));
}

TEST(whatAPillDoes) {
    PillModel m;
    CHECK(m.hidden() && !m.showsLine() && !m.hasContent());
    CHECK(m.show(line("a"), false));
    CHECK(m.showsLine() && m.hidden());                            // no room yet
    m.setRoom(true);
    CHECK(!m.hidden());
    CHECK(!m.show(line("a"), false));
    CHECK(m.show(line("a"), true) && m.stale());
    CHECK(m.show(line("a", Icon::Check), true));
    m.hide();
    CHECK(m.hidden() && !m.show(line("a", Icon::Check), true) && !m.hidden());   // the same line again: nothing new to draw

    CHECK(m.opensList(5, false) && !m.opensList(6, true));
    m.listClosed(7);
    CHECK(!m.opensList(7, false) && m.opensList(7, false));        // held back once
    m.listClosed(8);
    CHECK(m.opensList(9, false) && m.opensList(8, false));
    m.listClosed(10);
    m.listClosed(std::nullopt);
    CHECK(m.opensList(10, false));

    CHECK(m.panelGone() && !m.panelGone());
    m.panelBack();
    CHECK(m.panelGone());
}

TEST(whatIsSpoken) {
    CHECK_EQ(pillSpoken(line("Probe 3/10")), "Probe 3/10, Running");
    CHECK_EQ(pillSpoken(line("", Icon::Cross, 0, 0, State::Failed)), "Failed");
}

TEST(theRows) {
    auto rows = listRows({}, clockOf);
    CHECK(rows.size() == 1 && rows[0].message && rows[0].centred && rows[0].title == "No operations to show." && rows[0].spoken == rows[0].title);

    rows = listRows({item("Scan", State::Running, "Inbox", 3, 10, 1000), item("Import", State::Queued), item("Tag", State::Succeeded, "", 5, 5, 1000, 131000)}, clockOf);
    CHECK_EQ(rows.size(), 3u);
    CHECK(rows[0].glyph == "\u25D0" && rows[0].progress == "3/10" && rows[0].time == "Started @1000" && rows[0].bar == 0.3);
    CHECK_EQ(rows[0].spoken, "Scan, Inbox, Running, 3/10, Started @1000");
    CHECK(rows[1].time == "Queued" && rows[1].spoken == "Import, Queued" && !rows[1].bar && rows[1].progress.empty());
    CHECK_EQ(rows[2].spoken, "Tag, Done, 5/5, Done @131000 \u00b7 2:10");

    CHECK_EQ(listRows(std::vector<Item>(100), clockOf).size(), 100u);
    rows = listRows(std::vector<Item>(150), clockOf);
    CHECK(rows.size() == 100 && !rows[98].message && rows[99].message && !rows[99].centred && rows[99].title == "and 51 more");
}

TEST(theListsSize) {
    CHECK((listSize(0) == Size{340, 48}) && (listSize(1) == Size{340, 48}) && (listSize(9) == Size{340, 336}) && (listSize(10) == Size{340, 360}) && (listSize(100) == Size{340, 360}));
}

TEST(aRow) {
    const auto rows = listRows({item("Scan", State::Failed, "Inbox", 3, 10, 0, 1000), item("Import", State::Queued)}, clockOf);
    ListRowPlan p = listRowPlan({340, 36}, rows[0], measurer);
    CHECK(p.glyph && (p.glyph->box == jl::Rect{17, 11, 7, 15}) && p.glyph->tint == Tint::Bad);   // 4.5 and 10.5 go up
    CHECK_EQ(p.texts.size(), 4u);
    CHECK(p.texts[0].text == "3/10" && (p.texts[0].box == jl::Rect{244, 2, 84, 16}) && p.texts[0].align == Align::Right && p.texts[0].font.fixedDigits);
    CHECK(p.texts[1].text == "Failed @1000" && (p.texts[1].box == jl::Rect{244, 17, 84, 16}) && p.texts[1].tint == Tint::SecondaryText);
    CHECK(p.texts[2].text == "Scan" && (p.texts[2].box == jl::Rect{34, 2, 202, 16}) && p.texts[2].tint == Tint::Text);
    CHECK(p.texts[3].text == "Inbox" && (p.texts[3].box == jl::Rect{34, 17, 202, 16}));
    CHECK(p.bar && (p.bar->track == jl::Rect{12, 32, 316, 2}) && p.bar->tint == Tint::Bad);

    p = listRowPlan({340, 36}, rows[1], measurer);
    CHECK(p.texts.size() == 2 && p.texts[1].text == "Import" && p.texts[1].box.y == 10 && !p.bar);   // no detail: in the middle
    p = listRowPlan({100, 36}, rows[0], measurer);
    CHECK(p.texts[0].box.w == 50 && p.texts.size() == 2);          // half the row at most, and no room for the title

    p = listRowPlan({340, 36}, listRows({}, clockOf)[0], measurer);
    CHECK(p.texts.size() == 1 && (p.texts[0].box == jl::Rect{12, 10, 316, 16}) && p.texts[0].align == Align::Centre && !p.glyph);
    p = listRowPlan({340, 36}, listRows(std::vector<Item>(101), clockOf)[99], measurer);
    CHECK((p.texts[0].box == jl::Rect{34, 10, 294, 16}) && p.texts[0].align == Align::Left);
}
