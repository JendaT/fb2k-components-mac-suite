//
//  CloudSearchDispatcher.h
//  cloud_streamer
//
//  Runs search jobs on one serial lane per (client, service). Each job has
//  its own abort flag.
//

#pragma once

#include "cloud_streamer/CloudErrors.h"
#include "cloud_streamer/CloudTrack.h"
#include "cloud_streamer/SearchJobCore.h"
#include "common/Executor.h"
#include <array>

JL_COMPONENT_BEGIN(cloud_streamer)

enum class SearchSite {
    SoundCloud = 0,
    Mixcloud = 1,
    YouTube = 2  // the Cloud Browser saves the number
};

// Who asked. Each client gets its own lanes, so a browser search never
// waits behind a provider search and the reverse.
enum class SearchClient { Browser = 0, Provider = 1 };

// How a search ended: tracks when error is None (may be empty), else the
// backend's error, whether the network is known to be down, and a message.
struct SearchOutcome {
    std::vector<CloudTrack> tracks;
    JLCloudError error = JLCloudError::None;
    bool networkDown = false;
    std::string message = "Search failed";

    bool cancelled() const { return error == JLCloudError::SearchCancelled || error == JLCloudError::Cancelled; }
};

// Called on the main thread, at most once, never inside the start call.
using SearchCompletion = std::function<void(const SearchOutcome& outcome)>;

// Runs on the job's lane and blocks until done. Polls *abort.
using SearchBackend = std::function<SearchOutcome(const std::string& query, int maxResults, int timeoutSeconds,
                                                  std::atomic<bool>* abort)>;

class SearchJob {
public:
    SearchJob(SearchJobPtr state, SearchSite site) : m_state(std::move(state)), m_site(site) {}
    uint64_t id() const { return m_state->id; }
    SearchSite site() const { return m_site; }

    // Main thread, idempotent, returns at once. The completion then reports
    // SearchCancelled, never results.
    void cancel() { m_state->abort.store(true); }

private:
    const SearchJobPtr m_state;
    const SearchSite m_site;
};

// Main thread
class CloudSearchDispatcher {
public:
    // By SearchSite
    using Backends = std::array<SearchBackend, 3>;

    CloudSearchDispatcher(std::shared_ptr<Executor> executor, Backends backends);
    CloudSearchDispatcher(const CloudSearchDispatcher&) = delete;
    CloudSearchDispatcher& operator=(const CloudSearchDispatcher&) = delete;

    static std::string laneName(SearchClient client, SearchSite site);

    // Null after shutdown: nothing runs and nothing is delivered. The caller
    // owns the job: cancel it before starting its next one.
    std::shared_ptr<SearchJob> start(const std::string& query, SearchSite site, SearchClient client, int maxResults,
                                     int timeoutSeconds, SearchCompletion completion);

    // Aborts every running job; no completion is delivered afterwards.
    void shutdown();

private:
    Lane& lane(SearchClient client, SearchSite site);

    const std::shared_ptr<Executor> m_executor;
    const Backends m_backends;
    std::array<std::array<std::shared_ptr<Lane>, 3>, 2> m_lanes;  // by client and site, made when first used
    const std::shared_ptr<JobRegistry> m_registry;                // a late delivery keeps it alive
};

JL_COMPONENT_END
