//
//  FocusEcho.h
//  foo_simplaylist_mac
//
//  Tells a panel's focus push, coming back through the host's focus callback,
//  from a focus change made elsewhere. Pure C++, unit tested in
//  tests/FocusEchoTests.cpp.
//

#pragma once

#include "PlaylistRef.h"
#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <unordered_map>

JL_COMPONENT_BEGIN(simplaylist)

// Nothing is pushed. Not -1: the host reports "no focus" as -1, which would then
// read as an echo.
constexpr int64_t kNoPushedFocus = -2;

enum class FocusEchoAction {
    Ignore,        // Leave the view as it is.
    Set,           // Take the new focus, don't scroll.
    SetAndScroll,  // A change from outside: forget the push, take it and reveal it.
};

// pushed: the focus index last pushed to the host, or kNoPushedFocus.
// isOrigin: the panel asking is the one that pushed it.
// to: the index the host reports.
inline FocusEchoAction focusEchoAction(int64_t pushed, bool isOrigin, int64_t to) {
    if (to != pushed) return FocusEchoAction::SetAndScroll;
    return isOrigin ? FocusEchoAction::Ignore : FocusEchoAction::Set;
}

// A panel that pushes focus, by a number no other panel is ever given, so a closed panel's push can't be taken for a
// panel made later at its address (D40). kNoFocusPusher is no panel.
using FocusPusher = uint64_t;
constexpr FocusPusher kNoFocusPusher = 0;

// The focus each playlist was last pushed to and the panel that pushed it, one push a playlist (D208): two panels on
// two playlists don't overwrite or forget each other's, and an echo is told apart by the playlist it comes back in.
// With one playlist pushed to at a time, as when every panel shows the active playlist, it decides as one value for
// all panels did. Main thread only.
class FocusEchoPushes {
public:
    // A push of index in ref, replacing the one there.
    void pushed(const PlaylistRef &ref, int64_t index, FocusPusher pusher) { m_pushes[ref] = Push{index, pusher}; }

    // What asker does with the host's focus change to `to` in ref: focusEchoAction against ref's push, or against
    // nothing pushed. A change from outside forgets ref's push, so the panels after it in the fan-out see nothing
    // pushed there, which they treat the same way.
    FocusEchoAction actionFor(const PlaylistRef &ref, FocusPusher asker, int64_t to) {
        const auto push = m_pushes.find(ref);
        const int64_t pushedIndex = push == m_pushes.end() ? kNoPushedFocus : push->second.index;
        const bool isOrigin = push != m_pushes.end() && asker != kNoFocusPusher && push->second.pusher == asker;
        const FocusEchoAction action = focusEchoAction(pushedIndex, isOrigin, to);
        if (action == FocusEchoAction::SetAndScroll && push != m_pushes.end()) m_pushes.erase(push);
        return action;
    }

    // Nothing pushed in ref from here on: a switch away from it or to it, or a focus about to be set there that has to
    // read as external.
    void forget(const PlaylistRef &ref) { m_pushes.erase(ref); }
    void forgetAll() { m_pushes.clear(); }

    size_t size() const { return m_pushes.size(); }

private:
    struct Push {
        int64_t index = kNoPushedFocus;
        FocusPusher pusher = kNoFocusPusher;
    };
    std::unordered_map<PlaylistRef, Push, PlaylistRefHash> m_pushes;
};

JL_COMPONENT_END
