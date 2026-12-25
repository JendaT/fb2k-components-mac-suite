//
//  ColumnWidths.h
//  foo_simplaylist_mac
//
//  Fits a panel's columns to its width, and gives the header and the view the list they draw.
//
//  Two lists. The stored one is the layout's own objects, which scripts, persistence, reorder, remove and the chooser go by.
//  The display one is what the header and the view draw. In classic (no force fill) the display list is the stored one, and a
//  fit is fitStretch on it.
//
//  With force fill, the display list has the stored order and count, and only the fill column is replaced, by a copy whose
//  width takes the room the others leave, floored to the device pixel. The copy's width is never stored: it isn't in the
//  stored list. The copy stays in the list while the stored set holds, and only its width changes, so nothing swaps the
//  header's list mid-gesture.
//
//  Unit tested in tests/ColumnWidthsTests.cpp and the component's Tests/ColumnFitterTests.mm.
//

#pragma once

#include "Columns.h"

JL_COMPONENT_BEGIN(simplaylist)
namespace columns {

// Gives the stretch columns the room the others leave in available, keeping their proportions. The widths are always written: a
// move left out for being small leaves the columns wider than the panel. With no stretch column or no room left it changes
// nothing.
//
// The 1 pt threshold is only for the redraw. undrawn is how far the widths have moved in all since the last redraw, kept by the
// caller, because a slow drag moves them a little per call and what's on screen mustn't drift. True, and it starts over, once
// that's more than 1 pt.
bool fitStretch(const Columns &columns, double available, double &undrawn);

// The column that fills: the widest left-aligned one by its width, the first of equals; the last column if none is
// left-aligned.
std::optional<std::size_t> fillIndexOf(const Columns &columns);

class Fitter {
public:
    explicit Fitter(bool forceFill) : m_forceFill(forceFill) {}

    bool forceFill() const { return m_forceFill; }
    // What the header and the view draw, by the stored list's indices.
    const Columns &display() const { return m_display; }
    // The display list's copy, by index: none in classic, or with no columns.
    std::optional<std::size_t> fillIndex() const { return m_fill; }

    // The only call that replaces display, and the only one that picks the fill column.
    void setColumns(Columns stored);

    // The stretch fit on the stored columns, then the copy's width. True when the widths have moved more than 1 pt in all since
    // the last time, which is when a redraw is due: the fitter keeps that sum, and the copy's moves count toward it.
    bool fit(double available, double scale);
    // With force fill, the copy's width alone, for the room the stored widths leave now. The stored columns aren't touched.
    // Nothing in classic.
    void refill(double available, double scale);

    // A Display Style preview's hold (D179). A preview step from or to List hides or shows the group column, and the fit after
    // it writes the stretch widths for the new room into the stored columns. A fit to a wider room and back isn't the identity:
    // with the fixed columns past the narrower room the stretch ones stay as the wider fit left them, and stretch columns a drag
    // left short of the room (D148) are fitted to it. The hold keeps the stored widths, the copy's and the redraw sum as they
    // are now, and the room they're for. setColumns lets it go.
    void hold(double room);
    // Back to the held widths, the copy's and the redraw sum, if the room is the one they were held at and a hold is kept: what
    // the preview found at that room. True when a width moved, which is when a redraw is due. False, and nothing changed,
    // otherwise. The hold stays until release, the next hold or setColumns.
    bool restoreHeld(double room);
    // The preview is over: the hold and the welcome sheet's note go.
    void release();

    // The welcome sheet's session (D313), which leaves the panel in use while the sheet is up. After each of its steps, where it
    // left the stored list, its widths, the copy's and their room (only while a hold is kept). Before its next step, the keep and
    // the revert: if any of that moved since, the hold is taken again at this room as things are now, and the note with it: the
    // user's drag, another panel's or the editor's change (a new list from setColumns, which lets the hold go but keeps the
    // note), a refit for a new room. True when the hold was taken again; false, and nothing changed, with no note or nothing
    // moved. A menu's session notes nothing, so its hold never moves.
    void noteHeldStep(double room);
    bool holdAgainIfMoved(double room);

private:
    struct Widths {
        Columns of;
        double room = 0;
        std::vector<double> stored;
        double copy = 0;
    };
    Widths widthsNow(double room) const;
    double copyWidth() const { return m_fill ? m_display[*m_fill]->width : 0; }
    double updateCopy(double available, double scale);

    const bool m_forceFill;
    Columns m_stored, m_display;
    std::optional<std::size_t> m_fill;
    double m_undrawn = 0;  // how far fits have moved the columns since the last one worth a redraw
    std::optional<Widths> m_held;
    double m_heldUndrawn = 0;
    std::optional<Widths> m_noted;
};

}  // namespace columns
JL_COMPONENT_END
