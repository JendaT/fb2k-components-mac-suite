//
//  CloudSearchDispatcher.cpp
//  cloud_streamer
//
//  Runs search jobs on one serial lane per (client, service)
//

#include "cloud_streamer/CloudSearchDispatcher.h"

JL_COMPONENT_BEGIN(cloud_streamer)

static void deliver(JobRegistry& registry, const SearchJobPtr& state, const SearchOutcome& outcome,
                    const SearchCompletion& completion) {
    registry.finish(state->id);

    switch (deliveryOutcome(state, registry.quitting())) {
        case DeliveryOutcome::Drop:
            return;
        case DeliveryOutcome::Cancelled: {
            SearchOutcome cancelled;
            cancelled.error = JLCloudError::SearchCancelled;
            cancelled.message = "Search cancelled";
            if (completion) completion(cancelled);
            return;
        }
        case DeliveryOutcome::Results:
            if (completion) completion(outcome);
            return;
    }
}

CloudSearchDispatcher::CloudSearchDispatcher(std::shared_ptr<Executor> executor, Backends backends)
    : m_executor(std::move(executor)), m_backends(std::move(backends)), m_registry(std::make_shared<JobRegistry>()) {}

std::string CloudSearchDispatcher::laneName(SearchClient client, SearchSite site) {
    constexpr const char* kSites[] = {"soundcloud", "mixcloud", "youtube"};
    return std::string("com.jendalen.cloudsearch.") + (client == SearchClient::Provider ? "provider." : "browser.") +
           kSites[static_cast<size_t>(site)];
}

Lane& CloudSearchDispatcher::lane(SearchClient client, SearchSite site) {
    auto& lane = m_lanes[static_cast<size_t>(client)][static_cast<size_t>(site)];
    if (!lane) lane = m_executor->makeLane(laneName(client, site), Priority::Default);
    return *lane;
}

std::shared_ptr<SearchJob> CloudSearchDispatcher::start(const std::string& query, SearchSite site, SearchClient client,
                                                        int maxResults, int timeoutSeconds,
                                                        SearchCompletion completion) {
    const SearchJobPtr state = m_registry->start();
    if (!state) return nullptr;

    // A saved number may be of a newer version.
    if (site != SearchSite::Mixcloud && site != SearchSite::YouTube) site = SearchSite::SoundCloud;
    const auto job = std::make_shared<SearchJob>(state, site);
    const auto post = [executor = m_executor.get(), registry = m_registry, state,
                       completion = std::move(completion)](SearchOutcome outcome) {
        executor->postMain([registry, state, completion, outcome = std::move(outcome)] {
            deliver(*registry, state, outcome, completion);
        });
    };

    if (query.empty()) {
        SearchOutcome empty;
        empty.error = JLCloudError::SearchNoResults;
        empty.message = "Empty search query";
        post(std::move(empty));
        return job;
    }

    lane(client, site).post([backend = m_backends[static_cast<size_t>(site)], executor = m_executor, post, state, query,
                             maxResults, timeoutSeconds] {
        SearchOutcome outcome;
        if (state->abort.load()) {
            outcome.error = JLCloudError::SearchCancelled;
        } else {
            outcome = backend(query, maxResults, timeoutSeconds, &state->abort);
        }
        post(std::move(outcome));
    });
    return job;
}

void CloudSearchDispatcher::shutdown() { m_registry->cancelAll(); }

JL_COMPONENT_END
