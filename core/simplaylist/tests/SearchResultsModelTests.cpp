#include "simplaylist/SearchResultsModel.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include <limits>
using namespace jl;
using namespace std::string_literals;
using namespace jl::simplaylist;
using SearchSession::ItemType;
using SearchSession::RowState;

namespace {
struct Heard final : SearchResultsEvents {
    std::vector<std::string> log; std::function<void()> onSelected;
    void add(const char* what, int64_t n) { log.push_back(what + (" " + std::to_string(n))); }
    void selectionChanged() override { log.push_back("changed"); }
    void selectionShown(int64_t i, bool moved) override { add(moved ? "moved" : "shown", i); }
    void selected(int64_t i) override { add("selected", i); if (onSelected) onSelected(); }
    void verb(SearchRowVerbs::Verb v, int64_t i) override { add(v == SearchRowVerbs::Verb::Return ? "return" : v == SearchRowVerbs::Verb::Show ? "show" : "queue", i); }
    void markSource(int64_t s) override { add("mark", s); }
    void toField() override { log.push_back("field"); }
    void takeFocus() override { log.push_back("focus"); }
    void drag(int64_t i) override { add("drag", i); }
    std::vector<std::string> take() { return std::exchange(log, {}); }
};
using Log = std::vector<std::string>;
Log moved(int64_t i) { const std::string n = std::to_string(i); return {"changed", "moved " + n, "selected " + n}; }

SearchResultItem item(ItemType type, int64_t source, std::string title, RowState state = RowState::Filled) {
    return {.type = type, .state = state, .source = source, .title = std::move(title), .usable = (type == ItemType::Row || type == ItemType::ShowAll) && state == RowState::Filled};
}
// 0 header, 1 title, 2 row, 3 stale, 4 row, 5 header, 6 row, 7 Show all, 8 header, 9 waiting, 10 header, 11 row
std::vector<SearchResultItem> sample() {
    const auto row = ItemType::Row; const auto header = ItemType::SourceHeader;
    return {item(header, 0, "Local"), item(ItemType::SectionTitle, 0, "Tracks"), item(row, 0, "One"), item(row, 0, "Old", RowState::Stale), item(row, 0, "Two"),
            item(header, 1, "Radio"), item(row, 1, "Three"), item(ItemType::ShowAll, 1, "Show all (12)"),
            item(header, 2, "Slow"), item(row, 2, "", RowState::Placeholder), item(header, 3, "Last"), item(row, 3, "Four")};
}
struct List {
    Heard heard; SearchResultsModel model{heard};
    List() { model.setItems(sample()); model.setWidth(400); }
    bool key(Key k, unsigned modifiers = 0, std::string text = {}) { return model.key({.key = k, .text = std::move(text), .modifiers = modifiers}); }
    void at(int64_t index) { model.select(index, false); heard.take(); }
    void press(double x, double y, int clicks = 1) { model.press({.at = {x, y}, .clicks = clicks}); }
    std::vector<SearchResultLine> plan(bool focused = true) { FixedTextMeasurer m(10, 14); return model.plan({0, 0, 1000, 1000}, focused, m); }
};
}

TEST(anItemOfTheLayout) {
    SearchSession::LayoutItem at;
    at.type = ItemType::Row;
    at.source = 2;
    at.section = SearchSession::Section::Albums;
    SearchSession::RowData row;
    row.title = "T\0hidden"s;
    row.subtitle = "\xFF";
    row.detail = "\uFEFF1999";
    row.duration = 61;
    row.badge = "HQ";
    row.badgeNote = "Lossless";
    SearchResultItem i = searchResultItem(at, row);
    CHECK(i.type == ItemType::Row && i.source == 2 && i.section == "Albums" && i.usable == SearchSession::usable(at));
    CHECK(i.title == "T" && i.subtitle.empty() && i.detail == "1999" && i.duration == 61 && i.badge == "HQ" && i.badgeNote == "Lossless");
    row.title = "A\r\nB\tC";
    row.subtitle = row.detail = row.badge = row.badgeNote = "D\nE";
    i = searchResultItem(at, row);
    CHECK(i.title == "A  B C" && i.subtitle == "D E" && i.detail == "D E" && i.badge == "D E" && i.badgeNote == "D\nE");
    CHECK(searchResultItem(at, {}).title.empty());
    at.type = ItemType::SourceHeader;
    at.text = "Local";
    CHECK(searchResultItem(at, {}).title == "Local" && !searchResultItem(at, {}).usable);
}
TEST(placesAndPoints) {
    List l;
    CHECK((l.model.frameOf(2) == Rect{0, 48, 400, 22}) && l.model.frameOf(-1) == Rect{} && l.model.frameOf(12) == Rect{});
    CHECK_EQ(l.model.contentHeight(), 4 + 12 * 22 + 4.0);
    CHECK(l.model.itemAt({0, 4}) == 0 && l.model.itemAt({399, 25.9}) == 0 && l.model.itemAt({0, 26}) == 1 && l.model.itemAt({5, 267}) == 11);
    for (const Point p : {Point{0, 3.9}, {-1, 10}, {400, 10}, {5, 268}, {5, 1e300}}) CHECK_EQ(l.model.itemAt(p), -1);
    l.model.setItems({});
    CHECK_EQ(l.model.contentHeight(), 0.0);
}
TEST(selecting) {
    List l;
    CHECK(l.model.select(2, false));
    CHECK((l.heard.take() == Log{"changed", "moved 2"}));
    CHECK(l.model.select(2, true));                                // again: shown, not changed
    CHECK((l.heard.take() == Log{"shown 2", "selected 2"}));
    CHECK(!l.model.select(3, true));
    CHECK(l.heard.take() == Log{"changed"} && l.model.selected() == -1);
    CHECK(!l.model.select(99, true) && l.heard.take().empty());
    CHECK(l.model.selectFirstUsableOf(1) && l.model.selected() == 6);
    CHECK(l.model.selectFirstUsableOf(2) && l.model.selected() == 2);   // it has none: the first of all
    l.heard.take();
    auto items = sample();
    items[2].title = "Another";
    l.model.setItems(items);
    CHECK_EQ(l.model.selected(), 2);
    items[2].usable = false;
    l.model.setItems(items);
    CHECK(l.model.selected() == -1 && l.heard.take().empty());
    l.model.activate(4);
    CHECK((l.heard.take() == Log{"changed", "moved 4", "selected 4", "return 4"}));
    l.model.activate(0);
    CHECK(l.heard.take() == Log{"changed"});
    l.model.setItems({});
    CHECK(!l.model.selectFirstUsable());
}
TEST(upAndDown) {
    List l;
    CHECK(l.key(Key::Up) && l.heard.take() == Log{"field"});       // none selected
    CHECK(l.key(Key::Down) && l.heard.take() == moved(2));
    CHECK(l.key(Key::Down, ModShift) && l.heard.take() == moved(4));
    CHECK(l.key(Key::Up) && l.heard.take() == moved(2));
    CHECK(l.key(Key::Up) && l.heard.take() == Log{"field"} && l.model.selected() == 2);
    l.at(11);
    CHECK(l.key(Key::Down) && l.heard.take().empty() && l.model.selected() == 11);
}
TEST(leftAndRight) {
    List l;
    CHECK(l.key(Key::Right) && l.heard.take().empty());            // none selected
    l.at(4);
    CHECK(l.key(Key::Right) && l.heard.take() == moved(6));
    CHECK(l.key(Key::Right) && l.heard.take() == moved(11));        // past the one with nothing usable
    CHECK(l.key(Key::Right) && l.heard.take().empty());
    CHECK(l.key(Key::Left) && l.heard.take() == moved(6));          // that source's first
    CHECK(l.key(Key::Left) && l.heard.take() == moved(2));
    CHECK(l.key(Key::Left) && l.heard.take().empty());
    for (const unsigned m : {ModShift, ModAlt}) CHECK(!l.key(Key::Right, m) && l.heard.take().empty());
}
TEST(otherKeys) {
    List l;
    l.at(2);
    CHECK(l.key(Key::Return) && l.key(Key::Return, ModShift) && l.key(Key::Return, ModAlt) && l.key(Key::Character, 0, "q") && l.key(Key::Character, ModShift, "Q") && l.key(Key::Escape));
    CHECK((l.heard.take() == Log{"return 2", "return 2", "show 2", "queue 2", "queue 2", "field"}));
    CHECK(!l.key(Key::Character, ModAlt, "q") && !l.key(Key::Character, 0, "w") && !l.key(Key::Space, 0, " ") && !l.key(Key::Tab) && !l.key(Key::Home));
    for (const unsigned m : {ModPrimary, ModMacControl}) {
        for (const Key k : {Key::Up, Key::Down, Key::Left, Key::Return, Key::Escape}) CHECK(!l.key(k, m));
        CHECK(!l.key(Key::Character, m, "q"));
    }
    CHECK(l.heard.take().empty());
    l.model.select(-1, false);
    l.heard.take();
    CHECK(l.key(Key::Return) && l.key(Key::Character, 0, "q") && l.heard.take().empty());   // taken, nothing to do
}
TEST(theMouse) {
    List l;
    const auto y = [](int i) { return 4 + i * 22 + 10.0; };
    l.press(50, y(5));
    CHECK(l.heard.take() == Log{"mark 1"});
    for (const int i : {1, 3, 9}) l.press(50, y(i));
    l.press(50, 1);
    CHECK(l.heard.take().empty());
    l.press(50, y(2));
    CHECK((l.heard.take() == Log{"focus", "changed", "moved 2", "selected 2"}));
    l.model.drag({.at = {52, y(2) + 3}});                           // 3.6 away
    CHECK(l.heard.take().empty());
    l.model.drag({.at = {54, y(2)}});
    l.model.drag({.at = {90, y(2)}});
    CHECK(l.heard.take() == Log{"drag 2"});                        // once
    l.press(50, y(2), 2);
    CHECK((l.heard.take() == Log{"focus", "shown 2", "selected 2", "return 2"}));
    l.model.drag({.at = {90, y(2)}});
    CHECK(l.heard.take().empty());
    l.press(50, y(2));
    l.model.release();
    l.heard.take();
    l.model.drag({.at = {90, y(2)}});
    l.press(50, y(2));
    l.heard.take();
    l.model.setItems(sample());
    l.model.drag({.at = {90, y(2)}});
    CHECK(l.heard.take().empty());
}
TEST(durations) {
    struct Case { double seconds; const char* text; };
    for (const Case& c : {Case{0, ""}, {-3, ""}, {std::numeric_limits<double>::quiet_NaN(), ""}, {0.2, "0:00"}, {59.5, "1:00"}, {187, "3:07"}, {3599.4, "59:59"}, {3723, "1:02:03"}, {360000, "100:00:00"}})
        CHECK_EQ(SearchResultsModel::durationText(c.seconds), c.text);
}
TEST(labels) {
    SearchResultItem i = item(ItemType::Row, 0, "One");
    i.section = "Tracks";
    CHECK_EQ(SearchResultsModel::labelOf(i), "One, Tracks");
    i.subtitle = "Someone";
    CHECK_EQ(SearchResultsModel::labelOf(i), "One, Someone, Tracks");
    i.usable = false;
    CHECK_EQ(SearchResultsModel::labelOf(i), "");
    List l;
    const auto heard = l.model.heard();
    CHECK_EQ(heard.size(), 5u);
    CHECK(heard[3].index == 7 && heard[3].label == "Show all (12)" && heard[3].at == l.model.frameOf(7));
}
// The artist, the album and the duration are painted with the secondary colour at full strength: the alpha of 1 replaces its own.
TEST(aRowsParts) {
    List l;
    auto items = sample();
    items[2].subtitle = "Someone";
    items[2].detail = "1999";
    items[2].duration = 187;
    items[2].badge = "HQ";
    items[2].badgeNote = "Lossless";
    items[3].detail = "Album";
    l.model.setItems(items);
    l.at(2);
    auto lines = l.plan();
    CHECK_EQ(lines.size(), 12u);
    const SearchResultLine row = lines[2];
    CHECK((row.selection == Rect{4, 49, 392, 20}));
    CHECK_EQ(row.texts.size(), 3u);
    CHECK((row.texts[0].box == Rect{348, 48, 41, 22}) && row.texts[0].runs[0].text == "3:07" && row.texts[0].font.fixedDigits);
    CHECK((row.badge == Rect{312.5, 52.5, 27, 13}) && (row.texts[1].box == Rect{316, 52, 24, 14}) && row.texts[1].runs[0].text == "HQ");
    CHECK((row.texts[2].box == Rect{20, 48, 284, 22}));
    CHECK(row.texts[2].runs[0].text == "One" && row.texts[2].runs[1].text == "   Someone \u00B7 1999");
    CHECK(row.texts[2].runs[0].colour == SearchResultColour::SelectedText && row.texts[2].runs[0].alpha == 1.0);
    CHECK(row.texts[2].runs[1].colour == SearchResultColour::SelectedText && row.texts[2].runs[1].alpha == 0.85 && row.badgeLook.alpha == 0.85);
    CHECK_EQ(SearchResultsModel::textTop(row.texts[2].box, 14.5), 51.0);

    lines = l.plan(false);                                         // without the focus: its own colours
    CHECK(lines[2].selection.has_value());
    CHECK(lines[2].texts[2].runs[0].colour == SearchResultColour::Text && lines[2].texts[2].runs[0].alpha == 1.0);
    CHECK(lines[2].texts[2].runs[1].colour == SearchResultColour::SecondaryText && lines[2].texts[2].runs[1].alpha == 1.0);
    CHECK(lines[3].texts[0].runs[0].alpha == 0.4 && lines[3].texts[0].runs[1].text == "   Album" && lines[3].texts[0].runs[1].alpha == 0.4);

    FixedTextMeasurer m(10, 14);
    const auto tips = l.model.toolTips(m);
    CHECK(tips.size() == 1 && tips[0].index == 2 && (tips[0].at == Rect{312, 52, 28, 14}) && tips[0].text == "Lossless");

    items = l.model.items();                                       // a badge without a note, and both on what isn't a row
    items[4].badge = "HQ";
    items[7].badge = "HQ";
    items[7].badgeNote = "Lossless";
    l.model.setItems(items);
    CHECK_EQ(l.model.toolTips(m).size(), 1u);
}
TEST(otherLines) {
    List l;
    auto items = sample();
    items.push_back(item(ItemType::ShowAll, 3, "", RowState::Placeholder));
    items.push_back(item(ItemType::Row, 3, "", RowState::Blank));
    l.model.setItems(items);
    auto lines = l.plan();
    CHECK(lines[0].texts[0].font.weight == 700 && lines[0].texts[0].font.size == 12 && (lines[0].texts[0].box == Rect{12, 4, 376, 22}) && !lines[0].texts[0].runs[0].alpha);
    CHECK(lines[1].texts[0].font.weight == 600 && lines[1].texts[0].runs[0].colour == SearchResultColour::SecondaryText);
    CHECK((lines[7].texts[0].box == Rect{20, 158, 368, 22}) && lines[7].texts[0].runs[0].colour == SearchResultColour::Link);
    CHECK(lines[9].texts.empty() && lines[9].bars.size() == 2 && lines[9].bars[0].w > 165.59 && lines[9].bars[0].w < 165.61 && (lines[9].bars[1] == Rect{356, 209, 32, 8}));
    CHECK(lines[9].barsLook.colour == SearchResultColour::Bar && !lines[9].barsLook.alpha);
    CHECK(lines[12].bars.size() == 1 && lines[12].bars[0].w == 90);
    CHECK(lines[13].bars.empty() && lines[13].texts.empty());
    l.at(7);
    CHECK(l.plan()[7].texts[0].runs[0].colour == SearchResultColour::SelectedText && l.plan(false)[7].texts[0].runs[0].colour == SearchResultColour::Link);
    l.model.setWidth(110);
    CHECK_EQ(l.plan()[9].bars.size(), 1u);
    l.model.setWidth(20);
    CHECK(l.plan()[0].texts.empty() && l.plan()[9].bars[0].w == 0);
    l.model.setWidth(400);
    FixedTextMeasurer m(10, 14);
    const auto part = l.model.plan({0, 26, 10, 22}, true, m);       // touching isn't crossing
    CHECK(part.size() == 1 && part[0].index == 1);
}
