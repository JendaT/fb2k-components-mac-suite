//
//  ColumnMenu.h
//
//  The column header's menu: the sort block and Stretch for the column under the pointer, the columns there are to choose
//  from, and the Display Style submenu. What an item does is PanelColumns::menuChosen's.
//
//  No SDK. Tested by tests/ColumnMenuTests.cpp.
//

#pragma once

#include "ColumnSort.h"
#include "Columns.h"
#include "common/Input.h"

#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// The items' ids. Undo Sort stands for the host's undo and is shown with its key. A column to choose has kColumnChoiceId
// and its index in ColumnMenu::choices; the Display Style items keep theirs (StyleMenu.h), which are below it.
inline constexpr int kSortAscendingId = 1, kSortDescendingId = 2, kUndoSortId = 3, kStretchColumnId = 4,
                     kEditCustomColumnsId = 5, kStyleSubmenuId = 6, kColumnChoiceId = 0x1000;

struct ColumnMenuFacts {
    columns::ColumnPtr column;         // the shown one under the pointer, nullptr beside them
    std::vector<HeaderSortItem> sort;  // headerSortItems for it
    columns::Columns shown;            // what the panel shows
    columns::Columns components, custom;
    std::vector<MenuItem> style;       // the Display Style submenu's items (styleMenu), none: no such submenu
};

struct ColumnMenu {
    std::vector<MenuItem> items;
    columns::Columns choices;
};

std::vector<MenuItem> sortMenu(const std::vector<HeaderSortItem> &items);
ColumnMenu columnMenu(const ColumnMenuFacts &facts);

JL_COMPONENT_END
