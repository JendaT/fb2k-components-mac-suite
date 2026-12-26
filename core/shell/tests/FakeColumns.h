#pragma once

#include "common/Numbers.h"
#include "shell/SideWidths.h"

#include <algorithm>
#include <memory>
#include <string>

JL_COMPONENT_BEGIN(shell)

/// Columns that take the width they are given, down to their minimum. What
/// they are asked for goes to `calls`.
struct FakeColumns : SplitColumns {
    struct Column {
        bool there = true, shown = true;
        double width = 0, minimum = 0;
    };
    double split = 1184;
    bool window = true;
    Column sidebar{.width = 240, .minimum = 200}, inspector{.width = 280, .minimum = 220};
    std::string calls;
    std::shared_ptr<int> life = std::make_shared<int>(0);

    Column& at(Side side) { return side == Side::Inspector ? inspector : sidebar; }
    void add(const std::string& text) { calls += (calls.empty() ? "" : " ") + text; }
    std::string take() { return std::exchange(calls, {}); }

    double splitWidth() override { return split; }
    std::optional<double> layOutWindow() override {
        add("layout");
        return window ? std::optional(split) : std::nullopt;
    }
    bool has(Side side) override { return at(side).there; }
    std::optional<double> shownWidth(Side side) override {
        const Column& column = at(side);
        return column.there && column.shown ? std::optional(column.width) : std::nullopt;
    }
    double minimum(Side side) override { return at(side).minimum; }
    void setWidth(Side side, double width) override {
        if (shownWidth(side)) at(side).width = std::max(width, at(side).minimum);
        add(std::string(columnName(columnOf(side))) + num::fixed(width, 0));
    }
    std::shared_ptr<void> keepAlive() override { return life; }
};

JL_COMPONENT_END
