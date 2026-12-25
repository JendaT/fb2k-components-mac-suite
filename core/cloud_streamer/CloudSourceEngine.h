//
//  CloudSourceEngine.h
//  cloud_streamer
//
//  A search source's searches and resolves, and the one completion of each.
//  Main thread only, so it has no locks. What needs foobar2000 comes in as
//  hooks, and its handles pass through unseen.
//

#pragma once

#include "cloud_streamer/CloudSearchDispatcher.h"
#include "cloud_streamer/CloudSourcePolicy.h"
#include <map>

JL_COMPONENT_BEGIN(cloud_streamer)

// foobar2000's handle of a track, held by the host's glue. Null: there is none.
using TrackHandle = std::shared_ptr<void>;
using TrackHandles = std::vector<TrackHandle>;

// jl_search_sink and jl_resolve_notify of shared/jl_source_api.h, with their rules
struct SearchSink {
    virtual ~SearchSink() = default;
    virtual void onPage(jl_entity_kind kind, const jl_entity_view* items, size_t count, uint32_t total) = 0;
    virtual void onDone(jl_source_status status, const std::string& message) = 0;
};
struct ResolveSink {
    virtual ~ResolveSink() = default;
    virtual void onResolved(jl_source_status status, const TrackHandles& tracks, const std::string& message) = 0;
};

struct CloudSourceHooks {
    // Starts a search; the completion comes on main, later, at most once. Null: it can't start.
    std::function<std::shared_ptr<SearchJob>(const std::string& query, int maxResults, int timeoutSeconds,
                                             SearchCompletion completion)> start;
    std::function<bool()> networkDown;
    std::function<void(const CloudTrack&)> seed;                                   // metadata, no thumbnail
    std::function<TrackHandle(const std::string& location, uint32_t subsong)> makeHandle;  // null: skipped
    std::function<void(const TrackHandles&)> loadInfo;                             // never an empty list
    std::function<void(const std::string&)> log;
};

// One per service, allocated once and never destroyed: tasks, searches and
// pending hops point to it, and no sink or handle is then released by static
// destructors.
class CloudSourceEngine {
public:
    CloudSourceEngine(CloudService service, std::shared_ptr<Executor> executor, CloudSourceHooks hooks);
    CloudSourceEngine(const CloudSourceEngine&) = delete;
    CloudSourceEngine& operator=(const CloudSourceEngine&) = delete;

    // The task's number. The sink is first called at least one main-thread hop later.
    uint64_t search(const jl_search_query& query, std::shared_ptr<SearchSink> sink);
    uint64_t resolve(const jl_entity_ref* refs, size_t count, std::shared_ptr<ResolveSink> sink);

    // Idempotent; the cancelled completion comes one hop later.
    void cancel(uint64_t task);

    // At quit: from here on no sink is called.
    void shutdown();

private:
    // A search of the service that somebody waits for.
    struct Fetch {
        std::string text;
        std::shared_ptr<SearchJob> job;
    };

    // A task whose completion hasn't been called. Exactly one of the
    // sinks is set.
    struct Waiter {
        std::shared_ptr<SearchSink> search;
        std::shared_ptr<ResolveSink> resolve;
        uint32_t limit = 0;
        uint64_t fetch = 0;  // the fetch it waits for, 0 = none
        bool cancelled = false;
    };

    using Tracks = std::shared_ptr<const std::vector<CloudTrack>>;

    struct Found {
        std::string text;
        Tracks tracks;
    };

    // The only way a completion is deferred: does nothing once quitting.
    void hop(std::function<void()> work);

    Waiter* waiting(uint64_t task);  // null when gone or cancelled
    uint64_t runningFetch(const std::string& text) const;
    uint64_t startFetch(const std::string& text);
    void fetchEnded(uint64_t fetch, const SearchOutcome& outcome);

    void deliverSearch(uint64_t task, const Tracks& tracks, const CloudSearchStatus& status);
    void deliverTracks(uint64_t task, const Tracks& tracks);
    void deliverHandles(uint64_t task, const TrackHandles& handles, size_t missing);

    // Take the task out, then call its completion: nothing can complete it twice.
    void finish(uint64_t task, jl_source_status status, const std::string& message);
    void finishResolve(uint64_t task, jl_source_status status, const TrackHandles& handles,
                       const std::string& message);

    const CloudService m_service;
    const std::shared_ptr<Executor> m_executor;
    const CloudSourceHooks m_hooks;
    uint64_t m_nextId = 0;
    std::map<uint64_t, Fetch> m_fetches;
    std::map<uint64_t, Waiter> m_waiters;  // by id, so in the order they were asked
    std::optional<Found> m_last;           // the last search that ended ok, until its text is searched again
    bool m_quitting = false;
};

JL_COMPONENT_END
