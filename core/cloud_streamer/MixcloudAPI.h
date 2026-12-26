//
//  MixcloudAPI.h
//  cloud_streamer
//
//  Direct Mixcloud GraphQL API wrapper for search functionality.
//  yt-dlp doesn't support Mixcloud search, so we implement it natively.
//

#pragma once

#include "cloud_streamer/CloudErrors.h"
#include "cloud_streamer/MixcloudParser.h"
#include "common/Http.h"
#include <atomic>

JL_COMPONENT_BEGIN(cloud_streamer)

// Search result
struct MixcloudSearchResult {
    bool success = false;
    JLCloudError error = JLCloudError::None;
    bool networkDown = false;   // the network is known to be down (no connection, roaming off)
    std::string errorMessage;
    std::vector<MixcloudTrackInfo> tracks;
};

// Mixcloud GraphQL API wrapper. Any thread; both calls block.
class MixcloudAPI {
public:
    explicit MixcloudAPI(std::shared_ptr<HttpClient> http) : m_http(std::move(http)) {}
    MixcloudAPI(const MixcloudAPI&) = delete;
    MixcloudAPI& operator=(const MixcloudAPI&) = delete;

    // The client it wants
    static HttpClientOptions httpOptions();

    // Search for cloudcasts (DJ sets/mixes)
    // timeoutSeconds: limit for the whole request
    // Errors: SearchCancelled, SearchTimeout, RateLimited (HTTP 429), NetworkError
    MixcloudSearchResult search(
        const std::string& query,
        int maxResults = 50,
        std::atomic<bool>* abortFlag = nullptr,
        int timeoutSeconds = 30
    );

    // Fetch tracklist (sections) for a cloudcast
    MixcloudTracklistResult fetchTracklist(
        const std::string& username,
        const std::string& slug,
        std::atomic<bool>* abortFlag = nullptr
    );

private:
    const std::shared_ptr<HttpClient> m_http;
};

JL_COMPONENT_END
