#pragma once
#include "common/Executor.h"
JL_BEGIN
using Headers = std::vector<std::pair<std::string, std::string>>;  // names compare without ASCII case
struct Redirect { std::string url; Headers headers; bool follow = true; };
struct HttpRequest {
    std::string method = "GET", url; Headers headers; Bytes body;
    Millis idleTimeout{60000}, totalTimeout{0};                    // 0: none
    std::uint64_t maxBytes = UINT64_MAX;                           // beyond it: TooLarge
    std::function<void(Redirect& next)> onRedirect;                // may refuse or change headers; empty: follow. If the host differs from the first request's, Authorization and Cookie are gone before it is called
    std::function<void(std::uint64_t done, std::optional<std::uint64_t> total)> progress;   // any thread
    std::function<bool(ByteView)> sink;                            // if set, body arrives here; false stops
};
struct HttpResponse { int status = 0; Headers headers; std::string finalUrl; Bytes body; };   // any status is a response, not an error
using HttpDone = std::function<void(Result<HttpResponse>)>;        // exactly once, any thread, never inside send; Cancelled is its own kind
struct HttpClientOptions { std::string userAgent; int connectionsPerHost = 0; bool cookies = false, diskCache = false; };
struct HttpClient {
    virtual ~HttpClient() = default;
    virtual void send(HttpRequest request, CancelToken cancel, HttpDone done) = 0;
    virtual Result<HttpResponse> sendAndWait(HttpRequest request, const std::function<bool()>& aborted) = 0;   // decoder threads; aborted is polled
};
std::string_view header(const Headers& h, std::string_view name);
struct Reachability { virtual ~Reachability() = default; virtual bool online() const = 0; virtual TimerToken onChange(Task onMain) = 0; };
JL_END
