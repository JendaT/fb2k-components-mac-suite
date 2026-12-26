//
//  KnobWatch.h
//  foo_simplaylist_mac
//
//  Looks for the end of a held scroll bar while an answer of detection waits for it (PanelHooks::watchKnobRelease). The
//  window tells of the end, but that can fail to come: a gesture whose last events never reached the list leaves its
//  scroll open, and then any answer that comes with the button down, for a click or a drag in the rows, would wait for
//  some later scroll to end. So while anything waits this looks, ten times a second, whether the bar still reads held.
//
//  Not while the system tracks the mouse: a drag of the bar runs in that, and ends with the window's own word. So this
//  can't take what waited between the button going up and the system seeing it.
//
//  Main thread. No SDK. Tested by tests/PanelSideTests.cpp.
//

#pragma once

#include "common/Executor.h"

#include <functional>

JL_COMPONENT_BEGIN(simplaylist)

class KnobWatch {
public:
    struct Host {
        Executor &executor;
        std::function<bool()> waiting;   // PlaylistViewportSession::knobWaiting
        std::function<bool()> held;      // as the window reads it now
        std::function<void()> released;  // its end was lost, or is late: the hold is over, and what waited is to be taken
    };
    explicit KnobWatch(Host host) : m_host(std::move(host)) {}

    void start() {
        if (m_timer) return;
        m_timer = m_host.executor.every(Millis(100), Millis(20), [this] { look(); }, WhileTracking::Wait);
    }
    void stop() { m_timer.reset(); }

private:
    void look() {
        if (m_host.waiting() && !m_host.held()) m_host.released();
        if (!m_host.waiting()) stop();
    }

    const Host m_host;
    TimerToken m_timer;
};

JL_COMPONENT_END
