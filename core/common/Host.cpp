#include "common/Host.h"
#include "common/Text.h"
JL_BEGIN
HostSlot hostSlot(const HostParameters& parameters) {
    const auto host = parameters.find("jl_host");
    if (host == parameters.end() || !text::equalsAsciiCase(host->second, "shell")) return HostSlot::Classic;
    const auto slot = parameters.find("jl_slot");
    if (slot == parameters.end()) return HostSlot::Other;
    constexpr std::pair<std::string_view, HostSlot> kNames[] = {
        {"bar", HostSlot::Bar}, {"top", HostSlot::Top}, {"pane", HostSlot::Pane}, {"page", HostSlot::Page},
        {"sidebar", HostSlot::Sidebar}, {"inspector", HostSlot::Inspector}, {"drawer", HostSlot::Drawer},
    };
    for (const auto& [name, value] : kNames)
        if (text::equalsAsciiCase(slot->second, name)) return value;
    return HostSlot::Other;
}
JL_END
