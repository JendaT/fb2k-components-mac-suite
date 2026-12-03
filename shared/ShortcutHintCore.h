//
//  ShortcutHintCore.h
//  Shortcut hints while ⌘ is held: the pure timing rule, no AppKit.
//
//  Header-only and inline: several components include it in one process.
//
#pragma once

// Not exported from any component, in every build configuration: two components built
// from different versions of this header must not resolve to each other's code.
#pragma GCC visibility push(hidden)

namespace jlhints {

// Hints show once ⌘ has been held alone for kDelay seconds, and go away when ⌘ is
// released or anything else happens (a key, a click, the app or window losing focus).
// Times are in seconds on any steady clock; the caller passes the same clock to all calls.
class Gate {
public:
    static constexpr double kDelay = 0.5;

    // ⌘ pressed or released; `commandOnly` is true while ⌘ is down with no other modifier.
    // False means nothing is down (use modifiersChanged when another modifier can be down).
    void flagsChanged(bool commandOnly, double now) { modifiersChanged(commandOnly, false, now); }

    // Full form: `command` and `others` (Shift, Option, Control) as currently held.
    // Only going from no modifier to ⌘ alone starts the delay; reaching ⌘ alone by
    // letting go of another modifier does not.
    void modifiersChanged(bool command, bool others, double now) {
        if (!command && !others) { state_ = State::Idle; return; }
        if (command && !others) {
            if (state_ == State::Idle) { state_ = State::Counting; since_ = now; }
            return;                      // Counting or Blocked stays as it is
        }
        state_ = State::Blocked;         // another modifier is down: nothing starts until all are up
    }

    // A key, a click, or the app / window losing focus. Hides the hints until all
    // modifiers have been released. Does nothing while no modifier is down.
    void interrupted() {
        if (state_ == State::Counting) state_ = State::Blocked;
    }

    // Back to "nothing held" (use before re-reading the real modifiers).
    void reset() { state_ = State::Idle; }

    bool visible(double now) const {
        return state_ == State::Counting && now - since_ >= kDelay;
    }

    // ⌘ is held alone and the hints are still waiting for their delay.
    bool waiting(double now) const {
        return state_ == State::Counting && now - since_ < kDelay;
    }

private:
    enum class State { Idle, Counting, Blocked };
    State state_ = State::Idle;
    double since_ = 0;
};

} // namespace jlhints

#pragma GCC visibility pop
