//
//  ColumnWidths.cpp
//  foo_simplaylist_mac
//
//  See ColumnWidths.h.
//

#include "ColumnWidths.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(simplaylist)
namespace columns {

bool fitStretch(const Columns &columns, double available, double &undrawn) {
    double fixedWidth = 0;
    Columns stretching;
    for (const ColumnPtr &column : columns) {
        if (column->stretch) stretching.push_back(column);
        else fixedWidth += column->width;
    }
    if (stretching.empty()) return false;

    // The remaining space in proportion, to preserve user-adjusted column ratios
    const double remaining = available - fixedWidth;
    if (remaining <= 0) return false;
    double total = 0;
    for (const ColumnPtr &column : stretching) total += column->width;
    for (const ColumnPtr &column : stretching) {
        const double proportion = total > 0 ? column->width / total : 1.0 / (double)stretching.size();
        const double width = remaining * proportion;
        undrawn += std::fabs(column->width - width);
        column->width = width;
    }

    if (undrawn <= 1.0) return false;
    undrawn = 0;
    return true;
}

std::optional<std::size_t> fillIndexOf(const Columns &columns) {
    if (columns.empty()) return std::nullopt;
    std::optional<std::size_t> widest;
    for (std::size_t i = 0; i < columns.size(); i++) {
        if (columns[i]->alignment != Alignment::Left) continue;
        if (!widest || columns[i]->width > columns[*widest]->width) widest = i;
    }
    return widest.value_or(columns.size() - 1);
}

void Fitter::setColumns(Columns stored) {
    // The hold goes; a welcome sheet's note stays, and reads the new list as moved.
    m_held.reset();
    m_stored = std::move(stored);
    m_display = m_stored;
    m_fill = m_forceFill ? fillIndexOf(m_stored) : std::nullopt;
    if (m_fill) m_display[*m_fill] = copied(m_stored[*m_fill]);
}

// Sets the copy's width for the room the stored widths leave, and says how far it moved. The device-pixel floor keeps the sum
// from going a hair over the room, which would bring up a horizontal scroller: the gap is under one pixel.
double Fitter::updateCopy(double available, double scale) {
    double others = 0;
    for (std::size_t i = 0; i < m_stored.size(); i++) {
        if (i != *m_fill) others += m_stored[i]->width;
    }
    if (!(scale > 0)) scale = 1;
    const double filled = std::floor((available - others) * scale) / scale;
    const double stored = m_stored[*m_fill]->width;
    Column &copy = *m_display[*m_fill];
    const double before = copy.width;
    copy.width = stored > filled ? stored : filled;
    return std::fabs(before - copy.width);
}

bool Fitter::fit(double available, double scale) {
    const bool redraw = fitStretch(m_stored, available, m_undrawn);
    if (!m_fill) return redraw;
    const double moved = updateCopy(available, scale);
    // The stretch fit's redraw shows the copy's move too, and its sum has just started over.
    if (redraw) return true;
    m_undrawn += moved;
    if (m_undrawn <= 1.0) return false;
    m_undrawn = 0;
    return true;
}

void Fitter::refill(double available, double scale) {
    if (m_fill) updateCopy(available, scale);
}

Fitter::Widths Fitter::widthsNow(double room) const {
    Widths now;
    now.of = m_stored;
    now.room = room;
    for (const ColumnPtr &column : m_stored) now.stored.push_back(column->width);
    now.copy = copyWidth();
    return now;
}

void Fitter::hold(double room) {
    m_held = widthsNow(room);
    m_heldUndrawn = m_undrawn;
}

bool Fitter::restoreHeld(double room) {
    if (!m_held || room != m_held->room) return false;
    bool moved = false;
    for (std::size_t i = 0; i < m_stored.size(); i++) {
        if (m_stored[i]->width == m_held->stored[i]) continue;
        m_stored[i]->width = m_held->stored[i];
        moved = true;
    }
    if (m_fill && copyWidth() != m_held->copy) {
        m_display[*m_fill]->width = m_held->copy;
        moved = true;
    }
    m_undrawn = m_heldUndrawn;
    return moved;
}

void Fitter::release() {
    m_held.reset();
    m_noted.reset();
}

void Fitter::noteHeldStep(double room) {
    if (m_held) m_noted = widthsNow(room);
}

bool Fitter::holdAgainIfMoved(double room) {
    if (!m_noted) return false;
    // A hold let go since (setColumns, even of the same list) counts as moved.
    const Widths now = widthsNow(room);
    if (m_held && m_noted->of == now.of && m_noted->room == now.room && m_noted->stored == now.stored && m_noted->copy == now.copy) {
        return false;
    }
    hold(room);
    noteHeldStep(room);
    return true;
}

}  // namespace columns
JL_COMPONENT_END
