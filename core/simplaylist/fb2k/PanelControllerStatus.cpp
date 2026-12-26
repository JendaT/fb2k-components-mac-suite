//
//  PanelControllerStatus.cpp
//
//  The status pill over the list, its list of operations, and what a screen reader is told.
//

#include "PanelControllerSides.h"

JL_COMPONENT_BEGIN(simplaylist)

status::PanelFacts PanelController::statusFacts(const std::optional<PlaylistRef> &active) const {
    status::PanelFacts facts;
    facts.drawOrder = m_drawOrder;
    if (!open()) return facts;
    const PanelScene scene = m_view->scene();
    facts.visible = scene.shown();
    facts.chromeNone = m_params.chrome == PanelChrome::None;
    facts.followsActive = m_session->followsActive();
    facts.showsActive = facts.followsActive || (active && m_session->current() == active);
    facts.keyWindow = scene.windowActive;
    return facts;
}

void PanelController::statusPanelsChanged() {
    if (m_parts->status) m_parts->status->queuePanelsChanged();
}

// The pill keeps to the list's lower right corner. A list too small for it hides it, and closes what it had opened.
void PanelController::placePill() {
    std::optional<Rect> frame;
    if (m_pill.showsLine()) {
        const auto place = status::pillFrame({0, 0, m_laid.w, m_laid.h}, status::pillWidth(m_pill.line(), m_view->measurer()), m_view->overlayBars());
        m_pill.setRoom(place.has_value());
        if (place) {
            const double bottom = m_frames.list.y + m_laid.h - place->y;   // the frame's y is from below
            frame = Rect{m_frames.list.x + place->x, bottom - place->height, place->width, place->height};
        }
    }
    if (!frame) closeStatusList();
    if (std::exchange(m_pillFrame, frame) != frame) m_view->placePill(frame);
    if (frame) tellPillTip();
}

void PanelController::tellPillTip() {
    const ToolTip tip{m_pill.line().text, {0, 0, m_pillFrame->w, m_pillFrame->h}};
    if (tip.text == m_pillTip.text && tip.over == m_pillTip.over) return;
    m_pillTip = tip;
    m_view->setToolTip(PanelPart::StatusPill, tip.text, tip.over);
}

void PanelController::showLine(const status::Line &line, bool stale) {
    if (!open()) return;
    if (m_pill.show(line, stale)) m_view->redraw(PanelPart::StatusPill);
    placePill();
}

void PanelController::hidePill() {
    m_pill.hide();
    if (open()) placePill();
}

status::PillPlan PanelController::pillPlan(Size size) const {
    if (!open() || !m_pill.hasContent()) return {};
    return status::pillPlan(size, m_pill.line(), m_pill.stale(), m_view->measurer());
}

void PanelController::openStatusList() {
    if (m_listOpen || m_pill.hidden() || !m_inPlace || !m_parts->status) return;
    m_listOpen = true;
    m_statusItems.clear();
    m_parts->status->pillWillOpen(m_drawOrder);   // brings setStatusItems()
    if (m_listOpen && m_statusItems.empty()) setStatusItems({});
}

bool PanelController::pillPressed() {
    if (!open()) return false;
    if (m_listOpen) {
        closeStatusList();
    } else {
        openStatusList();
    }
    return m_listOpen;
}

void PanelController::setStatusItems(const std::vector<status::Item> &items) {
    m_statusItems = items;
    if (!m_listOpen || !open()) return;
    const LocalCalendar &calendar = *m_parts->services.calendar;
    const WallTime today = m_parts->services.clock->wall();
    m_view->showStatusList(status::listRows(items, [&](std::int64_t ms) {
        const WallTime at{std::chrono::duration_cast<WallTime::duration>(Millis(ms))};
        const bool isToday = calendar.local(at).date == calendar.local(today).date;
        return (isToday ? m_parts->times : m_parts->datedTimes)->displayDate(at);
    }));
}

void PanelController::closeStatusList() {
    if (m_listOpen && open()) m_view->showStatusList({});
}

void PanelController::statusListClosed(std::optional<double> pressTime) {
    if (!std::exchange(m_listOpen, false)) return;
    m_pill.listClosed(pressTime);
    if (m_parts->status) m_parts->status->pillDidClose();
}

void PanelController::panelWentAway() {
    closeStatusList();
    if (m_pill.panelGone() && m_parts->status && m_drawOrder != status::kNoPanel) m_parts->status->pillPanelGone(m_drawOrder);
}

std::string PanelController::spoken(PanelPart part) const {
    if (!open()) return {};
    if (part == PanelPart::StatusPill) return m_pill.hidden() ? std::string() : status::pillSpoken(m_pill.line());
    if (part != PanelPart::List || style() != kDisplayStyleList || m_rows.headerDisplayStyle() != 3 || m_groupWidth <= 0) return {};
    return artCaption(m_rows.rowForPlaylistIndex(m_selection.focus));
}

JL_COMPONENT_END
