//
//  WheelRoute.h
//  foo_simplaylist_mac
//
//  Where a scroll-wheel event over the list goes: the group column's Ctrl resize, or the scroll view
//  (SimPlaylistView's -scrollWheel:). NSScrollView begins a live scroll at a gesture's began phase and ends it
//  once the gesture and its momentum are over, so a gesture it saw begin and never saw end leaves its live scroll
//  open, and the panel's knob test (S23) with it. So a gesture that began without Ctrl is the scroll view's to its
//  end, Ctrl pressed partway or not, its momentum included. One that began with Ctrl is a resize while Ctrl is
//  held, event by event, as before: the scroll view never saw its began. A wheel's events have no phase and go
//  one by one by Ctrl, as before.
//
//  No AppKit here: the view maps NSEventPhase onto WheelPhase. Tested by tests/WheelRouteTests.cpp.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(simplaylist)

// An event's phase, as far as it matters here. None is a wheel's, and a momentum event's.
enum class WheelPhase { None, MayBegin, Began, Changed, Ended, Cancelled };

class WheelRoute {
public:
    // resizable: Ctrl is held with the group column shown, which is when Ctrl resizes. momentum: the event has a
    // momentum phase. True for the resize, false for the scroll view.
    bool resizes(WheelPhase phase, bool momentum, bool resizable) {
        switch (phase) {
            case WheelPhase::MayBegin:
                // Fingers down, no gesture yet: not the scroll view's began, so a resize may still follow.
                m_scrollViews = false;
                return resizable;
            case WheelPhase::Began:
                m_scrollViews = !resizable;
                return resizable;
            case WheelPhase::Changed:
            case WheelPhase::Ended:
            case WheelPhase::Cancelled:
                return !m_scrollViews && resizable;
            case WheelPhase::None:
                return !(momentum && m_scrollViews) && resizable;
        }
        return resizable;
    }

private:
    // The gesture under way, or the last one, began at the scroll view: from its began to the next may-begin or began.
    bool m_scrollViews = false;
};

JL_COMPONENT_END
