//
//  ScrobbleQueue.h
//  foo_jl_scrobble_mac
//
//  Scrobble queue state: pending -> in-flight -> recently-scrobbled
//  transitions plus duplicate detection. NOT thread-safe -- the owner
//  serializes access and keeps the file. Tracks are told apart by their
//  submission id, which copies share.
//

#pragma once

#include <set>

#include "scrobble/Track.h"

JL_COMPONENT_BEGIN(scrobble)

class ScrobbleQueue {
public:
    /// Append to the pending queue
    void enqueue(Track track);

    /// Move up to `count` tracks from the front of pending into in-flight
    /// and return them
    std::vector<Track> dequeue(std::size_t count);

    /// Submission succeeded (or tracks were dropped): remove from in-flight,
    /// remember for duplicate detection, forget entries older than the
    /// duplicate window
    void markSubmitted(const std::vector<Track>& tracks, WallTime now);

    /// Submission failed but is retriable: remove from in-flight and put
    /// back at the FRONT of pending so order is preserved. Tracks no longer
    /// in-flight (the queue was discarded meanwhile) stay gone.
    void requeue(const std::vector<Track>& tracks);

    /// The same, but behind everything else
    void requeueLast(const std::vector<Track>& tracks);

    /// Remove tracks by submission id (user deleted them in the UI). One that
    /// is being sent leaves the queue too: a failure won't return it.
    void remove(const std::set<std::string>& submissionIds);

    /// Same artist+title with a timestamp within 60s of a recently-scrobbled
    /// or pending track counts as a duplicate. In-flight ones aren't looked at.
    bool isDuplicate(const Track& track, WallTime now);

    /// Forget pending and in-flight tracks
    void discardAll();

    /// Replace the pending queue wholesale (loading persisted state)
    void replacePending(std::vector<Track> tracks);

    const std::vector<Track>& pending() const { return pending_; }
    std::size_t inFlightCount() const { return inFlight_.size(); }

    /// In-flight then pending: everything not yet confirmed by the server, so
    /// quitting while a batch is being sent does not lose it
    std::vector<Track> toPersist() const;

private:
    /// Those that were in flight
    std::vector<Track> leaveFlight(const std::vector<Track>& tracks);
    void prune(WallTime now);

    std::vector<Track> pending_;
    std::vector<Track> inFlight_;
    std::vector<Track> recent_;
};

JL_COMPONENT_END
