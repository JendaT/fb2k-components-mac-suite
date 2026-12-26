//
//  PanelControllerBand.cpp
//
//  The band over a panel that a layout has bound to one playlist, or to the Browser or Now Playing: its name, what is
//  missing, and the button for it; and the Browser's Back (S52).
//

#include "PanelControllerSides.h"
#include "SDKGuard.h"

#include "simplaylist/BrowsingOffered.h"
#include "simplaylist/OpenPathMarks.h"
#include "simplaylist/RoleBandPlan.h"
#include "simplaylist/RolePanelPlan.h"

JL_COMPONENT_BEGIN(simplaylist)

namespace {

constexpr Millis kNoteTime{3000};

}  // namespace

size_t PanelController::bandPlaylist() const {
    const std::optional<PlaylistRef> &current = m_session->current();
    return current ? m_host->indexOf(*current) : SIZE_MAX;
}

void PanelController::refreshBand() {
    if (!open() || !hasBand()) return;
    m_bandBack = {};
    if (m_target.role) {
        SPL_SCOPE(band);
        refreshRoleBand();
        return;
    }
    pfc::string8 name;
    const size_t index = bandPlaylist();
    const bool found = index != SIZE_MAX && playlist_manager::get()->playlist_get_name(index, name);
    showBand(found ? RoleBandState::Name : RoleBandState::NotFound, name.c_str(), false);
}

RolePanelPlan PanelController::rolePlan() {
    const PanelRole role = m_target.panelRole;
    BrowsingVerbs *browsing = m_parts->browsing;
    RolePanelFacts facts;
    facts.routerApplied = browsing && browsing->routerApplied();
    facts.browsingOn = facts.routerApplied && browsing->browsingOn();
    facts.found = facts.browsingOn && m_target.role->resolve();
    facts.ownerRecorded = facts.browsingOn && !facts.found && browsing->ownerRecorded(role);
    const size_t index = facts.found ? bandPlaylist() : SIZE_MAX;
    if (index != SIZE_MAX) {
        auto manager = playlist_manager::get();
        facts.hasTracks = manager->playlist_get_item_count(index) > 0;
        if (role == PanelRole::NowPlaying) {
            t_size playlist = SIZE_MAX, item = SIZE_MAX;
            facts.playingHere = manager->get_playing_item_location(&playlist, &item) && playlist == index;
        }
    }
    return rolePanelPlan(role, facts);
}

void PanelController::refreshRoleBand() {
    const RolePanelPlan plan = rolePlan();
    // By the plan, so it stays under the note. A Show and a Back change the Browser's tracks, which refreshes this.
    const bool browser = plan.band == RoleBandState::Browser;
    m_bandBack = {browser, browser && m_parts->browsing->canGoBack()};
    if (!roleBandSaves(plan.band)) {
        m_bandNote.clear();
        showBand(plan.band, {}, plan.save);
        return;
    }
    if (!m_bandNote.empty()) {
        showBand(RoleBandState::Saved, m_bandNote, plan.save);
        return;
    }
    const size_t index = bandPlaylist();
    showBand(plan.band, index != SIZE_MAX ? m_parts->browsing->heldLabel(index) : std::string(), plan.save);
}

void PanelController::showBand(RoleBandState state, std::string_view label, bool canSave) {
    RoleBandText said = roleBandText(state, label, canSave);
    m_band = state;
    m_bandText = std::move(said.text);
    m_bandButton = {std::move(said.button), {}};
    if (!m_bandButton.title.empty() && roleBandSaves(state)) m_bandButton.toolTip = kBandSaveToolTip;
    m_view->redraw(PanelPart::Band);
}

RoleBandPlan PanelController::bandPlan(Size size, std::optional<Rect> button) const {
    if (!open()) return {};
    const std::optional<Rect> back = m_bandBack.shown ? roleBandBack(size, button) : std::nullopt;
    return roleBandPlan(size, headerSize(), m_bandText, button, back, m_view->measurer());
}

void PanelController::bandPressed() {
    if (!open() || !m_target.role || m_bandButton.title.empty()) return;
    if (m_band == RoleBandState::BrowsingOff) {
        ui_control::get()->show_preferences(m_parts->behaviorPage);
    } else if (roleBandSaves(m_band)) {
        saveRolePlaylist();
    } else {
        createRolePlaylist();
    }
}

void PanelController::saveRolePlaylist() {
    if (closing()) return;
    const RolePanelPlan plan = rolePlan();
    const size_t index = bandPlaylist();
    if (!plan.save || index == SIZE_MAX) return;
    const std::string name = roleSaveName(plan.band, m_parts->browsing->heldLabel(index));
    if (!m_parts->browsing->save(index, name)) return;
    m_bandNote = name;
    refreshBand();
    m_bandNoteEnd = executor().after(kNoteTime, [this] {
        if (closing()) return;
        m_bandNote.clear();
        refreshBand();
    });
}

void PanelController::createRolePlaylist() {
    if (closing()) return;
    m_parts->browsing->ensure(m_target.panelRole, RoleEnsure::UserAsked);
    roleTargetChanged();
}

// The band's button's and the key's: the screen the Browser showed before. A beep when it can't be written, a locked Browser's.
void PanelController::goBackInBrowser() {
    if (!open() || closing()) return;
    runGuarded("Back in the Browser", [&] {
        if (!m_parts->browsing || !m_parts->browsing->goBack()) m_view->beep();
    });
}

void PanelController::roleTargetChanged() {
    m_target.role->invalidate();
    if (m_session->openIfDifferent()) playlistOpened();
    refreshBand();
}

// A turn later, as a panel that opens is still being made, and a layout may open more than one.
void PanelController::scheduleRoleEnsure() {
    hop([this] { ensureRole(); });
}

void PanelController::ensureRole() {
    if (!open() || closing()) return;
    m_target.role->invalidate();
    if (!rolePlan().ensurePanelOpen) return;
    m_parts->browsing->ensure(m_target.panelRole, RoleEnsure::PanelOpen);
    roleTargetChanged();
}

JL_COMPONENT_END
