//
//  BackgroundBuildClock.h
//  foo_simplaylist_mac
//
//  The clock BackgroundBuildPolicy.h's times are on, and the process's activity.
//

#pragma once

#include "simplaylist/BackgroundBuildPolicy.h"
#include "CoreNames.h"

#include <chrono>

namespace simplaylist {

inline double buildClockSeconds() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

// The process's. Never destroyed: a detection worker that outlasts on_quit's wait still ends its job here.
inline BuildActivity &backgroundBuildActivity() {
    static BuildActivity *activity = new BuildActivity();
    return *activity;
}

}  // namespace simplaylist
