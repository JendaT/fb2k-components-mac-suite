//
//  ShortcutHintCoreTests.cpp
//  foo_jl_playvanced_mac
//
//  The ⌘-held timing rule shared by the player bar and the sidebar.
//

#include "../../../shared/ShortcutHintCore.h"
#include "TestHarness.h"

using jlhints::Gate;

int main() {
    g_context = "delay";
    {
        Gate g;
        CHECK(!g.visible(0.0), "hidden at start");
        g.flagsChanged(true, 10.0);
        CHECK(!g.visible(10.0), "hidden at 0");
        CHECK(!g.visible(10.49), "hidden at 0.49 s");
        CHECK(g.visible(10.5), "visible at 0.5 s");
        CHECK(g.visible(14.0), "still visible later");
    }

    g_context = "release";
    {
        Gate g;
        g.flagsChanged(true, 0.0);
        g.flagsChanged(false, 0.3);
        CHECK(!g.visible(0.6), "released before 0.5 s never shows");
        g.flagsChanged(true, 1.0);
        g.flagsChanged(false, 2.0);
        CHECK(!g.visible(2.0), "hidden once released");
        CHECK(!g.visible(3.0), "stays hidden");
        g.flagsChanged(true, 5.0);
        CHECK(!g.visible(5.4), "second press restarts the delay");
        CHECK(g.visible(5.5), "second press shows after 0.5 s");
    }

    g_context = "key or click before 0.5 s";
    {
        Gate g;
        g.flagsChanged(true, 0.0);
        g.interrupted();
        CHECK(!g.visible(0.6), "hidden after an early key");
        g.flagsChanged(true, 0.7);          // repeated flag events while still held
        CHECK(!g.visible(2.0), "stays hidden while held");
        g.flagsChanged(false, 3.0);
        g.flagsChanged(true, 4.0);
        CHECK(!g.visible(4.4), "press again: delay again");
        CHECK(g.visible(4.5), "press again: shows");
    }

    g_context = "key or click after 0.5 s";
    {
        Gate g;
        g.flagsChanged(true, 0.0);
        CHECK(g.visible(0.8), "shown");
        g.interrupted();
        CHECK(!g.visible(0.8), "hidden by a key");
        CHECK(!g.visible(5.0), "stays hidden until released");
        g.flagsChanged(false, 6.0);
        g.flagsChanged(true, 7.0);
        CHECK(!g.visible(7.2), "press again: delay");
        CHECK(g.visible(7.6), "press again: shows");
    }

    g_context = "interrupt while idle";
    {
        Gate g;
        g.interrupted();                    // a key with no modifier held
        g.flagsChanged(true, 1.0);
        CHECK(g.visible(1.5), "an idle interrupt does not block the next press");
    }

    g_context = "other modifiers";
    {
        Gate g;
        g.modifiersChanged(true, true, 0.0);    // ⌘ and Option pressed together
        CHECK(!g.visible(1.0), "command with another modifier does not start");
        g.modifiersChanged(false, false, 2.0);
        g.modifiersChanged(true, false, 3.0);
        CHECK(g.visible(3.5), "and starts after everything was released");

        Gate h;
        h.modifiersChanged(true, true, 0.0);
        CHECK(!h.visible(1.0), "⌘+Shift hidden");
        h.modifiersChanged(true, false, 1.0);   // Shift let go, ⌘ still down
        CHECK(!h.visible(2.0), "reaching ⌘ alone by letting go does not start");
        h.modifiersChanged(false, false, 3.0);
        h.modifiersChanged(true, false, 4.0);
        CHECK(h.visible(4.5), "after a full release ⌘ alone starts");

        Gate s;
        s.modifiersChanged(false, true, 0.0);   // Shift first
        s.modifiersChanged(true, true, 0.1);    // then ⌘
        s.modifiersChanged(true, false, 0.2);   // Shift off
        CHECK(!s.visible(2.0), "Shift down first, then ⌘: no hints");

        Gate d;
        d.flagsChanged(true, 0.0);
        d.modifiersChanged(true, true, 0.2);    // Shift joins before 0.5 s
        CHECK(!d.visible(1.0), "another modifier joining hides");
        d.modifiersChanged(true, false, 1.1);
        CHECK(!d.visible(3.0), "and it stays hidden after Shift is let go");
    }

    g_context = "reset and waiting";
    {
        Gate g;
        g.flagsChanged(true, 0.0);
        CHECK(g.waiting(0.2), "waiting during the delay");
        CHECK(!g.waiting(0.6), "not waiting once visible");
        g.interrupted();
        g.reset();
        g.flagsChanged(true, 1.0);
        CHECK(g.visible(1.5), "reset allows a new start");
    }

    TEST_MAIN_END();
}
