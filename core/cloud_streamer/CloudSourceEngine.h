//
//  CloudSourceEngine.h
//  foo_jl_cloud_streamer_mac
//
//  A search source's searches and resolves, and the one completion of each.
//  Main thread only, so it has no locks. What needs foobar2000 comes in as
//  hooks: the unit tests run it with fake ones, against Tests/FakeSDK.
//

#pragma once

#import <Foundation/Foundation.h>
#import "CloudSearchDispatcher.h"
#include "../Core/CloudSourcePolicy.h"
#include "../../../../shared/jl_source_api.h"
#include <cstdint>
#include <functional>
#include <map>
#include <optional>
#include <string>

@class CloudTrack;

namespace cloud_streamer JL_HIDDEN {

struct CloudSourceHooks {
    // Starts a search; the completion comes on main, later, at most once. nil: it can't start.
    std::function<CloudSearchJob*(NSString* query, int maxResults, int timeoutSeconds,
                                  CloudSearchCompletion completion)> start;
    std::function<bool()> networkDown;
    std::function<void(CloudTrack*)> seed;                                              // metadata, no thumbnail
    std::function<metadb_handle_ptr(const char* location, uint32_t subsong)> makeHandle;  // null: skipped
    std::function<void(metadb_handle_list_cref)> loadInfo;                              // never an empty list
    std::function<void(const std::string&)> log;
};

// One per service, allocated once and never destroyed: tasks, searches and
// pending hops point to it, and no sink or handle is then released by static
// destructors.
class CloudSourceEngine {
public:
    CloudSourceEngine(CloudService service, CloudSourceHooks hooks);
    CloudSourceEngine(const CloudSourceEngine&) = delete;
    CloudSourceEngine& operator=(const CloudSourceEngine&) = delete;

    // Never null. The sink is first called at least one main-queue hop later.
    jl_source_task::ptr search(const jl_search_query& query, jl_search_sink::ptr sink);
    jl_source_task::ptr resolve(const jl_entity_ref* refs, size_t count, jl_resolve_notify::ptr notify);

    // For the tasks. Idempotent; the cancelled completion comes one hop later.
    void cancel(uint64_t task);

    // At quit: from here on no sink is called.
    void shutdown();

private:
    // A search of the service that somebody waits for.
    struct Fetch {
        std::string text;
        CloudSearchJob* job = nil;
    };

    // A task whose completion hasn't been called. Exactly one of sink and
    // notify is set.
    struct Waiter {
        jl_search_sink::ptr sink;
        jl_resolve_notify::ptr notify;
        uint32_t limit = 0;
        uint64_t fetch = 0;  // the fetch it waits for, 0 = none
        bool cancelled = false;
    };

    struct Result {
        std::string text;
        NSArray<CloudTrack*>* tracks = nil;
    };

    // The only way a completion is deferred: does nothing once quitting.
    void hop(std::function<void()> work);

    Waiter* waiting(uint64_t task);  // null when gone or cancelled
    uint64_t runningFetch(const std::string& text) const;
    uint64_t startFetch(const std::string& text);
    void fetchEnded(uint64_t fetch, NSArray<CloudTrack*>* tracks, NSError* error);

    void deliverSearch(uint64_t task, NSArray<CloudTrack*>* tracks, const CloudSearchStatus& status);
    void deliverTracks(uint64_t task, NSArray<CloudTrack*>* tracks);
    void deliverHandles(uint64_t task, const metadb_handle_list& handles, size_t missing);

    // Take the task out, then call its completion: nothing can complete it twice.
    void finish(uint64_t task, jl_source_status status, const std::string& message);
    void finishResolve(uint64_t task, jl_source_status status, metadb_handle_list_cref handles,
                       const std::string& message);

    const CloudService m_service;
    const CloudSourceHooks m_hooks;
    uint64_t m_nextId = 0;
    std::map<uint64_t, Fetch> m_fetches;
    std::map<uint64_t, Waiter> m_waiters;  // by id, so in the order they were asked
    std::optional<Result> m_last;          // the last search that ended ok, until its text is searched again
    bool m_quitting = false;
};

} // namespace cloud_streamer
