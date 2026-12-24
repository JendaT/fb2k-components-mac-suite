//
//  WheelRouteTests.cpp
//  foo_simplaylist_mac
//
//  Where a scroll-wheel event over the list goes (WheelRoute.h): sequences of events, each with what it should do. Pure
//  C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/WheelRoute.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace jl::simplaylist;

using jl::simplaylist::WheelPhase;
using jl::simplaylist::WheelRoute;

namespace {

struct Event {
    WheelPhase phase;
    bool momentum;
    bool resizable;  // Ctrl held with the group column shown
    bool resizes;    // what it should do: the resize, or the scroll view
};

constexpr bool kResize = true;
constexpr bool kScroll = false;

struct Sequence {
    const char *what;
    std::vector<Event> events;
};

const std::vector<Sequence> kSequences = {
    {"a wheel: each event by Ctrl, as before",
     {{WheelPhase::None, false, false, kScroll},
      {WheelPhase::None, false, true, kResize},
      {WheelPhase::None, false, false, kScroll}}},
    {"a gesture with no Ctrl: all the scroll view's",
     {{WheelPhase::MayBegin, false, false, kScroll},
      {WheelPhase::Began, false, false, kScroll},
      {WheelPhase::Changed, false, false, kScroll},
      {WheelPhase::Ended, false, false, kScroll},
      {WheelPhase::None, true, false, kScroll},
      {WheelPhase::None, true, false, kScroll}}},
    {"a Ctrl gesture: all a resize, its momentum too",
     {{WheelPhase::MayBegin, false, true, kResize},
      {WheelPhase::Began, false, true, kResize},
      {WheelPhase::Changed, false, true, kResize},
      {WheelPhase::Ended, false, true, kResize},
      {WheelPhase::None, true, true, kResize}}},
    // The case that left NSScrollView's live scroll open: it saw the began, and its changed, ended and momentum went to
    // the resize, so it never saw the gesture end.
    {"Ctrl pressed during a gesture the scroll view saw begin: it stays the scroll view's to its end",
     {{WheelPhase::Began, false, false, kScroll},
      {WheelPhase::Changed, false, false, kScroll},
      {WheelPhase::Changed, false, true, kScroll},
      {WheelPhase::Ended, false, true, kScroll},
      {WheelPhase::None, true, true, kScroll},
      {WheelPhase::None, true, true, kScroll}}},
    {"Ctrl pressed during the momentum of a gesture that began without it: the scroll view's",
     {{WheelPhase::Began, false, false, kScroll},
      {WheelPhase::Ended, false, false, kScroll},
      {WheelPhase::None, true, true, kScroll}}},
    // A Ctrl gesture never reached the scroll view's began, so letting go of Ctrl partway is per event, as before.
    {"Ctrl let go during a Ctrl gesture: each event by Ctrl, as before",
     {{WheelPhase::Began, false, true, kResize},
      {WheelPhase::Changed, false, true, kResize},
      {WheelPhase::Changed, false, false, kScroll},
      {WheelPhase::Ended, false, false, kScroll},
      {WheelPhase::None, true, true, kResize},
      {WheelPhase::None, true, false, kScroll}}},
    // Fingers resting before Ctrl: the may-begin isn't the scroll view's began, so the gesture is a resize from its began.
    {"fingers down, then Ctrl, then the gesture: a resize",
     {{WheelPhase::MayBegin, false, false, kScroll},
      {WheelPhase::Began, false, true, kResize},
      {WheelPhase::Changed, false, true, kResize},
      {WheelPhase::Ended, false, true, kResize}}},
    {"a touch with no scroll after a gesture: its cancel goes by Ctrl, not the gesture before",
     {{WheelPhase::Began, false, false, kScroll},
      {WheelPhase::Ended, false, false, kScroll},
      {WheelPhase::MayBegin, false, true, kResize},
      {WheelPhase::Cancelled, false, true, kResize}}},
    {"the next gesture decides for itself",
     {{WheelPhase::Began, false, false, kScroll},
      {WheelPhase::Ended, false, false, kScroll},
      {WheelPhase::Began, false, true, kResize},
      {WheelPhase::Changed, false, true, kResize},
      {WheelPhase::Ended, false, true, kResize},
      {WheelPhase::Began, false, false, kScroll},
      {WheelPhase::Changed, false, true, kScroll}}},
    {"a wheel during a gesture the scroll view has: by Ctrl, as it has no phase",
     {{WheelPhase::Began, false, false, kScroll},
      {WheelPhase::None, false, true, kResize},
      {WheelPhase::Changed, false, true, kScroll}}},
};

}  // namespace

int main() {
    for (const Sequence &sequence : kSequences) {
        g_context = sequence.what;
        WheelRoute route;
        for (size_t i = 0; i < sequence.events.size(); i++) {
            const Event &event = sequence.events[i];
            const std::string what = "event " + std::to_string(i + 1);
            CHECK_EQ(route.resizes(event.phase, event.momentum, event.resizable), event.resizes, what.c_str());
        }
    }

    TEST_MAIN_END();
}
