//
//  FakePaintSource.h
//  foo_simplaylist_mac
//
//  FakeListView.h's list as a draw sees it: every text there and 30 points wide, 10 more with a mark, unless a test says
//  otherwise.
//

#pragma once

#include "FakeListView.h"
#include "simplaylist/RowPaintPlan.h"

#include <map>
#include <optional>
#include <set>
#include <string>
#include <utility>

namespace fake_list {

// Tracks 0 to 9 of FakeListView.h's list, with a column of names, one of the queue and one of lengths.
struct Scene : PaintSource {
    View view;
    LinkSession links;
    PaintState state;
    std::string asked;
    std::map<int64_t, RowDecorationLook> looks;
    std::set<int64_t> noTexts;
    std::set<std::pair<int64_t, int>> empty;
    std::optional<GridLayout> grid;

    Scene() {
        state.metrics = {.groupWidth = 60, .view = {400, 170}, .artSide = 50};
        view.columnList = {column("builtin.artist", "[%artist%]"), column("builtin.queue", "%queue_index%"),
                           column("builtin.duration", "%length%")};
    }
    RowPaintPlan plan(const Rect &dirty = {0, 0, 400, 170}) {
        asked.clear();
        return rowPaintPlan(view.layout, grid ? &*grid : nullptr, view.selected, links, view.columnList, state, *this, {0, 0, 400, 170}, dirty);
    }
    void ask(const std::string &what) { asked += (asked.empty() ? "" : " ") + what; }

    void prepareRows(RowSpan rows) override { ask("rows" + std::to_string(rows.first) + "-" + std::to_string(rows.last)); }
    void prepareGroups(IndexRange groups) override { ask("groups" + std::to_string(groups.begin) + "-" + std::to_string(groups.end)); }
    RowDecorationLook decoration(int64_t index) override {
        ask("look" + std::to_string(index));
        return looks[index];
    }
    bool hasTexts(int64_t index) override {
        ask(std::to_string(index));
        return !noTexts.contains(index);
    }
    bool hasText(int64_t index, int place) override { return !empty.contains({index, place}); }
    double textWidth(int64_t, int, RowMark mark, const jl::Font &) override { return mark == RowMark::None ? 30 : 40; }
    double textHeight(const jl::Font &) override { return 8; }
    std::string text(int64_t index, int place) override { return std::to_string(index) + "/" + std::to_string(place); }
    jl::Size headingSize(int64_t, const std::optional<jl::Size> &) override { return {50, 12}; }
};

inline const PaintRow *rowOf(const RowPaintPlan &plan, int64_t index) {
    for (const PaintRow &row : plan.rows) {
        if (row.index == index) return &row;
    }
    return nullptr;
}
inline const PaintText *textOf(const PaintRow &row, int place) {
    for (const PaintText &text : row.texts) {
        if (text.place == place) return &text;
    }
    return nullptr;
}

}  // namespace fake_list
