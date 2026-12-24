//
//  SourceWalk.h
//  foo_simplaylist_mac
//
//  Down, Up and Tab in the search field, and Up in the Browser under it (unified-search design S49):
//  - Down moves the mark to the next source while several are visible; on the last one, or with one source or no text, it
//    goes to the tracks. Up moves it back; at the first source the key is AppKit's.
//  - A walk starts at the first Down that moves the mark. It remembers the mark from before that, which putBack() restores
//    once the walk has gone on to the tracks. Anything else that ends it (Return, Left or Right, a click, another text, the
//    focus gone) leaves the mark where it is.
//  - Only a fresh key without Command, Shift, Option or Control does any of it, never while an input method composes.
//
//  Header-only, no SDK and no Foundation. Tested by tests/SourceWalkTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//

#pragma once

#include "SearchSession.h"
#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

struct SourceKey {
    bool held = false;       // a held key's repeat
    bool modified = false;   // with Command, Shift, Option or Control
    bool composing = false;  // the field's editor has marked text
};

enum class SourceMove {
    AppKit,   // not the element's: the field editor takes it
    Nothing,  // taken, and nothing is done
    Stepped,  // the mark moved
    Tracks,   // on to the tracks
};

class SourceWalk {
public:
    // Down (+1) or Up (-1) in the field. sources: how many are visible for its text, 0 with none. marks holds the mark
    // (SearchSession::Session, or the host's session around it); null before there is one.
    template <class Marks>
    SourceMove key(int delta, SourceKey key, size_t sources, Marks *marks) {
        if (key.composing || key.modified) return SourceMove::AppKit;
        const bool several = marks && sources > 1;
        if (delta < 0) {
            if (!several) return SourceMove::AppKit;
            if (key.held) return SourceMove::Nothing;
            return marks->moveMark(-1) ? SourceMove::Stepped : SourceMove::AppKit;
        }
        if (key.held) return SourceMove::Nothing;
        if (several) {
            SearchSession::Mark before = marks->mark();
            if (marks->moveMark(+1)) {
                if (!m_before) m_before = std::move(before);
                return SourceMove::Stepped;
            }
        }
        return SourceMove::Tracks;
    }

    bool walking() const { return m_before.has_value(); }
    void end() { m_before.reset(); }
    // Over, with the mark from before it back; nothing when there is no walk.
    template <class Marks>
    void putBack(Marks &marks) {
        if (m_before) marks.putBackMark(std::move(*m_before));
        m_before.reset();
    }

private:
    std::optional<SearchSession::Mark> m_before;
};

// Whether Tab in the field goes to the tracks; otherwise it is AppKit's.
inline bool tabGoesToTracks(SourceKey key) { return !key.held && !key.modified && !key.composing; }

// Whether Up in the element's own Browser, in List or Rows, goes to the field: with the focus on the first track.
inline bool upGoesToField(SourceKey key, int64_t focusIndex) { return !key.held && !key.modified && focusIndex == 0; }

JL_COMPONENT_END
