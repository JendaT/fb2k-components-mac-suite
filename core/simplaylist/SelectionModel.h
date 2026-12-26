//
//  SelectionModel.h
//  foo_simplaylist_mac
//
//  Pure selection/focus/anchor state machine for the playlist view: only the
//  multi-select math (single/extend/toggle, group clicks, keyboard focus
//  navigation) over playlist indices, so it can be unit-tested without a view
//  or a running host.
//
//  Row navigation (skipping header/subgroup/padding rows) is computed against
//  the LayoutModel supplied at init, which outlives this. Methods mutate state
//  only; the owning view is responsible for telling the host, scrolling, and
//  redraw.
//

#pragma once

#include "GroupLayout.h"
#include "common/Base.h"
#include "common/Collections.h"

#include <cstdint>
#include <functional>
#include <memory>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

class LayoutModel;

// What a press's owner knows a track by again after the playlist changes. Opaque here: only two are compared, and only
// those of one owner.
struct PressedTrack {
    virtual ~PressedTrack() = default;
    virtual bool same(const PressedTrack &other) const = 0;
};
using PressedTrackPtr = std::shared_ptr<const PressedTrack>;

class SelectionModel {
public:
    explicit SelectionModel(const LayoutModel &layout) : m_layout(layout) {}

    int64_t focus = -1;   // playlist index, -1 = none

    const IndexSet &selected() const { return m_selected; }  // playlist indices

    // The shift-selection anchor, -1 = none. Set to -1 it is just none: the next extend selects one track.
    int64_t anchor() const { return m_anchor; }
    void setAnchor(int64_t index);
    // The anchor is an index, and an edit of the playlist can leave another track there. After a change of the selection
    // the owner names the anchor's track, known as a press's is; when the tracks may have changed, the anchor stays only if
    // trackAt gives its index the same one. One dropped here is the focused track at the next extend, asked for then, as
    // the focus follows an edit later.
    void noteAnchorTrack(PressedTrackPtr track);
    void keepAnchorIfTrackIsAt(const std::function<PressedTrackPtr(int64_t index)> &trackAt);
    // The anchor an extend starts from now, or -1.
    int64_t anchorForExtend();

    // Single click / shift-click on a track. With extend and a valid anchor,
    // replaces the selection with the anchor..index range; otherwise selects just
    // the index and moves the anchor. Focus follows the index in both cases.
    void select(int64_t index, bool extend);

    // Cmd-click on a track: toggles membership. Focus and anchor are untouched.
    void toggle(int64_t index);

    // Additive range selection (no anchor/focus change).
    void add(IndexRange range);

    // The host's selection taken over. No anchor/focus change.
    void replace(IndexSet indices) { m_selected = std::move(indices); }

    // Select all tracks (additive, like the original). No anchor/focus change.
    void selectAll();

    // Clear the selection. Anchor and focus are untouched (original semantics).
    void deselectAll() { m_selected.clear(); }

    // Click on a group header / album-art column. range is the group's playlist
    // index range. Cmd toggles the whole group; shift (with a valid anchor)
    // extends from the anchor to the group's far edge; otherwise the group
    // replaces the selection and the anchor moves to its first track. Focus moves
    // to the group's first track in all cases. Nothing for an empty range.
    void clickGroup(IndexRange range, bool command, bool shift);

    // A press on a track, held until the mouse is done with it: what a double-click plays, and what a click
    // held for the mouse coming up selects. Held as a playlist index, as a row can be another track by then:
    // a window's correction renumbers every row with the mouse down, and no track moves. track is what the
    // owner knows the track by again, or null if it can't tell. It replaces any press before it, and what
    // that held.
    void press(int64_t index, PressedTrackPtr track);
    // The press is a plain click on a track already in a multi-selection: the mouse coming up decides, as a
    // drag of them all may start first. Nothing if nothing's pressed.
    void holdClickOnPress() { m_clickHeld = m_pressed >= 0; }
    // The playlist may have changed: the press, and what it holds, stay only if trackAt gives the pressed
    // index the track that was pressed. A press with no track goes. trackAt isn't called with none.
    void keepPressIfTrackIsAt(const std::function<PressedTrackPtr(int64_t index)> &trackAt);
    // A drag began: the click held isn't one.
    void dropHeldClick() { m_clickHeld = false; }
    // The mouse is done with the press, or a new one starts: the press and what it holds go.
    void dropPress();
    // The playlist index pressed, or -1.
    int64_t pressed() const { return m_pressed; }
    // The mouse came up. Selects what's held as a single click would, and says whether it did: there may
    // be nothing held, or nothing at that index any more. No click's held after this either way, and the
    // press stays for a double-click.
    bool commitHeldClick();

    // Keyboard navigation by `delta` display rows from the current focus,
    // skipping header/subgroup/padding rows (searching forward in the movement
    // direction, then backward from the target). Updates selection, anchor and
    // focus like the original view logic. Returns the display row the view should
    // scroll to, or -1 if no move happened.
    int64_t moveFocusBy(int64_t delta, bool extend);

private:
    void selectOnly(int64_t first, int64_t last);  // inclusive, in either order

    const LayoutModel &m_layout;
    IndexSet m_selected;
    int64_t m_anchor = -1;
    PressedTrackPtr m_anchorTrack;
    bool m_anchorLost = false;  // an edit took it: the focus stands in
    int64_t m_pressed = -1;
    PressedTrackPtr m_pressedTrack;
    bool m_clickHeld = false;  // the press is a click waiting for the mouse to come up
};

JL_COMPONENT_END
