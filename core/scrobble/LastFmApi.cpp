//
//  LastFmApi.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/LastFmApi.h"

#include <algorithm>

#include "common/Numbers.h"
#include "common/Url.h"
#include "scrobble/LastFmConstants.h"

JL_COMPONENT_BEGIN(scrobble)

static constexpr const char* kUserAgent = "foo_scrobble_mac/1.0";
static constexpr Millis kIdleTimeout{static_cast<std::int64_t>(LastFm::kRequestTimeout * 1000)};

// The numbers of Foundation's errors, which these were
static constexpr std::int64_t kNotJsonCode = 3840;
static constexpr std::int64_t kTimedOutCode = -1001;

// How the clients say that the connection was there and broke: NSURLErrorNetworkConnectionLost on the Mac.
// On Windows ERROR_WINHTTP_CONNECTION_ERROR, ERROR_WINHTTP_INVALID_SERVER_RESPONSE, which also stands for
// no response at all, and 0 when the response's body broke off.
static constexpr int kConnectionLost[] = {-1005, 12030, 12152, 0};

bool mayHaveArrived(const Error& e) {
    return e.kind == ErrorKind::Timeout || (e.kind == ErrorKind::Unreachable && std::ranges::find(kConnectionLost, e.code) != std::end(kConnectionLost));
}

std::optional<std::string> redirectMessage(const HttpResponse& response) {
    if (response.status < 300 || response.status > 399) return std::nullopt;
    const std::string_view to = header(response.headers, "Location");
    return "The server redirects to " + std::string(to.empty() ? "another address" : to) + ". Reconnect with that address.";
}

ApiError networkError(const Error& e) {
    if (e.kind == ErrorKind::Timeout) return {ApiError::Source::Network, kTimedOutCode, "The request timed out."};
    // "address: reason"; a reason may be all there is
    const std::size_t end = e.message.find(": ");
    std::string reason = end == std::string::npos ? e.message : e.message.substr(end + 2);
    if (reason.empty() || reason.starts_with("http")) reason = "The request failed.";
    return {ApiError::Source::Network, e.code, std::move(reason)};
}

LastFmApi::LastFmApi(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, LastFmEndpoint endpoint)
    : http_(std::move(http)), executor_(std::move(executor)), endpoint_(std::move(endpoint)) {}

// Requests

void LastFmApi::post(LastFmRequest::Params params, JsonDone done) {
    params["api_key"] = endpoint_.keys.key;
    params["format"] = "json";
    params["api_sig"] = LastFmRequest::signature(params, endpoint_.keys.secret);
    const std::string body = LastFmRequest::formBody(params);

    HttpRequest request;
    request.method = "POST";
    request.url = endpoint_.apiUrl;
    request.headers.emplace_back("Content-Type", "application/x-www-form-urlencoded");
    request.body.assign(body.begin(), body.end());
    send(std::move(request), readPosted, std::move(done));
}

void LastFmApi::get(LastFmRequest::Params params, JsonDone done) {
    params["api_key"] = endpoint_.keys.key;
    params["format"] = "json";

    HttpRequest request;
    // Leaves "+" as it is, which Last.fm reads as a space
    request.url = endpoint_.apiUrl + "?" + url::composeQuery(url::Query(params.begin(), params.end()));
    send(std::move(request), readFetched, std::move(done));
}

void LastFmApi::send(HttpRequest request, Answer (*read)(const HttpResponse& response), JsonDone done) {
    request.headers.emplace_back("User-Agent", kUserAgent);
    request.idleTimeout = kIdleTimeout;
    request.totalTimeout = 2 * kIdleTimeout;
    // Another server's address is typed by the user; a redirect would lose the
    // request body or carry the session key elsewhere
    if (!endpoint_.isLastFm()) request.onRedirect = [](Redirect& next) { next.follow = false; };
    http_->send(std::move(request), {}, [executor = executor_, read, deliver = life_.guard(std::move(done))](Result<HttpResponse> result) mutable {
        Answer answer = result ? read(result.value()) : Answer{{}, networkError(result.error())};
        executor->postMain([deliver = std::move(deliver), answer = std::move(answer)]() mutable { deliver(answer.json, answer.error); });
    });
}

static LastFmReply::Reply decoded(const HttpResponse& response) {
    return LastFmReply::decode({reinterpret_cast<const char*>(response.body.data()), response.body.size()});
}

LastFmApi::Answer LastFmApi::readPosted(const HttpResponse& response) {
    using Kind = LastFmReply::Reply::Kind;
    LastFmReply::Reply reply = decoded(response);
    const std::string status = "HTTP " + std::to_string(response.status);
    if (reply.kind == Kind::NotJson || reply.kind == Kind::NotAnObject) {
        return {{}, lastFmError(LastFmErrorOperationFailed,
                                redirectMessage(response).value_or(response.status == 200 ? "Unexpected reply from the server" : status))};
    }
    if (reply.kind == Kind::ApiError) return {{}, lastFmError(static_cast<LastFmErrorCode>(reply.errorCode), reply.message)};
    // An HTTP failure without an API error code is a server problem
    if (response.status < 200 || response.status > 299) return {{}, lastFmError(LastFmErrorOperationFailed, status)};
    return {std::move(reply.json), {}};
}

LastFmApi::Answer LastFmApi::readFetched(const HttpResponse& response) {
    using Kind = LastFmReply::Reply::Kind;
    LastFmReply::Reply reply = decoded(response);
    switch (reply.kind) {
        case Kind::Answer: return {std::move(reply.json), {}};
        case Kind::ApiError: return {{}, lastFmError(static_cast<LastFmErrorCode>(reply.errorCode), reply.message)};
        case Kind::NotAnObject: return {{}, lastFmError(LastFmErrorOperationFailed, "Invalid response")};
        case Kind::NotJson: break;
    }
    return {{}, ApiError{ApiError::Source::Reply, kNotJsonCode, "The data couldn\u2019t be read because it isn\u2019t in the correct format."}};
}

/// Fails, or gives what `read` finds in the reply
template <class T, class Read> static auto answer(ApiDone<T> done, Read read) {
    return [done = std::move(done), read = std::move(read)](const Json& reply, const std::optional<ApiError>& error) {
        if (error) done({{}, error});
        else done(read(reply));
    };
}

// Signing in

void LastFmApi::requestToken(ApiDone<std::string> done) {
    post({{"method", LastFm::kMethodGetToken}}, answer<std::string>(std::move(done), [](const Json& reply) -> ApiReply<std::string> {
        if (auto token = LastFmReply::token(reply)) return {std::move(*token), {}};
        return {{}, lastFmError(LastFmErrorOperationFailed, "No token in response")};
    }));
}

void LastFmApi::requestSession(const std::string& token, ApiDone<Session> done) {
    post({{"method", LastFm::kMethodGetSession}, {"token", token}}, answer<Session>(std::move(done), [](const Json& reply) -> ApiReply<Session> {
        if (auto session = LastFmReply::session(reply)) return {std::move(*session), {}};
        return {{}, lastFmError(LastFmErrorOperationFailed, "Invalid session response")};
    }));
}

std::string LastFmApi::authorizationUrl(const std::string& token) const {
    return endpoint_.authUrl + "?api_key=" + endpoint_.keys.key + "&token=" + LastFmRequest::encode(token);
}

// With the account

void LastFmApi::validateSession(ApiDone<Validation> done) {
    if (!signedIn()) {
        done({});
        return;
    }
    post({{"method", LastFm::kMethodGetUserInfo}, {"sk", session_->key}}, [this, done = std::move(done)](const Json& reply, const std::optional<ApiError>& error) {
        if (!error) {
            done({{true, LastFmReply::username(reply)}, {}});
            return;
        }
        const bool refused = error->code == LastFmErrorInvalidSessionKey || error->code == LastFmErrorAuthenticationFailed;
        if (refused) done({{false, {}}, error});
        else done({{true, session_ ? std::optional(session_->username) : std::nullopt}, error});
    });
}

void LastFmApi::fetchUserInfo(ApiDone<UserInfo> done) {
    if (!signedIn()) {
        done({{}, lastFmError(LastFmErrorAuthenticationFailed, "Not authenticated")});
        return;
    }
    post({{"method", LastFm::kMethodGetUserInfo}, {"sk", session_->key}}, answer<UserInfo>(std::move(done), [](const Json& reply) -> ApiReply<UserInfo> {
        return {{LastFmReply::username(reply), LastFmReply::userImageUrl(reply)}, {}};
    }));
}

void LastFmApi::sendNowPlaying(const Track& track, WallTime now, ApiDone<bool> done) {
    if (!signedIn()) {
        done({{}, lastFmError(LastFmErrorAuthenticationFailed, "Not authenticated")});
        return;
    }
    if (!track.isValid(wholeSeconds(now))) {
        done({{}, lastFmError(LastFmErrorInvalidParameters, "Invalid track")});
        return;
    }
    post(LastFmRequest::nowPlaying(track, session_->key), answer<bool>(std::move(done), [](const Json& reply) -> ApiReply<bool> {
        return {LastFmReply::confirmsNowPlaying(reply), {}};
    }));
}

void LastFmApi::scrobble(std::span<const Track> tracks, ApiDone<LastFmReply::ScrobbleCounts> done) {
    if (!signedIn()) {
        done({{}, lastFmError(LastFmErrorAuthenticationFailed, "Not authenticated")});
        return;
    }
    if (tracks.empty()) {
        done({});
        return;
    }
    const std::span<const Track> batch = tracks.first(std::min<std::size_t>(tracks.size(), LastFm::kMaxScrobblesPerBatch));
    post(LastFmRequest::scrobble(batch, session_->key), answer<LastFmReply::ScrobbleCounts>(std::move(done), [](const Json& reply) -> ApiReply<LastFmReply::ScrobbleCounts> {
        if (const auto counts = LastFmReply::scrobbleCounts(reply)) return {*counts, {}};
        return {{}, lastFmError(LastFmErrorOperationFailed, "Unexpected scrobble response")};
    }));
}

// For any user

static ApiError userRequired() { return lastFmError(LastFmErrorInvalidParameters, "Username required"); }

void LastFmApi::fetchChart(ChartKind kind, const std::string& user, const std::string& period, std::int64_t limit, ApiDone<std::vector<ChartItem>> done) {
    if (user.empty()) {
        done({{}, userRequired()});
        return;
    }
    struct Names { const char *method, *root, *item; };
    static constexpr Names names[] = {
        {LastFm::kMethodGetTopAlbums, "topalbums", "album"},
        {LastFm::kMethodGetTopArtists, "topartists", "artist"},
        {LastFm::kMethodGetTopTracks, "toptracks", "track"},
    };
    const Names n = names[static_cast<std::size_t>(kind)];
    get({{"method", n.method}, {"user", user}, {"period", period}, {"limit", std::to_string(std::min<std::int64_t>(limit, 50))}},
        answer<std::vector<ChartItem>>(std::move(done), [n, kind](const Json& reply) -> ApiReply<std::vector<ChartItem>> {
            return {LastFmReply::topItems(reply, n.root, n.item, kind == ChartKind::Artists), {}};
        }));
}

void LastFmApi::fetchRecentPage(const std::string& user, double fromSeconds, double toSeconds, std::int64_t limit, ApiDone<Json::Array> done) {
    if (user.empty()) {
        done({{}, userRequired()});
        return;
    }
    LastFmRequest::Params params{
        {"method", LastFm::kMethodGetRecentTracks}, {"user", user}, {"limit", std::to_string(std::min<std::int64_t>(limit, 200))}, {"page", "1"}};
    if (fromSeconds > 0) params["from"] = num::fixed(fromSeconds, 0);
    if (toSeconds > 0) params["to"] = num::fixed(toSeconds, 0);
    get(std::move(params), answer<Json::Array>(std::move(done), [](const Json& reply) -> ApiReply<Json::Array> { return {LastFmReply::recentTracks(reply), {}}; }));
}

void LastFmApi::fetchRecentPlays(const std::string& user, std::int64_t limit, ApiDone<std::vector<RecentPlay>> done) {
    fetchRecentPage(user, 0, 0, limit, [done = std::move(done)](const ApiReply<Json::Array>& page) {
        ApiReply<std::vector<RecentPlay>> plays{{}, page.error};
        for (const Json& entry : page.value)
            if (auto play = recentPlayFrom(entry)) plays.value.push_back(std::move(*play));
        done(plays);
    });
}

void LastFmApi::fetchRecentCount(const std::string& user, double fromSeconds, ApiDone<std::int64_t> done) {
    if (user.empty()) {
        done({{}, userRequired()});
        return;
    }
    // One track is enough: the total is beside it
    get({{"method", LastFm::kMethodGetRecentTracks}, {"user", user}, {"from", num::fixed(fromSeconds, 0)}, {"limit", "1"}},
        answer<std::int64_t>(std::move(done), [](const Json& reply) -> ApiReply<std::int64_t> { return {LastFmReply::totalTracks(reply), {}}; }));
}

void LastFmApi::hasPlays(const std::string& user, WallTime from, WallTime to, ApiDone<bool> done) {
    fetchRecentPage(user, unixSeconds(from), unixSeconds(to), 1, [done = std::move(done)](const ApiReply<Json::Array>& page) {
        done({!page.error && LastFmReply::containsActualScrobbles(page.value), page.error});
    });
}

void LastFmApi::fetchTrackInfo(const std::string& artist, const std::string& title, ApiDone<LastFmReply::TrackInfo> done) {
    if (artist.empty() || title.empty()) {
        done({{}, lastFmError(LastFmErrorInvalidParameters, "Artist and track required")});
        return;
    }
    get({{"method", LastFm::kMethodGetTrackInfo}, {"artist", artist}, {"track", title}},
        answer<LastFmReply::TrackInfo>(std::move(done), [](const Json& reply) -> ApiReply<LastFmReply::TrackInfo> { return {LastFmReply::trackInfo(reply), {}}; }));
}

JL_COMPONENT_END
