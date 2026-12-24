#include "common/Host.h"
#include "common/tests/Check.h"
using namespace jl;

TEST(onlyTheShellCounts) {
    CHECK_EQ(hostSlot({}), HostSlot::Classic);
    CHECK_EQ(hostSlot({{"jl_slot", "bar"}}), HostSlot::Classic);
    CHECK_EQ(hostSlot({{"jl_host", "other"}, {"jl_slot", "bar"}}), HostSlot::Classic);
    CHECK_EQ(hostSlot({{"jl_host", ""}, {"jl_slot", "bar"}}), HostSlot::Classic);
    CHECK_EQ(hostSlot({{"JL_HOST", "shell"}, {"jl_slot", "bar"}}), HostSlot::Classic);
    CHECK_EQ(hostSlot({{"jl_host", "shell "}, {"jl_slot", "bar"}}), HostSlot::Classic);
    CHECK_EQ(hostSlot({{"type", "front"}, {"square", ""}}), HostSlot::Classic);
    CHECK(!inShell(HostSlot::Classic));
}

TEST(slots) {
    const std::pair<const char*, HostSlot> names[] = {
        {"bar", HostSlot::Bar}, {"top", HostSlot::Top}, {"pane", HostSlot::Pane}, {"page", HostSlot::Page}, {"sidebar", HostSlot::Sidebar},
        {"inspector", HostSlot::Inspector}, {"drawer", HostSlot::Drawer}, {"BAR", HostSlot::Bar}, {"SideBar", HostSlot::Sidebar},
        {"transport", HostSlot::Other}, {"", HostSlot::Other}, {" bar", HostSlot::Other}, {"bars", HostSlot::Other}, {"ba", HostSlot::Other},
    };
    for (const auto& [name, slot] : names) {
        CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", name}}), slot);
        CHECK(inShell(hostSlot({{"jl_host", "Shell"}, {"jl_slot", name}, {"type", "front"}})));
    }
    CHECK_EQ(hostSlot({{"jl_host", "SHELL"}}), HostSlot::Other);
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"JL_SLOT", "bar"}}), HostSlot::Other);
    CHECK_EQ(hostSlot({{"jl_host", "shell"}, {"jl_slot", std::string("bar\0", 4)}}), HostSlot::Other);
}
