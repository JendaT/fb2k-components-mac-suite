//
//  DrawerModel.h
//  foo_jl_shell
//
//  A side's drawer: its tabs' titles, its toggle's texts and icon, and what
//  a new list of tabs does to it. FoldState has whether it is open.
//

#pragma once

#include "common/Base.h"

#include <functional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(shell)

/// The candidates' titles; "" for any other element, which the pages then
/// label themselves.
std::vector<std::string> drawerTabTitles(const std::vector<std::string>& tabs);

struct DrawerToggle {
    std::string titles;  // "Queue and Library": its label, and in the shell's menu
    std::string showTip, hideTip;
    /// Only the queue and the album list are in it. A drawer of the user's
    /// own may hold anything.
    bool library = false;
};
/// `displayName`: an element's own name, for tabs without a title.
DrawerToggle drawerToggle(const std::vector<std::string>& tabs, const std::function<std::string(const std::string&)>& displayName);

/// What a new list of tabs does to a drawer that has a view.
enum class DrawerChange {
    Same,
    Remove,       // no tabs: the tabs leave, then the drawer
    ReplaceTabs,  // the old ones leave before the new ones come
    Add,
};
DrawerChange drawerChange(const std::vector<std::string>& now, const std::vector<std::string>& next);

/// Its selected tab is created only once it can be seen: in an open drawer
/// of a side that shows.
constexpr bool drawerTabsActive(bool open, bool sideShown) { return open && sideShown; }

JL_COMPONENT_END
