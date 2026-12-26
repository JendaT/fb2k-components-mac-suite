//
//  NotePapers.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/NotePapers.h"

#include "simplaylist/TextPlaces.h"

#include <algorithm>
#include <cmath>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

NotePapers::NotePapers(const LayoutModel &layout, const PaintState &state, double stickyLine)
    : layout_(layout), inRows_(state.notes), over_(state.notesOver), list_(layout, state.metrics), line_(stickyLine),
      left_(noteLeft(layout, state)),
      // In the part of the list a panel shows before it is scrolled sideways.
      right_(std::min(state.metrics.view.w, state.visibleWidth)), bottom_(state.metrics.view.h) {}

Rect NotePapers::over(size_t number) const {
    const ShownNote &note = over_[number];
    if (note.at >= layout_.itemCount) return {};
    size_t place = 0;
    while (place < number && over_[number - place - 1].at == note.at) place++;
    return stickyPaperOver(list_.rowBox(layout_.rowForPlaylistIndex(note.at)), left_, right_, bottom_, note.look, line_, (int)place);
}

std::optional<NotePapers::Paper> NotePapers::of(uint64_t id) const {
    for (size_t i = 0; i < over_.size(); i++) {
        if (over_[i].id == id) return Paper{&over_[i], true, over(i)};
    }
    for (size_t i = 0; i < inRows_.size(); i++) {
        const ShownNote &note = inRows_[i];
        if (note.id != id) continue;
        const Rect box = note.isSticky() ? stickyPaperInRow(list_.rowBox(layout_.rowForNote((int64_t)i)), left_, note.look) : Rect{};
        return Paper{&note, false, box};
    }
    return std::nullopt;
}

const ShownNote *NotePapers::overTrackAt(Point at) const {
    for (size_t i = over_.size(); i-- > 0;) {
        if (over(i).contains(at)) return &over_[i];
    }
    return nullptr;
}

void NotePress::begin(const NotePapers &papers, uint64_t id, Point at, int clicks) {
    const auto paper = papers.of(id);
    m_id = id;
    m_part = paper ? paper->partAt(at) : NotePart::Beside;
    if (clicks < 2) m_folded = false;
    if (m_part != NotePart::Corner) return;
    m_from = at;
    m_look = paper->note->look;
    m_width = paper->box.w;
}

std::optional<NoteLook> NotePress::drag(const NotePapers &papers, Point at, double stickyLine) const {
    const auto paper = m_part == NotePart::Corner ? papers.of(m_id) : std::nullopt;
    if (!paper) return std::nullopt;
    const double wider = paper->over ? m_from.x - at.x : at.x - m_from.x;
    NoteLook look = m_look;
    // Less is a hand that only means the height.
    if (std::abs(wider) >= 3) look.width = (int)std::lround(m_width + wider);
    look.lines += (int)std::lround((at.y - m_from.y) / stickyLineHeight(stickyLine));
    look = allowedLook(look);
    return look == paper->note->look ? std::nullopt : std::optional(look);
}

NotePress::Outcome NotePress::end(const NotePapers &papers, Point at, int clicks) {
    const NotePart part = std::exchange(m_part, NotePart::Beside);
    const auto paper = papers.of(m_id);
    if (!paper) return {};
    NoteLook look = paper->note->look;
    if (part == NotePart::Corner && look != m_look) return {.look = look};
    if (part == NotePart::Button && clicks == 1) {
        if (paper->partAt(at) != NotePart::Button) return {};
        look.collapsed = !look.collapsed;
        m_folded = look.collapsed;
        return {.look = look};
    }
    return {.edits = clicks == 2 && !m_folded};
}

JL_COMPONENT_END
