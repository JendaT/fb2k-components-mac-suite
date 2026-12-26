#include "playback_controls/ArrangementMenu.h"
#include <algorithm>

JL_COMPONENT_BEGIN(playback_controls)

ArrangementMenu arrangementMenu(const PanelKey& panel, const std::vector<ArrangementInfo>& all, const std::string& shown) {
    ArrangementMenu menu;
    if (panel.slot() == HostSlot::Bar || panel.slot() == HostSlot::Top) return menu;
    menu.items.push_back({.id = MenuCustomize, .title = "Customize Controls..."});
    const MenuItem separator{.kind = MenuItem::Kind::Separator};
    MenuItem arrangements{.kind = MenuItem::Kind::Submenu, .title = "Arrangement"};
    bool builtIn = true;                                       // these come first
    for (const ArrangementInfo& a : all) {
        if (std::exchange(builtIn, a.builtIn) && !a.builtIn) arrangements.children.push_back(separator);
        const int id = MenuFirstArrangement + static_cast<int>(menu.arrangements.size());
        arrangements.children.push_back({.id = id, .title = a.name, .enabled = a.readable, .checked = a.id == shown});
        menu.arrangements.push_back(a.id);
    }
    arrangements.children.push_back(separator);
    arrangements.children.push_back({.id = MenuSaveAsNew, .title = "Save as New..."});
    menu.items.push_back(std::move(arrangements));
    if (panel.slot() == HostSlot::Classic && !panel.instance()) {
        menu.items.push_back({.id = MenuSeparate, .title = "Use a Separate Arrangement for This Panel..."});
    }
    menu.items.push_back(separator);
    menu.items.push_back({.id = MenuSettings, .title = "Playback Controls Settings..."});
    return menu;
}

std::string separateLine(const std::vector<PanelKey>& panels) {
    std::string id;
    for (int n = 2; id.empty() || std::ranges::any_of(panels, [&](const PanelKey& p) { return p.instance() == id; }); n++) {
        id = "controls-" + std::to_string(n);
    }
    return "playback_controls instance_id=" + id;
}

Prompt separatePrompt(const std::string& line) {
    return {.title = "Give this panel its own arrangement",
            .message = "foobar2000 can't tell two panels apart by itself. Copy this line, then put it in place of the panel's line "
                       "in View > Layout > Edit Layout.\n\n" + line,
            .buttons = {"Copy Line", "Cancel"}, .cancel = 1};
}

JL_COMPONENT_END
