//
//  LayoutDetection.h
//  foo_simplaylist_mac
//
//  LayoutDetector on metadb_v2: a track's tags, its length and its formatted header come out of one
//  batched read of the metadb, as the SDK's sort_by_format does it, rather than a database query per
//  track. See docs/OPEN_PATH_PROBE.md, "Shadow check", for how that's compared with format_title.
//

#pragma once

#include "simplaylist/DetectionCore.h"
#include "simplaylist/LayoutJobs.h"

#include <SDK/foobar2000.h>

#include <cstddef>
#include <memory>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// One per panel. Its jobs hold what they need in the shutdown gate, not this object, so a panel can
// go while one is still stopping.
class LayoutDetection : public LayoutDetector {
public:
    struct Host {
        Executor &executor;
        QuitGate &gate;
        BuildActivity &activity;
        std::function<double()> now;
        std::function<void()> flushPending;
        std::function<void(const Cancelled &cancelled)> beforeRead;  // may be empty
    };
    explicit LayoutDetection(Host host);

    GroupLayoutPtr detectWindowNow(const TrackListPtr &tracks, const GroupSpec &spec, size_t target, size_t before,
                                   size_t after) override;
    GroupLayoutPtr detectSpanNow(const Job &job) override;
    void detectAsync(Job job, Done done, Failed failed) override;
    void cancelAll() override;
    void findTracksAsync(TrackListPtr tracks, ChangedTracksPtr changed, Found found, Failed failed) override;

private:
    LayoutJobs m_jobs;
};

// N1's background builder: one list read whole on the calling thread with queryMulti, chunkTracks at a time, with
// between() asked before each chunk, which may sleep, and says whether to stop. Not queryMultiParallel: that fans out
// over the host's own threads, at whatever QoS the host gives them and on every core at once, where queryMulti stays
// on the builder's one thread, at its QoS. Its reads mark query_called and the rest with b = 2. Made on main, where
// its patterns are compiled as a job's are, and run once on one other thread. It holds the host's handles and objects,
// so whatever owns it holds a place in the shutdown gate (GateHeld).
class BackgroundDetection {
public:
    BackgroundDetection(TrackListPtr tracks, const GroupSpec &spec);
    ~BackgroundDetection();
    BackgroundDetection(const BackgroundDetection &) = delete;
    BackgroundDetection &operator=(const BackgroundDetection &) = delete;

    size_t count() const;
    // A full layout with its fingerprint, as a job's answer has, or null if between() said stop.
    GroupLayoutPtr run(size_t chunkTracks, const Cancelled &between);

private:
    struct State;
    std::unique_ptr<State> m_state;
};

#if defined(DEBUG) || SIMPLAYLIST_PROBE

// What detection reads against what it read before S16, for S18's gate. Counts and indexes only.
struct DetectionShadow {
    size_t compared = 0;
    size_t noInfo = 0;              // of those, tracks whose record has no info
    size_t mismatches = 0;          // of those, tracks that differ in any way
    size_t headerMismatches = 0;    // queryMultiParallel and formatTitle_v2 against format_title
    size_t subgroupMismatches = 0;
    size_t keyMismatches = 0;       // the group pattern's text, 0 for a spec without one (P9-D10)
    size_t lengthMismatches = 0;    // its info's length against get_length
    size_t batchMismatches = 0;     // queryMulti, what the window and small spans use, in any field
    size_t unanswered = 0;          // no callback came for the track
    std::vector<size_t> firstMismatches;
};

// Every track, through the source detection uses and through a plain loop. Off main, with tracks and
// the call in a place in the shutdown gate. It stops early once cancelled says so.
DetectionShadow runDetectionShadow(const metadb_handle_list &tracks, const GroupSpec &spec, const Cancelled &cancelled);

#endif

JL_COMPONENT_END
