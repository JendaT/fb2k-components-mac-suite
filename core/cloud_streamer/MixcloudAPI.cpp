//
//  MixcloudAPI.cpp
//  cloud_streamer
//
//  Direct Mixcloud GraphQL API wrapper implementation
//

#include "cloud_streamer/MixcloudAPI.h"
#include "cloud_streamer/RequestFailure.h"

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

constexpr const char* kGraphQLEndpoint = "https://app.mixcloud.com/graphql";
constexpr const char* kUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36";

Headers headersOfAll() {
    return {{"User-Agent", kUserAgent}, {"Origin", "https://www.mixcloud.com"}, {"Referer", "https://www.mixcloud.com/"}};
}

std::string_view textOfBody(const Bytes& body) {
    return {reinterpret_cast<const char*>(body.data()), body.size()};
}

// The network itself is down, not the service. The codes are NSURLSession's: not connected, connection lost, roaming off,
// no data allowed. Other clients have none for it.
bool isNetworkDownError(const Error& error) {
    if (error.kind != ErrorKind::Unreachable) return false;
    return error.code == -1009 || error.code == -1005 || error.code == -1018 || error.code == -1020;
}

} // anonymous namespace

HttpClientOptions MixcloudAPI::httpOptions() { return {.cookies = true, .diskCache = true}; }

MixcloudSearchResult MixcloudAPI::search(
    const std::string& query,
    int maxResults,
    std::atomic<bool>* abortFlag,
    int timeoutSeconds
) {
    MixcloudSearchResult result;
    result.error = JLCloudError::NetworkError;
    const auto aborted = [abortFlag] { return abortFlag && abortFlag->load(); };

    if (query.empty()) {
        result.error = JLCloudError::SearchNoResults;
        result.errorMessage = "Empty search query";
        return result;
    }

    if (aborted()) {
        result.error = JLCloudError::SearchCancelled;
        result.errorMessage = "Search cancelled";
        return result;
    }

    const std::string encodedQuery = MixcloudParser::buildSearchQuery(query, maxResults);
    if (encodedQuery.empty()) {
        result.errorMessage = "Failed to encode the search text";
        return result;
    }

    HttpRequest request;
    request.url = std::string(kGraphQLEndpoint) + "?query=" + encodedQuery;
    request.headers = headersOfAll();
    request.idleTimeout = request.totalTimeout = std::chrono::seconds(timeoutSeconds);

    const auto answer = m_http->sendAndWait(std::move(request), aborted);
    if (!answer) {
        const Error& error = answer.error();
        if (error.kind == ErrorKind::Cancelled) {
            result.error = JLCloudError::SearchCancelled;
            result.errorMessage = "Search cancelled";
        } else if (error.kind == ErrorKind::Timeout) {
            result.error = JLCloudError::SearchTimeout;
            result.errorMessage = requestFailure(error, "Search timed out");
        } else {
            result.networkDown = isNetworkDownError(error);
            result.errorMessage = requestFailure(error, "", "Request failed");
        }
        return result;
    }

    if (answer.value().status != 200) {
        if (answer.value().status == 429) {
            result.error = JLCloudError::RateLimited;
        }
        result.errorMessage = "HTTP error: " + std::to_string(answer.value().status);
        return result;
    }

    auto tracks = MixcloudParser::parseSearchResponse(textOfBody(answer.value().body));
    if (!tracks.has_value()) {
        result.errorMessage = "Failed to parse search response";
        return result;
    }

    result.success = true;
    result.error = JLCloudError::None;
    result.tracks = std::move(tracks.value());
    return result;
}

MixcloudTracklistResult MixcloudAPI::fetchTracklist(
    const std::string& username,
    const std::string& slug,
    std::atomic<bool>* abortFlag
) {
    MixcloudTracklistResult result;
    const auto aborted = [abortFlag] { return abortFlag && abortFlag->load(); };

    if (username.empty() || slug.empty()) {
        result.errorMessage = "Empty username or slug";
        return result;
    }

    if (aborted()) {
        result.errorMessage = "Fetch cancelled";
        return result;
    }

    const std::string body = MixcloudParser::buildTracklistQuery(username, slug);
    HttpRequest request;
    request.method = "POST";
    request.url = kGraphQLEndpoint;
    request.headers = headersOfAll();
    request.headers.emplace_back("Content-Type", "application/json");
    request.body.assign(body.begin(), body.end());
    request.idleTimeout = std::chrono::seconds(30);

    const auto answer = m_http->sendAndWait(std::move(request), aborted);
    if (!answer) {
        result.errorMessage = answer.error().kind == ErrorKind::Cancelled ? "Fetch cancelled" : requestFailure(answer.error(), "The request timed out.", "Request failed");
        return result;
    }

    if (answer.value().status != 200) {
        result.errorMessage = "HTTP error: " + std::to_string(answer.value().status);
        return result;
    }

    return MixcloudParser::parseTracklistResponse(textOfBody(answer.value().body));
}

JL_COMPONENT_END
