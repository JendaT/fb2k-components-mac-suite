//
//  GroupColumnShown.h
//  foo_simplaylist_mac
//
//  The group column one panel shows, and when its width is stored: the rules SimPlaylistColumnsController, the one
//  writer of the width on the panel's view and header, goes by. The width shown is the stored one, or a gesture's
//  (a header drag, a Ctrl+scroll) ahead of it until the gesture ends and stores it. While the display style has no group
//  column (Rows and Grid, D173) the panel shows 0, which is never stored, takes no gesture, and shows the stored width
//  again when the column comes back.
//
//  Header-only, no SDK and no Foundation. Tested by tests/GroupColumnShownTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <optional>

JL_COMPONENT_BEGIN(simplaylist)

class GroupColumnShown {
public:
    // What the panel shows for this stored width: it, or 0 while hidden.
    double widthFor(double stored) const { return m_hidden ? 0 : stored; }

    // What's stored may have moved (another panel, a settings change): the width to show, none while a gesture on this
    // panel is ahead of it, as its end will store what it shows.
    std::optional<double> storedMoved(double stored) const {
        if (m_gesture) return std::nullopt;
        return widthFor(stored);
    }

    // A gesture's tick: the width to show, none while hidden. A gesture is under way from here to its end.
    std::optional<double> tick(double width) {
        if (m_hidden) return std::nullopt;
        m_gesture = true;
        return width;
    }

    // A gesture's end, or a header drag's, which may come with no tick: whether the width shown is to be stored, and the
    // other panels told. Never while hidden, when what's shown is 0.
    bool end() {
        if (m_hidden) return false;
        m_gesture = false;
        return true;
    }

    // For on_quit: whether a gesture's width is still to be stored. Once.
    bool endForQuit() {
        if (!m_gesture || m_hidden) return false;
        m_gesture = false;
        return true;
    }

    // The style hides or shows the column: the width to show, none when that changes nothing. A gesture under way when
    // it hides is the caller's to end first, while its width is still shown (gestureActive); one still marked under way
    // here is dropped, as a gesture whose end came after on_quit is.
    std::optional<double> setHidden(bool hidden, double stored) {
        if (hidden == m_hidden) return std::nullopt;
        m_hidden = hidden;
        if (hidden) m_gesture = false;
        return widthFor(stored);
    }

    bool hidden() const { return m_hidden; }
    bool gestureActive() const { return m_gesture; }

private:
    bool m_hidden = false;
    bool m_gesture = false;
};

JL_COMPONENT_END
