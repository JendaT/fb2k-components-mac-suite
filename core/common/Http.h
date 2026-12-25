#pragma once
#include "common/Executor.h"
JL_BEGIN
using Headers = std::vector<std::pair<std::string, std::string>>;  // names compare without ASCII case
struct Redirect { std::string url; Headers headers; bool follow = true; };   // the headers may be changed, the url is what the server gave
struct HttpRequest {
    std::string method = "GET", url; Headers headers; Bytes body;  // http and https only. A header given twice is sent as one line: "a, b", cookies as "a; b"
    Millis idleTimeout{60000}, totalTimeout{0};                    // 0: none. Idle: nothing came or went for that long; total: redirects and the body included
    std::uint64_t maxBytes = UINT64_MAX;                           // of the body, unpacked. Beyond it: TooLarge, and a sink has got part of it
    // May refuse, which makes the redirect itself the response, or change headers; empty: follow. Authorization, Cookie and Proxy-Authorization
    // are gone before it is called, for good, if the url isn't at the first request's host, port and scheme; http to https of one host is fine.
    std::function<void(Redirect& next)> onRedirect;                // any thread, as the two below, but only one of the three at a time and none after done
    std::function<void(std::uint64_t done, std::optional<std::uint64_t> total)> progress;   // total: unknown if the server doesn't say or packs the body
    std::function<bool(ByteView)> sink;                            // if set, body arrives here; false stops, as Cancelled. It may block, which holds the download back
};
struct HttpResponse { int status = 0; Headers headers; std::string finalUrl; Bytes body; };   // any status is a response, not an error. On the Mac a chunked body that broke off looks whole
// Errors: Cancelled, Timeout, TooLarge, Malformed (the request), Unreachable (no connection, or it broke), Failed.
using HttpDone = std::function<void(Result<HttpResponse>)>;        // exactly once, any thread, never inside send; Cancelled is its own kind
struct HttpClientOptions { std::string userAgent; int connectionsPerHost = 0; bool cookies = false, diskCache = false; };   // cookies: kept as long as the client
struct HttpClient {
    virtual ~HttpClient() = default;                               // what still runs ends as Cancelled, maybe after this
    virtual void send(HttpRequest request, CancelToken cancel, HttpDone done) = 0;   // the token is looked at 20 times a second
    virtual Result<HttpResponse> sendAndWait(HttpRequest request, const std::function<bool()>& aborted) = 0;   // decoder threads; aborted is polled
};
std::string_view header(const Headers& h, std::string_view name);   // the first of that name, or empty
// The message of a client's error is this address, maybe with ": " and the reason behind it. Messages go to logs and users,
// and queries hold keys, tokens and what somebody listens to.
std::string shownAddress(std::string_view url);                    // scheme, host, port and path
std::string_view failureReason(const Error& e);                    // the message without the address; empty if there is no more. As long as e lives
struct Reachability { virtual ~Reachability() = default; virtual bool online() const = 0; virtual TimerToken onChange(Task onMain) = 0; };

// Shared by the adapters.
inline constexpr Millis kHttpPoll{50};
Result<std::string> checkRequest(const HttpRequest& r);            // the url to ask for, or why the request isn't sent: headers that would break out of their line, another scheme
class RedirectChain {                                              // the headers of one request on its way through redirects, from the first address on
public:
    explicit RedirectChain(const HttpRequest& first, std::string url);
    enum class Step { Follow, Refused, TooMany };
    Step next(const std::string& url, bool dropsBody);             // Refused also for another scheme than http and https
    const Headers& headers() const { return headers_; }            // each name once
private:
    std::string first_; Headers headers_;
    std::function<void(Redirect& next)> onRedirect_;
    int steps_ = 0;
};
std::optional<std::string> redirectedMethod(int status, std::string_view method);   // as NSURLSession: nullopt is no redirect, POST becomes GET at 301 and 302, all at 303
JL_END
