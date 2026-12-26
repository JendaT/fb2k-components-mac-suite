//
//  LayoutJobs.h
//  foo_simplaylist_mac
//
//  A panel's detection jobs and lookups off main (LayoutDetector::detectAsync and findTracksAsync): their two lanes, which
//  job is still wanted, their places in the shutdown gate, and the way back to main, where what the host's callbacks have
//  noted goes to the panels before an answer does. What reads the tracks is given to it.
//

#pragma once

#include "BackgroundBuildPolicy.h"
#include "DetectionCore.h"
#include "QuitGate.h"
#include "common/Executor.h"

JL_COMPONENT_BEGIN(simplaylist)

class LayoutJobs {
public:
    // A job's tracks, and what reads them, made on main and used and freed off it.
    class Read {
    public:
        virtual ~Read() = default;
        // The job's layout with its fingerprint. Null if cancelled.
        virtual GroupLayoutPtr run(const Cancelled &cancelled) = 0;
    };

    // Outlives every job.
    struct Host {
        Executor &executor;
        QuitGate &gate;
        BuildActivity &activity;       // a job counts there from when it's asked for until all it holds is gone
        std::function<double()> now;   // seconds, on the clock activity goes by. Any thread
        std::function<std::unique_ptr<Read>(LayoutDetector::Job job)> prepare;                       // main
        std::function<bool(const char *what, const std::function<void()> &body)> guarded;            // false: it threw. Any thread
        std::function<void()> flushPending;                                                          // main
        std::function<void(const Cancelled &cancelled)> beforeRead;                                  // off main. May be empty
    };

    explicit LayoutJobs(Host host);

    void detectAsync(LayoutDetector::Job job, LayoutDetector::Done done, LayoutDetector::Failed failed);
    void cancelAll() { m_tokens.cancelAll(); }
    void findTracksAsync(TrackListPtr tracks, ChangedTracksPtr changed, LayoutDetector::Found found, LayoutDetector::Failed failed);

private:
    const std::shared_ptr<const Host> m_host;  // the jobs' too, as a panel can go while one is still stopping
    DetectionTokens m_tokens;
    const std::shared_ptr<Lane> m_lane;
    const std::shared_ptr<Lane> m_findLane;    // its own, so a lookup never waits behind a detection
};

JL_COMPONENT_END
