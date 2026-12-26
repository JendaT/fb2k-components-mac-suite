//
//  QueueStore.h
//  foo_jl_scrobble_mac
//
//  The queue of plays, kept in a file. Any thread may call it.
//

#pragma once

#include <mutex>

#include "common/Executor.h"
#include "common/Observers.h"
#include "scrobble/ScrobbleQueue.h"

JL_COMPONENT_BEGIN(scrobble)

/// Where the plays that wait are kept between two runs. The platform has the format.
struct QueueFile {
    virtual ~QueueFile() = default;
    /// Nothing if there is no file or it can't be read
    virtual std::optional<std::vector<Track>> load() = 0;
    /// One at a time, on any thread. Without plays there is no file.
    virtual void save(const std::vector<Track>& tracks) = 0;
};

class QueueStore {
public:
    QueueStore(std::shared_ptr<Clock> clock, std::shared_ptr<Executor> executor, std::shared_ptr<QueueFile> file);

    /// Main thread, soon after the plays changed
    ObserverList<> changed;

    /// A play that isn't valid is left out
    void enqueue(const Track& track);
    std::vector<Track> dequeue(std::size_t count);
    void markSubmitted(const std::vector<Track>& tracks);
    void requeue(const std::vector<Track>& tracks);
    void requeueLast(const std::vector<Track>& tracks);
    void remove(const std::set<std::string>& submissionIds);
    /// The plays that wait and those that are being sent
    void discardAll();

    bool isDuplicate(const Track& track);
    std::vector<Track> pending() const;
    std::size_t pendingCount() const;
    std::size_t inFlightCount() const;

    void load();
    /// Has written it when it returns. For shutdown: a write in the background would not finish before the process ends.
    void saveNow();

private:
    /// `change` gets the queue, locked
    template <class F> void update(F change);
    void saveSoon();
    void save();

    std::shared_ptr<Clock> clock_;
    std::shared_ptr<Executor> executor_;
    std::shared_ptr<QueueFile> file_;
    std::shared_ptr<Lane> writes_;

    mutable std::mutex mutex_;                      // for queue_, and for the order of the writes
    ScrobbleQueue queue_;

    TimerToken saveTimer_;                          // main thread
    LifeToken life_;
};

JL_COMPONENT_END
