//
//  FocusEcho.h
//  foo_simplaylist_mac
//
//  Tells a panel's focus push, coming back through the host's focus callback,
//  from a focus change made elsewhere. Pure C++, unit tested in
//  Tests/FocusEchoTests.cpp.
//

#pragma once

namespace simplaylist {

// Nothing is pushed. Not -1: the host reports "no focus" as -1, which would then
// read as an echo.
constexpr long kNoPushedFocus = -2;

enum class FocusEchoAction {
    Ignore,        // Leave the view as it is.
    Set,           // Take the new focus, don't scroll.
    SetAndScroll,  // A change from outside: forget the push, take it and reveal it.
};

// pushed: the focus index last pushed to the host, or kNoPushedFocus.
// isOrigin: the panel asking is the one that pushed it.
// to: the index the host reports.
inline FocusEchoAction focusEchoAction(long pushed, bool isOrigin, long to) {
    if (to != pushed) return FocusEchoAction::SetAndScroll;
    return isOrigin ? FocusEchoAction::Ignore : FocusEchoAction::Set;
}

}  // namespace simplaylist
