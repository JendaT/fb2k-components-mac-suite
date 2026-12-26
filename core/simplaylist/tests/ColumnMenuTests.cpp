//
//  ColumnMenuTests.cpp
//
//  The column header's menu: its sort block for each state that ColumnSort.h gives, and the whole menu's items in order.
//

#include "../ColumnMenu.h"
#include "../StyleMenu.h"
#include "TestHarness.h"

using namespace jl;
using namespace jl::simplaylist;
using columns::Alignment;
using columns::Column;
using columns::ColumnPtr;
using columns::Columns;

namespace {

SortMark markOn(const std::string &column, bool descending, bool undo) {
    SortMark mark;
    mark.columnId = column;
    mark.descending = descending;
    mark.madeUndoPoint = undo;
    return mark;
}

// "A+ D-* U+" style, from the items themselves.
std::string described(const std::vector<MenuItem> &items) {
    std::string out;
    for (const MenuItem &item : items) {
        if (!out.empty()) out += " ";
        out += item.id == kSortAscendingId ? "A" : item.id == kSortDescendingId ? "D" : item.id == kUndoSortId ? "U" : "?";
        out += item.enabled ? "+" : "-";
        if (item.checked) out += "*";
    }
    return out;
}

void testSortBlock() {
    struct Row {
        const char *what;
        bool sortable;
        ColumnSortState state;
        std::optional<SortMark> mark;
        const char *items;
    };
    const Row rows[] = {
        {"no mark", true, ColumnSortState::Enabled, std::nullopt, "A+ D+"},
        {"can't sort", false, ColumnSortState::Enabled, std::nullopt, "A- D-"},
        {"a reorder lock", true, ColumnSortState::Disabled, std::nullopt, "A- D-"},
        {"nothing to order", true, ColumnSortState::Hidden, std::nullopt, "A- D-"},
        {"sorted ascending here", true, ColumnSortState::Enabled, markOn("builtin.title", false, true), "A+* D+ U+"},
        {"sorted descending here", true, ColumnSortState::Enabled, markOn("builtin.title", true, true), "A+ D+* U+"},
        {"in order already here", true, ColumnSortState::Enabled, markOn("builtin.title", false, false), "A+* D+"},
        {"sorted by another column", true, ColumnSortState::Enabled, markOn("builtin.artist", true, true), "A+ D+ U+"},
    };
    for (const Row &row : rows) {
        g_context = std::string("sort block: ") + row.what;
        const std::vector<MenuItem> items = sortMenu(headerSortItems("Title", "builtin.title", row.sortable, row.state, row.mark));
        CHECK(described(items) == row.items, ("the items: " + described(items)).c_str());
        if (items.size() < 2) continue;
        CHECK(items[0].title == "Sort Ascending by \xE2\x80\x9CTitle\xE2\x80\x9D", "Sort Ascending first");
        CHECK(items[1].title == "Sort Descending by \xE2\x80\x9CTitle\xE2\x80\x9D", "then Sort Descending");
        for (const MenuItem &item : items) CHECK(item.kind == MenuItem::Kind::Command && item.children.empty(), "each can be chosen");
        if (items.size() == 3) CHECK(items[2].title == "Undo Sort", "Undo Sort last");
    }
}

ColumnPtr column(const char *id, const char *name, bool stretch = false) {
    auto made = std::make_shared<Column>(name, "%x%", 50, Alignment::Left, stretch);
    made->setId(id);
    return made;
}

ColumnPtr builtIn(const char *id) {
    for (const ColumnPtr &each : columns::templates()) if (each->id() == id) return each;
    return nullptr;
}

std::string lines(const std::vector<MenuItem> &items) {
    std::string out;
    for (const MenuItem &item : items) {
        if (item.kind == MenuItem::Kind::Separator) out += "---";
        else out += (item.checked ? "* " : "") + item.title + (item.enabled ? "" : " (off)") + (item.children.empty() ? "" : " >");
        out += "\n";
    }
    return out;
}

const std::string kBuiltIn =
    "#\nItem index\nArtist\nAlbum\nArtist/album\n* Title\nTitle / track artist\nDate\nGenre\nDuration\nCodec\nBitrate\nSample Rate\nBPM\nKey\n"
    "Queue #\nPlaying\nFile name\nFile extension\nFile path\nFile size\n";

void testWhole() {
    g_context = "whole menu";
    ColumnMenuFacts facts;
    facts.shown = {builtIn("builtin.title"), column("custom.1", "Mood", true)};
    facts.column = facts.shown[1];
    facts.sort = headerSortItems("Mood", "custom.1", true, ColumnSortState::Enabled, std::nullopt);
    facts.components = {column("sdk.1", "Play Count")};
    facts.custom = {column("custom.1", "Mood"), column("custom.2", "Mood")};
    facts.style = {{.id = kStyleChoiceId, .title = "x"}};
    ColumnMenu menu = columnMenu(facts);
    const std::string tail = "---\nFrom Components (off)\nPlay Count\n---\nCustom (off)\n* Mood\nMood\n---\nEdit Custom Columns...\n";
    const std::string whole = "Sort Ascending by \xE2\x80\x9CMood\xE2\x80\x9D\nSort Descending by \xE2\x80\x9CMood\xE2\x80\x9D\n---\n"
                              "* Stretch \xE2\x80\x9CMood\xE2\x80\x9D to Fill\n---\n" + kBuiltIn + tail + "---\nDisplay Style >\n";
    CHECK(lines(menu.items) == whole, lines(menu.items).c_str());
    size_t next = 0;
    for (const MenuItem &item : menu.items) {
        if (item.id < kColumnChoiceId) continue;
        CHECK_EQ(item.id - kColumnChoiceId, next, "the choices in order");
        CHECK(next < menu.choices.size() && menu.choices[next]->name == item.title, "each its column's");
        next++;
    }
    CHECK_EQ(next, menu.choices.size(), "all of them");

    g_context = "beside the columns";
    facts = {.shown = {builtIn("builtin.title")}};
    menu = columnMenu(facts);
    const size_t at = kBuiltIn.find("* Title\n") + 7;
    CHECK(lines(menu.items) == kBuiltIn.substr(0, at) + " (off)" + kBuiltIn.substr(at) + "---\nEdit Custom Columns...\n",
          "no block for a column, no empty sections, and the last column stays");
}

}  // namespace

int main() {
    testSortBlock();
    testWhole();
    TEST_MAIN_END();
}
