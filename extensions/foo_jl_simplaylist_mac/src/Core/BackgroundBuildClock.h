//
//  BackgroundBuildClock.h
//  foo_simplaylist_mac
//
//  The clock BackgroundBuildPolicy.h's times are on, and the process's count of detection jobs.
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

// A detection job, for as long as it's queued or running: owned by what its block owns, so it ends when the block
// does, whether it ran or was dropped.
class DetectionJobCount {
public:
    DetectionJobCount() { backgroundBuildActivity().jobBegan(); }
    ~DetectionJobCount() { backgroundBuildActivity().jobEnded(buildClockSeconds()); }
    DetectionJobCount(const DetectionJobCount &) = delete;
    DetectionJobCount &operator=(const DetectionJobCount &) = delete;
};

}  // namespace simplaylist
