//
//  DrawerModelTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "shell/DrawerModel.h"

using namespace jl::shell;

namespace {
std::string own(const std::string& element) { return element == "foo_x" ? "X Panel" : ""; }
}  // namespace

TEST(titlesOfTheTabs) {
    CHECK(drawerTabTitles({"queue_manager", "foo_x", "albumlist"}) == (std::vector<std::string>{"Queue", "", "Library"}));
    CHECK(drawerTabTitles({}).empty());
}

TEST(theToggle) {
    const DrawerToggle usual = drawerToggle({"queue_manager", "albumlist"}, own);
    CHECK_EQ(usual.titles, "Queue and Library");
    CHECK_EQ(usual.showTip, "Show Queue and Library");
    CHECK_EQ(usual.hideTip, "Hide Queue and Library");
    CHECK(usual.library);
    CHECK(drawerToggle({"albumlist"}, own).library);
    const DrawerToggle mixed = drawerToggle({"queue_manager", "foo_x"}, own);
    CHECK_EQ(mixed.titles, "Queue and X Panel");
    CHECK(!mixed.library);
    CHECK_EQ(drawerToggle({"foo_y"}, own).showTip, "Show foo_y");
    CHECK(!drawerToggle({}, own).library);
    CHECK_EQ(drawerToggle({}, own).titles, "");
}

TEST(aNewListOfTabs) {
    CHECK(drawerChange({}, {}) == DrawerChange::Same);
    CHECK(drawerChange({"a", "b"}, {"a", "b"}) == DrawerChange::Same);
    CHECK(drawerChange({"a", "b"}, {"b", "a"}) == DrawerChange::ReplaceTabs);
    CHECK(drawerChange({"a"}, {}) == DrawerChange::Remove);
    CHECK(drawerChange({}, {"a"}) == DrawerChange::Add);
}

TEST(whenATabIsCreated) {
    CHECK(drawerTabsActive(true, true));
    CHECK(!drawerTabsActive(true, false) && !drawerTabsActive(false, true) && !drawerTabsActive(false, false));
}
