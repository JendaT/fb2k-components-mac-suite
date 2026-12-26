//
//  OpenPanels.cpp
//

#include "OpenPanels.h"

#include <algorithm>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

// Its number alone, which needs no playlist.
status::PanelId idOf(const OpenPanel &panel) { return panel.statusFacts(std::nullopt).drawOrder; }

}  // namespace

void OpenPanels::add(const std::shared_ptr<OpenPanel> &panel) {
    if (!holds(panel.get())) m_panels.push_back({panel.get(), panel});
}

void OpenPanels::remove(const OpenPanel *panel) {
    std::erase_if(m_panels, [&](const Entry &entry) { return entry.key == panel; });
}

bool OpenPanels::holds(const OpenPanel *panel) const {
    return std::any_of(m_panels.begin(), m_panels.end(), [&](const Entry &entry) { return entry.key == panel; });
}

std::vector<std::shared_ptr<OpenPanel>> OpenPanels::alive() const {
    std::vector<std::shared_ptr<OpenPanel>> panels;
    for (const Entry &entry : m_panels) {
        if (std::shared_ptr<OpenPanel> panel = entry.panel.lock()) panels.push_back(std::move(panel));
    }
    return panels;
}

std::vector<std::shared_ptr<EventPanel>> OpenPanels::all() {
    const std::vector<std::shared_ptr<OpenPanel>> panels = alive();
    return {panels.begin(), panels.end()};
}

BackgroundBuilder::Panels OpenPanels::forBuilder() {
    BackgroundBuilder::Panels all;
    for (const auto &panel : alive()) {
        all.specs.push_back(panel->buildSpec());
        if (!panel->idleForBuild()) all.idle = false;
    }
    return all;
}

bool OpenPanels::browserOnScreen() {
    const auto panels = alive();
    return std::any_of(panels.begin(), panels.end(), [](const auto &panel) { return panel->showsBrowserOnScreen(); });
}

std::vector<status::PanelFacts> OpenPanels::facts() {
    const std::optional<PlaylistRef> active = m_active();
    std::vector<status::PanelFacts> facts;
    for (const auto &panel : alive()) facts.push_back(panel->statusFacts(active));
    return facts;
}

bool OpenPanels::anyDrawn() {
    const auto panels = alive();
    return std::any_of(panels.begin(), panels.end(), [](const auto &panel) { return idOf(*panel) != status::kNoPanel; });
}

std::shared_ptr<OpenPanel> OpenPanels::withId(status::PanelId panel) const {
    if (panel == status::kNoPanel) return nullptr;
    // The pill's own is found while it closes, too: it has left the list by then.
    if (const auto current = m_pill.lock(); current && idOf(*current) == panel) return current;
    for (const auto &one : alive()) {
        if (idOf(*one) == panel) return one;
    }
    return nullptr;
}

status::PanelId OpenPanels::pillPanel() {
    const auto panel = m_pill.lock();
    return panel ? idOf(*panel) : status::kNoPanel;
}

void OpenPanels::closePopover() {
    if (const auto panel = m_pill.lock()) panel->closeStatusList();
}

void OpenPanels::hidePill() {
    if (const auto panel = m_pill.lock()) panel->hidePill();
}

void OpenPanels::showLine(status::PanelId panel, const status::Line &line, bool stale) {
    if (const auto to = withId(panel)) to->showLine(line, stale);
}

bool OpenPanels::setPillPanel(status::PanelId panel, bool) {
    m_pill = withId(panel);
    return !m_pill.expired();
}

void OpenPanels::setItems(const std::vector<status::Item> &items) {
    if (const auto panel = m_pill.lock()) panel->setStatusItems(items);
}

JL_COMPONENT_END
