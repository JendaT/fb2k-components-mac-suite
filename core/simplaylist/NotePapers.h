//
//  NotePapers.h
//  foo_simplaylist_mac
//
//  Where the papers of a list's sticky notes are, in their own rows or over tracks, what of one the mouse is on, and what a
//  press, a drag of the corner and a click do. Points of the document.
//

#pragma once

#include "simplaylist/NoteLook.h"
#include "simplaylist/RowPaintPlan.h"

#include <cstdint>
#include <optional>
#include <span>

JL_COMPONENT_BEGIN(simplaylist)

// For one question or one draw. Keeps the layout and the notes only by reference.
class NotePapers {
public:
    NotePapers(const LayoutModel &layout, const PaintState &state, double stickyLine);

    // By PaintState::notesOver, the last on top. Empty with no room.
    Rect over(size_t number) const;

    struct Paper {
        const ShownNote *note = nullptr;
        bool over = false;
        Rect box;       // empty for a note of another style, and with no room

        NotePart partAt(Point at) const { return stickyPartAt(box, note->look, over, at); }
    };
    std::optional<Paper> of(uint64_t id) const;   // none: it isn't shown
    // The top one over a track there: nothing under it is the mouse's.
    const ShownNote *overTrackAt(Point at) const;

private:
    const LayoutModel &layout_;
    const std::span<const ShownNote> inRows_, over_;
    const ListGeometry list_;
    const double line_;
    double left_, right_, bottom_;
};

// A press on a note, until the mouse is let go. The next one needs to know what this one did.
class NotePress {
public:
    // id: of a note that is gone or of none too; such a press does nothing.
    void begin(const NotePapers &papers, uint64_t id, Point at, int clicks);
    // The corner's drag: the width goes with the mouse, the height by whole lines. None: nothing new.
    std::optional<NoteLook> drag(const NotePapers &papers, Point at, double stickyLine) const;

    struct Outcome {
        std::optional<NoteLook> look;   // to be saved. After a drag it's the one shown
        bool edits = false;
    };
    Outcome end(const NotePapers &papers, Point at, int clicks);

    bool onCorner() const { return m_part == NotePart::Corner; }

private:
    uint64_t m_id = 0;
    NotePart m_part = NotePart::Beside;
    // The corner's: where the drag began, and the note's look and drawn width then.
    Point m_from;
    NoteLook m_look;
    double m_width = 0;
    bool m_folded = false;   // the last single click folded a note away, so a second one there doesn't open it
};

JL_COMPONENT_END
