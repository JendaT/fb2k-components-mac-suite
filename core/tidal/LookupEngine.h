//
//  LookupEngine.h
//
//  Tempo and key from the TIDAL catalogue for any track, for other components
//  (shared/jl_tidal_api.h). One track is looked up at a time, so a consumer
//  asking for a whole playlist never takes more than one of the API's
//  in-flight slots from browsing and playback.
//

#pragma once

#include "common/Executor.h"
#include "tidal/ApiClient.h"
#include "tidal/LookupCache.h"
#include <deque>

JL_COMPONENT_BEGIN(tidal)

/// What an item can be matched on: its path and its stored tags.
struct LookupItem {
    std::string path;
    bool hasInfo = false;  // the tags have been read
    std::string isrc = {};
    std::vector<std::string> artists = {};
    std::string title = {};
    double length = 0;  // seconds
};

/// Main thread.
struct LookupRequest {
    std::size_t count = 0;
    /// Asked when it is queued and again when its turn comes: the tags may have
    /// been read meanwhile.
    std::function<LookupItem(std::size_t index)> item;
    std::function<void(std::size_t index, const TrackFacts &facts)> answer;
    /// Once, unless foobar2000 quits.
    Task finish;
    std::function<bool()> isCancelled;
};

struct LookupEngineDeps {
    ApiClient api;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Clock> clock;
    LookupCacheFile file;
    std::function<bool()> isAuthenticated;
};

/// Never destroyed: requests may end while the program does. Main thread but
/// for cached().
class LookupEngine {
public:
    explicit LookupEngine(LookupEngineDeps deps);
    LookupEngine(const LookupEngine &) = delete;
    LookupEngine &operator=(const LookupEngine &) = delete;

    /// Any thread. Never asks TIDAL.
    std::optional<TrackFacts> cached(const LookupItem &item);

    /// Cached answers come first, but never from inside this call.
    void lookup(LookupRequest request);

    /// Drops what waits without a word and writes the cache.
    void shutdown();

private:
    struct Waiting;
    struct Job {
        std::shared_ptr<Waiting> request;
        std::size_t index = 0;
    };

    void finish(Waiting &request);
    void cancel(const std::shared_ptr<Waiting> &request);
    void answer(const Job &job, const TrackFacts &facts);
    void pump();
    void store(const std::string &key, const TrackFacts &facts);

    const LookupEngineDeps deps_;
    LookupCache cache_;
    std::deque<Job> jobs_;
    bool isBusy_ = false;
    bool isShutDown_ = false;
    bool isSaveScheduled_ = false;
    TimerToken saving_;
};

JL_COMPONENT_END
