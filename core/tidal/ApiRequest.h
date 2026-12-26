//
//  ApiRequest.h
//
//  One authenticated request to TIDAL's API: its slot, the token refresh, the
//  bounded retries and what the answer means
//

#pragma once

#include "common/Http.h"
#include "common/Json.h"
#include "tidal/Models.h"
#include "tidal/PKCEAuth.h"
#include "tidal/RateLimiter.h"
#include "tidal/RequestHandle.h"
#include "tidal/Session.h"
#include "tidal/TidalErrors.h"
#include <map>
#include <mutex>

JL_COMPONENT_BEGIN(tidal)

/// Called once, with the result or why there is none. Any thread.
template <class T> using Done = std::function<void(const T *result, const std::optional<Failure> &failure)>;

/// A ceiling on requests in flight. Any thread.
class RequestGate {
public:
    explicit RequestGate(int slots) : slots_(slots) {}

    /// Runs `granted` once a slot is free, in the order asked: at once on this
    /// thread, or on the thread that gives a slot back.
    void acquire(Task granted);
    void release();
    /// Slots taken and not yet given back.
    int inUse() const;

private:
    mutable std::mutex mutex_;
    const int slots_;
    int inUse_ = 0;
    std::vector<Task> waiting_;
};

/// Push apply, favourite-album fill and the browser's favourite mutations all
/// loop one request per item with no pacing of their own, and the rate limiter
/// only engages after a 429 has landed. Other clients pace similarly
/// (music-assistant 4/s, strawberry 3 per queue).
///
/// SimPlaylist's search source has a gate of its own, so a keystroke's search
/// or a resolve never waits behind the browser, lookups, the album store, sync
/// or the decoder. Two: a search and a resolve at once.
struct ApiGates {
    RequestGate shared{4};
    RequestGate source{2};
};

struct ApiServices {
    std::shared_ptr<HttpClient> http;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Clock> clock;
    std::shared_ptr<RateLimiter> limiter;
    std::shared_ptr<ApiGates> gates;
};

/// Asks for new tokens. `force`: although the stored one has not expired, as
/// after a 401. Calls `done` once, after the new session is set.
using RefreshHandler = std::function<void(bool force, std::function<void(bool succeeded)> done)>;

/// Told of album records an answer carried, before that request's own
/// completion.
using AlbumNoter = std::function<void(const ListOf<Album> &albums)>;

/// What all requests of a client share. Any thread. Only as a shared_ptr.
class ApiContext : public std::enable_shared_from_this<ApiContext> {
public:
    explicit ApiContext(ApiServices services);

    const ApiServices services;
    /// Requests that wait before their next attempt.
    const std::shared_ptr<Lane> waits;

    std::shared_ptr<const Session> session() const;
    void setSession(std::optional<Session> session);
    RefreshHandler refreshHandler() const;
    void setRefreshHandler(RefreshHandler handler);
    AlbumNoter albumNoter() const;
    void setAlbumNoter(AlbumNoter noter);

    WallTime now() const { return services.clock->wall(); }

    /// Sends, with the time limits of every request to TIDAL.
    void send(HttpRequest request, CancelToken cancel, HttpDone done);
    /// Cancels what is on the wire. Later requests end as cancelled unsent.
    void close();

private:
    mutable std::mutex mutex_;
    std::shared_ptr<const Session> session_;
    RefreshHandler refreshHandler_;
    AlbumNoter albumNoter_;
    bool closed_ = false;
    std::uint64_t lastSent_ = 0;
    std::map<std::uint64_t, CancelToken> onTheWire_;
};

struct ApiCall {
    std::string url;
    std::string method = "GET";
    Headers headers = {};                  // take the place of the request's own
    std::optional<FormFields> form = {};   // the body
};

struct ApiAnswer {
    Json json;        // an object; empty for an answer without a body
    Headers headers;
};

Failure cancelledFailure();

/// The body, when it is a JSON object.
std::optional<Json> objectIn(const Bytes &body);

/// `gate` belongs to the context's services. The wait for a slot never blocks
/// the caller. `done` runs once: after a cancel with ErrorCode::Cancelled, never
/// inside cancel(), as soon as the network lets go of a request on the wire, at
/// once for one in a wait, and for one still waiting for a slot as soon as it
/// gets one (it then sends nothing).
std::shared_ptr<RequestHandle> startRequest(std::shared_ptr<ApiContext> context, RequestGate &gate, ApiCall call,
                                            Done<ApiAnswer> done);

JL_COMPONENT_END
