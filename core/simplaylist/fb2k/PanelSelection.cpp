//
//  PanelSelection.cpp
//  foo_simplaylist_mac
//

#include "PanelSelection.h"

#include <algorithm>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

// Never destroyed, so that a panel let go of at exit still finds them.
std::vector<PanelSelection *> &panels(bool bound) {
    static auto *const all = new std::vector<PanelSelection *>[2];
    return all[bound ? 1 : 0];
}

ui_selection_holder::ptr newHolder() {
    auto manager = ui_selection_manager::tryGet();
    return manager.is_valid() ? manager->acquire() : ui_selection_holder::ptr();
}

}  // namespace

PanelSelection::PanelSelection(Host host) : m_host(std::move(host)) { panels(m_host.bound).push_back(this); }

void PanelSelection::leave() { std::erase(panels(m_host.bound), this); }

void PanelSelection::follow(SelectionMoment moment) { followSelection(moment, scene(), *this); }

// With no bound panel nothing is asked: every answer is then the same whatever has the focus, but for a panel that let go
// of tracking while one existed, which takes it back.
SelectionScene PanelSelection::scene() const {
    SelectionScene scene;
    scene.letGo = m_letGo;
    const std::vector<PanelSelection *> &bound = panels(true);
    if (bound.empty()) return scene;
    scene.bound = m_host.bound;
    scene.firstResponder = m_host.focused();
    scene.boundPanels = true;
    scene.boundFirstResponder = std::any_of(bound.begin(), bound.end(), [](const PanelSelection *panel) { return panel->m_host.focused(); });
    return scene;
}

bool PanelSelection::acquire() {
    if (!m_holder.is_valid()) m_holder = newHolder();
    return m_holder.is_valid();
}

// Told again at every switch and new track, to reclaim it from another component's set on its own holder. On the host
// 2.26 a call on a holder that already tracks does nothing.
void PanelSelection::trackPlaylistSelection() {
    if (!acquire()) return;
    m_holder->set_playlist_selection_tracking();
    m_tracks = true;
    m_letGo = false;
}

// The old one goes only after the call, so a holder is held throughout and the host never clears the selection.
void PanelSelection::trackPlaylistSelectionAnew() {
    ui_selection_holder::ptr fresh = newHolder();
    if (!fresh.is_valid()) return;
    fresh->set_playlist_selection_tracking();
    m_holder = fresh;
    m_tracks = true;
    m_letGo = false;
}

void PanelSelection::letGoOfTracking() {
    if (!m_tracks) return;
    ui_selection_holder::ptr quiet = newHolder();
    if (!quiet.is_valid()) return;
    m_holder = quiet;
    m_tracks = false;
    m_letGo = true;
}

// None selected is set too, as tracking shows an empty selection. Then the panels on the active playlist let go of
// tracking, or the host would put the active playlist's selection over these tracks at its next change there.
void PanelSelection::setOwnSelection() {
    const std::optional<size_t> playlist = m_host.playlist();
    if (!playlist) return;
    metadb_handle_list selected;
    playlist_manager::get()->playlist_get_selected_items(*playlist, selected);
    if (!acquire()) return;
    m_holder->set_selection(selected);
    const std::vector<PanelSelection *> others = panels(false);
    for (PanelSelection *other : others) other->follow(SelectionMoment::BoundPanelSet);
}

JL_COMPONENT_END
