//
//  PanelControllerFind.cpp
//
//  Find in the playlist: the bar, the index it looks in, and the matches in the list.
//

#include "PanelControllerSides.h"

#include "FindIndex.h"

JL_COMPONENT_BEGIN(simplaylist)

void PanelController::openFind() {
    if (!m_find.open) {
        m_find.open = true;
        placeParts();
        takeListSize();
        m_find.model.reset();
        m_find.model.setText(m_find.text);
        m_find.revealOnReady = true;
        buildFindIndex();
        showMatches();
        placePill();
    }
    m_view->focus(PanelPart::FindBar);
}

FindBarState PanelController::findBar() const { return {m_find.text, m_find.model.statusText(), canStepFind()}; }

void PanelController::buildFindIndex() {
    if (m_find.cancel) m_find.cancel->store(true);
    m_find.cancel = std::make_shared<std::atomic<bool>>(false);
    const uint64_t generation = ++m_find.generation;
    const std::optional<PlaylistRef> &current = m_session->current();
    m_find.builtFor = current;
    if (!m_find.lane) m_find.lane = executor().makeLane("jl.simplaylist.find", Priority::Utility);
    FindIndexRequest request;
    request.playlist = current ? m_host->indexOf(*current) : SIZE_MAX;
    request.cancel = m_find.cancel;
    request.textOf = m_parts->findText;
    request.ready = m_alive.guard([this, generation](FindIndexPtr index) { findIndexReady(std::move(index), generation); });
    buildPlaylistFindIndex(executor(), *m_find.lane, *m_parts->closing, std::move(request));
}

void PanelController::findIndexReady(FindIndexPtr index, uint64_t generation) {
    if (!m_find.open || generation != m_find.generation) return;
    m_find.cancel.reset();
    m_find.model.setIndex(std::move(index));
    showMatches();
    if (std::exchange(m_find.revealOnReady, false)) revealMatch();
}

void PanelController::showMatches() {
    m_find.matches = {};
    for (uint32_t index : m_find.model.model().matches()) m_find.matches.add({(int64_t)index, (int64_t)index + 1});
    m_find.current = m_find.model.model().current();
    redraw();
    if (m_find.open) m_view->redraw(PanelPart::FindBar);
    m_view->commandsChanged();
}

void PanelController::revealMatch() {
    const int64_t row = m_find.current >= 0 ? m_rows.rowForPlaylistIndex(m_find.current) : -1;
    if (row >= 0) revealInMiddle(rowBox(row));
}

bool PanelController::stepFind(bool backward) {
    if (!m_find.open) return false;
    find::FindModel &model = m_find.model.model();
    if (!(backward ? model.previous() : model.next())) {
        m_view->beep();
        return true;
    }
    showMatches();
    revealMatch();
    return true;
}

void PanelController::findStepped(bool backward) {
    if (open()) stepFind(backward);
}

void PanelController::findEdited(std::string_view typed) {
    if (!open() || !m_find.open) return;
    m_find.text = typed;
    m_find.model.setText(typed);
    showMatches();
    revealMatch();
}

void PanelController::findClosed(bool selectsMatch) {
    if (open()) closeFind(selectsMatch);
}

void PanelController::closeFind(bool selectsMatch) {
    if (!m_find.open) return;
    const int64_t current = m_find.model.model().current();
    if (m_find.cancel) m_find.cancel->store(true);
    m_find.cancel.reset();
    m_find.generation++;
    m_find.rebuild.reset();
    if (m_view->scene().inWindow) m_view->focus(PanelPart::List);
    m_find.open = false;
    m_find.model.reset();
    m_find.builtFor.reset();
    showMatches();
    placeParts();
    takeListSize();
    placePill();
    if (selectsMatch) selectAndShow(current);
}

// The panel shows another playlist, or this one anew.
void PanelController::findShows() {
    if (!m_find.open) return;
    m_find.rebuild.reset();
    if (m_session->current() != m_find.builtFor) {
        m_find.model.reset();
        m_find.model.setText(m_find.text);
        m_find.revealOnReady = true;
        showMatches();
    }
    buildFindIndex();
}

JL_COMPONENT_END
