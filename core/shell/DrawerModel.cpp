//
//  DrawerModel.cpp
//  foo_jl_shell
//

#include "shell/DrawerModel.h"

#include "shell/PageHeader.h"
#include "shell/ShellMenus.h"

#include <algorithm>

JL_COMPONENT_BEGIN(shell)

std::vector<std::string> drawerTabTitles(const std::vector<std::string>& tabs) {
    std::vector<std::string> titles;
    for (const std::string& element : tabs) titles.emplace_back(drawerTitle(element));
    return titles;
}

DrawerToggle drawerToggle(const std::vector<std::string>& tabs, const std::function<std::string(const std::string&)>& displayName) {
    DrawerToggle toggle;
    toggle.titles = joinedTitles(pageTitles(tabs, drawerTabTitles(tabs), displayName));
    toggle.showTip = showText(true, toggle.titles);
    toggle.hideTip = showText(false, toggle.titles);
    toggle.library = !tabs.empty() && std::all_of(tabs.begin(), tabs.end(), [](const std::string& element) {
        return element == "queue_manager" || element == "albumlist";
    });
    return toggle;
}

DrawerChange drawerChange(const std::vector<std::string>& now, const std::vector<std::string>& next) {
    if (now == next) return DrawerChange::Same;
    if (next.empty()) return DrawerChange::Remove;
    return now.empty() ? DrawerChange::Add : DrawerChange::ReplaceTabs;
}

JL_COMPONENT_END
