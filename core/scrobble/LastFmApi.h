//
//  LastFmApi.h
//  foo_jl_scrobble_mac
//
//  The calls to Last.fm, or to another server that speaks its protocol. Main thread, and so are the answers; one that needs no request comes before the call returns.
//

#pragma once

#include "common/Executor.h"
#include "common/Http.h"
#include "scrobble/ApiReply.h"
#include "scrobble/ChartItem.h"
#include "scrobble/LastFmEndpoint.h"
#include "scrobble/LastFmReply.h"
#include "scrobble/LastFmRequest.h"
#include "scrobble/RecentPlay.h"

JL_COMPONENT_BEGIN(scrobble)

/// Whether an answer may have got lost with the connection, so that the server has what was sent
bool mayHaveArrived(const Error& e);
/// Nothing if the status isn't a redirect
std::optional<std::string> redirectMessage(const HttpResponse& response);
/// Why a request failed, in words for the user and without its address, which has the key in it
ApiError networkError(const Error& e);

class LastFmApi {
public:
    LastFmApi(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, LastFmEndpoint endpoint);

    const LastFmEndpoint& endpoint() const { return endpoint_; }

    // Signing in
    void requestToken(ApiDone<std::string> done);
    void requestSession(const std::string& token, ApiDone<Session> done);
    /// The page where the user approves the token
    std::string authorizationUrl(const std::string& token) const;

    // With the account
    void setSession(std::optional<Session> session) { session_ = std::move(session); }
    struct Validation {
        bool valid = false;
        std::optional<std::string> username;
    };
    /// Only Last.fm's own refusal makes a session invalid; the error says what else went wrong
    void validateSession(ApiDone<Validation> done);
    struct UserInfo {
        std::optional<std::string> username;
        std::string imageUrl;                       // empty: none
    };
    void fetchUserInfo(ApiDone<UserInfo> done);
    /// The value: whether Last.fm confirms it
    void sendNowPlaying(const Track& track, WallTime now, ApiDone<bool> done);
    /// The first 50 of them
    void scrobble(std::span<const Track> tracks, ApiDone<LastFmReply::ScrobbleCounts> done);

    // For any user
    /// period: "7day", "1month", "overall" and so on. At most 50.
    void fetchChart(ChartKind kind, const std::string& user, const std::string& period, std::int64_t limit, ApiDone<std::vector<ChartItem>> done);
    /// At most 200
    void fetchRecentPlays(const std::string& user, std::int64_t limit, ApiDone<std::vector<RecentPlay>> done);
    /// How many since then
    void fetchRecentCount(const std::string& user, double fromSeconds, ApiDone<std::int64_t> done);
    /// Whether anything was scrobbled in that time. What is being played doesn't count.
    void hasPlays(const std::string& user, WallTime from, WallTime to, ApiDone<bool> done);
    void fetchTrackInfo(const std::string& artist, const std::string& title, ApiDone<LastFmReply::TrackInfo> done);

private:
    using JsonDone = std::function<void(const Json& reply, const std::optional<ApiError>& error)>;
    void post(LastFmRequest::Params params, JsonDone done);
    void get(LastFmRequest::Params params, JsonDone done);
    struct Answer {
        Json json;
        std::optional<ApiError> error;
    };
    void send(HttpRequest request, Answer (*read)(const HttpResponse& response), JsonDone done);
    static Answer readPosted(const HttpResponse& response);
    static Answer readFetched(const HttpResponse& response);
    bool signedIn() const { return session_ && session_->isValid(); }
    void fetchRecentPage(const std::string& user, double fromSeconds, double toSeconds, std::int64_t limit, ApiDone<Json::Array> done);

    std::shared_ptr<HttpClient> http_;
    std::shared_ptr<Executor> executor_;
    LastFmEndpoint endpoint_;
    std::optional<Session> session_;
    LifeToken life_;
};

JL_COMPONENT_END
